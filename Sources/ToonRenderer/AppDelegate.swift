#if os(macOS)
import AppKit
import Metal
import MetalKit
import QuartzCore
import UniformTypeIdentifiers
import ToonCore
import ToonMetal

/// What a viewport drag does.
enum TransformMode: Int {
    case select = 0
    case move = 1
    case rotate = 2
}

/// Owns the studio window: scene editor sidebar, Metal preview, timeline
/// strip and the editable scene document.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, MTKViewDelegate {
    private struct EditorSnapshot {
        var document: SceneDocument
        var baseScene: Scene
    }

    private enum DragTarget {
        case orbit
        case moveObject(UUID)
        case rotateObject(UUID)
        case moveCharacter(UUID)
        case rotateCharacter(UUID)
        case rotateJoint(UUID, Int)
    }

    private let options: CLIOptions
    private let animator: StopMotionAnimator

    /// Geometry loaded from the `.glb` file. Meshes stay fixed; objects in the
    /// document place them.
    private var baseScene: Scene?
    private var document: SceneDocument?
    private var currentSceneURL: URL?
    private var episodeProject: EpisodeProject?
    private var activeShotID: UUID?

    private var renderer: MetalRenderer?
    private var commandQueue: MTLCommandQueue?
    /// Free orbit view. Never used for Render Frame.
    private var camera: OrbitCamera = OrbitCamera(target: .zero, azimuth: 0.55, elevation: 0.22, distance: 5)
    /// True when the preview looks through the active shot camera.
    private var lookThroughCamera = false
    private var transformMode: TransformMode = .select
    private var timeline = Timeline()
    private var preferredInterpolation: KeyInterpolation = .constant
    private var undoHistory = UndoHistory<EditorSnapshot>()
    private var isDirty = false

    private var dragTarget: DragTarget?
    private var dragPushedUndo = false

    private var window: NSWindow?
    private var renderView: RenderView?
    private var editorPanel: SceneEditorPanel?
    private var titleLabel: NSTextField?

    // Timeline strip controls
    private var timelineView: TimelineView?
    private var playButton: NSButton?
    private var frameField: NSTextField?
    private var frameCountLabel: NSTextField?
    private var frameInfoLabel: NSTextField?
    private var startField: NSTextField?
    private var endField: NSTextField?
    private var stepPopup: NSPopUpButton?
    private var interpolationPopup: NSPopUpButton?
    private var statusLabel: NSTextField?
    private var cameraButton: NSButton?
    private var modeControl: NSSegmentedControl?
    private var versionLabel: NSTextField?
    private var updateSheet: NSWindow?
    private var updateSheetLabel: NSTextField?
    private var updateSpinner: NSProgressIndicator?
    private var isUpdatingTimelineFields = false

    private var playTimer: Timer?
    private var lastTickTime: CFTimeInterval = 0
    private var keyMonitor: Any?

    init(options: CLIOptions) {
        self.options = options
        self.animator = StopMotionAnimator(enabled: options.animationEnabled)
        super.init()
    }

    // MARK: - App lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        let loadedDocument: SceneDocument
        let loadedBase: Scene
        let loadedURL: URL?
        do {
            if let scenePath = options.scenePath {
                let url = URL(fileURLWithPath: scenePath)
                let doc = try SceneDocument.load(from: url)
                let base = try doc.loadBaseScene(relativeTo: url)
                loadedDocument = doc
                loadedBase = base
                loadedURL = url
            } else {
                let url = resolveInitialGLBURL(options.glbPath)
                let base = try GLBLoader.load(contentsOf: url)
                let settings = RenderSettings(mode: options.style, clay: ClayStyle(), toon: ToonStyle())
                var doc = SceneDocument(
                    importing: base,
                    name: base.name,
                    glbPath: options.glbPath,
                    settings: settings
                )
                doc.fps = options.fps
                doc.startFrame = options.startFrame
                doc.endFrame = options.endFrame
                doc.stepSize = options.stepSize
                doc.stepOffset = options.stepOffset
                doc.animationEnabled = options.animationEnabled
                doc.dofEnabled = options.dofEnabled
                doc.fstop = options.fstop
                doc.width = options.width
                doc.height = options.height
                loadedDocument = doc
                loadedBase = base
                loadedURL = nil
            }
        } catch {
            presentFatalError("Could not load scene", error.localizedDescription)
            return
        }

        guard let device = MTLCreateSystemDefaultDevice() else {
            presentFatalError("No Metal device", "This Mac has no Metal-capable GPU.")
            return
        }
        guard let queue = device.makeCommandQueue() else {
            presentFatalError("Could not start Metal", "Could not create a command queue.")
            return
        }

        let initialTimeline = makeTimeline(for: loadedDocument, currentFrame: options.frame)
        let evaluatedDocument = loadedDocument.evaluated(atFrame: initialTimeline.steppedCurrentFrame)
        let renderScene = evaluatedDocument.makeScene(base: loadedBase)
        let metalRenderer: MetalRenderer
        do {
            metalRenderer = try MetalRenderer(
                device: device,
                scene: renderScene,
                settings: evaluatedDocument.renderSettings
            )
        } catch {
            presentFatalError("Could not start the renderer", error.localizedDescription)
            return
        }

        baseScene = loadedBase
        document = evaluatedDocument
        currentSceneURL = loadedURL
        renderer = metalRenderer
        commandQueue = queue
        camera = makeOrbitCamera(doc: evaluatedDocument, base: loadedBase)
        timeline = initialTimeline

        installMenu()
        buildWindow(device: device, renderer: metalRenderer, document: evaluatedDocument)
        installKeyMonitor()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(timelineTextEndEditing(_:)),
            name: NSControl.textDidEndEditingNotification,
            object: nil
        )
        updateTitle()
        updateLabels()
        updateTimelineView()
        renderView?.needsDisplay = true
        NSApp.activate(ignoringOtherApps: true)
        checkForUpdatesAutomatically()
    }

    /// Finds a model relative to the launch folder or inside the app bundle
    /// (Contents/Resources). This lets the app open from Finder.
    private func resolveInitialGLBURL(_ path: String) -> URL {
        if path.hasPrefix("/") {
            return URL(fileURLWithPath: path)
        }
        let fileManager = FileManager.default
        let cwdCandidate = URL(fileURLWithPath: fileManager.currentDirectoryPath)
            .appendingPathComponent(path)
        if fileManager.fileExists(atPath: cwdCandidate.path) {
            return cwdCandidate
        }
        if let resourceURL = Bundle.main.resourceURL {
            let bundleCandidate = resourceURL.appendingPathComponent(path)
            if fileManager.fileExists(atPath: bundleCandidate.path) {
                return bundleCandidate
            }
        }
        return URL(fileURLWithPath: path)
    }

    func applicationWillTerminate(_ notification: Notification) {
        stopTimer()
        NotificationCenter.default.removeObserver(self)
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    /// Prompts when the scene has unsaved changes.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard isDirty else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Save changes before quitting?"
        alert.informativeText = "Your scene or project has unsaved changes."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Don't Save")
        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            return saveCurrentDocument(forceDialog: false) ? .terminateNow : .terminateCancel
        }
        if response == .alertSecondButtonReturn {
            return .terminateCancel
        }
        return .terminateNow
    }

    // MARK: - Menu

    private func installMenu() {
        let mainMenu = NSMenu()

        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appItem.submenu = appMenu

        let about = NSMenuItem(title: "About Toon Studio", action: #selector(showAbout), keyEquivalent: "")
        about.target = self
        appMenu.addItem(about)
        appMenu.addItem(.separator())

        let checkUpdates = NSMenuItem(title: "Check for Updates…", action: #selector(checkForUpdatesAction), keyEquivalent: "u")
        checkUpdates.target = self
        appMenu.addItem(checkUpdates)

        let installFromFolder = NSMenuItem(title: "Install Update from Folder…", action: #selector(installUpdateFromFolderAction), keyEquivalent: "")
        installFromFolder.target = self
        appMenu.addItem(installFromFolder)

        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Toon Studio", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let fileItem = NSMenuItem()
        mainMenu.addItem(fileItem)
        let fileMenu = NSMenu(title: "File")
        fileItem.submenu = fileMenu

        let open = NSMenuItem(title: "Open Scene…", action: #selector(openScene), keyEquivalent: "o")
        open.target = self
        fileMenu.addItem(open)

        let save = NSMenuItem(title: "Save", action: #selector(saveScene), keyEquivalent: "s")
        save.target = self
        fileMenu.addItem(save)

        let saveAs = NSMenuItem(title: "Save As…", action: #selector(saveSceneAs), keyEquivalent: "s")
        saveAs.keyEquivalentModifierMask = [.command, .shift]
        saveAs.target = self
        fileMenu.addItem(saveAs)

        let openProject = NSMenuItem(title: "Open Project…", action: #selector(openProject), keyEquivalent: "")
        openProject.target = self
        fileMenu.addItem(openProject)

        let newProject = NSMenuItem(
            title: "New Project from Current Scene…",
            action: #selector(createProjectFromCurrentScene),
            keyEquivalent: ""
        )
        newProject.target = self
        fileMenu.addItem(newProject)

        let projectItem = NSMenuItem()
        mainMenu.addItem(projectItem)
        let projectMenu = NSMenu(title: "Project")
        projectItem.submenu = projectMenu

        let importShot = NSMenuItem(title: "Import Scene as Shot…", action: #selector(importSceneAsShot), keyEquivalent: "")
        importShot.target = self
        projectMenu.addItem(importShot)

        let addShot = NSMenuItem(title: "Add Current Scene as Shot", action: #selector(addCurrentShot), keyEquivalent: "")
        addShot.target = self
        projectMenu.addItem(addShot)

        let renameShot = NSMenuItem(title: "Rename Current Shot…", action: #selector(renameCurrentShot), keyEquivalent: "")
        renameShot.target = self
        projectMenu.addItem(renameShot)

        let duplicateShot = NSMenuItem(title: "Duplicate Current Shot", action: #selector(duplicateCurrentShot), keyEquivalent: "")
        duplicateShot.target = self
        projectMenu.addItem(duplicateShot)

        let deleteShot = NSMenuItem(title: "Delete Current Shot…", action: #selector(deleteCurrentShot), keyEquivalent: "")
        deleteShot.target = self
        projectMenu.addItem(deleteShot)

        projectMenu.addItem(.separator())

        let previousShot = NSMenuItem(title: "Previous Shot", action: #selector(previousShot), keyEquivalent: "")
        previousShot.target = self
        projectMenu.addItem(previousShot)

        let nextShot = NSMenuItem(title: "Next Shot", action: #selector(nextShot), keyEquivalent: "")
        nextShot.target = self
        projectMenu.addItem(nextShot)

        fileMenu.addItem(.separator())

        let close = NSMenuItem(title: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileMenu.addItem(close)

        let editItem = NSMenuItem()
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: "Edit")
        editItem.submenu = editMenu

        let undo = NSMenuItem(title: "Undo", action: #selector(undoAction), keyEquivalent: "z")
        undo.target = self
        editMenu.addItem(undo)

        let redo = NSMenuItem(title: "Redo", action: #selector(redoAction), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        redo.target = self
        editMenu.addItem(redo)

        let animationItem = NSMenuItem()
        mainMenu.addItem(animationItem)
        let animationMenu = NSMenu(title: "Animation")
        animationItem.submenu = animationMenu

        let addKey = NSMenuItem(title: "Add Key", action: #selector(addKeyframeAction), keyEquivalent: "k")
        addKey.target = self
        animationMenu.addItem(addKey)

        let capturePose = NSMenuItem(title: "Capture Pose", action: #selector(capturePoseAction), keyEquivalent: "p")
        capturePose.target = self
        animationMenu.addItem(capturePose)

        let removeKey = NSMenuItem(title: "Remove Key", action: #selector(removeKeyframeAction), keyEquivalent: "k")
        removeKey.keyEquivalentModifierMask = [.command, .shift]
        removeKey.target = self
        animationMenu.addItem(removeKey)

        animationMenu.addItem(.separator())

        let clear = NSMenuItem(title: "Clear Timeline", action: #selector(clearTimelineAction), keyEquivalent: "")
        clear.target = self
        animationMenu.addItem(clear)

        animationMenu.addItem(.separator())

        let constant = NSMenuItem(title: "Keys at Playhead: Constant (Hold)", action: #selector(setKeysConstantAction), keyEquivalent: "")
        constant.target = self
        animationMenu.addItem(constant)

        let linear = NSMenuItem(title: "Keys at Playhead: Linear", action: #selector(setKeysLinearAction), keyEquivalent: "")
        linear.target = self
        animationMenu.addItem(linear)

        let ease = NSMenuItem(title: "Keys at Playhead: Ease", action: #selector(setKeysEaseAction), keyEquivalent: "")
        ease.target = self
        animationMenu.addItem(ease)

        NSApplication.shared.mainMenu = mainMenu
    }

    // MARK: - Window

    private func buildWindow(device: MTLDevice, renderer: MetalRenderer, document: SceneDocument) {
        // Top toolbar: file actions, key controls, camera, mode, interpolation, title
        let toolbar = NSStackView()
        toolbar.orientation = .horizontal
        toolbar.alignment = .centerY
        toolbar.spacing = 6
        toolbar.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        toolbar.translatesAutoresizingMaskIntoConstraints = false

        func toolButton(_ title: String, _ action: Selector) -> NSButton {
            let button = NSButton(title: title, target: self, action: action)
            button.bezelStyle = .rounded
            button.controlSize = .small
            button.font = NSFont.systemFont(ofSize: 11)
            return button
        }

        let openButton = toolButton("Open…", #selector(openScene))
        let saveButton = toolButton("Save", #selector(saveScene))
        let addKeyButton = toolButton("Add Key", #selector(addKeyframeAction))
        let removeKeyButton = toolButton("Remove Key", #selector(removeKeyframeAction))
        let capturePoseButton = toolButton("Capture Pose", #selector(capturePoseAction))
        let clearButton = toolButton("Clear Timeline", #selector(clearTimelineAction))
        let cameraButton = toolButton("Camera", #selector(toggleCameraView))
        cameraButton.setButtonType(.pushOnPushOff)
        self.cameraButton = cameraButton
        let frameShotButton = toolButton("Frame Shot", #selector(frameShotAction))
        let checkUpdatesButton = toolButton("Check Updates", #selector(checkForUpdatesAction))

        let modeControl = NSSegmentedControl(
            labels: ["Select", "Move", "Rotate"],
            trackingMode: .selectOne,
            target: self,
            action: #selector(transformModeChanged(_:))
        )
        modeControl.selectedSegment = 0
        modeControl.controlSize = .small
        modeControl.font = NSFont.systemFont(ofSize: 11)
        self.modeControl = modeControl

        let interpolationLabel = NSTextField(labelWithString: "Interpolation")
        interpolationLabel.font = NSFont.systemFont(ofSize: 11)
        interpolationLabel.textColor = .secondaryLabelColor
        let interpolationPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        interpolationPopup.controlSize = .small
        interpolationPopup.font = NSFont.systemFont(ofSize: 11)
        interpolationPopup.addItems(withTitles: KeyInterpolation.allCases.map(\.displayName))
        interpolationPopup.selectItem(at: KeyInterpolation.allCases.firstIndex(of: preferredInterpolation) ?? 0)
        interpolationPopup.target = self
        interpolationPopup.action = #selector(interpolationChanged(_:))
        interpolationPopup.widthAnchor.constraint(equalToConstant: 130).isActive = true
        self.interpolationPopup = interpolationPopup

        let titleLabel = NSTextField(labelWithString: "")
        titleLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        titleLabel.textColor = .secondaryLabelColor
        titleLabel.lineBreakMode = .byTruncatingMiddle
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        self.titleLabel = titleLabel

        let versionLabel = NSTextField(labelWithString: "v\(ToonStudioVersion.version)")
        versionLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        versionLabel.textColor = .tertiaryLabelColor
        versionLabel.toolTip = "\(ToonStudioVersion.name) \(ToonStudioVersion.version) (build \(ToonStudioVersion.build))"
        self.versionLabel = versionLabel

        toolbar.addArrangedSubview(openButton)
        toolbar.addArrangedSubview(saveButton)
        toolbar.addArrangedSubview(addKeyButton)
        toolbar.addArrangedSubview(removeKeyButton)
        toolbar.addArrangedSubview(capturePoseButton)
        toolbar.addArrangedSubview(clearButton)
        toolbar.addArrangedSubview(cameraButton)
        toolbar.addArrangedSubview(frameShotButton)
        toolbar.addArrangedSubview(checkUpdatesButton)
        toolbar.addArrangedSubview(modeControl)
        toolbar.addArrangedSubview(interpolationLabel)
        toolbar.addArrangedSubview(interpolationPopup)
        toolbar.addArrangedSubview(titleLabel)
        toolbar.addArrangedSubview(versionLabel)

        // Sidebar
        let panel = SceneEditorPanel()
        panel.skeletons = baseScene?.skeletons ?? []
        panel.document = document
        panel.translatesAutoresizingMaskIntoConstraints = false
        panel.onChange = { [weak self] newDocument, cameraAffected in
            self?.editorDidChange(newDocument, cameraAffected: cameraAffected)
        }
        panel.onSelectionChanged = { [weak self] _ in
            self?.updateTimelineView()
        }
        panel.onCapturePose = { [weak self] characterID in
            self?.capturePose(characterID: characterID)
        }
        panel.onAddPropLibraryItem = { [weak self] url in
            self?.addGLB(at: url)
        }
        panel.onImportGLBRequested = { [weak self] in
            self?.importGLB()
        }
        panel.onRefreshLibrary = { [weak self] in
            self?.refreshLibrary()
        }
        editorPanel = panel
        refreshLibrary()
        if let character = document.sceneCharacters.first {
            panel.select(row: .character(character.id))
        }

        // Render preview
        let view = RenderView(frame: NSRect(x: 0, y: 0, width: 1060, height: 640), device: device)
        view.translatesAutoresizingMaskIntoConstraints = false
        view.delegate = self
        view.colorPixelFormat = .bgra8Unorm
        view.depthStencilPixelFormat = .depth32Float
        view.clearColor = renderer.clearColor
        view.clearDepth = 1.0
        view.isPaused = true
        view.enableSetNeedsDisplay = true
        view.framebufferOnly = true
        view.autoResizeDrawable = true
        view.onPointerDown = { [weak self] point in
            self?.viewportMouseDown(point)
        }
        view.onPointerDrag = { [weak self] point, deltaX, deltaY in
            self?.viewportMouseDragged(point, deltaX: deltaX, deltaY: deltaY)
        }
        view.onPointerUp = { [weak self] point in
            self?.viewportMouseUp(point)
        }
        view.onZoom = { [weak self] delta in
            guard let self = self else { return }
            if self.lookThroughCamera {
                // Zoom the free view only; the shot camera keeps its lens.
                return
            }
            self.camera.zoom(by: exp(-delta * 0.02))
            self.renderView?.needsDisplay = true
        }
        renderView = view

        // Timeline strip
        let timelineContainer = NSView()
        timelineContainer.translatesAutoresizingMaskIntoConstraints = false
        timelineContainer.heightAnchor.constraint(equalToConstant: 130).isActive = true

        let controls = NSStackView()
        controls.orientation = .horizontal
        controls.alignment = .centerY
        controls.spacing = 6
        controls.edgeInsets = NSEdgeInsets(top: 6, left: 12, bottom: 4, right: 12)
        controls.translatesAutoresizingMaskIntoConstraints = false

        let jumpStart = NSButton(title: "⏮", target: self, action: #selector(jumpToStart))
        jumpStart.bezelStyle = .rounded
        jumpStart.toolTip = "Jump to start frame"
        let back = NSButton(title: "◀ Frame", target: self, action: #selector(stepBackward))
        back.bezelStyle = .rounded
        let play = NSButton(title: "Play", target: self, action: #selector(togglePlayback))
        play.bezelStyle = .rounded
        let forward = NSButton(title: "Frame ▶", target: self, action: #selector(stepForward))
        forward.bezelStyle = .rounded
        let jumpEnd = NSButton(title: "⏭", target: self, action: #selector(jumpToEnd))
        jumpEnd.bezelStyle = .rounded
        jumpEnd.toolTip = "Jump to end frame"
        playButton = play

        let frameTitle = NSTextField(labelWithString: "Frame")
        frameTitle.font = NSFont.systemFont(ofSize: 11)
        frameTitle.textColor = .secondaryLabelColor
        let frameField = NSTextField(string: "0")
        frameField.identifier = NSUserInterfaceItemIdentifier("tl.frame")
        frameField.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        frameField.alignment = .right
        frameField.translatesAutoresizingMaskIntoConstraints = false
        frameField.widthAnchor.constraint(equalToConstant: 48).isActive = true
        frameField.target = self
        frameField.action = #selector(timelineFieldAction(_:))
        self.frameField = frameField

        let frameCountLabel = NSTextField(labelWithString: "of 24")
        frameCountLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        frameCountLabel.textColor = .secondaryLabelColor
        self.frameCountLabel = frameCountLabel

        let frameInfoLabel = NSTextField(labelWithString: "")
        frameInfoLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        frameInfoLabel.textColor = .secondaryLabelColor
        frameInfoLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        self.frameInfoLabel = frameInfoLabel

        let startTitle = NSTextField(labelWithString: "Start")
        startTitle.font = NSFont.systemFont(ofSize: 11)
        startTitle.textColor = .secondaryLabelColor
        let startField = NSTextField(string: "0")
        startField.identifier = NSUserInterfaceItemIdentifier("tl.start")
        startField.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        startField.alignment = .right
        startField.translatesAutoresizingMaskIntoConstraints = false
        startField.widthAnchor.constraint(equalToConstant: 44).isActive = true
        startField.target = self
        startField.action = #selector(timelineFieldAction(_:))
        self.startField = startField

        let endTitle = NSTextField(labelWithString: "End")
        endTitle.font = NSFont.systemFont(ofSize: 11)
        endTitle.textColor = .secondaryLabelColor
        let endField = NSTextField(string: "23")
        endField.identifier = NSUserInterfaceItemIdentifier("tl.end")
        endField.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        endField.alignment = .right
        endField.translatesAutoresizingMaskIntoConstraints = false
        endField.widthAnchor.constraint(equalToConstant: 44).isActive = true
        endField.target = self
        endField.action = #selector(timelineFieldAction(_:))
        self.endField = endField

        let stepTitle = NSTextField(labelWithString: "Step")
        stepTitle.font = NSFont.systemFont(ofSize: 11)
        stepTitle.textColor = .secondaryLabelColor
        let stepPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        stepPopup.addItems(withTitles: ["On 1s", "On 2s"])
        stepPopup.target = self
        stepPopup.action = #selector(stepChanged(_:))
        stepPopup.widthAnchor.constraint(equalToConstant: 84).isActive = true
        self.stepPopup = stepPopup

        let render = NSButton(title: "Render Frame", target: self, action: #selector(renderCurrentFrame))
        render.bezelStyle = .rounded
        let reset = NSButton(title: "Reset View", target: self, action: #selector(resetView))
        reset.bezelStyle = .rounded

        let statusText = NSTextField(labelWithString: "Click a mesh to select. Drag to orbit in Select mode; drag the selection in Move or Rotate mode.")
        statusText.textColor = .secondaryLabelColor
        statusText.lineBreakMode = .byTruncatingTail
        statusText.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        statusText.setContentHuggingPriority(.defaultLow, for: .horizontal)
        self.statusLabel = statusText

        for item: NSView in [
            jumpStart, back, play, forward, jumpEnd, frameTitle, frameField, frameCountLabel,
            frameInfoLabel, startTitle, startField, endTitle, endField, stepTitle, stepPopup,
            render, reset, statusText,
        ] {
            controls.addArrangedSubview(item)
        }

        let canvas = TimelineView()
        canvas.translatesAutoresizingMaskIntoConstraints = false
        canvas.onSeek = { [weak self] frame in
            self?.seekToFrame(frame)
        }
        canvas.setContentHuggingPriority(.defaultLow, for: .vertical)
        timelineView = canvas

        timelineContainer.addSubview(controls)
        timelineContainer.addSubview(canvas)
        NSLayoutConstraint.activate([
            controls.topAnchor.constraint(equalTo: timelineContainer.topAnchor),
            controls.leadingAnchor.constraint(equalTo: timelineContainer.leadingAnchor),
            controls.trailingAnchor.constraint(equalTo: timelineContainer.trailingAnchor),
            canvas.topAnchor.constraint(equalTo: controls.bottomAnchor),
            canvas.leadingAnchor.constraint(equalTo: timelineContainer.leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: timelineContainer.trailingAnchor),
            canvas.bottomAnchor.constraint(equalTo: timelineContainer.bottomAnchor),
            canvas.heightAnchor.constraint(equalToConstant: 82),
        ])

        let root = NSView(frame: NSRect(x: 0, y: 0, width: 1400, height: 880))
        root.addSubview(toolbar)
        root.addSubview(panel)
        root.addSubview(view)
        root.addSubview(timelineContainer)
        NSLayoutConstraint.activate([
            toolbar.topAnchor.constraint(equalTo: root.topAnchor),
            toolbar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            toolbar.trailingAnchor.constraint(equalTo: root.trailingAnchor),

            panel.topAnchor.constraint(equalTo: toolbar.bottomAnchor),
            panel.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            panel.widthAnchor.constraint(equalToConstant: 340),
            panel.bottomAnchor.constraint(equalTo: timelineContainer.topAnchor),

            view.topAnchor.constraint(equalTo: toolbar.bottomAnchor),
            view.leadingAnchor.constraint(equalTo: panel.trailingAnchor),
            view.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            view.bottomAnchor.constraint(equalTo: timelineContainer.topAnchor),

            timelineContainer.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            timelineContainer.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            timelineContainer.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1400, height: 880),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.contentView = root
        window.setContentSize(NSSize(width: 1400, height: 880))
        window.contentMinSize = NSSize(width: 1000, height: 620)
        window.center()
        window.makeKeyAndOrderFront(nil)
        _ = window.makeFirstResponder(view)
        self.window = window
        updateTitle()
    }

    private func presentFatalError(_ title: String, _ message: String) {
        FileHandle.standardError.write(Data("ToonRenderer: \(title): \(message)\n".utf8))
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .critical
        alert.addButton(withTitle: "Quit")
        alert.runModal()
        exit(1)
    }

    private func presentError(_ title: String, _ message: String) {
        statusMessage("\(title): \(message)", isError: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    private func statusMessage(_ text: String, isError: Bool = false) {
        statusLabel?.stringValue = text
        statusLabel?.textColor = isError ? .systemRed : .secondaryLabelColor
    }

    // MARK: - Document and evaluation

    private func makeOrbitCamera(doc: SceneDocument, base: Scene) -> OrbitCamera {
        doc.shotCamera(sceneCenter: base.bounds.center)
    }

    /// The camera used to draw the preview: the shot camera when the Camera
    /// button is on, otherwise the free orbit view.
    private func viewCamera() -> OrbitCamera {
        if lookThroughCamera, let doc = document, let base = baseScene {
            return doc.shotCamera(sceneCenter: base.bounds.center)
        }
        return camera
    }

    private func makeTimeline(for doc: SceneDocument, currentFrame: Int) -> Timeline {
        Timeline(
            fps: doc.fps,
            startFrame: doc.startFrame,
            endFrame: doc.endFrame,
            currentFrame: currentFrame,
            stepSize: doc.stepSize,
            stepOffset: doc.stepOffset
        )
    }

    /// Rebuilds the render scene, updates GPU buffers for skinned meshes and
    /// refreshes renderer settings. Returns the render scene.
    @discardableResult
    private func installRenderScene(_ doc: SceneDocument) -> Scene? {
        guard let base = baseScene, let renderer = renderer else { return nil }
        let renderScene = doc.makeScene(base: base)
        let meshCountChanged = renderer.scene.meshes.count != renderScene.meshes.count
        if !doc.sceneCharacters.isEmpty || meshCountChanged {
            do {
                try renderer.updateMeshes(renderScene.meshes)
            } catch {
                statusMessage("Could not update skinned meshes: \(error.localizedDescription)", isError: true)
            }
        }
        renderer.scene = renderScene
        renderer.settings = doc.renderSettings
        renderView?.clearColor = renderer.clearColor
        return renderScene
    }

    private func applyDocument(_ newDocument: SceneDocument, base: Scene, url: URL?) {
        stopTimer()
        baseScene = base
        currentSceneURL = url
        timeline = makeTimeline(for: newDocument, currentFrame: 0)
        let evaluated = newDocument.evaluated(atFrame: timeline.steppedCurrentFrame)
        document = evaluated
        camera = makeOrbitCamera(doc: evaluated, base: base)
        lookThroughCamera = false
        cameraButton?.state = .off
        cameraButton?.title = "Camera"
        undoHistory.clear()
        isDirty = false
        editorPanel?.skeletons = base.skeletons
        editorPanel?.document = evaluated
        installRenderScene(evaluated)
        if let character = evaluated.sceneCharacters.first {
            editorPanel?.select(row: .character(character.id))
        }
        refreshLibrary()
        updateTitle()
        updateLabels()
        updateTimelineView()
        renderView?.needsDisplay = true
    }

    private func markDirty() {
        isDirty = true
        updateTitle()
    }

    private func pushUndo() {
        guard let doc = document, let base = baseScene else { return }
        undoHistory.record(EditorSnapshot(document: doc, baseScene: base))
    }

    @objc private func undoAction() {
        guard let doc = document, let base = baseScene else { return }
        guard let previous = undoHistory.undo(current: EditorSnapshot(document: doc, baseScene: base)) else {
            statusMessage("Nothing to undo")
            return
        }
        restore(previous)
        statusMessage("Undid the last edit")
    }

    @objc private func redoAction() {
        guard let doc = document, let base = baseScene else { return }
        guard let next = undoHistory.redo(current: EditorSnapshot(document: doc, baseScene: base)) else {
            statusMessage("Nothing to redo")
            return
        }
        restore(next)
        statusMessage("Redid the edit")
    }

    private func restore(_ snapshot: EditorSnapshot) {
        baseScene = snapshot.baseScene
        let evaluated = snapshot.document.evaluated(atFrame: timeline.steppedCurrentFrame)
        document = evaluated
        editorPanel?.skeletons = snapshot.baseScene.skeletons
        editorPanel?.document = evaluated
        installRenderScene(evaluated)
        markDirty()
        updateLabels()
        updateTimelineView()
        renderView?.needsDisplay = true
    }

    private func editorDidChange(_ newDocument: SceneDocument, cameraAffected: Bool) {
        guard let previous = document else { return }
        pushUndo()
        let poseFrame = timeline.steppedCurrentFrame
        let edited = newDocument.applyingEdits(
            from: previous,
            atFrame: poseFrame,
            interpolation: preferredInterpolation
        )
        document = edited
        installRenderScene(edited)
        if edited != newDocument {
            editorPanel?.document = edited
        }
        markDirty()
        updateLabels()
        updateTimelineView()
        renderView?.needsDisplay = true
    }

    /// Pushes a document edit that came from the timeline/key buttons.
    private func applyAnimationDocument(_ newDocument: SceneDocument) {
        let evaluated = newDocument.evaluated(atFrame: timeline.steppedCurrentFrame)
        let changed = evaluated != document
        document = evaluated
        installRenderScene(evaluated)
        if changed {
            editorPanel?.document = evaluated
        }
        markDirty()
        updateLabels()
        updateTimelineView()
        renderView?.needsDisplay = true
    }

    private func updateTitle() {
        guard let doc = document else { return }
        let fileName = URL(fileURLWithPath: doc.glbPath).lastPathComponent
        let displayName: String
        if let project = episodeProject,
           let activeShotID = activeShotID,
           let shot = project.shots.first(where: { $0.id == activeShotID }) {
            displayName = "\(project.name) — \(shot.name)"
        } else {
            displayName = doc.name
        }
        let dirtyMark = isDirty ? " •" : ""
        window?.title = "Toon Studio \(ToonStudioVersion.version) — \(displayName) [\(doc.style.rawValue)]\(dirtyMark)"
        window?.isDocumentEdited = isDirty
        titleLabel?.stringValue = "\(displayName) · \(fileName) · \(doc.objects.count) objects\(dirtyMark)"
        versionLabel?.stringValue = "v\(ToonStudioVersion.version)"
    }

    private func selectedTargetID() -> UUID? {
        guard let selection = editorPanel?.currentSelection else { return nil }
        switch selection {
        case .character(let id): return id
        case .object(let id): return id
        case .light(let id): return id
        case .camera(let id): return id
        }
    }

    // MARK: - File actions

    /// Asks to save when there are unsaved changes. Returns false to cancel.
    private func confirmDiscardIfNeeded() -> Bool {
        guard isDirty else { return true }
        let alert = NSAlert()
        alert.messageText = "Save changes before continuing?"
        alert.informativeText = "Your scene or project has unsaved changes."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Don't Save")
        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            return saveCurrentDocument(forceDialog: false)
        }
        if response == .alertSecondButtonReturn {
            return false
        }
        return true
    }

    @objc private func openScene() {
        guard confirmDiscardIfNeeded() else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [UTType(filenameExtension: "toonscene") ?? .json, .json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let doc = try SceneDocument.load(from: url)
            let base = try doc.loadBaseScene(relativeTo: url)
            episodeProject = nil
            activeShotID = nil
            applyDocument(doc, base: base, url: url)
            statusMessage("Opened \(url.lastPathComponent)")
        } catch {
            presentError("Could not open scene", error.localizedDescription)
        }
    }

    @objc private func openProject() {
        guard confirmDiscardIfNeeded() else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [UTType(filenameExtension: "toonproj") ?? .json]
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let project = try EpisodeProject.load(from: url)
            guard let firstShot = project.shots.first else {
                throw EpisodeProjectError.invalidProject("project has no shots")
            }
            let base = try project.loadBaseScene(forShot: firstShot.id, relativeTo: url)
            episodeProject = project
            activeShotID = firstShot.id
            applyDocument(firstShot.sceneDocument, base: base, url: url)
            statusMessage("Opened project '\(project.name)' — \(firstShot.name)")
        } catch {
            presentError("Could not open project", error.localizedDescription)
        }
    }

    @objc private func createProjectFromCurrentScene() {
        guard confirmDiscardIfNeeded(), let doc = document else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "toonproj") ?? .json]
        panel.nameFieldStringValue = "\(doc.name).toonproj"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let shot = EpisodeShot(name: "Shot 01", sceneDocument: doc)
        let project = EpisodeProject(name: doc.name, shots: [shot])
        do {
            let packaged = try project.savePackaged(to: url, resolvingAssetsRelativeTo: currentSceneURL)
            episodeProject = packaged
            activeShotID = shot.id
            if let packagedDocument = packaged.shots.first(where: { $0.id == shot.id })?.sceneDocument {
                document = packagedDocument
                editorPanel?.document = packagedDocument
            }
            currentSceneURL = url
            isDirty = false
            refreshLibrary()
            updateTitle()
            statusMessage("Created project '\(packaged.name)' with packaged shot assets")
        } catch {
            presentError("Could not create project", error.localizedDescription)
        }
    }

    @objc private func saveScene() {
        _ = saveCurrentDocument(forceDialog: false)
    }

    @objc private func saveSceneAs() {
        _ = saveCurrentDocument(forceDialog: true)
    }

    @discardableResult
    private func saveCurrentDocument(forceDialog: Bool) -> Bool {
        if episodeProject != nil {
            return saveProject(forceDialog: forceDialog)
        }
        return saveDocument(forceDialog: forceDialog)
    }

    @discardableResult
    private func saveProject(forceDialog: Bool) -> Bool {
        guard var project = episodeProject,
              let activeShotID = activeShotID,
              let document = document,
              let shotIndex = project.shots.firstIndex(where: { $0.id == activeShotID }) else {
            return false
        }
        project.shots[shotIndex].sceneDocument = document

        var targetURL = currentSceneURL
        if forceDialog || targetURL == nil {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [UTType(filenameExtension: "toonproj") ?? .json]
            if let currentURL = currentSceneURL {
                panel.directoryURL = currentURL.deletingLastPathComponent()
                panel.nameFieldStringValue = currentURL.lastPathComponent
            } else {
                panel.nameFieldStringValue = "\(project.name).toonproj"
            }
            guard panel.runModal() == .OK, let url = panel.url else { return false }
            targetURL = url
        }
        guard let url = targetURL else { return false }

        do {
            let packaged = try project.savePackaged(to: url, resolvingAssetsRelativeTo: currentSceneURL)
            episodeProject = packaged
            if let packagedDocument = packaged.shots.first(where: { $0.id == activeShotID })?.sceneDocument {
                self.document = packagedDocument
                editorPanel?.document = packagedDocument
            }
            currentSceneURL = url
            isDirty = false
            refreshLibrary()
            updateTitle()
            statusMessage("Saved project '\(packaged.name)' to \(url.path)")
            return true
        } catch {
            presentError("Could not save project", error.localizedDescription)
            return false
        }
    }

    private func storeActiveShotInProject() -> Bool {
        guard var project = episodeProject,
              let activeShotID = activeShotID,
              let document = document,
              let index = project.shots.firstIndex(where: { $0.id == activeShotID }) else {
            return false
        }
        project.shots[index].sceneDocument = document
        episodeProject = project
        return true
    }

    private func switchToShot(_ shotID: UUID) {
        guard shotID != activeShotID,
              let project = episodeProject,
              let projectURL = currentSceneURL,
              let shot = project.shots.first(where: { $0.id == shotID }) else {
            return
        }
        _ = storeActiveShotInProject()
        guard let updatedProject = episodeProject else { return }
        do {
            let base = try updatedProject.loadBaseScene(forShot: shotID, relativeTo: projectURL)
            activeShotID = shotID
            applyDocument(shot.sceneDocument, base: base, url: projectURL)
            isDirty = true
            updateTitle()
            statusMessage("Switched to shot '\(shot.name)'")
        } catch {
            isDirty = true
            updateTitle()
            presentError("Could not open shot", error.localizedDescription)
        }
    }

    @objc private func addCurrentShot() {
        guard storeActiveShotInProject(), var project = episodeProject, let document = document else {
            statusMessage("Open or create an episode project first.", isError: true)
            return
        }
        let shot = project.addShot(
            name: String(format: "Shot %02d", project.shots.count + 1),
            sceneDocument: document
        )
        episodeProject = project
        activeShotID = shot.id
        isDirty = true
        updateTitle()
        statusMessage("Added shot '\(shot.name)'")
    }

    @objc private func importSceneAsShot() {
        guard storeActiveShotInProject(),
              var project = episodeProject,
              let projectURL = currentSceneURL else {
            statusMessage("Save or open an episode project before importing a shot.", isError: true)
            return
        }

        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [
            UTType(filenameExtension: "toonscene") ?? .json,
            UTType(filenameExtension: "glb") ?? .data,
        ]
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let importedDocument: SceneDocument
            let importedBase: Scene
            if url.pathExtension.lowercased() == "toonscene" {
                let sourceDocument = try SceneDocument.load(from: url)
                importedBase = try sourceDocument.loadBaseScene(relativeTo: url)
                importedDocument = absoluteResourceReferences(in: sourceDocument, relativeTo: url)
            } else {
                importedBase = try GLBLoader.load(contentsOf: url)
                importedDocument = SceneDocument(
                    importing: importedBase,
                    name: importedBase.name,
                    glbPath: url.standardizedFileURL.path
                )
            }

            let shotName = importedDocument.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? url.deletingPathExtension().lastPathComponent
                : importedDocument.name
            let shot = project.addShot(name: shotName, sceneDocument: importedDocument)
            episodeProject = project
            activeShotID = shot.id
            applyDocument(importedDocument, base: importedBase, url: projectURL)
            isDirty = true
            updateTitle()
            statusMessage("Imported '\(shot.name)' as a new shot")
        } catch {
            presentError("Could not import shot", error.localizedDescription)
        }
    }

    private func absoluteResourceReferences(in source: SceneDocument, relativeTo url: URL) -> SceneDocument {
        var result = source
        result.glbPath = source.resolveGLBURL(relativeTo: url).standardizedFileURL.path
        if var assets = source.assets {
            for index in assets.indices {
                assets[index].glbPath = source
                    .resolveResourceURL(assets[index].glbPath, relativeTo: url)
                    .standardizedFileURL.path
            }
            result.assets = assets
        }
        return result
    }

    @objc private func renameCurrentShot() {
        guard var project = episodeProject,
              let activeShotID = activeShotID,
              let shot = project.shots.first(where: { $0.id == activeShotID }) else {
            statusMessage("Open a project and select a shot first.", isError: true)
            return
        }

        let nameField = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        nameField.stringValue = shot.name
        let alert = NSAlert()
        alert.messageText = "Rename Shot"
        alert.accessoryView = nameField
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        guard project.renameShot(activeShotID, to: nameField.stringValue) else {
            statusMessage("Shot name cannot be empty.", isError: true)
            return
        }
        episodeProject = project
        isDirty = true
        updateTitle()
        statusMessage("Renamed shot to '\(nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines))'")
    }

    @objc private func duplicateCurrentShot() {
        guard storeActiveShotInProject(), var project = episodeProject,
              let activeShotID = activeShotID,
              let copy = project.duplicateShot(activeShotID) else {
            statusMessage("Open a project and select a shot first.", isError: true)
            return
        }
        episodeProject = project
        self.activeShotID = copy.id
        isDirty = true
        updateTitle()
        statusMessage("Duplicated shot as '\(copy.name)'")
    }

    @objc private func deleteCurrentShot() {
        guard var project = episodeProject,
              let activeShotID = activeShotID,
              let index = project.shots.firstIndex(where: { $0.id == activeShotID }) else {
            statusMessage("Open a project and select a shot first.", isError: true)
            return
        }
        guard project.shots.count > 1 else {
            statusMessage("A project must keep at least one shot.", isError: true)
            return
        }

        let alert = NSAlert()
        alert.messageText = "Delete shot '\(project.shots[index].name)'?"
        alert.informativeText = "This removes the shot from the project. Its GLB files are left untouched."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Delete Shot")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let replacementIndex = index == 0 ? 1 : index - 1
        let replacement = project.shots[replacementIndex]
        guard let projectURL = currentSceneURL else { return }
        let base: Scene
        do {
            base = try project.loadBaseScene(forShot: replacement.id, relativeTo: projectURL)
        } catch {
            presentError("Could not open replacement shot", error.localizedDescription)
            return
        }

        _ = project.removeShot(activeShotID)
        episodeProject = project
        self.activeShotID = replacement.id
        applyDocument(replacement.sceneDocument, base: base, url: projectURL)
        isDirty = true
        updateTitle()
        statusMessage("Deleted shot; now viewing '\(replacement.name)'")
    }

    @objc private func previousShot() {
        guard let project = episodeProject, let activeShotID = activeShotID,
              let index = project.shots.firstIndex(where: { $0.id == activeShotID }),
              index > 0 else {
            statusMessage("There is no previous shot.", isError: true)
            return
        }
        switchToShot(project.shots[index - 1].id)
    }

    @objc private func nextShot() {
        guard let project = episodeProject, let activeShotID = activeShotID,
              let index = project.shots.firstIndex(where: { $0.id == activeShotID }),
              index + 1 < project.shots.count else {
            statusMessage("There is no next shot.", isError: true)
            return
        }
        switchToShot(project.shots[index + 1].id)
    }

    /// Saves to the current `.toonscene` when there is one, otherwise shows
    /// the save dialog. Returns true when the file was written.
    @discardableResult
    private func saveDocument(forceDialog: Bool) -> Bool {
        guard let doc = document else { return false }
        var targetURL = currentSceneURL
        if forceDialog || targetURL == nil {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [UTType(filenameExtension: "toonscene") ?? .json]
            if let currentURL = currentSceneURL {
                panel.directoryURL = currentURL.deletingLastPathComponent()
                panel.nameFieldStringValue = currentURL.lastPathComponent
            } else {
                panel.nameFieldStringValue = "\(doc.name).toonscene"
            }
            guard panel.runModal() == .OK, let url = panel.url else { return false }
            targetURL = url
        }
        guard let url = targetURL else { return false }
        do {
            try doc.save(to: url)
            currentSceneURL = url
            isDirty = false
            refreshLibrary()
            updateTitle()
            statusMessage("Saved \(url.path)")
            return true
        } catch {
            presentError("Could not save scene", error.localizedDescription)
            return false
        }
    }

    /// The scene with the stop-motion idle motion applied at the held pose
    /// for the current frame ("on twos" by default).
    private func animatedScene() -> Scene? {
        guard let doc = document, let base = baseScene else { return nil }
        let renderScene = doc.makeScene(base: base)
        guard doc.animationEnabled else { return renderScene }
        return animator.animatedScene(renderScene, time: timeline.steppedCurrentTime)
    }

    // MARK: - Viewport interaction

    private func viewportMouseDown(_ point: NSPoint) {
        guard let view = renderView, let doc = document, let base = baseScene else { return }
        let size = view.bounds.size
        guard size.width > 0, size.height > 0 else { return }
        let nx = Float(point.x / size.width)
        let ny = Float(1 - point.y / size.height)
        let aspect = Float(size.width / size.height)
        let scene = doc.makeScene(base: base)
        if let hit = ViewportMath.pick(
            scene: scene,
            camera: viewCamera(),
            aspect: aspect,
            normalizedX: nx,
            normalizedY: ny
        ) {
            selectHit(hit, doc: doc)
        }
        dragPushedUndo = false
        dragTarget = dragTargetForSelection()
    }

    private func selectHit(_ hit: ViewportPick, doc: SceneDocument) {
        let visibleObjects = doc.objects.filter(\.isVisible)
        if hit.instanceIndex < visibleObjects.count {
            editorPanel?.select(row: .object(visibleObjects[hit.instanceIndex].id))
            return
        }
        let visibleCharacters = doc.sceneCharacters.filter(\.isVisible)
        let characterIndex = hit.instanceIndex - visibleObjects.count
        if characterIndex >= 0, characterIndex < visibleCharacters.count {
            editorPanel?.select(row: .character(visibleCharacters[characterIndex].id))
        }
    }

    private func dragTargetForSelection() -> DragTarget {
        guard let selection = editorPanel?.currentSelection else { return .orbit }
        switch transformMode {
        case .select:
            return .orbit
        case .move:
            switch selection {
            case .object(let id): return .moveObject(id)
            case .character(let id): return .moveCharacter(id)
            default: return .orbit
            }
        case .rotate:
            switch selection {
            case .object(let id): return .rotateObject(id)
            case .character(let id):
                if let joint = editorPanel?.currentJointIndex {
                    return .rotateJoint(id, joint)
                }
                return .rotateCharacter(id)
            default: return .orbit
            }
        }
    }

    private func viewportMouseDragged(_ point: NSPoint, deltaX: Float, deltaY: Float) {
        guard let target = dragTarget else { return }
        switch target {
        case .orbit:
            guard !lookThroughCamera else { return }
            camera.orbit(deltaAzimuth: -deltaX * 0.01, deltaElevation: deltaY * 0.01)
            renderView?.needsDisplay = true
        case .moveObject, .rotateObject, .moveCharacter, .rotateCharacter, .rotateJoint:
            if !dragPushedUndo {
                pushUndo()
                dragPushedUndo = true
            }
            applyDrag(target: target, deltaX: deltaX, deltaY: deltaY)
        }
    }

    private func viewportMouseUp(_ point: NSPoint) {
        dragTarget = nil
        dragPushedUndo = false
    }

    private func applyDrag(target: DragTarget, deltaX: Float, deltaY: Float) {
        guard let view = renderView, var doc = document else { return }
        let previous = doc
        let frame = timeline.steppedCurrentFrame
        let viewHeight = Float(max(view.bounds.height, 1))
        let cam = viewCamera()
        let downY = -deltaY

        switch target {
        case .orbit:
            return
        case .moveObject(let id):
            guard let index = doc.objects.firstIndex(where: { $0.id == id }) else { return }
            let distance = cam.position().distance(to: doc.objects[index].position)
            let delta = ViewportMath.dragTranslation(
                deltaX: deltaX,
                deltaY: downY,
                camera: cam,
                viewportHeight: viewHeight,
                distance: distance
            )
            doc.objects[index].position = doc.objects[index].position + delta
            let edited = doc.applyingEdits(from: previous, atFrame: frame, interpolation: preferredInterpolation)
            document = edited
            installRenderScene(edited)
            editorPanel?.document = edited
        case .rotateObject(let id):
            guard let index = doc.objects.firstIndex(where: { $0.id == id }) else { return }
            let delta = ViewportMath.dragRotation(deltaX: deltaX, deltaY: downY)
            doc.objects[index].rotationDegrees = doc.objects[index].rotationDegrees + delta
            let edited = doc.applyingEdits(from: previous, atFrame: frame, interpolation: preferredInterpolation)
            document = edited
            installRenderScene(edited)
            editorPanel?.document = edited
        case .moveCharacter(let id):
            guard let index = doc.characterIndex(id) else { return }
            let distance = cam.position().distance(to: doc.characters![index].position)
            let delta = ViewportMath.dragTranslation(
                deltaX: deltaX,
                deltaY: downY,
                camera: cam,
                viewportHeight: viewHeight,
                distance: distance
            )
            doc.characters![index].position = doc.characters![index].position + delta
            document = doc
            installRenderScene(doc)
            editorPanel?.document = doc
        case .rotateCharacter(let id):
            guard let index = doc.characterIndex(id) else { return }
            let delta = ViewportMath.dragRotation(deltaX: deltaX, deltaY: downY)
            doc.characters![index].rotationDegrees = doc.characters![index].rotationDegrees + delta
            document = doc
            installRenderScene(doc)
            editorPanel?.document = doc
        case .rotateJoint(let id, let joint):
            guard let index = doc.characterIndex(id) else { return }
            let old = doc.characters![index].jointRotations.indices.contains(joint)
                ? doc.characters![index].jointRotations[joint]
                : .zero
            let delta = ViewportMath.dragRotation(deltaX: deltaX, deltaY: downY)
            doc.setCharacterJointRotation(characterID: id, jointIndex: joint, rotationDegrees: old + delta)
            document = doc
            installRenderScene(doc)
            editorPanel?.document = doc
        }
        markDirty()
        updateLabels()
        updateTimelineView()
        renderView?.needsDisplay = true
    }

    // MARK: - Camera and transform controls

    @objc private func toggleCameraView() {
        lookThroughCamera.toggle()
        cameraButton?.state = lookThroughCamera ? .on : .off
        cameraButton?.title = lookThroughCamera ? "Free View" : "Camera"
        renderView?.needsDisplay = true
        statusMessage(lookThroughCamera ? "Looking through the shot camera" : "Free view")
    }

    @objc private func frameShotAction() {
        guard var doc = document else { return }
        pushUndo()
        // Frame from the current view: the free view, or the shot camera
        // itself when the Camera button is on.
        let source = lookThroughCamera ? viewCamera() : camera
        let framed = doc.frameActiveCamera(from: source)
        document = doc
        installRenderScene(doc)
        editorPanel?.document = doc
        markDirty()
        updateLabels()
        updateTimelineView()
        renderView?.needsDisplay = true
        statusMessage("Framed shot camera '\(framed.name)' from the current view")
    }

    @objc private func transformModeChanged(_ sender: Any?) {
        let segment = modeControl?.selectedSegment ?? 0
        transformMode = TransformMode(rawValue: segment) ?? .select
    }

    // MARK: - Timeline and transport

    private func seekToFrame(_ frame: Int) {
        if timeline.isPlaying {
            timeline.pause()
            stopTimer()
        }
        timeline.seek(to: frame)
        frameDidChange()
    }

    /// Evaluates the document at the current stepped pose frame and refreshes
    /// the view. The same frame always gives the same pose. Seeking never
    /// moves the free orbit camera.
    private func frameDidChange() {
        guard let doc = document else { return }
        let poseFrame = timeline.steppedCurrentFrame
        let updated = doc.evaluated(atFrame: poseFrame)
        let documentChanged = updated != doc
        if documentChanged {
            document = updated
            installRenderScene(updated)
            editorPanel?.document = updated
        } else if let renderer = renderer {
            renderer.settings = doc.renderSettings
        }
        updateLabels()
        updateTimelineView()
        renderView?.needsDisplay = true
    }

    private func updateTimelineView() {
        guard let view = timelineView else { return }
        view.startFrame = timeline.startFrame
        view.endFrame = timeline.endFrame
        view.currentFrame = timeline.currentFrame
        view.steppedFrame = timeline.steppedCurrentFrame
        view.keyFrames = document?.allKeyframeFrames(targetID: selectedTargetID()) ?? []
    }

    private func updateLabels() {
        isUpdatingTimelineFields = true
        frameField?.stringValue = "\(timeline.currentFrame)"
        startField?.stringValue = "\(timeline.startFrame)"
        endField?.stringValue = "\(timeline.endFrame)"
        stepPopup?.selectItem(at: timeline.stepSize <= 1 ? 0 : 1)
        isUpdatingTimelineFields = false
        frameCountLabel?.stringValue = "of \(timeline.frameCount)"
        frameInfoLabel?.stringValue = String(
            format: "pose #%ld · on %lds (%.0f fps)",
            timeline.steppedCurrentFrame,
            timeline.stepSize,
            timeline.effectiveFPS
        )
        playButton?.title = timeline.isPlaying ? "Pause" : "Play"
    }

    @objc private func timelineFieldAction(_ sender: Any?) {
        applyTimelineFields()
    }

    @objc private func timelineTextEndEditing(_ notification: Notification) {
        guard let field = notification.object as? NSTextField,
              let id = field.identifier?.rawValue, id.hasPrefix("tl.") else { return }
        applyTimelineFields()
    }

    private func applyTimelineFields() {
        guard !isUpdatingTimelineFields, document != nil else { return }
        func clean(_ field: NSTextField?) -> Int? {
            guard let field = field else { return nil }
            let text = field.stringValue.trimmingCharacters(in: .whitespaces)
            return Int(text)
        }
        let requestedFrame = clean(frameField)
        let requestedStart = clean(startField)
        let requestedEnd = clean(endField)

        var newStart = timeline.startFrame
        var newEnd = timeline.endFrame
        if let start = requestedStart, start >= 0 { newStart = start }
        if let end = requestedEnd, end >= 0 { newEnd = end }
        let rangeChanged = newStart != timeline.startFrame || newEnd != timeline.endFrame
        if rangeChanged {
            pushUndo()
            timeline = Timeline(
                fps: timeline.fps,
                startFrame: newStart,
                endFrame: newEnd,
                currentFrame: timeline.currentFrame,
                stepSize: timeline.stepSize,
                stepOffset: timeline.stepOffset
            )
            document?.startFrame = timeline.startFrame
            document?.endFrame = timeline.endFrame
            markDirty()
        }
        var frameChanged = false
        if let frame = requestedFrame, frame >= 0, frame != timeline.currentFrame {
            timeline.seek(to: frame)
            frameChanged = true
        }
        guard rangeChanged || frameChanged else {
            updateLabels()
            updateTimelineView()
            return
        }
        frameDidChange()
    }

    @objc private func stepChanged(_ sender: Any?) {
        guard document != nil else { return }
        let newStep = stepPopup?.indexOfSelectedItem == 0 ? 1 : 2
        guard newStep != timeline.stepSize else { return }
        pushUndo()
        timeline = Timeline(
            fps: timeline.fps,
            startFrame: timeline.startFrame,
            endFrame: timeline.endFrame,
            currentFrame: timeline.currentFrame,
            stepSize: newStep,
            stepOffset: timeline.stepOffset
        )
        document?.stepSize = newStep
        markDirty()
        frameDidChange()
    }

    @objc private func interpolationChanged(_ sender: Any?) {
        let index = interpolationPopup?.indexOfSelectedItem ?? 0
        let cases = KeyInterpolation.allCases
        preferredInterpolation = cases.indices.contains(index) ? cases[index] : .constant
        guard var doc = document, let targetID = selectedTargetID() else { return }
        let frame = timeline.steppedCurrentFrame
        let hadKey = doc.allKeyframeFrames(targetID: targetID).contains(frame)
        if hadKey {
            pushUndo()
            doc.setInterpolationForKeys(targetID: targetID, frame: frame, interpolation: preferredInterpolation)
            applyAnimationDocument(doc)
            statusMessage("Set keys at frame \(frame) to \(preferredInterpolation.displayName)")
        } else {
            statusMessage("New keys will use \(preferredInterpolation.displayName)")
        }
    }

    @objc private func addKeyframeAction() {
        guard var doc = document else { return }
        guard let targetID = selectedTargetID() else {
            statusMessage("Select an object, camera or light first to add a key.", isError: true)
            return
        }
        if case .character? = editorPanel?.currentSelection {
            statusMessage("Select a joint rotation and use Capture Pose to store a character pose.", isError: true)
            return
        }
        let frame = timeline.steppedCurrentFrame
        var added = 0
        for channel in doc.channels(forTarget: targetID) {
            guard let value = doc.animationValue(targetID: targetID, channel: channel) else { continue }
            let interpolation = doc.interpolation(targetID: targetID, channel: channel, frame: frame)
                ?? preferredInterpolation
            doc.setKeyframe(
                targetID: targetID,
                channel: channel,
                frame: frame,
                value: value,
                interpolation: interpolation
            )
            added += 1
        }
        guard added > 0 else {
            statusMessage("The selection cannot be keyframed.", isError: true)
            return
        }
        pushUndo()
        applyAnimationDocument(doc)
        statusMessage("Added \(added) keys at frame \(frame) (\(preferredInterpolation.displayName))")
    }

    @objc private func removeKeyframeAction() {
        guard var doc = document else { return }
        guard let targetID = selectedTargetID() else {
            statusMessage("Select an object, camera or light first to remove a key.", isError: true)
            return
        }
        let frame = timeline.steppedCurrentFrame
        if case .character? = editorPanel?.currentSelection {
            guard doc.hasAnyKeyframes(targetID: targetID), doc.allKeyframeFrames(targetID: targetID).contains(frame) else {
                statusMessage("No captured pose at frame \(frame) for the selection.", isError: true)
                return
            }
            pushUndo()
            doc.removeKeyframes(targetID: targetID, frame: frame)
            applyAnimationDocument(doc)
            statusMessage("Removed pose at frame \(frame)")
            return
        }
        guard doc.hasAnyKeyframes(targetID: targetID), doc.allKeyframeFrames(targetID: targetID).contains(frame) else {
            statusMessage("No key at frame \(frame) for the selection.", isError: true)
            return
        }
        pushUndo()
        doc.removeKeyframes(targetID: targetID, frame: frame)
        applyAnimationDocument(doc)
        statusMessage("Removed keys at frame \(frame)")
    }

    // MARK: - Characters and library

    @objc private func capturePoseAction() {
        guard case .character(let id)? = editorPanel?.currentSelection else {
            statusMessage("Select a character first to capture a pose.", isError: true)
            return
        }
        capturePose(characterID: id)
    }

    private func capturePose(characterID: UUID) {
        guard var doc = document, let index = doc.characterIndex(characterID) else { return }
        let frame = timeline.steppedCurrentFrame
        let existing = doc.characters![index].poseKeyframes?.first(where: { $0.frame == frame })?.interpolation
        pushUndo()
        doc.captureCharacterPose(
            characterID: characterID,
            frame: frame,
            interpolation: existing ?? preferredInterpolation
        )
        applyAnimationDocument(doc)
        statusMessage("Captured pose at frame \(frame) (\((existing ?? preferredInterpolation).displayName))")
    }

    private func refreshLibrary() {
        let bundledLibrary = Bundle.main.resourceURL?.appendingPathComponent("library", isDirectory: true)
        let folders = PropLibrary.defaultFolders(sceneURL: currentSceneURL, resourceFolder: bundledLibrary)
        let items = PropLibrary.scan(folders: folders)
        editorPanel?.setPropLibraryItems(items)
    }

    @objc private func importGLB() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [UTType(filenameExtension: "glb") ?? .data]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        addGLB(at: url)
    }

    /// Imports a `.glb` prop or rigged character and places it at the camera
    /// target. Rigged files become characters with a joint tree.
    private func addGLB(at url: URL) {
        guard var doc = document, var base = baseScene else { return }
        let extra: Scene
        do {
            extra = try GLBLoader.load(contentsOf: url)
        } catch {
            presentError("Could not load model", error.localizedDescription)
            return
        }
        pushUndo()
        let name = url.deletingPathExtension().lastPathComponent
        let placement = camera.target
        let added = doc.addAsset(
            from: extra,
            baseScene: &base,
            name: name,
            glbPath: url.path,
            placement: placement
        )
        baseScene = base
        let evaluated = doc.evaluated(atFrame: timeline.steppedCurrentFrame)
        document = evaluated
        editorPanel?.skeletons = base.skeletons
        editorPanel?.document = evaluated
        if let characterID = added.characterID {
            editorPanel?.select(row: .character(characterID))
        } else if let objectID = added.objectIDs.first {
            editorPanel?.select(row: .object(objectID))
        }
        installRenderScene(evaluated)
        markDirty()
        updateLabels()
        updateTimelineView()
        renderView?.needsDisplay = true
        let kind = added.characterID != nil ? "character" : "prop"
        statusMessage("Added \(kind) '\(name)' at the camera target")
    }

    @objc private func clearTimelineAction() {
        guard var doc = document else { return }
        guard doc.hasTimelineContent else {
            statusMessage("The timeline is already empty.")
            return
        }
        pushUndo()
        doc.clearTimeline()
        applyAnimationDocument(doc)
        statusMessage("Cleared the timeline")
    }

    @objc private func setKeysConstantAction() {
        setKeysInterpolation(.constant)
    }

    @objc private func setKeysLinearAction() {
        setKeysInterpolation(.linear)
    }

    @objc private func setKeysEaseAction() {
        setKeysInterpolation(.ease)
    }

    private func setKeysInterpolation(_ interpolation: KeyInterpolation) {
        preferredInterpolation = interpolation
        let cases = KeyInterpolation.allCases
        if let index = cases.firstIndex(of: interpolation) {
            interpolationPopup?.selectItem(at: index)
        }
        guard var doc = document, let targetID = selectedTargetID() else { return }
        let frame = timeline.steppedCurrentFrame
        guard doc.allKeyframeFrames(targetID: targetID).contains(frame) else {
            statusMessage("No key at frame \(frame) for the selection.")
            return
        }
        pushUndo()
        doc.setInterpolationForKeys(targetID: targetID, frame: frame, interpolation: interpolation)
        applyAnimationDocument(doc)
        statusMessage("Set keys at frame \(frame) to \(interpolation.displayName)")
    }

    // MARK: - About and updates

    @objc private func showAbout() {
        let alert = NSAlert()
        alert.messageText = ToonStudioVersion.displayString
        alert.informativeText = "Claymation animation studio for SAKERTON.\nVersion \(ToonStudioVersion.version) (build \(ToonStudioVersion.build))\nhttps://github.com/dylanwells120-png/toon-renderer"
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    private func showAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .informational
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    /// The bundled helper script, or the one in the local repo while running
    /// from `swift run`.
    private func updateHelperURL() -> URL? {
        if let url = Bundle.main.resourceURL?.appendingPathComponent("update.sh"),
           FileManager.default.fileExists(atPath: url.path) {
            return url
        }
        let fallback = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Developer/toon-renderer/scripts/app_update.sh")
        if FileManager.default.fileExists(atPath: fallback.path) {
            return fallback
        }
        return nil
    }

    private func runUpdateHelper(arguments: [String], completion: @escaping (Int32, String) -> Void) {
        guard let helper = updateHelperURL() else {
            completion(1, "ERROR: the update helper script was not found.")
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = [helper.path] + arguments
            process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            var output = ""
            var status: Int32 = 1
            do {
                try process.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                status = process.terminationStatus
                output = String(decoding: data, as: UTF8.self)
            } catch {
                output = "ERROR: could not run the update helper: \(error.localizedDescription)"
            }
            let finalOutput = output
            DispatchQueue.main.async {
                completion(status, finalOutput)
            }
        }
    }

    private func showUpdateSheet(_ message: String) {
        statusMessage(message)
        guard let parent = window else { return }
        if let existing = updateSheet {
            updateSheetLabel?.stringValue = message
            existing.display()
            return
        }
        let sheet = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 110),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        sheet.title = "Toon Studio Update"
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 360, height: 110))
        let label = NSTextField(labelWithString: message)
        label.frame = NSRect(x: 20, y: 66, width: 320, height: 24)
        label.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        label.alignment = .center
        let spinner = NSProgressIndicator(frame: NSRect(x: 160, y: 24, width: 40, height: 28))
        spinner.style = .spinning
        spinner.isIndeterminate = true
        spinner.startAnimation(nil)
        content.addSubview(label)
        content.addSubview(spinner)
        sheet.contentView = content
        updateSheet = sheet
        updateSheetLabel = label
        updateSpinner = spinner
        parent.beginSheet(sheet, completionHandler: nil)
    }

    private func hideUpdateSheet() {
        guard let sheet = updateSheet else { return }
        updateSpinner?.stopAnimation(nil)
        window?.endSheet(sheet)
        sheet.orderOut(nil)
        updateSheet = nil
        updateSheetLabel = nil
        updateSpinner = nil
    }

    /// Checks main on GitHub quietly after launch. Shows an alert only when a
    /// newer commit exists. Network errors are ignored here.
    private func checkForUpdatesAutomatically() {
        guard ProcessInfo.processInfo.environment["TOON_SKIP_AUTO_UPDATE"] != "1" else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self = self else { return }
            self.runUpdateHelper(arguments: ["--check"]) { [weak self] status, output in
                guard let self = self, status == 0 else { return }
                guard let line = output.split(separator: "\n")
                    .map(String.init)
                    .first(where: { $0.hasPrefix("UPDATE_AVAILABLE") }) else { return }
                let sha = line.replacingOccurrences(of: "UPDATE_AVAILABLE", with: "")
                    .trimmingCharacters(in: .whitespaces)
                let alert = NSAlert()
                alert.messageText = "Update available"
                alert.informativeText = "A newer version of Toon Studio is on main (commit \(sha)). Update Now pulls the latest code, builds the app and restarts it."
                alert.addButton(withTitle: "Update Now")
                alert.addButton(withTitle: "Later")
                if alert.runModal() == .alertFirstButtonReturn {
                    self.checkForUpdatesAction()
                }
            }
        }
    }

    @objc private func checkForUpdatesAction() {
        guard confirmDiscardIfNeeded() else { return }
        showUpdateSheet("Updating…")
        runUpdateHelper(arguments: []) { [weak self] status, output in
            guard let self = self else { return }
            self.hideUpdateSheet()
            let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
            if status == 0 && trimmed.contains("ALREADY_UP_TO_DATE") {
                self.statusMessage("Already up to date")
                self.showAlert(title: "Already up to date", message: "Toon Studio is on the newest main (v\(ToonStudioVersion.version)).")
                return
            }
            if status == 0 && trimmed.contains("RELAUNCHED") {
                self.statusMessage("Updated. Relaunching Toon Studio…")
                // The helper already opened the new app bundle.
                self.isDirty = false
                NSApp.terminate(nil)
                return
            }
            if status == 0 && trimmed.contains("UPDATED") {
                self.statusMessage("Updated")
                self.showAlert(title: "Updated", message: "Toon Studio was updated. Open it again from ~/Applications.")
                return
            }
            let detail = trimmed.isEmpty ? "The updater exited with status \(status)." : String(trimmed.suffix(800))
            self.statusMessage("Update failed", isError: true)
            self.showAlert(title: "Update failed", message: detail)
        }
    }

    @objc private func installUpdateFromFolderAction() {
        guard confirmDiscardIfNeeded() else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.treatsFilePackagesAsDirectories = false
        panel.message = "Choose a folder that holds Toon Studio.app, or choose a Toon Studio.app build."
        panel.prompt = "Install"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        showUpdateSheet("Installing update…")
        runUpdateHelper(arguments: ["--install-from", url.path]) { [weak self] status, output in
            guard let self = self else { return }
            self.hideUpdateSheet()
            let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
            if status == 0 && trimmed.contains("RELAUNCHED") {
                self.statusMessage("Installed update. Relaunching Toon Studio…")
                self.isDirty = false
                NSApp.terminate(nil)
                return
            }
            if status == 0 && trimmed.contains("INSTALLED_FROM") {
                self.statusMessage("Update installed")
                self.showAlert(title: "Update installed", message: "The new app is in ~/Applications. Open Toon Studio again.")
                return
            }
            let detail = trimmed.isEmpty ? "The installer exited with status \(status)." : String(trimmed.suffix(800))
            self.statusMessage("Update failed", isError: true)
            self.showAlert(title: "Update failed", message: detail)
        }
    }

    // MARK: - Transport controls

    @objc private func togglePlayback() {
        timeline.togglePlayback()
        if timeline.isPlaying {
            startTimer()
        } else {
            stopTimer()
        }
        updateLabels()
    }

    @objc private func stepBackward() {
        timeline.step(by: -1)
        frameDidChange()
    }

    @objc private func stepForward() {
        timeline.step(by: 1)
        frameDidChange()
    }

    @objc private func jumpToStart() {
        seekToFrame(timeline.startFrame)
    }

    @objc private func jumpToEnd() {
        seekToFrame(timeline.endFrame)
    }

    @objc private func resetView() {
        guard let doc = document, let base = baseScene else { return }
        camera = makeOrbitCamera(doc: doc, base: base)
        renderView?.needsDisplay = true
    }

    /// Folder for Render Frame output: `out/` next to the scene file, or
    /// `out/` in the launch folder when the scene is not saved yet.
    private func renderOutputDirectory() -> URL {
        if let url = currentSceneURL {
            return url.deletingLastPathComponent().appendingPathComponent("out", isDirectory: true)
        }
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("out", isDirectory: true)
    }

    @objc private func renderCurrentFrame() {
        guard let animated = animatedScene(), let renderer = renderer,
              let doc = document, let base = baseScene else { return }
        let frame = timeline.currentFrame
        let outputURL = renderOutputDirectory()
            .appendingPathComponent(String(format: "frame_%04ld.png", frame))
        let width = doc.width
        let height = doc.height
        let style = doc.style.rawValue
        // Render Frame always uses the active shot camera, never the free view.
        let shotCamera = doc.shotCamera(sceneCenter: base.bounds.center)
        do {
            try FrameExporter.writePNG(
                scene: animated,
                camera: shotCamera,
                width: width,
                height: height,
                to: outputURL,
                settings: renderer.settings
            )
            let cameraName = doc.activeCamera?.name ?? "Default View"
            statusMessage("Saved \(outputURL.path) (\(width)×\(height), \(style), camera '\(cameraName)')")
        } catch {
            statusMessage("Render failed: \(error.localizedDescription)", isError: true)
        }
    }

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self else { return event }
            if self.window?.firstResponder is NSTextView {
                return event
            }
            switch event.keyCode {
            case 49: // Space
                self.togglePlayback()
                return nil
            case 123: // Left arrow
                self.stepBackward()
                return nil
            case 124: // Right arrow
                self.stepForward()
                return nil
            case 15: // R
                self.renderCurrentFrame()
                return nil
            case 40: // K
                if event.modifierFlags.contains(.shift) {
                    self.removeKeyframeAction()
                } else {
                    self.addKeyframeAction()
                }
                return nil
            default:
                return event
            }
        }
    }

    // MARK: - Playback timer

    private func startTimer() {
        stopTimer()
        lastTickTime = CACurrentMediaTime()
        let timer = Timer(
            timeInterval: 1.0 / 60.0,
            target: self,
            selector: #selector(tick(_:)),
            userInfo: nil,
            repeats: true
        )
        RunLoop.main.add(timer, forMode: .common)
        playTimer = timer
    }

    private func stopTimer() {
        playTimer?.invalidate()
        playTimer = nil
    }

    @objc private func tick(_ timer: Timer) {
        let now = CACurrentMediaTime()
        let delta = now - lastTickTime
        lastTickTime = now
        let beforeFrame = timeline.currentFrame
        let beforePose = timeline.steppedCurrentFrame
        timeline.advance(bySeconds: delta)
        if timeline.currentFrame != beforeFrame {
            if timeline.steppedCurrentFrame != beforePose {
                frameDidChange()
            } else {
                updateLabels()
                updateTimelineView()
            }
        }
    }

    // MARK: - MTKViewDelegate

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        view.needsDisplay = true
    }

    func draw(in view: MTKView) {
        guard let renderer = renderer,
              let queue = commandQueue,
              let animated = animatedScene(),
              view.drawableSize.width > 0,
              view.drawableSize.height > 0,
              let pass = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let commandBuffer = queue.makeCommandBuffer() else {
            return
        }
        let width = Int(view.drawableSize.width)
        let height = Int(view.drawableSize.height)
        do {
            try renderer.render(
                commandBuffer: commandBuffer,
                scene: animated,
                camera: viewCamera(),
                width: width,
                height: height,
                targetPass: pass
            )
        } catch {
            statusMessage("Render failed: \(error.localizedDescription)", isError: true)
            return
        }
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }
}
#endif
