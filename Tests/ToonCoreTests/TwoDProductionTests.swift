import XCTest
@testable import ToonCore

/// Glass Lung studio upgrade: raster import, mirror lag, episode library,
/// on-twos import timing, and .celpack export.
final class TwoDProductionTests: XCTestCase {

    // MARK: Backward compatibility

    func testOldToon2dWithoutImagesOrFollowStillDecodes() throws {
        // A document as written before raster import / lag layers existed:
        // cels have no `images` key and layers have no `follow` key.
        let layerID = UUID()
        let celID = UUID()
        let json = """
        {
          "version": 1, "name": "Old", "width": 1920, "height": 1080,
          "fps": 24, "startFrame": 0, "endFrame": 47,
          "backgroundColor": {"x": 1, "y": 1, "z": 1, "w": 1},
          "layers": [{
            "id": "\(layerID.uuidString)", "name": "Character", "kind": "drawing",
            "isVisible": true, "opacity": 1,
            "cels": [{"id": "\(celID.uuidString)", "frame": 0, "strokes": []}],
            "transformKeyframes": []
          }]
        }
        """
        let document = try JSONDecoder().decode(
            TwoDAnimationDocument.self, from: Data(json.utf8)
        )
        XCTAssertNoThrow(try document.validate())
        XCTAssertEqual(document.layers.first?.cels.first?.images, [])
        XCTAssertNil(document.layers.first?.follow)
    }

    // MARK: Raster import

    func testRasterImageImportKeepsStrokesAndRoundTrips() throws {
        var document = TwoDAnimationDocument.celAnimationTemplate()
        let layerID = try XCTUnwrap(document.layers.last?.id)
        let stroke = TwoDStroke(points: [TwoDPoint(1, 2)])
        XCTAssertTrue(document.appendStroke(stroke, toLayer: layerID, atFrame: 0))
        let image = TwoDRasterImage(filePath: "04_sheet_the_mirror_anomaly.png")
        XCTAssertTrue(document.importRasterImage(image, toLayer: layerID, atFrame: 0))

        let cel = try XCTUnwrap(document.layers.last?.cel(exactlyAtFrame: 0))
        XCTAssertEqual(cel.strokes, [stroke])
        XCTAssertEqual(cel.images, [image])

        let data = try JSONEncoder().encode(document)
        XCTAssertEqual(
            try JSONDecoder().decode(TwoDAnimationDocument.self, from: data), document
        )
        XCTAssertFalse(document.importRasterImage(
            TwoDRasterImage(filePath: "  "), toLayer: layerID, atFrame: 0
        ))
        XCTAssertFalse(document.importRasterImage(image, toLayer: layerID, atFrame: 999))
    }

    func testRasterSequenceImportsOnTwosAndExtendsDocument() throws {
        var document = TwoDAnimationDocument(endFrame: 5)
        let layerID = try XCTUnwrap(document.addLayer(name: "Sheets", kind: .drawing))
        let paths = (1...12).map { String(format: "frame_%02d.png", $0) }
        XCTAssertTrue(document.importRasterSequence(
            filePaths: paths, toLayer: layerID, startingAtFrame: 0, holdFrames: 2
        ))
        let layer = try XCTUnwrap(document.layers.first { $0.id == layerID })
        XCTAssertEqual(layer.cels.map(\.frame), Array(stride(from: 0, to: 24, by: 2)))
        XCTAssertEqual(layer.cels.first?.images.first?.filePath, "frame_01.png")
        XCTAssertEqual(document.endFrame, 22)
        XCTAssertEqual(document.exposureLength(forLayer: layerID, atFrame: 0), 2)
        XCTAssertNoThrow(try document.validate())

        // All-or-nothing: a bad path leaves the document untouched.
        let before = document
        XCTAssertFalse(document.importRasterSequence(
            filePaths: ["ok.png", ""], toLayer: layerID, startingAtFrame: 0
        ))
        XCTAssertEqual(document, before)
    }

    // MARK: Mirror lag

