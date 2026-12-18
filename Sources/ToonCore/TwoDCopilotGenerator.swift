import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// MARK: - Direct image generation for the AI Copilot
//
// The Copilot panel no longer has to wait for an external tool to fill
// a request package. It can call an image model directly with a key
// from the panel (stored in the macOS Keychain) or from the environment
// (GEMINI_API_KEY / OPENAI_API_KEY), then import the cels itself.
//
// Supported providers:
// - Google Gemini "Nano Banana" models (gemini-nano-banana-3 by default)
// - OpenAI GPT Image models (gpt-image-2.6-flare by default)
//
// The prompt builder and request/response codecs are pure and tested
// with an injected transport, so no network or key is needed for tests.

public enum CopilotImageProvider: String, Codable, CaseIterable, Sendable {
    case gemini
    case openAI = "openai"

    public var displayName: String {
        switch self {
        case .gemini: return "Google Gemini (Nano Banana)"
        case .openAI: return "OpenAI (GPT Image)"
        }
    }

    public var defaultModel: String {
        switch self {
        case .gemini: return "gemini-nano-banana-3"
        case .openAI: return "gpt-image-2.6-flare"
        }
    }

    public var apiKeyEnvName: String {
        switch self {
        case .gemini: return "GEMINI_API_KEY"
        case .openAI: return "OPENAI_API_KEY"
        }
    }

    /// Where to get a key, shown in the panel when no key is set.
    public var keyURL: String {
        switch self {
        case .gemini: return "https://aistudio.google.com/apikey"
        case .openAI: return "https://platform.openai.com/api-keys"
        }
    }

    /// Keychain account name used by the app.
    public var keychainAccount: String { "copilot.apiKey.\(rawValue)" }
}

/// Provider, key and model settings for direct Copilot generation.
public struct CopilotImageConfig: Codable, Equatable, Sendable {
    public var provider: CopilotImageProvider
    public var apiKey: String
    public var model: String
    /// Output aspect ratio; defaults to the 16:9 stage format.
    public var aspectRatio: String
    /// Gemini image size tier ("1K", "2K", "4K"); ignored by OpenAI.
    public var imageSize: String

    public init(
        provider: CopilotImageProvider = .gemini,
        apiKey: String,
        model: String = "",
        aspectRatio: String = "16:9",
        imageSize: String = "2K"
    ) {
        self.provider = provider
        self.apiKey = apiKey
        self.model = model
        self.aspectRatio = aspectRatio
        self.imageSize = imageSize
    }

    public var trimmedAPIKey: String {
        apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var resolvedModel: String {
        let value = model.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? provider.defaultModel : value
    }

    public var resolvedAspectRatio: String {
        let value = aspectRatio.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? "16:9" : value
    }

    public var resolvedImageSize: String {
        let value = imageSize.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? "2K" : value
    }

    /// First provider with an API key in the environment.
    public static func fromEnvironment(
        _ environment: [String: String] = ProcessInfo.processInfo.environment,
        provider preferred: CopilotImageProvider? = nil
    ) -> CopilotImageConfig? {
        let providers = preferred.map { [$0] } ?? [CopilotImageProvider.gemini, .openAI]
        for provider in providers {
            guard let key = apiKey(in: environment, for: provider) else { continue }
            let model = environment["COPILOT_IMAGE_MODEL"]?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return CopilotImageConfig(provider: provider, apiKey: key, model: model)
        }
        return nil
    }

    public static func apiKey(
        in environment: [String: String] = ProcessInfo.processInfo.environment,
        for provider: CopilotImageProvider
    ) -> String? {
        guard let value = environment[provider.apiKeyEnvName]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else { return nil }
        return value
    }
}

/// A reference image sent to the model (neighbouring key cel, current cel).
public struct CopilotReferenceImage: Equatable, Sendable {
    public var fileName: String
    public var data: Data
    public var mimeType: String

