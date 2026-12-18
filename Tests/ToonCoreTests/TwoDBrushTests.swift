import XCTest
@testable import ToonCore

final class TwoDBrushTests: XCTestCase {
    private func stroke(
        kind: TwoDBrushKind, size: Float = 20, density: Float = 1,
        points: [TwoDPoint] = [TwoDPoint(0, 0), TwoDPoint(200, 0)],
        pressures: [Float] = []
    ) -> TwoDStroke {
        TwoDStroke(
            points: points, color: Vec4(0, 0, 0, 1), pressures: pressures,
            brush: TwoDBrushSettings(
                kind: kind, size: size, density: density,
                hardness: 0.8, spacing: 0.1, seed: 7))
    }

    /// Uses the brush kind's own defaults (hardness, taper, texture...).
    private func defaultStroke(
        kind: TwoDBrushKind, size: Float? = nil, points: [TwoDPoint]? = nil,
        pressures: [Float] = [], configure: ((inout TwoDBrushSettings) -> Void)? = nil
    ) -> TwoDStroke {
        var settings = kind.defaultSettings
        if let size { settings.size = size }
        settings.seed = 7
        configure?(&settings)
        return TwoDStroke(
            points: points ?? [TwoDPoint(0, 0), TwoDPoint(200, 0)],
            color: Vec4(0, 0, 0, 1), pressures: pressures, brush: settings)
    }

    func testDabSpacingFollowsSizeAndSpacing() {
        // 200px path, size 20, spacing 0.1 -> step 2px -> ~101 samples.
        let dabs = stroke(kind: .ink).brushDabs()
        XCTAssertGreaterThan(dabs.count, 90)
        XCTAssertLessThan(dabs.count, 115)
        // Bigger brush, wider steps, fewer dabs.
        let big = stroke(kind: .ink, size: 60).brushDabs()
        XCTAssertLessThan(big.count, dabs.count)
    }

    func testPressureShrinksRadiusAndAlpha() {
        let light = stroke(
            kind: .ink, pressures: [0.1, 0.1]).brushDabs()
        let heavy = stroke(
            kind: .ink, pressures: [1, 1]).brushDabs()
        XCTAssertLessThan(light[10].radius, heavy[10].radius * 0.6)
        XCTAssertLessThan(light[10].alpha, heavy[10].alpha)
        XCTAssertEqual(heavy[10].radius, 10, accuracy: 0.01)
    }

    func testDensityControlsAlpha() {
        let faint = stroke(kind: .paint, density: 0.2).brushDabs()
        let dense = stroke(kind: .paint, density: 1).brushDabs()
        XCTAssertEqual(faint.count, dense.count)
        XCTAssertLessThan(faint[0].alpha, dense[0].alpha * 0.3)
    }

    func testGreaseTextureIsDeterministicAndJittered() {
        let a = stroke(kind: .greasePencil).brushDabs()
        let b = stroke(kind: .greasePencil).brushDabs()
        XCTAssertEqual(a, b)
        // Sub-dabs jitter off the path line (y != 0) leaving tooth.
        XCTAssertTrue(a.contains { abs($0.center.y) > 0.5 })
        XCTAssertGreaterThan(a.count, stroke(kind: .ink).brushDabs().count)
        // Different seed, different grain.
        var other = stroke(kind: .greasePencil)
        other.brush?.seed = 99
        XCTAssertNotEqual(a, other.brushDabs())
    }

    func testInkTapersWithoutPressure() {
        let dabs = stroke(kind: .ink).brushDabs()
        let middle = dabs[dabs.count / 2].radius
        XCTAssertLessThan(dabs[0].radius, middle * 0.6)
        XCTAssertLessThan(dabs[dabs.count - 1].radius, middle * 0.6)
    }

    func testLegacyStrokeHasNoDabsAndStillDecodes() throws {
        let legacy = TwoDStroke(points: [TwoDPoint(1, 2)], width: 4)
        XCTAssertTrue(legacy.brushDabs().isEmpty)
        // Pre-brush JSON (no pressures/brush keys) loads.
        let json = """
        {"id":"\(UUID().uuidString)","points":[{"x":1,"y":2}],
         "color":{"x":0,"y":0,"z":0,"w":1},"width":4}
        """
        let decoded = try JSONDecoder().decode(
            TwoDStroke.self, from: Data(json.utf8))
        XCTAssertNil(decoded.brush)
        XCTAssertTrue(decoded.pressures.isEmpty)
        XCTAssertTrue(decoded.isValid)
    }