    func testMirrorLayerShowsSameCelDelayed() throws {
        var document = TwoDAnimationDocument(endFrame: 23)
        let kaiID = try XCTUnwrap(document.addLayer(name: "Kai", kind: .drawing))
        let calm = TwoDStroke(points: [TwoDPoint(0, 0)])
        let afraid = TwoDStroke(points: [TwoDPoint(9, 9)])
        XCTAssertTrue(document.setCel(TwoDCel(frame: 0, strokes: [calm]), forLayer: kaiID))
        XCTAssertTrue(document.setCel(TwoDCel(frame: 6, strokes: [afraid]), forLayer: kaiID))

        let mirrorID = try XCTUnwrap(
            document.addLagFollowLayer(following: kaiID, delayFrames: 3)
        )
        // Before the delay elapses the reflection has not appeared yet.
        XCTAssertNil(document.resolvedCel(forLayer: mirrorID, atFrame: 2))
        // Same drawing, same expression — only the timing lags.
        XCTAssertEqual(
            document.resolvedCel(forLayer: mirrorID, atFrame: 3)?.strokes, [calm]
        )
        XCTAssertEqual(
            document.resolvedCel(forLayer: mirrorID, atFrame: 8)?.strokes, [calm]
        )
        XCTAssertEqual(
            document.resolvedCel(forLayer: mirrorID, atFrame: 9)?.strokes, [afraid]
        )
        XCTAssertNoThrow(try document.validate())

        XCTAssertTrue(document.setLagDelay(6, forLayer: mirrorID))
        XCTAssertEqual(
            document.resolvedCel(forLayer: mirrorID, atFrame: 11)?.strokes, [calm]
        )
        XCTAssertFalse(document.setLagDelay(-1, forLayer: mirrorID))
        // The source cannot be deleted out from under its mirror.
        XCTAssertFalse(document.removeLeafLayer(kaiID))
        XCTAssertNil(document.addLagFollowLayer(following: UUID()))
    }

    func testFollowCycleAndSelfFollowFailValidation() {
        let aID = UUID()
        let bID = UUID()
        let cyclic = TwoDAnimationDocument(layers: [
            TwoDLayer(id: aID, name: "A", kind: .drawing,
                      follow: TwoDLagFollow(sourceLayerID: bID)),
            TwoDLayer(id: bID, name: "B", kind: .drawing,
                      follow: TwoDLagFollow(sourceLayerID: aID)),
        ])
        XCTAssertThrowsError(try cyclic.validate())
        let selfish = TwoDAnimationDocument(layers: [
            TwoDLayer(id: aID, name: "A", kind: .drawing,
                      follow: TwoDLagFollow(sourceLayerID: aID)),
        ])
        XCTAssertThrowsError(try selfish.validate())
    }

    // MARK: Import timing

    func testOnTwosTimingPlan() {
        let timing = TwoDImportTiming(timelineFPS: 24, drawingFPS: 12)
        XCTAssertEqual(timing.holdFrames, 2)
        XCTAssertEqual(timing.celFrames(count: 4, startingAtFrame: 10), [10, 12, 14, 16])

        // A 15-second 24 fps clip becomes 180 drawings held on twos.
        let plan = timing.plan(sourceFrameCount: 360, sourceFPS: 24)
        XCTAssertEqual(plan.count, 180)
        XCTAssertEqual(plan.first?.sourceFrame, 0)
        XCTAssertEqual(plan[1].sourceFrame, 2)
        XCTAssertEqual(plan[1].startFrame, 2)
        XCTAssertEqual(plan.last?.holdFrames, 2)
        XCTAssertTrue(timing.plan(sourceFrameCount: 0, sourceFPS: 24).isEmpty)
        XCTAssertFalse(TwoDImportTiming(timelineFPS: 24, drawingFPS: 48).isValid)
    }

    // MARK: Episode library

