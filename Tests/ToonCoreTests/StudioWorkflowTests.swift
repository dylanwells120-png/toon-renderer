import XCTest
@testable import ToonCore

final class StudioWorkflowTests: XCTestCase {
    // MARK: - Helpers

    private func assertVec(_ a: Vec3, _ b: Vec3, accuracy: Float = 1e-3, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.x, b.x, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(a.y, b.y, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(a.z, b.z, accuracy: accuracy, file: file, line: line)
    }

    private func makeBaseScene() -> Scene {
        let material = Material(name: "Clay", baseColor: Vec4(0.6, 0.3, 0.2, 1), roughness: 0.62)
        let primitive = MeshPrimitive(
            name: "Triangle",
            positions: [Vec3(-0.5, -0.5, 0), Vec3(0.5, -0.5, 0), Vec3(0, 0.5, 0)],
            normals: [Vec3(0, 0, 1), Vec3(0, 0, 1), Vec3(0, 0, 1)],
            indices: [0, 1, 2],
            materialIndex: 0
        )
        let mesh = Mesh(name: "Mesh", primitives: [primitive])
        let instance = MeshInstance(name: "Hero", meshIndex: 0, worldMatrix: Mat4.translation(Vec3(1, 2, 3)))
        let camera = CameraDescription(
            name: "MainCam",
            worldMatrix: Mat4.translation(Vec3(0, 2, 6)),
            yfov: 40 * .pi / 180,
            znear: 0.05,
            zfar: 500
        )
        return Scene(
            name: "TestSet",
            materials: [material],
            meshes: [mesh],
            instances: [instance],
            camera: camera,
            bounds: AABB(min: Vec3(-2, -1, 0), max: Vec3(2, 3, 4))
        )
    }

    private func makeDocument() -> SceneDocument {
        SceneDocument(importing: makeBaseScene(), glbPath: "samples/test.glb")
    }

    private func makeRiggedExtraScene() -> Scene {
        let material = Material(name: "RigClay", baseColor: Vec4(0.2, 0.3, 0.8, 1), roughness: 0.5)
        let primitive = MeshPrimitive(
            name: "Skinned",
            positions: [Vec3(0, 1, 0), Vec3(0, 2, 0), Vec3(0, 1, 0)],
            normals: [Vec3(0, 0, 1), Vec3(0, 0, 1), Vec3(0, 0, 1)],
            indices: [0, 1, 2],
            materialIndex: 0,
            skinInfluences: [
                SkinInfluence(joints: SIMD4<UInt16>(0, 0, 0, 0), weights: Vec4(1, 0, 0, 0)),
                SkinInfluence(joints: SIMD4<UInt16>(1, 0, 0, 0), weights: Vec4(1, 0, 0, 0)),
                SkinInfluence(joints: SIMD4<UInt16>(0, 1, 0, 0), weights: Vec4(0.5, 0.5, 0, 0)),
            ]
        )
        let skeleton = Skeleton(
            name: "TestRig",
            jointNames: ["Root", "Child"],
            parentIndices: [nil, 0],
            restLocalMatrices: [.identity, Mat4.translation(Vec3(0, 1, 0))],
            inverseBindMatrices: [.identity, Mat4.translation(Vec3(0, -1, 0))]
        )
        return Scene(
            name: "Rigged",
            materials: [material],
            meshes: [Mesh(name: "SkinnedMesh", primitives: [primitive])],
            instances: [MeshInstance(name: "RiggedHero", meshIndex: 0, worldMatrix: .identity, skinIndex: 0)],
            camera: nil,
            bounds: AABB(min: Vec3(-1, 0, -1), max: Vec3(1, 2, 1)),
            skeletons: [skeleton]
        )
    }

    // MARK: - Shot camera

    func testShotCameraUsesActiveCameraNotFreeOrbit() {
        let doc = makeDocument()
        let shot = doc.shotCamera(sceneCenter: Vec3(0, 1, 0))
        assertVec(shot.position(), Vec3(0, 2, 6))
        let forward = (shot.target - shot.position()).normalized()
        assertVec(forward, Vec3(0, 0, -1))
        XCTAssertEqual(shot.fovY, 40 * .pi / 180, accuracy: 1e-4)

        // A different active camera changes the shot camera.
        var moved = doc
        moved.cameras[0].position = Vec3(4, 3, 8)
        moved.cameras[0].rotationDegrees = Vec3(-10, 25, 0)
        let movedShot = moved.shotCamera(sceneCenter: Vec3(0, 1, 0))
        assertVec(movedShot.position(), Vec3(4, 3, 8))
        assertVec((movedShot.target - movedShot.position()).normalized(), moved.cameras[0].cameraDescription.forward)
    }

    func testKeyedCameraShotFollowsFrame() {
        var doc = makeDocument()
        let id = doc.cameras[0].id
        doc.setKeyframe(targetID: id, channel: .position, frame: 0, value: Vec3(0, 2, 6), interpolation: .linear)
        doc.setKeyframe(targetID: id, channel: .position, frame: 10, value: Vec3(0, 2, 16), interpolation: .linear)
        let at5 = doc.evaluated(atFrame: 5)
        let shot = at5.shotCamera(sceneCenter: Vec3(0, 1, 0))
        assertVec(shot.position(), Vec3(0, 2, 11))
    }

    func testFrameActiveCameraWritesOrbitViewOntoShotCamera() {
        var doc = makeDocument()
        let originalID = doc.activeCamera!.id
        let originalName = doc.activeCamera!.name
        let orbit = OrbitCamera(target: Vec3(1, 2, 3), azimuth: 0.7, elevation: 0.3, distance: 7, fovY: 0.6)
        let framed = doc.frameActiveCamera(from: orbit)
        XCTAssertEqual(framed.id, originalID)
        XCTAssertEqual(framed.name, originalName)
        XCTAssertEqual(doc.cameras.count, 1)
        assertVec(framed.position, orbit.position())
        assertVec(framed.cameraDescription.forward, (orbit.target - orbit.position()).normalized())
        XCTAssertEqual(framed.yfovDegrees, orbit.fovY * 180 / .pi, accuracy: 1e-3)
        // The shot camera now matches the view that was framed.
        let shot = doc.shotCamera(sceneCenter: Vec3(0, 1, 0))
        assertVec(shot.position(), orbit.position())
    }

    func testFrameActiveCameraAddsCameraWhenNone() {
        var doc = makeDocument()
        doc.cameras = []
        doc.activeCameraID = nil
        let orbit = OrbitCamera(target: .zero, azimuth: 0.4, elevation: 0.2, distance: 5)
        let framed = doc.frameActiveCamera(from: orbit)
        XCTAssertEqual(doc.cameras.count, 1)
        XCTAssertEqual(doc.activeCameraID, framed.id)
        assertVec(framed.position, orbit.position())
    }

    // MARK: - Undo history

    func testUndoHistoryRecordsUndoesAndRedoes() {
        var history = UndoHistory<Int>(limit: 3)
        XCTAssertFalse(history.canUndo)
        XCTAssertFalse(history.canRedo)
        history.record(0)
        history.record(1)
        history.record(2)
        XCTAssertTrue(history.canUndo)
        XCTAssertEqual(history.undo(current: 3), 2)
        XCTAssertEqual(history.undo(current: 2), 1)
        XCTAssertTrue(history.canRedo)
        XCTAssertEqual(history.redo(current: 1), 2)
        XCTAssertEqual(history.redo(current: 2), 3)
        XCTAssertNil(history.redo(current: 3))

        // A new edit clears redo.
        history.record(3)
        XCTAssertFalse(history.canRedo)

        // The stack is capped.
        var capped = UndoHistory<Int>(limit: 2)
        capped.record(0)
        capped.record(1)
        capped.record(2)
        XCTAssertEqual(capped.undo(current: 3), 2)
        XCTAssertEqual(capped.undo(current: 2), 1)
        XCTAssertNil(capped.undo(current: 1))
    }

    // MARK: - Point lights

    func testPointLightsFlowIntoRenderSettings() {
        var doc = makeDocument()
        let point = doc.addLight(kind: .point)
        doc.lights[doc.lights.count - 1].position = Vec3(1, 2, 3)
        doc.lights[doc.lights.count - 1].color = Vec3(1, 0.5, 0.25)
        doc.lights[doc.lights.count - 1].intensity = 2
        let settings = doc.renderSettings
        XCTAssertEqual(settings.pointLights.count, 1)
        assertVec(settings.pointLights[0].position, Vec3(1, 2, 3))
        assertVec(settings.pointLights[0].color, Vec3(2, 1, 0.5))

        // Disabled point lights are left out.
        doc.lights[doc.lights.count - 1].enabled = false
        XCTAssertTrue(doc.renderSettings.pointLights.isEmpty)

        // At most four point lights reach the renderer.
        var many = makeDocument()
        for _ in 0..<6 {
            let light = many.addLight(kind: .point)
            many.lights[many.lights.count - 1].intensity = 1
            _ = light
        }
        XCTAssertEqual(many.renderSettings.pointLights.count, 4)
        _ = point
    }

    func testAutomaticRigBindsAndDeformsAnySceneObject() throws {
        let base = makeBaseScene()
        var doc = makeDocument()
        var rig = try RigDefinition.automaticRig(for: base.meshes[0], name: "Hero Rig")
        XCTAssertEqual(rig.bones.count, 2)
        XCTAssertEqual(rig.bones[1].parentIndex, 0)
        XCTAssertEqual(rig.influencesByPrimitive.count, 1)
        XCTAssertEqual(rig.influencesByPrimitive[0].count, base.meshes[0].primitives[0].positions.count)
        for influence in rig.influencesByPrimitive[0] {
            let total = influence.weights.x + influence.weights.y + influence.weights.z + influence.weights.w
            XCTAssertEqual(total, 1, accuracy: 1e-4)
        }

        doc.objects[0].rigging = rig
        let restScene = doc.makeScene(base: base)
        let restMesh = restScene.meshes[restScene.instances[0].meshIndex]
        for index in base.meshes[0].primitives[0].positions.indices {
            assertVec(
                restMesh.primitives[0].positions[index],
                base.meshes[0].primitives[0].positions[index]
            )
        }

        rig.jointRotations[1] = Vec3(0, 0, 45)
        doc.objects[0].rigging = rig
        let posedScene = doc.makeScene(base: base)
        let posedMesh = posedScene.meshes[posedScene.instances[0].meshIndex]
        XCTAssertNotEqual(posedMesh.primitives[0].positions, base.meshes[0].primitives[0].positions)

        let encoded = try JSONEncoder().encode(doc)
        XCTAssertEqual(try SceneDocument.decode(encoded), doc)
    }

    func testRigHierarchyCanAddAndRemoveLeafBonesWithoutCycles() throws {
        let mesh = makeBaseScene().meshes[0]
        var rig = try RigDefinition.automaticRig(for: mesh, name: "Test")
        let leaf = try XCTUnwrap(rig.addChildBone(to: 1, name: "Hand"))
        XCTAssertEqual(rig.bones[leaf].parentIndex, 1)
        XCTAssertFalse(rig.setParent(of: 0, to: leaf))
        XCTAssertFalse(rig.removeLeafBone(at: 1))
        XCTAssertTrue(rig.removeLeafBone(at: leaf))
        XCTAssertEqual(rig.bones.count, 2)
        XCTAssertNoThrow(try rig.rebindWeights(to: mesh))
    }

    // MARK: - Scene list editing

    func testSceneListRenameDuplicateDeleteForAllKinds() {
        var doc = makeDocument()
        var base = makeBaseScene()
        let added = doc.addAsset(
            from: makeRiggedExtraScene(),
            baseScene: &base,
            name: "Dog",
            glbPath: "library/dog.glb",
            placement: .zero
        )
        let characterID = added.characterID!
        doc.setCharacterPoseKey(characterID: characterID, frame: 0, jointRotations: [.zero, .zero])

        // Mesh object
        let objectID = doc.objects[0].id
        XCTAssertTrue(doc.renameObject(objectID, to: "Hero Renamed"))
        XCTAssertEqual(doc.objects[0].name, "Hero Renamed")
        XCTAssertFalse(doc.renameObject(objectID, to: "   "))
        let objectCopy = doc.duplicateObject(objectID)!
        XCTAssertNotEqual(objectCopy.id, objectID)
        XCTAssertEqual(objectCopy.name, "Hero Renamed Copy")
        XCTAssertEqual(doc.objects.count, 2)
        XCTAssertTrue(doc.deleteObject(objectCopy.id))
        XCTAssertEqual(doc.objects.count, 1)

        // Light
        let lightID = doc.lights[0].id
        XCTAssertTrue(doc.renameLight(lightID, to: "Warm Key"))
        XCTAssertEqual(doc.lights[0].name, "Warm Key")
        let lightCopy = doc.duplicateLight(lightID)!
        XCTAssertEqual(lightCopy.name, "Warm Key Copy")
        XCTAssertEqual(doc.lights.count, 2)
        XCTAssertTrue(doc.deleteLight(lightCopy.id))
        XCTAssertEqual(doc.lights.count, 1)

        // Camera: deleting the active camera picks another one.
        let cameraID = doc.cameras[0].id
        XCTAssertTrue(doc.renameCamera(cameraID, to: "Shot A"))
        XCTAssertEqual(doc.cameras[0].name, "Shot A")
        let cameraCopy = doc.duplicateCamera(cameraID)!
        XCTAssertEqual(cameraCopy.name, "Shot A Copy")
        XCTAssertEqual(doc.cameras.count, 2)
        XCTAssertEqual(doc.activeCameraID, cameraID)
        XCTAssertTrue(doc.deleteCamera(cameraID))
        XCTAssertEqual(doc.cameras.count, 1)
        XCTAssertEqual(doc.activeCameraID, cameraCopy.id)

        // Character: duplicate keeps poses with fresh key ids.
        XCTAssertTrue(doc.renameCharacter(characterID, to: "Sakerton"))
        XCTAssertEqual(doc.sceneCharacters[0].name, "Sakerton")
        let characterCopy = doc.duplicateCharacter(characterID)!
        XCTAssertNotEqual(characterCopy.id, characterID)
        XCTAssertEqual(characterCopy.name, "Sakerton Copy")
        XCTAssertEqual(characterCopy.poseKeyframes?.count, 1)
        XCTAssertNotEqual(characterCopy.poseKeyframes?.first?.id, doc.sceneCharacters[0].poseKeyframes?.first?.id)
        XCTAssertEqual(doc.sceneCharacters.count, 2)
        XCTAssertTrue(doc.deleteCharacter(characterCopy.id))
        XCTAssertEqual(doc.sceneCharacters.count, 1)
        XCTAssertTrue(doc.deleteCharacter(characterID))
        XCTAssertTrue(doc.sceneCharacters.isEmpty)
        XCTAssertNil(doc.characters)
    }

    func testDeletingKeyLightSelectsAnotherDirectionalLight() {
        var doc = makeDocument()
        let firstID = doc.lights[0].id
        let second = doc.addLight(kind: .directional)
        doc.selectKeyLight(firstID)
        XCTAssertTrue(doc.deleteLight(firstID))
        XCTAssertEqual(doc.keyLightID, second.id)
    }

    // MARK: - Version and bundled resources

    func testVersionConstantIsSet() {
        XCTAssertEqual(ToonStudioVersion.name, "Toon Studio")
        XCTAssertFalse(ToonStudioVersion.version.isEmpty)
        XCTAssertTrue(ToonStudioVersion.version.contains("."))
        XCTAssertEqual(ToonStudioVersion.displayString, "Toon Studio \(ToonStudioVersion.version)")
    }

    func testDefaultLibraryFoldersIncludeBundledResourceFolder() throws {
        let home = URL(fileURLWithPath: "/Users/tester")
        let scene = URL(fileURLWithPath: "/tmp/show/episode.toonscene")
        let resources = FileManager.default.temporaryDirectory
            .appendingPathComponent("toon-res-\(UUID().uuidString)/library", isDirectory: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: resources.deletingLastPathComponent()) }

        let folders = PropLibrary.defaultFolders(homeDirectory: home, sceneURL: scene, resourceFolder: resources)
        XCTAssertEqual(folders.count, 3)
        XCTAssertEqual(folders[2].standardizedFileURL.path, resources.standardizedFileURL.path)
        // Without the resource folder the old behavior is unchanged.
        XCTAssertEqual(PropLibrary.defaultFolders(homeDirectory: home, sceneURL: scene).count, 2)
    }

