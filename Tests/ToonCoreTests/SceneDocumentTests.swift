import XCTest
@testable import ToonCore

final class SceneDocumentTests: XCTestCase {
    // MARK: - Helpers

    private func makeBaseScene(includeCamera: Bool = true) -> Scene {
        let material = Material(
            name: "SakertonClay",
            baseColor: Vec4(0.6, 0.3, 0.2, 1),
            roughness: 0.62,
            emissive: Vec3(0, 0, 0)
        )
        let primitive = MeshPrimitive(
            name: "Triangle",
            positions: [Vec3(-0.5, -0.5, 0), Vec3(0.5, -0.5, 0), Vec3(0, 0.5, 0)],
            normals: [Vec3(0, 0, 1), Vec3(0, 0, 1), Vec3(0, 0, 1)],
            indices: [0, 1, 2],
            materialIndex: 0
        )
        let mesh = Mesh(name: "Mesh", primitives: [primitive])
        let instances = [
            MeshInstance(name: "Hero", meshIndex: 0, worldMatrix: Mat4.translation(Vec3(1, 2, 3))),
            MeshInstance(name: "Prop", meshIndex: 0, worldMatrix: Mat4.translation(Vec3(-1, 0, 2)) * Mat4.scale(Vec3(2, 2, 2))),
        ]
        let camera: CameraDescription? = includeCamera
            ? CameraDescription(
                name: "MainCam",
                worldMatrix: Mat4.translation(Vec3(0, 2, 6)),
                yfov: 40 * .pi / 180,
                znear: 0.05,
                zfar: 500
            )
            : nil
        return Scene(
            name: "TestSet",
            materials: [material],
            meshes: [mesh],
            instances: instances,
            camera: camera,
            bounds: AABB(min: Vec3(-2, -1, 0), max: Vec3(2, 3, 4))
        )
    }

    private func assertVec(_ a: Vec3, _ b: Vec3, accuracy: Float = 1e-3, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.x, b.x, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(a.y, b.y, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(a.z, b.z, accuracy: accuracy, file: file, line: line)
    }

    private func tempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("toon-scene-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: url)
        }
        return url
    }

    // MARK: - Import

    func testImportBuildsObjectsMaterialsLightsAndCamera() {
        let base = makeBaseScene()
        let doc = SceneDocument(importing: base, glbPath: "samples/test.glb")

        XCTAssertEqual(doc.version, SceneDocument.currentVersion)
        XCTAssertEqual(doc.name, "TestSet")
        XCTAssertEqual(doc.glbPath, "samples/test.glb")
        XCTAssertEqual(doc.objects.count, 2)
        XCTAssertEqual(doc.objects.map(\.name), ["Hero", "Prop"])
        XCTAssertEqual(doc.objects[0].meshIndex, 0)
        assertVec(doc.objects[0].position, Vec3(1, 2, 3))
        assertVec(doc.objects[1].scale, Vec3(2, 2, 2))
        XCTAssertTrue(doc.objects.allSatisfy(\.isVisible))

        XCTAssertEqual(doc.materials.count, 1)
        XCTAssertEqual(doc.materials[0].name, "SakertonClay")

        XCTAssertEqual(doc.lights.count, 1)
        let keyLight = doc.activeKeyLight
        XCTAssertNotNil(keyLight)
        XCTAssertEqual(keyLight?.kind, .directional)
        XCTAssertEqual(doc.keyLightID, keyLight?.id)

        XCTAssertEqual(doc.cameras.count, 1)
        XCTAssertEqual(doc.cameras[0].name, "MainCam")
        XCTAssertEqual(doc.activeCamera?.id, doc.cameras[0].id)
        XCTAssertEqual(doc.activeCameraID, doc.cameras[0].id)
        assertVec(doc.cameras[0].position, Vec3(0, 2, 6))
        XCTAssertEqual(doc.cameras[0].yfovDegrees, 40, accuracy: 1e-3)
    }

    func testImportWithoutCameraCreatesDefaultCamera() {
        let base = makeBaseScene(includeCamera: false)
        let doc = SceneDocument(importing: base, glbPath: "test.glb")
        XCTAssertEqual(doc.cameras.count, 1)
        XCTAssertEqual(doc.activeCamera?.id, doc.cameras[0].id)
        XCTAssertNotNil(doc.activeCamera)
    }

