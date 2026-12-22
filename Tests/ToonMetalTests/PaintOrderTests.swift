import CoreGraphics
import Foundation
import XCTest
@testable import ToonCore
@testable import ToonMetal

/// Later shapes cover the outlines of earlier ones, and bucket paint
/// reaches under the soft edge of the outline.
final class PaintOrderTests: XCTestCase {
    private let white = Vec4(1, 1, 1, 1)

    private func document(_ shapes: [TwoDShapeSpec]) throws -> TwoDAnimationDocument {
        var document = TwoDAnimationDocument(name: "Order", width: 100, height: 100)
        document.layers = [TwoDLayer(name: "Art", kind: .drawing)]
        document.backgroundColor = white
        document.look = .none
        _ = try document.drawShapes(
            shapes, onLayer: try layer(document), atFrame: document.startFrame, mode: .replaceCel)
        return document
    }

    private func layer(_ document: TwoDAnimationDocument) throws -> UUID {
        try XCTUnwrap(document.layers.last).id
    }

    private func box(
        _ x: Float, _ size: Float, fill: String?, underLines: Bool? = nil
    ) -> TwoDShapeSpec {
        var shape = TwoDShapeSpec(
            type: "rectangle", x: x, y: 20, width: size, height: size,
            color: underLines == true ? nil : .hex("#000000"),
            fill: fill.map { .hex($0) }, lineWidth: 6)
        shape.underLines = underLines
        return shape
    }

    /// The rendered picture, row 0 at the top.
    private func render(_ document: TwoDAnimationDocument, scale: Int = 1) throws -> TwoDRGBABuffer {
        var cache: [String: CGImage] = [:]
        let image = try XCTUnwrap(TwoDLookMedia.renderFrame(
            document: document, frame: document.startFrame,
            width: 100 * scale, height: 100 * scale,
            documentDirectory: nil, imageCache: &cache))
        return try XCTUnwrap(TwoDLookMedia.topDownBuffer(from: image))
    }

    func testLaterShapeCoversEarlierOutline() throws {
        // The red box's right side runs through the middle of the blue box.
        let document = try document([box(10, 40, fill: "#FF0000"), box(30, 50, fill: "#0000FF")])
        let rendered = try XCTUnwrap(try render(document).pixel(x: 50, y: 40))
        XCTAssertTrue(rendered.2 > 200 && rendered.0 < 60, "rendered \(rendered)")
        let cel = try XCTUnwrap(document.layers.last?.cels.first)
        let core = try XCTUnwrap(
            cel.rasterBuffer(stageWidth: 100, stageHeight: 100).pixel(x: 50, y: 40))
        XCTAssertTrue(core.2 > 200 && core.0 < 60, "core \(core)")
        XCTAssertEqual(cel.colorAt(TwoDPoint(50, 40)), Vec4(0, 0, 1, 1))
    }

    func testDrawingMoreKeepsTheOrder() throws {
        var document = try document([box(10, 40, fill: "#FF0000")])
        _ = try document.drawShapes(
            [box(30, 50, fill: "#0000FF")], onLayer: try layer(document), atFrame: document.startFrame)
        let pixel = try XCTUnwrap(try render(document).pixel(x: 50, y: 40))
        XCTAssertTrue(pixel.2 > 200 && pixel.0 < 60, "\(pixel)")
    }

    func testUnderLinesColorsInLineArt() throws {
        let document = try document(
            [box(20, 50, fill: nil), box(20, 50, fill: "#00FF00", underLines: true)])
        let line = try XCTUnwrap(try render(document).pixel(x: 21, y: 45))
        XCTAssertTrue(line.0 < 40 && line.1 < 40, "\(line)")
    }