    func testBrushStrokeRoundTrips() throws {
        let original = stroke(kind: .paint, pressures: [0.3, 0.9])
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(TwoDStroke.self, from: data)
        XCTAssertEqual(decoded, original)
        XCTAssertEqual(decoded.width, 20)
    }

    func testInvalidBrushRejected() {
        var bad = stroke(kind: .ink)
        bad.brush?.density = 2
        XCTAssertFalse(bad.isValid)
        bad.brush?.density = 1
        bad.pressures = [0.5] // count mismatch
        XCTAssertFalse(bad.isValid)
    }

    func testStabilizerSmoothsAndKeepsEnds() {
        let jittery = (0...20).map {
            TwoDPoint(Float($0) * 10, $0 % 2 == 0 ? 0 : 8)
        }
        let smooth = TwoDBrushEngine.stabilized(jittery, amount: 0.8)
        XCTAssertEqual(smooth.first, jittery.first)
        XCTAssertEqual(smooth.last, jittery.last)
        let rawJump = abs(jittery[10].y - jittery[9].y)
        let smoothJump = abs(smooth[10].y - smooth[9].y)
        XCTAssertLessThan(smoothJump, rawJump * 0.5)
        XCTAssertEqual(TwoDBrushEngine.stabilized(jittery, amount: 0), jittery)
    }

    func testEraserRemovesIntersectingStrokesAndFills() {
        var cel = TwoDCel(frame: 0, strokes: [
            TwoDStroke(points: [TwoDPoint(0, 100), TwoDPoint(200, 100)], width: 4),
            TwoDStroke(points: [TwoDPoint(0, 400), TwoDPoint(200, 400)], width: 4),
        ], fills: [
            TwoDFill(points: [
                TwoDPoint(50, 50), TwoDPoint(150, 50),
                TwoDPoint(150, 150), TwoDPoint(50, 150),
            ], color: Vec4(1, 0, 0, 1)),
        ])
        let eraser = stroke(
            kind: .eraser, size: 30,
            points: [TwoDPoint(100, 80), TwoDPoint(100, 120)])
        XCTAssertTrue(eraser.isEraser)
        XCTAssertEqual(cel.eraseItems(intersecting: eraser), 2)
        XCTAssertEqual(cel.strokes.count, 1)
        XCTAssertTrue(cel.fills.isEmpty)
    }

    func testBucketRecolorsFillOrPaintsBackground() {
        var cel = TwoDCel(frame: 0, fills: [
            TwoDFill(points: [
                TwoDPoint(50, 50), TwoDPoint(150, 50),
                TwoDPoint(150, 150), TwoDPoint(50, 150),
            ], color: Vec4(1, 0, 0, 1)),
        ])
        let teal = Vec4(0, 0.5, 0.5, 1)
        XCTAssertEqual(
            cel.bucketFill(at: TwoDPoint(100, 100), color: teal,
                           stageWidth: 1920, stageHeight: 1080),
            .recoloredFill)
        XCTAssertEqual(cel.fills[0].color, teal)
        XCTAssertEqual(
            cel.bucketFill(at: TwoDPoint(900, 500), color: teal,
                           stageWidth: 1920, stageHeight: 1080),
            .paintedBackground)
        XCTAssertEqual(cel.fills.count, 2)
        XCTAssertEqual(cel.fills[0].points.count, 4) // behind, stage-sized
    }

    func testEyedropperPicksStrokeThenFillThenBackground() {
        var document = TwoDAnimationDocument.celAnimationTemplate()
        document.backgroundColor = Vec4(0.1, 0.2, 0.3, 1)
        let layerID = document.layers[1].id
        let red = Vec4(1, 0, 0, 1)
        let blue = Vec4(0, 0, 1, 1)
        document.setCel(TwoDCel(frame: 0, strokes: [
            TwoDStroke(points: [TwoDPoint(0, 100), TwoDPoint(200, 100)],
                       color: red, width: 6),
        ], fills: [
            TwoDFill(points: [
                TwoDPoint(50, 50), TwoDPoint(150, 50),
                TwoDPoint(150, 150), TwoDPoint(50, 150),
            ], color: blue),
        ]), forLayer: layerID)
        XCTAssertEqual(
            document.colorAt(TwoDPoint(100, 100), onLayer: layerID, atFrame: 0), red)
        XCTAssertEqual(
            document.colorAt(TwoDPoint(60, 60), onLayer: layerID, atFrame: 0), blue)
        XCTAssertEqual(
            document.colorAt(TwoDPoint(900, 500), onLayer: layerID, atFrame: 0),
            document.backgroundColor)
    }

