#if os(macOS)
import AppKit
import Metal
import MetalKit
import QuartzCore
import UniformTypeIdentifiers
import ToonCore
import ToonMetal

/// Owns the studio window: scene editor sidebar, Metal preview, timeline
/// strip and the editable scene document.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, MTKViewDelegate {
    private let options: CLIOptions
    private let animator: StopMotionAnimator

    /// Geometry loaded from the `.glb` file. Meshes stay fixed; objects in the
    /// document place them.
    private var baseScene: Scene?
    private var document: SceneDocument?
    private var currentSceneURL: URL?

    private var renderer: MetalRenderer?
    private var commandQueue: MTLCommandQueue?
    private var camera: OrbitCamera = OrbitCamera(target: .zero, azimuth: 0.55, elevation: 0.22, distance: 5)
    private var timeline = Timeline()
    private var preferredInterpolation: KeyInterpolation = .ease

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
                let url = URL(fileURLWithPath: options.glbPath)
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

    // MARK: - Menu

    private func installMenu() {
        let mainMenu = NSMenu()

        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appItem.submenu = appMenu
        appMenu.addItem(withTitle: "About Toon Studio", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Toon Studio", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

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
        // Top toolbar: file actions, key controls, interpolation, title
        let toolbar = NSStackView()
        toolbar.orientation = .horizontal
        toolbar.alignment = .centerY
        toolbar.spacing = 8
        toolbar.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        toolbar.translatesAutoresizingMaskIntoConstraints = false

        let openButton = NSButton(title: "Open Scene…", target: self, action: #selector(openScene))
        openButton.bezelStyle = .rounded
        let saveButton = NSButton(title: "Save Scene…", target: self, action: #selector(saveScene))
        saveButton.bezelStyle = .rounded

        let addKeyButton = NSButton(title: "Add Key", target: self, action: #selector(addKeyframeAction))
        addKeyButton.bezelStyle = .rounded
        let removeKeyButton = NSButton(title: "Remove Key", target: self, action: #selector(removeKeyframeAction))
        removeKeyButton.bezelStyle = .rounded
        let capturePoseButton = NSButton(title: "Capture Pose", target: self, action: #selector(capturePoseAction))
        capturePoseButton.bezelStyle = .rounded
        let clearButton = NSButton(title: "Clear Timeline", target: self, action: #selector(clearTimelineAction))
        clearButton.bezelStyle = .rounded

        let interpolationLabel = NSTextField(labelWithString: "Interpolation")
        interpolationLabel.font = NSFont.systemFont(ofSize: 11)
        interpolationLabel.textColor = .secondaryLabelColor
        let interpolationPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        interpolationPopup.addItems(withTitles: ["Ease", "Linear"])
        interpolationPopup.selectItem(at: preferredInterpolation == .ease ? 0 : 1)
        interpolationPopup.target = self
        interpolationPopup.action = #selector(interpolationChanged(_:))
        interpolationPopup.widthAnchor.constraint(equalToConstant: 90).isActive = true
        self.interpolationPopup = interpolationPopup

        let titleLabel = NSTextField(labelWithString: "")
        titleLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        titleLabel.textColor = .secondaryLabelColor
        titleLabel.lineBreakMode = .byTruncatingMiddle
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        self.titleLabel = titleLabel

        toolbar.addArrangedSubview(openButton)
        toolbar.addArrangedSubview(saveButton)
        toolbar.addArrangedSubview(addKeyButton)
        toolbar.addArrangedSubview(removeKeyButton)
        toolbar.addArrangedSubview(capturePoseButton)
        toolbar.addArrangedSubview(clearButton)
        toolbar.addArrangedSubview(interpolationLabel)
        toolbar.addArrangedSubview(interpolationPopup)
        toolbar.addArrangedSubview(titleLabel)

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
        view.onOrbit = { [weak self] deltaX, deltaY in
            guard let self = self else { return }
            self.camera.orbit(deltaAzimuth: -deltaX * 0.01, deltaElevation: deltaY * 0.01)
            self.renderView?.needsDisplay = true
        }
        view.onZoom = { [weak self] delta in
            guard let self = self else { return }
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

        let statusText = NSTextField(labelWithString: "Select an object to edit. K: add key · ⇧K: remove key")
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
        var result: OrbitCamera
        if let sceneCamera = doc.activeCamera {
            result = sceneCamera.orbitCamera(sceneCenter: base.bounds.center)
        } else {
            result = OrbitCamera.defaultView(for: base.bounds)
        }
        result.fstop = doc.fstop
        result.dofEnabled = doc.dofEnabled
        return result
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

    private func editorDidChange(_ newDocument: SceneDocument, cameraAffected: Bool) {
        guard let previous = document, let base = baseScene else { return }
        let poseFrame = timeline.steppedCurrentFrame
        let edited = newDocument.applyingEdits(
            from: previous,
            atFrame: poseFrame,
            interpolation: preferredInterpolation
        )
        let oldActiveCamera = previous.activeCamera
        let cameraFollowsKeys = edited.activeCamera.map { edited.hasAnyKeyframes(targetID: $0.id) } ?? false
        let cameraNeedsReset = (cameraAffected && oldActiveCamera != edited.activeCamera)
            || (cameraFollowsKeys && oldActiveCamera != edited.activeCamera)

        document = edited
        installRenderScene(edited)
        if cameraNeedsReset {
            camera = makeOrbitCamera(doc: edited, base: base)
        }
        if edited != newDocument {
            editorPanel?.document = edited
        }
        updateTitle()
        updateLabels()
        updateTimelineView()
        renderView?.needsDisplay = true
    }

    /// Pushes a document edit that came from the timeline/key buttons.
    private func applyAnimationDocument(_ newDocument: SceneDocument) {
        let evaluated = newDocument.evaluated(atFrame: timeline.steppedCurrentFrame)
        let changed = evaluated != document
        document = evaluated
        if let base = baseScene {
            installRenderScene(evaluated)
            if let cameraAsset = evaluated.activeCamera, evaluated.hasAnyKeyframes(targetID: cameraAsset.id) {
                camera = makeOrbitCamera(doc: evaluated, base: base)
            }
        }
        if changed {
            editorPanel?.document = evaluated
        }
        updateTitle()
        updateLabels()
        updateTimelineView()
        renderView?.needsDisplay = true
    }

    private func updateTitle() {
        guard let doc = document else { return }
        let fileName = URL(fileURLWithPath: doc.glbPath).lastPathComponent
        window?.title = "Toon Studio — \(doc.name) [\(doc.style.rawValue)]"
        titleLabel?.stringValue = "\(doc.name) · \(fileName) · \(doc.objects.count) objects"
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

    @objc private func openScene() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [UTType(filenameExtension: "toonscene") ?? .json, .json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let doc = try SceneDocument.load(from: url)
            let base = try doc.loadBaseScene(relativeTo: url)
            applyDocument(doc, base: base, url: url)
            statusMessage("Opened \(url.lastPathComponent)")
        } catch {
            presentError("Could not open scene", error.localizedDescription)
        }
    }

    @objc private func saveScene() {
        guard let doc = document else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "toonscene") ?? .json]
        if let currentURL = currentSceneURL {
            panel.directoryURL = currentURL.deletingLastPathComponent()
            panel.nameFieldStringValue = currentURL.lastPathComponent
        } else {
            panel.nameFieldStringValue = "\(doc.name).toonscene"
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try doc.save(to: url)
            currentSceneURL = url
            refreshLibrary()
            statusMessage("Saved \(url.path)")
        } catch {
            presentError("Could not save scene", error.localizedDescription)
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
    /// the view. The same frame always gives the same pose.
    private func frameDidChange() {
        guard let doc = document, let base = baseScene else { return }
        let poseFrame = timeline.steppedCurrentFrame
        let updated = doc.evaluated(atFrame: poseFrame)
        let documentChanged = updated != doc
        if documentChanged {
            document = updated
            installRenderScene(updated)
            if let cameraAsset = updated.activeCamera, updated.hasAnyKeyframes(targetID: cameraAsset.id) {
                camera = makeOrbitCamera(doc: updated, base: base)
            }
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
        timeline = Timeline(
            fps: timeline.fps,
            startFrame: timeline.startFrame,
            endFrame: timeline.endFrame,
            currentFrame: timeline.currentFrame,
            stepSize: newStep,
            stepOffset: timeline.stepOffset
        )
        document?.stepSize = newStep
        frameDidChange()
    }

    @objc private func interpolationChanged(_ sender: Any?) {
        preferredInterpolation = interpolationPopup?.indexOfSelectedItem == 1 ? .linear : .ease
        guard var doc = document, let targetID = selectedTargetID() else { return }
        let frame = timeline.steppedCurrentFrame
        let hadKey = doc.allKeyframeFrames(targetID: targetID).contains(frame)
        if hadKey {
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
            doc.removeKeyframes(targetID: targetID, frame: frame)
            applyAnimationDocument(doc)
            statusMessage("Removed pose at frame \(frame)")
            return
        }
        guard doc.hasAnyKeyframes(targetID: targetID), doc.allKeyframeFrames(targetID: targetID).contains(frame) else {
            statusMessage("No key at frame \(frame) for the selection.", isError: true)
            return
        }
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
        doc.captureCharacterPose(
            characterID: characterID,
            frame: frame,
            interpolation: existing ?? preferredInterpolation
        )
        applyAnimationDocument(doc)
        statusMessage("Captured pose at frame \(frame) (\((existing ?? preferredInterpolation).displayName))")
    }

    private func refreshLibrary() {
        let folders = PropLibrary.defaultFolders(sceneURL: currentSceneURL)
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
        updateTitle()
        updateLabels()
        updateTimelineView()
        renderView?.needsDisplay = true
        let kind = added.characterID != nil ? "character" : "prop"
        statusMessage("Added \(kind) '\(name)' at the camera target")
    }

    @objc private func clearTimelineAction() {
        guard var doc = document else { return }
        guard !doc.animationTracks.isEmpty else {
            statusMessage("The timeline is already empty.")
            return
        }
        doc.clearTimeline()
        applyAnimationDocument(doc)
        statusMessage("Cleared the timeline")
    }

    @objc private func setKeysLinearAction() {
        setKeysInterpolation(.linear)
    }

    @objc private func setKeysEaseAction() {
        setKeysInterpolation(.ease)
    }

    private func setKeysInterpolation(_ interpolation: KeyInterpolation) {
        preferredInterpolation = interpolation
        interpolationPopup?.selectItem(at: interpolation == .ease ? 0 : 1)
        guard var doc = document, let targetID = selectedTargetID() else { return }
        let frame = timeline.steppedCurrentFrame
        guard doc.allKeyframeFrames(targetID: targetID).contains(frame) else {
            statusMessage("No key at frame \(frame) for the selection.")
            return
        }
        doc.setInterpolationForKeys(targetID: targetID, frame: frame, interpolation: interpolation)
        applyAnimationDocument(doc)
        statusMessage("Set keys at frame \(frame) to \(interpolation.displayName)")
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

    @objc private func renderCurrentFrame() {
        guard let animated = animatedScene(), let renderer = renderer else { return }
        let frame = timeline.currentFrame
        let outputURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("out", isDirectory: true)
            .appendingPathComponent(String(format: "frame_%04ld.png", frame))
        let width = document?.width ?? options.width
        let height = document?.height ?? options.height
        let style = document?.style.rawValue ?? options.style.rawValue
        do {
            try FrameExporter.writePNG(
                scene: animated,
                camera: camera,
                width: width,
                height: height,
                to: outputURL,
                settings: renderer.settings
            )
            statusMessage("Saved \(outputURL.path) (\(width)×\(height), \(style))")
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
                camera: camera,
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
