import Foundation
import XCTest
@testable import ToonCore

final class StudioEditingToolsTests: XCTestCase {
    // MARK: 2D

    private func session() throws -> TwoDStudioSession {
        var session = TwoDStudioSession()
        _ = try session.execute(tool: "studio_2d_create", arguments: ["name": "Test"])
        for name in ["A", "B", "C"] {
            _ = try session.execute(tool: "studio_2d_add_layer", arguments: ["name": name, "kind": "drawing"])
        }
        return session
    }

    @discardableResult
    private func run(
        _ session: inout TwoDStudioSession, _ tool: String, _ arguments: [String: Any]
    ) throws -> [String: Any] {
        let result = try session.execute(tool: tool, arguments: arguments)
        return try XCTUnwrap(result as? [String: Any])
    }

    func testUpdateLayerRenamesAndReorders() throws {
        var session = try session()
        try run(&session, "studio_2d_update_layer", [
            "layer": "A", "name": "Hero", "opacity": 0.5, "visible": false, "order": "front",
        ])
        let layer = try XCTUnwrap(session.document?.layers.last)
        XCTAssertEqual(layer.name, "Hero")
        XCTAssertEqual(layer.opacity, 0.5)
        XCTAssertFalse(layer.isVisible)
        try run(&session, "studio_2d_update_layer", ["layer": "Hero", "below": "B"])
        let names = try XCTUnwrap(session.document).layers.map(\.name)
        XCTAssertEqual(names.firstIndex(of: "Hero"), names.firstIndex(of: "B").map { $0 - 1 })
    }

    func testFailedLayerEditChangesNothing() throws {
        var session = try session()
        let before = session.document
        XCTAssertThrowsError(try run(&session, "studio_2d_update_layer", ["layer": "A", "name": "B"]))
        XCTAssertThrowsError(try run(&session, "studio_2d_update_layer", ["layer": "A", "opacity": 7]))
        XCTAssertThrowsError(try run(&session, "studio_2d_delete_layer", ["layer": "A"]))
        XCTAssertEqual(session.document, before)
    }

    func testDeleteLayerClearsMaskReferences() throws {
        var session = try session()
        let index = try XCTUnwrap(session.document?.layers.firstIndex { $0.name == "B" })
        let maskID = session.document?.layers.first { $0.name == "A" }?.id
        session.document?.layers[index].maskSourceLayerID = maskID
        try run(&session, "studio_2d_delete_layer", ["layer": "A", "confirm": true])
        let document = try XCTUnwrap(session.document)
        XCTAssertFalse(document.layers.contains { $0.name == "A" })
        XCTAssertNil(document.layers.first { $0.name == "B" }?.maskSourceLayerID)
    }

    func testDeleteLayerWithChildrenNeedsPermission() throws {
        var session = try session()
        try run(&session, "studio_2d_update_layer", ["layer": "B", "parent": "A"])
        XCTAssertThrowsError(
            try run(&session, "studio_2d_delete_layer", ["layer": "A", "confirm": true]))
        try run(&session, "studio_2d_delete_layer", [
            "layer": "A", "confirm": true, "include_children": true,
        ])
        XCTAssertEqual(
            Set(session.document?.layers.map(\.name) ?? []).intersection(["A", "B", "C"]), ["C"])
    }

    func testCelLifecycle() throws {
        var session = try session()
        func frames() -> [Int] {
            session.document?.layers.first { $0.name == "A" }?.cels.map(\.frame).sorted() ?? []
        }
        let start = frames()
        try run(&session, "studio_2d_edit_cel", ["layer": "A", "action": "new", "frame": 4])
        try run(&session, "studio_2d_edit_cel", [
            "layer": "A", "action": "duplicate", "frame": 4, "to_frame": 8,
        ])
        try run(&session, "studio_2d_edit_cel", [
            "layer": "A", "action": "move", "frame": 8, "to_frame": 10,
        ])
        XCTAssertEqual(frames(), (start + [4, 10]).sorted())
        try run(&session, "studio_2d_edit_cel", ["layer": "A", "action": "delete", "frame": 4])
        XCTAssertEqual(frames(), (start + [10]).sorted())
        XCTAssertThrowsError(try run(
            &session, "studio_2d_edit_cel", ["layer": "A", "action": "delete", "frame": 4]))
    }

    func testAudioTracksAndPuppetSample() throws {
        var session = try session()
        try run(&session, "studio_2d_audio_edit_track", ["action": "add", "name": "Foley"])
        try run(&session, "studio_2d_audio_edit_track", [
            "action": "update", "track": "Foley", "volume": 0.5, "muted": true,
        ])
        let track = session.document?.audioTimeline.tracks.first { $0.name == "Foley" }
        XCTAssertEqual(track?.volume, 0.5)
        XCTAssertEqual(track?.isMuted, true)
        for _ in 0..<2 {
            try run(&session, "studio_2d_puppet_library", ["action": "add_sample", "sample": "kai"])
        }
        let document = try XCTUnwrap(session.document)
        XCTAssertEqual(Set(document.puppets.map(\.name)).count, 2)
        XCTAssertEqual(Set(document.layers.map(\.name)).count, document.layers.count)
    }

    // MARK: 3D