    public init(fileName: String, data: Data, mimeType: String? = nil) {
        let name = (fileName as NSString).lastPathComponent
        self.fileName = name.isEmpty ? "reference.png" : name
        self.data = data
        if let mimeType, !mimeType.isEmpty {
            self.mimeType = mimeType
        } else {
            switch (name as NSString).pathExtension.lowercased() {
            case "jpg", "jpeg": self.mimeType = "image/jpeg"
            case "webp": self.mimeType = "image/webp"
            case "heic": self.mimeType = "image/heic"
            case "tif", "tiff": self.mimeType = "image/tiff"
            default: self.mimeType = "image/png"
            }
        }
    }
}

/// Raw bytes for one generated cel plus its MIME type.
public struct CopilotGeneratedImage: Equatable, Sendable {
    public var data: Data
    public var mimeType: String

    public init(data: Data, mimeType: String) {
        self.data = data
        self.mimeType = mimeType
    }

    public var fileExtension: String {
        let lower = mimeType.lowercased()
        if lower.contains("jpeg") || lower.contains("jpg") { return "jpg" }
        if lower.contains("webp") { return "webp" }
        return "png"
    }
}

/// Minimal HTTP response used by the injectable transport.
public struct CopilotHTTPResponse: Equatable, Sendable {
    public var statusCode: Int
    public var body: Data
    public var headers: [String: String]

    public init(statusCode: Int, body: Data, headers: [String: String] = [:]) {
        self.statusCode = statusCode
        self.body = body
        self.headers = headers
    }
}

public enum CopilotImageError: Error, LocalizedError, Sendable {
    case missingAPIKey(provider: CopilotImageProvider)
    case invalidURL
    case transport(String)
    case http(provider: CopilotImageProvider, status: Int, message: String)
    case noImage(provider: CopilotImageProvider, detail: String)
    case invalidImageData(provider: CopilotImageProvider)

    public var errorDescription: String? {
        switch self {
        case .missingAPIKey(let provider):
            return "No \(provider.displayName) API key. Paste a key in the Copilot panel, or set \(provider.apiKeyEnvName)."
        case .invalidURL:
            return "Could not build the image API request URL."
        case .transport(let message):
            return "Could not reach the image service: \(message)"
        case .http(let provider, let status, let message):
            return "\(provider.displayName) returned HTTP \(status): \(message)"
        case .noImage(let provider, let detail):
            return "\(provider.displayName) returned no image. \(detail)"
        case .invalidImageData(let provider):
            return "\(provider.displayName) returned image data that could not be decoded."
        }
    }
}

// MARK: Prompt building

extension CopilotRequest {
    /// Instruction given to the image model for one cel. Keeps the brief's
    /// character locks, palette and format rules while asking for exactly
    /// one full-frame image per call.
    public func generationPrompt(celIndex: Int = 1, total: Int? = nil) -> String {
        let count = max(1, total ?? celCount)
        let index = min(max(1, celIndex), count)
        var lines: [String] = []
        lines.append("Create ONE production cel illustration for a 2D animated film.")
        lines.append("")
        lines.append("TASK")
        switch action {
        case .keyCels:
            lines.append("Draw a key cel: a strong, clear storytelling pose with readable silhouette, expression and staging.")
        case .inbetweens:
            lines.append("Draw an inbetween cel that bridges the reference key poses evenly, keeping the same setting, camera and character design.")
        case .background:
            lines.append("Draw a background plate: environment only, no characters, leaving clear staging space where the action plays.")
        case .cleanup:
            lines.append("Clean up the reference cel: keep the composition, pose, framing, character and colors exactly, and redraw with clean confident linework and crisp 2-tone cel shading.")
        }
        if count > 1 {
            lines.append("This is cel \(index) of \(count) in story order. Make it a distinct, readable moment or pose that advances the action. Keep character design, costume, setting, lighting and palette consistent with the other cels in the set.")
            if action == .inbetweens {
                lines.append("Space this inbetween evenly between the two key poses: \(index) of \(count).")
            }
        }
        lines.append("")
        lines.append("SCENE DESCRIPTION")
        lines.append(description.isEmpty ? "(use the style and references)" : description)
        lines.append("")
        if let lockText = lockText {
            lines.append("CHARACTER LOCK (must match exactly)")
            lines.append(lockText)
            lines.append("")
        }
        lines.append("STYLE")
        lines.append(style.briefText)
        lines.append("")
        if style != .monochromeStoryboard {
            lines.append("\(resolvedPalette.name.uppercased()) PALETTE (reference colors)")
            lines.append(resolvedPalette.colors
                .map { "- \($0.name) \($0.hex)" }.joined(separator: "\n"))
            lines.append("")
        }
        if !referenceFiles.isEmpty {
            lines.append("REFERENCE IMAGES (attached in order)")
            for (offset, file) in referenceFiles.enumerated() {
                lines.append("- Image \(offset + 1): \(file)")
            }
            if action == .inbetweens {
                lines.append("Image 1 is the key before the gap and the last image is the key after it. Match both keys and connect them evenly.")
            } else if action == .cleanup {
                lines.append("Keep the attached reference's composition, pose and framing identical while cleaning the line and color.")
            } else {
                lines.append("Use the attached reference for continuity of character design, setting, lighting and palette.")
            }
            lines.append("")
        }
        lines.append("FORMAT RULES")
        lines.append("- One single full-frame 16:9 image, edge to edge, no borders, no panel grid, no split screen.")
        lines.append("- No text, no captions, no speech balloons, no logos, no watermarks unless the scene description explicitly asks for in-world signage.")
        lines.append("- Full color, finished cel illustration quality with clean ink shapes and deliberate lighting.")
        return lines.joined(separator: "\n")
    }
}

// MARK: Direct generation client

public struct CopilotImageClient {
    public typealias Transport = (URLRequest) async throws -> CopilotHTTPResponse

