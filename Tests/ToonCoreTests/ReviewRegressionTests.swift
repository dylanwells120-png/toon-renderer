import Foundation
import XCTest
@testable import ToonCore

/// Focused regression tests for the bug-review fixes.
final class ReviewRegressionTests: XCTestCase {

    // MARK: 2D session tools

    func testSessionAddFXPositionKeysAreNotDuplicated() throws {
        var session = TwoDStudioSession()
        _ = try session.execute(tool: "studio_2d_create", arguments: [
            "name": "FX Keys", "template": false, "end_frame": 47,
        ])
        let result = try XCTUnwrap(session.execute(
            tool: "studio_2d_add_fx",
            arguments: [
                "kind": "shadow_wipe", "amount": 0.8,
                "position_keys": [
                    ["frame": 0, "position": 0.0],
                    ["frame": 24, "position": 1.0],
                ],
            ]) as? [String: Any])
        XCTAssertNotNil(result["layer_id"])
        let state = try XCTUnwrap(session.execute(
            tool: "studio_2d_get_state", arguments: [:]) as? [String: Any])
        let layers = try XCTUnwrap(state["layers"] as? [[String: Any]])
        let fxLayer = try XCTUnwrap(layers.first { $0["kind"] as? String == "fx" })
        XCTAssertNotNil(fxLayer["fx"])
    }

    func testSessionAudioAddClipUsesTrackID() throws {
        var session = TwoDStudioSession()
        _ = try session.execute(tool: "studio_2d_create", arguments: [
            "name": "Audio", "template": false, "end_frame": 47,
        ])
        _ = try session.execute(tool: "studio_2d_audio_add_clip", arguments: [
            "path": "rain-a.wav", "track": "Rain Bed",
            "start_frame": 0, "duration_frames": 12,
        ])
        var list = try XCTUnwrap(session.execute(
            tool: "studio_2d_audio_list", arguments: [:]) as? [String: Any])
        var tracks = try XCTUnwrap(list["tracks"] as? [[String: Any]])
        let rainID = try XCTUnwrap(
            tracks.first { $0["name"] as? String == "Rain Bed" }?["id"] as? String)

        // A clip addressed only by track_id must not fall back to Music.
        _ = try session.execute(tool: "studio_2d_audio_add_clip", arguments: [
            "path": "rain-b.wav", "track_id": rainID,
            "start_frame": 4, "duration_frames": 12,
        ])
        list = try XCTUnwrap(session.execute(
            tool: "studio_2d_audio_list", arguments: [:]) as? [String: Any])
        tracks = try XCTUnwrap(list["tracks"] as? [[String: Any]])
        let musicClips = (tracks.first { $0["kind"] as? String == "music" }?["clips"]
            as? [[String: Any]]) ?? []
        let rainClips = (tracks.first { $0["id"] as? String == rainID }?["clips"]
            as? [[String: Any]]) ?? []
        XCTAssertEqual(musicClips.count, 0)
        XCTAssertEqual(rainClips.count, 2)
    }

    func testSessionSetTimingShortensLastCelHold() throws {
        var session = TwoDStudioSession()
        _ = try session.execute(tool: "studio_2d_create", arguments: [
            "name": "Hold", "template": false, "end_frame": 23,
        ])
        _ = try session.execute(tool: "studio_2d_add_layer", arguments: [
            "name": "Cels", "kind": "drawing",
        ])
        _ = try session.execute(tool: "studio_2d_draw", arguments: [
            "layer": "Cels", "frame": 0, "hold": 24,
            "shapes": [[
                "type": "rectangle", "x": 0, "y": 0,
                "width": 10, "height": 10, "fill": "#ff0000",
            ]],
        ])
        _ = try session.execute(tool: "studio_2d_set_timing", arguments: [
            "layer": "Cels", "frame": 0, "hold_frames": 6,
        ])
        let state = try XCTUnwrap(session.execute(
            tool: "studio_2d_get_state", arguments: [:]) as? [String: Any])
        XCTAssertEqual(state["end_frame"] as? Int, 5)
    }

    // MARK: 2D document safety

    private func maskFill() -> TwoDMaskFill {
        TwoDMaskFill(
            x: 10, y: 10, scale: 1, color: Vec4(1, 0, 0, 1),
            runs: (0..<4).flatMap { [$0, 0, 4] })
    }

    private func patch() -> TwoDRasterPatch {
        TwoDRasterPatch(
            x: 20, y: 20, scale: 1, width: 2, height: 2,
            pixels: Data(repeating: 200, count: 16))
    }

