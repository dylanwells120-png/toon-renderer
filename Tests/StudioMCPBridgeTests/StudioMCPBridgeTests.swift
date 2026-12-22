import Foundation
import XCTest
@testable import StudioMCPBridge

final class StudioMCPBridgeTests: XCTestCase {
    func testUnixSocketRoundTripPreservesRequestIDAndPayload() throws {
        let directory = URL(fileURLWithPath: "/tmp/ToonStudioBridge-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let socketURL = directory.appendingPathComponent("studio.sock")
        let server = StudioBridgeServer(socketURL: socketURL) { request in
            StudioBridgeResponse(id: request.id, result: request.arguments)
        }
        try server.start()
        defer { server.stop() }

        let payload = Data(#"{"tool":"studio_get_state"}"#.utf8)
        let request = StudioBridgeRequest(tool: "studio_get_state", arguments: payload)
        let response = try StudioBridgeClient.send(request, socketURL: socketURL)

        XCTAssertEqual(response.id, request.id)
        XCTAssertEqual(response.result, payload)
        XCTAssertNil(response.error)
    }

    /// A full scene is often far more than 8 MB once packaged to send.
    func testLargeScenesFitInOneMessage() throws {
        let directory = URL(fileURLWithPath: "/tmp/ToonStudioBridge-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let socketURL = directory.appendingPathComponent("studio.sock")
        let server = StudioBridgeServer(socketURL: socketURL) { request in
            StudioBridgeResponse(id: request.id, result: request.arguments)
        }
        try server.start()
        defer { server.stop() }

        let payload = Data(repeating: 0x61, count: 24 * 1024 * 1024)
        let response = try StudioBridgeClient.send(
            StudioBridgeRequest(tool: "studio_get_scene_document", arguments: payload), socketURL: socketURL)
        XCTAssertNil(response.error)
        XCTAssertEqual(response.result, payload)
    }

    func testSecondBridgeCannotTakeOverSocketOwner() throws {
        let directory = URL(fileURLWithPath: "/tmp/ToonStudioBridge-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let socketURL = directory.appendingPathComponent("studio.sock")
        let first = StudioBridgeServer(socketURL: socketURL) { request in
            StudioBridgeResponse(id: request.id, result: request.arguments)
        }
        let second = StudioBridgeServer(socketURL: socketURL) { request in
            StudioBridgeResponse(id: request.id, result: request.arguments)
        }
        try first.start()
        defer { first.stop() }

        XCTAssertThrowsError(try second.start()) { error in
            guard let bridgeError = error as? StudioBridgeError else {
                XCTFail("Expected StudioBridgeError.alreadyRunning, got \(error)")
                return
            }
            if case .alreadyRunning = bridgeError {
                return
            }
            XCTFail("Expected StudioBridgeError.alreadyRunning, got \(bridgeError)")
        }
    }
}
