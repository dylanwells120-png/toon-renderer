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

switch options.mode {
case .renderFrame:
    do {
        let scene = try GLBLoader.load(contentsOf: URL(fileURLWithPath: options.glbPath))
        let camera: OrbitCamera
        if let sceneCamera = scene.camera {
            camera = OrbitCamera.from(camera: sceneCamera, sceneCenter: scene.bounds.center)
        } else {
            camera = OrbitCamera.defaultView(for: scene.bounds)
        }
        let outputURL = URL(fileURLWithPath: options.outputPath)
        try FrameExporter.writePNG(
            scene: scene,
            camera: camera,
            width: options.width,
            height: options.height,
            to: outputURL
        )
        print("Rendered frame \(options.frame) of '\(scene.name)' to \(outputURL.path) (\(options.width)x\(options.height))")
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("ToonRenderer: \(error.localizedDescription)\n".utf8))
        exit(1)
    }

case .window:
    let application = NSApplication.shared
    let delegate = AppDelegate(options: options)
    application.delegate = delegate
    _ = application.setActivationPolicy(.regular)
    application.run()
}
#endif
