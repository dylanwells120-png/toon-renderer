import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import ToonCore

final class TwoDCopilotTests: XCTestCase {
    private func tempFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("copilot-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    // MARK: Brief generation

    func testBriefIncludesLocksPaletteFormatAndReferences() {
        let request = CopilotRequest(
            sceneName: "Sheet 14 Lower Hatch",
            description: "Kai drops through the hatch into warm light.",
            action: .inbetweens, character: .kai, celCount: 3,
            targetLayerName: "Cels", targetFrame: 24,
            referenceFiles: ["key_before_frame_16.jpg", "key_after_frame_40.jpg"])
        let brief = request.briefMarkdown()
        XCTAssertTrue(brief.contains("Kai: short messy dark black hair"))
        XCTAssertTrue(brief.contains("never white/silver/platinum"))
        XCTAssertTrue(brief.contains("Mirror rule"))
        XCTAssertTrue(brief.contains("kai-jacket"))
        XCTAssertTrue(brief.contains("#5A5B3A"))
        XCTAssertTrue(brief.contains("16:9"))
        XCTAssertTrue(brief.contains("No text"))
        XCTAssertTrue(brief.contains("key_before_frame_16.jpg"))
        XCTAssertTrue(brief.contains("key_after_frame_40.jpg"))
        XCTAssertTrue(brief.contains("studio_2d_copilot_fulfill"))
        XCTAssertTrue(brief.contains("Kai drops through the hatch"))
    }

    func testCharacterLockVariants() {
        XCTAssertTrue(CopilotCharacter.mara.lockText()?.contains("dark bob") == true)
        XCTAssertTrue(CopilotCharacter.kaiAndMara.lockText()?.contains("Mara:") == true)
        XCTAssertEqual(
            CopilotCharacter.custom.lockText(custom: "  Robot cat, brass ears  "),
            "Robot cat, brass ears")
        XCTAssertNil(CopilotCharacter.custom.lockText(custom: "  "))
        XCTAssertNil(CopilotCharacter.none.lockText())
    }

    // MARK: Request package

    func testWriteListLoadPackage() throws {
        let project = try tempFolder()
        let request = CopilotRequest(
            createdAt: "2026-12-18T17-00-00Z",
            sceneName: "Catwalk", description: "Keys please.",
            action: .keyCels, celCount: 4, targetLayerName: "Cels",
            targetFrame: 0)
        let folder = try CopilotPackage.write(
            request, inProjectFolder: project,
            references: [("ref.jpg", Data([1, 2, 3]))])
        XCTAssertTrue(folder.path.contains("copilot-requests/2026-12-18T17-00-00Z-"))
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: folder.appendingPathComponent("brief.md").path))
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: folder.appendingPathComponent("references/ref.jpg").path))
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: folder.appendingPathComponent("results").path))

        let loaded = try CopilotPackage.load(at: folder)
        XCTAssertEqual(loaded.id, request.id)
        XCTAssertEqual(loaded.referenceFiles, ["ref.jpg"])
        XCTAssertEqual(loaded.status, .pending)

        // A result image shows up in list + natural order.
        let results = folder.appendingPathComponent("results")
        for name in ["cel_10.png", "cel_2.png", "notes.txt"] {
            try Data([9]).write(to: results.appendingPathComponent(name))
        }
        let listed = CopilotPackage.list(inProjectFolder: project)
        XCTAssertEqual(listed.count, 1)
        XCTAssertEqual(listed[0].resultCount, 2)
        XCTAssertEqual(
            CopilotPackage.resultImages(inPackage: folder).map(\.lastPathComponent),
            ["cel_2.png", "cel_10.png"])
    }

    // MARK: MCP fulfill loop

    func testCopilotMCPListGetFulfillIntoSceneFile() throws {
        let project = try tempFolder()
        // Scene file with the template layer stack.
        var document = GlassLungTemplate.newDocument(name: "Sheet 14")
        let sceneURL = project.appendingPathComponent("sheet14.toon2d")
        try document.save(to: sceneURL)

        let request = CopilotRequest(
            sceneName: "Sheet 14", documentPath: sceneURL.path,
            description: "Kai drops through the hatch.",
            action: .keyCels, celCount: 2, holdFrames: 16,
            targetLayerName: "Cels", targetFrame: 0)
        let package = try CopilotPackage.write(request, inProjectFolder: project)
        for name in ["cel_001.jpg", "cel_002.jpg"] {
            try Data([7]).write(
                to: package.appendingPathComponent("results/\(name)"))
        }

        var session = TwoDStudioSession()
        let list = try XCTUnwrap(session.execute(
            tool: "studio_2d_copilot_list_requests",
            arguments: ["project_directory": project.path]) as? [String: Any])
        let requests = try XCTUnwrap(list["requests"] as? [[String: Any]])
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(requests[0]["status"] as? String, "pending")
        XCTAssertEqual(requests[0]["results_waiting"] as? Int, 2)

        let got = try XCTUnwrap(session.execute(
            tool: "studio_2d_copilot_get_request",
            arguments: ["request_path": package.path]) as? [String: Any])
        XCTAssertTrue((got["brief"] as? String)?.contains("Character lock") == true)

        // Headless fulfill: opens the scene file, imports, saves back.
        let fulfilled = try XCTUnwrap(session.execute(
            tool: "studio_2d_copilot_fulfill",
            arguments: ["request_path": package.path]) as? [String: Any])
        XCTAssertEqual(fulfilled["imported"] as? Int, 2)
        XCTAssertEqual(fulfilled["saved"] as? String, sceneURL.path)

        document = try TwoDAnimationDocument.load(from: sceneURL)
        let cels = try XCTUnwrap(document.layers.first { $0.name == "Cels" })
        let imageFrames = cels.cels.filter { !$0.images.isEmpty }.map(\.frame)
        XCTAssertEqual(imageFrames, [0, 16])
        XCTAssertEqual(try CopilotPackage.load(at: package).status, .fulfilled)
    }

    func testCopilotFulfillWithoutResultsThrows() throws {
        let project = try tempFolder()
        let request = CopilotRequest(sceneName: "X", description: "Y")
        let package = try CopilotPackage.write(request, inProjectFolder: project)
        var session = TwoDStudioSession()
        XCTAssertThrowsError(try session.execute(
            tool: "studio_2d_copilot_fulfill",
            arguments: ["request_path": package.path]))
    }

    // MARK: Blend + cleanup pixel math

    func testBlendMath() {
        let black = TwoDRGBABuffer(width: 2, height: 1, fill: (0, 0, 0, 255))
        let white = TwoDRGBABuffer(width: 2, height: 1, fill: (255, 255, 255, 255))
        let mid = black.blended(with: white, t: 0.5)
        XCTAssertEqual(mid?.pixel(x: 0, y: 0)?.0, 128)
        XCTAssertEqual(black.blended(with: white, t: 0)?.pixels, black.pixels)
        XCTAssertEqual(black.blended(with: white, t: 1)?.pixels, white.pixels)
        XCTAssertNil(black.blended(
            with: TwoDRGBABuffer(width: 1, height: 1, fill: (0, 0, 0, 255)), t: 0.5))
    }

    func testPaletteCleanupQuantizesAndPreservesAlpha() {
        // Near kai-jacket (#5A5B3A = 90,91,58) and a transparent pixel.
        let buffer = TwoDRGBABuffer(width: 2, height: 1, pixels: [
            96, 97, 64, 255,
            10, 200, 30, 0,
        ])
        let cleaned = buffer.paletteCleaned(strength: 1, contrast: 1, lineDarken: 1)
        XCTAssertEqual(cleaned?.pixel(x: 0, y: 0)?.0, 90)
        XCTAssertEqual(cleaned?.pixel(x: 0, y: 0)?.1, 91)
        XCTAssertEqual(cleaned?.pixel(x: 0, y: 0)?.2, 58)
        // Transparent pixel untouched.
        XCTAssertEqual(cleaned?.pixel(x: 1, y: 0)?.1, 200)
        XCTAssertEqual(cleaned?.pixel(x: 1, y: 0)?.3, 0)
    }

    func testInsertBlendCelSplitsHoldAndShiftsWhenTight() {
        var document = GlassLungTemplate.newDocument()
        let celsID = document.layers.first { $0.name == "Cels" }!.id
        XCTAssertTrue(document.importRasterSequence(
            filePaths: ["a.jpg", "b.jpg"], toLayer: celsID,
            startingAtFrame: 0, holdFrames: 16))
        // Gap 16: blend lands mid-hold, splitting it.
        XCTAssertEqual(document.insertRasterCelBetween(
            filePath: "blend.png", layerID: celsID,
            firstFrame: 0, secondFrame: 16), 8)
        XCTAssertEqual(document.exposureLength(forLayer: celsID, atFrame: 0), 8)
        XCTAssertEqual(document.exposureLength(forLayer: celsID, atFrame: 8), 8)

        // Gap 1: no room, later cels shift.
        var tight = GlassLungTemplate.newDocument()
        let tightID = tight.layers.first { $0.name == "Cels" }!.id
        XCTAssertTrue(tight.importRasterSequence(
            filePaths: ["a.jpg", "b.jpg"], toLayer: tightID,
            startingAtFrame: 0, holdFrames: 1))
        XCTAssertEqual(tight.insertRasterCelBetween(
            filePath: "blend.png", layerID: tightID,
            firstFrame: 0, secondFrame: 1), 1)
        let frames = tight.layers.first { $0.id == tightID }!.cels
            .filter { !$0.images.isEmpty }.map(\.frame).sorted()
        XCTAssertEqual(frames, [0, 1, 3])
    }

    // MARK: Director check

    func testDirectorCheckFlagsLongHoldNoCameraLookOff() {
        var document = GlassLungTemplate.newDocument()
        document.look = .none
        document.endFrame = 239
        let celsID = document.layers.first { $0.name == "Cels" }!.id
        XCTAssertTrue(document.importRasterSequence(
            filePaths: ["a.jpg"], toLayer: celsID,
            startingAtFrame: 0, holdFrames: 2))
        let ids = DirectorCheck.analyze(document).map(\.id)
        XCTAssertTrue(ids.contains("long-hold"), "\(ids)")
        XCTAssertTrue(ids.contains("no-camera"), "\(ids)")
        XCTAssertTrue(ids.contains("look-off"), "\(ids)")
        XCTAssertTrue(ids.contains("no-audio"), "\(ids)")
    }

    func testDirectorCheckEmptySceneAndHealthyScene() {
        let empty = GlassLungTemplate.newDocument()
        XCTAssertEqual(DirectorCheck.analyze(empty).map(\.id), ["empty-scene"])

        var healthy = GlassLungTemplate.newDocument()
        healthy.endFrame = 47
        healthy.audioFilePath = "mix.wav"
        let celsID = healthy.layers.first { $0.name == "Cels" }!.id
        XCTAssertTrue(healthy.importRasterSequence(
            filePaths: (1...8).map { "cel_\($0).jpg" }, toLayer: celsID,
            startingAtFrame: 0, holdFrames: 6))
        // Paint layer used, background filled: no empty-layer note.
        for name in ["Background", "Paint / fixes"] {
            let id = healthy.layers.first { $0.name == name }!.id
            XCTAssertTrue(healthy.importRasterImage(
                TwoDRasterImage(
                    filePath: "x.jpg",
                    size: TwoDPoint(Float(healthy.width), Float(healthy.height))),
                toLayer: id, atFrame: 0))
        }
        let ids = DirectorCheck.analyze(healthy).map(\.id)
        XCTAssertEqual(ids, ["all-good"], "\(ids)")
    }

    // MARK: Direct generation

    func testDirectGenerationConfigFromEnvironment() {
        XCTAssertNil(CopilotImageConfig.fromEnvironment([:]))
        let gemini = CopilotImageConfig.fromEnvironment(["GEMINI_API_KEY": "gem-key"])
        XCTAssertEqual(gemini?.provider, .gemini)
        XCTAssertEqual(gemini?.trimmedAPIKey, "gem-key")
        XCTAssertEqual(gemini?.resolvedModel, "gemini-nano-banana-3")
        let openAI = CopilotImageConfig.fromEnvironment(["OPENAI_API_KEY": "oa-key"])
        XCTAssertEqual(openAI?.provider, .openAI)
        XCTAssertEqual(openAI?.resolvedModel, "gpt-image-2.6-flare")
        let trimmed = CopilotImageConfig(provider: .gemini, apiKey: "  k  ", model: "  ")
        XCTAssertEqual(trimmed.trimmedAPIKey, "k")
        XCTAssertEqual(trimmed.resolvedModel, "gemini-nano-banana-3")
        XCTAssertEqual(trimmed.resolvedAspectRatio, "16:9")
        XCTAssertEqual(trimmed.resolvedImageSize, "2K")
    }

    func testGenerationPromptIncludesLocksFormatAndCelOrder() {
        let request = CopilotRequest(
            sceneName: "Hatch",
            description: "Kai drops through the hatch into warm light.",
            action: .inbetweens, character: .kai, celCount: 4,
            referenceFiles: ["key_before.png", "key_after.png"],
            palette: .classicAnime)
        let prompt = request.generationPrompt(celIndex: 2, total: 4)
        XCTAssertTrue(prompt.contains("cel 2 of 4"))
        XCTAssertTrue(prompt.contains("CHARACTER LOCK"))
        XCTAssertTrue(prompt.contains("Kai: short messy dark black hair"))
        XCTAssertTrue(prompt.contains("16:9"))
        XCTAssertTrue(prompt.contains("No text"))
        XCTAssertTrue(prompt.contains("Image 1: key_before.png"))
        XCTAssertTrue(prompt.contains("key_after.png"))
        XCTAssertTrue(prompt.contains("inbetween"))
        XCTAssertTrue(prompt.contains("Kai drops through the hatch"))
        XCTAssertTrue(prompt.contains("CLASSIC ANIME PALETTE"))
        XCTAssertTrue(prompt.contains("#F2C8A8"))
        XCTAssertTrue(request.briefMarkdown().contains("## Palette (Classic Anime)"))
        let background = CopilotRequest(
            sceneName: "Hatch", description: "Empty corridor.",
            action: .background, style: .monochromeStoryboard)
        let backgroundPrompt = background.generationPrompt()
        XCTAssertTrue(backgroundPrompt.contains("environment only"))
        XCTAssertFalse(backgroundPrompt.contains("GLASS LUNG PALETTE"))
    }

    func testGeminiRequestAndResponse() async throws {
        let request = CopilotRequest(
            sceneName: "Hatch", description: "Keys.", celCount: 2,
            referenceFiles: ["ref.png"])
        let config = CopilotImageConfig(provider: .gemini, apiKey: "secret-key")
        let reference = CopilotReferenceImage(fileName: "ref.png", data: Data([1, 2, 3]))
        let urlRequest = try CopilotImageClient.geminiRequest(
            config: config, apiKey: "secret-key",
            prompt: "Draw a cel", references: [reference])
        XCTAssertEqual(
            urlRequest.url?.absoluteString,
            "https://generativelanguage.googleapis.com/v1beta/models/gemini-nano-banana-3:generateContent")
        XCTAssertEqual(urlRequest.httpMethod, "POST")
        XCTAssertEqual(urlRequest.value(forHTTPHeaderField: "x-goog-api-key"), "secret-key")
        let body = try XCTUnwrap(urlRequest.httpBody)
        let json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: body) as? [String: Any])
        let contents = try XCTUnwrap(json["contents"] as? [[String: Any]])
        let parts = try XCTUnwrap(contents[0]["parts"] as? [[String: Any]])
        XCTAssertEqual(parts.count, 2)
        XCTAssertEqual(parts[0]["text"] as? String, "Draw a cel")
        let inline = try XCTUnwrap(parts[1]["inlineData"] as? [String: Any])
        XCTAssertEqual(inline["mimeType"] as? String, "image/png")
        XCTAssertEqual(inline["data"] as? String, Data([1, 2, 3]).base64EncodedString())
        let generation = try XCTUnwrap(json["generationConfig"] as? [String: Any])
        XCTAssertEqual(generation["responseModalities"] as? [String], ["TEXT", "IMAGE"])
        let imageConfig = try XCTUnwrap(generation["imageConfig"] as? [String: Any])
        XCTAssertEqual(imageConfig["aspectRatio"] as? String, "16:9")
        XCTAssertEqual(imageConfig["imageSize"] as? String, "2K")

        let png = Data([0x89, 0x50, 0x4E, 0x47, 1, 2, 3])
        let responseBody = try JSONSerialization.data(withJSONObject: [
            "candidates": [[
                "content": [
                    "parts": [
                        ["text": "Here is your cel."],
                        ["inlineData": [
                            "mimeType": "image/png",
                            "data": png.base64EncodedString(),
                        ]],
                    ],
                ],
            ]],
        ])
        var captured: URLRequest?
        let client = CopilotImageClient { urlRequest in
            captured = urlRequest
            return CopilotHTTPResponse(statusCode: 200, body: responseBody)
        }
        let image = try await client.generateCel(
            for: request, config: config, references: [reference], celIndex: 1, total: 2)
        XCTAssertEqual(image.data, png)
        XCTAssertEqual(image.mimeType, "image/png")
        XCTAssertNotNil(captured)

        // Snake-case inline_data is accepted too.
        let snake = try JSONSerialization.data(withJSONObject: [
            "candidates": [["content": ["parts": [["inline_data": [
                "mime_type": "image/jpeg",
                "data": Data([9, 8]).base64EncodedString(),
            ]]]]]],
        ])
        let parsed = try CopilotImageClient.parseGeminiImage(body: snake)
        XCTAssertEqual(parsed.data, Data([9, 8]))
        XCTAssertEqual(parsed.mimeType, "image/jpeg")
        XCTAssertEqual(parsed.fileExtension, "jpg")
    }

    func testOpenAIRequestAndResponse() async throws {
        let request = CopilotRequest(sceneName: "Hatch", description: "Keys.", celCount: 1)
        let config = CopilotImageConfig(provider: .openAI, apiKey: "oa-key")
        let plain = try CopilotImageClient.openAIRequest(
            config: config, apiKey: "oa-key", prompt: "Draw", references: [])
        XCTAssertEqual(plain.url?.absoluteString, "https://api.openai.com/v1/images/generations")
        XCTAssertEqual(plain.value(forHTTPHeaderField: "Authorization"), "Bearer oa-key")
        let plainBody = try XCTUnwrap(plain.httpBody)
        let plainJSON = try XCTUnwrap(
            JSONSerialization.jsonObject(with: plainBody) as? [String: Any])
        XCTAssertEqual(plainJSON["model"] as? String, "gpt-image-2.6-flare")
        XCTAssertEqual(plainJSON["size"] as? String, "1536x864")
        XCTAssertEqual(plainJSON["n"] as? Int, 1)

        let reference = CopilotReferenceImage(fileName: "ref.png", data: Data([1, 2, 3]))
        let edited = try CopilotImageClient.openAIRequest(
            config: config, apiKey: "oa-key", prompt: "Draw", references: [reference])
        XCTAssertEqual(edited.url?.absoluteString, "https://api.openai.com/v1/images/edits")
        XCTAssertTrue(edited.value(forHTTPHeaderField: "Content-Type")?
            .hasPrefix("multipart/form-data; boundary=") == true)
        let multipart = String(decoding: try XCTUnwrap(edited.httpBody), as: UTF8.self)
        XCTAssertTrue(multipart.contains("name=\"image[]\"; filename=\"ref.png\""))
        XCTAssertTrue(multipart.contains("name=\"model\"\r\n\r\ngpt-image-2.6-flare"))
        XCTAssertTrue(multipart.contains("name=\"size\"\r\n\r\n1536x864"))

        let bytes = Data([0xFF, 0xD8, 0xFF, 1])
        let responseBody = try JSONSerialization.data(withJSONObject: [
            "data": [["b64_json": bytes.base64EncodedString()]],
        ])
        let client = CopilotImageClient { _ in
            CopilotHTTPResponse(statusCode: 200, body: responseBody)
        }
        let image = try await client.generateCel(for: request, config: config)
        XCTAssertEqual(image.data, bytes)
        XCTAssertEqual(image.mimeType, "image/png")
    }

    func testGenerateCelsRunsAllAndReportsProgress() async throws {
        final class Counter { var value = 0 }
        let counter = Counter()
        let request = CopilotRequest(sceneName: "Hatch", description: "Keys.", celCount: 3)
        let config = CopilotImageConfig(provider: .gemini, apiKey: "key")
        let client = CopilotImageClient { _ in
            counter.value += 1
            let bytes = Data([UInt8(counter.value)])
            let body = try JSONSerialization.data(withJSONObject: [
                "candidates": [["content": ["parts": [["inlineData": [
                    "mimeType": "image/png",
                    "data": bytes.base64EncodedString(),
                ]]]]]],
            ])
            return CopilotHTTPResponse(statusCode: 200, body: body)
        }
        var progress: [Int] = []
        let images = try await client.generateCels(
            for: request, config: config, references: []
        ) { index, total in
            XCTAssertEqual(total, 3)
            progress.append(index)
        }
        XCTAssertEqual(progress, [1, 2, 3])
        XCTAssertEqual(images.map(\.data), [Data([1]), Data([2]), Data([3])])
        XCTAssertEqual(counter.value, 3)
    }

    func testMissingKeyAndServerErrorsAreExplainable() async throws {
        let request = CopilotRequest(sceneName: "Hatch", description: "Keys.")
        let missing = CopilotImageClient { _ in
            XCTFail("Transport must not run without a key")
            return CopilotHTTPResponse(statusCode: 500, body: Data())
        }
        do {
            _ = try await missing.generateCel(
                for: request,
                config: CopilotImageConfig(provider: .gemini, apiKey: "  "))
            XCTFail("Expected missing key error")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("API key"))
            XCTAssertTrue(error.localizedDescription.contains("GEMINI_API_KEY"))
        }

        let failing = CopilotImageClient { _ in
            let body = Data("{\"error\":{\"message\":\"Incorrect API key provided\"}}".utf8)
            return CopilotHTTPResponse(statusCode: 401, body: body)
        }
        do {
            _ = try await failing.generateCel(
                for: request,
                config: CopilotImageConfig(provider: .openAI, apiKey: "bad"))
            XCTFail("Expected HTTP error")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("HTTP 401"))
            XCTAssertTrue(error.localizedDescription.contains("Incorrect API key provided"))
        }

        let blocked = try JSONSerialization.data(withJSONObject: [
            "promptFeedback": ["blockReason": "SAFETY"],
        ])
        XCTAssertThrowsError(try CopilotImageClient.parseGeminiImage(body: blocked)) { error in
            XCTAssertTrue(error.localizedDescription.contains("SAFETY"))
        }
    }
}
