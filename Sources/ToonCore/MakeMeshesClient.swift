import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// MARK: - makemeshes (3D model generation)
//
// makemeshes queues 3D mesh generation jobs. Submit a prompt with
// POST /api/v1/jobs (type "mesh", params faces / texture_size / detail),
// then poll GET /api/v1/jobs/<id> until status is complete or failed.
// On complete, download the GLB from <host> + download_url and the
// preview PNG from <host> + preview_url. Jobs can sit in a queue for
// minutes, so the client polls asynchronously and reports progress.
//
// The API key is stored on this Mac only (macOS Keychain account
// copilot.makeMeshesKey from the panel, or the local-only settings file
// under Application Support/Toon Studio/makemeshes.json with owner-only
// permissions). It is never written into the git repo.

public struct MakeMeshesSettings: Codable, Equatable, Sendable {
    public static let defaultEndpoint = "https://makemeshes.com/api/v1"
    public static let defaultFaces = 100000
    public static let lowPolyFaces = 20000
    public static let defaultTextureSize = 2048
    public static let standardTextureSize = 1024
    public static let keychainAccount = "copilot.makeMeshesKey"

    public var endpoint: String
    /// Local-only key. Prefer the macOS Keychain in the app; this field
    /// lets a local settings file seed the key without using the repo.
    public var apiKey: String
    /// 100000 (Detailed, default) or 20000 (Low-poly).
    public var faces: Int
    /// 2048 (Sharper, default) or 1024 (Standard).
    public var textureSize: Int
    /// "standard", "high", or blank for the service default.
    public var detail: String
    public var pollIntervalSeconds: Double
    public var timeoutSeconds: Double

    public init(
        endpoint: String = MakeMeshesSettings.defaultEndpoint,
        apiKey: String = "",
        faces: Int = MakeMeshesSettings.defaultFaces,
        textureSize: Int = MakeMeshesSettings.defaultTextureSize,
        detail: String = "",
        pollIntervalSeconds: Double = 3,
        timeoutSeconds: Double = 1200
    ) {
        self.endpoint = endpoint
        self.apiKey = apiKey
        self.faces = faces
        self.textureSize = textureSize
        self.detail = detail
        self.pollIntervalSeconds = pollIntervalSeconds
        self.timeoutSeconds = timeoutSeconds
    }

