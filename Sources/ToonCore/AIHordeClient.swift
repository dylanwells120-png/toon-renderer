import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(ImageIO) && canImport(CoreGraphics)
import CoreGraphics
import ImageIO
#endif

// MARK: - AI Horde (free, anonymous-capable image generation)
//
// AI Horde is a crowdsourced queue of volunteer image workers. Anonymous
// requests use the key "0000000000" and must stay small: the anonymous
// default is Flux.1-Schnell fp8 (Compact), 512x512, 4 steps. A registered
// key unlocks bigger images and shorter queues; with a registered key the
// default is 1024x576 (still Flux schnell, 4 steps), and a refused larger
// request retries at the smaller 512x512 fallback. Endpoint, model, size,
// steps, poll interval and timeout are configurable. Settings (including
// an optional key) live in a local-only file under Application Support.

public struct AIHordeSettings: Codable, Equatable, Sendable {
    public static let defaultEndpoint = "https://aihorde.net/api/v2"
    public static let defaultModel = "Flux.1-Schnell fp8 (Compact)"
    public static let anonymousAPIKey = "0000000000"
    public static let anonymousDefaultWidth = 512
    public static let anonymousDefaultHeight = 512
    public static let registeredDefaultWidth = 1024
    public static let registeredDefaultHeight = 576
    public static let fallbackWidth = 512
    public static let fallbackHeight = 512
    public static let defaultClientAgent =
        "ToonStudio:\(ToonStudioVersion.version):https://github.com/dylanwells120-png/toon-renderer"

    public var endpoint: String
    /// Blank means anonymous ("0000000000"). A registered key unlocks
    /// bigger images and shorter queues. Kept in the local settings file.
    public var apiKey: String
    public var model: String
    public var width: Int
    public var height: Int
    public var steps: Int
    public var pollIntervalSeconds: Double
    public var timeoutSeconds: Double
    public var clientAgent: String

    public init(
        endpoint: String = AIHordeSettings.defaultEndpoint,
        apiKey: String = "",
        model: String = AIHordeSettings.defaultModel,
        width: Int = AIHordeSettings.anonymousDefaultWidth,
        height: Int = AIHordeSettings.anonymousDefaultHeight,
        steps: Int = 4,
        pollIntervalSeconds: Double = 2.5,
        timeoutSeconds: Double = 1200,
        clientAgent: String = AIHordeSettings.defaultClientAgent
    ) {
        self.endpoint = endpoint
        self.apiKey = apiKey
        self.model = model
        self.width = width
        self.height = height
        self.steps = steps
        self.pollIntervalSeconds = pollIntervalSeconds
        self.timeoutSeconds = timeoutSeconds
        self.clientAgent = clientAgent
    }

    enum CodingKeys: String, CodingKey {
        case endpoint, apiKey, model, width, height, steps
        case pollIntervalSeconds, timeoutSeconds, clientAgent
    }