    func testDrawShapesPreservesMaskFillsAndPatches() throws {
        var document = TwoDAnimationDocument(
            name: "Preserve", width: 100, height: 100, endFrame: 11)
        let layer = TwoDLayer(
            name: "Cels", kind: .drawing,
            cels: [TwoDCel(frame: 0, maskFills: [maskFill()], patches: [patch()])])
        document.layers = [layer]
        let shapes = [TwoDShapeSpec(
            type: "rectangle", x: 0, y: 0, width: 10, height: 10,
            fill: .hex("#ff0000"))]
        try document.drawShapes(
            shapes, onLayer: layer.id, atFrame: 0, hold: 2, mode: .append)
        XCTAssertEqual(document.layers[0].cels[0].maskFills.count, 1)
        XCTAssertEqual(document.layers[0].cels[0].patches.count, 1)
        try document.drawShapes(
            shapes, onLayer: layer.id, atFrame: 0, hold: 2, mode: .replaceStrokes)
        XCTAssertEqual(document.layers[0].cels[0].maskFills.count, 1)
        XCTAssertEqual(document.layers[0].cels[0].patches.count, 1)
    }

    func testDocumentMutatorsRejectFXAndMirrorLayers() throws {
        var document = TwoDAnimationDocument(
            name: "Guards", width: 100, height: 100, endFrame: 11)
        let fxID = try XCTUnwrap(document.addFXLayer(
            name: "Rain", settings: TwoDFXSettings(kind: .rain)))
        let source = TwoDLayer(
            name: "Source", kind: .drawing, cels: [TwoDCel(frame: 0)])
        document.layers.append(source)
        let mirrorID = try XCTUnwrap(document.addLagFollowLayer(
            name: "Mirror", following: source.id, delayFrames: 2))
        let stroke = TwoDStroke(
            points: [TwoDPoint(0, 0), TwoDPoint(5, 5)], width: 2)
        let image = TwoDRasterImage(
            filePath: "a.png", size: TwoDPoint(10, 10))

        for id in [fxID, mirrorID] {
            XCTAssertFalse(document.appendStroke(stroke, toLayer: id, atFrame: 0))
            XCTAssertNil(document.bucketFill(
                at: TwoDPoint(1, 1), color: Vec4(1, 0, 0, 1),
                onLayer: id, atFrame: 0))
            XCTAssertFalse(document.importRasterImage(
                image, toLayer: id, atFrame: 0))
            XCTAssertFalse(document.importRasterSequence(
                filePaths: ["a.png"], toLayer: id, startingAtFrame: 0))
            XCTAssertFalse(document.setCel(TwoDCel(frame: 0), forLayer: id))
            XCTAssertThrowsError(try document.drawShapes(
                [TwoDShapeSpec(
                    type: "rectangle", x: 0, y: 0, width: 10, height: 10,
                    fill: .hex("#ff0000"))],
                onLayer: id, atFrame: 0))
        }
        try document.validate()
    }

    func testFXKeysAndMarkersBlockTimingAndShrinking() throws {
        var document = TwoDAnimationDocument(name: "FX Keys", endFrame: 23)
        let fxID = try XCTUnwrap(document.addFXLayer(
            name: "Wipe", settings: TwoDFXSettings(kind: .shadowWipe)))
        XCTAssertTrue(document.setFXPositionKey(
            position: 0.4, forLayer: fxID, atFrame: 20))
        XCTAssertFalse(document.setTiming(
            fps: 24, startFrame: 0, endFrame: 19))

        var bad = try XCTUnwrap(document.layers[0].fx)
        bad.positionKeyframes = [
            TwoDFXAmountKeyframe(frame: 25, amount: 0.5)
        ]
        XCTAssertFalse(document.setFXSettings(bad, forLayer: fxID))
        document.layers[0].fx = bad
        XCTAssertThrowsError(try document.validate())

        // Shrinking the last cel's hold cannot pass a marker or FX key.
        var shrink = TwoDAnimationDocument(name: "Shrink", endFrame: 23)
        let cels = TwoDLayer(
            name: "Cels", kind: .drawing, cels: [TwoDCel(frame: 0)])
        shrink.layers = [cels]
        shrink.audioTimeline.markers = [
            TwoDAudioMarker(name: "cue", frame: 20)
        ]
        XCTAssertFalse(shrink.adjustExposure(
            ofLayer: cels.id, atFrame: 0, delta: -10))
        shrink.audioTimeline.markers = []
        let wipeID = try XCTUnwrap(shrink.addFXLayer(
            name: "Wipe", settings: TwoDFXSettings(kind: .shadowWipe)))
        XCTAssertTrue(shrink.setFXPositionKey(
            position: 0.5, forLayer: wipeID, atFrame: 20))
        XCTAssertFalse(shrink.adjustExposure(
            ofLayer: cels.id, atFrame: 0, delta: -10))
        XCTAssertTrue(shrink.adjustExposure(
            ofLayer: cels.id, atFrame: 0, delta: -3))
        XCTAssertEqual(shrink.endFrame, 20)
    }