    func testGlassLungEpisodeManifest() throws {
        let manifest = EpisodeManifest.glassLungEp01()
        XCTAssertNoThrow(try manifest.validate())
        XCTAssertEqual(manifest.scenes(withStatus: .done).count, 7)
        XCTAssertEqual(manifest.scenes(withStatus: .blocked).count, 0)
        XCTAssertEqual(manifest.scenes(withStatus: .cels).map(\.id),
                       ["catwalk-discovery", "approaching-shadow",
                        "inspection", "escape-attempt", "stairwell-flight",
                        "lower-hatch", "utility-crawl", "vertical-climb",
                        "upper-mezzanine", "louvers", "overheard-command"])
        XCTAssertEqual(manifest.scenes(withStatus: .drawn).map(\.id), [])
        XCTAssertEqual(manifest.scenes(withStatus: .notStarted).count, 8)
        XCTAssertEqual(manifest.scenes(withStatus: .notStarted).first?.id, "discovery-recoil")
        // Catwalk: cel artwork complete, rendered video still blocked.
        let catwalk = try XCTUnwrap(manifest.scenes.first { $0.id == "catwalk-discovery" })
        XCTAssertEqual(catwalk.status, .cels)
        XCTAssertEqual(catwalk.sampleFile, "glass-lung-catwalk-cels.toon2d")
        XCTAssertNil(catwalk.clipFile)
        XCTAssertTrue(catwalk.notes?.contains("rendered video still blocked") ?? false)
        XCTAssertTrue(catwalk.notes?.contains("timing reference only") ?? false)
        // Sheets 11/12/17/18/19: cel artwork complete (inbetweens landed).
        for id in ["inspection", "escape-attempt", "upper-mezzanine", "louvers", "overheard-command"] {
            let scene = try XCTUnwrap(manifest.scenes.first { $0.id == id })
            XCTAssertTrue(scene.notes?.contains("Cel artwork complete") ?? false, id)
            XCTAssertFalse(scene.notes?.contains("inbetweens pending") ?? true, id)
        }
        // Cel scenes: samples, no clips yet.
        for (id, sample) in [
            ("approaching-shadow", "glass-lung-sheet10-cels.toon2d"),
            ("inspection", "glass-lung-sheet11-cels.toon2d"),
            ("escape-attempt", "glass-lung-sheet12-cels.toon2d"),
            ("stairwell-flight", "glass-lung-sheet13-cels.toon2d"),
            ("lower-hatch", "glass-lung-sheet14-cels.toon2d"),
            ("utility-crawl", "glass-lung-sheet15-cels.toon2d"),
            ("vertical-climb", "glass-lung-sheet16-cels.toon2d"),
            ("upper-mezzanine", "glass-lung-sheet17-cels.toon2d"),
            ("louvers", "glass-lung-sheet18-cels.toon2d"),
            ("overheard-command", "glass-lung-sheet19-cels.toon2d"),
        ] {
            let scene = try XCTUnwrap(manifest.scenes.first { $0.id == id })
            XCTAssertEqual(scene.sampleFile, sample, id)
            XCTAssertNil(scene.clipFile, id)
            XCTAssertFalse(scene.notes?.isEmpty ?? true, id)
        }
        // Every finished clip also has an editable cel version.
        for scene in manifest.scenes(withStatus: .done) {
            XCTAssertEqual(scene.sampleFile, "glass-lung-\(scene.id)-cels.toon2d", scene.id)
            XCTAssertTrue(scene.notes?.contains("editable cel scene") ?? false, scene.id)
        }
        XCTAssertEqual(manifest.finishedDurationSeconds, 102, accuracy: 0.001)
        XCTAssertTrue(manifest.characterLocks.contains { $0.contains("dark black hair") })
        XCTAssertTrue(manifest.characterLocks.contains { $0.contains("only lags in timing") })
        XCTAssertEqual(
            manifest.scenes.first { $0.id == "mirror-anomaly" }?.sheetFile,
            "04_sheet_the_mirror_anomaly.png"
        )

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("json")
        defer { try? FileManager.default.removeItem(at: url) }
        try manifest.save(to: url)
        XCTAssertEqual(try EpisodeManifest.load(from: url), manifest)

        // Regenerate the committed episode library when asked:
        // TOON_WRITE_EPISODE_JSON=1 swift test
        // The committed episode library matches the built-in manifest.
        let committed = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("samples/glass-lung-ep01-episode.json")
        if ProcessInfo.processInfo.environment["TOON_WRITE_EPISODE_JSON"] != nil {
            try manifest.save(to: committed)
        }
        XCTAssertEqual(try EpisodeManifest.load(from: committed), manifest)
    }

