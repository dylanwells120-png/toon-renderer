import Foundation
import XCTest
@testable import ToonCore

final class TwoDProAnimationTests: XCTestCase {

    // MARK: Easing

    func testEasingAmounts() {
        XCTAssertEqual(KeyInterpolation.constant.amount(at: 0.5), 0)
        XCTAssertEqual(KeyInterpolation.linear.amount(at: 0.5), 0.5, accuracy: 0.0001)
        XCTAssertEqual(KeyInterpolation.easeIn.amount(at: 0.5), 0.25, accuracy: 0.0001)
        XCTAssertEqual(KeyInterpolation.easeOut.amount(at: 0.5), 0.75, accuracy: 0.0001)
        XCTAssertEqual(KeyInterpolation.easeInOut.amount(at: 0.5), 0.5, accuracy: 0.0001)
        XCTAssertEqual(KeyInterpolation.ease.amount(at: 0.5), 0.5, accuracy: 0.0001)
        XCTAssertEqual(KeyInterpolation.easeInOut.amount(at: 0), 0)
        XCTAssertEqual(KeyInterpolation.easeInOut.amount(at: 1), 1, accuracy: 0.0001)
        // Ease-in starts slow, ease-out ends slow.
        XCTAssertLessThan(KeyInterpolation.easeIn.amount(at: 0.25), 0.25)
        XCTAssertGreaterThan(KeyInterpolation.easeOut.amount(at: 0.25), 0.25)
    }

    func testEasingNames() {
        XCTAssertEqual(KeyInterpolation.named("hold"), .constant)
        XCTAssertEqual(KeyInterpolation.named("ease-in"), .easeIn)
        XCTAssertEqual(KeyInterpolation.named("ease_out"), .easeOut)
        XCTAssertEqual(KeyInterpolation.named("easeInOut"), .easeInOut)
        XCTAssertEqual(KeyInterpolation.named("linear"), .linear)
        XCTAssertNil(KeyInterpolation.named("bounce"))
    }

    func testTransformInterpolationEasing() {
        var layer = TwoDLayer(name: "Peg", kind: .cutout)
        layer.transformKeyframes = [
            TwoDTransformKeyframe(
                frame: 0, interpolation: .easeIn,
                transform: TwoDTransform(position: TwoDPoint(0, 0))),
            TwoDTransformKeyframe(
                frame: 10, interpolation: .constant,
                transform: TwoDTransform(position: TwoDPoint(100, 0))),
        ]
        // Halfway in time, ease-in is only a quarter of the way there.
        XCTAssertEqual(layer.transform(atFrame: 5).position.x, 25, accuracy: 0.01)
        XCTAssertEqual(layer.transform(atFrame: 10).position.x, 100, accuracy: 0.01)
        layer.transformKeyframes[0].interpolation = .constant
        XCTAssertEqual(layer.transform(atFrame: 9).position.x, 0, accuracy: 0.01)
        layer.transformKeyframes[0].interpolation = .linear
        XCTAssertEqual(layer.transform(atFrame: 5).position.x, 50, accuracy: 0.01)
    }

    func testMotionPathPoints() {
        var document = TwoDAnimationDocument(name: "Path")
        var layer = TwoDLayer(name: "Peg", kind: .cutout)
        layer.transformKeyframes = [
            TwoDTransformKeyframe(
                frame: 0, interpolation: .linear,
                transform: TwoDTransform(position: TwoDPoint(0, 0))),
            TwoDTransformKeyframe(
                frame: 10, interpolation: .linear,
                transform: TwoDTransform(position: TwoDPoint(100, 50))),
        ]
        document.layers = [layer]
        let points = layer.motionPathPoints(document: document, samplesPerSegment: 10)
        XCTAssertEqual(points.count, 11)
        XCTAssertEqual(points.first?.x ?? -1, 0, accuracy: 0.01)
        XCTAssertEqual(points.last?.x ?? -1, 100, accuracy: 0.01)
        XCTAssertEqual(points.last?.y ?? -1, 50, accuracy: 0.01)
        layer.transformKeyframes = [layer.transformKeyframes[0]]
        XCTAssertTrue(layer.motionPathPoints(document: document).isEmpty)
    }

    // MARK: Sculpt

    private func lineStroke() -> TwoDStroke {
        TwoDStroke(
            points: (0...10).map { TwoDPoint(Float($0) * 10, 50) },
            color: Vec4(0, 0, 0, 1), width: 4)
    }

