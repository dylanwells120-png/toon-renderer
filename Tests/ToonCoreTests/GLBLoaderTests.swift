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
        cameraNodeUsesMatrix: Bool = false,
        roughness: Float? = nil,
        emissive: [Float]? = nil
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
            var pbr: [String: Any] = ["baseColorFactor": [0.8, 0.2, 0.1, 1.0]]
            if let roughness {
                pbr["roughnessFactor"] = roughness
            }
            var material: [String: Any] = ["name": "Coral", "pbrMetallicRoughness": pbr]
            if let emissive {
                material["emissiveFactor"] = emissive
            }
            document["materials"] = [material]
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

    func testParsesRoughnessAndEmissive() throws {
        let scene = try GLBLoader.parse(makeTestGLB(roughness: 0.62, emissive: [1.0, 0.5, 0.25]))
        XCTAssertEqual(scene.materials[0].roughness, 0.62, accuracy: 1e-6)
        XCTAssertEqual(scene.materials[0].emissive.x, 1.0, accuracy: 1e-6)
        XCTAssertEqual(scene.materials[0].emissive.y, 0.5, accuracy: 1e-6)
        XCTAssertEqual(scene.materials[0].emissive.z, 0.25, accuracy: 1e-6)

        // Defaults when the glTF material leaves them out.
        let plain = try GLBLoader.parse(makeTestGLB())
        XCTAssertEqual(plain.materials[0].roughness, 0.62, accuracy: 1e-6)
        XCTAssertEqual(plain.materials[0].emissive.x, 0, accuracy: 1e-6)
        XCTAssertEqual(plain.materials[0].emissive.y, 0, accuracy: 1e-6)
        XCTAssertEqual(plain.materials[0].emissive.z, 0, accuracy: 1e-6)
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

    func testSakertonSampleGLBLoads() throws {
        let packageRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let url = packageRoot.appendingPathComponent("samples/sakerton_state_a_set01.glb")
        let scene = try GLBLoader.load(contentsOf: url)

        XCTAssertEqual(scene.name, "SakertonSet01")
        XCTAssertNotNil(scene.camera)

        let instanceNames = Set(scene.instances.map { $0.name })
        for expected in [
            "Sakerton", "Head", "Eye.L", "Eye.R", "Ear.L", "Ear.R", "Tail", "Scarf", "Collar", "Tag",
            "Floor", "Wall_Back", "Workbench_Top", "Stool", "Violin_1", "Violin_2",
            "Stove", "Rug", "Lamp_Glow", "Skylight",
        ] {
            XCTAssertTrue(instanceNames.contains(expected), "sample should contain node '\(expected)'")
        }

        // Heterochromia: the two eyes use different materials (ice-blue vs amber).
        let eyeL = try XCTUnwrap(scene.instances.first { $0.name == "Eye.L" })
        let eyeR = try XCTUnwrap(scene.instances.first { $0.name == "Eye.R" })
        let materialL = scene.materials[scene.meshes[eyeL.meshIndex].primitives[0].materialIndex]
        let materialR = scene.materials[scene.meshes[eyeR.meshIndex].primitives[0].materialIndex]
        XCTAssertEqual(materialL.name, "MAT_Clay_Eye_Ice")
        XCTAssertEqual(materialR.name, "MAT_Clay_Eye_Amber")
        XCTAssertGreaterThan(materialL.baseColor.z, materialL.baseColor.x)
        XCTAssertGreaterThan(materialR.baseColor.x, materialR.baseColor.z)

        // MAT_Sakerton_Clay is present with the film's roughness.
        let clay = try XCTUnwrap(scene.materials.first { $0.name == "MAT_Sakerton_Clay" })
        XCTAssertEqual(clay.roughness, 0.62, accuracy: 1e-4)

        // The lamp and skylight glow.
        let lamp = try XCTUnwrap(scene.materials.first { $0.name == "MAT_Lamp_Glow" })
        XCTAssertGreaterThan(lamp.emissive.x, 0.5)
        let skylight = try XCTUnwrap(scene.materials.first { $0.name == "MAT_Skylight_Dusk" })
        XCTAssertGreaterThan(skylight.emissive.z, 0.1)

        // Metric scale: the dog is about 0.8 m tall and the set is room sized.
        let dog = try XCTUnwrap(scene.instances.first { $0.name == "Sakerton" })
        let dogHead = try XCTUnwrap(scene.instances.first { $0.name == "Head" })
        // Shoulder height about 0.56 m: the body centre sits near 0.42 m.
        XCTAssertEqual(dog.worldMatrix.translation.y, 0.42, accuracy: 1e-5)
        XCTAssertGreaterThan(dogHead.worldMatrix.translation.y, 0.5)
        XCTAssertLessThan(dogHead.worldMatrix.translation.y, 0.9)
        XCTAssertGreaterThan(scene.bounds.size.x, 5.0)
        XCTAssertGreaterThan(scene.bounds.size.y, 3.0)
        XCTAssertGreaterThan(scene.bounds.size.z, 4.0)

        for item in scene.drawItems() {
            XCTAssertFalse(item.primitive.positions.isEmpty)
            XCTAssertEqual(item.primitive.positions.count, item.primitive.normals.count)
            XCTAssertEqual(item.primitive.indices.count % 3, 0)
            for index in item.primitive.indices {
                XCTAssertLessThan(Int(index), item.primitive.positions.count)
            }
            for normal in item.primitive.normals {
                XCTAssertEqual(normal.length, 1, accuracy: 1e-3, "normal in \(item.instanceName) is not unit length")
            }
        }

        // The hero camera looks at the dog.
        let camera = try XCTUnwrap(scene.camera)
        XCTAssertEqual(camera.name, "CAM_Sakerton_Hero")
        XCTAssertEqual(camera.yfov, 26.0 * Float.pi / 180.0, accuracy: 1e-4)
        let toDog = dogHead.worldMatrix.translation - camera.position
        XCTAssertGreaterThan(camera.forward.dot(toDog.normalized()), 0.8)
    }

    /// The dog's parts must not inherit the stretched scale of the body, skull
    /// or tail mesh: that shrinks the head and legs inside the body.
    func testSakertonSampleDogPartsAreOutsideTheBodyAtRealSizes() throws {
        let packageRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let scene = try GLBLoader.load(contentsOf: packageRoot.appendingPathComponent("samples/sakerton_state_a_set01.glb"))

        func instance(_ name: String) throws -> MeshInstance {
            let matches = scene.instances.filter { $0.name == name }
            XCTAssertEqual(matches.count, 1, "expected one mesh named \(name)")
            return try XCTUnwrap(matches.first)
        }
        func points(_ name: String) throws -> [Vec3] {
            let part = try instance(name)
            return scene.meshes[part.meshIndex].primitives
                .flatMap(\.positions)
                .map { part.worldMatrix.transformPoint($0) }
        }
        func bounds(_ name: String) throws -> (min: Vec3, max: Vec3, size: Vec3) {
            let all = try points(name)
            let first = try XCTUnwrap(all.first)
            var low = first
            var high = first
            for p in all {
                low = Vec3(min(low.x, p.x), min(low.y, p.y), min(low.z, p.z))
                high = Vec3(max(high.x, p.x), max(high.y, p.y), max(high.z, p.z))
            }
            return (low, high, high - low)
        }
        // The body mesh is a unit sphere, so a point is inside the body when
        // it is closer than 1 to the origin of the body's own space.
        let toBody = try XCTUnwrap(try instance("Sakerton").worldMatrix.inverted())
        func shareOutsideBody(_ name: String) throws -> Double {
            let all = try points(name)
            return Double(all.filter { toBody.transformPoint($0).length > 1 }.count) / Double(all.count)
        }

        let body = try bounds("Sakerton")
        XCTAssertEqual(body.size.y, 0.40, accuracy: 0.03)
        XCTAssertEqual(body.size.z, 0.72, accuracy: 0.03)

        // Head: about 26 cm, clear of the body, above and in front of it.
        let head = try bounds("Head")
        XCTAssertEqual(head.size.x, 0.26, accuracy: 0.03)
        XCTAssertEqual(head.size.y, 0.24, accuracy: 0.03)
        XCTAssertEqual(head.size.z, 0.28, accuracy: 0.03)
        XCTAssertEqual(try shareOutsideBody("Head"), 1)
        XCTAssertGreaterThan(head.max.y, body.max.y)
        XCTAssertGreaterThan(head.max.z, body.max.z)
        for part in ["Muzzle", "Nose", "Eye.L", "Eye.R", "Ear.L", "Ear.R", "Tail_Tip"] {
            XCTAssertEqual(try shareOutsideBody(part), 1, "\(part) is inside the body")
        }
        XCTAssertGreaterThan(try bounds("Nose").max.z, head.max.z)

        // Legs: 30 cm tall, standing on the floor and showing below the body.
        for corner in ["FL", "FR", "BL", "BR"] {
            let leg = try bounds("Leg_\(corner)")
            XCTAssertEqual(leg.min.y, 0, accuracy: 0.005, "Leg_\(corner) must stand on the floor")
            XCTAssertEqual(leg.size.y, 0.30, accuracy: 0.01)
            XCTAssertEqual(leg.size.x, 0.09, accuracy: 0.01)
            XCTAssertGreaterThan(body.min.y - leg.min.y, 0.15, "Leg_\(corner) must show below the body")
            XCTAssertGreaterThanOrEqual(try shareOutsideBody("Leg_\(corner)"), 0.5)
            XCTAssertEqual(try bounds("Paw_\(corner)").min.y, 0, accuracy: 0.005)
        }

        // The idle animation still finds its nodes and moves them.
        let animated = StopMotionAnimator().animatedScene(scene, time: 0.4)
        for name in ["Sakerton", "Head", "Tail", "Ear.R", "Scarf"] {
            let moved = try XCTUnwrap(animated.instances.first { $0.name == name })
            XCTAssertNotEqual(moved.worldMatrix, try instance(name).worldMatrix, "\(name) should move")
        }
    }

    func testSakertonSampleLoadsThroughRenderCameraSetup() throws {
        let packageRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let scene = try GLBLoader.load(contentsOf: packageRoot.appendingPathComponent("samples/sakerton_state_a_set01.glb"))
        let sceneCamera = try XCTUnwrap(scene.camera)
        let orbit = OrbitCamera.from(camera: sceneCamera, sceneCenter: scene.bounds.center)
        assertVec(orbit.position(), sceneCamera.position, accuracy: 1e-3)
        let viewProjection = orbit.viewProjectionMatrix(aspect: 16.0 / 9.0)
        let head = try XCTUnwrap(scene.instances.first { $0.name == "Head" })
        let clip = viewProjection.c0 * head.worldMatrix.translation.x
            + viewProjection.c1 * head.worldMatrix.translation.y
            + viewProjection.c2 * head.worldMatrix.translation.z
            + viewProjection.c3
        XCTAssertGreaterThan(clip.w, 0, "dog head must be in front of the camera")
        XCTAssertLessThan(abs(clip.x / clip.w), 1, "dog head must be on screen horizontally")
        XCTAssertLessThan(abs(clip.y / clip.w), 1, "dog head must be on screen vertically")
        XCTAssertGreaterThan(clip.z / clip.w, 0)
        XCTAssertLessThan(clip.z / clip.w, 1)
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
