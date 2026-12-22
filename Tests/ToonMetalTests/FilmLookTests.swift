#if canImport(Metal)
import CoreGraphics
import Metal
import XCTest
import ToonCore
@testable import ToonMetal

/// Checks on real frames of the film look.
final class FilmLookTests: XCTestCase {
    private let width = 240
    private let height = 160

    override func setUpWithError() throws {
        try XCTSkipIf(MTLCreateSystemDefaultDevice() == nil, "Metal is not available")
    }

    private func sample(_ name: String) throws -> Scene {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try GLBLoader.load(contentsOf: root.appendingPathComponent("samples/\(name).glb"))
    }

    /// A white floor with a white box standing on it, or floating over it.
    private func boxOnFloor(lift: Float = 0, hasBox: Bool = true) -> Scene {
        func box(_ low: Vec3, _ high: Vec3) -> Mesh {
            var positions: [Vec3] = [], normals: [Vec3] = [], indices: [UInt32] = []
            let size = high - low, center = (low + high) * 0.5
            for axis in 0..<3 {
                for sign in [Float(-1), 1] {
                    var n = [Float](repeating: 0, count: 3), u = n, v = n
                    n[axis] = sign; u[(axis + 1) % 3] = 1; v[(axis + 2) % 3] = sign
                    let first = UInt32(positions.count)
                    for (a, b) in [(-1, -1), (1, -1), (1, 1), (-1, 1)] as [(Float, Float)] {
                        let p = (0..<3).map { n[$0] + a * u[$0] + b * v[$0] }
                        positions.append(center + Vec3(p[0] * size.x, p[1] * size.y, p[2] * size.z) * 0.5)
                        normals.append(Vec3(n[0], n[1], n[2]))
                    }
                    indices += [first, first + 1, first + 2, first, first + 2, first + 3]
                }
            }
            return Mesh(name: "Box", primitives: [MeshPrimitive(
                name: "Box", positions: positions, normals: normals, indices: indices, materialIndex: 0)])
        }
        let meshes = [box(Vec3(-3, -0.2, -3), Vec3(3, 0, 3))]
            + (hasBox ? [box(Vec3(-0.5, lift, -0.5), Vec3(0.5, lift + 1, 0.5))] : [])
        return Scene(
            name: "Box", materials: [Material(name: "White", baseColor: Vec4(0.6, 0.6, 0.6, 1), roughness: 0.9)],
            meshes: meshes,
            instances: meshes.indices.map { MeshInstance(name: "\($0)", meshIndex: $0, worldMatrix: .identity) },
            camera: nil, bounds: AABB(min: Vec3(-3, -0.2, -3), max: Vec3(3, 2, 3)))
    }

    private func settings(_ change: (inout RenderSettings) -> Void = { _ in }) -> RenderSettings {
        var settings = RenderSettings(mode: .film)
        change(&settings)
        return settings
    }

    private func render(
        _ scene: Scene, camera: OrbitCamera? = nil, settings: RenderSettings, quality: FilmQuality = .final
    ) throws -> (Int, Int) -> [Int] {
        let exporter = try FrameSequenceExporter(scene: scene, settings: settings)
        exporter.filmQuality = quality
        let image = try exporter.renderImage(
            scene: scene, camera: camera ?? .defaultView(for: scene.bounds), width: width, height: height)
        let bytes = [UInt8](try XCTUnwrap(image.dataProvider?.data) as Data)
        let row = width
        return { x, y in (0..<3).map { Int(bytes[(y * row + x) * 4 + 2 - $0]) } }
    }

    private func difference(_ a: (Int, Int) -> [Int], _ b: (Int, Int) -> [Int]) -> Double {
        var total = 0
        for y in 0..<height {
            for x in 0..<width { total += zip(a(x, y), b(x, y)).map { abs($0 - $1) }.max()! }
        }
        return Double(total) / Double(width * height)
    }

    private let above = OrbitCamera(target: .zero, azimuth: 0, elevation: 1.5, distance: 9, dofEnabled: false)

    func testSameFrameIsAlwaysTheSamePicture() throws {
        let scene = try sample("toon_sample")
        XCTAssertEqual(difference(try render(scene, settings: settings()), try render(scene, settings: settings())), 0)
    }