    /// Missing fields in a hand-edited local file fall back to sensible
    /// defaults. A file with a registered key defaults to the larger
    /// 1024x576 landscape size; a blank/anonymous key defaults to 512x512.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let endpoint = try container.decodeIfPresent(String.self, forKey: .endpoint)
            ?? Self.defaultEndpoint
        let apiKey = try container.decodeIfPresent(String.self, forKey: .apiKey) ?? ""
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let registered = !trimmedKey.isEmpty && trimmedKey != Self.anonymousAPIKey
        self.init(
            endpoint: endpoint,
            apiKey: apiKey,
            model: try container.decodeIfPresent(String.self, forKey: .model)
                ?? Self.defaultModel,
            width: try container.decodeIfPresent(Int.self, forKey: .width)
                ?? (registered ? Self.registeredDefaultWidth : Self.anonymousDefaultWidth),
            height: try container.decodeIfPresent(Int.self, forKey: .height)
                ?? (registered ? Self.registeredDefaultHeight : Self.anonymousDefaultHeight),
            steps: try container.decodeIfPresent(Int.self, forKey: .steps) ?? 4,
            pollIntervalSeconds: try container.decodeIfPresent(
                Double.self, forKey: .pollIntervalSeconds) ?? 2.5,
            timeoutSeconds: try container.decodeIfPresent(
                Double.self, forKey: .timeoutSeconds) ?? 1200,
            clientAgent: try container.decodeIfPresent(String.self, forKey: .clientAgent)
                ?? Self.defaultClientAgent)
    }

    /// True when a real registered key (not blank and not the anonymous
    /// placeholder) is configured.
    public var hasRegisteredKey: Bool {
        let value = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        return !value.isEmpty && value != Self.anonymousAPIKey
    }

    /// Endpoint with a trailing slash removed and `/api/v2` added when
    /// the user only typed the host (e.g. https://aihorde.net).
    public var resolvedEndpoint: String {
        var value = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { value = Self.defaultEndpoint }
        while value.hasSuffix("/") { value.removeLast() }
        if !value.contains("/api/v2") { value += "/api/v2" }
        return value
    }

    public var resolvedAPIKey: String {
        let value = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? Self.anonymousAPIKey : value
    }

    public var resolvedModel: String {
        let value = model.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? Self.defaultModel : value
    }

    public var resolvedClientAgent: String {
        let value = clientAgent.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? Self.defaultClientAgent : value
    }

    /// AI Horde requires width and height to be multiples of 64.
    public var snappedWidth: Int { Self.snapDimension(width) }
    public var snappedHeight: Int { Self.snapDimension(height) }
    public var clampedSteps: Int { max(1, min(500, steps)) }
    public var clampedPollInterval: Double {
        pollIntervalSeconds.isFinite ? max(0.01, pollIntervalSeconds) : 2.5
    }
    public var clampedTimeout: Double {
        timeoutSeconds.isFinite ? max(1, timeoutSeconds) : 1200
    }

    public static func snapDimension(_ value: Int) -> Int {
        let clamped = max(64, min(3072, value))
        let rounded = Int((Double(clamped) / 64.0).rounded()) * 64
        return max(64, min(3072, rounded))
    }

    /// Reads settings from the environment for MCP/headless use.
    public static func fromEnvironment(
        _ environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> AIHordeSettings {
        var settings = AIHordeSettings()
        if let value = environment["AIHORDE_ENDPOINT"]?
            .trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty {
            settings.endpoint = value
        }
        if let value = environment["AIHORDE_MODEL"]?
            .trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty {
            settings.model = value
        }
        if let value = environment["AIHORDE_API_KEY"]?
            .trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty {
            settings.apiKey = value
            if settings.hasRegisteredKey {
                settings.width = Self.registeredDefaultWidth
                settings.height = Self.registeredDefaultHeight
            }
        }
        if let value = environment["AIHORDE_WIDTH"], let number = Int(value) {
            settings.width = number
        }
        if let value = environment["AIHORDE_HEIGHT"], let number = Int(value) {
            settings.height = number
        }
        if let value = environment["AIHORDE_STEPS"], let number = Int(value) {
            settings.steps = number
        }
        if let value = environment["AIHORDE_TIMEOUT_SECONDS"], let number = Double(value) {
            settings.timeoutSeconds = number
        }
        return settings
    }

    public static let userDefaultsKey = "copilot.aiHordeSettings"

    /// Local-only settings file (never in the git repo):
    /// `~/Library/Application Support/Toon Studio/aihorde.json`.
    /// `AIHORDE_SETTINGS_PATH` overrides it for tests and headless runs.
    public static var defaultLocalSettingsURL: URL {
        if let override = ProcessInfo.processInfo.environment["AIHORDE_SETTINGS_PATH"]?
            .trimmingCharacters(in: .whitespacesAndNewlines), !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        let fileManager = FileManager.default
        let base = fileManager.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        ).first ?? fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("Toon Studio", isDirectory: true)
            .appendingPathComponent("aihorde.json", isDirectory: false)
    }

    public static func loadLocal(
        from url: URL = AIHordeSettings.defaultLocalSettingsURL
    ) -> AIHordeSettings? {
        guard let data = try? Data(contentsOf: url),
              let settings = try? JSONDecoder().decode(AIHordeSettings.self, from: data)
        else { return nil }
        return settings
    }

    /// Writes the local settings file atomically with owner-only permissions.
    public func saveLocal(
        to url: URL = AIHordeSettings.defaultLocalSettingsURL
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

    /// Defaults-only load (legacy API and tests): reads UserDefaults.
    public static func load(
        from defaults: UserDefaults = .standard,
        key: String = AIHordeSettings.userDefaultsKey
    ) -> AIHordeSettings {
        guard let data = defaults.data(forKey: key),
              let settings = try? JSONDecoder().decode(AIHordeSettings.self, from: data)
        else { return AIHordeSettings() }
        return settings
    }

    /// Loads the local-only settings file first; falls back to legacy
    /// UserDefaults (without ever requiring a key there), then to the
    /// small anonymous defaults.
    public static func load(
        from defaults: UserDefaults = .standard,
        key: String = AIHordeSettings.userDefaultsKey,
        localURL: URL = AIHordeSettings.defaultLocalSettingsURL
    ) -> AIHordeSettings {
        if let local = loadLocal(from: localURL) { return local }
        return load(from: defaults, key: key)
    }

    /// Defaults-only save; never writes the API key.
    public func save(
        to defaults: UserDefaults = .standard,
        key: String = AIHordeSettings.userDefaultsKey
    ) {
        var sanitized = self
        sanitized.apiKey = ""
        if let data = try? JSONEncoder().encode(sanitized) {
            defaults.set(data, forKey: key)
        }
    }

    /// Saves to the local-only settings file (owner-only permissions) and
    /// mirrors the non-secret legacy settings into UserDefaults.
    public func save(
        to defaults: UserDefaults = .standard,
        key: String = AIHordeSettings.userDefaultsKey,
        localURL: URL
    ) {
        try? saveLocal(to: localURL)
        save(to: defaults, key: key)
    }
}

