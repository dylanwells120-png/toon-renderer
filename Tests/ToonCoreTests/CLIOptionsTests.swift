import XCTest
@testable import ToonCore

final class CLIOptionsTests: XCTestCase {
    func testDefaultOptionsOpenTheWindow() throws {
        let options = try CLIOptions.parse([])
        XCTAssertEqual(options, CLIOptions())
        XCTAssertEqual(options.mode, .window)
        XCTAssertEqual(options.glbPath, "samples/toon_sample.glb")
        XCTAssertEqual(options.frame, 0)
        XCTAssertEqual(options.fps, 24)
        XCTAssertEqual(options.startFrame, 0)
        XCTAssertEqual(options.endFrame, 23)
        XCTAssertEqual(options.width, 1920)
        XCTAssertEqual(options.height, 1080)
        XCTAssertFalse(options.showHelp)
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
        for word in ["--glb", "--out", "--frame", "--width", "--height", "--fps", "ToonRenderer"] {
            XCTAssertTrue(CLIOptions.usage.contains(word), "usage should mention \(word)")
        }
    }
}
