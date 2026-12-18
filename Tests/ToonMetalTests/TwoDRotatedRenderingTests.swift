import CoreGraphics
import Foundation
import XCTest
import ToonCore
@testable import ToonMetal

/// Rotated camera/layer rendering: mask fills and FX shapes must keep
/// their true rotated shape, not fall back to axis-aligned boxes.
final class TwoDRotatedRenderingTests: XCTestCase {

    private func pixel(_ image: CGImage, x: Int, y: Int) -> (r: UInt8, g: UInt8, b: UInt8) {
        let data = image.dataProvider?.data as? Data ?? Data()
        let offset = y * image.bytesPerRow + x * 4
        guard offset + 3 < data.count else { return (0, 0, 0) }
        return (data[offset], data[offset + 1], data[offset + 2])
    }

    private func makeContext(width: Int, height: Int) throws -> CGContext {
        try XCTUnwrap(CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    }

    func testRotatedMaskFillIsNotDrawnAsBoundingBox() throws {
        var document = TwoDAnimationDocument(
            name: "Rotated Mask", width: 100, height: 100, endFrame: 0,
            backgroundColor: Vec4(1, 1, 1, 1))
        document.look = .none
        document.cameraKeyframes = [
            TwoDCameraKeyframe(
                frame: 0, center: TwoDPoint(50, 50),
                zoom: 1, rotationDegrees: 45)
        ]
        // Horizontal bar 40x12 centered at (50, 50).
        let mask = TwoDMaskFill(
            x: 30, y: 44, scale: 1, color: Vec4(1, 0, 0, 1),
            runs: (0..<12).flatMap { [$0, 0, 40] })
        let layer = TwoDLayer(
            name: "Cels", kind: .drawing,
            cels: [TwoDCel(frame: 0, maskFills: [mask])])
        document.layers = [layer]

        var cache: [String: CGImage] = [:]
        let image = try XCTUnwrap(TwoDLookMedia.renderFrame(
            document: document, frame: 0, width: 100, height: 100,
            documentDirectory: nil, imageCache: &cache))

        let center = pixel(image, x: 50, y: 50)
        XCTAssertGreaterThan(center.r, 200)
        XCTAssertLessThan(center.g, 60)
        XCTAssertLessThan(center.b, 60)

        // Inside the old axis-aligned bounding box, outside the true
        // rotated bar: must stay background white.
        let corner = pixel(image, x: 33, y: 42)
        XCTAssertGreaterThan(corner.r, 240)
        XCTAssertGreaterThan(corner.g, 240)
        XCTAssertGreaterThan(corner.b, 240)
    }

    func testRotatedFXRectKeepsQuadShape() throws {
        let context = try makeContext(width: 100, height: 100)
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
        let angle = CGFloat.pi / 4
        func map(_ point: TwoDPoint) -> CGPoint {
            let dx = CGFloat(point.x - 50)
            let dy = CGFloat(point.y - 50)
            return CGPoint(
                x: 50 + dx * cos(angle) - dy * sin(angle),
                y: 50 + dx * sin(angle) + dy * cos(angle))
        }
        let primitive = TwoDFXPrimitive(
            shape: .rect(x: 25, y: 45, width: 50, height: 10),
            color: Vec4(0, 0, 0, 1), alpha: 1)
        TwoDLookMedia.drawFXPrimitive(
            primitive, map: map, unit: 1, opacity: 1,
            color: Vec4(0, 0, 0, 1), context: context)
        let image = try XCTUnwrap(context.makeImage())

        let center = pixel(image, x: 50, y: 50)
        XCTAssertLessThan(center.r, 40)
        // Points inside the old bounding box, outside the rotated bar.
        for (x, y) in [(37, 30), (63, 70)] {
            let p = pixel(image, x: x, y: y)
            XCTAssertGreaterThan(p.r, 240, "pixel (\(x),\(y)) should stay white")
        }
        // Some diagonal points along the rotated long axis are filled.
        let diagonal = [(60, 60), (40, 40), (60, 40), (40, 60)]
            .map { pixel(image, x: $0.0, y: $0.1) }
            .filter { $0.r < 80 }
        XCTAssertGreaterThanOrEqual(diagonal.count, 2)
    }

    func testRotatedFXEllipseKeepsEllipseShape() throws {
        let context = try makeContext(width: 100, height: 100)
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
        let angle = CGFloat.pi / 4
        func map(_ point: TwoDPoint) -> CGPoint {
            let dx = CGFloat(point.x - 50)
            let dy = CGFloat(point.y - 50)
            return CGPoint(
                x: 50 + dx * cos(angle) - dy * sin(angle),
                y: 50 + dx * sin(angle) + dy * cos(angle))
        }
        let primitive = TwoDFXPrimitive(
            shape: .ellipse(
                center: TwoDPoint(50, 50), radiusX: 30, radiusY: 10),
            color: Vec4(0, 0, 0, 1), alpha: 1)
        TwoDLookMedia.drawFXPrimitive(
            primitive, map: map, unit: 1, opacity: 1,
            color: Vec4(0, 0, 0, 1), context: context)
        let image = try XCTUnwrap(context.makeImage())

        let center = pixel(image, x: 50, y: 50)
        XCTAssertLessThan(center.r, 40)
        // Points inside the old axis-aligned bounding box, outside the
        // rotated ellipse: all must stay white.
        for (dx, dy) in [(13, 27), (13, -27), (-13, 27), (-13, -27),
                         (27, 13), (27, -13), (-27, 13), (-27, -13)] {
            let p = pixel(image, x: 50 + dx, y: 50 + dy)
            XCTAssertGreaterThan(
                p.r, 240,
                "pixel (\(50 + dx),\(50 + dy)) outside the rotated ellipse must stay white")
        }
    }
}
