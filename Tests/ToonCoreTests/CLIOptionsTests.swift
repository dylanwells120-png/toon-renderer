import XCTest
@testable import ToonCore

final class CLIOptionsTests: XCTestCase {
    func testDefaultOptionsOpenTheWindow() throws {
        let options = try CLIOptions.parse([])
        XCTAssertEqual(options, CLIOptions())
        XCTAssertEqual(options.mode, .window)
        XCTAssertEqual(options.glbPath, "samples/sakerton_state_a_set01.glb")
        XCTAssertEqual(options.frame, 0)
        XCTAssertEqual(options.fps, 24)
        XCTAssertEqual(options.startFrame, 0)
        XCTAssertEqual(options.endFrame, 23)
        XCTAssertEqual(options.width, 1920)
        XCTAssertEqual(options.height, 1080)
        XCTAssertEqual(options.style, .clay)
        XCTAssertEqual(options.stepSize, 2)
        XCTAssertEqual(options.stepOffset, 0)
        XCTAssertEqual(options.fstop, 2.8)
        XCTAssertNil(options.focusDistance)
        XCTAssertTrue(options.dofEnabled)
        XCTAssertTrue(options.animationEnabled)
        XCTAssertFalse(options.showHelp)
    }

    func testStyleAndStopMotionOptions() throws {
        let toon = try CLIOptions.parse(["--style", "toon", "--step", "1", "--step-offset", "1"])
        XCTAssertEqual(toon.style, .toon)
        XCTAssertEqual(toon.stepSize, 1)
        XCTAssertEqual(toon.stepOffset, 1)

        let clay = try CLIOptions.parse(["--style", "clay", "--step", "2"])
        XCTAssertEqual(clay.style, .clay)
        XCTAssertEqual(clay.stepSize, 2)

        let lens = try CLIOptions.parse(["--fstop", "4", "--focus", "1.25", "--no-dof", "--no-animation"])
        XCTAssertEqual(lens.fstop, 4)
        XCTAssertEqual(lens.focusDistance, 1.25)
        XCTAssertFalse(lens.dofEnabled)
        XCTAssertFalse(lens.animationEnabled)
    }

    func testInvalidStyleAndStepValues() {
        XCTAssertThrowsError(try CLIOptions.parse(["--style", "pixel"])) { error in
            XCTAssertEqual(error as? CLIOptionError, .invalidValue(option: "--style", value: "pixel"))
        }
        XCTAssertThrowsError(try CLIOptions.parse(["--step", "0"])) { error in
            XCTAssertEqual(error as? CLIOptionError, .invalidValue(option: "--step", value: "0"))
        }
        XCTAssertThrowsError(try CLIOptions.parse(["--step", "9"])) { error in
            XCTAssertEqual(error as? CLIOptionError, .invalidValue(option: "--step", value: "9"))
        }
        XCTAssertThrowsError(try CLIOptions.parse(["--fstop", "0.1"])) { error in
            XCTAssertEqual(error as? CLIOptionError, .invalidValue(option: "--fstop", value: "0.1"))
        }
        XCTAssertThrowsError(try CLIOptions.parse(["--focus", "0"])) { error in
            XCTAssertEqual(error as? CLIOptionError, .invalidValue(option: "--focus", value: "0"))
        }
    }

    func testRenderFrameOptions() throws {
        let options = try CLIOptions.parse([
            "--glb", "my scene.glb",
            "--out", "out/shot_0012.png",
            "--frame", "12",
            "--width", "1280",
            "--height", "720",
            "--fps", "30",
            "--start-frame", "1",
            "--end-frame", "48",
        ])
        XCTAssertEqual(options.mode, .renderFrame)
        XCTAssertEqual(options.glbPath, "my scene.glb")
        XCTAssertEqual(options.outputPath, "out/shot_0012.png")
        XCTAssertEqual(options.frame, 12)
        XCTAssertEqual(options.width, 1280)
        XCTAssertEqual(options.height, 720)
        XCTAssertEqual(options.fps, 30)
        XCTAssertEqual(options.startFrame, 1)
        XCTAssertEqual(options.endFrame, 48)
    }

    func testFrameAloneStaysInWindowMode() throws {
        let options = try CLIOptions.parse(["--frame", "5"])
        XCTAssertEqual(options.mode, .window)
        XCTAssertEqual(options.frame, 5)
    }

    func testHelp() throws {
        XCTAssertTrue(try CLIOptions.parse(["--help"]).showHelp)
        XCTAssertTrue(try CLIOptions.parse(["-h"]).showHelp)
    }

    func testUnknownOption() {
        XCTAssertThrowsError(try CLIOptions.parse(["--bogus"])) { error in
            XCTAssertEqual(error as? CLIOptionError, .unknownOption("--bogus"))
        }
        XCTAssertThrowsError(try CLIOptions.parse(["scene.glb"])) { error in
            XCTAssertEqual(error as? CLIOptionError, .unknownOption("scene.glb"))
        }
    }

    func testMissingValue() {
        XCTAssertThrowsError(try CLIOptions.parse(["--glb"])) { error in
            XCTAssertEqual(error as? CLIOptionError, .missingValue("--glb"))
        }
        XCTAssertThrowsError(try CLIOptions.parse(["--out"])) { error in
            XCTAssertEqual(error as? CLIOptionError, .missingValue("--out"))
        }
    }

    func testInvalidValues() {
        XCTAssertThrowsError(try CLIOptions.parse(["--frame", "-1"])) { error in
            XCTAssertEqual(error as? CLIOptionError, .invalidValue(option: "--frame", value: "-1"))
        }
        XCTAssertThrowsError(try CLIOptions.parse(["--frame", "abc"])) { error in
            XCTAssertEqual(error as? CLIOptionError, .invalidValue(option: "--frame", value: "abc"))
        }
        XCTAssertThrowsError(try CLIOptions.parse(["--width", "0"])) { error in
            XCTAssertEqual(error as? CLIOptionError, .invalidValue(option: "--width", value: "0"))
        }
        XCTAssertThrowsError(try CLIOptions.parse(["--height", "99999"])) { error in
            XCTAssertEqual(error as? CLIOptionError, .invalidValue(option: "--height", value: "99999"))
        }
        XCTAssertThrowsError(try CLIOptions.parse(["--fps", "0"])) { error in
            XCTAssertEqual(error as? CLIOptionError, .invalidValue(option: "--fps", value: "0"))
        }
        XCTAssertThrowsError(try CLIOptions.parse(["--fps", "nan"])) { error in
            XCTAssertEqual(error as? CLIOptionError, .invalidValue(option: "--fps", value: "nan"))
        }
        XCTAssertThrowsError(try CLIOptions.parse(["--start-frame", "-2"])) { error in
            XCTAssertEqual(error as? CLIOptionError, .invalidValue(option: "--start-frame", value: "-2"))
        }
    }

    func testEndFrameBeforeStartFrameIsRejected() {
        XCTAssertThrowsError(try CLIOptions.parse(["--start-frame", "10", "--end-frame", "5"])) { error in
            guard case .invalidValue(option: "--end-frame", value: _)? = error as? CLIOptionError else {
                return XCTFail("unexpected error: \(error)")
            }
        }
    }

    func testUsageMentionsKeyOptions() {
        for word in ["--glb", "--out", "--frame", "--width", "--height", "--fps", "--style", "--step", "--fstop", "--focus", "ToonRenderer"] {
            XCTAssertTrue(CLIOptions.usage.contains(word), "usage should mention \(word)")
        }
    }
}
