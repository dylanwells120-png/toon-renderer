import Foundation

public enum CLIMode: Equatable, Sendable {
    /// Open a window and show the scene.
    case window
    /// Render one frame to a PNG file and exit.
    case renderFrame
}

public enum CLIOptionError: Error, Equatable, CustomStringConvertible, LocalizedError {
    case unknownOption(String)
    case missingValue(String)
    case invalidValue(option: String, value: String)

    public var errorDescription: String? {
        description
    }

    public var description: String {
        switch self {
        case .unknownOption(let option):
            return "unknown option '\(option)'"
        case .missingValue(let option):
            return "option '\(option)' needs a value"
        case .invalidValue(let option, let value):
            return "invalid value '\(value)' for option '\(option)'"
        }
    }
}

/// Command-line options for ToonRenderer.
///
/// Window mode is the default. Passing `--out <path>` switches to single-frame
/// export mode: the app renders one frame to a PNG and exits.
public struct CLIOptions: Equatable, Sendable {
    public var glbPath: String = "samples/toon_sample.glb"
    public var mode: CLIMode = .window
    public var frame: Int = 0
    public var outputPath: String = "out/frame_0000.png"
    public var width: Int = 1920
    public var height: Int = 1080
    public var fps: Double = 24
    public var startFrame: Int = 0
    public var endFrame: Int = 23
    public var showHelp: Bool = false

    public init() {}

    public static let usage = """
    Usage:
      ToonRenderer [options]                 Open the window (real-time view)
      ToonRenderer --out <file.png> [options] Render one frame to a PNG and exit

    Options:
      --glb <path>          .glb file exported from Blender
                            (default: samples/toon_sample.glb)
      --out <path>          render one frame to this PNG file, then exit
      --frame <n>           frame number to show or render (default: 0)
      --width <px>          export width in pixels (default: 1920)
      --height <px>         export height in pixels (default: 1080)
      --fps <n>             timeline frame rate (default: 24)
      --start-frame <n>     first frame of the timeline (default: 0)
      --end-frame <n>       last frame of the timeline (default: 23)
      -h, --help            show this help

    Window controls:
      Drag        orbit the camera
      Scroll      zoom in and out
      Space       play / pause
      Left/Right  step one frame
      R           render the current frame to out/frame_<n>.png
    """

    public static func parse(_ arguments: [String]) throws -> CLIOptions {
        var options = CLIOptions()
        var index = 0

        func nextValue(for option: String) throws -> String {
            guard index + 1 < arguments.count else {
                throw CLIOptionError.missingValue(option)
            }
            index += 1
            return arguments[index]
        }

        while index < arguments.count {
            let argument = arguments[index]
            switch argument {
            case "--glb":
                options.glbPath = try nextValue(for: argument)
            case "--out":
                options.outputPath = try nextValue(for: argument)
                options.mode = .renderFrame
            case "--frame":
                let value = try nextValue(for: argument)
                guard let number = Int(value), number >= 0 else {
                    throw CLIOptionError.invalidValue(option: argument, value: value)
                }
                options.frame = number
            case "--width":
                let value = try nextValue(for: argument)
                guard let number = Int(value), number >= 1, number <= 16384 else {
                    throw CLIOptionError.invalidValue(option: argument, value: value)
                }
                options.width = number
            case "--height":
                let value = try nextValue(for: argument)
                guard let number = Int(value), number >= 1, number <= 16384 else {
                    throw CLIOptionError.invalidValue(option: argument, value: value)
                }
                options.height = number
            case "--fps":
                let value = try nextValue(for: argument)
                guard let number = Double(value), number.isFinite, number > 0, number <= 240 else {
                    throw CLIOptionError.invalidValue(option: argument, value: value)
                }
                options.fps = number
            case "--start-frame":
                let value = try nextValue(for: argument)
                guard let number = Int(value), number >= 0 else {
                    throw CLIOptionError.invalidValue(option: argument, value: value)
                }
                options.startFrame = number
            case "--end-frame":
                let value = try nextValue(for: argument)
                guard let number = Int(value), number >= 0 else {
                    throw CLIOptionError.invalidValue(option: argument, value: value)
                }
                options.endFrame = number
            case "-h", "--help":
                options.showHelp = true
            default:
                throw CLIOptionError.unknownOption(argument)
            }
            index += 1
        }

        guard options.endFrame >= options.startFrame else {
            throw CLIOptionError.invalidValue(
                option: "--end-frame",
                value: "\(options.endFrame) (must be >= --start-frame \(options.startFrame))"
            )
        }
        return options
    }
}