public struct AIHordeProgress: Equatable, Sendable {
    public var finished: Int
    public var processing: Int
    public var waiting: Int
    public var restarted: Int
    public var done: Bool
    public var faulted: Bool
    public var waitTime: Int
    public var queuePosition: Int
    public var isPossible: Bool
    public var kudos: Double
    public var message: String?

    public init(
        finished: Int = 0, processing: Int = 0, waiting: Int = 0,
        restarted: Int = 0, done: Bool = false, faulted: Bool = false,
        waitTime: Int = 0, queuePosition: Int = 0, isPossible: Bool = true,
        kudos: Double = 0, message: String? = nil
    ) {
        self.finished = finished
        self.processing = processing
        self.waiting = waiting
        self.restarted = restarted
        self.done = done
        self.faulted = faulted
        self.waitTime = waitTime
        self.queuePosition = queuePosition
        self.isPossible = isPossible
        self.kudos = kudos
        self.message = message
    }

    /// One-line status for the panel and logs.
    public var summary: String {
        if faulted { return "AI Horde reported a fault." }
        if done { return "Generation finished." }
        var parts: [String] = []
        if queuePosition > 0 {
            parts.append("queue position \(queuePosition)")
        } else if waiting > 0 {
            parts.append("\(waiting) waiting")
        }
        if waitTime > 0 { parts.append("wait ~\(waitTime)s") }
        if processing > 0 { parts.append("\(processing) processing") }
        if finished > 0 { parts.append("\(finished) finished") }
        if !isPossible { parts.append("no eligible workers right now") }
        if let message, !message.isEmpty { parts.append(message) }
        return parts.isEmpty ? "Waiting for a worker…" : parts.joined(separator: " · ")
    }
}

public struct AIHordeSubmitResponse: Equatable, Sendable {
    public var id: String
    public var kudos: Double
    public var message: String?
    public var warnings: [String]
}

public struct AIHordeGeneration: Equatable, Sendable {
    public var img: String
    public var seed: String?
    public var model: String?
    public var workerName: String?
    public var censored: Bool
    public var state: String
}

