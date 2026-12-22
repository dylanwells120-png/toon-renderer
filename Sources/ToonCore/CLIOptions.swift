import Foundation

public enum CLIMode: Equatable, Sendable {
    /// Open a window and show the scene.
    case window
    /// Render one frame to a PNG file and exit.
    case renderFrame
    /// Import a `.glb` and save an editable scene file, then exit.
    case saveScene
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
    public var glbPath: String = "samples/sakerton_state_a_set01.glb"
    /// Optional scene file (`.toonscene`) to open in the window or render.
    public var scenePath: String? = nil
    public var mode: CLIMode = .window
    public var frame: Int = 0
    public var outputPath: String = "out/frame_0000.png"
    public var width: Int = 1920
    public var height: Int = 1080
    public var fps: Double = 24
    public var startFrame: Int = 0
    public var endFrame: Int = 23
    /// Look: `clay` (Sakerton claymation) or `toon` (original cel look).
    public var style: RenderStyle = .clay
    /// Stop-motion hold in frames: 2 = on twos (12 fps), 1 = on ones.
    public var stepSize: Int = 2
    /// Shifts the hold pattern by this many frames.
    public var stepOffset: Int = 0
    /// Lens f-stop for depth of field (clay style).
    public var fstop: Float = 2.8
    /// Focus distance in meters. nil focuses on the camera target.
    public var focusDistance: Float? = nil
    public var dofEnabled: Bool = true
    /// Turns the built-in stop-motion idle motion on or off.
    public var animationEnabled: Bool = true
    public var showHelp: Bool = false

    public init() {}

    public static let usage = """
    Usage:
      ToonRenderer [options]                 Open the editor window
      ToonRenderer --out <file.png> [options] Render one frame to a PNG and exit
      ToonRenderer --save-scene <file> [options] Save an editable scene file and exit

    Options:
      --glb <path>          .glb file exported from Blender
                            (default: samples/sakerton_state_a_set01.glb)
      --scene <file>        open a saved scene file (.toonscene) in the editor,
                            or render from it with --out
      --save-scene <file>   import --glb and save it as a scene file, then exit
      --out <path>          render one frame to this PNG file, then exit
      --frame <n>           frame number to show or render (default: 0)
      --width <px>          export width in pixels (default: 1920)
      --height <px>         export height in pixels (default: 1080)
      --fps <n>             timeline frame rate (default: 24)
      --start-frame <n>     first frame of the timeline (default: 0)
      --end-frame <n>       last frame of the timeline (default: 23)
      --style <name>        clay = Sakerton claymation look (default)
                            toon = cel shading + ink outlines
                            realistic = sun, sky and reflections
                            film = animated-feature look: soft lights,
                            rounded models, glow and lens blur
      --step <1|2>          stop-motion hold in frames: 2 = on twos (12 fps),
                            1 = on ones for hero close-ups (default: 2)
      --step-offset <n>     shift the hold pattern by n frames (default: 0)
      --fstop <n>           lens f-stop for depth of field (default: 2.8)
      --focus <meters>      focus distance (default: the camera target)
      --no-dof              turn depth of field off
      --no-animation        turn the built-in stop-motion idle motion off
      -h, --help            show this help

    Window controls:
      Click       select a mesh in the view
      Drag        orbit the free view (Select mode), or move/rotate the
                  selection (Move/Rotate mode)
      Scroll      zoom the free view in and out
      Space       play / pause
      Left/Right  step one frame
      R           render the current frame with the shot camera to
                  out/frame_<n>.png next to the scene file
      Cmd+S       save to the current .toonscene
      Cmd+Z       undo

    Scene editor:
      Pick an object, light, camera or character in the list to edit its
      transform, color, intensity or lens. The Camera button looks through
      the shot camera; Frame Shot writes the current free view onto it.
      Changed channels get a key at the current frame (Constant/Hold by
      default). The Clay Look tab edits materials and look settings.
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
            case "--scene":
                options.scenePath = try nextValue(for: argument)
            case "--save-scene":
                options.outputPath = try nextValue(for: argument)
                options.mode = .saveScene
            case "--out":
                options.outputPath = try nextValue(for: argument)
                if options.mode != .saveScene {
                    options.mode = .renderFrame
                }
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
            case "--style":
                let value = try nextValue(for: argument)
                guard let style = RenderStyle(rawValue: value) else {
                    throw CLIOptionError.invalidValue(option: argument, value: value)
                }
                options.style = style
            case "--step":
                let value = try nextValue(for: argument)
                guard let number = Int(value), number >= 1, number <= 8 else {
                    throw CLIOptionError.invalidValue(option: argument, value: value)
                }
                options.stepSize = number
            case "--step-offset":
                let value = try nextValue(for: argument)
                guard let number = Int(value), number >= 0, number <= 8 else {
                    throw CLIOptionError.invalidValue(option: argument, value: value)
                }
                options.stepOffset = number
            case "--fstop":
                let value = try nextValue(for: argument)
                guard let number = Float(value), number.isFinite, number >= 0.5, number <= 64 else {
                    throw CLIOptionError.invalidValue(option: argument, value: value)
                }
                options.fstop = number
            case "--focus":
                let value = try nextValue(for: argument)
                guard let number = Float(value), number.isFinite, number > 0, number <= 10000 else {
                    throw CLIOptionError.invalidValue(option: argument, value: value)
                }
                options.focusDistance = number
            case "--no-dof":
                options.dofEnabled = false
            case "--no-animation":
                options.animationEnabled = false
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