    // MARK: Glass Lung cel-art scenes

    func testGlassLungCelScenesBuildAndSamplesMatch() throws {
        let samplesDirectory = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("samples")
        // 7 finished clips as cel scenes + catwalk + Sheets 10-19.
        XCTAssertEqual(GlassLungCelScenes.all.count, 18)
        XCTAssertEqual(GlassLungCelScenes.clipScenes.count, 7)
        XCTAssertEqual(GlassLungCelScenes.generatedScenes.count, 11)
        XCTAssertEqual(GlassLungCelScenes.all.map(\.cels.count),
                       [60, 48, 60, 60, 60, 60, 60, 8, 8, 8, 8, 8, 8, 8, 8, 8, 8, 8])
        XCTAssertEqual(GlassLungCelScenes.all.map(\.totalFrames),
                       [360, 288, 360, 360, 360, 360, 360, 128, 116, 116, 116, 108, 116, 116, 116, 116, 116, 116])
        XCTAssertTrue(GlassLungCelScenes.clipScenes.allSatisfy(\.extractedFromClip))
        XCTAssertTrue(GlassLungCelScenes.generatedScenes.allSatisfy { !$0.extractedFromClip })

        for scene in GlassLungCelScenes.all {
            let document = scene.document()
            try document.validate()
            XCTAssertEqual(document.width, 1920, scene.id)
            XCTAssertEqual(document.height, 1080, scene.id)
            XCTAssertEqual(document.fps, 24, accuracy: 0.001, scene.id)
            XCTAssertEqual(document.endFrame, scene.totalFrames - 1, scene.id)
            XCTAssertEqual(document.look, .glassLung, scene.id)
            XCTAssertEqual(document.layers.map(\.name), ["Cels", "Paint / fixes"], scene.id)

            // Raster cels: one full-frame image each, holds per timing chart.
            let cels = document.layers[0].cels
            XCTAssertEqual(cels.map(\.frame), scene.celStartFrames, scene.id)
            let holds = zip(cels, cels.dropFirst()).map { $1.frame - $0.frame }
                + [document.endFrame - (cels.last?.frame ?? 0) + 1]
            XCTAssertEqual(holds, scene.cels.map(\.holdFrames), scene.id)
            for (cel, spec) in zip(cels, scene.cels) {
                XCTAssertEqual(cel.images.count, 1, scene.id)
                let image = try XCTUnwrap(cel.images.first)
                XCTAssertEqual(image.filePath, "\(scene.folder)/\(spec.file)", scene.id)
                XCTAssertEqual(image.position, .zero, scene.id)
                XCTAssertEqual(image.size, TwoDPoint(1920, 1080), scene.id)
                // Referenced artwork exists beside the .toon2d and is a
                // reasonably sized JPEG.
                let imageURL = samplesDirectory.appendingPathComponent(image.filePath)
                XCTAssertTrue(FileManager.default.fileExists(atPath: imageURL.path),
                              "missing cel image \(image.filePath)")
                let bytes = try FileManager.default
                    .attributesOfItem(atPath: imageURL.path)[.size] as? Int ?? 0
                XCTAssertGreaterThan(bytes, 3_000, image.filePath) // near-black frames compress tiny
                XCTAssertLessThan(bytes, 700_000, image.filePath)
            }

            // Regenerate the committed cel scenes when asked:
            // TOON_WRITE_GLASS_LUNG_CEL_SAMPLES=1 swift test
            let sampleURL = samplesDirectory.appendingPathComponent(scene.sampleFile)
            if ProcessInfo.processInfo.environment["TOON_WRITE_GLASS_LUNG_CEL_SAMPLES"] != nil {
                try document.save(to: sampleURL)
            }
            XCTAssertTrue(FileManager.default.fileExists(atPath: sampleURL.path),
                          "missing committed cel scene \(scene.sampleFile)")
            let sample = try TwoDAnimationDocument.load(from: sampleURL)
            try sample.validate()
            XCTAssertEqual(sample, document, scene.id)
        }

        // Discovery/inspection push-ins; other scenes locked off.
        let catwalk = try XCTUnwrap(GlassLungCelScenes.scene(id: "catwalk-discovery"))
        XCTAssertGreaterThan(catwalk.document().camera(atFrame: 127).zoom,
                             catwalk.document().camera(atFrame: 80).zoom)
        let sheet10 = try XCTUnwrap(GlassLungCelScenes.scene(id: "approaching-shadow"))
        XCTAssertTrue(sheet10.document().cameraKeyframes.isEmpty)
        let sheet14 = try XCTUnwrap(GlassLungCelScenes.scene(id: "lower-hatch"))
        XCTAssertEqual(sheet14.cels.map(\.holdFrames), [16, 8, 20, 8, 12, 16, 12, 24])
        XCTAssertEqual(sheet14.keyCount, 4)
        XCTAssertGreaterThan(sheet14.document().camera(atFrame: 115).zoom,
                             sheet14.document().camera(atFrame: 92).zoom)
        let sheet15 = try XCTUnwrap(GlassLungCelScenes.scene(id: "utility-crawl"))
        XCTAssertEqual(sheet15.cels.map(\.holdFrames), [16, 8, 16, 8, 16, 12, 16, 24])
        XCTAssertEqual(sheet15.keyCount, 4)
        XCTAssertGreaterThan(sheet15.document().camera(atFrame: 115).zoom,
                             sheet15.document().camera(atFrame: 92).zoom)
        let sheet16 = try XCTUnwrap(GlassLungCelScenes.scene(id: "vertical-climb"))
        XCTAssertEqual(sheet16.cels.map(\.holdFrames), [16, 8, 16, 8, 16, 12, 16, 24])
        XCTAssertEqual(sheet16.keyCount, 4)
        XCTAssertGreaterThan(sheet16.document().camera(atFrame: 115).zoom,
                             sheet16.document().camera(atFrame: 92).zoom)
        let sheet11 = try XCTUnwrap(GlassLungCelScenes.scene(id: "inspection"))
        XCTAssertEqual(sheet11.cels.map(\.holdFrames), [16, 8, 8, 20, 12, 20, 8, 24])
        XCTAssertEqual(sheet11.keyCount, 4)
        XCTAssertGreaterThan(sheet11.document().camera(atFrame: 115).zoom,
                             sheet11.document().camera(atFrame: 32).zoom)
        let sheet12 = try XCTUnwrap(GlassLungCelScenes.scene(id: "escape-attempt"))
        XCTAssertEqual(sheet12.cels.map(\.holdFrames), [16, 8, 16, 12, 12, 16, 12, 24])
        XCTAssertEqual(sheet12.keyCount, 4)
        XCTAssertGreaterThan(sheet12.document().camera(atFrame: 115).zoom,
                             sheet12.document().camera(atFrame: 92).zoom)
        let sheet17 = try XCTUnwrap(GlassLungCelScenes.scene(id: "upper-mezzanine"))
        XCTAssertEqual(sheet17.cels.map(\.holdFrames), [16, 8, 16, 8, 16, 12, 16, 24])
        XCTAssertEqual(sheet17.keyCount, 4)
        XCTAssertGreaterThan(sheet17.document().camera(atFrame: 115).zoom,
                             sheet17.document().camera(atFrame: 92).zoom)
        let sheet18 = try XCTUnwrap(GlassLungCelScenes.scene(id: "louvers"))
        XCTAssertEqual(sheet18.cels.map(\.holdFrames), [16, 8, 16, 8, 16, 12, 16, 24])
        XCTAssertEqual(sheet18.keyCount, 4)
        XCTAssertGreaterThan(sheet18.document().camera(atFrame: 115).zoom,
                             sheet18.document().camera(atFrame: 92).zoom)
        let sheet19 = try XCTUnwrap(GlassLungCelScenes.scene(id: "overheard-command"))
        XCTAssertEqual(sheet19.cels.map(\.holdFrames), [16, 8, 16, 8, 16, 12, 16, 24])
        XCTAssertEqual(sheet19.keyCount, 4)
        XCTAssertGreaterThan(sheet19.document().camera(atFrame: 115).zoom,
                             sheet19.document().camera(atFrame: 92).zoom)
    }

