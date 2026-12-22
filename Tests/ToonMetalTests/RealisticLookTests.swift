#if canImport(Metal)
import CoreGraphics
import XCTest
@testable import ToonCore
@testable import ToonMetal

/// Renders a ball and checks what the realistic look, library textures and
/// surface effects do to it.
final class RealisticLookTests: XCTestCase {
    private let size = 160

    private func ball(_ material: Material) -> Scene {
        var positions: [Vec3] = [], indices: [UInt32] = []
        let across = 48, down = 32
        for j in 0...down {
            for i in 0...across {
                let t = Float(j) / Float(down) * .pi, f = Float(i) / Float(across) * 2 * .pi
                positions.append(Vec3(sin(t) * cos(f), cos(t), -sin(t) * sin(f)))
            }
        }
        for j in 0..<down {
            for i in 0..<across {
                let q = UInt32(j * (across + 1) + i), w = UInt32(across + 1)
                indices += [q, q + w, q + 1, q + 1, q + w, q + w + 1]
            }
        }
        return Scene(
            name: "Ball", materials: [material],
            meshes: [Mesh(name: "Ball", primitives: [MeshPrimitive(
                name: "Ball", positions: positions, normals: positions, indices: indices, materialIndex: 0)])],
            instances: [MeshInstance(name: "Ball", meshIndex: 0, worldMatrix: .identity)],
            camera: nil, bounds: AABB(min: Vec3(-1, -1, -1), max: Vec3(1, 1, 1)))
    }

    private func render(
        _ material: Material, style: RenderStyle = .realistic, sky: SkyStyle = SkyStyle(), time: Float = 0
    ) throws -> (Int, Int) -> [Int] {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("no Metal device") }
        let scene = ball(material)
        var camera = OrbitCamera.defaultView(for: scene.bounds)
        camera.target = .zero
        camera.azimuth = 0
        camera.elevation = 0.1
        camera.distance = 4
        camera.dofEnabled = false
        let settings = RenderSettings(mode: style, sky: sky, time: time)
        let image = try FrameExporter.renderImage(
            scene: scene, camera: camera, width: size, height: size, settings: settings)
        let side = size
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        pixels.withUnsafeMutableBytes { bytes in
            CGContext(
                data: bytes.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                .draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        return { x, y in (0..<3).map { Int(pixels[(y * side + x) * 4 + $0]) } }
    }

    private func difference(_ a: (Int, Int) -> [Int], _ b: (Int, Int) -> [Int]) -> Int {
        var total = 0
        for y in stride(from: 0, to: size, by: 4) {
            for x in stride(from: 0, to: size, by: 4) {
                total += zip(a(x, y), b(x, y)).map { abs($0 - $1) }.max()!
            }
        }
        return total / (size / 4 * size / 4)
    }

    private let grey = Material(name: "Grey", baseColor: Vec4(0.2, 0.2, 0.2, 1), roughness: 0.5)

    func testSkyIsBlueAndCanBeHidden() throws {
        let clear = try render(grey, sky: SkyStyle(cloudCoverage: 0))(80, 4)
        XCTAssertGreaterThan(clear[2], clear[0] + 20, "\(clear)")
        let hidden = try render(grey, sky: SkyStyle(isVisible: false))(80, 4)
        XCTAssertLessThan(hidden.max()!, 40)
    }

    func testCloudsAndWavesMoveWithTime() throws {
        let sky = SkyStyle(cloudCoverage: 0.6, cloudSpeed: 0.5)
        XCTAssertGreaterThan(difference(try render(grey, sky: sky), try render(grey, sky: sky, time: 20)), 0)
        var water = grey
        water.effect = .water
        let still = SkyStyle(isVisible: false)
        XCTAssertGreaterThan(difference(try render(water, sky: still), try render(water, sky: still, time: 1)), 0)
        // The same moment always gives the same picture.
        XCTAssertEqual(difference(try render(water, sky: sky, time: 1), try render(water, sky: sky, time: 1)), 0)
    }

    func testSnowSettlesOnTopInEveryStyle() throws {
        var snowy = grey
        snowy.effect = .snow
        for style in RenderStyle.allCases {
            let plain = try render(grey, style: style), covered = try render(snowy, style: style)
            XCTAssertGreaterThan(covered(80, 34)[1], plain(80, 34)[1] + 30, "\(style)")
            for c in 0..<3 {
                // Bright snow glows a little over the whole ball in the film look.
                XCTAssertEqual(covered(80, 112)[c], plain(80, 112)[c], accuracy: style == .film ? 6 : 3, "\(style)")
            }
        }
    }

    func testNoSnowAtAmountZero() throws {
        var snowy = grey
        snowy.effect = .snow
        snowy.effectAmount = 0
        for style in RenderStyle.allCases {
            XCTAssertLessThanOrEqual(difference(try render(grey, style: style), try render(snowy, style: style)), 1)
        }
    }

    func testUnusedPicturesAreDropped() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let cache = try SurfaceTextureCache(device: device, budget: 12_000_000)
        let library = TextureLibrary.shared
        for texture in library.textures.prefix(6) {
            cache.beginFrame()
            let picture = try XCTUnwrap(library.surfaceMaps(texture.id)?.baseColor)
            XCTAssertNotNil(cache.texture(for: picture, isColor: true))
        }
        cache.beginFrame()
        XCTAssertLessThanOrEqual(cache.bytes, 12_000_000)
        XCTAssertGreaterThan(cache.bytes, 0)
    }

    func testLibraryTextureShowsWithoutUVs() throws {
        var bricks = grey
        bricks.apply(try XCTUnwrap(TextureLibrary.shared.texture(named: "cobblestone")))
        for style in RenderStyle.allCases {
            XCTAssertGreaterThan(difference(try render(grey, style: style), try render(bricks, style: style)), 5, "\(style)")
        }
    }

    func testMetalReflectsInItsOwnColor() throws {
        var gold = Material(name: "Gold", baseColor: Vec4(1, 0.7, 0.2, 1), roughness: 0.3)
        let paint = try render(gold)(60, 100)
        gold.metallic = 1
        XCTAssertNotEqual(paint, try render(gold)(60, 100))
    }
}
#endif
