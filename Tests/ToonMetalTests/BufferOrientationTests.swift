import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import ToonCore
@testable import ToonMetal

/// Paint tools read pixels with row 0 at the top of the stage. These
/// pictures are different at the top and bottom, so a mirrored buffer fails.
final class BufferOrientationTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("orientation-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    /// 40×40 PNG: red top half, blue bottom half.
    private func writePicture() throws -> String {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 40, height: 20))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 20, width: 40, height: 20))
        let url = directory.appendingPathComponent("picture.png")
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(
            url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url.path
    }

    private func assertRedOverBlue(
        _ buffer: TwoDRGBABuffer?, _ message: String, line: UInt = #line
    ) throws {
        let buffer = try XCTUnwrap(buffer, line: line)
        let top = try XCTUnwrap(buffer.pixel(x: buffer.width / 2, y: 5))
        let bottom = try XCTUnwrap(buffer.pixel(x: buffer.width / 2, y: buffer.height - 6))
        XCTAssertTrue(top.0 > 200 && top.2 < 60, "\(message): top is \(top)", line: line)
        XCTAssertTrue(bottom.2 > 200 && bottom.0 < 60, "\(message): bottom is \(bottom)", line: line)
    }

    func testDecodedPictureStartsAtTheTop() throws {
        let path = try writePicture()
        try assertRedOverBlue(
            TwoDImageCache(performance: .standard).decodedBuffer(path: path, documentDirectory: nil),
            "decoded")
    }

    func testSculptedPictureStaysUpright() throws {
        var raster = TwoDRasterImage(
            filePath: try writePicture(), position: .zero, size: TwoDPoint(40, 40))
        var warp = TwoDRasterWarp(columns: 4, rows: 4)
        warp.displacements[12] = TwoDPoint(1, 0)
        raster.warp = warp
        let image = try XCTUnwrap(TwoDImageCache(performance: .standard)
            .warpedImage(raster, documentDirectory: nil))
        try assertRedOverBlue(TwoDLookMedia.topDownBuffer(from: image), "sculpted")
    }

    func testCelBufferMatchesStageCoordinates() throws {
        var document = TwoDAnimationDocument.celAnimationTemplate()
        document.width = 40
        document.height = 40
        let layer = try XCTUnwrap(document.layers.first)
        document.layers[0].cels[0].images = [TwoDRasterImage(
            filePath: try writePicture(), position: .zero, size: TwoDPoint(40, 40))]
        try assertRedOverBlue(TwoDLookMedia.renderCelBuffer(
            document: document, layerID: layer.id, frame: document.startFrame,
            documentDirectory: nil), "cel")
    }
}