    // MARK: In-app guide (Help button)

    func testStudioGuideCoversKeySectionsAndShortcuts() {
        XCTAssertFalse(StudioGuide.sections.isEmpty)
        let text = StudioGuide.plainText
        XCTAssertGreaterThan(text.count, 3_000)
        for needle in [
            "Quick start", "glass-lung-catwalk-cels.toon2d",
            "glass-lung-sheet10-cels.toon2d", "glass-lung-sheet11-cels.toon2d",
            "glass-lung-sheet12-cels.toon2d", "glass-lung-sheet14-cels.toon2d",
            "glass-lung-sheet15-cels.toon2d", "glass-lung-sheet16-cels.toon2d",
            "glass-lung-sheet17-cels.toon2d", "glass-lung-sheet18-cels.toon2d",
            "glass-lung-sheet19-cels.toon2d",
            "exposure sheet", "on twos",
            "Brush (B)", "Grease (G)", "Paint (P)", "Airbrush (A)",
            "Eraser (E)", "Option+Eraser", "Fill (F)", "Picker (I)",
            "Size", "Density", "Hardness", "Stabilizer", "[ and ]",
            "palette", "tablet",
            "Import", "Video", "Sheet", "onion", "Mirror Lag",
            "Camera", "parallax", "Glass Lung Look",
            "Movie", "MP4", "PNG", "Celpack",
            "MCP", "studio_2d_open", "Check for Updates",
            "glass-lung-ep01-episode.json",
            "New 2D Anime Project", "Glass Lung template", "Start from Template",
            "B — Brush", "G — Grease", "Cmd+Z", "Cmd+Q",
            "color wheel", "Glass Lung palette", "G-Pen Ink", "Brush Pen",
            "Screentone Dots", "Paper Grain", "Taper", "Texture",
            "Shaders", "Window > Shaders", "Ink Outline", "Cel Posterize",
            "Bloom Glow", "Chromatic Aberration", "Speed Lines",
            "Film Grain", "Halftone Screentone",
            "studio_2d_shaders_get", "studio_2d_shader_add",
            "studio_2d_shader_update", "studio_2d_shader_remove",
            "studio_2d_shaders_clear", "studio_2d_add_text",
            "Toggle 2D Audio Panel", "collapsible", "Stop",
            "Live bridge", "Copy Client Config", "socket", "--headless",
        ] {
            XCTAssertTrue(text.contains(needle), "guide missing: \(needle)")
        }
        // Every section has a title and a real body.
        for section in StudioGuide.sections {
            XCTAssertFalse(section.title.isEmpty)
            XCTAssertGreaterThan(section.body.count, 80, section.title)
        }
    }

