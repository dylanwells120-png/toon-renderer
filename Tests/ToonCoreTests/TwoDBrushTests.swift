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
        XCTAssertNil(TwoDBrushKind.named("marker"))
    }
}
