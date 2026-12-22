#if canImport(Metal)
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import ToonCore
@testable import ToonMetal

/// Loads a small textured .glb and checks the rendered picture.
final class ModelTextureTests: XCTestCase {
    /// A 64 x 64 picture: red top left, green top right, blue bottom left,
    /// see-through bottom right.
    private func picture() throws -> Data {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        for (x, y, color) in [(0, 32, [1, 0, 0]), (32, 32, [0, 1, 0]), (0, 0, [0, 0, 1])] {
            context.setFillColor(red: CGFloat(color[0]), green: CGFloat(color[1]), blue: CGFloat(color[2]), alpha: 1)
            context.fill(CGRect(x: x, y: y, width: 32, height: 32))
        }
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(
            data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    /// A 2 x 2 square facing +Z with the picture on it.
    private func model(material: [String: Any]) throws -> Data {
        var binary = Data()
        var views: [[String: Any]] = []
        func view(_ data: Data) {
            while binary.count % 4 != 0 { binary.append(0) }
            views.append(["buffer": 0, "byteOffset": binary.count, "byteLength": data.count])
            binary.append(data)
        }
        func bytes<T>(_ values: [T]) -> Data { values.withUnsafeBufferPointer { Data(buffer: $0) } }
        view(bytes([-1, -1, 0, 1, -1, 0, 1, 1, 0, -1, 1, 0] as [Float]))
        view(bytes([0, 1, 1, 1, 1, 0, 0, 0] as [Float]))
        view(bytes([0, 1, 2, 0, 2, 3] as [UInt16]))
        view(try picture())
        while binary.count % 4 != 0 { binary.append(0) }
        let json: [String: Any] = [
            "asset": ["version": "2.0"], "scene": 0, "scenes": [["nodes": [0]]],
            "nodes": [["mesh": 0]],
            "meshes": [["primitives": [[
                "attributes": ["POSITION": 0, "TEXCOORD_0": 1], "indices": 2, "material": 0]]]],
            "accessors": [
                ["bufferView": 0, "componentType": 5126, "count": 4, "type": "VEC3"],
                ["bufferView": 1, "componentType": 5126, "count": 4, "type": "VEC2"],
                ["bufferView": 2, "componentType": 5123, "count": 6, "type": "SCALAR"]],
            "bufferViews": views, "buffers": [["byteLength": binary.count]],
            "images": [["bufferView": 3, "mimeType": "image/png"]],
            "textures": [["source": 0]], "materials": [material],
        ]
        var jsonData = try JSONSerialization.data(withJSONObject: json)
        while jsonData.count % 4 != 0 { jsonData.append(0x20) }
        func word(_ value: Int) -> Data { bytes([UInt32(value).littleEndian]) }
        return Data("glTF".utf8) + word(2) + word(28 + jsonData.count + binary.count)
            + word(jsonData.count) + word(0x4E4F_534A) + jsonData
            + word(binary.count) + word(0x004E_4942) + binary
    }

    private func render(_ scene: Scene, style: RenderStyle) throws -> (Int, Int) -> [Int] {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("no Metal device") }
        var settings = RenderSettings()
        settings.mode = style
        var camera = OrbitCamera.defaultView(for: scene.bounds)
        camera.target = .zero
        camera.azimuth = 0
        camera.elevation = 0
        let image = try FrameExporter.renderImage(
            scene: scene, camera: camera, width: 200, height: 200, settings: settings)
        var pixels = [UInt8](repeating: 0, count: 200 * 200 * 4)
        pixels.withUnsafeMutableBytes { bytes in
            CGContext(
                data: bytes.baseAddress, width: 200, height: 200, bitsPerComponent: 8, bytesPerRow: 800,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                .draw(image, in: CGRect(x: 0, y: 0, width: 200, height: 200))
        }
        return { x, y in (0..<3).map { Int(pixels[(y * 200 + x) * 4 + $0]) } }
    }

    private let cutout: [String: Any] = [
        "alphaMode": "MASK",
        "pbrMetallicRoughness": ["baseColorTexture": ["index": 0]],
    ]

    func testPictureIsUprightInBothStyles() throws {
        let scene = try GLBLoader.parse(try model(material: cutout))
        for style in [RenderStyle.toon, .clay] {
            let pixel = try render(scene, style: style)
            let topLeft = pixel(80, 80), topRight = pixel(120, 80), bottomLeft = pixel(80, 120)
            XCTAssertGreaterThan(topLeft[0], max(topLeft[1], topLeft[2]) + 60, "\(style) \(topLeft)")
            XCTAssertGreaterThan(topRight[1], max(topRight[0], topRight[2]) + 60, "\(style) \(topRight)")
            XCTAssertGreaterThan(bottomLeft[2], max(bottomLeft[0], bottomLeft[1]) + 60, "\(style) \(bottomLeft)")
            // The see-through corner shows the backdrop.
            let hole = pixel(120, 120), backdrop = pixel(2, 2)
            for c in 0..<3 { XCTAssertEqual(hole[c], backdrop[c], accuracy: 2, "\(style) \(hole)") }
        }
    }

    func testTextureTransformMovesThePicture() throws {
        let scene = try GLBLoader.parse(try model(material: [
            "pbrMetallicRoughness": ["baseColorTexture": [
                "index": 0, "extensions": ["KHR_texture_transform": ["offset": [0.5, 0]]]]],
        ]))
        let left = try render(scene, style: .toon)(80, 80)
        XCTAssertGreaterThan(left[1], left[0] + 60)
    }

    func testBrokenPictureStillLoads() throws {
        var scene = try GLBLoader.parse(try model(material: cutout))
        scene.meshes[0].primitives[0].maps?.baseColor = EncodedImage(name: "bad", data: Data([1, 2, 3]))
        let pixel = try render(scene, style: .toon)(80, 80)
        XCTAssertGreaterThan(pixel.min()!, 80)
    }

    func testNormalPictureTiltsTheLight() throws {
        let flat = try GLBLoader.parse(try model(material: [:]))
        let bumpy = try GLBLoader.parse(try model(material: ["normalTexture": ["index": 0]]))
        XCTAssertNotNil(bumpy.meshes[0].primitives[0].maps?.normal)
        let a = try render(flat, style: .clay)(80, 80), b = try render(bumpy, style: .clay)(80, 80)
        XCTAssertGreaterThan(zip(a, b).map { abs($0 - $1) }.max()!, 8)
    }
}
#endif