    func testSculptPushFalloff() {
        var strokes = [lineStroke()]
        let moved = TwoDSculpt.apply(
            to: &strokes, center: TwoDPoint(50, 50),
            delta: TwoDPoint(0, 20), radius: 30, strength: 1, mode: .push)
        XCTAssertGreaterThan(moved, 0)
        // Center point takes the full delta; far points stay put.
        XCTAssertEqual(strokes[0].points[5].y, 70, accuracy: 0.01)
        XCTAssertEqual(strokes[0].points[0].y, 50, accuracy: 0.01)
        XCTAssertEqual(strokes[0].points[10].y, 50, accuracy: 0.01)
        // Falloff: nearer moves more than farther.
        XCTAssertGreaterThan(strokes[0].points[4].y, strokes[0].points[3].y)
    }

    func testSculptSmoothAndPinch() {
        var spiky = [TwoDStroke(
            points: [TwoDPoint(0, 0), TwoDPoint(10, 40), TwoDPoint(20, 0),
                     TwoDPoint(30, 40), TwoDPoint(40, 0)],
            color: Vec4(0, 0, 0, 1), width: 4)]
        _ = TwoDSculpt.apply(
            to: &spiky, center: TwoDPoint(20, 20), delta: .zero,
            radius: 100, strength: 1, mode: .smooth)
        XCTAssertLessThan(spiky[0].points[1].y, 40)
        XCTAssertGreaterThan(spiky[0].points[2].y, 0)

        var strokes = [lineStroke()]
        _ = TwoDSculpt.apply(
            to: &strokes, center: TwoDPoint(50, 50), delta: .zero,
            radius: 60, strength: 1, mode: .pinch)
        XCTAssertLessThan(strokes[0].points[0].x.distance(to: 50), 50)
        XCTAssertGreaterThan(strokes[0].points[10].x, 50)
        XCTAssertLessThan(strokes[0].points[10].x, 100)
    }

    func testSculptSkipsEraserAndDocumentHelper() {
        var document = TwoDAnimationDocument(name: "Sculpt", endFrame: 23)
        var layer = TwoDLayer(name: "Cels", kind: .drawing)
        layer.cels = [TwoDCel(frame: 0, strokes: [lineStroke()])]
        document.layers = [layer]
        // Sculpting a held cel keys a new cel at that frame.
        let moved = document.sculpt(
            onLayer: layer.id, atFrame: 12, center: TwoDPoint(50, 50),
            delta: TwoDPoint(0, 10), radius: 30, strength: 1, mode: .push)
        XCTAssertNotNil(moved)
        let updated = document.layers[0]
        XCTAssertEqual(updated.cels.count, 2)
        XCTAssertEqual(updated.cels[0].strokes[0].points[5].y, 50, accuracy: 0.01)
        XCTAssertEqual(updated.cels[1].strokes[0].points[5].y, 60, accuracy: 0.01)
    }

    // MARK: Flood fill

    private func boxBuffer(gap: Bool) -> TwoDRGBABuffer {
        // 40x40 transparent, black box outline 10...30.
        var buffer = TwoDRGBABuffer(width: 40, height: 40, fill: (0, 0, 0, 0))
        func set(_ x: Int, _ y: Int) {
            let i = (y * 40 + x) * 4
            buffer.pixels[i + 3] = 255
        }
        for i in 10...30 {
            set(i, 10); set(i, 30); set(10, i); set(30, i)
        }
        if gap {
            // Punch a 2px gap in the top edge.
            for x in [20, 21] {
                buffer.pixels[(10 * 40 + x) * 4 + 3] = 0
            }
        }
        return buffer
    }

    func testFloodFillEnclosed() {
        let buffer = boxBuffer(gap: false)
        let region = TwoDFloodFill.region(
            in: buffer, seedX: 20, seedY: 20, tolerance: 40, gapClose: 0)
        XCTAssertNotNil(region)
        let count = region?.filter { $0 }.count ?? 0
        // The inside plus one pixel under each side of the line, and
        // nothing past the line.
        XCTAssertEqual(count, 19 * 19 + 4 * 19)
        XCTAssertEqual(region?[9 * 40 + 20], false)
        // Outside stays unfilled.
        XCTAssertEqual(region?[0], false)
    }

