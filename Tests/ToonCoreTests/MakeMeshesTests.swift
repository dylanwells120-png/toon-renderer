import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import ToonCore

final class MakeMeshesTests: XCTestCase {
    private let sampleGLB = Data([0x67, 0x6C, 0x54, 0x46, 0x02, 0x00, 0x00, 0x00,
                                  0x00, 0x00, 0x00, 0x00])

    func testSettingsDefaultsEnvironmentAndClamping() {
        let defaults = MakeMeshesSettings()
        XCTAssertEqual(defaults.resolvedEndpoint, "https://makemeshes.com/api/v1")
        XCTAssertEqual(defaults.baseOrigin, "https://makemeshes.com")
        XCTAssertEqual(defaults.faces, 100000)
        XCTAssertEqual(defaults.clampedFaces, 100000)
        XCTAssertEqual(defaults.textureSize, 2048)
        XCTAssertEqual(defaults.clampedTextureSize, 2048)
        XCTAssertNil(defaults.resolvedDetail)
        XCTAssertFalse(defaults.hasAPIKey)

        let custom = MakeMeshesSettings(
            endpoint: "https://example.test/", apiKey: "  key-1  ",
            faces: 20000, textureSize: 1024, detail: " HIGH ",
            pollIntervalSeconds: -1, timeoutSeconds: 0)
        XCTAssertEqual(custom.resolvedEndpoint, "https://example.test/api/v1")
        XCTAssertEqual(custom.trimmedAPIKey, "key-1")
        XCTAssertTrue(custom.hasAPIKey)
        XCTAssertEqual(custom.clampedFaces, 20000)
        XCTAssertEqual(custom.clampedTextureSize, 1024)
        XCTAssertEqual(custom.resolvedDetail, "high")
        XCTAssertEqual(custom.clampedPollInterval, 0.01)
        XCTAssertEqual(custom.clampedTimeout, 1)
        XCTAssertEqual(MakeMeshesSettings(faces: 50000).clampedFaces, 20000)
        XCTAssertEqual(MakeMeshesSettings(faces: 60000).clampedFaces, 100000)
        XCTAssertEqual(MakeMeshesSettings(textureSize: 4096).clampedTextureSize, 2048)
        XCTAssertNil(MakeMeshesSettings(detail: "weird").resolvedDetail)

        let env = MakeMeshesSettings.fromEnvironment([
            "MAKEMESHES_ENDPOINT": "https://mesh.example/api/v1",
            "MAKEMESHES_API_KEY": "env-key",
            "MAKEMESHES_FACES": "20000",
            "MAKEMESHES_TEXTURE_SIZE": "1024",
            "MAKEMESHES_DETAIL": "high",
            "MAKEMESHES_TIMEOUT_SECONDS": "60",
        ])
        XCTAssertEqual(env.endpoint, "https://mesh.example/api/v1")
        XCTAssertEqual(env.apiKey, "env-key")
        XCTAssertEqual(env.faces, 20000)
        XCTAssertEqual(env.textureSize, 1024)
        XCTAssertEqual(env.detail, "high")
        XCTAssertEqual(env.timeoutSeconds, 60)
    }

