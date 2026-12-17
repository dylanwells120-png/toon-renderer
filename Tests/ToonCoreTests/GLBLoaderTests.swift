import XCTest
@testable import ToonCore

final class GLBLoaderTests: XCTestCase {
    private func assertVec(
        _ a: Vec3,
        _ b: Vec3,
        accuracy: Float = 1e-4,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(a.x, b.x, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(a.y, b.y, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(a.z, b.z, accuracy: accuracy, file: file, line: line)
    }

    // MARK: - Test .glb builder

    private func u32LE(_ value: UInt32) -> Data {
        Data([
            UInt8(value & 0xFF),
            UInt8((value >> 8) & 0xFF),
            UInt8((value >> 16) & 0xFF),
            UInt8((value >> 24) & 0xFF),
        ])
    }

    private func makeGLB(json: Data, bin: Data) -> Data {
        var jsonData = json
        while jsonData.count % 4 != 0 { jsonData.append(0x20) }
        var binData = bin
        while binData.count % 4 != 0 { binData.append(0) }
        let total = 12 + 8 + jsonData.count + 8 + binData.count
        var glb = Data()
        glb.append(Data("glTF".utf8))
        glb.append(u32LE(2))
        glb.append(u32LE(UInt32(total)))
        glb.append(u32LE(UInt32(jsonData.count)))
        glb.append(u32LE(0x4E4F534A)) // JSON
        glb.append(jsonData)
        glb.append(u32LE(UInt32(binData.count)))
        glb.append(u32LE(0x004E4942)) // BIN\0
        glb.append(binData)
        return glb
    }

    /// A small valid scene: one triangle, optional normals/material/camera.
    private func makeTestGLB(
        includeNormals: Bool = true,
        includeMaterial: Bool = true,
        includeCamera: Bool = true,
        cameraNodeUsesMatrix: Bool = false
    ) -> Data {
        // Triangle in the XY plane, facing +Z (counter-clockwise from +Z).
        let positions: [Float] = [-0.5, -0.5, 0, 0.5, -0.5, 0, 0, 0.5, 0]
        let normals: [Float] = [0, 0, 1, 0, 0, 1, 0, 0, 1]
        let indices: [UInt16] = [0, 1, 2]

        var bin = Data()
        var views: [[String: Any]] = []
        var accessors: [[String: Any]] = []

        func appendView(_ data: Data) -> Int {
            while bin.count % 4 != 0 { bin.append(0) }
            let offset = bin.count
            bin.append(data)
            views.append(["buffer": 0, "byteOffset": offset, "byteLength": data.count])
            return views.count - 1
        }
        func appendAccessor(_ column: Int, componentType: Int, count: Int, type: String) -> Int {
            accessors.append([
                "bufferView": column,
                "componentType": componentType,
                "count": count,
                "type": type,
            ])
            return accessors.count - 1
        }

        let positionBytes = positions.withUnsafeBufferPointer { Data(buffer: $0) }
        let positionAccessor = appendAccessor(
            appendView(positionBytes), componentType: 5126, count: 3, type: "VEC3"
        )

        var attributes: [String: Any] = ["POSITION": positionAccessor]
        if includeNormals {
            let normalBytes = normals.withUnsafeBufferPointer { Data(buffer: $0) }
            attributes["NORMAL"] = appendAccessor(
                appendView(normalBytes), componentType: 5126, count: 3, type: "VEC3"
            )
        }

        let indexBytes = indices.withUnsafeBufferPointer { Data(buffer: $0) }
        let indexAccessor = appendAccessor(
            appendView(indexBytes), componentType: 5123, count: 3, type: "SCALAR"
        )

        var primitive: [String: Any] = [
            "attributes": attributes,
            "indices": indexAccessor,
            "mode": 4,
        ]
        if includeMaterial {
            primitive["material"] = 0
        }

        let triangleNode: [String: Any] = [
            "name": "Tri",
            "mesh": 0,
            "translation": [1, 2, 3],
            "scale": [2, 2, 2],
        ]

        var nodes: [[String: Any]] = [triangleNode]
        var roots = [0]
        var document: [String: Any] = [
            "asset": ["version": "2.0"],
            "scene": 0,
            "scenes": [["name": "TestScene", "nodes": roots]],
            "meshes": [["name": "TriMesh", "primitives": [primitive]]],
            "accessors": accessors,
            "bufferViews": views,
            "buffers": [["byteLength": bin.count]],
        ]
        if includeMaterial {
            document["materials"] = [[
                "name": "Coral",
                "pbrMetallicRoughness": ["baseColorFactor": [0.8, 0.2, 0.1, 1.0]],
            ]]
        }
        if includeCamera {
            document["cameras"] = [[
                "name": "ShotCam",
                "type": "perspective",
                "perspective": ["yfov": 0.8, "znear": 0.1, "zfar": 100.0],
            ]]
            if cameraNodeUsesMatrix {
                // Column-major translation (0, 0, 5).
                nodes.append([
                    "name": "CamNode",
                    "camera": 0,
                    "matrix": [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 5, 1],
                ])
            } else {
                nodes.append(["name": "CamNode", "camera": 0, "translation": [0, 0, 5]])
            }
            roots.append(1)
            document["nodes"] = nodes
            document["scenes"] = [["name": "TestScene", "nodes": roots]]
        } else {
            document["nodes"] = nodes
        }

        let json = try! JSONSerialization.data(withJSONObject: document, options: [])
        return makeGLB(json: json, bin: bin)
    }

    // MARK: - Parsing a valid file

    func testParsesTriangleWithTransformMaterialAndCamera() throws {
        let scene = try GLBLoader.parse(makeTestGLB())

        XCTAssertEqual(scene.name, "TestScene")
        XCTAssertEqual(scene.meshes.count, 1)
        XCTAssertEqual(scene.meshes[0].name, "TriMesh")
        XCTAssertEqual(scene.meshes[0].primitives.count, 1)

        let primitive = scene.meshes[0].primitives[0]
        XCTAssertEqual(primitive.name, "TriMesh/0")
        XCTAssertEqual(primitive.positions.count, 3)
        XCTAssertEqual(primitive.normals.count, 3)
        XCTAssertEqual(primitive.indices, [0, 1, 2])
        XCTAssertEqual(primitive.materialIndex, 0)
        assertVec(primitive.positions[2], Vec3(0, 0.5, 0))

        XCTAssertEqual(scene.materials.count, 1)
        XCTAssertEqual(scene.materials[0].name, "Coral")
        XCTAssertEqual(scene.materials[0].baseColor.x, 0.8, accuracy: 1e-6)
        XCTAssertEqual(scene.materials[0].baseColor.y, 0.2, accuracy: 1e-6)
        XCTAssertEqual(scene.materials[0].baseColor.z, 0.1, accuracy: 1e-6)
        XCTAssertEqual(scene.materials[0].baseColor.w, 1.0, accuracy: 1e-6)

        XCTAssertEqual(scene.instances.count, 1)
        let instance = scene.instances[0]
        XCTAssertEqual(instance.name, "Tri")
        XCTAssertEqual(instance.meshIndex, 0)
        assertVec(instance.worldMatrix.translation, Vec3(1, 2, 3))
        assertVec(instance.worldMatrix.transformPoint(Vec3(-0.5, -0.5, 0)), Vec3(0, 1, 3))
        assertVec(instance.worldMatrix.transformPoint(Vec3(0.5, -0.5, 0)), Vec3(2, 1, 3))
        assertVec(instance.worldMatrix.transformPoint(Vec3(0, 0.5, 0)), Vec3(1, 3, 3))

        assertVec(scene.bounds.min, Vec3(0, 1, 3))
        assertVec(scene.bounds.max, Vec3(2, 3, 3))

        let camera = try XCTUnwrap(scene.camera)
        XCTAssertEqual(camera.name, "ShotCam")
        assertVec(camera.position, Vec3(0, 0, 5))
        assertVec(camera.forward, Vec3(0, 0, -1))
        XCTAssertEqual(camera.yfov, 0.8, accuracy: 1e-6)
        XCTAssertEqual(camera.znear, 0.1, accuracy: 1e-6)
        XCTAssertEqual(camera.zfar, 100.0, accuracy: 1e-6)
        assertVec(camera.viewMatrix.transformPoint(Vec3(0, 0, 5)), .zero)
    }

    func testCameraNodeWithMatrix() throws {
        let scene = try GLBLoader.parse(makeTestGLB(cameraNodeUsesMatrix: true))
        let camera = try XCTUnwrap(scene.camera)
        assertVec(camera.position, Vec3(0, 0, 5))
        assertVec(camera.forward, Vec3(0, 0, -1))
    }

    func testDrawItemsFlattenInstances() throws {
        let scene = try GLBLoader.parse(makeTestGLB())
        let items = scene.drawItems()
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].instanceName, "Tri")
        XCTAssertEqual(items[0].material.name, "Coral")
        XCTAssertEqual(items[0].primitive.indices, [0, 1, 2])
        // Uniform scale: the normal stays (0, 0, 1).
        assertVec(items[0].normalMatrix.transformDirection(Vec3(0, 0, 1)).normalized(), Vec3(0, 0, 1))
    }