    /// Rows that repeat an earlier span, with a wider row between, are
    /// their own rects (the lower half of a circle).
    func testMaskRectsKeepRepeatedSpansInPlace() {
        let fill = TwoDMaskFill(
            x: 0, y: 0, color: Vec4(1, 0, 0, 1),
            runs: [0, 2, 2, 1, 1, 4, 2, 1, 4, 3, 2, 2])
        let rects = fill.rects()
        XCTAssertEqual(rects.map(\.y), [0, 1, 3])
        XCTAssertEqual(rects.map(\.height), [1, 2, 1])
    }

    func testFloodFillGapClosing() {
        let buffer = boxBuffer(gap: true)
        // Without gap closing the fill leaks out of the box.
        let leaky = TwoDFloodFill.region(
            in: buffer, seedX: 20, seedY: 20, tolerance: 40, gapClose: 0)
        XCTAssertGreaterThan(leaky?.filter { $0 }.count ?? 0, 19 * 19 + 100)
        // With gap closing it stays inside (expanding under the lines).
        let sealed = TwoDFloodFill.region(
            in: buffer, seedX: 20, seedY: 20, tolerance: 40, gapClose: 2)
        let count = sealed?.filter { $0 }.count ?? 0
        XCTAssertGreaterThanOrEqual(count, 19 * 19)
        XCTAssertLessThan(count, 25 * 25)
        XCTAssertEqual(sealed?[0], false)
    }

    func testMaskFillRoundTripAndBackCompat() throws {
        let buffer = boxBuffer(gap: false)
        let region = try XCTUnwrap(TwoDFloodFill.region(
            in: buffer, seedX: 20, seedY: 20, tolerance: 40, gapClose: 2))
        let maskFill = try XCTUnwrap(TwoDMaskFill.fromMask(
            region, width: 40, height: 40, originX: 0, originY: 0,
            scale: 2, color: Vec4(1, 0, 0, 1)))
        XCTAssertTrue(maskFill.isValid)
        XCTAssertGreaterThan(maskFill.pixelCount, 300)
        XCTAssertFalse(maskFill.rects().isEmpty)
        // Rects are in stage space (scale 2).
        XCTAssertGreaterThan(maskFill.rects()[0].width, 10)

        var document = TwoDAnimationDocument(name: "Fill", endFrame: 11)
        var layer = TwoDLayer(name: "Cels", kind: .drawing)
        layer.cels = [TwoDCel(frame: 0, maskFills: [maskFill])]
        document.layers = [layer]
        let data = try JSONEncoder().encode(document)
        let decoded = try JSONDecoder().decode(
            TwoDAnimationDocument.self, from: data)
        XCTAssertEqual(decoded.layers[0].cels[0].maskFills, [maskFill])

        // Old documents without maskFills/patches still decode.
        let legacy = """
        {"version":1,"id":"\(UUID().uuidString)","name":"Old","width":1920,"height":1080,
         "fps":24,"startFrame":0,"endFrame":11,
         "backgroundColor":{"x":1,"y":1,"z":1,"w":1},
         "layers":[{"version":1,"id":"\(UUID().uuidString)","name":"Cels","kind":"drawing",
         "isVisible":true,"opacity":1,
         "cels":[{"version":1,"id":"\(UUID().uuidString)","frame":0,"strokes":[]}]}]}
        """
        let old = try JSONDecoder().decode(
            TwoDAnimationDocument.self, from: Data(legacy.utf8))
        XCTAssertTrue(old.layers[0].cels[0].maskFills.isEmpty)
        XCTAssertTrue(old.layers[0].cels[0].patches.isEmpty)
    }

    func testCelRasterBufferAndFill() {
        // Drawn square outline rasterizes, then flood-fills inside.
        let square = TwoDStroke(
            points: [TwoDPoint(100, 100), TwoDPoint(300, 100),
                     TwoDPoint(300, 300), TwoDPoint(100, 300),
                     TwoDPoint(100, 100)],
            color: Vec4(0, 0, 0, 1), width: 8)
        let cel = TwoDCel(frame: 0, strokes: [square])
        let buffer = cel.rasterBuffer(stageWidth: 400, stageHeight: 400, scale: 0.5)
        XCTAssertEqual(buffer.width, 200)
        let region = TwoDFloodFill.region(
            in: buffer, seedX: 100, seedY: 100, tolerance: 40, gapClose: 2)
        let count = region?.filter { $0 }.count ?? 0
        XCTAssertGreaterThan(count, 5_000)
        XCTAssertLessThan(count, 200 * 200 / 2)
    }