    // MARK: Glass Lung template (New 2D Anime Project)

    func testGlassLungTemplateContentsAndStatuses() throws {
        XCTAssertTrue(GlassLungTemplate.title.contains("GLASS LUNG"))
        XCTAssertGreaterThan(GlassLungTemplate.logline.count, 100)
        XCTAssertTrue(GlassLungTemplate.formatSummary.contains("1920×1080"))
        XCTAssertTrue(GlassLungTemplate.formatSummary.contains("on twos"))
        XCTAssertEqual(GlassLungTemplate.manifest, .glassLungEp01())
        XCTAssertEqual(GlassLungTemplate.scenes.count, 26)
        XCTAssertTrue(GlassLungTemplate.progressSummary.contains("7 finished clips (1:42)"))
        XCTAssertTrue(GlassLungTemplate.characterLocks.contains { $0.contains("dark black hair") })
        XCTAssertTrue(GlassLungTemplate.characterLocks.contains { $0.contains("only lags in timing") })
        XCTAssertEqual(GlassLungTemplate.palette, GlassLungPalette.colors)
        XCTAssertEqual(GlassLungTemplate.look, .glassLung)

        // Honest status labels.
        func label(_ id: String) throws -> String {
            GlassLungTemplate.statusLabel(
                for: try XCTUnwrap(GlassLungTemplate.scenes.first { $0.id == id }))
        }
        XCTAssertEqual(try label("cold-open"), "Finished clip · 15s · cel version in studio")
        XCTAssertEqual(try label("catwalk-discovery"), "Cel artwork complete")
        XCTAssertEqual(try label("approaching-shadow"), "Cel artwork complete")
        XCTAssertEqual(try label("inspection"), "Cel artwork complete")
        XCTAssertEqual(try label("escape-attempt"), "Cel artwork complete")
        XCTAssertEqual(try label("stairwell-flight"), "Cel artwork complete")
        XCTAssertEqual(try label("lower-hatch"), "Cel artwork complete")
        XCTAssertEqual(try label("utility-crawl"), "Cel artwork complete")
        XCTAssertEqual(try label("vertical-climb"), "Cel artwork complete")
        XCTAssertEqual(try label("upper-mezzanine"), "Cel artwork complete")
        XCTAssertEqual(try label("louvers"), "Cel artwork complete")
        XCTAssertEqual(try label("overheard-command"), "Cel artwork complete")
        XCTAssertEqual(try label("reset"), "Not started")

        // Openable scenes: 7 finished-clip cel versions + 11 cel scenes,
        // all shipped.
        let samplesDirectory = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("samples")
        XCTAssertEqual(GlassLungTemplate.openableScenes.map(\.id), [
            "cold-open", "mirror-anomaly", "transit", "plant-7",
            "glass-slide", "archive", "tearing-wall",
            "catwalk-discovery", "approaching-shadow", "inspection",
            "escape-attempt", "stairwell-flight", "lower-hatch",
            "utility-crawl", "vertical-climb", "upper-mezzanine", "louvers",
            "overheard-command",
        ])
        XCTAssertEqual(GlassLungTemplate.assemblyScenes.count, 18)
        XCTAssertGreaterThan(GlassLungTemplate.assemblyDurationSeconds, 120)
        for scene in GlassLungTemplate.openableScenes {
            let sampleFile = try XCTUnwrap(scene.sampleFile, scene.id)
            let url = samplesDirectory.appendingPathComponent(sampleFile)
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path),
                          "missing template scene file \(sampleFile)")
            let document = try TwoDAnimationDocument.load(from: url)
            XCTAssertNoThrow(try document.validate(), scene.id)
        }
    }

    func testGlassLungTemplateLessons() {
        let lessons = GlassLungTemplate.lessons
        XCTAssertEqual(lessons.count, 24)
        XCTAssertEqual(lessons.map(\.id), Array(1...24))
        XCTAssertEqual(lessons.map(\.title), [
            "Story and storyboard sheets", "Character locks", "Key cels",
            "Inbetweens", "Import your drawings",
            "Timing on the exposure sheet", "Layers and paint fixes",
            "Camera and parallax", "The Glass Lung Look",
            "Sound and lip sync", "Export a scene", "Assemble the episode",
            "Every drawing tool, hands-on",
            "Rigging: cutouts, switches, mirror lag",
            "FX layers: rain, steam, flicker, glow, shadow",
            "Camera, parallax and look, deeper",
            "Export, performance and portability",
            "Workspace, updates and help",
            "The 3D side: film, clay, toon and stop-motion",
            "3D animation, projects and rendering",
            "Audio mixing, recording and cues",
            "Audio effects, automation and mastering",
            "Review: contact sheets, continuity, passes and masks",
            "Puppet rigging: pose Kai without redrawing",
        ])
        for lesson in lessons {
            XCTAssertFalse(lesson.goal.isEmpty, lesson.title)
            XCTAssertGreaterThan(lesson.detail.count, 80, lesson.title)
            XCTAssertGreaterThanOrEqual(lesson.actions.count, 2, lesson.title)
            XCTAssertFalse(lesson.feature.isEmpty, lesson.title)
            // Every lesson opens an example scene or practice file,
            // except the workspace/3D lessons (actions are in-app).
            if let sceneID = lesson.exampleSceneID {
                let scene = GlassLungTemplate.scenes.first { $0.id == sceneID }
                XCTAssertNotNil(scene?.sampleFile, lesson.title)
            }
        }
        let text = lessons.map {
            "\($0.title) \($0.goal) \($0.detail) \($0.actions.joined(separator: " ")) \($0.feature)"
        }.joined(separator: "\n")
        for needle in [
            "Import ▾ → Sheet…", "only lags", "Onion Skin",
            "Import ▾ → Image…", "Import ▾ → Video…", "exposure sheet",
            "Hold −/+", "Paint / fixes", "Switch", "parallax",
            "Glass Lung Look", "Import ▾ → Audio…", "lip",
            "Export ▾ → Movie…", "Celpack", "Assemble Episode",
        ] {
            XCTAssertTrue(text.contains(needle), "lessons missing: \(needle)")
        }
        // Compatibility view stays in sync.
        XCTAssertEqual(GlassLungTemplate.workflowSteps.count, 24)
    }

    func testGlassLungTemplateCourseProgress() throws {
        var progress = GlassLungTemplate.CourseProgress()
        XCTAssertEqual(progress.completedCount, 0)
        XCTAssertEqual(progress.summary, "0 of 24 lessons complete")
        progress.setComplete(true, lesson: GlassLungTemplate.lessons[0])
        progress.setComplete(true, lesson: GlassLungTemplate.lessons[2])
        XCTAssertEqual(progress.completedCount, 2)
        XCTAssertTrue(progress.isComplete(GlassLungTemplate.lessons[0]))
        XCTAssertEqual(progress.fractionComplete, 2.0 / 24.0, accuracy: 0.001)
        progress.setComplete(false, lesson: GlassLungTemplate.lessons[0])
        XCTAssertEqual(progress.completedCount, 1)
        // Round-trips through Codable (UserDefaults persistence).
        let data = try JSONEncoder().encode(progress)
        XCTAssertEqual(
            try JSONDecoder().decode(
                GlassLungTemplate.CourseProgress.self, from: data),
            progress)
    }

    func testGlassLungTemplateNewDocumentConfig() throws {
        let document = GlassLungTemplate.newDocument()
        try document.validate()
        XCTAssertEqual(document.width, 1920)
        XCTAssertEqual(document.height, 1080)
        XCTAssertEqual(document.fps, 24, accuracy: 0.001)
        XCTAssertEqual(document.startFrame, 0)
        XCTAssertEqual(document.endFrame, GlassLungTemplate.starterEndFrame)
        XCTAssertEqual(document.layers.map(\.name),
                       ["Background", "Cels", "Paint / fixes"])
        for layer in document.layers {
            XCTAssertEqual(layer.kind, .drawing, layer.name)
            XCTAssertEqual(layer.cels.map(\.frame), [0], layer.name)
        }
        XCTAssertEqual(document.look, .glassLung)
        XCTAssertEqual(document.backgroundColor,
                       GlassLungPalette.color(named: "wall-dark")!.vec4)
        XCTAssertEqual(GlassLungTemplate.newDocument(name: "Sheet 13").name,
                       "Sheet 13")
    }

    // MARK: .celpack export

    func testCelpackManifestDescribesLayersHoldsAndAssets() throws {
        var document = TwoDAnimationDocument(name: "Mirror", endFrame: 11)
        let kaiID = try XCTUnwrap(document.addLayer(name: "Kai", kind: .drawing))
        XCTAssertTrue(document.importRasterSequence(
            filePaths: ["a.png", "b.png", "a.png"],
            toLayer: kaiID, startingAtFrame: 0, holdFrames: 2
        ))
        _ = try XCTUnwrap(document.addLagFollowLayer(following: kaiID, delayFrames: 3))

        let pack = document.celpackManifest()
        XCTAssertEqual(pack.format, "celpack")
        XCTAssertEqual(pack.assetFiles, ["a.png", "b.png"])
        let kai = try XCTUnwrap(pack.layers.first { $0.name == "Kai" })
        XCTAssertEqual(kai.cels.map(\.frame), [0, 2, 4])
        XCTAssertEqual(kai.cels.map(\.holdFrames), [2, 2, 8])
        let mirror = try XCTUnwrap(pack.layers.first { $0.name == "Mirror" })
        XCTAssertEqual(mirror.followSourceLayerID, kaiID)
        XCTAssertEqual(mirror.followDelayFrames, 3)

        let decoded = try JSONDecoder().decode(
            CelpackManifest.self, from: document.celpackJSONData()
        )
        XCTAssertEqual(decoded, pack)
    }
}