    func testMCPShapeSpecStrokeWithBrushAndPressure() throws {
        let json = """
        {"type":"stroke","color":"kai-jacket",
         "points":[[100,100,0.2],[300,140,0.9],[500,120,0.4]],
         "brush":{"kind":"grease","size":18,"density":0.8,"seed":3}}
        """
        let spec = try JSONDecoder().decode(
            TwoDShapeSpec.self, from: Data(json.utf8))
        let artwork = try spec.artwork()
        XCTAssertEqual(artwork.strokes.count, 1)
        let stroke = artwork.strokes[0]
        XCTAssertEqual(stroke.brush?.kind, .greasePencil)
        XCTAssertEqual(stroke.brush?.size, 18)
        XCTAssertEqual(stroke.pressures, [0.2, 0.9, 0.4])
        XCTAssertFalse(stroke.brushDabs().isEmpty)
        // Bad kind is a clear error, not a silent ink stroke.
        let bad = """
        {"type":"stroke","points":[[0,0],[10,10]],
         "brush":{"kind":"watercolor"}}
        """
        let badSpec = try JSONDecoder().decode(
            TwoDShapeSpec.self, from: Data(bad.utf8))
        XCTAssertThrowsError(try badSpec.artwork())
    }

    func testBrushKindNames() {
        XCTAssertEqual(TwoDBrushKind.named("grease_pencil"), .greasePencil)
        XCTAssertEqual(TwoDBrushKind.named("Paint"), .paint)
        XCTAssertEqual(TwoDBrushKind.named("spray"), .airbrush)
        XCTAssertEqual(TwoDBrushKind.named("gpen"), .gPen)
        XCTAssertEqual(TwoDBrushKind.named("G-Pen"), .gPen)
        XCTAssertEqual(TwoDBrushKind.named("brush_pen"), .brushPen)
        XCTAssertEqual(TwoDBrushKind.named("soft_pencil"), .softPencil)
        XCTAssertEqual(TwoDBrushKind.named("medium_pencil"), .mediumPencil)
        XCTAssertEqual(TwoDBrushKind.named("rough_pencil"), .roughPencil)
        XCTAssertEqual(TwoDBrushKind.named("marker"), .flatMarker)
        XCTAssertEqual(TwoDBrushKind.named("screentone_dots"), .screentoneDots)
        XCTAssertEqual(TwoDBrushKind.named("halftone_lines"), .screentoneLines)
        XCTAssertEqual(TwoDBrushKind.named("eraser_soft"), .softEraser)
        XCTAssertEqual(TwoDBrushKind.named("eraser_hard"), .hardEraser)
        XCTAssertNil(TwoDBrushKind.named("watercolor"))
    }

    func testAnimeBrushDefaultsAreValidAndUnique() {
        let kinds = TwoDBrushKind.allCases
        XCTAssertGreaterThanOrEqual(kinds.count, 15)
        XCTAssertEqual(Set(kinds.map(\.rawValue)).count, kinds.count)
        XCTAssertEqual(Set(kinds.map(\.displayName)).count, kinds.count)
        for kind in kinds {
            let settings = kind.defaultSettings
            XCTAssertTrue(settings.isValid, "\(kind) default settings valid")
            XCTAssertEqual(settings.kind, kind)
        }
        XCTAssertTrue(TwoDBrushKind.softEraser.isEraser)
        XCTAssertTrue(TwoDBrushKind.hardEraser.isEraser)
        XCTAssertTrue(TwoDBrushKind.eraser.isEraser)
        XCTAssertFalse(TwoDBrushKind.gPen.isEraser)
    }

    func testGPenIsCrispAndTapersWithPressure() {
        let gpen = TwoDBrushKind.gPen.defaultSettings
        XCTAssertEqual(gpen.hardness, 1)
        let mouse = defaultStroke(kind: .gPen, size: 16).brushDabs()
        let middle = mouse[mouse.count / 2].radius
        XCTAssertLessThan(mouse[0].radius, middle * 0.5)
        XCTAssertLessThan(mouse[mouse.count - 1].radius, middle * 0.5)
        XCTAssertTrue(mouse.allSatisfy { $0.hardness == 1 })
        let light = defaultStroke(kind: .gPen, size: 16, pressures: [0.1, 0.1]).brushDabs()
        let heavy = defaultStroke(kind: .gPen, size: 16, pressures: [1, 1]).brushDabs()
        XCTAssertLessThan(light[8].radius, heavy[8].radius * 0.5)
    }