    // MARK: - Viewport picking and drag math

    func testViewportPickHitsMeshAndMissesEmptySpace() {
        let scene = makeBaseScene()
        // Camera looks straight at the triangle at (1, 2, 3) from 5 units away.
        let camera = OrbitCamera(target: Vec3(1, 2, 3), azimuth: 0, elevation: 0, distance: 5)
        let aspect: Float = 16.0 / 9.0
        let hit = ViewportMath.pick(scene: scene, camera: camera, aspect: aspect, normalizedX: 0.5, normalizedY: 0.5)
        XCTAssertNotNil(hit)
        XCTAssertEqual(hit?.instanceName, "Hero")
        XCTAssertEqual(hit?.instanceIndex, 0)
        XCTAssertEqual(hit?.distance ?? 0, 5, accuracy: 0.05)
        assertVec(hit!.worldPoint, Vec3(1, 2, 3), accuracy: 0.05)

        let miss = ViewportMath.pick(scene: scene, camera: camera, aspect: aspect, normalizedX: 0.02, normalizedY: 0.02)
        XCTAssertNil(miss)
    }

    func testViewportPickRespectsInstanceTransform() {
        var scene = makeBaseScene()
        scene.instances[0].worldMatrix = Mat4.translation(Vec3(0, 0, 0)) * Mat4.scale(Vec3(2, 2, 2))
        let camera = OrbitCamera(target: .zero, azimuth: 0, elevation: 0, distance: 5)
        let hit = ViewportMath.pick(scene: scene, camera: camera, aspect: 16.0 / 9.0, normalizedX: 0.5, normalizedY: 0.5)
        XCTAssertNotNil(hit)
        XCTAssertEqual(hit?.distance ?? 0, 5, accuracy: 0.05)
    }

    func testViewportDragTranslationAndRotation() {
        let camera = OrbitCamera(target: .zero, azimuth: 0, elevation: 0, distance: 5)
        let right = ViewportMath.dragTranslation(
            deltaX: 10,
            deltaY: 0,
            camera: camera,
            viewportHeight: 600,
            distance: 5
        )
        XCTAssertGreaterThan(right.x, 0)
        XCTAssertEqual(right.y, 0, accuracy: 1e-4)
        XCTAssertEqual(right.z, 0, accuracy: 1e-4)

        let down = ViewportMath.dragTranslation(
            deltaX: 0,
            deltaY: 10,
            camera: camera,
            viewportHeight: 600,
            distance: 5
        )
        XCTAssertLessThan(down.y, 0)
        XCTAssertEqual(down.x, 0, accuracy: 1e-4)

        let rotation = ViewportMath.dragRotation(deltaX: 10, deltaY: 10)
        XCTAssertEqual(rotation.x, -5, accuracy: 1e-4)
        XCTAssertEqual(rotation.y, 5, accuracy: 1e-4)
        XCTAssertEqual(rotation.z, 0, accuracy: 1e-4)
    }
}
