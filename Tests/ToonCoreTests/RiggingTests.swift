import XCTest
@testable import ToonCore

final class RiggingTests: XCTestCase {
    // MARK: - Helpers

    private func assertVec(_ a: Vec3, _ b: Vec3, accuracy: Float = 1e-3, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.x, b.x, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(a.y, b.y, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(a.z, b.z, accuracy: accuracy, file: file, line: line)
    }

    /// Two-joint skeleton: root at the origin, child one unit up.
    private func makeSkeleton() -> Skeleton {
        Skeleton(
            name: "TestRig",
            jointNames: ["Root", "Child"],
            parentIndices: [nil, 0],
            restLocalMatrices: [.identity, Mat4.translation(Vec3(0, 1, 0))],
            inverseBindMatrices: [.identity, Mat4.translation(Vec3(0, -1, 0))]
        )
    }

    private func makeSkinnedMesh() -> Mesh {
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
        return Mesh(name: "SkinnedMesh", primitives: [primitive])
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

    private func makeRiggedExtraScene() -> Scene {
        let material = Material(name: "RigClay", baseColor: Vec4(0.2, 0.3, 0.8, 1), roughness: 0.5)
        let instance = MeshInstance(name: "RiggedHero", meshIndex: 0, worldMatrix: .identity, skinIndex: 0)
        return Scene(
            name: "Rigged",
            materials: [material],
            meshes: [makeSkinnedMesh()],
            instances: [instance],
            camera: nil,
            bounds: AABB(min: Vec3(-1, 0, -1), max: Vec3(1, 2, 1)),
            skeletons: [makeSkeleton()]
        )
    }

    // MARK: - Skeleton and skinning math

    func testRestPoseSkinMatricesAreIdentity() {
        let skeleton = makeSkeleton()
        let matrices = skeleton.skinMatrices(jointRotations: [.zero, .zero])
        for matrix in matrices {
            assertVec(matrix.transformPoint(Vec3(0, 1, 0)), Vec3(0, 1, 0))
            assertVec(matrix.transformPoint(Vec3(0, 2, 0)), Vec3(0, 2, 0))
        }
    }

    func testRootRotationMovesChildJoint() {
        let skeleton = makeSkeleton()
        let matrices = skeleton.skinMatrices(jointRotations: [Vec3(0, 0, 90), .zero])
        // Root-weighted vertex at (0, 1, 0) turns 90 degrees around Z.
        assertVec(matrices[0].transformPoint(Vec3(0, 1, 0)), Vec3(-1, 0, 0))
        // Child-weighted vertex at (0, 2, 0) follows the rotated child joint.
        assertVec(matrices[1].transformPoint(Vec3(0, 2, 0)), Vec3(-2, 0, 0))
    }

    func testChildRotationOnlyMovesChildVertices() {
        let skeleton = makeSkeleton()
        let matrices = skeleton.skinMatrices(jointRotations: [.zero, Vec3(0, 0, 90)])
        assertVec(matrices[0].transformPoint(Vec3(0, 1, 0)), Vec3(0, 1, 0))
        // Child joint sits at (0, 1, 0); vertex at (0, 2, 0) is one unit above it.
        assertVec(matrices[1].transformPoint(Vec3(0, 2, 0)), Vec3(-1, 1, 0))
    }

    func testSkinningBlendsWeightsAndUpdatesNormals() {
        let skeleton = makeSkeleton()
        let mesh = makeSkinnedMesh()
        let deformed = Skinning.deformedMesh(
            mesh,
            skeleton: skeleton,
            jointRotations: [Vec3(0, 0, 90), .zero]
        )
        let primitive = deformed.primitives[0]
        XCTAssertNil(primitive.skinInfluences)
        XCTAssertEqual(primitive.positions.count, 3)
        assertVec(primitive.positions[0], Vec3(-1, 0, 0))
        assertVec(primitive.positions[1], Vec3(-2, 0, 0))
        // Half root, half child: both map (0, 1, 0) to (-1, 0, 0).
        assertVec(primitive.positions[2], Vec3(-1, 0, 0))
        // Normal (0, 0, 1) stays (0, 0, 1) under a Z rotation.
        assertVec(primitive.normals[0], Vec3(0, 0, 1))
    }

    // MARK: - Pose keyframes

    func testPoseInterpolationLinearAndEase() {
        let linear = RigCharacter(
            name: "Dog",
            skeletonIndex: 0,
            meshIndices: [0],
            jointRotations: [.zero, .zero],
            poseKeyframes: [
                PoseKeyframe(frame: 0, interpolation: .linear, jointRotations: [.zero, .zero]),
                PoseKeyframe(frame: 10, interpolation: .linear, jointRotations: [Vec3(0, 0, 90), Vec3(10, 0, 0)]),
            ]
        )
        assertVec(linear.interpolatedPose(atFrame: 5)![0], Vec3(0, 0, 45))
        assertVec(linear.interpolatedPose(atFrame: 5)![1], Vec3(5, 0, 0))
        // Holds before the first and after the last pose.
        assertVec(linear.interpolatedPose(atFrame: -3)![0], Vec3(0, 0, 0))
        assertVec(linear.interpolatedPose(atFrame: 99)![0], Vec3(0, 0, 90))

        let eased = RigCharacter(
            name: "Dog",
            skeletonIndex: 0,
            meshIndices: [0],
            poseKeyframes: [
                PoseKeyframe(frame: 0, interpolation: .ease, jointRotations: [.zero]),
                PoseKeyframe(frame: 10, interpolation: .ease, jointRotations: [Vec3(0, 0, 90)]),
            ]
        )
        // Smoothstep at t = 0.2 is 0.104 -> 9.36 degrees.
        assertVec(eased.interpolatedPose(atFrame: 2)![0], Vec3(0, 0, 9.36))
        assertVec(eased.interpolatedPose(atFrame: 5)![0], Vec3(0, 0, 45))
    }

    func testPoseConstantInterpolationHoldsUntilNextPose() {
        let character = RigCharacter(
            name: "Dog",
            skeletonIndex: 0,
            meshIndices: [0],
            poseKeyframes: [
                PoseKeyframe(frame: 0, interpolation: .constant, jointRotations: [Vec3(0, 0, 10)]),
                PoseKeyframe(frame: 12, interpolation: .constant, jointRotations: [Vec3(0, 0, 50)]),
            ]
        )
        assertVec(character.interpolatedPose(atFrame: 0)![0], Vec3(0, 0, 10))
        assertVec(character.interpolatedPose(atFrame: 6)![0], Vec3(0, 0, 10))
        assertVec(character.interpolatedPose(atFrame: 11)![0], Vec3(0, 0, 10))
        assertVec(character.interpolatedPose(atFrame: 12)![0], Vec3(0, 0, 50))
        assertVec(character.interpolatedPose(atFrame: 24)![0], Vec3(0, 0, 50))
    }

    func testCapturedPoseDefaultsToConstantHold() {
        var doc = SceneDocument(importing: makeBaseScene(), glbPath: "samples/test.glb")
        var base = makeBaseScene()
        let added = doc.addAsset(
            from: makeRiggedExtraScene(),
            baseScene: &base,
            name: "Dog",
            glbPath: "library/dog.glb",
            placement: .zero
        )
        let characterID = added.characterID!
        doc.setCharacterJointRotation(characterID: characterID, jointIndex: 1, rotationDegrees: Vec3(0, 0, 30))
        XCTAssertTrue(doc.captureCharacterPose(characterID: characterID, frame: 12))
        XCTAssertEqual(doc.sceneCharacters[0].poseKeyframes?.first?.interpolation, .constant)
    }

    func testClearTimelineWithPoseOnlyShot() {
        var doc = SceneDocument(importing: makeBaseScene(), glbPath: "samples/test.glb")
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
        doc.setCharacterPoseKey(characterID: characterID, frame: 12, jointRotations: [.zero, Vec3(0, 0, 45)])
        XCTAssertTrue(doc.animationTracks.isEmpty)
        XCTAssertTrue(doc.hasTimelineContent)
        doc.clearTimeline()
        XCTAssertFalse(doc.hasTimelineContent)
        XCTAssertNil(doc.sceneCharacters[0].poseKeyframes)
    }

    func testCharacterWithoutPosesReturnsNil() {
        let character = RigCharacter(name: "Dog", skeletonIndex: 0, meshIndices: [0])
        XCTAssertNil(character.interpolatedPose(atFrame: 0))
    }

    func testCapturePoseStoresCurrentRotationsAndReplacesSameFrame() {
        var doc = SceneDocument(importing: makeBaseScene(), glbPath: "samples/test.glb")
        var base = makeBaseScene()
        let added = doc.addAsset(
            from: makeRiggedExtraScene(),
            baseScene: &base,
            name: "Dog",
            glbPath: "library/dog.glb",
            placement: Vec3(0, 0, 0)
        )
        let characterID = added.characterID!
        doc.setCharacterJointRotation(characterID: characterID, jointIndex: 1, rotationDegrees: Vec3(0, 0, 30))
        XCTAssertTrue(doc.captureCharacterPose(characterID: characterID, frame: 4, interpolation: .linear))
        XCTAssertEqual(doc.sceneCharacters[0].poseKeyframes?.count, 1)
        assertVec(doc.sceneCharacters[0].poseKeyframes![0].jointRotations[1], Vec3(0, 0, 30))
        XCTAssertEqual(doc.sceneCharacters[0].poseKeyframes![0].interpolation, .linear)

        doc.setCharacterJointRotation(characterID: characterID, jointIndex: 1, rotationDegrees: Vec3(0, 0, 60))
        XCTAssertTrue(doc.captureCharacterPose(characterID: characterID, frame: 4))
        XCTAssertEqual(doc.sceneCharacters[0].poseKeyframes?.count, 1)
        assertVec(doc.sceneCharacters[0].poseKeyframes![0].jointRotations[1], Vec3(0, 0, 60))
        // Existing interpolation is kept when not given.
        XCTAssertEqual(doc.sceneCharacters[0].poseKeyframes![0].interpolation, .linear)

        doc.removeCharacterPoseKey(characterID: characterID, frame: 4)
        XCTAssertNil(doc.sceneCharacters[0].poseKeyframes)
    }

    func testEvaluatedAppliesInterpolatedPoseAtFrame() {
        var doc = SceneDocument(importing: makeBaseScene(), glbPath: "samples/test.glb")
        var base = makeBaseScene()
        let added = doc.addAsset(
            from: makeRiggedExtraScene(),
            baseScene: &base,
            name: "Dog",
            glbPath: "library/dog.glb",
            placement: .zero
        )
        let characterID = added.characterID!
        doc.setCharacterPoseKey(characterID: characterID, frame: 0, jointRotations: [.zero, .zero], interpolation: .linear)
        doc.setCharacterPoseKey(characterID: characterID, frame: 10, jointRotations: [.zero, Vec3(0, 0, 90)], interpolation: .linear)
        let evaluated = doc.evaluated(atFrame: 5)
        assertVec(evaluated.sceneCharacters[0].jointRotations[1], Vec3(0, 0, 45))
        XCTAssertTrue(doc.hasAnyKeyframes(targetID: characterID))
        XCTAssertEqual(doc.allKeyframeFrames(targetID: characterID), [0, 10])
    }

    func testAuthoredRigPoseKeysParticipateInTimelineOperations() throws {
        var doc = SceneDocument(importing: makeBaseScene(), glbPath: "samples/test.glb")
        var rigging = try RigDefinition.automaticRig(for: makeSkinnedMesh(), name: "Prop Rig")
        let objectID = doc.objects[0].id
        rigging.jointRotations[0] = Vec3(0, 0, 10)
        rigging.capturePose(atFrame: 0, interpolation: .linear)
        rigging.jointRotations[0] = Vec3(0, 0, 50)
        rigging.capturePose(atFrame: 10, interpolation: .linear)
        doc.objects[0].rigging = rigging

        XCTAssertTrue(doc.hasTimelineContent)
        XCTAssertTrue(doc.hasAnyKeyframes(targetID: objectID))
        XCTAssertEqual(doc.allKeyframeFrames(targetID: objectID), [0, 10])
        assertVec(doc.evaluated(atFrame: 5).objects[0].rigging!.jointRotations[0], Vec3(0, 0, 30))

        doc.setInterpolationForKeys(targetID: objectID, frame: 10, interpolation: .ease)
        XCTAssertEqual(doc.objects[0].rigging?.poseKeyframes?.last?.interpolation, .ease)
        doc.removeKeyframes(targetID: objectID, frame: 0)
        XCTAssertEqual(doc.allKeyframeFrames(targetID: objectID), [10])
        doc.clearTimeline()
        XCTAssertFalse(doc.hasTimelineContent)
        XCTAssertNil(doc.objects[0].rigging?.poseKeyframes)
    }

    // MARK: - Adding assets and rendering scene

    func testAddAssetRecordsOffsetsAndCreatesCharacter() {
        var doc = SceneDocument(importing: makeBaseScene(), glbPath: "samples/test.glb")
        var base = makeBaseScene()
        let added = doc.addAsset(
            from: makeRiggedExtraScene(),
            baseScene: &base,
            name: "Dog",
            glbPath: "library/dog.glb",
            placement: Vec3(1, 0, 2)
        )
        XCTAssertEqual(added.asset.materialOffset, 1)
        XCTAssertEqual(added.asset.meshOffset, 1)
        XCTAssertEqual(added.asset.skeletonOffset, 0)
        XCTAssertTrue(added.asset.isCharacter)
        XCTAssertNotNil(added.characterID)
        XCTAssertTrue(added.objectIDs.isEmpty)

        XCTAssertEqual(doc.materials.count, 2)
        XCTAssertEqual(doc.sceneCharacters.count, 1)
        let character = doc.sceneCharacters[0]
        XCTAssertEqual(character.skeletonIndex, 0)
        XCTAssertEqual(character.meshIndices, [1])
        XCTAssertEqual(character.jointRotations.count, 2)
        assertVec(character.position, Vec3(1, 0, 2))

        XCTAssertEqual(base.meshes.count, 2)
        XCTAssertEqual(base.materials.count, 2)
        XCTAssertEqual(base.skeletons.count, 1)
        XCTAssertEqual(base.meshes[1].primitives[0].materialIndex, 1)
        // Bounds grow to include the placed character.
        XCTAssertEqual(base.bounds.max.x, 2, accuracy: 1e-4)
        XCTAssertEqual(base.bounds.max.z, 4, accuracy: 1e-4)
    }

    func testAddStaticPropCreatesObjectAtPlacement() {
        var doc = SceneDocument(importing: makeBaseScene(), glbPath: "samples/test.glb")
        var base = makeBaseScene()
        let propScene = Scene(
            name: "Crate",
            materials: [Material(name: "Wood", baseColor: Vec4(0.5, 0.3, 0.1, 1))],
            meshes: [Mesh(name: "CrateMesh", primitives: [
                MeshPrimitive(
                    name: "Crate",
                    positions: [Vec3(-0.5, 0, -0.5), Vec3(0.5, 0, -0.5), Vec3(0, 1, 0)],
                    normals: [Vec3(0, 1, 0), Vec3(0, 1, 0), Vec3(0, 1, 0)],
                    indices: [0, 1, 2],
                    materialIndex: 0
                ),
            ])],
            instances: [MeshInstance(name: "Crate", meshIndex: 0, worldMatrix: Mat4.translation(Vec3(0, 0.5, 0)))],
            camera: nil,
            bounds: AABB(min: Vec3(-0.5, 0, -0.5), max: Vec3(0.5, 1, 0.5))
        )
        let added = doc.addAsset(
            from: propScene,
            baseScene: &base,
            name: "Crate",
            glbPath: "library/crate.glb",
            placement: Vec3(2, 0, 0)
        )
        XCTAssertNil(added.characterID)
        XCTAssertEqual(added.objectIDs.count, 1)
        XCTAssertFalse(added.asset.isCharacter)
        XCTAssertEqual(doc.objects.count, 2)
        let object = doc.objects.first(where: { $0.id == added.objectIDs[0] })!
        assertVec(object.position, Vec3(2, 0.5, 0))
        XCTAssertEqual(object.meshIndex, 1)
    }

    func testMakeSceneAppendsDeformedCharacterMesh() {
        var doc = SceneDocument(importing: makeBaseScene(), glbPath: "samples/test.glb")
        var base = makeBaseScene()
        let added = doc.addAsset(
            from: makeRiggedExtraScene(),
            baseScene: &base,
            name: "Dog",
            glbPath: "library/dog.glb",
            placement: Vec3(0, 0, 0)
        )
        let characterID = added.characterID!
        doc.setCharacterJointRotation(characterID: characterID, jointIndex: 0, rotationDegrees: Vec3(0, 0, 90))
        let scene = doc.makeScene(base: base)
        // Base mesh + rest skinned mesh + deformed skinned mesh.
        XCTAssertEqual(scene.meshes.count, 3)
        XCTAssertEqual(scene.skeletons.count, 1)
        let deformed = scene.meshes[2].primitives[0]
        assertVec(deformed.positions[0], Vec3(-1, 0, 0))
        XCTAssertTrue(scene.instances.contains(where: { $0.meshIndex == 2 }))
        // The rest skinned mesh is not drawn directly.
        XCTAssertFalse(scene.instances.contains(where: { $0.meshIndex == 1 }))
    }

    // MARK: - Save and load

    func testSaveLoadRoundTripWithCharactersAndAssets() throws {
        var doc = SceneDocument(importing: makeBaseScene(), glbPath: "samples/test.glb")
        var base = makeBaseScene()
        let added = doc.addAsset(
            from: makeRiggedExtraScene(),
            baseScene: &base,
            name: "Dog",
            glbPath: "library/dog.glb",
            placement: Vec3(0, 0, 0)
        )
        let characterID = added.characterID!
        doc.setCharacterPoseKey(characterID: characterID, frame: 0, jointRotations: [.zero, .zero], interpolation: .ease)
        doc.setCharacterPoseKey(characterID: characterID, frame: 12, jointRotations: [.zero, Vec3(0, 0, 45)], interpolation: .linear)

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("toon-rig-\(UUID().uuidString).toonscene")
        defer { try? FileManager.default.removeItem(at: url) }
        try doc.save(to: url)
        let loaded = try SceneDocument.load(from: url)
        XCTAssertEqual(loaded.version, SceneDocument.currentVersion)
        XCTAssertEqual(loaded.sceneCharacters, doc.sceneCharacters)
        XCTAssertEqual(loaded.sceneAssets, doc.sceneAssets)
        XCTAssertEqual(loaded.materials, doc.materials)
    }

    func testOldVersionTwoDocumentStillDecodesWithoutCharacters() throws {
        var doc = SceneDocument(importing: makeBaseScene(), glbPath: "samples/test.glb")
        var base = makeBaseScene()
        _ = doc.addAsset(
            from: makeRiggedExtraScene(),
            baseScene: &base,
            name: "Dog",
            glbPath: "library/dog.glb",
            placement: .zero
        )
        let data = try JSONEncoder().encode(doc)
        var object = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        object["version"] = 2
        object.removeValue(forKey: "characters")
        object.removeValue(forKey: "assets")
        let oldData = try JSONSerialization.data(withJSONObject: object)
        let decoded = try SceneDocument.decode(oldData)
        XCTAssertEqual(decoded.version, 2)
        XCTAssertTrue(decoded.sceneCharacters.isEmpty)
        XCTAssertTrue(decoded.sceneAssets.isEmpty)
    }

    // MARK: - Prop library

    func testPropLibraryScanFindsGLBFilesSortedAndDeduplicated() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("toon-library-\(UUID().uuidString)", isDirectory: true)
        let second = root.appendingPathComponent("second", isDirectory: true)
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data().write(to: root.appendingPathComponent("zeta.glb"))
        try Data().write(to: root.appendingPathComponent("alpha.glb"))
        try Data().write(to: root.appendingPathComponent("notes.txt"))
        try Data().write(to: second.appendingPathComponent("beta.glb"))

        let items = PropLibrary.scan(folders: [root, second, root])
        XCTAssertEqual(items.map(\.name), ["alpha", "beta", "zeta"])
        XCTAssertEqual(items.count, 3)
    }

    func testDefaultLibraryFoldersIncludeSceneFolder() {
        let home = URL(fileURLWithPath: "/Users/tester")
        let scene = URL(fileURLWithPath: "/tmp/show/episode.toonscene")
        let folders = PropLibrary.defaultFolders(homeDirectory: home, sceneURL: scene)
        XCTAssertEqual(folders.count, 2)
        XCTAssertEqual(folders[0].path, "/Users/tester/Developer/toon-renderer/library")
        XCTAssertEqual(folders[1].path, "/tmp/show")
    }

    // MARK: - Real exported dog asset

    func testSakertonGLBLoadsSkeletonAndSkinWeights() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("library/sakerton_rigged.glb")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: url.path), "library/sakerton_rigged.glb not present")
        let scene = try GLBLoader.load(contentsOf: url)
        XCTAssertEqual(scene.skeletons.count, 1)
        let skeleton = scene.skeletons[0]
        XCTAssertEqual(skeleton.jointCount, 160)
        XCTAssertEqual(skeleton.parentIndices.count, 160)
        XCTAssertEqual(skeleton.inverseBindMatrices.count, 160)
        XCTAssertTrue(scene.instances.contains(where: { $0.skinIndex == 0 }))
        let skinnedPrimitives = scene.meshes.flatMap(\.primitives).filter { $0.skinInfluences != nil }
        XCTAssertFalse(skinnedPrimitives.isEmpty)
        for primitive in skinnedPrimitives {
            XCTAssertEqual(primitive.skinInfluences?.count, primitive.positions.count)
        }

        // Rotating the root joint must move the skinned mesh.
        var rotations = Array(repeating: Vec3.zero, count: skeleton.jointCount)
        rotations[0] = Vec3(0, 0, 30)
        let rest = Skinning.deformedMesh(scene.meshes[0], skeleton: skeleton, jointRotations: Array(repeating: .zero, count: skeleton.jointCount))
        let posed = Skinning.deformedMesh(scene.meshes[0], skeleton: skeleton, jointRotations: rotations)
        XCTAssertNotEqual(rest.primitives[0].positions, posed.primitives[0].positions)
    }
}
