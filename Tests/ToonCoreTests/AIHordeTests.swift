import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
#if canImport(ImageIO) && canImport(CoreGraphics)
import CoreGraphics
import ImageIO
#endif
@testable import ToonCore
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

// MARK: - Tiny fake HTTP server for AI Horde tests

final class FakeHordeServer: @unchecked Sendable {
    struct Request {
        var method: String
        var path: String
        var headers: [String: String]
        var body: Data

        var jsonBody: [String: Any]? {
            (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        }
    }

    struct Response {
        var status: Int
        var headers: [String: String]
        var body: Data

        init(status: Int = 200, headers: [String: String] = [:], body: Data = Data()) {
            self.status = status
            self.headers = headers
            self.body = body
        }
    }

    enum ServerError: Error {
        case socketFailed(String)
    }

    typealias Handler = (Request) -> Response

    private let serverFD: Int32
    private let handler: Handler
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "fake.aihorde.server")
    private var recorded: [Request] = []
    private var stopped = false
    let port: UInt16

    init(handler: @escaping Handler) throws {
        self.handler = handler
        #if canImport(Darwin)
        let streamType = SOCK_STREAM
        #else
        let streamType = Int32(SOCK_STREAM.rawValue)
        #endif
        let fd = socket(AF_INET, streamType, 0)
        guard fd >= 0 else {
            throw ServerError.socketFailed("socket() failed: \(errno)")
        }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes,
                   socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        #if canImport(Darwin)
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        #endif
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0 else {
            close(fd)
            throw ServerError.socketFailed("bind() failed: \(errno)")
        }
        guard listen(fd, 16) == 0 else {
            close(fd)
            throw ServerError.socketFailed("listen() failed: \(errno)")
        }
        var actual = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &actual) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &length)
            }
        }
        guard named == 0 else {
            close(fd)
            throw ServerError.socketFailed("getsockname() failed: \(errno)")
        }
        self.serverFD = fd
        self.port = UInt16(bigEndian: actual.sin_port)
        queue.async { [weak self] in
            self?.acceptLoop()
        }
    }

    deinit {
        lock.lock()
        stopped = true
        lock.unlock()
        shutdown(serverFD, Int32(SHUT_RDWR))
        close(serverFD)
    }

    var requests: [Request] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    var isStopped: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopped
    }

    private func acceptLoop() {
        while !isStopped {
            let client = accept(serverFD, nil, nil)
            if client < 0 {
                if errno == EINTR { continue }
                break
            }
            handle(client: client)
        }
    }

    private func handle(client fd: Int32) {
        defer { close(fd) }
        #if canImport(Darwin)
        var noSignal: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSignal,
                   socklen_t(MemoryLayout<Int32>.size))
        #endif
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout,
                   socklen_t(MemoryLayout<timeval>.size))

        let separator = Data("\r\n\r\n".utf8)
        var buffer = Data()
        var headerRange: Range<Data.Index>?
        while headerRange == nil {
            var chunk = [UInt8](repeating: 0, count: 4096)
            let count = recv(fd, &chunk, chunk.count, 0)
            if count <= 0 { return }
            buffer.append(contentsOf: chunk[0..<count])
            headerRange = buffer.range(of: separator)
            if buffer.count > 2_000_000 { return }
        }
        guard let headerRange else { return }
        let headerData = buffer.subdata(in: buffer.startIndex..<headerRange.lowerBound)
        let headerText = String(decoding: headerData, as: UTF8.self)
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else { return }
        let method = String(parts[0])
        let path = String(parts[1])
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...]
                .trimmingCharacters(in: .whitespaces)
            headers[key] = value
        }
        let contentLength = Int(headers["content-length"] ?? "0") ?? 0
        var body = buffer.subdata(in: headerRange.upperBound..<buffer.endIndex)
        while body.count < contentLength {
            var chunk = [UInt8](repeating: 0, count: 4096)
            let count = recv(fd, &chunk, chunk.count, 0)
            if count <= 0 { break }
            body.append(contentsOf: chunk[0..<count])
        }
        if body.count > contentLength {
            body = Data(body.prefix(contentLength))
        }
        let request = Request(method: method, path: path, headers: headers, body: body)
        lock.lock()
        recorded.append(request)
        lock.unlock()

        let response = handler(request)
        var responseHeaders = response.headers
        responseHeaders["Content-Length"] = "\(response.body.count)"
        responseHeaders["Connection"] = "close"
        if responseHeaders["Content-Type"] == nil {
            responseHeaders["Content-Type"] = "application/json"
        }
        let reason: String
        switch response.status {
        case 200: reason = "OK"
        case 202: reason = "Accepted"
        case 400: reason = "Bad Request"
        case 404: reason = "Not Found"
        case 429: reason = "Too Many Requests"
        case 500: reason = "Internal Server Error"
        case 503: reason = "Service Unavailable"
        default: reason = "Response"
        }
        var head = "HTTP/1.1 \(response.status) \(reason)\r\n"
        for (key, value) in responseHeaders {
            head += "\(key): \(value)\r\n"
        }
        head += "\r\n"
        var output = Data(head.utf8)
        output.append(response.body)
        output.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            var sent = 0
            while sent < output.count {
                #if canImport(Darwin)
                let written = send(fd, base + sent, output.count - sent, 0)
                #else
                let written = send(fd, base + sent, output.count - sent,
                                   Int32(MSG_NOSIGNAL))
                #endif
                if written <= 0 { break }
                sent += written
            }
        }
    }
}

private func jsonResponse(
    _ object: [String: Any], status: Int = 200
) -> FakeHordeServer.Response {
    let data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data("{}".utf8)
    return FakeHordeServer.Response(
        status: status, headers: ["Content-Type": "application/json"], body: data)
}

private final class LockedValue<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: Value

    init(_ value: Value) {
        self.storage = value
    }

    func withValue<T>(_ body: (inout Value) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body(&storage)
    }

    var value: Value {
        withValue { $0 }
    }
}

