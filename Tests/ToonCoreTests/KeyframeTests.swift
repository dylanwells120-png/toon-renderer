import XCTest
@testable import ToonCore

final class KeyframeTests: XCTestCase {
    // MARK: - Helpers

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

    private func assertVec(_ a: Vec3, _ b: Vec3, accuracy: Float = 1e-4, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.x, b.x, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(a.y, b.y, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(a.z, b.z, accuracy: accuracy, file: file, line: line)
    }

    // MARK: - Track evaluation and interpolation

    func testEmptyTrackReturnsNil() {
        let track = KeyframeTrack(targetID: UUID(), channel: .position)
        XCTAssertNil(track.value(atFrame: 0))
        XCTAssertTrue(track.frames.isEmpty)
    }

    func testSingleKeyHoldsBeforeAndAfter() {
        let track = KeyframeTrack(
            targetID: UUID(),
            channel: .position,
            keyframes: [Keyframe(frame: 5, value: Vec3(1, 2, 3))]
        )
        assertVec(track.value(atFrame: 0)!, Vec3(1, 2, 3))
        assertVec(track.value(atFrame: 5)!, Vec3(1, 2, 3))
        assertVec(track.value(atFrame: 100)!, Vec3(1, 2, 3))
    }

    func testTwoKeysHoldOutsideRange() {
        let track = KeyframeTrack(
            targetID: UUID(),
            channel: .position,
            keyframes: [
                Keyframe(frame: 10, interpolation: .linear, value: Vec3(10, 20, -10)),
                Keyframe(frame: 0, interpolation: .linear, value: Vec3(0, 0, 0)),
            ]
        )
        assertVec(track.value(atFrame: -5)!, Vec3(0, 0, 0))
        assertVec(track.value(atFrame: 0)!, Vec3(0, 0, 0))
        assertVec(track.value(atFrame: 5)!, Vec3(5, 10, -5))
        assertVec(track.value(atFrame: 10)!, Vec3(10, 20, -10))
        assertVec(track.value(atFrame: 50)!, Vec3(10, 20, -10))
        XCTAssertEqual(track.frames, [0, 10])
    }

    func testLinearInterpolation() {
        let track = KeyframeTrack(
            targetID: UUID(),
            channel: .position,
            keyframes: [
                Keyframe(frame: 0, interpolation: .linear, value: Vec3(0, 0, 0)),
                Keyframe(frame: 10, interpolation: .linear, value: Vec3(10, 20, -10)),
            ]
        )
        assertVec(track.value(atFrame: 2)!, Vec3(2, 4, -2))
        assertVec(track.value(atFrame: 5)!, Vec3(5, 10, -5))
        assertVec(track.value(atFrame: 8)!, Vec3(8, 16, -8))
    }

    func testEaseInterpolationUsesSmoothstep() {
        let track = KeyframeTrack(
            targetID: UUID(),
            channel: .position,
            keyframes: [
                Keyframe(frame: 0, interpolation: .ease, value: Vec3(0, 0, 0)),
                Keyframe(frame: 10, interpolation: .ease, value: Vec3(10, 20, -10)),
            ]
        )
        // t = 0.2 -> 0.2^2 * (3 - 0.4) = 0.104
        assertVec(track.value(atFrame: 2)!, Vec3(1.04, 2.08, -1.04))
        // t = 0.5 -> 0.5
        assertVec(track.value(atFrame: 5)!, Vec3(5, 10, -5))
        // t = 0.8 -> 0.896
        assertVec(track.value(atFrame: 8)!, Vec3(8.96, 17.92, -8.96))
    }

    func testConstantInterpolationHoldsUntilNextKey() {
        let track = KeyframeTrack(
            targetID: UUID(),
            channel: .position,
            keyframes: [
                Keyframe(frame: 0, interpolation: .constant, value: Vec3(1, 0, 0)),
                Keyframe(frame: 12, interpolation: .constant, value: Vec3(5, 0, 0)),
                Keyframe(frame: 24, interpolation: .constant, value: Vec3(9, 0, 0)),
            ]
        )
        assertVec(track.value(atFrame: 0)!, Vec3(1, 0, 0))
        assertVec(track.value(atFrame: 6)!, Vec3(1, 0, 0))
        assertVec(track.value(atFrame: 11)!, Vec3(1, 0, 0))
        assertVec(track.value(atFrame: 12)!, Vec3(5, 0, 0))
        assertVec(track.value(atFrame: 23)!, Vec3(5, 0, 0))
        assertVec(track.value(atFrame: 24)!, Vec3(9, 0, 0))
        assertVec(track.value(atFrame: 99)!, Vec3(9, 0, 0))
    }

    func testNewKeysDefaultToConstantHold() {
        XCTAssertEqual(Keyframe(frame: 0, value: .zero).interpolation, .constant)
        XCTAssertEqual(PoseKeyframe(frame: 0, jointRotations: [.zero]).interpolation, .constant)
        XCTAssertEqual(KeyInterpolation.constant.displayName, "Constant (Hold)")
        XCTAssertTrue(KeyInterpolation.allCases.contains(.linear))
        XCTAssertTrue(KeyInterpolation.allCases.contains(.ease))

        var doc = makeDocument()
        let id = doc.objects[0].id
        doc.setKeyframe(targetID: id, channel: .position, frame: 0, value: .zero)
        XCTAssertEqual(doc.interpolation(targetID: id, channel: .position, frame: 0), .constant)
    }

    func testSegmentUsesEarlierKeysInterpolation() {
        let track = KeyframeTrack(
            targetID: UUID(),
            channel: .position,
            keyframes: [
                Keyframe(frame: 0, interpolation: .linear, value: Vec3(0, 0, 0)),
                Keyframe(frame: 10, interpolation: .ease, value: Vec3(10, 0, 0)),
                Keyframe(frame: 20, interpolation: .linear, value: Vec3(20, 0, 0)),
            ]
        )
        // 0 -> 10 uses key 0 (linear): frame 2 -> 2
        XCTAssertEqual(track.value(atFrame: 2)!.x, 2, accuracy: 1e-4)
        // 10 -> 20 uses key 10 (ease): frame 12 -> 10 + 10 * 0.104
        XCTAssertEqual(track.value(atFrame: 12)!.x, 11.04, accuracy: 1e-4)
    }

    // MARK: - Key management

    func testSetKeyframeReplacesSameFrameAndKeepsOrder() {
        var doc = makeDocument()
        let id = doc.objects[0].id
        doc.setKeyframe(targetID: id, channel: .position, frame: 20, value: Vec3(20, 0, 0), interpolation: .linear)
        doc.setKeyframe(targetID: id, channel: .position, frame: 0, value: Vec3(0, 0, 0), interpolation: .ease)
        doc.setKeyframe(targetID: id, channel: .position, frame: 10, value: Vec3(10, 0, 0), interpolation: .linear)

        let track = doc.track(targetID: id, channel: .position)
        XCTAssertEqual(track?.frames, [0, 10, 20])
        XCTAssertEqual(doc.animationTracks.count, 1)

        // Replace the key at 10: value and interpolation change, no new key.
        doc.setKeyframe(targetID: id, channel: .position, frame: 10, value: Vec3(12, 3, 0), interpolation: .ease)
        let replaced = doc.track(targetID: id, channel: .position)
        XCTAssertEqual(replaced?.frames, [0, 10, 20])
        assertVec(replaced!.keyframes[1].value, Vec3(12, 3, 0))
        XCTAssertEqual(replaced!.keyframes[1].interpolation, .ease)
        XCTAssertEqual(doc.interpolation(targetID: id, channel: .position, frame: 10), .ease)
        XCTAssertNil(doc.interpolation(targetID: id, channel: .position, frame: 7))
    }

    func testRemoveKeyAndClearTimeline() {
        var doc = makeDocument()
        let objectID = doc.objects[0].id
        let cameraID = doc.cameras[0].id
        doc.setKeyframe(targetID: objectID, channel: .position, frame: 0, value: Vec3(0, 0, 0))
        doc.setKeyframe(targetID: objectID, channel: .position, frame: 10, value: Vec3(5, 0, 0))
        doc.setKeyframe(targetID: objectID, channel: .rotation, frame: 0, value: Vec3(0, 0, 0))
        doc.setKeyframe(targetID: cameraID, channel: .fov, frame: 3, value: Vec3(50, 0, 0))

        XCTAssertTrue(doc.hasKeyframes(targetID: objectID, channel: .position))
        XCTAssertTrue(doc.hasAnyKeyframes(targetID: cameraID))

        doc.removeKeyframe(targetID: objectID, channel: .position, frame: 0)
        XCTAssertEqual(doc.track(targetID: objectID, channel: .position)?.frames, [10])
        doc.removeKeyframe(targetID: objectID, channel: .position, frame: 10)
        XCTAssertNil(doc.track(targetID: objectID, channel: .position))
        XCTAssertFalse(doc.hasKeyframes(targetID: objectID, channel: .position))

        // Removing the last key at a frame removes the keys of every channel.
        doc.removeKeyframes(targetID: objectID, frame: 0)
        XCTAssertFalse(doc.hasAnyKeyframes(targetID: objectID))

        doc.clearTimeline()
        XCTAssertTrue(doc.animationTracks.isEmpty)
        XCTAssertNil(doc.tracks)
    }

    func testSetInterpolationForKeys() {
        var doc = makeDocument()
        let objectID = doc.objects[0].id
        let cameraID = doc.cameras[0].id
        doc.setKeyframe(targetID: objectID, channel: .position, frame: 0, value: .zero, interpolation: .linear)
        doc.setKeyframe(targetID: objectID, channel: .position, frame: 10, value: .zero, interpolation: .linear)
        doc.setKeyframe(targetID: cameraID, channel: .position, frame: 0, value: .zero, interpolation: .linear)

        doc.setInterpolationForKeys(targetID: objectID, frame: 0, interpolation: .ease)
        XCTAssertEqual(doc.interpolation(targetID: objectID, channel: .position, frame: 0), .ease)
        XCTAssertEqual(doc.interpolation(targetID: objectID, channel: .position, frame: 10), .linear)
        XCTAssertEqual(doc.interpolation(targetID: cameraID, channel: .position, frame: 0), .linear)

        doc.setInterpolationForKeys(targetID: nil, frame: 0, interpolation: .ease)
        XCTAssertEqual(doc.interpolation(targetID: cameraID, channel: .position, frame: 0), .ease)
    }

    func testAllKeyframeFramesUnion() {
        var doc = makeDocument()
        let objectID = doc.objects[0].id
        let lightID = doc.lights[0].id
        doc.setKeyframe(targetID: objectID, channel: .position, frame: 4, value: .zero)
        doc.setKeyframe(targetID: objectID, channel: .rotation, frame: 0, value: .zero)
        doc.setKeyframe(targetID: objectID, channel: .scale, frame: 4, value: .one)
        doc.setKeyframe(targetID: lightID, channel: .intensity, frame: 12, value: Vec3(2, 0, 0))

        XCTAssertEqual(doc.allKeyframeFrames(targetID: objectID), [0, 4])
        XCTAssertEqual(doc.allKeyframeFrames(targetID: lightID), [12])
        XCTAssertEqual(doc.allKeyframeFrames(), [0, 4, 12])
    }

    // MARK: - Document evaluation

    func testEvaluateObjectTransformChannels() {
        var doc = makeDocument()
        let id = doc.objects[0].id
        doc.setKeyframe(targetID: id, channel: .position, frame: 0, value: Vec3(0, 0, 0), interpolation: .linear)
        doc.setKeyframe(targetID: id, channel: .position, frame: 10, value: Vec3(10, 0, 0), interpolation: .linear)
        doc.setKeyframe(targetID: id, channel: .rotation, frame: 0, value: Vec3(0, 0, 0), interpolation: .linear)
        doc.setKeyframe(targetID: id, channel: .rotation, frame: 10, value: Vec3(0, 0, 90), interpolation: .linear)
        doc.setKeyframe(targetID: id, channel: .scale, frame: 0, value: Vec3(1, 1, 1), interpolation: .linear)
        doc.setKeyframe(targetID: id, channel: .scale, frame: 10, value: Vec3(3, 3, 3), interpolation: .linear)

        let at5 = doc.evaluated(atFrame: 5)
        assertVec(at5.objects[0].position, Vec3(5, 0, 0))
        assertVec(at5.objects[0].rotationDegrees, Vec3(0, 0, 45))
        assertVec(at5.objects[0].scale, Vec3(2, 2, 2))

        // Original document is untouched.
        assertVec(doc.objects[0].position, Vec3(1, 2, 3))

        // Evaluating the same frame twice gives the same result.
        XCTAssertEqual(doc.evaluated(atFrame: 5), at5)

        // The render scene uses the evaluated transform: scale 2, rotate 45, move 5.
        let built = doc.makeScene(base: makeBaseScene(), atFrame: 5)
        let expected = Vec3(
            5 + 2 * cos(Float.pi / 4),
            2 * sin(Float.pi / 4),
            0
        )
        assertVec(built.instances[0].worldMatrix.transformPoint(Vec3(1, 0, 0)), expected, accuracy: 1e-3)

        // Holds before the first key and after the last key.
        assertVec(doc.evaluated(atFrame: -10).objects[0].position, Vec3(0, 0, 0))
        assertVec(doc.evaluated(atFrame: 99).objects[0].position, Vec3(10, 0, 0))
    }

    func testEvaluateCameraChannels() {
        var doc = makeDocument()
        let id = doc.cameras[0].id
        doc.setKeyframe(targetID: id, channel: .position, frame: 0, value: Vec3(0, 2, 6), interpolation: .linear)
        doc.setKeyframe(targetID: id, channel: .position, frame: 10, value: Vec3(0, 2, 16), interpolation: .linear)
        doc.setKeyframe(targetID: id, channel: .rotation, frame: 0, value: Vec3(0, 0, 0), interpolation: .linear)
        doc.setKeyframe(targetID: id, channel: .rotation, frame: 10, value: Vec3(0, 90, 0), interpolation: .linear)
        doc.setKeyframe(targetID: id, channel: .fov, frame: 0, value: Vec3(40, 0, 0), interpolation: .linear)
        doc.setKeyframe(targetID: id, channel: .fov, frame: 10, value: Vec3(60, 0, 0), interpolation: .linear)

        let evaluated = doc.evaluated(atFrame: 5)
        let camera = evaluated.activeCamera
        XCTAssertNotNil(camera)
        assertVec(camera!.position, Vec3(0, 2, 11))
        assertVec(camera!.rotationDegrees, Vec3(0, 45, 0))
        XCTAssertEqual(camera!.yfovDegrees, 50, accuracy: 1e-4)

        let built = doc.makeScene(base: makeBaseScene(), atFrame: 5)
        XCTAssertEqual(built.camera?.name, "MainCam")
        XCTAssertEqual(built.camera?.yfov ?? 0, 50 * .pi / 180, accuracy: 1e-4)
    }

    func testEvaluateLightColorAndIntensity() {
        var doc = makeDocument()
        let id = doc.lights[0].id
        doc.setKeyframe(targetID: id, channel: .color, frame: 0, value: Vec3(1, 0, 0), interpolation: .linear)
        doc.setKeyframe(targetID: id, channel: .color, frame: 10, value: Vec3(0, 1, 0), interpolation: .linear)
        doc.setKeyframe(targetID: id, channel: .intensity, frame: 0, value: Vec3(1, 0, 0), interpolation: .linear)
        doc.setKeyframe(targetID: id, channel: .intensity, frame: 10, value: Vec3(3, 0, 0), interpolation: .linear)

        let settings = doc.evaluated(atFrame: 5).renderSettings
        assertVec(settings.clay.keyColor, Vec3(0.5, 0.5, 0), accuracy: 1e-4)
        XCTAssertEqual(settings.clay.keyIntensity, 2, accuracy: 1e-4)
    }

    // MARK: - Editing with keyframes

    func testMovingObjectWithKeyframesUpdatesKeyAtFrame() {
        var doc = makeDocument()
        let id = doc.objects[0].id
        doc.setKeyframe(targetID: id, channel: .position, frame: 0, value: Vec3(0, 0, 0), interpolation: .linear)
        doc.setKeyframe(targetID: id, channel: .position, frame: 20, value: Vec3(20, 0, 0), interpolation: .linear)

        let current = doc.evaluated(atFrame: 10)
        XCTAssertEqual(current.objects[0].position.x, 10, accuracy: 1e-4)

        var edited = current
        edited.objects[0].position = Vec3(12, 3, 0)
        let merged = edited.applyingEdits(from: current, atFrame: 10, interpolation: .ease)

        let track = merged.track(targetID: id, channel: .position)
        XCTAssertEqual(track?.frames, [0, 10, 20])
        assertVec(track!.keyframes[1].value, Vec3(12, 3, 0))
        XCTAssertEqual(track!.keyframes[1].interpolation, .ease)
        // The other channels had no keys, so editing them must not create keys.
        XCTAssertFalse(merged.hasKeyframes(targetID: id, channel: .rotation))
        XCTAssertFalse(merged.hasKeyframes(targetID: id, channel: .scale))

        // Editing a frame that already has a key updates that key and keeps its interpolation.
        let atStart = merged.evaluated(atFrame: 0)
        var editedStart = atStart
        editedStart.objects[0].position = Vec3(-4, 0, 0)
        let mergedStart = editedStart.applyingEdits(from: atStart, atFrame: 0, interpolation: .ease)
        let trackStart = mergedStart.track(targetID: id, channel: .position)
        XCTAssertEqual(trackStart?.frames, [0, 10, 20])
        assertVec(trackStart!.keyframes[0].value, Vec3(-4, 0, 0))
        XCTAssertEqual(trackStart!.keyframes[0].interpolation, .linear)
    }

    func testFirstEditAutoKeysWithConstantDefault() {
        let doc = makeDocument()
        let id = doc.objects[0].id
        let current = doc
        var edited = current
        edited.objects[0].rotationDegrees = Vec3(0, 90, 0)
        edited.objects[0].scale = Vec3(2, 2, 2)
        let merged = edited.applyingEdits(from: current, atFrame: 10)

        // The first edit is keyed too, with Constant (Hold) by default.
        XCTAssertEqual(merged.track(targetID: id, channel: .rotation)?.frames, [10])
        XCTAssertEqual(merged.track(targetID: id, channel: .scale)?.frames, [10])
        XCTAssertEqual(merged.interpolation(targetID: id, channel: .rotation, frame: 10), .constant)
        XCTAssertEqual(merged.interpolation(targetID: id, channel: .scale, frame: 10), .constant)
        // Scrubbing keeps the keyed value instead of dropping the tweak.
        assertVec(merged.evaluated(atFrame: 10).objects[0].rotationDegrees, Vec3(0, 90, 0))
        assertVec(merged.evaluated(atFrame: 20).objects[0].rotationDegrees, Vec3(0, 90, 0))

        // A later edit at another frame adds a second key; the first holds until then.
        let at20 = merged.evaluated(atFrame: 20)
        var later = at20
        later.objects[0].rotationDegrees = Vec3(0, 180, 0)
        let mergedLater = later.applyingEdits(from: at20, atFrame: 20)
        XCTAssertEqual(mergedLater.track(targetID: id, channel: .rotation)?.frames, [10, 20])
        assertVec(mergedLater.evaluated(atFrame: 15).objects[0].rotationDegrees, Vec3(0, 90, 0))
        assertVec(mergedLater.evaluated(atFrame: 20).objects[0].rotationDegrees, Vec3(0, 180, 0))
    }

    func testCameraAndLightEditsUpdateExistingKeys() {
        var doc = makeDocument()
        let cameraID = doc.cameras[0].id
        let lightID = doc.lights[0].id
        doc.setKeyframe(targetID: cameraID, channel: .fov, frame: 0, value: Vec3(40, 0, 0), interpolation: .linear)
        doc.setKeyframe(targetID: cameraID, channel: .fov, frame: 10, value: Vec3(60, 0, 0), interpolation: .linear)
        doc.setKeyframe(targetID: lightID, channel: .intensity, frame: 0, value: Vec3(1, 0, 0), interpolation: .linear)
        doc.setKeyframe(targetID: lightID, channel: .intensity, frame: 10, value: Vec3(3, 0, 0), interpolation: .linear)

        let current = doc.evaluated(atFrame: 5)
        XCTAssertEqual(current.cameras[0].yfovDegrees, 50, accuracy: 1e-4)
        XCTAssertEqual(current.lights[0].intensity, 2, accuracy: 1e-4)

        var edited = current
        edited.cameras[0].yfovDegrees = 55
        edited.lights[0].intensity = 4
        edited.lights[0].color = Vec3(0.2, 0.3, 0.4)
        let merged = edited.applyingEdits(from: current, atFrame: 5)

        XCTAssertEqual(merged.track(targetID: cameraID, channel: .fov)?.frames, [0, 5, 10])
        assertVec(merged.track(targetID: cameraID, channel: .fov)!.keyframes[1].value, Vec3(55, 0, 0))
        XCTAssertEqual(merged.track(targetID: lightID, channel: .intensity)?.frames, [0, 5, 10])
        assertVec(merged.track(targetID: lightID, channel: .intensity)!.keyframes[1].value, Vec3(4, 0, 0))
        // Color is auto-keyed too, with the Constant (Hold) default.
        XCTAssertEqual(merged.track(targetID: lightID, channel: .color)?.frames, [5])
        XCTAssertEqual(merged.interpolation(targetID: lightID, channel: .color, frame: 5), .constant)
        assertVec(merged.lights[0].color, Vec3(0.2, 0.3, 0.4))
    }

    // MARK: - Save and load

    func testSaveAndLoadKeyframesRoundTrip() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("toon-keyframe-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }

        var doc = makeDocument()
        let objectID = doc.objects[0].id
        let cameraID = doc.cameras[0].id
        let lightID = doc.lights[0].id
        doc.setKeyframe(targetID: objectID, channel: .position, frame: 0, value: Vec3(0, 0, 0), interpolation: .ease)
        doc.setKeyframe(targetID: objectID, channel: .position, frame: 24, value: Vec3(5, 2, 0), interpolation: .linear)
        doc.setKeyframe(targetID: objectID, channel: .rotation, frame: 12, value: Vec3(0, 90, 0), interpolation: .ease)
        doc.setKeyframe(targetID: cameraID, channel: .fov, frame: 0, value: Vec3(40, 0, 0), interpolation: .linear)
        doc.setKeyframe(targetID: cameraID, channel: .fov, frame: 24, value: Vec3(55, 0, 0), interpolation: .ease)
        doc.setKeyframe(targetID: lightID, channel: .color, frame: 0, value: Vec3(1, 0.8, 0.6), interpolation: .ease)
        doc.setKeyframe(targetID: lightID, channel: .intensity, frame: 24, value: Vec3(2.5, 0, 0), interpolation: .ease)

        let url = directory.appendingPathComponent("animated.toonscene")
        try doc.save(to: url)
        let loaded = try SceneDocument.load(from: url)
        XCTAssertEqual(loaded, doc)
        XCTAssertEqual(loaded.animationTracks.count, 5)

        let originalAt6 = doc.evaluated(atFrame: 6)
        let loadedAt6 = loaded.evaluated(atFrame: 6)
        XCTAssertEqual(loadedAt6, originalAt6)
        // Position eases from frame 0: t = 0.25 -> smoothstep 0.15625.
        assertVec(loadedAt6.objects[0].position, Vec3(0.78125, 0.3125, 0), accuracy: 1e-4)
        // Camera FOV is linear from frame 0 to 24 at frame 6: t = 0.25.
        XCTAssertEqual(loadedAt6.cameras[0].yfovDegrees, 43.75, accuracy: 1e-3)
        assertVec(loadedAt6.lights[0].color, Vec3(1, 0.8, 0.6))
        // Only one intensity key (at frame 24), so it holds its value everywhere.
        XCTAssertEqual(loadedAt6.lights[0].intensity, 2.5, accuracy: 1e-4)

        let json = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(json.contains("\"keyframes\""))
    }

    func testDecodeAcceptsOldVersionWithoutTracks() throws {
        var old = makeDocument()
        old.version = 1
        old.tracks = nil
        let data = try JSONEncoder().encode(old)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.contains("\"tracks\""))

        let decoded = try SceneDocument.decode(data)
        XCTAssertEqual(decoded.version, 1)
        XCTAssertNil(decoded.tracks)
        XCTAssertTrue(decoded.animationTracks.isEmpty)
        XCTAssertEqual(decoded.objects.count, 1)
    }

    func testDecodeRejectsFutureVersion() throws {
        var future = makeDocument()
        future.version = SceneDocument.currentVersion + 1
        let data = try JSONEncoder().encode(future)
        XCTAssertThrowsError(try SceneDocument.decode(data)) { error in
            XCTAssertEqual(error as? SceneDocumentError, .unsupportedVersion(SceneDocument.currentVersion + 1))
        }
    }
}
