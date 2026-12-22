import CoreGraphics
import Foundation
import Metal
import XCTest
import ToonCore
@testable import ToonMetal

/// Shader stacks running on real 3D frames.
final class SceneShaderRenderingTests: XCTestCase {
    private let width = 200
    private let height = 120

    override func setUpWithError() throws {
        try XCTSkipIf(MTLCreateSystemDefaultDevice() == nil, "Metal is not available")
    }

    private func sampleScene() throws -> Scene {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try GLBLoader.load(contentsOf: root.appendingPathComponent("samples/toon_sample.glb"))
    }

    /// One horizontal square per height, all black, so color has no edges.
    private func blackPlanes(_ heights: [(y: Float, halfSize: Float)]) -> Scene {
        let meshes = heights.map { plane in
            let s = plane.halfSize
            return Mesh(name: "Plane", primitives: [MeshPrimitive(
                name: "Plane",
                positions: [
                    Vec3(-s, plane.y, -s), Vec3(-s, plane.y, s),
                    Vec3(s, plane.y, s), Vec3(s, plane.y, -s),
                ],
                normals: Array(repeating: Vec3(0, 1, 0), count: 4),
                indices: [0, 1, 2, 0, 2, 3], materialIndex: 0)])
        }
        return Scene(
            name: "Planes",
            materials: [Material(name: "Black", baseColor: Vec4(0, 0, 0, 1))],
            meshes: meshes,
            instances: meshes.indices.map {
                MeshInstance(name: "Plane \($0)", meshIndex: $0, worldMatrix: .identity)
            },
            camera: nil,
            bounds: AABB(min: Vec3(-1, 0, -1), max: Vec3(1, 1, 1)),
            skeletons: [])
    }

    private func render(
        _ scene: Scene, camera: OrbitCamera? = nil, mode: RenderStyle = .toon,
        rim: Float = 0.3, shaders: [TwoDShaderEntry], frame: Int = 0
    ) throws -> [UInt8] {
        let image = try FrameSequenceExporter(scene: scene).renderImage(
            scene: scene, camera: camera ?? .defaultView(for: scene.bounds),
            width: width, height: height,
            settings: RenderSettings(
                mode: mode, toon: ToonStyle(outlineWidth: 0, rimStrength: rim),
                shaders: shaders, shaderFrame: frame))
        return [UInt8](try XCTUnwrap(image.dataProvider?.data) as Data)
    }

    func testEveryShaderChangesEveryStyle() throws {
        let scene = try sampleScene()
        for mode in RenderStyle.allCases {
            let plain = try render(scene, mode: mode, shaders: [])
            for kind in TwoDShaderKind.builtIn {
                let entry = TwoDShaderEntry(kind: kind)
                let shaded = try render(scene, mode: mode, shaders: [entry])
                XCTAssertNotEqual(shaded, plain, "\(kind) had no effect in \(mode)")
                XCTAssertEqual(shaded, try render(scene, mode: mode, shaders: [entry]))
            }
        }
    }

    func testKestrelShadersCompileAndDrawIn3D() throws {
        let scene = try sampleScene()
        for template in TwoDShaderTemplate.all {
            XCTAssertNil(TwoDShaderPipeline.problem(in: template.source, is3D: true), template.id)
            for mode in RenderStyle.allCases {
                let plain = try render(scene, mode: mode, shaders: [])
                XCTAssertNotEqual(
                    try render(scene, mode: mode, shaders: [template.makeEntry()], frame: 12), plain,
                    "\(template.id) had no effect in \(mode)")
                XCTAssertNil(TwoDShaderPipeline.lastError)
            }
        }
    }

    private func custom(_ body: String) -> TwoDShaderEntry {
        var entry = TwoDShaderEntry(
            kind: .custom, source: "float4 shade(ShaderInput in, Canvas canvas) { \(body) }")
        entry.parameters.strength = 1
        return entry
    }