public struct AIHordeStatus: Equatable, Sendable {
    public var progress: AIHordeProgress
    public var generations: [AIHordeGeneration]
    public var shared: Bool
}

public struct AIHordeImageResult: Equatable, Sendable {
    public var data: Data
    public var mimeType: String
    public var seed: String?
    public var model: String?
    public var workerName: String?
    public var censored: Bool
    public var requestID: String
    public var prompt: String
    public var kudos: Double
    public var width: Int
    public var height: Int
    public var usedFallback: Bool
    public var fallbackReason: String?
}

public enum AIHordeError: Error, LocalizedError, Sendable {
    case invalidEndpoint(String)
    case invalidPrompt
    case transport(String)
    case http(status: Int, message: String)
    case invalidResponse(String)
    case requestNotFound
    case faulted(String)
    case timeout(seconds: Double)
    case noImage
    case invalidImageData

    public var errorDescription: String? {
        switch self {
        case .invalidEndpoint(let value):
            return "AI Horde endpoint is not a valid http(s) URL: \(value)"
        case .invalidPrompt:
            return "Type a prompt for the image first."
        case .transport(let message):
            return "Could not reach AI Horde: \(message)"
        case .http(let status, let message):
            return "AI Horde returned HTTP \(status): \(message)"
        case .invalidResponse(let message):
            return "AI Horde returned an unexpected response: \(message)"
        case .requestNotFound:
            return "AI Horde lost or expired the request. Try again."
        case .faulted(let message):
            return "AI Horde could not finish the request: \(message)"
        case .timeout(let seconds):
            return "AI Horde did not finish within \(Int(seconds))s. The request was cancelled. Try again later, raise the timeout, or add a registered API key for a shorter queue."
        case .noImage:
            return "AI Horde finished but returned no image."
        case .invalidImageData:
            return "AI Horde returned image data that could not be decoded."
        }
    }
}

// MARK: Image format helpers

public enum AIHordeImageConverter {
    public static func isPNG(_ data: Data) -> Bool {
        data.count >= 8 && Array(data.prefix(8)) == [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    }

    public static func mimeType(for data: Data) -> String {
        if isPNG(data) { return "image/png" }
        if data.count >= 3, Array(data.prefix(3)) == [0xFF, 0xD8, 0xFF] {
            return "image/jpeg"
        }
        if data.count >= 12 {
            let riff = String(decoding: data.prefix(4), as: UTF8.self)
            let webp = String(decoding: data.dropFirst(8).prefix(4), as: UTF8.self)
            if riff == "RIFF" && webp == "WEBP" { return "image/webp" }
        }
        return "application/octet-stream"
    }

    /// Converts WebP/JPEG/PNG bytes to PNG. On macOS this uses ImageIO;
    /// on platforms without ImageIO, PNG input passes through unchanged.
    public static func pngData(from data: Data, mimeType: String? = nil) -> Data? {
        if isPNG(data) { return data }
        #if canImport(ImageIO) && canImport(CoreGraphics)
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output as CFMutableData, "public.png" as CFString, 1, nil
        ) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
        #else
        return nil
        #endif
    }
}

// MARK: Output files

public enum AIHordeOutput {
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
        return result.isEmpty ? "image" : result
    }

    public static func timestamp(_ date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: date)
    }

    public static func fileName(prompt: String, date: Date = Date()) -> String {
        "\(timestamp(date))_\(slug(from: prompt)).png"
    }

    /// Saves PNG bytes under `<sceneFolder>/generated/<timestamp>_<slug>.png`.
    /// If that name exists, appends -2, -3, … so nothing is overwritten.
    @discardableResult
    public static func savePNG(
        _ pngData: Data,
        prompt: String,
        sceneFolder: URL,
        date: Date = Date()
    ) throws -> URL {
        let folder = sceneFolder.appendingPathComponent("generated", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let base = "\(timestamp(date))_\(slug(from: prompt))"
        var candidate = folder.appendingPathComponent("\(base).png")
        var suffix = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(base)-\(suffix).png")
            suffix += 1
        }
        try pngData.write(to: candidate, options: .atomic)
        return candidate
    }
}