    func testMissingNormalsAreComputed() throws {
        let scene = try GLBLoader.parse(makeTestGLB(includeNormals: false))
        let primitive = scene.meshes[0].primitives[0]
        XCTAssertEqual(primitive.normals.count, 3)
        for normal in primitive.normals {
            assertVec(normal, Vec3(0, 0, 1))
        }
    }

    func testMissingMaterialUsesDefaultMaterial() throws {
        let scene = try GLBLoader.parse(makeTestGLB(includeMaterial: false))
        XCTAssertEqual(scene.materials.count, 1)
        XCTAssertEqual(scene.materials[0].name, "Default")
        let primitive = scene.meshes[0].primitives[0]
        XCTAssertEqual(primitive.materialIndex, 0)
        XCTAssertEqual(scene.drawItems()[0].material.baseColor.x, 1.0, accuracy: 1e-6)
    }

    func testMissingCameraLeavesCameraNil() throws {
        let scene = try GLBLoader.parse(makeTestGLB(includeCamera: false))
        XCTAssertNil(scene.camera)
        XCTAssertEqual(scene.instances.count, 1)
    }

    func testFileLoadRoundTrip() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("toon-renderer-test-\(UUID().uuidString).glb")
        try makeTestGLB().write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let scene = try GLBLoader.load(contentsOf: url)
        XCTAssertEqual(scene.instances.count, 1)
        XCTAssertNotNil(scene.camera)
    }

    // MARK: - Errors

    func testRejectsBadMagic() {
        var data = makeTestGLB()
        data[0] = 0x00
        XCTAssertThrowsError(try GLBLoader.parse(data)) { error in
            XCTAssertEqual(error as? GLBError, .invalidHeader)
        }
    }

    func testRejectsUnsupportedVersion() {
        var data = makeTestGLB()
        data.replaceSubrange(4..<8, with: u32LE(1))
        XCTAssertThrowsError(try GLBLoader.parse(data)) { error in
            XCTAssertEqual(error as? GLBError, .unsupportedVersion(1))
        }
    }

    func testRejectsShortFile() {
        XCTAssertThrowsError(try GLBLoader.parse(Data([1, 2, 3]))) { error in
            XCTAssertEqual(error as? GLBError, .truncated)
        }
        XCTAssertThrowsError(try GLBLoader.parse(Data())) { error in
            XCTAssertEqual(error as? GLBError, .truncated)
        }
    }

    func testRejectsCutOffChunk() {
        var data = makeTestGLB()
        data.removeLast(16)
        // The header still claims the old total length.
        XCTAssertThrowsError(try GLBLoader.parse(data)) { error in
            XCTAssertEqual(error as? GLBError, .truncated)
        }
    }

    func testRejectsInvalidJSON() {
        let data = makeGLB(json: Data("{ this is not json".utf8), bin: Data())
        XCTAssertThrowsError(try GLBLoader.parse(data)) { error in
            guard case .invalidJSON? = error as? GLBError else {
                return XCTFail("expected invalidJSON, got \(error)")
            }
        }
    }

    func testRejectsMissingBuffer() {
        let json = Data(#"{"asset":{"version":"2.0"},"scenes":[{"nodes":[]}],"nodes":[]}"#.utf8)
        XCTAssertThrowsError(try GLBLoader.parse(makeGLB(json: json, bin: Data()))) { error in
            XCTAssertEqual(error as? GLBError, .missingBuffer)
        }
    }

    // MARK: - Bundled sample

    func testSampleGLBLoads() throws {
        let packageRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // ToonCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // package root
        let url = packageRoot.appendingPathComponent("samples/toon_sample.glb")
        let scene = try GLBLoader.load(contentsOf: url)

        XCTAssertEqual(scene.name, "ToonSample")
        XCTAssertGreaterThanOrEqual(scene.instances.count, 10)
        XCTAssertGreaterThanOrEqual(scene.materials.count, 6)
        XCTAssertGreaterThanOrEqual(scene.meshes.count, 5)
        XCTAssertNotNil(scene.camera)

        let instanceNames = Set(scene.instances.map { $0.name })
        for expected in ["Ground", "Body", "Head", "Eye.L", "Eye.R", "Hat", "Arm.L", "Arm.R", "Rock.1"] {
            XCTAssertTrue(instanceNames.contains(expected), "sample should contain node '\(expected)'")
        }
        // Both eyes reuse the same mesh.
        let eyeInstances = scene.instances.filter { $0.name == "Eye.L" || $0.name == "Eye.R" }
        XCTAssertEqual(eyeInstances.count, 2)
        XCTAssertEqual(eyeInstances[0].meshIndex, eyeInstances[1].meshIndex)

        for item in scene.drawItems() {
            XCTAssertFalse(item.primitive.positions.isEmpty)
            XCTAssertEqual(item.primitive.positions.count, item.primitive.normals.count)
            XCTAssertEqual(item.primitive.indices.count % 3, 0)
            XCTAssertGreaterThanOrEqual(item.primitive.indices.count, 3)
            for index in item.primitive.indices {
                XCTAssertLessThan(Int(index), item.primitive.positions.count)
            }
            for normal in item.primitive.normals {
                XCTAssertEqual(normal.length, 1, accuracy: 1e-3, "normal in \(item.instanceName) is not unit length")
            }
            for component in [item.material.baseColor.x, item.material.baseColor.y, item.material.baseColor.z] {
                XCTAssertGreaterThanOrEqual(component, 0)
                XCTAssertLessThanOrEqual(component, 1)
            }
        }

        XCTAssertFalse(scene.bounds.isEmpty)
        XCTAssertGreaterThan(scene.bounds.size.y, 2.0)
        XCTAssertLessThan(scene.bounds.min.x, -2.0)
        XCTAssertGreaterThan(scene.bounds.max.x, 1.5)

        let camera = try XCTUnwrap(scene.camera)
        XCTAssertEqual(camera.name, "ShotCam")
        XCTAssertEqual(camera.znear, 0.1, accuracy: 1e-6)
        XCTAssertEqual(camera.zfar, 100.0, accuracy: 1e-6)
        XCTAssertEqual(camera.yfov, 38.0 * Float.pi / 180.0, accuracy: 1e-4)
        // The camera must actually look at the character, not away from it.
        let toScene = scene.bounds.center - camera.position
        XCTAssertGreaterThan(camera.forward.dot(toScene.normalized()), 0.8)
        // The whole character stands in front of the camera.
        let inView = camera.viewMatrix.transformPoint(scene.bounds.center)
        XCTAssertLessThan(inView.z, 0)
    }

    func testSampleLoadsThroughRenderCameraSetup() throws {
        // The same camera setup the app and the frame exporter use.
        let packageRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let scene = try GLBLoader.load(contentsOf: packageRoot.appendingPathComponent("samples/toon_sample.glb"))
        let sceneCamera = try XCTUnwrap(scene.camera)
        let orbit = OrbitCamera.from(camera: sceneCamera, sceneCenter: scene.bounds.center)
        assertVec(orbit.position(), sceneCamera.position, accuracy: 1e-3)
        let viewProjection = orbit.viewProjectionMatrix(aspect: 16.0 / 9.0)
        let clip = viewProjection.c0 * scene.bounds.center.x
            + viewProjection.c1 * scene.bounds.center.y
            + viewProjection.c2 * scene.bounds.center.z
            + viewProjection.c3
        XCTAssertGreaterThan(clip.w, 0, "scene center must be in front of the camera")
        XCTAssertLessThan(abs(clip.x / clip.w), 1, "scene center must be on screen horizontally")
        XCTAssertLessThan(abs(clip.y / clip.w), 1, "scene center must be on screen vertically")
        XCTAssertGreaterThan(clip.z / clip.w, 0)
        XCTAssertLessThan(clip.z / clip.w, 1)
    }
}
