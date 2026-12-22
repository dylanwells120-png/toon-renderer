import XCTest
@testable import ToonCore

final class TwoDVisualFeedbackTests: XCTestCase {
    private func buffer(
        _ w: Int = 40, _ h: Int = 20,
        fill: (Int, Int) -> (UInt8, UInt8, UInt8, UInt8)
    ) -> TwoDRGBABuffer {
        var pixels: [UInt8] = []
        for y in 0..<h { for x in 0..<w {
            let p = fill(x, y)
            pixels += [p.0, p.1, p.2, p.3]
        } }
        return TwoDRGBABuffer(width: w, height: h, pixels: pixels)
    }

    func testPreviewPlanFramesAndGrid() {
        var doc = TwoDAnimationDocument.celAnimationTemplate()
        doc.endFrame = 47
        XCTAssertEqual(
            TwoDPreviewPlan.frames(document: doc, frame: 10,
                                   startFrame: nil, endFrame: nil, every: nil),
            [10])
        let sheet = TwoDPreviewPlan.frames(
            document: doc, frame: nil, startFrame: 0, endFrame: 10, every: 2)
        XCTAssertEqual(sheet, [0, 2, 4, 6, 8, 10])
        let grid = TwoDPreviewPlan.grid(count: 12, columns: nil)
        XCTAssertEqual(grid.columns * grid.rows >= 12, true)
    }

    func testContinuityDetectsDriftAndFlicker() {
        let dark = buffer { _, _ in (30, 40, 45, 255) }
        let brightRed = buffer { _, _ in (220, 40, 40, 255) }
        let stats = [
            TwoDFrameStats.measure(frame: 0, buffer: dark)!,
            TwoDFrameStats.measure(frame: 2, buffer: dark)!,
            TwoDFrameStats.measure(frame: 4, buffer: brightRed)!,
        ]
        let warnings = TwoDContinuityCheck.analyze(stats)
        XCTAssertTrue(warnings.contains { $0.kind == "palette-drift" && $0.toFrame == 4 })
        XCTAssertTrue(warnings.contains { $0.kind == "luminance-flicker" })
        XCTAssertTrue(warnings.contains { $0.kind == "background-change" })
        XCTAssertFalse(warnings.contains { $0.toFrame == 2 })
    }

    func testContinuitySilhouetteAndFraming() {
        // Subject block left vs right, different size.
        let left = buffer { x, y in
            (x < 8 && y > 5 && y < 15) ? (200, 200, 200, 255) : (20, 20, 20, 255)
        }
        let right = buffer { x, y in
            (x > 24 && y > 2 && y < 18) ? (200, 200, 200, 255) : (20, 20, 20, 255)
        }
        let warnings = TwoDContinuityCheck.analyze([
            TwoDFrameStats.measure(frame: 0, buffer: left)!,
            TwoDFrameStats.measure(frame: 2, buffer: right)!,
        ])
        XCTAssertTrue(warnings.contains { $0.kind == "framing-jump" })
    }

    func testAlphaMaskAndComposite() {
        let art = buffer(4, 2) { _, _ in (200, 100, 50, 255) }
        let mask = buffer(4, 2) { x, _ in (0, 0, 0, x < 2 ? 255 : 0) }
        let cut = art.applyingAlphaMask(mask)!
        XCTAssertEqual(cut.alphaCoverage, 0.5, accuracy: 0.01)
        let inverted = art.applyingAlphaMask(mask, invert: true)!
        XCTAssertEqual(inverted.alphaCoverage, 0.5, accuracy: 0.01)
        let base = buffer(4, 2) { _, _ in (0, 0, 255, 255) }
        let merged = base.compositedOver(cut)!
        XCTAssertEqual(merged.pixels[0], 200)          // masked-in art
        XCTAssertEqual(merged.pixels[8 + 2], 255)      // background shows
    }