    func testFlatMarkerIsSolidAndIgnoresPressure() {
        let light = defaultStroke(kind: .flatMarker, size: 24, pressures: [0.1, 0.1]).brushDabs()
        let heavy = defaultStroke(kind: .flatMarker, size: 24, pressures: [1, 1]).brushDabs()
        XCTAssertEqual(light[5].radius, heavy[5].radius, accuracy: 0.001)
        XCTAssertEqual(light[0].radius, 12, accuracy: 0.001)
        XCTAssertEqual(light[light.count / 2].alpha, heavy[heavy.count / 2].alpha, accuracy: 0.001)
        XCTAssertGreaterThan(light[light.count / 2].alpha, 0.8)
        XCTAssertEqual(light[light.count / 2].hardness, 1)
    }

    func testPencilsUseDeterministicPaperGrain() {
        for kind in [TwoDBrushKind.softPencil, .mediumPencil, .roughPencil] {
            let a = defaultStroke(kind: kind, size: 18).brushDabs()
            let b = defaultStroke(kind: kind, size: 18).brushDabs()
            XCTAssertFalse(a.isEmpty, "\(kind) produces dabs")
            XCTAssertEqual(a, b, "\(kind) is deterministic")
            // Sub-dabs scatter off the line and vary alpha (paper tooth).
            XCTAssertTrue(a.contains { abs($0.center.y) > 0.5 })
            let alphas = Set(a.map { Int(($0.alpha * 1000).rounded()) })
            XCTAssertGreaterThan(alphas.count, 5, "\(kind) varies alpha with grain")
        }
        let rough = defaultStroke(kind: .roughPencil, size: 18).brushDabs()
        let soft = defaultStroke(kind: .softPencil, size: 18).brushDabs()
        let meanOffset = { (dabs: [TwoDBrushDab]) in
            dabs.map { abs($0.center.y) }.reduce(0, +) / Float(max(dabs.count, 1))
        }
        XCTAssertGreaterThan(meanOffset(rough), meanOffset(soft))
    }

    func testBrushPenHasBleedHalo() {
        let dabs = defaultStroke(kind: .brushPen, size: 22).brushDabs()
        let core = dabs.enumerated().filter { $0.offset % 4 == 0 }
        let halo = dabs.enumerated().filter { $0.offset % 4 != 0 }
        XCTAssertFalse(core.isEmpty)
        XCTAssertFalse(halo.isEmpty)
        // Halo dabs sit off the path and are fainter than the core.
        XCTAssertTrue(halo.contains { abs($0.element.center.y) > 1 })
        XCTAssertLessThan(halo[0].element.alpha, core[0].element.alpha * 0.5)
        XCTAssertGreaterThanOrEqual(dabs.count, 40)
    }

    func testScreentoneDotsAndLinesBuildDabGrids() {
        let dots = defaultStroke(kind: .screentoneDots, size: 26).brushDabs()
        let lines = defaultStroke(kind: .screentoneLines, size: 26).brushDabs()
        XCTAssertGreaterThan(dots.count, 50)
        XCTAssertGreaterThan(lines.count, 50)
        XCTAssertEqual(dots, defaultStroke(kind: .screentoneDots, size: 26).brushDabs())
        XCTAssertEqual(lines, defaultStroke(kind: .screentoneLines, size: 26).brushDabs())
        // Dots spread across the stroke width, not just on the centerline.
        XCTAssertTrue(dots.contains { abs($0.center.y) > 2 })
        XCTAssertTrue(lines.contains { abs($0.center.y) > 2 })
        XCTAssertTrue(dots.allSatisfy { $0.hardness == 1 })
        // A wider screentone brush spreads dots further across the width.
        let wider = defaultStroke(kind: .screentoneDots, size: 52).brushDabs()
        let widestLane = { (list: [TwoDBrushDab]) in
            list.map { abs($0.center.y) }.max() ?? 0
        }
        XCTAssertGreaterThan(widestLane(wider), widestLane(dots))
    }