    // MARK: Smudge

    func testSmudgeMovesPaint() {
        var buffer = TwoDRGBABuffer(width: 60, height: 20, fill: (0, 0, 0, 0))
        // Red block on the left.
        for y in 0..<20 {
            for x in 0..<15 {
                let i = (y * 60 + x) * 4
                buffer.pixels[i] = 255
                buffer.pixels[i + 3] = 255
            }
        }
        let touched = TwoDSmudge.apply(
            to: &buffer,
            path: [TwoDPoint(7, 10), TwoDPoint(40, 10)],
            radius: 6, strength: 1)
        XCTAssertGreaterThan(touched, 0)
        // Red smeared to the right of the block.
        let smeared = buffer.pixel(x: 30, y: 10)
        XCTAssertGreaterThan(smeared?.0 ?? 0, 20)
        XCTAssertGreaterThan(smeared?.3 ?? 0, 20)
        // Far corner untouched.
        XCTAssertEqual(buffer.pixel(x: 59, y: 0)?.3, 0)
    }

    // MARK: FX

    func testFXDeterminismAndBounds() {
        for kind in TwoDFXKind.allCases {
            let settings = TwoDFXSettings(kind: kind, amount: 0.8, speed: 1)
            let a = TwoDFXGenerator.primitives(
                settings: settings, frame: 37,
                stageWidth: 1920, stageHeight: 1080)
            let b = TwoDFXGenerator.primitives(
                settings: settings, frame: 37,
                stageWidth: 1920, stageHeight: 1080)
            XCTAssertEqual(a, b, "\(kind) must be deterministic")
            XCTAssertLessThanOrEqual(a.count, TwoDFXGenerator.maximumPrimitives)
            for primitive in a {
                XCTAssertTrue((0...1).contains(primitive.alpha))
                let points: [TwoDPoint]
                switch primitive.shape {
                case .line(let from, let to, _): points = [from, to]
                case .ellipse(let center, _, _): points = [center]
                case .rect(let x, let y, let w, let h):
                    points = [TwoDPoint(x, y), TwoDPoint(x + w, y + h)]
                case .polygon(let polygon): points = polygon
                }
                for point in points {
                    XCTAssertTrue(point.x.isFinite && point.y.isFinite)
                    XCTAssertGreaterThan(point.x, -2500)
                    XCTAssertLessThan(point.x, 4500)
                    XCTAssertGreaterThan(point.y, -500)
                    XCTAssertLessThan(point.y, 1580)
                }
            }
        }
        // Rain moves between frames.
        let rain = TwoDFXSettings(kind: .rain, amount: 0.8, speed: 1)
        let f0 = TwoDFXGenerator.primitives(
            settings: rain, frame: 0, stageWidth: 1920, stageHeight: 1080)
        let f1 = TwoDFXGenerator.primitives(
            settings: rain, frame: 5, stageWidth: 1920, stageHeight: 1080)
        XCTAssertNotEqual(f0, f1)
        XCTAssertFalse(f0.isEmpty)
        // Zero amount = no primitives.
        let none = TwoDFXSettings(kind: .rain, amount: 0, speed: 1)
        XCTAssertTrue(TwoDFXGenerator.primitives(
            settings: none, frame: 0, stageWidth: 1920, stageHeight: 1080).isEmpty)
    }

    func testFXAmountKeysAndLayerValidation() throws {
        var settings = TwoDFXSettings(kind: .steam, amount: 0.2, speed: 1)
        settings.amountKeyframes = [
            TwoDFXAmountKeyframe(frame: 0, amount: 0, interpolation: .linear),
            TwoDFXAmountKeyframe(frame: 10, amount: 1, interpolation: .linear),
        ]
        XCTAssertEqual(settings.amount(atFrame: 5), 0.5, accuracy: 0.01)
        XCTAssertEqual(settings.amount(atFrame: 99), 1, accuracy: 0.01)

        var document = TwoDAnimationDocument(name: "FX", endFrame: 47)
        let id = try XCTUnwrap(document.addFXLayer(
            name: "Rain FX",
            settings: TwoDFXSettings(kind: .rain, amount: 0.7, speed: 1)))
        try document.validate()
        XCTAssertTrue(document.setFXAmountKey(
            amount: 0.1, forLayer: id, atFrame: 24))
        XCTAssertEqual(
            document.layers[0].fx?.amountKeyframes.count, 1)
        // FX layers cannot hold cels.
        document.layers[0].cels = [TwoDCel(frame: 0)]
        XCTAssertThrowsError(try document.validate())
    }