    func testOlderFilesKeepTheirLook() throws {
        var cel = try XCTUnwrap(document(
            [box(10, 40, fill: "#FF0000"), box(30, 50, fill: "#0000FF")]).layers.last?.cels.first)
        XCTAssertEqual(cel.paintGroups.count, 2)
        let saved = try JSONDecoder().decode(TwoDCel.self, from: JSONEncoder().encode(cel))
        XCTAssertEqual(saved, cel)
        // Files from before paint steps have none: fills, then lines.
        for index in cel.fills.indices { cel.fills[index].paintGroup = nil }
        for index in cel.strokes.indices { cel.strokes[index].paintGroup = nil }
        let text = String(decoding: try JSONEncoder().encode(cel), as: UTF8.self)
        XCTAssertFalse(text.contains("paintGroup"))
        XCTAssertEqual(cel.paintGroups.count, 1)
    }

    func testBucketLeavesNoLightLine() throws {
        for (width, shape) in [(Float(6), "circle"), (3, "circle"), (4, "triangle")] {
            var spec = TwoDShapeSpec(type: "circle", center: [50, 50], radius: 33.3,
                                     color: .hex("#000000"), lineWidth: width)
            if shape == "triangle" {
                spec = TwoDShapeSpec(type: "polygon", points: [[50, 8], [66, 90], [31, 88]],
                                     color: .hex("#000000"), lineWidth: width)
            }
            var document = try document([spec])
            let id = try layer(document)
            let buffer = try XCTUnwrap(TwoDLookMedia.renderCelBuffer(
                document: document, layerID: id, frame: document.startFrame, scale: 1,
                documentDirectory: nil))
            let region = try XCTUnwrap(TwoDFloodFill.region(
                in: buffer, seedX: 50, seedY: 55, tolerance: 40, gapClose: 4))
            let fill = try XCTUnwrap(TwoDMaskFill.fromMask(
                region, width: 100, height: 100, originX: 0, originY: 0, scale: 1,
                color: Vec4(0, 0, 0, 1)))
            XCTAssertTrue(document.addMaskFill(
                fill, onLayer: id, atFrame: document.startFrame, seed: TwoDPoint(50, 55)))
            // Black paint in a black outline: the inside must be all black.
            let picture = try render(document, scale: 2)
            let outline = try XCTUnwrap(document.layers.last?.cels.first?.strokes.first).points
            var light = 0
            for y in 0..<200 {
                for x in 0..<200 where TwoDGeometry.pointInPolygon(
                    TwoDPoint((Float(x) + 0.5) / 2, (Float(y) + 0.5) / 2), outline) {
                    if let pixel = picture.pixel(x: x, y: y), pixel.0 > 40 { light += 1 }
                }
            }
            XCTAssertEqual(light, 0, "\(shape) with a \(width) px line")
            // And no paint past the outline.
            let corner = try XCTUnwrap(picture.pixel(x: 20, y: 20))
            XCTAssertGreaterThan(corner.0, 240)
        }
    }

    func testBucketStaysBehindTheShapeInFront() throws {
        var document = try document([box(10, 40, fill: "#FF0000"), box(30, 50, fill: "#0000FF")])
        let id = try layer(document)
        let buffer = try XCTUnwrap(TwoDLookMedia.renderCelBuffer(
            document: document, layerID: id, frame: document.startFrame, scale: 1,
            documentDirectory: nil))
        let region = try XCTUnwrap(TwoDFloodFill.region(in: buffer, seedX: 20, seedY: 40))
        let fill = try XCTUnwrap(TwoDMaskFill.fromMask(
            region, width: 100, height: 100, originX: 0, originY: 0, scale: 1,
            color: Vec4(0, 1, 0, 1)))
        XCTAssertTrue(document.addMaskFill(
            fill, onLayer: id, atFrame: document.startFrame, seed: TwoDPoint(20, 40)))
        let picture = try render(document)
        let bucket = try XCTUnwrap(picture.pixel(x: 20, y: 40))
        XCTAssertTrue(bucket.1 > 200 && bucket.0 < 60, "\(bucket)")
        let front = try XCTUnwrap(picture.pixel(x: 60, y: 40))
        XCTAssertTrue(front.2 > 200, "\(front)")
        // The front box's own outline is still there.
        let line = try XCTUnwrap(picture.pixel(x: 30, y: 40))
        XCTAssertTrue(line.0 < 40 && line.1 < 40 && line.2 < 40, "\(line)")
    }
}