    func testReferenceMatchingAndBrief() {
        let refs = ProductionReference.glassLungDefaults
        XCTAssertTrue(refs.matching(terms: ["kai"]).contains {
            $0.name.contains("Kai turnaround")
        })
        XCTAssertTrue(refs.matching(terms: ["background"]).contains {
            $0.kind == .environment
        })
        var request = CopilotRequest(
            sceneName: "Sheet 18", description: "Kai at louvers")
        request.productionReferences = refs.matching(terms: ["kai"])
        XCTAssertTrue(request.briefMarkdown().contains("Production references"))
        XCTAssertTrue(request.briefMarkdown().contains("dark black hair"))
        // Old package JSON without the field still decodes.
        let json = """
        {"id":"\(UUID().uuidString)","createdAt":"2026-12-18T00-00-00Z",
         "sceneName":"S","description":"d","action":"key-cels",
         "character":"kai","style":"glass-lung","celCount":4,
         "holdFrames":2,"targetFrame":0,"referenceFiles":[],
         "status":"pending","resultFiles":[]}
        """
        let decoded = try! JSONDecoder().decode(
            CopilotRequest.self, from: Data(json.utf8))
        XCTAssertTrue(decoded.productionReferences.isEmpty)
    }

    func testDocumentReferencesAndMaskRoundTrip() throws {
        var doc = GlassLungTemplate.newDocument()
        XCTAssertFalse(doc.references.isEmpty)
        doc.layers[1].maskSourceLayerID = doc.layers[0].id
        doc.layers[1].maskInvert = true
        let data = try JSONEncoder().encode(doc)
        let back = try JSONDecoder().decode(TwoDAnimationDocument.self, from: data)
        XCTAssertEqual(back.references.count, doc.references.count)
        XCTAssertEqual(back.layers[1].maskSourceLayerID, doc.layers[0].id)
        XCTAssertTrue(back.layers[1].maskInvert)
    }

    func testSessionReferenceAndMaskTools() throws {
        var session = TwoDStudioSession(
            document: .celAnimationTemplate(name: "T"))
        _ = try session.execute(
            tool: "studio_2d_references_add",
            arguments: ["seed_glass_lung": true])
        let list = try session.execute(
            tool: "studio_2d_references_list",
            arguments: ["tags": ["kai"]]) as? [String: Any]
        XCTAssertGreaterThan((list?["count"] as? NSNumber)?.intValue ?? 0, 0)
        _ = try session.execute(
            tool: "studio_2d_set_layer_mask",
            arguments: ["layer": "Character", "mask_layer": "Background",
                        "invert": true])
        XCTAssertNotNil(session.document?.layers
            .first { $0.name == "Character" }?.maskSourceLayerID)
        let plan = try session.execute(
            tool: "studio_2d_render_preview",
            arguments: ["start_frame": 0, "end_frame": 10, "every": 2])
            as? [String: Any]
        XCTAssertEqual((plan?["frames"] as? [Any])?.count, 6)
    }

    func testKeyPolicyOrderAndRedaction() {
        let env = CopilotKeyPolicy.resolve(
            environment: "env-key", keychain: "kc", argument: "arg")
        XCTAssertEqual(env.source, .environment)
        XCTAssertNil(env.warning)
        let kc = CopilotKeyPolicy.resolve(
            environment: nil, keychain: "kc", argument: "arg")
        XCTAssertEqual(kc.source, .keychain)
        let arg = CopilotKeyPolicy.resolve(
            environment: " ", keychain: nil, argument: "arg-key")
        XCTAssertEqual(arg.source, .argument)
        XCTAssertNotNil(arg.warning)
        let redacted = CopilotKeyPolicy.redact(
            "failed Bearer abcdefgh12345678 with sk-abcdefgh12345678",
            secrets: ["abcdefgh12345678"])
        XCTAssertFalse(redacted.contains("abcdefgh12345678"))
        XCTAssertTrue(redacted.contains("[redacted]"))
    }

    func testHordeSettingsSaveStripsKey() {
        var settings = AIHordeSettings()
        settings.apiKey = "secret-key-value"
        let suite = "toon-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        settings.save(to: defaults)
        let loaded = AIHordeSettings.load(from: defaults)
        XCTAssertEqual(loaded.apiKey, "")
    }

    func testLayerPassFileName() {
        XCTAssertEqual(
            TwoDLayerPassPlan.fileName(layerName: "Paint / fixes", frame: 12),
            "paint-fixes-f0012.png")
    }
}