    enum CodingKeys: String, CodingKey {
        case endpoint, apiKey, faces, textureSize, detail
        case pollIntervalSeconds, timeoutSeconds
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            endpoint: try container.decodeIfPresent(String.self, forKey: .endpoint)
                ?? Self.defaultEndpoint,
            apiKey: try container.decodeIfPresent(String.self, forKey: .apiKey) ?? "",
            faces: try container.decodeIfPresent(Int.self, forKey: .faces)
                ?? Self.defaultFaces,
            textureSize: try container.decodeIfPresent(Int.self, forKey: .textureSize)
                ?? Self.defaultTextureSize,
            detail: try container.decodeIfPresent(String.self, forKey: .detail) ?? "",
            pollIntervalSeconds: try container.decodeIfPresent(
                Double.self, forKey: .pollIntervalSeconds) ?? 3,
            timeoutSeconds: try container.decodeIfPresent(
                Double.self, forKey: .timeoutSeconds) ?? 1200)
    }

    public var trimmedAPIKey: String {
        apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var hasAPIKey: Bool { !trimmedAPIKey.isEmpty }

    /// Endpoint with a trailing slash removed and `/api/v1` added when
    /// the user only typed the host (e.g. https://makemeshes.com).
    public var resolvedEndpoint: String {
        var value = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { value = Self.defaultEndpoint }
        while value.hasSuffix("/") { value.removeLast() }
        if !value.contains("/api/v1") { value += "/api/v1" }
        return value
    }

    /// Base host (scheme + host + port) used for relative download URLs.
    public var baseOrigin: String {
        guard let url = URL(string: resolvedEndpoint),
              let scheme = url.scheme?.lowercased(),
              let host = url.host else { return "https://makemeshes.com" }
        if let port = url.port {
            return "\(scheme)://\(host):\(port)"
        }
        return "\(scheme)://\(host)"
    }

    /// API accepts 100000 or 20000 faces only.
    public var clampedFaces: Int {
        faces <= 50000 ? Self.lowPolyFaces : Self.defaultFaces
    }

    /// API accepts 1024 or 2048 texture size only.
    public var clampedTextureSize: Int {
        textureSize <= 1536 ? Self.standardTextureSize : Self.defaultTextureSize
    }

    /// Normalized detail ("standard", "high") or nil to omit it.
    public var resolvedDetail: String? {
        let value = detail.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value == "high" || value == "standard" { return value }
        return nil
    }

    public var clampedPollInterval: Double {
        pollIntervalSeconds.isFinite ? max(0.01, pollIntervalSeconds) : 3
    }

    public var clampedTimeout: Double {
        timeoutSeconds.isFinite ? max(1, timeoutSeconds) : 1200
    }

    /// Reads settings from the environment for MCP/headless use.
    public static func fromEnvironment(
        _ environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> MakeMeshesSettings {
        var settings = MakeMeshesSettings()
        if let value = environment["MAKEMESHES_ENDPOINT"]?
            .trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty {
            settings.endpoint = value
        }
        if let value = environment["MAKEMESHES_API_KEY"]?
            .trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty {
            settings.apiKey = value
        }
        if let value = environment["MAKEMESHES_FACES"], let number = Int(value) {
            settings.faces = number
        }
        if let value = environment["MAKEMESHES_TEXTURE_SIZE"], let number = Int(value) {
            settings.textureSize = number
        }
        if let value = environment["MAKEMESHES_DETAIL"] {
            settings.detail = value
        }
        if let value = environment["MAKEMESHES_TIMEOUT_SECONDS"], let number = Double(value) {
            settings.timeoutSeconds = number
        }
        return settings
    }

    /// Local-only settings file (never in the git repo):
    /// `~/Library/Application Support/Toon Studio/makemeshes.json`.
    /// `MAKEMESHES_SETTINGS_PATH` overrides it for tests and headless runs.
    public static var defaultLocalSettingsURL: URL {
        if let override = ProcessInfo.processInfo.environment["MAKEMESHES_SETTINGS_PATH"]?
            .trimmingCharacters(in: .whitespacesAndNewlines), !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        let fileManager = FileManager.default
        let base = fileManager.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        ).first ?? fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("Toon Studio", isDirectory: true)
            .appendingPathComponent("makemeshes.json", isDirectory: false)
    }

    public static func loadLocal(
        from url: URL = MakeMeshesSettings.defaultLocalSettingsURL
    ) -> MakeMeshesSettings? {
        guard let data = try? Data(contentsOf: url),
              let settings = try? JSONDecoder().decode(MakeMeshesSettings.self, from: data)
        else { return nil }
        return settings
    }

    /// Writes the local settings file atomically with owner-only permissions.
    public func saveLocal(
        to url: URL = MakeMeshesSettings.defaultLocalSettingsURL
    ) throws {
        let fileManager = FileManager.default
        let folder = url.deletingLastPathComponent()
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        var data = try encoder.encode(self)
        data.append(0x0A)
        try data.write(to: url, options: .atomic)
        try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// Writes the local settings file without the API key (the key lives
    /// in the macOS Keychain when saved from the panel).
    public func saveLocalWithoutKey(
        to url: URL = MakeMeshesSettings.defaultLocalSettingsURL
    ) throws {
        var sanitized = self
        sanitized.apiKey = ""
        try sanitized.saveLocal(to: url)
    }
}

public struct MakeMeshesQueueInfo: Equatable, Sendable {
    public var position: Int?
    public var startsInSeconds: Int?
    public var doneInSeconds: Int?
    public var label: String?

    public init(
        position: Int? = nil, startsInSeconds: Int? = nil,
        doneInSeconds: Int? = nil, label: String? = nil
    ) {
        self.position = position
        self.startsInSeconds = startsInSeconds
        self.doneInSeconds = doneInSeconds
        self.label = label
    }
}

public struct MakeMeshesJob: Equatable, Sendable {
    public var id: String
    public var type: String
    public var status: String
    public var progress: Int
    public var prompt: String
    public var queue: MakeMeshesQueueInfo
    public var downloadURL: String?
    public var previewURL: String?
    public var previewKind: String?
    public var error: String?

    public init(
        id: String, type: String = "mesh", status: String, progress: Int = 0,
        prompt: String = "", queue: MakeMeshesQueueInfo = MakeMeshesQueueInfo(),
        downloadURL: String? = nil, previewURL: String? = nil,
        previewKind: String? = nil, error: String? = nil
    ) {
        self.id = id
        self.type = type
        self.status = status
        self.progress = progress
        self.prompt = prompt
        self.queue = queue
        self.downloadURL = downloadURL
        self.previewURL = previewURL
        self.previewKind = previewKind
        self.error = error
    }

    public var isComplete: Bool { status.lowercased() == "complete" }
    public var isFailed: Bool { status.lowercased() == "failed" }

    /// One-line status for the panel and logs.
    public var summary: String {
        let lower = status.lowercased()
        if lower == "complete" { return "Complete." }
        if lower == "failed" {
            if let error, !error.isEmpty { return "Failed: \(error)" }
            return "Generation failed."
        }
        var parts: [String] = []
        if lower == "queued" {
            parts.append("Queued")
            if let position = queue.position, position > 0 {
                parts.append("position \(position)")
            }
        } else if lower == "running" {
            parts.append("Running")
        } else {
            parts.append(status.capitalized)
        }
        if progress > 0 { parts.append("\(progress)%") }
        if let starts = queue.startsInSeconds, starts > 0, lower == "queued" {
            parts.append("starts in ~\(starts)s")
        } else if let done = queue.doneInSeconds, done > 0,
                  lower != "complete" {
            parts.append("done in ~\(done)s")
        }
        return parts.joined(separator: " · ")
    }
}

public struct MakeMeshesResult: Equatable, Sendable {
    public var glbData: Data
    public var previewData: Data?
    public var jobID: String
    public var prompt: String
    public var faces: Int
    public var textureSize: Int
    public var detail: String?
    public var downloadURL: String?
    public var previewURL: String?
    public var creditsLeft: Int?

    public init(
        glbData: Data, previewData: Data? = nil, jobID: String, prompt: String,
        faces: Int, textureSize: Int, detail: String? = nil,
        downloadURL: String? = nil, previewURL: String? = nil,
        creditsLeft: Int? = nil
    ) {
        self.glbData = glbData
        self.previewData = previewData
        self.jobID = jobID
        self.prompt = prompt
        self.faces = faces
        self.textureSize = textureSize
        self.detail = detail
        self.downloadURL = downloadURL
        self.previewURL = previewURL
        self.creditsLeft = creditsLeft
    }
}

public enum MakeMeshesError: Error, LocalizedError, Equatable, Sendable {
    case invalidEndpoint(String)
    case invalidPrompt
    case missingAPIKey
    case transport(String)
    case http(status: Int, message: String)
    case invalidResponse(String)
    case jobFailed(String)
    case missingDownload
    case invalidGLB
    case timeout(seconds: Double)

    public var errorDescription: String? {
        switch self {
        case .invalidEndpoint(let value):
            return "makemeshes endpoint is not a valid http(s) URL: \(value)"
        case .invalidPrompt:
            return "Type a prompt for the model first."
        case .missingAPIKey:
            return "No makemeshes API key. Paste one in the Copilot panel (saved in macOS Keychain) or set MAKEMESHES_API_KEY."
        case .transport(let message):
            return "Could not reach makemeshes: \(message)"
        case .http(let status, let message):
            return "makemeshes returned HTTP \(status): \(message)"
        case .invalidResponse(let message):
            return "makemeshes returned an unexpected response: \(message)"
        case .jobFailed(let message):
            return "makemeshes could not finish the job: \(message)"
        case .missingDownload:
            return "makemeshes finished but returned no GLB download URL."
        case .invalidGLB:
            return "makemeshes returned model data that is not a .glb file."
        case .timeout(let seconds):
            return "makemeshes did not finish within \(Int(seconds))s. Try again later or raise the timeout."
        }
    }
}

// MARK: Output files

public enum MakeMeshesOutput {
    public static func slug(from prompt: String) -> String {
        let lowered = prompt.lowercased()
        var result = ""
        var lastWasDash = false
        for scalar in lowered.unicodeScalars {
            let isLetter = CharacterSet.alphanumerics.contains(scalar)
            if isLetter {
                result.unicodeScalars.append(scalar)
                lastWasDash = false
            } else if !lastWasDash, !result.isEmpty {
                result.append("-")
                lastWasDash = true
            }
        }
        while result.hasSuffix("-") { result.removeLast() }
        if result.count > 40 { result = String(result.prefix(40)) }
        while result.hasSuffix("-") { result.removeLast() }
        return result.isEmpty ? "model" : result
    }

    public static func timestamp(_ date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: date)
    }

    public static func fileName(prompt: String, date: Date = Date()) -> String {
        "\(timestamp(date))_\(slug(from: prompt)).glb"
    }

    public static func previewFileName(prompt: String, date: Date = Date()) -> String {
        "\(timestamp(date))_\(slug(from: prompt))_preview.png"
    }

    /// Saves the GLB (and optional preview PNG) under
    /// `<sceneFolder>/generated/<timestamp>_<slug>.glb` and
    /// `<timestamp>_<slug>_preview.png`. If the name exists, appends
    /// -2, -3, … so nothing is overwritten.
    public static func save(
        glbData: Data,
        previewData: Data?,
        prompt: String,
        sceneFolder: URL,
        date: Date = Date()
    ) throws -> (glb: URL, preview: URL?) {
        let fileManager = FileManager.default
        let folder = sceneFolder.appendingPathComponent("generated", isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let base = "\(timestamp(date))_\(slug(from: prompt))"
        var suffix = 1
        var stem = base
        var glbURL = folder.appendingPathComponent("\(stem).glb")
        while fileManager.fileExists(atPath: glbURL.path)
            || fileManager.fileExists(atPath: folder
                .appendingPathComponent("\(stem)_preview.png").path) {
            suffix += 1
            stem = "\(base)-\(suffix)"
            glbURL = folder.appendingPathComponent("\(stem).glb")
        }
        try glbData.write(to: glbURL, options: .atomic)
        var previewURL: URL?
        if let previewData {
            let url = folder.appendingPathComponent("\(stem)_preview.png")
            if (try? previewData.write(to: url, options: .atomic)) != nil {
                previewURL = url
            }
        }
        return (glbURL, previewURL)
    }
}

// MARK: Client

public struct MakeMeshesClient {
    public typealias Transport = (URLRequest) async throws -> CopilotHTTPResponse

    public var transport: Transport

    public init(transport: @escaping Transport = CopilotImageClient.liveTransport) {
        self.transport = transport
    }

    // MARK: Request builders

    public static func submitRequest(
        prompt: String,
        settings: MakeMeshesSettings,
        apiKey: String? = nil
    ) throws -> URLRequest {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw MakeMeshesError.invalidPrompt }
        let key = (apiKey ?? settings.trimmedAPIKey)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw MakeMeshesError.missingAPIKey }
        guard let url = URL(string: settings.resolvedEndpoint + "/jobs"),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host != nil else {
            throw MakeMeshesError.invalidEndpoint(settings.resolvedEndpoint)
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("Bearer \(key)", forHTTPHeaderField: "authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var params: [String: Any] = [
            "faces": settings.clampedFaces,
            "texture_size": settings.clampedTextureSize,
        ]
        if let detail = settings.resolvedDetail {
            params["detail"] = detail
        }
        let body: [String: Any] = [
            "type": "mesh",
            "prompt": trimmed,
            "params": params,
        ]
        request.httpBody = try JSONSerialization.data(
            withJSONObject: body, options: [.sortedKeys])
        return request
    }

    public static func jobRequest(
        jobID: String,
        settings: MakeMeshesSettings,
        apiKey: String? = nil
    ) throws -> URLRequest {
        let id = jobID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else {
            throw MakeMeshesError.invalidResponse("missing job id")
        }
        let key = (apiKey ?? settings.trimmedAPIKey)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw MakeMeshesError.missingAPIKey }
        guard let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: settings.resolvedEndpoint + "/jobs/\(encoded)"),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host != nil
        else { throw MakeMeshesError.invalidEndpoint(settings.resolvedEndpoint) }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 60
        request.setValue("Bearer \(key)", forHTTPHeaderField: "authorization")
        return request
    }

    // MARK: Response parsing

    private static func jsonObject(_ data: Data) throws -> [String: Any] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw MakeMeshesError.invalidResponse("response was not a JSON object")
        }
        return object
    }

    static func errorMessage(from data: Data) -> String {
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let error = object["error"] as? [String: Any] {
                let code = error["code"] as? String ?? ""
                let message = error["message"] as? String ?? ""
                let parts = [message, code.isEmpty ? "" : "(\(code))"]
                    .filter { !$0.isEmpty }
                if !parts.isEmpty { return parts.joined(separator: " ") }
            }
            if let message = object["message"] as? String, !message.isEmpty {
                return message
            }
        }
        let text = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? "no error message" : String(text.prefix(400))
    }

    private static func intValue(_ value: Any?) -> Int? {
        if value is NSNull { return nil }
        if let number = value as? NSNumber { return number.intValue }
        if let string = value as? String { return Int(string) }
        return nil
    }

    private static func stringValue(_ value: Any?) -> String? {
        guard let string = value as? String else { return nil }
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public static func parseSubmitResponse(_ data: Data) throws -> String {
        try parseSubmitResult(data).id
    }

    static func parseSubmitResult(
        _ data: Data
    ) throws -> (id: String, creditsLeft: Int?) {
        let object = try jsonObject(data)
        let job = object["job"] as? [String: Any] ?? object
        guard let id = stringValue(job["id"]) else {
            throw MakeMeshesError.invalidResponse(errorMessage(from: data))
        }
        return (id, intValue(object["credits_left"]))
    }

    public static func parseJobResponse(
        _ data: Data
    ) throws -> (job: MakeMeshesJob, creditsLeft: Int?) {
        let object = try jsonObject(data)
        let raw = object["job"] as? [String: Any] ?? object
        guard let id = stringValue(raw["id"]),
              let status = stringValue(raw["status"]) else {
            throw MakeMeshesError.invalidResponse(errorMessage(from: data))
        }
        let queueRaw = raw["queue"] as? [String: Any] ?? [:]
        let queue = MakeMeshesQueueInfo(
            position: intValue(queueRaw["position"]),
            startsInSeconds: intValue(queueRaw["starts_in_seconds"]),
            doneInSeconds: intValue(queueRaw["done_in_seconds"]),
            label: stringValue(queueRaw["label"])
        )
        let errorText = stringValue(raw["error"]) ?? stringValue(raw["error_reason"])
        let job = MakeMeshesJob(
            id: id,
            type: stringValue(raw["type"]) ?? "mesh",
            status: status,
            progress: intValue(raw["progress"]) ?? 0,
            prompt: stringValue(raw["prompt"]) ?? "",
            queue: queue,
            downloadURL: stringValue(raw["download_url"]),
            previewURL: stringValue(raw["preview_url"]),
            previewKind: stringValue(raw["preview_kind"]),
            error: errorText
        )
        return (job, intValue(object["credits_left"]))
    }

    public static func isGLB(_ data: Data) -> Bool {
        data.count >= 12 && Array(data.prefix(4)) == [0x67, 0x6C, 0x54, 0x46]
    }

    /// Resolves an absolute URL or a host-relative URL ("/files/…")
    /// against the endpoint's origin.
    public static func resolveFileURL(
        _ value: String, settings: MakeMeshesSettings
    ) -> URL? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
            return URL(string: trimmed)
        }
        let path = trimmed.hasPrefix("/") ? trimmed : "/" + trimmed
        return URL(string: settings.baseOrigin + path)
    }

    // MARK: Generation flow

    private func send(_ request: URLRequest) async throws -> CopilotHTTPResponse {
        do {
            let response = try await transport(request)
            if Task.isCancelled { throw CancellationError() }
            return response
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as MakeMeshesError {
            throw error
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw MakeMeshesError.transport(error.localizedDescription)
        }
    }

    private func requireOK(_ response: CopilotHTTPResponse) throws {
        guard (200...299).contains(response.statusCode) else {
            throw MakeMeshesError.http(
                status: response.statusCode,
                message: Self.errorMessage(from: response.body))
        }
    }

    private func download(
        _ value: String,
        settings: MakeMeshesSettings
    ) async throws -> Data {
        guard let url = Self.resolveFileURL(value, settings: settings) else {
            throw MakeMeshesError.invalidResponse("download URL is invalid")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 300
        let response = try await send(request)
        try requireOK(response)
        guard !response.body.isEmpty else {
            throw MakeMeshesError.invalidResponse("download was empty")
        }
        return response.body
    }

    /// Submits a mesh prompt, polls `/jobs/<id>` until complete or failed,
    /// and downloads the GLB and (when present) the preview PNG. Cancelling
    /// the calling task stops polling and throws CancellationError.
    public func generateModel(
        prompt: String,
        settings: MakeMeshesSettings = MakeMeshesSettings(),
        apiKey: String? = nil,
        onProgress: ((MakeMeshesJob) -> Void)? = nil
    ) async throws -> MakeMeshesResult {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw MakeMeshesError.invalidPrompt }
        let key = (apiKey ?? settings.trimmedAPIKey)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw MakeMeshesError.missingAPIKey }

        let submit = try Self.submitRequest(
            prompt: trimmed, settings: settings, apiKey: key)
        let submitResponse = try await send(submit)
        try requireOK(submitResponse)
        let submitted = try Self.parseSubmitResult(submitResponse.body)
        let jobID = submitted.id

        let deadline = Date().addingTimeInterval(settings.clampedTimeout)
        let sleepNanos = UInt64(settings.clampedPollInterval * 1_000_000_000)
        var creditsLeft: Int? = submitted.creditsLeft

        while true {
            try Task.checkCancellation()
            let pollResponse = try await send(
                try Self.jobRequest(jobID: jobID, settings: settings, apiKey: key))
            if pollResponse.statusCode == 429 || pollResponse.statusCode == 503 {
                if Date() >= deadline {
                    throw MakeMeshesError.timeout(seconds: settings.clampedTimeout)
                }
                try await Task.sleep(nanoseconds: sleepNanos)
                continue
            }
            if pollResponse.statusCode == 404 {
                throw MakeMeshesError.invalidResponse(
                    "job \(jobID) was not found on makemeshes")
            }
            try requireOK(pollResponse)
            let parsed = try Self.parseJobResponse(pollResponse.body)
            creditsLeft = parsed.creditsLeft ?? creditsLeft
            let job = parsed.job
            onProgress?(job)
            if job.isFailed {
                throw MakeMeshesError.jobFailed(
                    job.error ?? "the job reported status failed")
            }
            if job.isComplete {
                guard let downloadURL = job.downloadURL else {
                    throw MakeMeshesError.missingDownload
                }
                let glbData = try await download(downloadURL, settings: settings)
                guard Self.isGLB(glbData) else { throw MakeMeshesError.invalidGLB }
                var previewData: Data?
                if let previewURL = job.previewURL,
                   job.previewKind == nil || job.previewKind == "image" {
                    previewData = try? await download(previewURL, settings: settings)
                    if let data = previewData, data.isEmpty { previewData = nil }
                }
                return MakeMeshesResult(
                    glbData: glbData,
                    previewData: previewData,
                    jobID: jobID,
                    prompt: trimmed,
                    faces: settings.clampedFaces,
                    textureSize: settings.clampedTextureSize,
                    detail: settings.resolvedDetail,
                    downloadURL: downloadURL,
                    previewURL: job.previewURL,
                    creditsLeft: creditsLeft
                )
            }
            if Date() >= deadline {
                throw MakeMeshesError.timeout(seconds: settings.clampedTimeout)
            }
            try await Task.sleep(nanoseconds: sleepNanos)
        }
    }
}