    func testOpacityAndTaperAndTextureSettings() {
        let full = defaultStroke(kind: .gPen)
        let faint = defaultStroke(kind: .gPen) { $0.opacity = 0.25 }
        let a = full.brushDabs()
        let b = faint.brushDabs()
        XCTAssertEqual(a.count, b.count)
        XCTAssertLessThan(b[a.count / 2].alpha, a[a.count / 2].alpha * 0.4)
        // Taper 0 keeps the ends full width on a mouse stroke.
        let square = defaultStroke(kind: .gPen, size: 16) { $0.taper = 0 }
        let squareDabs = square.brushDabs()
        XCTAssertEqual(squareDabs[0].radius, squareDabs[squareDabs.count / 2].radius, accuracy: 0.01)
        // Higher texture scatters rougher pencils more.
        let smooth = defaultStroke(kind: .roughPencil, size: 18) { $0.texture = 0.05 }
        let tough = defaultStroke(kind: .roughPencil, size: 18) { $0.texture = 1 }
        let spread = { (dabs: [TwoDBrushDab]) in
            dabs.map { abs($0.center.y) }.reduce(0, +) / Float(max(dabs.count, 1))
        }
        XCTAssertGreaterThan(spread(tough.brushDabs()), spread(smooth.brushDabs()))
        // New settings validate.
        var bad = full
        bad.brush?.opacity = 2
        XCTAssertFalse(bad.isValid)
        bad.brush?.opacity = 1
        bad.brush?.taper = -0.1
        XCTAssertFalse(bad.isValid)
        bad.brush?.taper = 0.5
        bad.brush?.texture = 1.5
        XCTAssertFalse(bad.isValid)
    }

    func testOldBrushSettingsWithoutNewFieldsDecode() throws {
        let json = """
        {"kind":"grease","size":14,"density":0.85,"hardness":0.55,
         "spacing":0.18,"seed":7}
        """
        let settings = try JSONDecoder().decode(
            TwoDBrushSettings.self, from: Data(json.utf8))
        XCTAssertEqual(settings.opacity, 1)
        XCTAssertEqual(settings.taper, TwoDBrushKind.greasePencil.defaultSettings.taper,
                       accuracy: 0.001)
        XCTAssertTrue(settings.isValid)
        // Round-trip preserves the new fields.
        let encoded = try JSONEncoder().encode(settings)
        XCTAssertEqual(try JSONDecoder().decode(TwoDBrushSettings.self, from: encoded), settings)
    }

    func testPaperTextureDocumentRoundTripAndValidation() throws {
        var document = TwoDAnimationDocument(name: "Paper")
        XCTAssertEqual(document.paper, .none)
        XCTAssertFalse(document.paper.isEnabled)
        document.paper = TwoDPaperTexture(amount: 0.4, seed: 99, scale: 1.5)
        XCTAssertTrue(document.paper.isValid)
        try document.validate()
        let data = try JSONEncoder().encode(document)
        let decoded = try JSONDecoder().decode(TwoDAnimationDocument.self, from: data)
        XCTAssertEqual(decoded.paper, document.paper)
        // Grain is deterministic per point and differs across points.
        let a = TwoDBrushEngine.paperGrain(x: 12, y: 34, seed: 7)
        let b = TwoDBrushEngine.paperGrain(x: 12, y: 34, seed: 7)
        XCTAssertEqual(a, b)
        XCTAssertNotEqual(a, TwoDBrushEngine.paperGrain(x: 120, y: 340, seed: 7))
        // Invalid paper settings fail validation.
        document.paper.amount = 2
        XCTAssertThrowsError(try document.validate())
        XCTAssertFalse(TwoDPaperTexture(amount: 0.5, scale: 0).isValid)
    }

    func testMCPBrushSpecSupportsNewBrushesAndParams() throws {
        let json = """
        {"type":"stroke","points":[[10,10],[200,10]],
         "brush":{"kind":"gpen","size":9,"opacity":0.8,"taper":0.7,
                  "texture":0.2,"hardness":1,"density":1}}
        """
        let spec = try JSONDecoder().decode(TwoDShapeSpec.self, from: Data(json.utf8))
        let stroke = try spec.artwork().strokes[0]
        XCTAssertEqual(stroke.brush?.kind, .gPen)
        XCTAssertEqual(stroke.brush?.opacity, 0.8)
        XCTAssertEqual(stroke.brush?.taper, 0.7)
        XCTAssertEqual(stroke.brush?.texture, 0.2)
        XCTAssertFalse(stroke.brushDabs().isEmpty)
        let marker = try TwoDBrushSpec(kind: "flat_marker", size: 30)
            .settings(defaultSize: 4)
        XCTAssertEqual(marker.kind, .flatMarker)
        XCTAssertEqual(marker.size, 30)
    }
}