    /// The view the user works in must predict the finished frame.
    func testTheViewportLooksLikeTheFinishedFrame() throws {
        for name in ["toon_sample", "sakerton_state_a_set01"] {
            let scene = try sample(name)
            let draft = try render(scene, settings: settings(), quality: .interactive)
            XCTAssertLessThan(difference(draft, try render(scene, settings: settings())), 4, name)
        }
    }

    func testThingsDarkenTheFloorWhereTheyTouchIt() throws {
        // Without the key light only the soft lights are left.
        let soft = settings { $0.clay.keyIntensity = 0 }
        let empty = try render(boxOnFloor(hasBox: false), camera: above, settings: soft)
        let touching = try render(boxOnFloor(), camera: above, settings: soft)
        // Walk from the middle of the floor toward the bottom of the picture.
        let wall = try XCTUnwrap((height / 2..<height).first {
            touching(width / 2, $0)[1] < empty(width / 2, $0)[1] - 8
        })
        let near = empty(width / 2, wall + 1)[1] - touching(width / 2, wall + 1)[1]
        let far = empty(width / 2, height - 8)[1] - touching(width / 2, height - 8)[1]
        XCTAssertGreaterThan(near, 10)
        XCTAssertLessThan(far, near / 2)
    }

    func testSofterLightsMakeWiderShadowEdges() throws {
        /// The steepest step from the dark of the shadow back into the light.
        func steepest(_ softness: Float) throws -> Int {
            let look = settings {
                $0.clay.shadowSoftness = softness
                $0.clay.ambientIntensity = 0
                $0.clay.skyColor = .zero
                $0.clay.groundColor = .zero
                $0.clay.lightDirection = Vec3(-1, 1, 0).normalized()
            }
            let picture = try render(boxOnFloor(lift: 0.5), camera: above, settings: look)
            let row = (width / 2..<(width / 2 + 66)).map { picture($0, height / 2)[1] }
            let darkest = try XCTUnwrap(row.firstIndex(of: row.min()!))
            XCTAssertGreaterThan(row[darkest...].max()! - row[darkest], 40)
            return zip(row[darkest...], row[(darkest + 1)...]).map { $1 - $0 }.max()!
        }
        XCTAssertGreaterThan(try steepest(0.5), try steepest(4) * 2)
    }

    /// Every edge must be smooth, in the viewport too.
    func testEdgesAreSmooth() throws {
        let scene = boxOnFloor()
        var camera = OrbitCamera(target: Vec3(0, 0.5, 0), azimuth: 0.4, elevation: 0.15, distance: 6)
        camera.dofEnabled = false
        for quality in [FilmQuality.interactive, .final] {
            let picture = try render(scene, camera: camera, settings: settings(), quality: quality)
            var steps = 0, blends = 0
            for x in 2..<(width - 2) {
                // Down each column to the far edge of the floor against the wall.
                for y in 2..<(height - 2) {
                    let a = picture(x, y - 1)[2], b = picture(x, y)[2], c = picture(x, y + 1)[2]
                    guard abs(a - c) > 24 else { continue }
                    if min(abs(a - b), abs(b - c)) > 3 { blends += 1 } else { steps += 1 }
                }
            }
            XCTAssertGreaterThan(blends, steps / 4, "\(quality)")
        }
    }

    func testFocusBlursOnlyWithDepthOfField() throws {
        let scene = try sample("toon_sample")
        var camera = OrbitCamera.defaultView(for: scene.bounds)
        camera.fstop = 1
        camera.focusDistance = camera.distance * 0.4
        let blurred = try render(scene, camera: camera, settings: settings())
        camera.dofEnabled = false
        XCTAssertGreaterThan(difference(blurred, try render(scene, camera: camera, settings: settings())), 0.5)
    }

    func testGlowingThingsLightUpTheirSurroundings() throws {
        var scene = boxOnFloor()
        scene.materials.append(Material(name: "Lamp", baseColor: Vec4(0, 0, 0, 1), emissive: Vec3(4, 2, 1)))
        scene.meshes[1].primitives[0].materialIndex = 1
        var dark = scene
        dark.materials[1].emissive = .zero
        let on = try render(scene, camera: above, settings: settings())
        let off = try render(dark, camera: above, settings: settings())
        // The floor just beside the lamp.
        let x = width / 2 - 18, y = height / 2
        XCTAssertGreaterThan(on(x, y).reduce(0, +), off(x, y).reduce(0, +) + 6)
    }

