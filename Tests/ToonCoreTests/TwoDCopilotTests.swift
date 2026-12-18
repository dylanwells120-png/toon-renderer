import Foundation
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
}
