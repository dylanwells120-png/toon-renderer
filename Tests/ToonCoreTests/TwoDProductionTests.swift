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
        XCTAssertEqual(manifest.scenes(withStatus: .blocked).map(\.id), ["catwalk-discovery"])
        XCTAssertEqual(manifest.scenes(withStatus: .drawn).map(\.id),
                       ["approaching-shadow", "inspection", "escape-attempt",
                        "stairwell-flight", "lower-hatch", "utility-crawl"])
        XCTAssertEqual(manifest.scenes(withStatus: .notStarted).count, 12)
        XCTAssertEqual(manifest.scenes(withStatus: .notStarted).first?.id, "vertical-climb")
        // Catwalk: drawn sample exists, rendered video still blocked.
        let catwalk = try XCTUnwrap(manifest.scenes.first { $0.id == "catwalk-discovery" })
        XCTAssertEqual(catwalk.sampleFile, "glass-lung-catwalk.toon2d")
        XCTAssertNil(catwalk.clipFile)
        XCTAssertTrue(catwalk.notes?.contains("rendered video still blocked") ?? false)
        // Sheets 10-15: drawn samples, no clips yet.
        for (id, sample) in [
            ("approaching-shadow", "glass-lung-approaching-shadow.toon2d"),
            ("inspection", "glass-lung-inspection.toon2d"),
            ("escape-attempt", "glass-lung-escape-attempt.toon2d"),
            ("stairwell-flight", "glass-lung-stairwell-flight.toon2d"),
            ("lower-hatch", "glass-lung-lower-hatch.toon2d"),
            ("utility-crawl", "glass-lung-utility-crawl.toon2d"),
        ] {
            let scene = try XCTUnwrap(manifest.scenes.first { $0.id == id })
            XCTAssertEqual(scene.sampleFile, sample, id)
            XCTAssertNil(scene.clipFile, id)
            XCTAssertFalse(scene.notes?.isEmpty ?? true, id)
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