    /// A posed character sends new meshes for every frame.
    func testNewMeshesReplaceTheRoundedOnes() throws {
        let scene = try sample("toon_sample")
        let camera = OrbitCamera.defaultView(for: scene.bounds)
        var posed = scene
        for m in posed.meshes.indices {
            for p in posed.meshes[m].primitives.indices {
                posed.meshes[m].primitives[p].positions = posed.meshes[m].primitives[p].positions.map { $0 * 0.6 }
            }
        }
        func bytes(_ image: CGImage) throws -> Data { try XCTUnwrap(image.dataProvider?.data) as Data }
        let exporter = try FrameSequenceExporter(scene: scene, settings: settings())
        _ = try exporter.renderImage(scene: scene, camera: camera, width: width, height: height)
        let updated = try exporter.renderImage(
            scene: posed, camera: camera, width: width, height: height, updateMeshes: true)
        let fresh = try FrameSequenceExporter(scene: posed, settings: settings())
            .renderImage(scene: posed, camera: camera, width: width, height: height)
        XCTAssertEqual(try bytes(updated), try bytes(fresh))
    }

    func testOnlyALargeMovingViewIsShadedSmaller() {
        XCTAssertTrue(FilmQuality.interactive.shadingSize(width: 1280, height: 720) == (1280, 720))
        let large = FilmQuality.interactive.shadingSize(width: 3000, height: 2000)
        XCTAssertLessThanOrEqual(large.width * large.height, 1_600_000)
        XCTAssertEqual(Double(large.width) / Double(large.height), 1.5, accuracy: 0.01)
        XCTAssertTrue(FilmQuality.still.shadingSize(width: 3000, height: 2000) == (3000, 2000))
        XCTAssertTrue(FilmQuality.final.shadingSize(width: 3840, height: 2160) == (3840, 2160))
    }

    func testLightsCoverTheUpperSkyEvenly() {
        var all: [Vec3] = []
        for pass in 0..<4 {
            let directions = FilmLook.domeDirections(count: 32, pass: pass, passes: 4)
            XCTAssertEqual(directions.count, 32)
            for direction in directions {
                XCTAssertEqual(direction.length, 1, accuracy: 0.001)
                XCTAssertGreaterThan(direction.y, -0.05)
            }
            all += directions
        }
        let mean = all.reduce(Vec3.zero, +) / Float(all.count)
        XCTAssertEqual(mean.x, 0, accuracy: 0.05)
        XCTAssertEqual(mean.y, 0.5, accuracy: 0.05)
        XCTAssertEqual(mean.z, 0, accuracy: 0.05)
    }

    /// TOON_FILM_SHEET=<folder> writes both qualities of a model and prints
    /// what they cost. TOON_FILM_GLB picks another model.
    func testSheet() throws {
        let env = ProcessInfo.processInfo.environment
        guard let folder = env["TOON_FILM_SHEET"] else { throw XCTSkip("no TOON_FILM_SHEET") }
        let scene = try env["TOON_FILM_GLB"].map { try GLBLoader.load(contentsOf: URL(fileURLWithPath: $0)) }
            ?? sample("toon_sample")
        let camera = scene.camera.map { OrbitCamera.from(camera: $0, sceneCenter: scene.bounds.center) }
            ?? .defaultView(for: scene.bounds)
        for (name, quality, mode) in [
            ("clay for comparison", FilmQuality.interactive, RenderStyle.clay),
            ("interactive", .interactive, .film), ("final", .final, .film),
        ] {
            let exporter = try FrameSequenceExporter(scene: scene, settings: settings { $0.mode = mode })
            exporter.filmQuality = quality
            _ = try exporter.renderImage(scene: scene, camera: camera, width: 1920, height: 1080)
            let start = Date()
            for _ in 0..<5 { _ = try exporter.renderImage(scene: scene, camera: camera, width: 1920, height: 1080) }
            let wall = Date().timeIntervalSince(start) * 200
            print("film \(name): \(wall) ms per 1920x1080 frame, GPU \(exporter.lastGPUTime * 1000) ms")
            guard mode == .film else { continue }
            try exporter.writePNG(
                scene: scene, camera: camera, width: 1920, height: 1080,
                to: URL(fileURLWithPath: "\(folder)/film_\(name).png"))
        }
    }
}
#endif