    func testDirectorCheckIgnoresFXMirrorAndBlankHold() throws {
        var document = TwoDAnimationDocument(
            name: "DC", width: 100, height: 100, endFrame: 99)
        let art = TwoDLayer(
            name: "Art", kind: .drawing,
            cels: [0, 40, 80].map {
                TwoDCel(frame: $0, maskFills: [maskFill()])
            })
        let blank = TwoDLayer(
            name: "Paint", kind: .drawing, cels: [TwoDCel(frame: 0)])
        document.layers = [art, blank]
        _ = document.addFXLayer(
            name: "Rain FX", settings: TwoDFXSettings(kind: .rain))
        _ = document.addLagFollowLayer(
            name: "Mirror", following: art.id, delayFrames: 2)

        let suggestions = DirectorCheck.analyze(document)
        let ids = suggestions.map(\.id)
        let titles = suggestions.map(\.title).joined(separator: "\n")
        XCTAssertFalse(ids.contains("empty-scene"))
        XCTAssertFalse(ids.contains("long-hold"), titles)
        XCTAssertFalse(titles.contains("Rain FX"), titles)
        XCTAssertFalse(titles.contains("Mirror"), titles)
    }

    // MARK: Brush / performance / audio helpers

    func testDabCacheKeyAndStampIncludeColorAlpha() {
        let opaque = TwoDDabCacheKey(
            kind: .paint, radius: 10, hardness: 0.5, alpha: 1,
            color: Vec4(1, 0, 0, 1), seed: 3)
        let half = TwoDDabCacheKey(
            kind: .paint, radius: 10, hardness: 0.5, alpha: 1,
            color: Vec4(1, 0, 0, 0.5), seed: 3)
        XCTAssertNotEqual(opaque, half)
        let a = TwoDDabCache.stamp(
            kind: .paint, radius: 10, hardness: 0.5, alpha: 1,
            color: Vec4(1, 0, 0, 1), seed: 99)
        let b = TwoDDabCache.stamp(
            kind: .paint, radius: 10, hardness: 0.5, alpha: 1,
            color: Vec4(1, 0, 0, 0.5), seed: 99)
        let centerA = a.pixel(x: a.width / 2, y: a.height / 2)
        let centerB = b.pixel(x: b.width / 2, y: b.height / 2)
        XCTAssertEqual(Double(centerA?.3 ?? 0), 255, accuracy: 2)
        XCTAssertLessThan(Double(centerB?.3 ?? 255), 150)
    }

    func testEraseItemsRemovesFillCrossedAtEdge() {
        let square = [
            TwoDPoint(0, 0), TwoDPoint(20, 0),
            TwoDPoint(20, 20), TwoDPoint(0, 20),
        ]
        var cel = TwoDCel(
            frame: 0,
            fills: [TwoDFill(points: square, color: Vec4(1, 0, 0, 1))])
        // Eraser crosses the fill, but has no vertex inside and starts
        // outside the polygon.
        let eraser = TwoDStroke(
            points: [TwoDPoint(10, -5), TwoDPoint(10, 25)],
            color: Vec4(0, 0, 0, 1), width: 4)
        XCTAssertEqual(cel.eraseItems(intersecting: eraser), 1)
        XCTAssertTrue(cel.fills.isEmpty)
    }

    func testClipPeaksSpreadWhenSourceDurationUnknown() {
        let clip = TwoDAudioClip(
            path: "voice.wav", startFrame: 0,
            sourceDurationFrames: 0, durationFrames: 4)
        let peaks = (0..<4).map { index in
            TwoDAudioPeak(
                minimum: -Float(index + 1) / 10,
                maximum: Float(index + 1) / 10, rms: 0.1)
        }
        let result = TwoDAudioPeaks.clipPeaks(
            clip: clip, sourcePeaks: peaks, bucketCount: 4)
        XCTAssertEqual(result, peaks)
    }

    // MARK: 3D / project fixes

