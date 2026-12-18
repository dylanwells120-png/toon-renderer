#if os(macOS)
import AppKit
import Metal
import MetalKit
import QuartzCore
import UniformTypeIdentifiers
import ToonCore
import ToonMetal

/// Owns the studio window: scene editor sidebar, Metal preview, timeline and
/// the editable scene document.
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

    private var window: NSWindow?
    private var renderView: RenderView?
    private var editorPanel: SceneEditorPanel?
    private var titleLabel: NSTextField?
    private var frameLabel: NSTextField?
    private var statusLabel: NSTextField?
    private var playButton: NSButton?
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
                let glbURL = doc.resolveGLBURL(relativeTo: url)
                let base = try GLBLoader.load(contentsOf: glbURL)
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

        let renderScene = loadedDocument.makeScene(base: loadedBase)
        let metalRenderer: MetalRenderer
        do {
            metalRenderer = try MetalRenderer(
                device: device,
                scene: renderScene,
                settings: loadedDocument.renderSettings
            )
        } catch {
            presentFatalError("Could not start the renderer", error.localizedDescription)
            return
        }

        baseScene = loadedBase
        document = loadedDocument
        currentSceneURL = loadedURL
        renderer = metalRenderer
        commandQueue = queue
        camera = makeOrbitCamera(doc: loadedDocument, base: loadedBase)
        timeline = makeTimeline(for: loadedDocument, currentFrame: options.frame)

        buildWindow(device: device, renderer: metalRenderer, document: loadedDocument)
        installKeyMonitor()
        updateTitle()
        updateLabels()
        renderView?.needsDisplay = true
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        stopTimer()
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    // MARK: - Window

    private func buildWindow(device: MTLDevice, renderer: MetalRenderer, document: SceneDocument) {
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

        let titleLabel = NSTextField(labelWithString: "")
        titleLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        titleLabel.textColor = .secondaryLabelColor
        titleLabel.lineBreakMode = .byTruncatingMiddle
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        self.titleLabel = titleLabel

        toolbar.addArrangedSubview(openButton)
        toolbar.addArrangedSubview(saveButton)
        toolbar.addArrangedSubview(titleLabel)

        let panel = SceneEditorPanel()
        panel.document = document
        panel.translatesAutoresizingMaskIntoConstraints = false
        panel.onChange = { [weak self] newDocument, cameraAffected in
            self?.editorDidChange(newDocument, cameraAffected: cameraAffected)
        }
        editorPanel = panel

        // Bottom playback bar
        let controlBar = NSStackView()
        controlBar.orientation = .horizontal
        controlBar.alignment = .centerY
        controlBar.spacing = 8
        controlBar.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        controlBar.translatesAutoresizingMaskIntoConstraints = false

        let play = NSButton(title: "Play", target: self, action: #selector(togglePlayback))
        play.bezelStyle = .rounded
        let back = NSButton(title: "◀ Frame", target: self, action: #selector(stepBackward))
        back.bezelStyle = .rounded
        let forward = NSButton(title: "Frame ▶", target: self, action: #selector(stepForward))
        forward.bezelStyle = .rounded
        let render = NSButton(title: "Render Frame", target: self, action: #selector(renderCurrentFrame))
        render.bezelStyle = .rounded
        let reset = NSButton(title: "Reset View", target: self, action: #selector(resetView))
        reset.bezelStyle = .rounded
        playButton = play

        let frameLabel = NSTextField(labelWithString: "")
        frameLabel.font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        frameLabel.setContentHuggingPriority(.required, for: .horizontal)
        self.frameLabel = frameLabel

        let statusText = NSTextField(labelWithString: "Pick an object in the list to edit it. Drag: orbit · Scroll: zoom · Space: play/pause · ←/→: step · R: render")
        statusText.textColor = .secondaryLabelColor
        statusText.lineBreakMode = .byTruncatingTail
        statusText.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        self.statusLabel = statusText

        controlBar.addArrangedSubview(play)
        controlBar.addArrangedSubview(back)
        controlBar.addArrangedSubview(forward)
        controlBar.addArrangedSubview(frameLabel)
        controlBar.addArrangedSubview(render)
        controlBar.addArrangedSubview(reset)
        controlBar.addArrangedSubview(statusText)

        let view = RenderView(frame: NSRect(x: 0, y: 0, width: 1060, height: 700), device: device)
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

        let root = NSView(frame: NSRect(x: 0, y: 0, width: 1400, height: 860))
        root.addSubview(toolbar)
        root.addSubview(panel)
        root.addSubview(view)
        root.addSubview(controlBar)
        NSLayoutConstraint.activate([
            toolbar.topAnchor.constraint(equalTo: root.topAnchor),
            toolbar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            toolbar.trailingAnchor.constraint(equalTo: root.trailingAnchor),

            panel.topAnchor.constraint(equalTo: toolbar.bottomAnchor),
            panel.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            panel.widthAnchor.constraint(equalToConstant: 340),
            panel.bottomAnchor.constraint(equalTo: controlBar.topAnchor),

            view.topAnchor.constraint(equalTo: toolbar.bottomAnchor),
            view.leadingAnchor.constraint(equalTo: panel.trailingAnchor),
            view.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            view.bottomAnchor.constraint(equalTo: controlBar.topAnchor),

            controlBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            controlBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            controlBar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1400, height: 860),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.contentView = root
        window.setContentSize(NSSize(width: 1400, height: 860))
        window.contentMinSize = NSSize(width: 960, height: 560)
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
        statusLabel?.stringValue = "\(title): \(message)"
        statusLabel?.textColor = .systemRed
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    // MARK: - Document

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

    private func applyDocument(_ newDocument: SceneDocument, base: Scene, url: URL?) {
        stopTimer()
        baseScene = base
        document = newDocument
        currentSceneURL = url
        if let renderer = renderer {
            let renderScene = newDocument.makeScene(base: base)
            renderer.scene = renderScene
            renderer.settings = newDocument.renderSettings
            renderView?.clearColor = renderer.clearColor
        }
        camera = makeOrbitCamera(doc: newDocument, base: base)
        timeline = makeTimeline(for: newDocument, currentFrame: timeline.currentFrame)
        editorPanel?.document = newDocument
        updateTitle()
        updateLabels()
        renderView?.needsDisplay = true
    }

    private func editorDidChange(_ newDocument: SceneDocument, cameraAffected: Bool) {
        let cameraNeedsReset = cameraAffected && document?.activeCamera != newDocument.activeCamera
        document = newDocument
        if let base = baseScene, let renderer = renderer {
            let renderScene = newDocument.makeScene(base: base)
            renderer.scene = renderScene
            renderer.settings = newDocument.renderSettings
            renderView?.clearColor = renderer.clearColor
            if cameraNeedsReset || document?.activeCamera == nil {
                camera = makeOrbitCamera(doc: newDocument, base: base)
            }
        }
        updateTitle()
        updateLabels()
        renderView?.needsDisplay = true
    }

    private func updateTitle() {
        guard let doc = document else { return }
        let fileName = URL(fileURLWithPath: doc.glbPath).lastPathComponent
        window?.title = "Toon Studio — \(doc.name) [\(doc.style.rawValue)]"
        titleLabel?.stringValue = "\(doc.name) · \(fileName) · \(doc.objects.count) objects"
    }

    @objc private func openScene() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [UTType(filenameExtension: "toonscene") ?? .json, .json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let doc = try SceneDocument.load(from: url)
            let glbURL = doc.resolveGLBURL(relativeTo: url)
            let base = try GLBLoader.load(contentsOf: glbURL)
            applyDocument(doc, base: base, url: url)
            statusLabel?.stringValue = "Opened \(url.lastPathComponent)"
            statusLabel?.textColor = .secondaryLabelColor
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
            statusLabel?.stringValue = "Saved \(url.path)"
            statusLabel?.textColor = .secondaryLabelColor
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

    // MARK: - Controls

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
        updateLabels()
        renderView?.needsDisplay = true
    }

    @objc private func stepForward() {
        timeline.step(by: 1)
        updateLabels()
        renderView?.needsDisplay = true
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
            statusLabel?.stringValue = "Saved \(outputURL.path) (\(width)×\(height), \(style))"
            statusLabel?.textColor = .secondaryLabelColor
        } catch {
            statusLabel?.stringValue = "Render failed: \(error.localizedDescription)"
            statusLabel?.textColor = .systemRed
        }
    }

    private func updateLabels() {
        let index = timeline.currentFrame - timeline.startFrame + 1
        frameLabel?.stringValue = String(
            format: "Frame %ld / %ld  (#%ld)  %.3f s  @ %.0f fps · pose #%ld on %lds (%.0f fps)",
            index,
            timeline.frameCount,
            timeline.currentFrame,
            timeline.currentTime,
            timeline.fps,
            timeline.steppedCurrentFrame,
            timeline.stepSize,
            timeline.effectiveFPS
        )
        playButton?.title = timeline.isPlaying ? "Pause" : "Play"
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
        let before = timeline.steppedCurrentFrame
        timeline.advance(bySeconds: delta)
        if timeline.steppedCurrentFrame != before {
            updateLabels()
            renderView?.needsDisplay = true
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
            statusLabel?.stringValue = "Render failed: \(error.localizedDescription)"
            statusLabel?.textColor = .systemRed
            return
        }
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }
}
#endif