private let tinyPNG = Data(base64Encoded:
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
)!

// MARK: - Tests

final class AIHordeTests: XCTestCase {
    func testSettingsDefaultsEnvironmentAndSnapping() {
        let defaults = AIHordeSettings()
        XCTAssertEqual(defaults.resolvedEndpoint, "https://aihorde.net/api/v2")
        XCTAssertEqual(defaults.resolvedAPIKey, "0000000000")
        XCTAssertEqual(defaults.resolvedModel, "Flux.1-Schnell fp8 (Compact)")
        XCTAssertEqual(defaults.snappedWidth, 512)
        XCTAssertEqual(defaults.snappedHeight, 512)
        XCTAssertEqual(defaults.clampedSteps, 4)
        XCTAssertTrue(defaults.resolvedClientAgent.hasPrefix("ToonStudio:"))
        XCTAssertTrue(defaults.resolvedClientAgent.contains("toon-renderer"))
        XCTAssertTrue(
            AIHordeSettings.defaultClientAgent.hasPrefix("ToonStudio:"))

        let custom = AIHordeSettings(
            endpoint: "https://example.test/", apiKey: " my-key ",
            model: "  ", width: 100, height: 200, steps: 0,
            pollIntervalSeconds: -5, timeoutSeconds: 0)
        XCTAssertEqual(custom.resolvedEndpoint, "https://example.test/api/v2")
        XCTAssertEqual(custom.resolvedAPIKey, "my-key")
        XCTAssertEqual(custom.resolvedModel, "Flux.1-Schnell fp8 (Compact)")
        XCTAssertEqual(custom.snappedWidth, 128)
        XCTAssertEqual(custom.snappedHeight, 192)
        XCTAssertEqual(custom.clampedSteps, 1)
        XCTAssertEqual(custom.clampedPollInterval, 0.01)
        XCTAssertEqual(custom.clampedTimeout, 1)
        XCTAssertEqual(AIHordeSettings.snapDimension(10), 64)
        XCTAssertEqual(AIHordeSettings.snapDimension(99999), 3072)
        XCTAssertEqual(AIHordeSettings.snapDimension(320), 320)
        XCTAssertEqual(AIHordeSettings.snapDimension(300), 320)
        XCTAssertEqual(AIHordeSettings.snapDimension(250), 256)

        let environment = [
            "AIHORDE_ENDPOINT": "https://horde.example/api/v2",
            "AIHORDE_MODEL": "Cheap Model",
            "AIHORDE_API_KEY": "env-key",
            "AIHORDE_WIDTH": "768",
            "AIHORDE_HEIGHT": "640",
            "AIHORDE_STEPS": "8",
            "AIHORDE_TIMEOUT_SECONDS": "42",
        ]
        let fromEnvironment = AIHordeSettings.fromEnvironment(environment)
        XCTAssertEqual(fromEnvironment.endpoint, "https://horde.example/api/v2")
        XCTAssertEqual(fromEnvironment.model, "Cheap Model")
        XCTAssertEqual(fromEnvironment.apiKey, "env-key")
        XCTAssertEqual(fromEnvironment.width, 768)
        XCTAssertEqual(fromEnvironment.height, 640)
        XCTAssertEqual(fromEnvironment.steps, 8)
        XCTAssertEqual(fromEnvironment.timeoutSeconds, 42)
    }

