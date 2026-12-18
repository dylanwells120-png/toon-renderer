import Foundation
import MCP
import ToonCore
@testable import ToonStudioMCP
import XCTest

final class HeadlessStudioExecutorTests: XCTestCase {
    func testProjectCreationRequiresDiscardAndOverwriteConfirmation() async throws {
        let executor = HeadlessStudioExecutor()
        let sceneURL = repositoryRoot
            .appendingPathComponent("samples/sakerton_state_a_set01.glb")
        let directory = URL(fileURLWithPath: "/tmp/ToonStudioMCP-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let projectURL = directory.appendingPathComponent("project.toonproj")
        defer { try? FileManager.default.removeItem(at: directory) }

        let opened = await executor.execute(
            tool: "studio_open_scene",
            arguments: ["path": .string(sceneURL.path)]
        )
        XCTAssertNotEqual(opened.isError, true)

        let created = await executor.execute(
            tool: "studio_create_project",
            arguments: ["path": .string(projectURL.path)]
        )
        XCTAssertNotEqual(created.isError, true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: projectURL.path))

        let noOverwrite = await executor.execute(
            tool: "studio_create_project",
            arguments: [
                "path": .string(projectURL.path),
                "confirm_discard": .bool(true),
            ]
        )
        XCTAssertEqual(noOverwrite.isError, true)

        let confirmed = await executor.execute(
            tool: "studio_create_project",
            arguments: [
                "path": .string(projectURL.path),
                "confirm_discard": .bool(true),
                "overwrite": .bool(true),
            ]
        )
        XCTAssertNotEqual(confirmed.isError, true)
    }

    func testOpeningAnotherDocumentRequiresConfirmation() async throws {
        let executor = HeadlessStudioExecutor()
        let sceneURL = repositoryRoot
            .appendingPathComponent("samples/sakerton_state_a_set01.glb")

        let opened = await executor.execute(
            tool: "studio_open_scene",
            arguments: ["path": .string(sceneURL.path)]
        )
        XCTAssertNotEqual(opened.isError, true)

        let rejected = await executor.execute(
            tool: "studio_open_scene",
            arguments: ["path": .string(sceneURL.path)]
        )
        XCTAssertEqual(rejected.isError, true)

        let confirmed = await executor.execute(
            tool: "studio_open_scene",
            arguments: [
                "path": .string(sceneURL.path),
                "confirm_discard": .bool(true),
            ]
        )
        XCTAssertNotEqual(confirmed.isError, true)
    }

    func testHeadless2DDrawBuildAndSave() async throws {
        let executor = HeadlessStudioExecutor()
        let directory = URL(fileURLWithPath: "/tmp/ToonStudioMCP2D-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let documentURL = directory.appendingPathComponent("catwalk.toon2d")

        // One-shot scene build, saved straight to disk.
        let built = await executor.execute(
            tool: "studio_2d_build_scene",
            arguments: [
                "path": .string(documentURL.path),
                "scene": .object([
                    "name": .string("Catwalk"),
                    "layers": .array([
                        .object([
                            "name": .string("Kai"),
                            "cels": .array([
                                .object([
                                    "frame": .int(0),
                                    "hold": .int(24),
                                    "shapes": .array([
                                        .object([
                                            "type": .string("circle"),
                                            "center": .array([.int(800), .int(300)]),
                                            "radius": .int(60),
                                            "color": .string("#0B1114"),
                                            "fill": .string("#D9BBA6"),
                                        ]),
                                    ]),
                                ]),
                            ]),
                        ]),
                        .object([
                            "name": .string("Mirror"),
                            "follow": .object([
                                "source": .string("Kai"),
                                "delay_frames": .int(3),
                            ]),
                        ]),
                    ]),
                ]),
            ]
        )
        XCTAssertNotEqual(built.isError, true)
        let saved = try TwoDAnimationDocument.load(from: documentURL)
        XCTAssertEqual(saved.name, "Catwalk")
        XCTAssertEqual(saved.layers.count, 2)
        XCTAssertEqual(saved.layers.last?.follow?.delayFrames, 3)

        // Draw another cel by layer name, then read state back.
        let drawn = await executor.execute(
            tool: "studio_2d_draw",
            arguments: [
                "layer": .string("Kai"),
                "frame": .int(24),
                "hold": .int(2),
                "shapes": .array([
                    .object([
                        "type": .string("rectangle"),
                        "x": .int(700), "y": .int(400),
                        "width": .int(200), "height": .int(300),
                        "fill": .string("#5A5B3A"),
                    ]),
                ]),
            ]
        )
        XCTAssertNotEqual(drawn.isError, true)

        let state = await executor.execute(tool: "studio_2d_get_state", arguments: [:])
        XCTAssertNotEqual(state.isError, true)
    }

    private var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }
}