// MARK: Client

public struct AIHordeClient {
    public typealias Transport = (URLRequest) async throws -> CopilotHTTPResponse

    public var transport: Transport

    public init(transport: @escaping Transport = CopilotImageClient.liveTransport) {
        self.transport = transport
    }

    // MARK: Request builders

    public static func submitRequest(
        prompt: String,
        settings: AIHordeSettings
    ) throws -> URLRequest {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw AIHordeError.invalidPrompt }
        guard let url = URL(string: settings.resolvedEndpoint + "/generate/async"),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host != nil else {
            throw AIHordeError.invalidEndpoint(settings.resolvedEndpoint)
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue(settings.resolvedAPIKey, forHTTPHeaderField: "apikey")
        request.setValue(settings.resolvedClientAgent, forHTTPHeaderField: "Client-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let params: [String: Any] = [
            "sampler_name": "k_euler",
            "cfg_scale": 1,
            "steps": settings.clampedSteps,
            "width": settings.snappedWidth,
            "height": settings.snappedHeight,
            "n": 1,
            "karras": true,
            "clip_skip": 1,
        ]
        let body: [String: Any] = [
            "prompt": trimmed,
            "params": params,
            "models": [settings.resolvedModel],
            "nsfw": false,
            "censor_nsfw": true,
            "r2": true,
            "shared": false,
            "trusted_workers": false,
            "slow_workers": true,
            "replacement_filter": true,
        ]
        request.httpBody = try JSONSerialization.data(
            withJSONObject: body, options: [.sortedKeys])
        return request
    }

    public static func checkRequest(
        requestID: String,
        settings: AIHordeSettings
    ) throws -> URLRequest {
        try pollRequest(
            requestID: requestID, settings: settings,
            path: "check", method: "GET")
    }

    public static func statusRequest(
        requestID: String,
        settings: AIHordeSettings
    ) throws -> URLRequest {
        try pollRequest(
            requestID: requestID, settings: settings,
            path: "status", method: "GET")
    }

    public static func cancelRequest(
        requestID: String,
        settings: AIHordeSettings
    ) throws -> URLRequest {
        try pollRequest(
            requestID: requestID, settings: settings,
            path: "status", method: "DELETE")
    }

