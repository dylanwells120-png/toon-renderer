#if os(macOS)
import AppKit
import Metal
import MetalKit
import QuartzCore
import ToonCore
import ToonMetal

/// Owns the window, the timeline and the camera for the interactive view.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, MTKViewDelegate {
    private let options: CLIOptions
    private let settings: RenderSettings
    private let animator: StopMotionAnimator

    private var scene: Scene?
    private var renderer: MetalRenderer?
    private var commandQueue: MTLCommandQueue?
    private var camera: OrbitCamera = OrbitCamera(target: .zero, azimuth: 0.55, elevation: 0.22, distance: 5)
    private var timeline = Timeline()

    private var window: NSWindow?
    private var renderView: RenderView?
    private var frameLabel: NSTextField?
    private var statusLabel: NSTextField?
    private var playButton: NSButton?
    private var playTimer: Timer?
    private var lastTickTime: CFTimeInterval = 0
    private var keyMonitor: Any?

    init(options: CLIOptions) {
        self.options = options
        self.settings = RenderSettings(mode: options.style, clay: ClayStyle(), toon: ToonStyle())
        self.animator = StopMotionAnimator(enabled: options.animationEnabled)
        super.init()
    }

    // MARK: - App lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        let sceneURL = URL(fileURLWithPath: options.glbPath)
        let loadedScene: Scene
        do {
            loadedScene = try GLBLoader.load(contentsOf: sceneURL)
        } catch {
            presentFatalError("Could not load scene", "\(options.glbPath): \(error.localizedDescription)")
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

        let metalRenderer: MetalRenderer
        do {
            metalRenderer = try MetalRenderer(device: device, scene: loadedScene, settings: settings)
        } catch {
            presentFatalError("Could not start the renderer", error.localizedDescription)
            return
        }

        scene = loadedScene
        renderer = metalRenderer
        commandQueue = queue
        camera = initialCamera(for: loadedScene)
        timeline = Timeline(
            fps: options.fps,
            startFrame: options.startFrame,
            endFrame: options.endFrame,
            currentFrame: options.frame,
            stepSize: options.stepSize,
            stepOffset: options.stepOffset
        )

        buildWindow(device: device, renderer: metalRenderer)
        installKeyMonitor()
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

    private func buildWindow(device: MTLDevice, renderer: MetalRenderer) {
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

        let statusLabel = NSTextField(labelWithString: "Drag: orbit · Scroll: zoom · Space: play/pause · ←/→: step · R: render")
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        self.statusLabel = statusLabel

        controlBar.addArrangedSubview(play)
        controlBar.addArrangedSubview(back)
        controlBar.addArrangedSubview(forward)
        controlBar.addArrangedSubview(frameLabel)
        controlBar.addArrangedSubview(render)
        controlBar.addArrangedSubview(reset)
        controlBar.addArrangedSubview(statusLabel)

        let view = RenderView(frame: NSRect(x: 0, y: 0, width: 1280, height: 700), device: device)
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

        let root = NSView(frame: NSRect(x: 0, y: 0, width: 1280, height: 760))
        root.addSubview(controlBar)
        root.addSubview(view)
        NSLayoutConstraint.activate([
            controlBar.topAnchor.constraint(equalTo: root.topAnchor),
            controlBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            controlBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            view.topAnchor.constraint(equalTo: controlBar.bottomAnchor),
            view.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            view.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "ToonRenderer — \(URL(fileURLWithPath: options.glbPath).lastPathComponent) [\(options.style.rawValue)]"
        window.contentView = root
        window.setContentSize(NSSize(width: 1280, height: 760))
        window.contentMinSize = NSSize(width: 720, height: 420)
        window.center()
        window.makeKeyAndOrderFront(nil)
        _ = window.makeFirstResponder(view)
        self.window = window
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

    // MARK: - Camera

    private func initialCamera(for scene: Scene) -> OrbitCamera {
        var result: OrbitCamera
        if let sceneCamera = scene.camera {
            result = OrbitCamera.from(camera: sceneCamera, sceneCenter: scene.bounds.center)
        } else {
            result = OrbitCamera.defaultView(for: scene.bounds)
        }
        result.fstop = options.fstop
        result.focusDistance = options.focusDistance
        result.dofEnabled = options.dofEnabled
        return result
    }

    /// The scene with the stop-motion idle motion applied at the held pose
    /// for the current frame ("on twos" by default).
    private func animatedScene() -> Scene? {
        guard let scene = scene else { return nil }
        return animator.animatedScene(scene, time: timeline.steppedCurrentTime)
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
        guard let scene = scene else { return }
        camera = initialCamera(for: scene)
        renderView?.needsDisplay = true
    }

    @objc private func renderCurrentFrame() {
        guard let animated = animatedScene() else { return }
        let frame = timeline.currentFrame
        let outputURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("out", isDirectory: true)
            .appendingPathComponent(String(format: "frame_%04ld.png", frame))
        do {
            try FrameExporter.writePNG(
                scene: animated,
                camera: camera,
                width: 1920,
                height: 1080,
                to: outputURL,
                settings: settings
            )
            statusLabel?.stringValue = "Saved \(outputURL.path) (1920×1080, \(options.style.rawValue))"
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
        // Target/selector instead of a closure: the timer fires on the main
        // run loop, so it stays on the main actor without extra hops.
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
