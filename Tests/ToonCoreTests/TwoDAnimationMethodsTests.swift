import XCTest
@testable import ToonCore

final class TwoDAnimationMethodsTests: XCTestCase {
    private func layerID(_ document: TwoDAnimationDocument) -> UUID {
        document.layers.first { $0.kind != .switchGroup && $0.name == "Cels" }?.id
            ?? document.layers.first { $0.kind != .switchGroup }!.id
    }

    // MARK: Dope-sheet pose marks

    func testCelRoleRoundTripsAndLegacyFilesLoad() throws {
        let cel = TwoDCel(frame: 4, role: .breakdown)
        let data = try JSONEncoder().encode(cel)
        XCTAssertEqual(try JSONDecoder().decode(TwoDCel.self, from: data), cel)

        // A pre-0.28 cel JSON has no "role" key: it decodes as nil.
        let legacy = """
        {"id":"\(UUID().uuidString)","frame":0,"strokes":[],"images":[],"fills":[]}
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(TwoDCel.self, from: legacy)
        XCTAssertNil(decoded.role)
        XCTAssertEqual(decoded.frame, 0)
    }

    func testSetCelRoleAndClear() {
        var document = GlassLungTemplate.newDocument()
        let id = layerID(document)
        XCTAssertFalse(document.hasPoseMarks)
        XCTAssertTrue(document.setCel(TwoDCel(frame: 0), forLayer: id))
        XCTAssertTrue(document.setCel(TwoDCel(frame: 8), forLayer: id))
        XCTAssertTrue(document.setCel(TwoDCel(frame: 4), forLayer: id))

        XCTAssertTrue(document.setCelRole(.key, forLayer: id, atFrame: 0))
        XCTAssertTrue(document.setCelRole(.key, forLayer: id, atFrame: 8))
        XCTAssertTrue(document.setCelRole(.breakdown, forLayer: id, atFrame: 4))
        XCTAssertTrue(document.hasPoseMarks)
        XCTAssertEqual(document.celRole(forLayer: id, atFrame: 4), .breakdown)
        XCTAssertNil(document.celRole(forLayer: id, atFrame: 5))
        XCTAssertEqual(document.markedCels(forLayer: id).map(\.frame), [0, 4, 8])
        XCTAssertEqual(TwoDCelRole.key.symbol, "X")
        XCTAssertEqual(TwoDCelRole.breakdown.symbol, "B")
        XCTAssertEqual(TwoDCelRole.inbetween.symbol, "(")

        // No cel at that exact frame -> false.
        XCTAssertFalse(document.setCelRole(.key, forLayer: id, atFrame: 5))
        XCTAssertFalse(document.setCelRole(.key, forLayer: UUID(), atFrame: 0))

        // Duplicated cels keep their mark; clearing works.
        XCTAssertTrue(document.duplicateCel(forLayer: id, fromFrame: 4, toFrame: 6))
        XCTAssertEqual(document.celRole(forLayer: id, atFrame: 6), .breakdown)
        XCTAssertTrue(document.setCelRole(nil, forLayer: id, atFrame: 6))
        XCTAssertNil(document.celRole(forLayer: id, atFrame: 6))
    }

    func testDrawShapesKeepsPoseMarkOnRebuiltCel() throws {
        var document = GlassLungTemplate.newDocument()
        let id = layerID(document)
        XCTAssertTrue(document.setCel(artCel(0, role: .key), forLayer: id))
        let shapes = [TwoDShapeSpec(
            type: "rectangle", x: 0, y: 0, width: 10, height: 10,
            color: .hex("#ff0000"))]

        func strokesAtFrameZero() -> Int? {
            document.layers.first { $0.id == id }?
                .cels.first { $0.frame == 0 }?.strokes.count
        }

        try document.drawShapes(shapes, onLayer: id, atFrame: 0, hold: 2, mode: .append)
        XCTAssertEqual(document.celRole(forLayer: id, atFrame: 0), .key)
        XCTAssertEqual(strokesAtFrameZero(), 2)

        try document.drawShapes(shapes, onLayer: id, atFrame: 0, hold: 2, mode: .replaceStrokes)
        XCTAssertEqual(document.celRole(forLayer: id, atFrame: 0), .key)
        XCTAssertEqual(strokesAtFrameZero(), 1)
    }

    // MARK: Timing chart spacing

    func testTimingChartEvenSpacing() {
        let frames = TwoDTimingChart.inbetweenFrames(
            from: 0, to: 9, inbetweenCount: 2, pattern: .even)
        XCTAssertEqual(frames, [3, 6])
        XCTAssertEqual(TwoDTimingChart.spacingText(frames: [0, 3, 6, 9]), "3·3·3")
        // Too many inbetweens for the gap: rounding collisions are dropped.
        let crowded = TwoDTimingChart.inbetweenFrames(
            from: 0, to: 3, inbetweenCount: 6, pattern: .even)
        XCTAssertEqual(crowded, [1, 2])
        // Never returns the keys themselves.
        XCTAssertTrue(TwoDTimingChart.inbetweenFrames(
            from: 5, to: 5, inbetweenCount: 2, pattern: .even).isEmpty)
    }

    func testTimingChartSlowInAndSlowOut() {
        let slowIn = TwoDTimingChart.inbetweenFrames(
            from: 0, to: 24, inbetweenCount: 3, pattern: .slowIn)
        let slowOut = TwoDTimingChart.inbetweenFrames(
            from: 0, to: 24, inbetweenCount: 3, pattern: .slowOut)
        XCTAssertEqual(slowIn.count, 3)
        XCTAssertEqual(slowOut.count, 3)
        // Slow in: drawings start close together (small first gap).
        let inGaps = TwoDTimingChart.gaps(frames: [0] + slowIn + [24])
        let outGaps = TwoDTimingChart.gaps(frames: [0] + slowOut + [24])
        XCTAssertLessThan(inGaps.first!, inGaps.last!)
        XCTAssertGreaterThan(outGaps.first!, outGaps.last!)
        XCTAssertEqual(TwoDTimingChart.patternName(forGaps: [2, 4, 8]), "Slow in")
        // Slow out is the reverse: close drawings at the end (gaps shrink).
        XCTAssertEqual(TwoDTimingChart.patternName(forGaps: [8, 4, 2]), "Slow out")
        XCTAssertEqual(TwoDTimingChart.patternName(forGaps: outGaps), "Slow out")
        XCTAssertEqual(TwoDTimingChart.patternName(forGaps: inGaps), "Slow in")
        XCTAssertEqual(TwoDTimingChart.patternName(forGaps: [2, 8, 4]), "Custom spacing")
        XCTAssertEqual(TwoDTimingChart.patternName(forGaps: [4, 4, 4]), "Even spacing")
        XCTAssertNil(TwoDTimingChart.patternName(forGaps: [4]))
        XCTAssertNil(TwoDTimingChart.spacingText(frames: [4]))
    }

    // MARK: Staging guides

    func testStagingGuideGeometry() {
        let thirds = StagingGuides.lines(width: 1920, height: 1080, options: .thirds)
        XCTAssertEqual(thirds.count, 4)
        XCTAssertTrue(thirds.contains { $0.start.x == 640 && $0.end.x == 640 })
        XCTAssertTrue(thirds.contains { $0.start.y == 360 && $0.end.y == 360 })

        let all = StagingGuides.lines(width: 1920, height: 1080, options: .all)
        XCTAssertEqual(all.count, 14) // 4 thirds + 2 centre + 4 action + 4 title
        let action = all.first { $0.kind == .actionSafe }!
        XCTAssertEqual(action.start.x, 96, accuracy: 0.01) // 1920 * 0.05
        XCTAssertEqual(action.start.y, 54, accuracy: 0.01) // 1080 * 0.05
        let title = all.first { $0.kind == .titleSafe }!
        XCTAssertEqual(title.start.x, 192, accuracy: 0.01) // 1920 * 0.10
        XCTAssertTrue(StagingGuides.lines(width: 1920, height: 1080, options: []).isEmpty)

        let safe = StagingGuides.safeRect(inset: 0.1)
        XCTAssertEqual(safe.x, 0.1, accuracy: 0.0001)
        XCTAssertEqual(safe.width, 0.8, accuracy: 0.0001)
        XCTAssertEqual(StagingGuides.safeRect(inset: 2).width, 0, accuracy: 0.0001)
    }

    // MARK: Shot checklist + Director Check

    func testShotChecklistFlagsMissingMarksAndPassesMarkedScene() {
        var document = GlassLungTemplate.newDocument()
        let id = layerID(document)
        XCTAssertTrue(document.setCel(TwoDCel(frame: 0), forLayer: id))
        XCTAssertTrue(document.setCel(TwoDCel(frame: 2), forLayer: id))

        var review = ShotChecklist.review(document)
        XCTAssertEqual(review.first { $0.id == "pose-marks" }?.status, .todo)
        XCTAssertTrue(review.contains { $0.status == .look && $0.id == "staging" })
        XCTAssertFalse(ShotChecklist.items.isEmpty)

        document.setCelRole(.key, forLayer: id, atFrame: 0)
        document.setCelRole(.breakdown, forLayer: id, atFrame: 2)
        review = ShotChecklist.review(document)
        XCTAssertEqual(review.first { $0.id == "pose-marks" }?.status, .pass)
        XCTAssertEqual(review.first { $0.id == "finish" }?.status, .pass)
    }

    private func artCel(_ frame: Int, role: TwoDCelRole? = nil) -> TwoDCel {
        TwoDCel(
            frame: frame,
            strokes: [TwoDStroke(
                points: [TwoDPoint(10, 10), TwoDPoint(40, 40)], width: 4)],
            role: role)
    }

    func testDirectorCheckReadsPoseMarks() {
        var document = GlassLungTemplate.newDocument()
        let id = layerID(document)
        XCTAssertTrue(document.setCel(artCel(0), forLayer: id))
        XCTAssertTrue(document.setCel(artCel(8), forLayer: id))

        // Linking drawing with no key pose.
        document.setCelRole(.inbetween, forLayer: id, atFrame: 8)
        var ids = DirectorCheck.analyze(document).map(\.id)
        XCTAssertTrue(ids.contains { $0.hasPrefix("no-key-marks-") }, "\(ids)")

        // Keys far apart with no breakdown.
        document.setCelRole(.key, forLayer: id, atFrame: 0)
        document.setCelRole(.key, forLayer: id, atFrame: 8)
        ids = DirectorCheck.analyze(document).map(\.id)
        XCTAssertTrue(ids.contains { $0.hasPrefix("key-gap-no-breakdown-") }, "\(ids)")

        // A breakdown between the keys clears the note.
        XCTAssertTrue(document.setCel(artCel(4, role: .breakdown), forLayer: id))
        ids = DirectorCheck.analyze(document).map(\.id)
        XCTAssertFalse(ids.contains { $0.hasPrefix("key-gap-no-breakdown-") }, "\(ids)")
    }
}