    private static func pollRequest(
        requestID: String,
        settings: AIHordeSettings,
        path: String,
        method: String
    ) throws -> URLRequest {
        let id = requestID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { throw AIHordeError.invalidResponse("missing request id") }
        guard let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: settings.resolvedEndpoint + "/generate/\(path)/\(encoded)"),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host != nil
        else { throw AIHordeError.invalidEndpoint(settings.resolvedEndpoint) }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 60
        request.setValue(settings.resolvedAPIKey, forHTTPHeaderField: "apikey")
        request.setValue(settings.resolvedClientAgent, forHTTPHeaderField: "Client-Agent")
        return request
    }

    // MARK: Response parsing

    private static func jsonObject(_ data: Data) throws -> [String: Any] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AIHordeError.invalidResponse("response was not a JSON object")
        }
        return object
    }

    private static func errorMessage(from data: Data) -> String {
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            var parts: [String] = []
            if let message = object["message"] as? String, !message.isEmpty {
                parts.append(message)
            }
            if let rc = object["rc"] as? String, !rc.isEmpty {
                parts.append("(\(rc))")
            }
            if let errors = object["errors"] as? [String: Any], !errors.isEmpty {
                let details = errors.keys.sorted().compactMap { key -> String? in
                    guard let value = errors[key] as? String else { return nil }
                    return "\(key): \(value)"
                }
                if !details.isEmpty { parts.append(details.joined(separator: "; ")) }
            }
            if !parts.isEmpty { return parts.joined(separator: " ") }
        }
        let text = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? "no error message" : String(text.prefix(400))
    }

    private static func intValue(_ value: Any?) -> Int {
        if let number = value as? NSNumber { return number.intValue }
        if let string = value as? String, let number = Int(string) { return number }
        return 0
    }

    private static func doubleValue(_ value: Any?) -> Double {
        if let number = value as? NSNumber { return number.doubleValue }
        if let string = value as? String, let number = Double(string) { return number }
        return 0
    }

    private static func boolValue(_ value: Any?) -> Bool? {
        if let number = value as? NSNumber { return number.boolValue }
        if let string = value as? String {
            switch string.lowercased() {
            case "true", "1", "yes": return true
            case "false", "0", "no": return false
            default: return nil
            }
        }
        return nil
    }

    private static func progress(from object: [String: Any]) throws -> AIHordeProgress {
        let hasProgressKey = object["done"] != nil || object["queue_position"] != nil
            || object["waiting"] != nil || object["processing"] != nil
            || object["finished"] != nil
        guard hasProgressKey else {
            throw AIHordeError.invalidResponse(errorMessage(from: try JSONSerialization.data(withJSONObject: object)))
        }
        return AIHordeProgress(
            finished: intValue(object["finished"]),
            processing: intValue(object["processing"]),
            waiting: intValue(object["waiting"]),
            restarted: intValue(object["restarted"]),
            done: boolValue(object["done"]) ?? false,
            faulted: boolValue(object["faulted"]) ?? false,
            waitTime: intValue(object["wait_time"]),
            queuePosition: intValue(object["queue_position"]),
            isPossible: boolValue(object["is_possible"]) ?? true,
            kudos: doubleValue(object["kudos"]),
            message: object["message"] as? String
        )
    }

    public static func parseSubmitResponse(_ data: Data) throws -> AIHordeSubmitResponse {
        let object = try jsonObject(data)
        guard let id = object["id"] as? String, !id.isEmpty else {
            throw AIHordeError.invalidResponse(errorMessage(from: data))
        }
        var warnings: [String] = []
        if let rawWarnings = object["warnings"] as? [[String: Any]] {
            for warning in rawWarnings {
                if let message = warning["message"] as? String, !message.isEmpty {
                    warnings.append(message)
                }
            }
        }
        return AIHordeSubmitResponse(
            id: id,
            kudos: doubleValue(object["kudos"]),
            message: object["message"] as? String,
            warnings: warnings
        )
    }

    public static func parseCheckResponse(_ data: Data) throws -> AIHordeProgress {
        let object = try jsonObject(data)
        return try progress(from: object)
    }

    public static func parseStatusResponse(_ data: Data) throws -> AIHordeStatus {
        let object = try jsonObject(data)
        let progress = try progress(from: object)
        var generations: [AIHordeGeneration] = []
        if let raw = object["generations"] as? [[String: Any]] {
            for item in raw {
                let img = item["img"] as? String ?? ""
                let seed: String?
                if let value = item["seed"] as? String {
                    seed = value
                } else if let number = item["seed"] as? NSNumber {
                    seed = number.stringValue
                } else {
                    seed = nil
                }
                generations.append(AIHordeGeneration(
                    img: img,
                    seed: seed,
                    model: item["model"] as? String,
                    workerName: item["worker_name"] as? String,
                    censored: boolValue(item["censored"]) ?? false,
                    state: item["state"] as? String ?? "ok"
                ))
            }
        }
        return AIHordeStatus(
            progress: progress,
            generations: generations,
            shared: boolValue(object["shared"]) ?? false
        )
    }

    // MARK: Image resolution

    private static func resolveImage(
        _ generation: AIHordeGeneration,
        settings: AIHordeSettings,
        transport: Transport
    ) async throws -> (data: Data, mimeType: String) {
        let img = generation.img.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !img.isEmpty else { throw AIHordeError.noImage }
        if img.hasPrefix("http://") || img.hasPrefix("https://") {
            guard let url = URL(string: img) else {
                throw AIHordeError.invalidResponse("image URL is invalid")
            }
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.timeoutInterval = 120
            request.setValue(settings.resolvedClientAgent, forHTTPHeaderField: "Client-Agent")
            let response: CopilotHTTPResponse
            do {
                response = try await transport(request)
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as AIHordeError {
                throw error
            } catch {
                if Task.isCancelled { throw CancellationError() }
                throw AIHordeError.transport(error.localizedDescription)
            }
            if Task.isCancelled { throw CancellationError() }
            guard (200...299).contains(response.statusCode) else {
                throw AIHordeError.http(
                    status: response.statusCode,
                    message: "image download failed")
            }
            guard !response.body.isEmpty else { throw AIHordeError.invalidImageData }
            let headerMime = response.headers.first {
                $0.key.lowercased() == "content-type"
            }?.value.components(separatedBy: ";").first?
                .trimmingCharacters(in: .whitespaces)
            let sniffed = AIHordeImageConverter.mimeType(for: response.body)
            let mime = (headerMime?.hasPrefix("image/") == true) ? headerMime! : sniffed
            return (response.body, mime)
        }
        var payload = img
        var mime = "image/webp"
        if payload.hasPrefix("data:"), let range = payload.range(of: "base64,") {
            let rawHeader = String(payload[payload.index(payload.startIndex, offsetBy: 5)..<range.lowerBound])
            let header = rawHeader.split(separator: ";", maxSplits: 1).first
                .map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
            if header.hasPrefix("image/") { mime = header }
            payload = String(payload[range.upperBound...])
        }
        guard let data = Data(base64Encoded: payload, options: [.ignoreUnknownCharacters]),
              !data.isEmpty else {
            throw AIHordeError.invalidImageData
        }
        let sniffed = AIHordeImageConverter.mimeType(for: data)
        if sniffed.hasPrefix("image/") { mime = sniffed }
        return (data, mime)
    }

    // MARK: Generation flow

    private func send(_ request: URLRequest) async throws -> CopilotHTTPResponse {
        do {
            let response = try await transport(request)
            if Task.isCancelled { throw CancellationError() }
            return response
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as AIHordeError {
            throw error
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw AIHordeError.transport(error.localizedDescription)
        }
    }

    private func requireOK(_ response: CopilotHTTPResponse) throws {
        guard (200...299).contains(response.statusCode) else {
            if response.statusCode == 404 { throw AIHordeError.requestNotFound }
            throw AIHordeError.http(
                status: response.statusCode,
                message: Self.errorMessage(from: response.body))
        }
    }

    /// Best-effort remote cancel. Runs in an unstructured task so it can
    /// still reach the server after the caller's task is cancelled.
    private func cancelRemote(requestID: String, settings: AIHordeSettings) async {
        guard let request = try? Self.cancelRequest(
            requestID: requestID, settings: settings) else { return }
        let transport = self.transport
        await Task {
            _ = try? await transport(request)
        }.value
    }

    /// Wraps an HTTP error returned by the submit call itself (not by
    /// polling/status), so only submit refusals can trigger the fallback.
    private struct SubmitFailure: Error {
        let error: AIHordeError
    }

    /// A refused larger request (for example a registered key without
    /// enough kudos, or an anonymous request above 512x512) retries once
    /// at the 512x512 free fallback size. Only submit-stage HTTP 400/403
    /// refusals qualify; bad keys (401), rate limits (429), server errors
    /// and polling/status errors propagate without a second request.
    private static func fallbackSettings(
        for settings: AIHordeSettings, after error: AIHordeError
    ) -> AIHordeSettings? {
        guard case .http(let status, _) = error,
              status == 400 || status == 403 else { return nil }
        let width = settings.snappedWidth
        let height = settings.snappedHeight
        guard width > AIHordeSettings.fallbackWidth
            || height > AIHordeSettings.fallbackHeight else { return nil }
        var fallback = settings
        fallback.width = AIHordeSettings.fallbackWidth
        fallback.height = AIHordeSettings.fallbackHeight
        return fallback
    }

    /// Submits a prompt, polls `/generate/check/{id}` until done, fetches
    /// `/generate/status/{id}`, and downloads the first generated image.
    /// A refused larger request retries once at 512x512 (the free
    /// fallback). Cancelling the calling task cancels the remote request.
    public func generateImage(
        prompt: String,
        settings: AIHordeSettings = AIHordeSettings(),
        onProgress: ((AIHordeProgress) -> Void)? = nil
    ) async throws -> AIHordeImageResult {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw AIHordeError.invalidPrompt }
        do {
            return try await generateImageAttempt(
                prompt: trimmed, settings: settings,
                usedFallback: false, fallbackReason: nil,
                onProgress: onProgress)
        } catch let failure as SubmitFailure {
            guard let fallback = Self.fallbackSettings(
                for: settings, after: failure.error) else {
                throw failure.error
            }
            do {
                return try await generateImageAttempt(
                    prompt: trimmed, settings: fallback,
                    usedFallback: true, fallbackReason: failure.error.localizedDescription,
                    onProgress: onProgress)
            } catch let second as SubmitFailure {
                throw second.error
            }
        }
    }

    private func generateImageAttempt(
        prompt trimmed: String,
        settings: AIHordeSettings,
        usedFallback: Bool,
        fallbackReason: String?,
        onProgress: ((AIHordeProgress) -> Void)?
    ) async throws -> AIHordeImageResult {
        let submit = try Self.submitRequest(prompt: trimmed, settings: settings)
        let submitResponse = try await send(submit)
        do {
            try requireOK(submitResponse)
        } catch let error as AIHordeError {
            throw SubmitFailure(error: error)
        }
        let submitted = try Self.parseSubmitResponse(submitResponse.body)
        let requestID = submitted.id
        let deadline = Date().addingTimeInterval(settings.clampedTimeout)
        do {
            while true {
                try Task.checkCancellation()
                let checkResponse = try await send(
                    try Self.checkRequest(requestID: requestID, settings: settings))
                if checkResponse.statusCode == 429 || checkResponse.statusCode == 503 {
                    if Date() >= deadline {
                        await cancelRemote(requestID: requestID, settings: settings)
                        throw AIHordeError.timeout(seconds: settings.clampedTimeout)
                    }
                    try await Task.sleep(nanoseconds: UInt64(
                        settings.clampedPollInterval * 1_000_000_000))
                    continue
                }
                try requireOK(checkResponse)
                let progress = try Self.parseCheckResponse(checkResponse.body)
                onProgress?(progress)
                if progress.faulted {
                    await cancelRemote(requestID: requestID, settings: settings)
                    throw AIHordeError.faulted(
                        progress.message ?? "the request faulted on the server")
                }
                if progress.done {
                    let statusResponse = try await send(
                        try Self.statusRequest(requestID: requestID, settings: settings))
                    try requireOK(statusResponse)
                    let status = try Self.parseStatusResponse(statusResponse.body)
                    if status.progress.faulted {
                        throw AIHordeError.faulted(
                            status.progress.message ?? "the request faulted on the server")
                    }
                    guard let generation = status.generations.first(where: {
                        !$0.img.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    }) else {
                        throw AIHordeError.noImage
                    }
                    let resolved = try await Self.resolveImage(
                        generation, settings: settings, transport: transport)
                    return AIHordeImageResult(
                        data: resolved.data,
                        mimeType: resolved.mimeType,
                        seed: generation.seed,
                        model: generation.model ?? settings.resolvedModel,
                        workerName: generation.workerName,
                        censored: generation.censored,
                        requestID: requestID,
                        prompt: trimmed,
                        kudos: submitted.kudos,
                        width: settings.snappedWidth,
                        height: settings.snappedHeight,
                        usedFallback: usedFallback,
                        fallbackReason: fallbackReason
                    )
                }
                if Date() >= deadline {
                    await cancelRemote(requestID: requestID, settings: settings)
                    throw AIHordeError.timeout(seconds: settings.clampedTimeout)
                }
                try await Task.sleep(nanoseconds: UInt64(
                    settings.clampedPollInterval * 1_000_000_000))
            }
        } catch is CancellationError {
            await cancelRemote(requestID: requestID, settings: settings)
            throw CancellationError()
        }
    }
}