    func testLocalSettingsFileStoresKeyAndUsesRegisteredDefaults() throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("AIHordeSettings-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fileURL = directory.appendingPathComponent("aihorde.json")

        var settings = AIHordeSettings()
        XCTAssertFalse(settings.hasRegisteredKey)
        XCTAssertEqual(settings.width, 512)
        XCTAssertEqual(settings.height, 512)
        settings.apiKey = "test-registered-key"
        settings.width = AIHordeSettings.registeredDefaultWidth
        settings.height = AIHordeSettings.registeredDefaultHeight
        XCTAssertTrue(settings.hasRegisteredKey)
        try settings.saveLocal(to: fileURL)

        let loaded = try XCTUnwrap(AIHordeSettings.loadLocal(from: fileURL))
        XCTAssertEqual(loaded, settings)
        XCTAssertEqual(loaded.apiKey, "test-registered-key")
        XCTAssertEqual(loaded.width, 1024)
        XCTAssertEqual(loaded.height, 576)
        XCTAssertEqual(loaded.steps, 4)
        let attrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        XCTAssertEqual((attrs[.posixPermissions] as? NSNumber)?.intValue, 0o600)

        // A hand-written local file with only a key gets the landscape default.
        try Data(#"{"apiKey":"another-key"}"#.utf8).write(to: fileURL)
        let keyOnly = try XCTUnwrap(AIHordeSettings.loadLocal(from: fileURL))
        XCTAssertEqual(keyOnly.apiKey, "another-key")
        XCTAssertEqual(keyOnly.width, 1024)
        XCTAssertEqual(keyOnly.height, 576)
        XCTAssertEqual(keyOnly.steps, 4)
        XCTAssertEqual(keyOnly.endpoint, AIHordeSettings.defaultEndpoint)
        XCTAssertEqual(keyOnly.model, AIHordeSettings.defaultModel)

        // Blank or anonymous key decodes to the small free defaults.
        try Data(#"{"apiKey":""}"#.utf8).write(to: fileURL)
        let blankKey = try XCTUnwrap(AIHordeSettings.loadLocal(from: fileURL))
        XCTAssertFalse(blankKey.hasRegisteredKey)
        XCTAssertEqual(blankKey.width, 512)
        XCTAssertEqual(blankKey.height, 512)
        try Data(#"{"apiKey":"0000000000"}"#.utf8).write(to: fileURL)
        let anonymous = try XCTUnwrap(AIHordeSettings.loadLocal(from: fileURL))
        XCTAssertFalse(anonymous.hasRegisteredKey)
        XCTAssertEqual(anonymous.width, 512)
        XCTAssertEqual(anonymous.height, 512)

        // load() prefers the local file over legacy UserDefaults and never
        // writes the key into UserDefaults.
        let defaults = UserDefaults(suiteName: "AIHordeTests-\(UUID().uuidString)")!
        let legacy = AIHordeSettings(apiKey: "", width: 640, height: 640)
        if let data = try? JSONEncoder().encode(legacy) {
            defaults.set(data, forKey: AIHordeSettings.userDefaultsKey)
        }
        try settings.saveLocal(to: fileURL)
        let loadedFromStore = AIHordeSettings.load(
            from: defaults, key: AIHordeSettings.userDefaultsKey, localURL: fileURL)
        XCTAssertEqual(loadedFromStore.apiKey, "test-registered-key")
        XCTAssertEqual(loadedFromStore.width, 1024)
        loadedFromStore.save(
            to: defaults, key: AIHordeSettings.userDefaultsKey, localURL: fileURL)
        let storedDefaults = defaults.data(forKey: AIHordeSettings.userDefaultsKey)
            .flatMap { try? JSONDecoder().decode(AIHordeSettings.self, from: $0) }
        XCTAssertEqual(storedDefaults?.apiKey, "")
        XCTAssertEqual(storedDefaults?.width, 1024)

        let missing = AIHordeSettings.load(
            from: defaults, key: "missing-key",
            localURL: directory.appendingPathComponent("missing.json"))
        XCTAssertEqual(missing.width, 512)
        XCTAssertFalse(missing.hasRegisteredKey)

        let keyedEnvironment = AIHordeSettings.fromEnvironment([
            "AIHORDE_API_KEY": "env-key",
        ])
        XCTAssertEqual(keyedEnvironment.width, 1024)
        XCTAssertEqual(keyedEnvironment.height, 576)
        XCTAssertEqual(keyedEnvironment.steps, 4)
        let anonymousEnvironment = AIHordeSettings.fromEnvironment([
            "AIHORDE_API_KEY": AIHordeSettings.anonymousAPIKey,
        ])
        XCTAssertEqual(anonymousEnvironment.width, 512)
        XCTAssertEqual(anonymousEnvironment.height, 512)
    }

    func testSubmitRequestUsesAnonymousDefaultsAndConfigurableValues() throws {
        let request = try AIHordeClient.submitRequest(
            prompt: "  a foggy harbor at dusk  ", settings: AIHordeSettings())
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(
            request.url?.absoluteString,
            "https://aihorde.net/api/v2/generate/async")
        XCTAssertEqual(request.value(forHTTPHeaderField: "apikey"), "0000000000")
        XCTAssertEqual(
            request.value(forHTTPHeaderField: "Client-Agent"),
            AIHordeSettings.defaultClientAgent)
        XCTAssertEqual(
            request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        let body = try XCTUnwrap(
            JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody))
                as? [String: Any])
        XCTAssertEqual(body["prompt"] as? String, "a foggy harbor at dusk")
        XCTAssertEqual(body["models"] as? [String], ["Flux.1-Schnell fp8 (Compact)"])
        XCTAssertEqual(body["nsfw"] as? Bool, false)
        XCTAssertEqual(body["censor_nsfw"] as? Bool, true)
        XCTAssertEqual(body["r2"] as? Bool, true)
        XCTAssertEqual(body["shared"] as? Bool, false)
        let params = try XCTUnwrap(body["params"] as? [String: Any])
        XCTAssertEqual(params["width"] as? Int, 512)
        XCTAssertEqual(params["height"] as? Int, 512)
        XCTAssertEqual(params["steps"] as? Int, 4)
        XCTAssertEqual(params["n"] as? Int, 1)
        XCTAssertEqual(params["sampler_name"] as? String, "k_euler")
        XCTAssertEqual(params["cfg_scale"] as? Int, 1)
        XCTAssertEqual(params["karras"] as? Bool, true)

        let custom = try AIHordeClient.submitRequest(
            prompt: "test",
            settings: AIHordeSettings(
                endpoint: "http://127.0.0.1:1234/api/v2", apiKey: "secret",
                model: "Other Model", width: 100, height: 300, steps: 200))
        XCTAssertEqual(custom.value(forHTTPHeaderField: "apikey"), "secret")
        let customBody = try XCTUnwrap(
            JSONSerialization.jsonObject(with: XCTUnwrap(custom.httpBody))
                as? [String: Any])
        XCTAssertEqual(customBody["models"] as? [String], ["Other Model"])
        let customParams = try XCTUnwrap(customBody["params"] as? [String: Any])
        XCTAssertEqual(customParams["width"] as? Int, 128)
        XCTAssertEqual(customParams["height"] as? Int, 320)
        XCTAssertEqual(customParams["steps"] as? Int, 200)

        XCTAssertThrowsError(
            try AIHordeClient.submitRequest(
                prompt: "   ", settings: AIHordeSettings())
        ) { error in
            guard case AIHordeError.invalidPrompt = error else {
                return XCTFail("expected invalidPrompt, got \(error)")
            }
        }
        XCTAssertThrowsError(
            try AIHordeClient.submitRequest(
                prompt: "x", settings: AIHordeSettings(endpoint: "not a url"))
        ) { error in
            guard case AIHordeError.invalidEndpoint = error else {
                return XCTFail("expected invalidEndpoint, got \(error)")
            }
        }
    }

    func testPollRequestBuilders() throws {
        let settings = AIHordeSettings(
            endpoint: "https://horde.example/api/v2/", apiKey: "key-1")
        let check = try AIHordeClient.checkRequest(requestID: "abc-123", settings: settings)
        XCTAssertEqual(check.httpMethod, "GET")
        XCTAssertEqual(
            check.url?.absoluteString,
            "https://horde.example/api/v2/generate/check/abc-123")
        XCTAssertEqual(check.value(forHTTPHeaderField: "apikey"), "key-1")

        let status = try AIHordeClient.statusRequest(requestID: "abc-123", settings: settings)
        XCTAssertEqual(status.httpMethod, "GET")
        XCTAssertEqual(
            status.url?.absoluteString,
            "https://horde.example/api/v2/generate/status/abc-123")

        let cancel = try AIHordeClient.cancelRequest(requestID: "abc-123", settings: settings)
        XCTAssertEqual(cancel.httpMethod, "DELETE")
        XCTAssertEqual(
            cancel.url?.absoluteString,
            "https://horde.example/api/v2/generate/status/abc-123")
        XCTAssertEqual(cancel.value(forHTTPHeaderField: "Client-Agent"),
                       AIHordeSettings.defaultClientAgent)
    }

    func testParseSubmitCheckStatusAndErrors() throws {
        let submitData = Data("""
        {"id":"req-1","kudos":12.5,"message":"OK",
         "warnings":[{"message":"slow queue"},{"message":"small image"}]}
        """.utf8)
        let submit = try AIHordeClient.parseSubmitResponse(submitData)
        XCTAssertEqual(submit.id, "req-1")
        XCTAssertEqual(submit.kudos, 12.5, accuracy: 0.001)
        XCTAssertEqual(submit.message, "OK")
        XCTAssertEqual(submit.warnings, ["slow queue", "small image"])

        let checkData = Data("""
        {"finished":0,"processing":0,"restarted":0,"waiting":2,
         "done":false,"faulted":false,"wait_time":37,"queue_position":4,
         "kudos":12.5,"is_possible":true,"eligible_workers":1}
        """.utf8)
        let progress = try AIHordeClient.parseCheckResponse(checkData)
        XCTAssertFalse(progress.done)
        XCTAssertFalse(progress.faulted)
        XCTAssertEqual(progress.waiting, 2)
        XCTAssertEqual(progress.waitTime, 37)
        XCTAssertEqual(progress.queuePosition, 4)
        XCTAssertEqual(progress.kudos, 12.5, accuracy: 0.001)
        XCTAssertEqual(progress.summary, "queue position 4 · wait ~37s")

        let statusData = Data("""
        {"finished":1,"processing":0,"waiting":0,"done":true,
         "faulted":false,"wait_time":0,"queue_position":0,"is_possible":true,
         "generations":[{"img":"aGVsbG8=","seed":"98765","model":"Flux.1-Schnell fp8 (Compact)",
                         "worker_id":"w","worker_name":"Worker A","state":"ok","censored":false}],
         "shared":false}
        """.utf8)
        let status = try AIHordeClient.parseStatusResponse(statusData)
        XCTAssertTrue(status.progress.done)
        XCTAssertFalse(status.shared)
        XCTAssertEqual(status.generations.count, 1)
        XCTAssertEqual(status.generations[0].img, "aGVsbG8=")
        XCTAssertEqual(status.generations[0].seed, "98765")
        XCTAssertEqual(status.generations[0].model, "Flux.1-Schnell fp8 (Compact)")
        XCTAssertEqual(status.generations[0].workerName, "Worker A")
        XCTAssertFalse(status.generations[0].censored)

        XCTAssertThrowsError(try AIHordeClient.parseSubmitResponse(Data("{}".utf8))) { error in
            guard case AIHordeError.invalidResponse = error else {
                return XCTFail("expected invalidResponse, got \(error)")
            }
        }
        XCTAssertThrowsError(try AIHordeClient.parseSubmitResponse(Data("""
        {"message":"Bad Request","errors":{"prompt":"prompt is too long"},"rc":"invalid"}
        """.utf8))) { error in
            let text = error.localizedDescription
            XCTAssertTrue(text.contains("Bad Request"), text)
            XCTAssertTrue(text.contains("prompt is too long"), text)
        }
        XCTAssertThrowsError(try AIHordeClient.parseCheckResponse(Data("nope".utf8))) { error in
            guard case AIHordeError.invalidResponse = error else {
                return XCTFail("expected invalidResponse, got \(error)")
            }
        }
        let checkError = Data(#"{"message":"Request not found"}"#.utf8)
        XCTAssertThrowsError(try AIHordeClient.parseCheckResponse(checkError)) { error in
            guard case AIHordeError.invalidResponse(let message) = error else {
                return XCTFail("expected invalidResponse, got \(error)")
            }
            XCTAssertTrue(message.contains("Request not found"), message)
        }
    }

    func testProgressSummaryAndOutputNaming() throws {
        var progress = AIHordeProgress(
            finished: 0, processing: 1, waiting: 0, done: false, faulted: false,
            waitTime: 4, queuePosition: 0, isPossible: true)
        XCTAssertEqual(progress.summary, "wait ~4s · 1 processing")
        progress.done = true
        XCTAssertEqual(progress.summary, "Generation finished.")
        progress.done = false
        progress.faulted = true
        progress.message = "worker broke"
        XCTAssertEqual(progress.summary, "AI Horde reported a fault.")

        XCTAssertEqual(AIHordeOutput.slug(from: "A Foggy Harbor, at Dusk!"),
                       "a-foggy-harbor-at-dusk")
        XCTAssertEqual(AIHordeOutput.slug(from: "   "), "image")
        XCTAssertEqual(AIHordeOutput.slug(from: String(repeating: "a", count: 80)).count, 40)
        let date = Date(timeIntervalSince1970: 0)
        XCTAssertEqual(
            AIHordeOutput.fileName(prompt: "A Foggy Harbor", date: date),
            "19700101-000000_a-foggy-harbor.png")

        let folder = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("AIHordeOutput-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = try AIHordeOutput.savePNG(
            tinyPNG, prompt: "A Foggy Harbor", sceneFolder: folder, date: date)
        XCTAssertEqual(first.lastPathComponent, "19700101-000000_a-foggy-harbor.png")
        XCTAssertEqual(first.deletingLastPathComponent().lastPathComponent, "generated")
        XCTAssertEqual(try Data(contentsOf: first), tinyPNG)
        let second = try AIHordeOutput.savePNG(
            tinyPNG, prompt: "A Foggy Harbor", sceneFolder: folder, date: date)
        XCTAssertEqual(second.lastPathComponent, "19700101-000000_a-foggy-harbor-2.png")
        XCTAssertNotEqual(first, second)
    }

    func testWebPImageIsConvertedToPNG() throws {
        let tinyWebP = Data(base64Encoded:
            "UklGRiQAAABXRUJQVlA4IBgAAAAwAQCdASoBAAEAAgA0JaQAA3AA/vv9UAA="
        )!
        XCTAssertEqual(AIHordeImageConverter.mimeType(for: tinyWebP), "image/webp")
        XCTAssertFalse(AIHordeImageConverter.isPNG(tinyWebP))
        #if canImport(ImageIO) && canImport(CoreGraphics)
        let png = try XCTUnwrap(AIHordeImageConverter.pngData(from: tinyWebP))
        XCTAssertTrue(AIHordeImageConverter.isPNG(png))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(png as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(image.width, 1)
        XCTAssertEqual(image.height, 1)
        #else
        XCTAssertNil(AIHordeImageConverter.pngData(from: tinyWebP))
        #endif
    }

    func testImageConverterHandlesPNGAndRejectsGarbage() {
        XCTAssertTrue(AIHordeImageConverter.isPNG(tinyPNG))
        XCTAssertEqual(AIHordeImageConverter.mimeType(for: tinyPNG), "image/png")
        XCTAssertEqual(AIHordeImageConverter.pngData(from: tinyPNG), tinyPNG)
        XCTAssertNil(AIHordeImageConverter.pngData(from: Data("not an image".utf8)))
        XCTAssertEqual(
            AIHordeImageConverter.mimeType(for: Data([0xFF, 0xD8, 0xFF, 0xE0])),
            "image/jpeg")
        XCTAssertEqual(
            AIHordeImageConverter.mimeType(for: Data("RIFFxxxxWEBP".utf8)),
            "image/webp")
    }

    func testQueuePollingProgressAndBase64ImageAgainstFakeServer() async throws {
        let checkCount = LockedValue(0)
        let requestID = "req-queue-1"
        let server = try FakeHordeServer { request in
            if request.method == "POST", request.path.hasSuffix("/generate/async") {
                return jsonResponse([
                    "id": requestID,
                    "kudos": 5.5,
                    "message": "OK",
                    "warnings": [["message": "anonymous queue is slow"]],
                ], status: 202)
            }
            if request.method == "GET", request.path.hasSuffix("/generate/check/\(requestID)") {
                let call = checkCount.withValue { value -> Int in
                    value += 1
                    return value
                }
                switch call {
                case 1:
                    return jsonResponse([
                        "finished": 0, "processing": 0, "waiting": 1,
                        "done": false, "faulted": false, "wait_time": 24,
                        "queue_position": 3, "kudos": 5.5, "is_possible": true,
                    ])
                case 2:
                    return jsonResponse([
                        "finished": 0, "processing": 1, "waiting": 0,
                        "done": false, "faulted": false, "wait_time": 5,
                        "queue_position": 1, "kudos": 5.5, "is_possible": true,
                    ])
                default:
                    return jsonResponse([
                        "finished": 1, "processing": 0, "waiting": 0,
                        "done": true, "faulted": false, "wait_time": 0,
                        "queue_position": 0, "kudos": 5.5, "is_possible": true,
                    ])
                }
            }
            if request.method == "GET", request.path.hasSuffix("/generate/status/\(requestID)") {
                return jsonResponse([
                    "finished": 1, "processing": 0, "waiting": 0,
                    "done": true, "faulted": false, "wait_time": 0,
                    "queue_position": 0, "is_possible": true, "shared": false,
                    "generations": [[
                        "img": tinyPNG.base64EncodedString(),
                        "seed": "12345",
                        "model": AIHordeSettings.defaultModel,
                        "worker_id": "worker-1",
                        "worker_name": "Test Worker",
                        "state": "ok",
                        "censored": false,
                    ]],
                ])
            }
            return jsonResponse(["message": "unexpected \(request.method) \(request.path)"],
                                status: 404)
        }

        let settings = AIHordeSettings(
            endpoint: "http://127.0.0.1:\(server.port)/api/v2",
            pollIntervalSeconds: 0.01, timeoutSeconds: 5)
        var updates: [AIHordeProgress] = []
        let result = try await AIHordeClient().generateImage(
            prompt: "  a foggy harbor at dusk  ", settings: settings
        ) { progress in
            updates.append(progress)
        }

        XCTAssertEqual(updates.count, 3)
        XCTAssertFalse(updates[0].done)
        XCTAssertEqual(updates[0].queuePosition, 3)
        XCTAssertEqual(updates[0].waitTime, 24)
        XCTAssertTrue(updates[1].done == false)
        XCTAssertEqual(updates[1].processing, 1)
        XCTAssertEqual(updates[1].queuePosition, 1)
        XCTAssertTrue(updates[2].done)
        XCTAssertEqual(updates[2].finished, 1)

        XCTAssertEqual(result.data, tinyPNG)
        XCTAssertEqual(result.mimeType, "image/png")
        XCTAssertEqual(result.seed, "12345")
        XCTAssertEqual(result.model, AIHordeSettings.defaultModel)
        XCTAssertEqual(result.workerName, "Test Worker")
        XCTAssertFalse(result.censored)
        XCTAssertEqual(result.requestID, requestID)
        XCTAssertEqual(result.prompt, "a foggy harbor at dusk")
        XCTAssertEqual(result.kudos, 5.5, accuracy: 0.001)
        XCTAssertEqual(result.width, 512)
        XCTAssertEqual(result.height, 512)
        XCTAssertFalse(result.usedFallback)
        XCTAssertNil(result.fallbackReason)

        let recorded = server.requests
        XCTAssertEqual(recorded.count, 5)
        let submit = recorded[0]
        XCTAssertEqual(submit.method, "POST")
        XCTAssertEqual(submit.path, "/api/v2/generate/async")
        XCTAssertEqual(submit.headers["apikey"], "0000000000")
        XCTAssertEqual(submit.headers["client-agent"], AIHordeSettings.defaultClientAgent)
        let submitBody = try XCTUnwrap(submit.jsonBody)
        XCTAssertEqual(submitBody["prompt"] as? String, "a foggy harbor at dusk")
        XCTAssertEqual(submitBody["models"] as? [String],
                       [AIHordeSettings.defaultModel])
        let params = try XCTUnwrap(submitBody["params"] as? [String: Any])
        XCTAssertEqual(params["width"] as? Int, 512)
        XCTAssertEqual(params["height"] as? Int, 512)
        XCTAssertEqual(params["steps"] as? Int, 4)

        let checks = recorded.filter { $0.path.contains("/generate/check/") }
        XCTAssertEqual(checks.count, 3)
        for check in checks {
            XCTAssertEqual(check.method, "GET")
            XCTAssertEqual(check.headers["apikey"], "0000000000")
            XCTAssertEqual(check.headers["client-agent"], AIHordeSettings.defaultClientAgent)
        }
        let statusRequests = recorded.filter {
            $0.method == "GET" && $0.path.contains("/generate/status/")
        }
        XCTAssertEqual(statusRequests.count, 1)
        XCTAssertFalse(recorded.contains { $0.method == "DELETE" })

        let folder = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("AIHordeServer-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let saved = try AIHordeOutput.savePNG(
            result.data, prompt: result.prompt, sceneFolder: folder,
            date: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(saved.lastPathComponent, "19700101-000000_a-foggy-harbor-at-dusk.png")
        let savedData = try Data(contentsOf: saved)
        XCTAssertEqual(savedData, tinyPNG)
        XCTAssertTrue(AIHordeImageConverter.isPNG(savedData))
    }

    func testR2ImageURLDownloadAgainstFakeServer() async throws {
        let requestID = "req-url-1"
        let server = try FakeHordeServer { request in
            if request.method == "POST", request.path.hasSuffix("/generate/async") {
                return jsonResponse(["id": requestID, "kudos": 1], status: 202)
            }
            if request.method == "GET", request.path.hasSuffix("/generate/check/\(requestID)") {
                return jsonResponse([
                    "finished": 1, "processing": 0, "waiting": 0,
                    "done": true, "faulted": false, "wait_time": 0,
                    "queue_position": 0, "is_possible": true,
                ])
            }
            if request.method == "GET", request.path.hasSuffix("/generate/status/\(requestID)") {
                let host = request.headers["host"] ?? "127.0.0.1"
                return jsonResponse([
                    "finished": 1, "processing": 0, "waiting": 0,
                    "done": true, "faulted": false, "wait_time": 0,
                    "queue_position": 0, "is_possible": true, "shared": false,
                    "generations": [[
                        "img": "http://\(host)/generated-image.png",
                        "seed": "77",
                        "model": "Other Model",
                        "worker_name": "URL Worker",
                        "state": "ok",
                    ]],
                ])
            }
            if request.method == "GET", request.path == "/generated-image.png" {
                return FakeHordeServer.Response(
                    status: 200, headers: ["Content-Type": "image/png"], body: tinyPNG)
            }
            return jsonResponse(["message": "unexpected"], status: 404)
        }
        let settings = AIHordeSettings(
            endpoint: "http://127.0.0.1:\(server.port)/api/v2",
            pollIntervalSeconds: 0.01, timeoutSeconds: 5)
        let result = try await AIHordeClient().generateImage(
            prompt: "r2 image", settings: settings)
        XCTAssertEqual(result.data, tinyPNG)
        XCTAssertEqual(result.mimeType, "image/png")
        XCTAssertEqual(result.seed, "77")
        XCTAssertEqual(result.model, "Other Model")
        XCTAssertEqual(result.workerName, "URL Worker")
        let download = server.requests.first { $0.path == "/generated-image.png" }
        XCTAssertNotNil(download)
        XCTAssertEqual(download?.headers["client-agent"],
                       AIHordeSettings.defaultClientAgent)
    }

    func testTimeoutCancelsRemoteRequestAgainstFakeServer() async throws {
        let requestID = "req-timeout"
        let checkCount = LockedValue(0)
        let cancelInfo = LockedValue<[String]>([])
        let server = try FakeHordeServer { request in
            if request.method == "POST", request.path.hasSuffix("/generate/async") {
                return jsonResponse(["id": requestID, "kudos": 1], status: 202)
            }
            if request.method == "GET", request.path.hasSuffix("/generate/check/\(requestID)") {
                checkCount.withValue { $0 += 1 }
                return jsonResponse([
                    "finished": 0, "processing": 0, "waiting": 1,
                    "done": false, "faulted": false, "wait_time": 90,
                    "queue_position": 12, "is_possible": true,
                ])
            }
            if request.method == "DELETE",
               request.path.hasSuffix("/generate/status/\(requestID)") {
                cancelInfo.withValue { $0.append("\(request.method) \(request.path)") }
                return FakeHordeServer.Response(status: 200, body: Data("{}".utf8))
            }
            return jsonResponse(["message": "unexpected"], status: 404)
        }
        let settings = AIHordeSettings(
            endpoint: "http://127.0.0.1:\(server.port)/api/v2",
            pollIntervalSeconds: 0.02, timeoutSeconds: 1)
        let started = Date()
        do {
            _ = try await AIHordeClient().generateImage(
                prompt: "slow queue", settings: settings)
            XCTFail("expected a timeout")
        } catch let error as AIHordeError {
            guard case .timeout(let seconds) = error else {
                return XCTFail("expected timeout, got \(error)")
            }
            XCTAssertEqual(seconds, 1, accuracy: 0.001)
            XCTAssertTrue(error.localizedDescription.contains("did not finish"))
        }
        let elapsed = Date().timeIntervalSince(started)
        XCTAssertGreaterThanOrEqual(elapsed, 0.9)
        XCTAssertLessThan(elapsed, 4)
        XCTAssertGreaterThanOrEqual(checkCount.value, 1)
        XCTAssertEqual(cancelInfo.value,
                       ["DELETE /api/v2/generate/status/\(requestID)"])
    }

    func testCancelWhileQueuedSendsRemoteCancel() async throws {
        let requestID = "req-cancel"
        let cancelInfo = LockedValue<[String]>([])
        let server = try FakeHordeServer { request in
            if request.method == "POST", request.path.hasSuffix("/generate/async") {
                return jsonResponse(["id": requestID, "kudos": 1], status: 202)
            }
            if request.method == "GET", request.path.hasSuffix("/generate/check/\(requestID)") {
                return jsonResponse([
                    "finished": 0, "processing": 0, "waiting": 1,
                    "done": false, "faulted": false, "wait_time": 60,
                    "queue_position": 8, "is_possible": true,
                ])
            }
            if request.method == "DELETE",
               request.path.hasSuffix("/generate/status/\(requestID)") {
                cancelInfo.withValue { $0.append("\(request.method) \(request.path)") }
                return FakeHordeServer.Response(status: 200, body: Data("{}".utf8))
            }
            return jsonResponse(["message": "unexpected"], status: 404)
        }
        let settings = AIHordeSettings(
            endpoint: "http://127.0.0.1:\(server.port)/api/v2",
            pollIntervalSeconds: 0.5, timeoutSeconds: 30)
        let firstProgress = expectation(description: "first queue progress")
        let fulfilled = LockedValue(false)
        let task = Task {
            try await AIHordeClient().generateImage(
                prompt: "cancel me", settings: settings
            ) { _ in
                let shouldFulfill = fulfilled.withValue { value -> Bool in
                    if value { return false }
                    value = true
                    return true
                }
                if shouldFulfill { firstProgress.fulfill() }
            }
        }
        await fulfillment(of: [firstProgress], timeout: 3)
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("expected cancellation")
        } catch is CancellationError {
            // expected
        } catch {
            XCTFail("expected CancellationError, got \(error)")
        }
        let deadline = Date().addingTimeInterval(2)
        while cancelInfo.value.isEmpty && Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertEqual(cancelInfo.value,
                       ["DELETE /api/v2/generate/status/\(requestID)"])
    }

    func testRefusedLargerRequestFallsBackTo512() async throws {
        let requestID = "req-fallback"
        let submitCount = LockedValue(0)
        let server = try FakeHordeServer { request in
            if request.method == "POST", request.path.hasSuffix("/generate/async") {
                let call = submitCount.withValue { value -> Int in
                    value += 1
                    return value
                }
                let body = request.jsonBody ?? [:]
                let params = body["params"] as? [String: Any] ?? [:]
                if (params["width"] as? Int) == 1024 {
                    return jsonResponse([
                        "message": "Not enough kudos for this size",
                        "rc": "KudosUpfrontRejected",
                    ], status: 403)
                }
                return jsonResponse(["id": requestID, "kudos": 10], status: 202)
            }
            if request.method == "GET", request.path.hasSuffix("/generate/check/\(requestID)") {
                return jsonResponse([
                    "finished": 1, "processing": 0, "waiting": 0,
                    "done": true, "faulted": false, "wait_time": 0,
                    "queue_position": 0, "is_possible": true,
                ])
            }
            if request.method == "GET", request.path.hasSuffix("/generate/status/\(requestID)") {
                return jsonResponse([
                    "finished": 1, "processing": 0, "waiting": 0,
                    "done": true, "faulted": false, "wait_time": 0,
                    "queue_position": 0, "is_possible": true, "shared": false,
                    "generations": [[
                        "img": tinyPNG.base64EncodedString(),
                        "seed": "512",
                        "model": AIHordeSettings.defaultModel,
                        "worker_name": "Fallback Worker",
                        "state": "ok",
                    ]],
                ])
            }
            return jsonResponse(["message": "unexpected"], status: 404)
        }
        let settings = AIHordeSettings(
            endpoint: "http://127.0.0.1:\(server.port)/api/v2",
            apiKey: "registered-key",
            width: 1024, height: 576, steps: 4,
            pollIntervalSeconds: 0.01, timeoutSeconds: 5)
        let result = try await AIHordeClient().generateImage(
            prompt: "landscape fallback", settings: settings)
        XCTAssertEqual(result.data, tinyPNG)
        XCTAssertEqual(result.width, 512)
        XCTAssertEqual(result.height, 512)
        XCTAssertTrue(result.usedFallback)
        XCTAssertTrue(result.fallbackReason?.contains("Not enough kudos") == true,
                      result.fallbackReason ?? "nil")
        XCTAssertEqual(result.seed, "512")

        let submits = server.requests.filter {
            $0.method == "POST" && $0.path.hasSuffix("/generate/async")
        }
        XCTAssertEqual(submits.count, 2)
        let firstParams = try XCTUnwrap(submits[0].jsonBody?["params"] as? [String: Any])
        XCTAssertEqual(firstParams["width"] as? Int, 1024)
        XCTAssertEqual(firstParams["height"] as? Int, 576)
        XCTAssertEqual(firstParams["steps"] as? Int, 4)
        XCTAssertEqual(submits[0].headers["apikey"], "registered-key")
        let secondParams = try XCTUnwrap(submits[1].jsonBody?["params"] as? [String: Any])
        XCTAssertEqual(secondParams["width"] as? Int, 512)
        XCTAssertEqual(secondParams["height"] as? Int, 512)
        XCTAssertEqual(submits[1].headers["apikey"], "registered-key")
        XCTAssertEqual(submits[1].jsonBody?["models"] as? [String],
                       [AIHordeSettings.defaultModel])
    }

    func testRefused512RequestDoesNotRetry() async throws {
        let submitCount = LockedValue(0)
        let server = try FakeHordeServer { request in
            if request.method == "POST", request.path.hasSuffix("/generate/async") {
                submitCount.withValue { $0 += 1 }
                return jsonResponse(["message": "prompt is not allowed"], status: 400)
            }
            return jsonResponse(["message": "unexpected"], status: 404)
        }
        let settings = AIHordeSettings(
            endpoint: "http://127.0.0.1:\(server.port)/api/v2",
            apiKey: "", width: 512, height: 512,
            pollIntervalSeconds: 0.01, timeoutSeconds: 2)
        do {
            _ = try await AIHordeClient().generateImage(
                prompt: "bad", settings: settings)
            XCTFail("expected refusal")
        } catch let error as AIHordeError {
            guard case .http(let status, let message) = error else {
                return XCTFail("expected http error, got \(error)")
            }
            XCTAssertEqual(status, 400)
            XCTAssertTrue(message.contains("prompt is not allowed"), message)
        }
        XCTAssertEqual(submitCount.value, 1)
    }

    func testUnauthorizedLargerRequestDoesNotFallback() async throws {
        let submitCount = LockedValue(0)
        let server = try FakeHordeServer { request in
            if request.method == "POST", request.path.hasSuffix("/generate/async") {
                submitCount.withValue { $0 += 1 }
                return jsonResponse(["message": "Invalid API key"], status: 401)
            }
            return jsonResponse(["message": "unexpected"], status: 404)
        }
        let settings = AIHordeSettings(
            endpoint: "http://127.0.0.1:\(server.port)/api/v2",
            apiKey: "bad-key", width: 1024, height: 576,
            pollIntervalSeconds: 0.01, timeoutSeconds: 2)
        do {
            _ = try await AIHordeClient().generateImage(
                prompt: "unauthorized", settings: settings)
            XCTFail("expected refusal")
        } catch let error as AIHordeError {
            guard case .http(let status, let message) = error else {
                return XCTFail("expected http error, got \(error)")
            }
            XCTAssertEqual(status, 401)
            XCTAssertTrue(message.contains("Invalid API key"), message)
        }
        XCTAssertEqual(submitCount.value, 1)
    }

    func testPollingStageForbiddenDoesNotFallback() async throws {
        let requestID = "poll-forbidden"
        let submitCount = LockedValue(0)
        let server = try FakeHordeServer { request in
            if request.method == "POST", request.path.hasSuffix("/generate/async") {
                submitCount.withValue { $0 += 1 }
                let body = request.jsonBody ?? [:]
                let params = body["params"] as? [String: Any] ?? [:]
                if (params["width"] as? Int) == 1024 {
                    return jsonResponse(["id": requestID, "kudos": 1], status: 202)
                }
                return jsonResponse(["id": "fallback-request", "kudos": 1], status: 202)
            }
            if request.method == "GET",
               request.path.hasSuffix("/generate/check/\(requestID)") {
                return jsonResponse(["message": "Forbidden during check"], status: 403)
            }
            return jsonResponse(["message": "unexpected"], status: 404)
        }
        let settings = AIHordeSettings(
            endpoint: "http://127.0.0.1:\(server.port)/api/v2",
            apiKey: "registered-key", width: 1024, height: 576,
            pollIntervalSeconds: 0.01, timeoutSeconds: 2)
        do {
            _ = try await AIHordeClient().generateImage(
                prompt: "polling forbidden", settings: settings)
            XCTFail("expected refusal")
        } catch let error as AIHordeError {
            guard case .http(let status, let message) = error else {
                return XCTFail("expected http error, got \(error)")
            }
            XCTAssertEqual(status, 403)
            XCTAssertTrue(message.contains("Forbidden during check"), message)
        }
        XCTAssertEqual(submitCount.value, 1)
    }

    func testFaultedRequestAndHTTPErrorAgainstFakeServer() async throws {
        let requestID = "req-fault"
        let server = try FakeHordeServer { request in
            if request.method == "POST",
               request.path.hasSuffix("/generate/async"),
               let body = request.jsonBody,
               (body["prompt"] as? String) == "reject me" {
                return jsonResponse([
                    "message": "Bad Request",
                    "errors": ["prompt": "prompt is not allowed"],
                ], status: 400)
            }
            if request.method == "POST", request.path.hasSuffix("/generate/async") {
                return jsonResponse(["id": requestID, "kudos": 1], status: 202)
            }
            if request.method == "GET", request.path.hasSuffix("/generate/check/\(requestID)") {
                return jsonResponse([
                    "finished": 0, "processing": 0, "waiting": 0,
                    "done": false, "faulted": true, "wait_time": 0,
                    "queue_position": 0, "is_possible": false,
                    "message": "no workers could render this",
                ])
            }
            return jsonResponse(["message": "unexpected"], status: 404)
        }
        let settings = AIHordeSettings(
            endpoint: "http://127.0.0.1:\(server.port)/api/v2",
            pollIntervalSeconds: 0.01, timeoutSeconds: 2)
        do {
            _ = try await AIHordeClient().generateImage(
                prompt: "reject me", settings: settings)
            XCTFail("expected HTTP error")
        } catch let error as AIHordeError {
            guard case .http(let status, let message) = error else {
                return XCTFail("expected http error, got \(error)")
            }
            XCTAssertEqual(status, 400)
            XCTAssertTrue(message.contains("Bad Request"), message)
            XCTAssertTrue(message.contains("prompt is not allowed"), message)
        }
        do {
            _ = try await AIHordeClient().generateImage(
                prompt: "fault me", settings: settings)
            XCTFail("expected faulted error")
        } catch let error as AIHordeError {
            guard case .faulted(let message) = error else {
                return XCTFail("expected faulted error, got \(error)")
            }
            XCTAssertTrue(message.contains("no workers"), message)
        }
    }
}