    // MARK: MCP session

    func testSessionProTools() throws {
        var session = TwoDStudioSession()
        _ = try session.execute(tool: "studio_2d_create", arguments: [
            "name": "Pro", "template": false, "end_frame": 47,
        ])
        _ = try session.execute(tool: "studio_2d_add_layer", arguments: [
            "name": "Cels", "kind": "drawing",
        ])
        _ = try session.execute(tool: "studio_2d_draw", arguments: [
            "layer": "Cels", "frame": 0, "hold": 24,
            "shapes": [[
                "type": "rectangle", "x": 200, "y": 200,
                "width": 400, "height": 300,
                "color": "ink", "line_width": 10,
            ]],
        ])
        let fill = try XCTUnwrap(session.execute(tool: "studio_2d_flood_fill", arguments: [
            "layer": "Cels", "frame": 0, "point": [400, 350],
            "color": "kai-jacket",
        ]) as? [String: Any])
        XCTAssertGreaterThan(fill["filled_pixels"] as? Int ?? 0, 1_000)

        let sculpt = try XCTUnwrap(session.execute(tool: "studio_2d_sculpt", arguments: [
            "layer": "Cels", "frame": 0, "center": [200, 200],
            "delta": [0, 30], "radius": 150, "mode": "push",
        ]) as? [String: Any])
        XCTAssertGreaterThan(sculpt["points_moved"] as? Int ?? 0, 0)

        let fx = try XCTUnwrap(session.execute(tool: "studio_2d_add_fx", arguments: [
            "kind": "rain", "amount": 0.8,
            "amount_keys": [["frame": 0, "amount": 0.2,
                             "interpolation": "ease_in"],
                            ["frame": 47, "amount": 1.0]],
        ]) as? [String: Any])
        XCTAssertEqual(fx["fx_kind"] as? String, "rain")

        _ = try session.execute(tool: "studio_2d_set_transform_key", arguments: [
            "layer": "Cels", "frame": 0, "position": [0, 0],
            "interpolation": "ease_in_out",
        ])
        _ = try session.execute(tool: "studio_2d_set_transform_key", arguments: [
            "layer": "Cels", "frame": 24, "position": [200, 0],
        ])
        let state = try XCTUnwrap(session.execute(
            tool: "studio_2d_get_state", arguments: [:]) as? [String: Any])
        let layers = try XCTUnwrap(state["layers"] as? [[String: Any]])
        let cels: [String: Any] = try XCTUnwrap(layers.first { $0["name"] as? String == "Cels" })
        XCTAssertEqual((cels["transform_keys"] as? [[String: Any]])?.count, 2)
        let rain: [String: Any] = try XCTUnwrap(layers.first { $0["kind"] as? String == "fx" })
        XCTAssertNotNil(rain["fx"])

        // build_scene with an fx layer + easing camera.
        var sceneSession = TwoDStudioSession()
        _ = try sceneSession.execute(tool: "studio_2d_build_scene", arguments: [
            "scene": [
                "name": "FX Scene", "end_frame": 47,
                "camera": [["frame": 0, "zoom": 1.0, "interpolation": "ease_in"],
                           ["frame": 47, "zoom": 1.2]],
                "layers": [
                    ["name": "BG", "cels": [["frame": 0, "hold": 48, "shapes": [
                        ["type": "rectangle", "x": 0, "y": 0, "width": 1920,
                         "height": 1080, "fill": "wall"],
                    ]]]],
                    ["name": "Rain", "kind": "fx",
                     "fx": ["kind": "rain", "amount": 0.9]],
                ],
            ],
        ])
        let sceneState = try XCTUnwrap(sceneSession.execute(
            tool: "studio_2d_get_state", arguments: [:]) as? [String: Any])
        let sceneLayers = try XCTUnwrap(sceneState["layers"] as? [[String: Any]])
        XCTAssertEqual(sceneLayers.count, 2)
        XCTAssertEqual(sceneLayers[1]["kind"] as? String, "fx")
    }
}

private extension Float {
    func distance(to other: Float) -> Float { abs(self - other) }
}
