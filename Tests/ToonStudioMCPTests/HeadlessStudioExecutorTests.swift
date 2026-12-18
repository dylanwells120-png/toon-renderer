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

    private var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }
}