    // MARK: - Transforms and scene building

    func testObjectTransformBuildsWorldMatrix() {
        var doc = SceneDocument(importing: makeBaseScene(), glbPath: "test.glb")
        doc.objects[0].position = Vec3(10, 0, 0)
        doc.objects[0].rotationDegrees = Vec3(0, 0, 90)
        doc.objects[0].scale = Vec3(1, 1, 1)

        let built = doc.makeScene(base: makeBaseScene())
        XCTAssertEqual(built.instances.count, 2)
        let hero = built.instances[0]
        XCTAssertEqual(hero.name, "Hero")
        // (1, 0, 0) rotated 90 degrees around Z is (0, 1, 0), then moved by 10 in X.
        assertVec(hero.worldMatrix.transformPoint(Vec3(1, 0, 0)), Vec3(10, 1, 0))
        assertVec(hero.worldMatrix.translation, Vec3(10, 0, 0))
    }

    func testInvisibleObjectIsLeftOutOfRenderScene() {
        var doc = SceneDocument(importing: makeBaseScene(), glbPath: "test.glb")
        doc.objects[1].isVisible = false
        let built = doc.makeScene(base: makeBaseScene())
        XCTAssertEqual(built.instances.map(\.name), ["Hero"])
    }

    func testDecomposeTRSRoundTrip() {
        let position = Vec3(1.5, -2, 3.25)
        let rotation = Vec3(20, -35, 70)
        let scale = Vec3(2, 0.5, 3)
        let matrix = Mat4.translation(position) * Mat4.eulerRotation(degrees: rotation) * Mat4.scale(scale)
        let trs = Mat4.decomposeTRS(matrix)

        assertVec(trs.position, position)
        assertVec(trs.rotationDegrees, rotation)
        assertVec(trs.scale, scale)

        let rebuilt = Mat4.translation(trs.position) * Mat4.eulerRotation(degrees: trs.rotationDegrees) * Mat4.scale(trs.scale)
        assertVec(rebuilt.transformPoint(Vec3(0.3, -0.7, 1.1)), matrix.transformPoint(Vec3(0.3, -0.7, 1.1)))
    }