    func testLocalSettingsFileStoresKeyOwnerOnlyAndStripsIt() throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("MakeMeshesSettings-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fileURL = directory.appendingPathComponent("makemeshes.json")

        var settings = MakeMeshesSettings()
        settings.apiKey = "test-key"
        settings.faces = 20000
        try settings.saveLocal(to: fileURL)
        let loaded = try XCTUnwrap(MakeMeshesSettings.loadLocal(from: fileURL))
        XCTAssertEqual(loaded, settings)
        XCTAssertEqual(loaded.apiKey, "test-key")
        let attrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        XCTAssertEqual((attrs[.posixPermissions] as? NSNumber)?.intValue, 0o600)

        try settings.saveLocalWithoutKey(to: fileURL)
        let sanitized = try XCTUnwrap(MakeMeshesSettings.loadLocal(from: fileURL))
        XCTAssertEqual(sanitized.apiKey, "")
        XCTAssertEqual(sanitized.faces, 20000)

        // Missing fields in a hand-written file fall back to defaults.
        try Data(#"{"apiKey":"only-key"}"#.utf8).write(to: fileURL)
        let partial = try XCTUnwrap(MakeMeshesSettings.loadLocal(from: fileURL))
        XCTAssertEqual(partial.apiKey, "only-key")
        XCTAssertEqual(partial.faces, 100000)
        XCTAssertEqual(partial.textureSize, 2048)
        XCTAssertEqual(partial.endpoint, MakeMeshesSettings.defaultEndpoint)
    }

    func testSubmitRequestMatchesAPI() throws {
        let settings = MakeMeshesSettings(apiKey: "secret-key")
        let request = try MakeMeshesClient.submitRequest(
            prompt: "  a small red cube  ", settings: settings)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.absoluteString, "https://makemeshes.com/api/v1/jobs")
        XCTAssertEqual(request.value(forHTTPHeaderField: "authorization"), "Bearer secret-key")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        let body = try XCTUnwrap(request.httpBody)
        let object = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(object["type"] as? String, "mesh")
        XCTAssertEqual(object["prompt"] as? String, "a small red cube")
        let params = try XCTUnwrap(object["params"] as? [String: Any])
        XCTAssertEqual(params["faces"] as? Int, 100000)
        XCTAssertEqual(params["texture_size"] as? Int, 2048)
        XCTAssertNil(params["detail"])

        var low = MakeMeshesSettings(apiKey: "k", faces: 20000, textureSize: 1024, detail: "high")
        low.pollIntervalSeconds = 0.01
        let lowRequest = try MakeMeshesClient.submitRequest(prompt: "a cube", settings: low)
        let lowObject = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: XCTUnwrap(lowRequest.httpBody))
                as? [String: Any])
        let lowParams = try XCTUnwrap(lowObject["params"] as? [String: Any])
        XCTAssertEqual(lowParams["faces"] as? Int, 20000)
        XCTAssertEqual(lowParams["texture_size"] as? Int, 1024)
        XCTAssertEqual(lowParams["detail"] as? String, "high")

        XCTAssertThrowsError(
            try MakeMeshesClient.submitRequest(prompt: "  ", settings: settings)
        ) { XCTAssertEqual($0 as? MakeMeshesError, .invalidPrompt) }
        XCTAssertThrowsError(
            try MakeMeshesClient.submitRequest(
                prompt: "cube", settings: MakeMeshesSettings(apiKey: ""))
        ) { XCTAssertEqual($0 as? MakeMeshesError, .missingAPIKey) }
        XCTAssertThrowsError(
            try MakeMeshesClient.submitRequest(
                prompt: "cube", settings: MakeMeshesSettings(endpoint: "ftp://x", apiKey: "k"))
        )
    }

    func testParseJobResponseFields() throws {
        let json = """
        {"job":{"status":"running","progress":25,"id":"abc","type":"mesh",
        "prompt":"cube","queue":{"position":null,"starts_in_seconds":0,
        "done_in_seconds":70,"label":"Running. Done in about 1 min."},
        "preview_url":"/files/p.png","preview_kind":"image",
        "download_url":null,"error":null,"error_reason":null},"credits_left":99446}
        """
        let parsed = try MakeMeshesClient.parseJobResponse(Data(json.utf8))
        XCTAssertEqual(parsed.job.id, "abc")
        XCTAssertEqual(parsed.job.status, "running")
        XCTAssertEqual(parsed.job.progress, 25)
        XCTAssertEqual(parsed.job.previewURL, "/files/p.png")
        XCTAssertEqual(parsed.job.previewKind, "image")
        XCTAssertNil(parsed.job.downloadURL)
        XCTAssertEqual(parsed.job.queue.doneInSeconds, 70)
        XCTAssertEqual(parsed.creditsLeft, 99446)
        XCTAssertEqual(parsed.job.summary, "Running · 25% · done in ~70s")

        let submit = #"{"job":{"id":"job-1","status":"queued"},"credits_left":3}"#
        XCTAssertEqual(try MakeMeshesClient.parseSubmitResponse(Data(submit.utf8)), "job-1")
        let bad = #"{"error":{"code":"bad_type","message":"type must be mesh"}}"#
        XCTAssertThrowsError(try MakeMeshesClient.parseJobResponse(Data(bad.utf8))) { error in
            XCTAssertTrue(error.localizedDescription.contains("type must be mesh"))
        }
        XCTAssertThrowsError(try MakeMeshesClient.parseSubmitResponse(Data(bad.utf8))) { error in
            XCTAssertTrue(error.localizedDescription.contains("bad_type"))
        }
    }

    func testResolveFileURL() {
        let settings = MakeMeshesSettings()
        XCTAssertEqual(
            MakeMeshesClient.resolveFileURL("/files/a.glb", settings: settings)?.absoluteString,
            "https://makemeshes.com/files/a.glb")
        XCTAssertEqual(
            MakeMeshesClient.resolveFileURL("files/a.glb", settings: settings)?.absoluteString,
            "https://makemeshes.com/files/a.glb")
        XCTAssertEqual(
            MakeMeshesClient.resolveFileURL("https://cdn.example/a.glb", settings: settings)?
                .absoluteString,
            "https://cdn.example/a.glb")
        XCTAssertNil(MakeMeshesClient.resolveFileURL("  ", settings: settings))
    }

    func testGenerateModelPollsDownloadsAndReportsProgress() async throws {
        let preview = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3])
        final class Recorder: @unchecked Sendable {
            var calls: [URLRequest] = []
            var pollCount = 0
            var seen: [MakeMeshesJob] = []
        }
        let recorder = Recorder()
        let client = MakeMeshesClient { request in
            recorder.calls.append(request)
            let url = request.url?.absoluteString ?? ""
            if url.hasSuffix("/api/v1/jobs") {
                return CopilotHTTPResponse(
                    statusCode: 200,
                    body: Data(#"{"job":{"id":"job-42","status":"queued"},"credits_left":10}"#.utf8))
            }
            if url.contains("/api/v1/jobs/job-42") {
                recorder.pollCount += 1
                let current = recorder.pollCount
                let body: String
                switch current {
                case 1:
                    body = #"{"job":{"id":"job-42","status":"queued","progress":0,"queue":{"position":1,"starts_in_seconds":5}}}"#
                case 2:
                    body = #"{"job":{"id":"job-42","status":"running","progress":25,"queue":{"done_in_seconds":40}}}"#
                default:
                    body = #"{"job":{"id":"job-42","status":"complete","progress":100,"download_url":"/files/result.glb","preview_url":"/files/preview.png","preview_kind":"image"}}"#
                }
                return CopilotHTTPResponse(statusCode: 200, body: Data(body.utf8))
            }
            if url == "https://makemeshes.com/files/result.glb" {
                return CopilotHTTPResponse(statusCode: 200, body: self.sampleGLB)
            }
            if url == "https://makemeshes.com/files/preview.png" {
                return CopilotHTTPResponse(statusCode: 200, body: preview)
            }
            return CopilotHTTPResponse(statusCode: 404, body: Data("{}".utf8))
        }
        var settings = MakeMeshesSettings(apiKey: "k", faces: 20000, textureSize: 1024)
        settings.pollIntervalSeconds = 0.01
        settings.timeoutSeconds = 5
        let result = try await client.generateModel(
            prompt: "a small red cube", settings: settings
        ) { job in
            recorder.seen.append(job)
        }
        let calls = recorder.calls
        let seen = recorder.seen
        XCTAssertEqual(result.glbData, sampleGLB)
        XCTAssertEqual(result.previewData, preview)
        XCTAssertEqual(result.jobID, "job-42")
        XCTAssertEqual(result.prompt, "a small red cube")
        XCTAssertEqual(result.faces, 20000)
        XCTAssertEqual(result.textureSize, 1024)
        XCTAssertEqual(result.previewURL, "/files/preview.png")
        XCTAssertEqual(result.creditsLeft, 10)
        XCTAssertEqual(seen.map(\.status), ["queued", "running", "complete"])
        XCTAssertEqual(calls.first?.value(forHTTPHeaderField: "authorization"), "Bearer k")
        XCTAssertEqual(calls.first?.httpMethod, "POST")
        XCTAssertEqual(calls[1].httpMethod, "GET")
        XCTAssertEqual(calls[1].url?.absoluteString, "https://makemeshes.com/api/v1/jobs/job-42")
        // Downloads do not carry the API key.
        XCTAssertNil(calls.last?.value(forHTTPHeaderField: "authorization"))
    }

    func testGenerateModelFailureTimeoutAndInvalidGLB() async throws {
        func client(_ body: @escaping (URLRequest) -> CopilotHTTPResponse) -> MakeMeshesClient {
            MakeMeshesClient { request in body(request) }
        }
        var settings = MakeMeshesSettings(apiKey: "k")
        settings.pollIntervalSeconds = 0.01
        settings.timeoutSeconds = 5

        let failed = client { request in
            if request.url?.absoluteString.hasSuffix("/jobs") == true {
                return CopilotHTTPResponse(statusCode: 200, body: Data(#"{"job":{"id":"j"}}"#.utf8))
            }
            return CopilotHTTPResponse(
                statusCode: 200,
                body: Data(#"{"job":{"id":"j","status":"failed","error":"prompt was blocked"}}"#.utf8))
        }
        do {
            _ = try await failed.generateModel(prompt: "bad", settings: settings)
            XCTFail("expected failure")
        } catch let error as MakeMeshesError {
            guard case .jobFailed(let message) = error else {
                return XCTFail("unexpected error \(error)")
            }
            XCTAssertTrue(message.contains("prompt was blocked"))
        }

        let badGLB = MakeMeshesClient { request in
            if request.url?.absoluteString.hasSuffix("/jobs") == true {
                return CopilotHTTPResponse(statusCode: 200, body: Data(#"{"job":{"id":"j"}}"#.utf8))
            }
            if request.url?.absoluteString.contains("/jobs/j") == true {
                return CopilotHTTPResponse(
                    statusCode: 200,
                    body: Data(#"{"job":{"id":"j","status":"complete","download_url":"https://makemeshes.com/x.glb"}}"#.utf8))
            }
            return CopilotHTTPResponse(statusCode: 200, body: Data("not a glb".utf8))
        }
        do {
            _ = try await badGLB.generateModel(prompt: "cube", settings: settings)
            XCTFail("expected invalid GLB")
        } catch let error as MakeMeshesError {
            XCTAssertEqual(error, .invalidGLB)
        }

        let httpError = MakeMeshesClient { _ in
            CopilotHTTPResponse(
                statusCode: 402,
                body: Data(#"{"error":{"code":"trial_used","message":"not enough credits"}}"#.utf8))
        }
        do {
            _ = try await httpError.generateModel(prompt: "cube", settings: settings)
            XCTFail("expected HTTP error")
        } catch let error as MakeMeshesError {
            guard case .http(let status, let message) = error else {
                return XCTFail("unexpected error \(error)")
            }
            XCTAssertEqual(status, 402)
            XCTAssertTrue(message.contains("not enough credits"))
            XCTAssertTrue(message.contains("trial_used"))
        }

        // No download URL on complete.
        let missing = client { request in
            if request.url?.absoluteString.hasSuffix("/jobs") == true {
                return CopilotHTTPResponse(statusCode: 200, body: Data(#"{"job":{"id":"j"}}"#.utf8))
            }
            return CopilotHTTPResponse(
                statusCode: 200,
                body: Data(#"{"job":{"id":"j","status":"complete"}}"#.utf8))
        }
        do {
            _ = try await missing.generateModel(prompt: "cube", settings: settings)
            XCTFail("expected missing download")
        } catch let error as MakeMeshesError {
            XCTAssertEqual(error, .missingDownload)
        }
    }

    func testOutputNamingAndCollisionSuffix() throws {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("MakeMeshesOut-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let date = Date(timeIntervalSince1970: 1_763_000_000)
        XCTAssertEqual(MakeMeshesOutput.slug(from: "A Small Red Cube!"), "a-small-red-cube")
        XCTAssertEqual(MakeMeshesOutput.slug(from: "!!!"), "model")
        let longSlug = MakeMeshesOutput.slug(from: String(repeating: "a", count: 80))
        XCTAssertEqual(longSlug.count, 40)

        let preview = Data([0x89, 0x50, 0x4E, 0x47])
        let first = try MakeMeshesOutput.save(
            glbData: sampleGLB, previewData: preview,
            prompt: "a small red cube", sceneFolder: folder, date: date)
        XCTAssertEqual(first.glb.lastPathComponent,
                       "\(MakeMeshesOutput.timestamp(date))_a-small-red-cube.glb")
        XCTAssertEqual(first.preview?.lastPathComponent,
                       "\(MakeMeshesOutput.timestamp(date))_a-small-red-cube_preview.png")
        XCTAssertEqual(first.glb.deletingLastPathComponent().lastPathComponent, "generated")
        XCTAssertEqual(try Data(contentsOf: first.glb), sampleGLB)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(first.preview)), preview)

        let second = try MakeMeshesOutput.save(
            glbData: sampleGLB, previewData: nil,
            prompt: "a small red cube", sceneFolder: folder, date: date)
        XCTAssertEqual(second.glb.lastPathComponent,
                       "\(MakeMeshesOutput.timestamp(date))_a-small-red-cube-2.glb")
        XCTAssertNil(second.preview)
        XCTAssertEqual(try Data(contentsOf: first.glb), sampleGLB)
    }
}