    func testStopMotionRotatesAroundNodeOrigin() {
        let mesh = Mesh(name: "Box", primitives: [
            MeshPrimitive(
                name: "Box/0",
                positions: [Vec3(0, 0, 0), Vec3(1, 0, 0), Vec3(0, 1, 0)],
                normals: [Vec3(0, 0, 1), Vec3(0, 0, 1), Vec3(0, 0, 1)],
                indices: [0, 1, 2] as [UInt32], materialIndex: 0)
        ])
        let tail = MeshInstance(
            name: "Tail", meshIndex: 0,
            worldMatrix: Mat4.translation(Vec3(0, 0.5, -0.4)))
        let scene = Scene(
            name: "Rig",
            materials: [Material(name: "Clay", baseColor: Vec4(0.2, 0.2, 0.2, 1))],
            meshes: [mesh], instances: [tail], camera: nil,
            bounds: AABB(min: Vec3(-1, -1, -1), max: Vec3(1, 1, 1)))
        let animated = StopMotionAnimator().animatedScene(scene, time: 0.1)
        let matrix = animated.instances[0].worldMatrix
        XCTAssertNotEqual(matrix, tail.worldMatrix)
        // The node swings in place: its placed position does not drift.
        XCTAssertEqual(matrix.translation.x, 0, accuracy: 1e-4)
        XCTAssertEqual(matrix.translation.y, 0.5, accuracy: 1e-4)
        XCTAssertEqual(matrix.translation.z, -0.4, accuracy: 1e-4)
    }

    func testRemoveShotDropsMovieClipsAndValidates() throws {
        let scene = SceneDocument(
            name: "Shot", glbPath: "missing.glb", startFrame: 0, endFrame: 23)
        let a = EpisodeShot(name: "A", sceneDocument: scene)
        let b = EpisodeShot(name: "B", sceneDocument: scene)
        var project = EpisodeProject(
            name: "Episode", shots: [a, b],
            movieTimeline: MovieTimeline(
                frameRate: 24,
                clips: [
                    MovieClip(shotID: a.id, inFrame: 0, outFrame: 23),
                    MovieClip(shotID: b.id, inFrame: 0, outFrame: 23),
                ]))
        XCTAssertTrue(project.removeShot(a.id))
        XCTAssertEqual(project.movieTimeline?.clips.map(\.shotID), [b.id])
        // Saving runs project validation: it must accept the edited timeline.
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("review-\(UUID().uuidString).toonproj")
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertNoThrow(try project.save(to: url))
    }

    func testMoveClipSupportsMultiStepOffset() {
        let scene = SceneDocument(
            name: "Shot", glbPath: "missing.glb", startFrame: 0, endFrame: 23)
        let shots = [
            EpisodeShot(name: "A", sceneDocument: scene),
            EpisodeShot(name: "B", sceneDocument: scene),
            EpisodeShot(name: "C", sceneDocument: scene),
        ]
        var timeline = MovieTimeline(
            frameRate: 24,
            clips: shots.map {
                MovieClip(shotID: $0.id, inFrame: 0, outFrame: 23)
            })
        let firstID = timeline.clips[0].id
        XCTAssertTrue(timeline.moveClip(firstID, by: 2))
        XCTAssertEqual(timeline.clips.map(\.shotID), [shots[1].id, shots[2].id, shots[0].id])
    }

    func testRemoveAllKeyframesClearsCharacterPoseKeys() {
        var document = SceneDocument(name: "Rig", glbPath: "missing.glb")
        let characterID = UUID()
        document.characters = [
            RigCharacter(
                id: characterID, name: "Dog", skeletonIndex: 0,
                meshIndices: [0], jointRotations: [.zero],
                poseKeyframes: [
                    PoseKeyframe(
                        frame: 0, interpolation: .linear,
                        jointRotations: [.zero])
                ])
        ]
        document.removeAllKeyframes(targetID: characterID)
        XCTAssertNil(document.characters?[0].poseKeyframes)
    }

    func testSceneAssetPlacementRoundTrips() throws {
        let asset = SceneAsset(
            name: "Prop", glbPath: "prop.glb", meshOffset: 0,
            materialOffset: 0, skeletonOffset: 0, isCharacter: false,
            placement: Vec3(1, 2, 3))
        let data = try JSONEncoder().encode(asset)
        let decoded = try JSONDecoder().decode(SceneAsset.self, from: data)
        XCTAssertEqual(decoded.placement, Vec3(1, 2, 3))
        // Old files without placement still decode.
        let legacy = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        var stripped = legacy ?? [:]
        stripped.removeValue(forKey: "placement")
        let legacyData = try JSONSerialization.data(withJSONObject: stripped)
        let legacyDecoded = try JSONDecoder().decode(
            SceneAsset.self, from: legacyData)
        XCTAssertNil(legacyDecoded.placement)
    }
}
