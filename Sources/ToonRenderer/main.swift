import Foundation
import ToonCore

#if os(macOS)
import AppKit
import ToonMetal

let arguments = Array(CommandLine.arguments.dropFirst())
let options: CLIOptions
do {
    options = try CLIOptions.parse(arguments)
} catch {
    FileHandle.standardError.write(Data("ToonRenderer: \(error)\n\n\(CLIOptions.usage)\n".utf8))
    exit(2)
}

if options.showHelp {
    print(CLIOptions.usage)
    exit(0)
}

func makeSettings(_ options: CLIOptions) -> RenderSettings {
    RenderSettings(mode: options.style, clay: ClayStyle(), toon: ToonStyle())
}

func makeCamera(scene: Scene, options: CLIOptions) -> OrbitCamera {
    var camera: OrbitCamera
    if let sceneCamera = scene.camera {
        camera = OrbitCamera.from(camera: sceneCamera, sceneCenter: scene.bounds.center)
    } else {
        camera = OrbitCamera.defaultView(for: scene.bounds)
    }
    camera.fstop = options.fstop
    camera.focusDistance = options.focusDistance
    camera.dofEnabled = options.dofEnabled
    return camera
}

switch options.mode {
case .renderFrame:
    do {
        let scene = try GLBLoader.load(contentsOf: URL(fileURLWithPath: options.glbPath))
        let camera = makeCamera(scene: scene, options: options)
        let timeline = Timeline(
            fps: options.fps,
            startFrame: options.startFrame,
            endFrame: options.endFrame,
            currentFrame: options.frame,
            stepSize: options.stepSize,
            stepOffset: options.stepOffset
        )
        let animator = StopMotionAnimator(enabled: options.animationEnabled)
        let animatedScene = animator.animatedScene(scene, time: timeline.steppedCurrentTime)
        let settings = makeSettings(options)
        let outputURL = URL(fileURLWithPath: options.outputPath)
        try FrameExporter.writePNG(
            scene: animatedScene,
            camera: camera,
            width: options.width,
            height: options.height,
            to: outputURL,
            settings: settings
        )
        print(
            "Rendered frame \(options.frame) (pose \(timeline.steppedCurrentFrame), \(options.style.rawValue) style, on \(options.stepSize)s) "
                + "of '\(scene.name)' to \(outputURL.path) (\(options.width)x\(options.height))"
        )
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("ToonRenderer: \(error.localizedDescription)\n".utf8))
        exit(1)
    }

case .window:
    // NSApplication and AppDelegate are main-actor types. Top-level code in
    // main.swift is not main-actor isolated, so enter the main actor here.
    // The process starts on the main thread, so this is safe and synchronous.
    MainActor.assumeIsolated {
        let application = NSApplication.shared
        let delegate = AppDelegate(options: options)
        application.delegate = delegate
        _ = application.setActivationPolicy(.regular)
        // NSApplication.delegate is weak; keep the delegate alive while the
        // app runs.
        withExtendedLifetime(delegate) {
            application.run()
        }
    }
}
#endif