    /// The shader paints a pixel green when what it was told is right.
    func testShadersKnowWhereEachPixelIs() throws {
        let camera = OrbitCamera(target: .zero, azimuth: 0.4, elevation: 0.3, distance: 5)
        let eye = camera.position()
        let check = custom("""
            if (!in.is3D || length(in.eye - float3(\(eye.x), \(eye.y), \(eye.z))) > 0.001) { return float4(1, 0, 0, 1); }
            if (!in.hit) { return float4(0, 0, 1, 1); }
            float3 place = canvas.screen(in.world);
            bool good = abs(in.world.y) < 0.02 && in.normal.y > 0.98
                && all(abs(in.world.xz) < 2.05)
                && length(place.xy - in.uv) < 0.001 && abs(place.z - in.distance) < 0.01
                && length(in.eye + in.view * in.distance - in.world) < 0.001
                && length(canvas.world(in.uv) - in.world) < 0.001
                && in.low == 0.0 && in.high == 1.0 && in.pixelSize > 0.0;
            return good ? float4(0, 1, 0, 1) : float4(1, 0, 0, 1);
            """)
        let pixels = try render(blackPlanes([(0, 2)]), camera: camera, shaders: [check])
        var blue = 0, green = 0, red = 0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            blue += pixels[i] > 128 ? 1 : 0
            green += pixels[i + 1] > 128 ? 1 : 0
            red += pixels[i + 2] > 128 ? 1 : 0
        }
        XCTAssertGreaterThan(blue, 1000)
        XCTAssertGreaterThan(green, 1000)
        XCTAssertEqual(red, 0)
    }

    func testBrokenShaderLeavesThe3DPictureAlone() throws {
        let scene = try sampleScene()
        let plain = try render(scene, shaders: [])
        XCTAssertEqual(try render(scene, shaders: [custom("return wobble;")]), plain)
        XCTAssertTrue(TwoDShaderPipeline.lastError?.contains("wobble") == true)
        XCTAssertEqual(try render(scene, shaders: [custom("return in.color;")]), plain)
        XCTAssertNil(TwoDShaderPipeline.lastError)
    }

    func testSheet() throws {
        let env = ProcessInfo.processInfo.environment
        guard let folder = env["TOON_SHADER_SHEET"] else { throw XCTSkip("no TOON_SHADER_SHEET") }
        let scene = try env["TOON_SHADER_GLB"].map { try GLBLoader.load(contentsOf: URL(fileURLWithPath: $0)) } ?? sampleScene()
        for mode in RenderStyle.allCases {
            for template in [nil] + TwoDShaderTemplate.kestrel.map(Optional.some) {
                var camera = OrbitCamera.defaultView(for: scene.bounds)
                if let far = env["TOON_SHADER_FAR"].flatMap(Float.init) { camera.distance *= far; camera.elevation = 0.12 }
                try FrameExporter.writePNG(
                    scene: scene, camera: camera, width: 640, height: 400,
                    to: URL(fileURLWithPath: "\(folder)/\(mode.rawValue)_\(template?.id ?? "plain").png"),
                    settings: RenderSettings(
                        mode: mode, time: 0.5, shaders: template.map { [$0.makeEntry()] } ?? [], shaderFrame: 12))
            }
        }
    }

    /// Zero strength still runs the off-screen, compute and copy passes, so
    /// this proves they keep orientation, channel order and exact pixels.
    func testDisabledAndZeroStrengthStacksKeepExactPixels() throws {
        let scene = try sampleScene()
        let plain = try render(scene, shaders: [])
        XCTAssertEqual(plain, try render(
            scene, shaders: [TwoDShaderEntry(kind: .bloom, isEnabled: false)]))
        var parameters = TwoDShaderKind.outline.defaultParameters
        parameters.strength = 0
        for count in 1...2 {
            let stack = (0..<count).map { _ in
                TwoDShaderEntry(kind: .outline, parameters: parameters)
            }
            XCTAssertEqual(plain, try render(scene, shaders: stack))
        }
    }

    func testAnimatedShadersFollowTheFrame() throws {
        let scene = try sampleScene()
        let grain = [TwoDShaderEntry(kind: .filmGrain)]
        XCTAssertNotEqual(
            try render(scene, shaders: grain, frame: 0),
            try render(scene, shaders: grain, frame: 1))
    }

    /// Shaded brown must stay brown: red > green > blue in every band.
    func testPosterizeKeepsHueOnShadedSurfaces() throws {
        var parameters = TwoDShaderKind.posterize.defaultParameters
        parameters.strength = 1
        parameters.color = Vec4(0, 0, 0, 1)
        var scene = blackPlanes([(0, 40)])
        scene.materials[0].baseColor = Vec4(0.30, 0.14, 0.05, 1)
        let camera = OrbitCamera(target: .zero, azimuth: 0.4, elevation: 0.6, distance: 5)
        let pixels = try render(
            scene, camera: camera, mode: .clay,
            shaders: [TwoDShaderEntry(kind: .posterize, parameters: parameters)])
        for i in stride(from: 0, to: pixels.count, by: 4) {
            guard pixels[i + 2] > pixels[i + 1], pixels[i + 1] > pixels[i] else {
                return XCTFail("hue shifted at pixel \(i / 4): \(pixels[i..<(i + 3)])")
            }
        }
    }

    func testOutlineFindsSilhouettesWhereColorsMatch() throws {
        var parameters = TwoDShaderKind.outline.defaultParameters
        parameters.color = Vec4(1, 0, 0, 1)
        parameters.strength = 1
        let outline = [TwoDShaderEntry(kind: .outline, parameters: parameters)]
        let camera = OrbitCamera(target: .zero, azimuth: 0.4, elevation: 0.6, distance: 5)
        func redPixels(_ scene: Scene) throws -> Int {
            let pixels = try render(scene, camera: camera, rim: 0, shaders: outline)
            return stride(from: 0, to: pixels.count, by: 4).filter { pixels[$0 + 2] > 128 }.count
        }
        // A slanted floor that fills the frame has no silhouettes, even at
        // the frame border.
        XCTAssertEqual(try redPixels(blackPlanes([(0, 40)])), 0)
        // A same-colored square floating above it must be outlined.
        XCTAssertGreaterThan(try redPixels(blackPlanes([(0, 40), (1, 0.7)])), 50)
    }
}