    public var transport: Transport

    public init(transport: @escaping Transport = CopilotImageClient.liveTransport) {
        self.transport = transport
    }

    /// Default transport backed by URLSession.
    public static let liveTransport: Transport = { request in
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return CopilotHTTPResponse(statusCode: 0, body: data)
            }
            var headers: [String: String] = [:]
            for (key, value) in http.allHeaderFields {
                headers[String(describing: key)] = String(describing: value)
            }
            return CopilotHTTPResponse(
                statusCode: http.statusCode, body: data, headers: headers)
        } catch {
            throw CopilotImageError.transport(error.localizedDescription)
        }
    }

    /// Generates every cel of a request, in story order.
    public func generateCels(
        for request: CopilotRequest,
        config: CopilotImageConfig,
        references: [CopilotReferenceImage] = [],
        progress: ((Int, Int) -> Void)? = nil
    ) async throws -> [CopilotGeneratedImage] {
        let total = max(1, request.celCount)
        var results: [CopilotGeneratedImage] = []
        results.reserveCapacity(total)
        for index in 1...total {
            try Task.checkCancellation()
            progress?(index, total)
            results.append(try await generateCel(
                for: request, config: config, references: references,
                celIndex: index, total: total))
        }
        return results
    }

    /// Generates one cel image for `celIndex` of `total`.
    public func generateCel(
        for request: CopilotRequest,
        config: CopilotImageConfig,
        references: [CopilotReferenceImage] = [],
        celIndex: Int = 1,
        total: Int? = nil
    ) async throws -> CopilotGeneratedImage {
        let key = config.trimmedAPIKey
        guard !key.isEmpty else {
            throw CopilotImageError.missingAPIKey(provider: config.provider)
        }
        let prompt = request.generationPrompt(celIndex: celIndex, total: total)
        let urlRequest: URLRequest
        switch config.provider {
        case .gemini:
            urlRequest = try Self.geminiRequest(
                config: config, apiKey: key, prompt: prompt, references: references)
        case .openAI:
            urlRequest = try Self.openAIRequest(
                config: config, apiKey: key, prompt: prompt, references: references)
        }
        let response: CopilotHTTPResponse
        do {
            response = try await transport(urlRequest)
        } catch let error as CopilotImageError {
            throw error
        } catch {
            throw CopilotImageError.transport(error.localizedDescription)
        }
        if !(200...299).contains(response.statusCode) {
            throw CopilotImageError.http(
                provider: config.provider,
                status: response.statusCode,
                message: Self.serverMessage(from: response.body))
        }
        switch config.provider {
        case .gemini:
            return try Self.parseGeminiImage(body: response.body)
        case .openAI:
            return try await Self.parseOpenAIImage(
                body: response.body, provider: config.provider, transport: transport)
        }
    }

    // MARK: Request building

    public static func geminiRequest(
        config: CopilotImageConfig,
        apiKey: String,
        prompt: String,
        references: [CopilotReferenceImage]
    ) throws -> URLRequest {
        let model = config.resolvedModel
        guard let encodedModel = model.addingPercentEncoding(
            withAllowedCharacters: .urlPathAllowed),
              let url = URL(string:
                "https://generativelanguage.googleapis.com/v1beta/models/\(encodedModel):generateContent")
        else { throw CopilotImageError.invalidURL }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 300
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        var parts: [[String: Any]] = [["text": prompt]]
        for reference in references.prefix(14) {
            parts.append([
                "inlineData": [
                    "mimeType": reference.mimeType,
                    "data": reference.data.base64EncodedString(),
                ],
            ])
        }
        var imageConfig: [String: Any] = [
            "aspectRatio": config.resolvedAspectRatio,
        ]
        if !config.resolvedImageSize.isEmpty {
            imageConfig["imageSize"] = config.resolvedImageSize
        }
        let body: [String: Any] = [
            "contents": [["role": "user", "parts": parts]],
            "generationConfig": [
                "responseModalities": ["TEXT", "IMAGE"],
                "imageConfig": imageConfig,
            ],
        ]
        request.httpBody = try JSONSerialization.data(
            withJSONObject: body, options: [.sortedKeys])
        return request
    }

    public static func openAIRequest(
        config: CopilotImageConfig,
        apiKey: String,
        prompt: String,
        references: [CopilotReferenceImage]
    ) throws -> URLRequest {
        let size = openAISize(for: config.resolvedAspectRatio)
        var request: URLRequest
        if references.isEmpty {
            guard let url = URL(string: "https://api.openai.com/v1/images/generations") else {
                throw CopilotImageError.invalidURL
            }
            request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let body: [String: Any] = [
                "model": config.resolvedModel,
                "prompt": prompt,
                "n": 1,
                "size": size,
                "output_format": "png",
            ]
            request.httpBody = try JSONSerialization.data(
                withJSONObject: body, options: [.sortedKeys])
        } else {
            guard let url = URL(string: "https://api.openai.com/v1/images/edits") else {
                throw CopilotImageError.invalidURL
            }
            request = URLRequest(url: url)
            request.httpMethod = "POST"
            let boundary = "ToonStudio-\(UUID().uuidString)"
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            request.setValue(
                "multipart/form-data; boundary=\(boundary)",
                forHTTPHeaderField: "Content-Type")
            var body = Data()
            func appendField(_ name: String, _ value: String) {
                body.append(Data("--\(boundary)\r\n".utf8))
                body.append(Data(
                    "Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".utf8))
                body.append(Data("\(value)\r\n".utf8))
            }
            appendField("model", config.resolvedModel)
            appendField("prompt", prompt)
            appendField("n", "1")
            appendField("size", size)
            appendField("output_format", "png")
            for (index, reference) in references.prefix(16).enumerated() {
                let safeName = reference.fileName
                    .replacingOccurrences(of: "\"", with: "_")
                body.append(Data("--\(boundary)\r\n".utf8))
                body.append(Data(
                    "Content-Disposition: form-data; name=\"image[]\"; filename=\"\(safeName)\"\r\n".utf8))
                body.append(Data("Content-Type: \(reference.mimeType)\r\n\r\n".utf8))
                body.append(reference.data)
                body.append(Data("\r\n".utf8))
                _ = index
            }
            body.append(Data("--\(boundary)--\r\n".utf8))
            request.httpBody = body
        }
        request.timeoutInterval = 300
        return request
    }

    /// OpenAI output size for a given aspect ratio. GPT Image 2.5+ models
    /// accept custom WIDTHxHEIGHT sizes that are multiples of 16.
    public static func openAISize(for aspectRatio: String) -> String {
        switch aspectRatio {
        case "16:9": return "1536x864"
        case "9:16": return "864x1536"
        case "1:1": return "1024x1024"
        case "3:2": return "1536x1024"
        case "2:3": return "1024x1536"
        case "4:3": return "1536x1152"
        case "3:4": return "1152x1536"
        case "21:9": return "1536x656"
        default: return "1536x864"
        }
    }

    // MARK: Response parsing

    static func serverMessage(from body: Data) -> String {
        if let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
           let error = object["error"] as? [String: Any],
           let message = error["message"] as? String,
           !message.isEmpty {
            return message
        }
        if let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
           let message = object["message"] as? String,
           !message.isEmpty {
            return message
        }
        let text = String(data: body, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? "no error message" : String(text.prefix(400))
    }

    public static func parseGeminiImage(body: Data) throws -> CopilotGeneratedImage {
        guard let root = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else {
            throw CopilotImageError.noImage(
                provider: .gemini, detail: "The response was not valid JSON.")
        }
        if let error = root["error"] as? [String: Any],
           let message = error["message"] as? String {
            throw CopilotImageError.noImage(
                provider: .gemini, detail: message)
        }
        if let feedback = root["promptFeedback"] as? [String: Any],
           let reason = feedback["blockReason"] as? String {
            throw CopilotImageError.noImage(
                provider: .gemini, detail: "The prompt was blocked (\(reason)).")
        }
        guard let candidates = root["candidates"] as? [[String: Any]],
              let first = candidates.first,
              let content = first["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]] else {
            let finish = (root["candidates"] as? [[String: Any]])?
                .first?["finishReason"] as? String
            throw CopilotImageError.noImage(
                provider: .gemini,
                detail: finish.map { "The response ended with \($0)." }
                    ?? "No candidates were returned.")
        }
        var textNote = ""
        for part in parts {
            if (part["thought"] as? Bool) == true { continue }
            if let text = part["text"] as? String, !text.isEmpty {
                textNote += text
            }
            let inline = (part["inlineData"] as? [String: Any])
                ?? (part["inline_data"] as? [String: Any])
            guard let inline,
                  let encoded = inline["data"] as? String,
                  let data = Data(base64Encoded: encoded),
                  !data.isEmpty else { continue }
            let mimeType = (inline["mimeType"] as? String)
                ?? (inline["mime_type"] as? String)
                ?? "image/png"
            return CopilotGeneratedImage(data: data, mimeType: mimeType)
        }
        let detail = textNote.trimmingCharacters(in: .whitespacesAndNewlines)
        throw CopilotImageError.noImage(
            provider: .gemini,
            detail: detail.isEmpty
                ? "The response contained no image part."
                : "The model replied with text only: \(String(detail.prefix(300)))")
    }

    static func parseOpenAIImage(
        body: Data,
        provider: CopilotImageProvider,
        transport: Transport
    ) async throws -> CopilotGeneratedImage {
        guard let root = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else {
            throw CopilotImageError.noImage(
                provider: provider, detail: "The response was not valid JSON.")
        }
        if let error = root["error"] as? [String: Any],
           let message = error["message"] as? String {
            throw CopilotImageError.noImage(provider: provider, detail: message)
        }
        guard let dataList = root["data"] as? [[String: Any]],
              let first = dataList.first else {
            throw CopilotImageError.noImage(
                provider: provider, detail: "The response contained no image data.")
        }
        if let encoded = first["b64_json"] as? String,
           let data = Data(base64Encoded: encoded),
           !data.isEmpty {
            let mime = (first["output_format"] as? String)
                .map { $0 == "jpeg" || $0 == "jpg" ? "image/jpeg" : "image/\($0)" }
                ?? "image/png"
            return CopilotGeneratedImage(data: data, mimeType: mime)
        }
        if let urlString = first["url"] as? String,
           let url = URL(string: urlString) {
            let download = try await transport(URLRequest(url: url))
            guard (200...299).contains(download.statusCode), !download.body.isEmpty else {
                throw CopilotImageError.noImage(
                    provider: provider,
                    detail: "The image URL could not be downloaded (HTTP \(download.statusCode)).")
            }
            let mime = download.headers.first {
                $0.key.lowercased() == "content-type"
            }?.value.components(separatedBy: ";").first?.trimmingCharacters(in: .whitespaces)
                ?? "image/png"
            return CopilotGeneratedImage(data: download.body, mimeType: mime)
        }
        throw CopilotImageError.noImage(
            provider: provider, detail: "The response contained no image bytes.")
    }
}