    private let base = Scene.makeEditingTestScene()

    private func edit(
        _ document: inout SceneDocument, _ tool: String, _ arguments: [String: Any], frame: Int = 0
    ) throws -> [String: Any] {
        try SceneEditTools.execute(
            tool: tool, arguments: arguments, document: &document, base: base, frame: frame)
    }

    func testObjectEditKeysOnlyWhenAskedOrAlreadyKeyed() throws {
        var document = SceneDocument(importing: base, name: "Test", glbPath: "/tmp/test.glb")
        document.endFrame = 48
        let id = document.objects[0].id
        _ = try edit(&document, "studio_edit_object", ["object": id.uuidString, "position": [1, 2, 3]])
        XCTAssertEqual(document.objects[0].position, Vec3(1, 2, 3))
        XCTAssertFalse(document.hasAnyKeyframes(targetID: id))
        _ = try edit(&document, "studio_edit_object", [
            "object": id.uuidString, "position": [1, 2, 3], "key": true, "interpolation": "linear",
        ])
        _ = try edit(&document, "studio_edit_object", [
            "object": id.uuidString, "position": [3, 2, 3],
        ], frame: 10)
        XCTAssertEqual(document.allKeyframeFrames(targetID: id), [0, 10])
        XCTAssertEqual(document.evaluated(atFrame: 5).objects[0].position.x, 2, accuracy: 0.001)
    }

    func testCameraLookAtFacesTheTarget() throws {
        var document = SceneDocument(importing: base, name: "Test", glbPath: "/tmp/test.glb")
        _ = try edit(&document, "studio_edit_camera", [
            "action": "add", "name": "Shot", "position": [3, 4, 5], "look_at": [-1, 0.5, -2],
        ])
        let camera = try XCTUnwrap(document.activeCamera)
        XCTAssertEqual(camera.name, "Shot")
        let matrix = camera.worldMatrix
        let forward = Vec3(-matrix.c2.x, -matrix.c2.y, -matrix.c2.z)
        let expected = (Vec3(-1, 0.5, -2) - Vec3(3, 4, 5)).normalized()
        XCTAssertGreaterThan(forward.dot(expected), 0.9999)
        XCTAssertGreaterThan(matrix.c1.y, 0, "the camera stays upright")
    }

    func testRenderSettingsMergeAndRejectUnknownNames() throws {
        var document = SceneDocument(importing: base, name: "Test", glbPath: "/tmp/test.glb")
        let exposure = document.clay.exposure
        _ = try edit(&document, "studio_set_render_settings", [
            "style": "toon", "clay": ["key_intensity": 2, "sky_color": "#FFFFFF"],
        ])
        XCTAssertEqual(document.style, .toon)
        XCTAssertEqual(document.clay.keyIntensity, 2)
        XCTAssertEqual(document.clay.skyColor.x, 1, accuracy: 0.001)
        XCTAssertEqual(document.clay.exposure, exposure)
        XCTAssertThrowsError(
            try edit(&document, "studio_set_render_settings", ["clay": ["sparkle": 1]]))
    }

    func testRigCreatePoseAndCapture() throws {
        var document = SceneDocument(importing: base, name: "Test", glbPath: "/tmp/test.glb")
        let object = document.objects[0].id.uuidString
        _ = try edit(&document, "studio_rig", ["object": object, "action": "create"])
        _ = try edit(&document, "studio_rig", ["object": object, "action": "add_bone", "name": "Tip"])
        _ = try edit(&document, "studio_rig", [
            "object": object, "action": "capture_pose", "rotations": ["Bone": [0, 0, 30]],
        ])
        let rig = try XCTUnwrap(document.objects[0].rigging)
        XCTAssertEqual(rig.bones.map(\.name), ["Root", "Bone", "Tip"])
        XCTAssertEqual(rig.poseKeyframes?.first?.jointRotations[1], Vec3(0, 0, 30))
    }

    func testMovieTimelineEdits() throws {
        let document = SceneDocument(importing: base, name: "Test", glbPath: "/tmp/test.glb")
        var project = EpisodeProject(name: "Episode")
        let first = project.addShot(name: "One", sceneDocument: document)
        project.addShot(name: "Two", sceneDocument: document)
        _ = try SceneEditTools.movieTimeline(["action": "get"], project: &project)
        XCTAssertNil(project.movieTimeline, "reading must not edit")
        _ = try SceneEditTools.movieTimeline(
            ["action": "add_clip", "shot_id": first.id.uuidString], project: &project)
        let clip = try XCTUnwrap(project.movieTimeline?.clips.last)
        _ = try SceneEditTools.movieTimeline(
            ["action": "move_clip", "clip_id": clip.id.uuidString, "position": 1], project: &project)
        XCTAssertEqual(project.movieTimeline?.clips.first?.id, clip.id)
        XCTAssertEqual(project.movieTimeline?.clips.count, 3)
        XCTAssertThrowsError(try SceneEditTools.movieTimeline(
            ["action": "trim_clip", "clip_id": clip.id.uuidString, "out_frame": 999_999], project: &project))
    }
}

private extension Scene {
    static func makeEditingTestScene(includeCamera: Bool = true) -> Scene {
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
}