    func testMaterialEditsFlowIntoRenderScene() {
        var doc = SceneDocument(importing: makeBaseScene(), glbPath: "test.glb")
        doc.materials[0].baseColor = Vec4(0.1, 0.2, 0.3, 1)
        doc.materials[0].roughness = 0.85
        let built = doc.makeScene(base: makeBaseScene())
        XCTAssertEqual(built.materials[0].baseColor, Vec4(0.1, 0.2, 0.3, 1))
        XCTAssertEqual(built.materials[0].roughness, 0.85)
        let items = built.drawItems()
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[0].material.roughness, 0.85)
    }

    // MARK: - Lights and cameras

    func testAddLightAndCamera() {
        var doc = SceneDocument(importing: makeBaseScene(), glbPath: "test.glb")
        let originalCameraID = doc.activeCameraID

        let light = doc.addLight(kind: .directional)
        XCTAssertEqual(doc.lights.count, 2)
        XCTAssertEqual(doc.keyLightID, light.id)
        XCTAssertEqual(doc.renderSettings.clay.keyIntensity, light.intensity)

        let camera = doc.addCamera()
        XCTAssertEqual(doc.cameras.count, 2)
        XCTAssertEqual(doc.activeCameraID, camera.id)
        XCTAssertEqual(doc.activeCamera?.id, camera.id)

        doc.selectActiveCamera(originalCameraID!)
        XCTAssertEqual(doc.activeCameraID, originalCameraID)
    }

    func testKeyLightDrivesRenderSettings() {
        var doc = SceneDocument(importing: makeBaseScene(), glbPath: "test.glb")
        doc.style = .clay
        doc.lights[0].color = Vec3(0.2, 0.4, 0.6)
        doc.lights[0].intensity = 2.5
        doc.lights[0].direction = Vec3(1, 2, 0)
        let settings = doc.renderSettings
        XCTAssertEqual(settings.mode, .clay)
        XCTAssertEqual(settings.clay.keyColor, Vec3(0.2, 0.4, 0.6))
        XCTAssertEqual(settings.clay.keyIntensity, 2.5)
        assertVec(settings.clay.lightDirection, Vec3(1, 2, 0).normalized())
        assertVec(settings.toon.lightDirection, Vec3(1, 2, 0).normalized())

        // A disabled or non-directional light is not used as the key light.
        doc.lights[0].enabled = false
        let point = doc.addLight(kind: .point)
        XCTAssertEqual(doc.activeKeyLight, nil)
        _ = point
        XCTAssertEqual(doc.renderSettings.clay.keyIntensity, ClayStyle().keyIntensity)
    }

    func testCameraDescriptionMatchesWorldMatrix() {
        var doc = SceneDocument(importing: makeBaseScene(), glbPath: "test.glb")
        let camera = doc.cameras[0]
        doc.cameras[0].position = Vec3(0, 1, 5)
        doc.cameras[0].rotationDegrees = .zero
        doc.cameras[0].yfovDegrees = 50
        let description = doc.cameras[0].cameraDescription
        assertVec(description.position, Vec3(0, 1, 5))
        assertVec(description.forward, Vec3(0, 0, -1))
        XCTAssertEqual(description.yfov, 50 * .pi / 180, accuracy: 1e-4)
        _ = camera
    }

    // MARK: - Save and load

    func testSaveAndLoadRoundTrip() throws {
        let directory = try tempDirectory()
        var doc = SceneDocument(importing: makeBaseScene(), glbPath: "samples/test.glb")
        doc.name = "Episode 1 - Shot A"
        doc.style = .toon
        doc.clay.exposure = 1.25
        doc.clay.subsurfaceWeight = 0.2
        doc.toon.outlineWidth = 0.03
        doc.objects[0].position = Vec3(3, 4, 5)
        doc.objects[0].rotationDegrees = Vec3(10, 20, 30)
        doc.objects[0].scale = Vec3(1.5, 1.5, 1.5)
        doc.objects[1].isVisible = false
        doc.materials[0].baseColor = Vec4(0.25, 0.5, 0.75, 1)
        doc.materials[0].roughness = 0.4
        let light = doc.addLight(name: "Warm Key", kind: .directional)
        doc.lights[0].intensity = 0.9
        doc.cameras[0].rotationDegrees = Vec3(-10, 25, 0)
        doc.cameras[0].yfovDegrees = 35
        _ = doc.addCamera(name: "Close Up")
        doc.fps = 30
        doc.startFrame = 5
        doc.endFrame = 47
        doc.stepSize = 1
        doc.stepOffset = 1
        doc.fstop = 4
        doc.dofEnabled = false
        doc.animationEnabled = false
        doc.width = 1280
        doc.height = 720

        let url = directory.appendingPathComponent("nested/episode01.toonscene")
        try doc.save(to: url)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))

        let loaded = try SceneDocument.load(from: url)
        XCTAssertEqual(loaded, doc)
        XCTAssertEqual(loaded.lights.count, 2)
        XCTAssertEqual(loaded.activeKeyLight?.id, light.id)
        XCTAssertEqual(loaded.cameras.count, 2)
        XCTAssertEqual(loaded.activeCamera?.name, "Close Up")
        XCTAssertEqual(loaded.style, .toon)
        XCTAssertEqual(loaded.clay.exposure, 1.25)
        XCTAssertEqual(loaded.toon.outlineWidth, 0.03)
        XCTAssertEqual(loaded.stepSize, 1)

        // The loaded document still builds the same render scene.
        let built = loaded.makeScene(base: makeBaseScene())
        XCTAssertEqual(built.instances.map(\.name), ["Hero"])
        XCTAssertEqual(built.materials[0].roughness, 0.4)
        XCTAssertEqual(built.camera?.name, "Close Up")
    }

    func testDecodeRejectsBadDocuments() throws {
        let doc = SceneDocument(importing: makeBaseScene(), glbPath: "test.glb")

        var future = doc
        future.version = SceneDocument.currentVersion + 1
        let futureData = try JSONEncoder().encode(future)
        XCTAssertThrowsError(try SceneDocument.decode(futureData)) { error in
            XCTAssertEqual(error as? SceneDocumentError, .unsupportedVersion(SceneDocument.currentVersion + 1))
        }

        XCTAssertThrowsError(try SceneDocument.decode(Data("not json".utf8))) { error in
            guard case .invalidDocument? = error as? SceneDocumentError else {
                return XCTFail("unexpected error: \(error)")
            }
        }

        let emptyObject = Data("{}".utf8)
        XCTAssertThrowsError(try SceneDocument.decode(emptyObject)) { error in
            guard case .invalidDocument? = error as? SceneDocumentError else {
                return XCTFail("unexpected error: \(error)")
            }
        }

        var badRange = doc
        badRange.startFrame = 20
        badRange.endFrame = 10
        let badRangeData = try JSONEncoder().encode(badRange)
        XCTAssertThrowsError(try SceneDocument.decode(badRangeData)) { error in
            guard case .invalidDocument? = error as? SceneDocumentError else {
                return XCTFail("unexpected error: \(error)")
            }
        }

        var badFPS = doc
        badFPS.fps = 0
        let badFPSData = try JSONEncoder().encode(badFPS)
        XCTAssertThrowsError(try SceneDocument.decode(badFPSData)) { error in
            guard case .invalidDocument? = error as? SceneDocumentError else {
                return XCTFail("unexpected error: \(error)")
            }
        }
    }

    func testLoadMissingFileReportsReadError() throws {
        let directory = try tempDirectory()
        let url = directory.appendingPathComponent("does-not-exist.toonscene")
        XCTAssertThrowsError(try SceneDocument.load(from: url)) { error in
            guard case .readFailed? = error as? SceneDocumentError else {
                return XCTFail("unexpected error: \(error)")
            }
        }
    }

    func testResolveGLBURLPrefersSceneFolderThenWorkingDirectory() throws {
        let directory = try tempDirectory()
        let sceneURL = directory.appendingPathComponent("episode.toonscene")
        let localGLB = directory.appendingPathComponent("local.glb")
        try Data([1, 2, 3]).write(to: localGLB)

        let localDoc = SceneDocument(importing: makeBaseScene(), glbPath: "local.glb")
        XCTAssertEqual(localDoc.resolveGLBURL(relativeTo: sceneURL).standardizedFileURL.path, localGLB.standardizedFileURL.path)

        let absoluteDoc = SceneDocument(importing: makeBaseScene(), glbPath: "/tmp/elsewhere/model.glb")
        XCTAssertEqual(absoluteDoc.resolveGLBURL(relativeTo: sceneURL).path, "/tmp/elsewhere/model.glb")

        let fallbackDoc = SceneDocument(importing: makeBaseScene(), glbPath: "samples/sakerton_state_a_set01.glb")
        let resolved = fallbackDoc.resolveGLBURL(relativeTo: sceneURL)
        XCTAssertTrue(resolved.path.hasSuffix("samples/sakerton_state_a_set01.glb"))
    }

    // MARK: - Sample GLB integration

    func testImportSaveLoadSampleGLB() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let glbURL = repoRoot.appendingPathComponent("samples/sakerton_state_a_set01.glb")
        guard FileManager.default.fileExists(atPath: glbURL.path) else {
            throw XCTSkip("sample GLB is not next to the package")
        }

        let base = try GLBLoader.load(contentsOf: glbURL)
        let doc = SceneDocument(importing: base, name: "Sakerton Set 01", glbPath: glbURL.path)
        XCTAssertGreaterThan(doc.objects.count, 0)
        XCTAssertEqual(doc.objects.count, base.instances.count)
        XCTAssertEqual(doc.materials.count, base.materials.count)
        XCTAssertGreaterThanOrEqual(doc.cameras.count, 1)
        XCTAssertGreaterThanOrEqual(doc.lights.count, 1)

        let directory = try tempDirectory()
        let sceneURL = directory.appendingPathComponent("sakerton.toonscene")
        try doc.save(to: sceneURL)
        let loaded = try SceneDocument.load(from: sceneURL)
        XCTAssertEqual(loaded, doc)

        let rebuilt = loaded.makeScene(base: base)
        XCTAssertEqual(rebuilt.instances.count, base.instances.count)
        XCTAssertEqual(rebuilt.meshes.count, base.meshes.count)
        XCTAssertEqual(rebuilt.drawItems().count, base.drawItems().count)
    }
}
