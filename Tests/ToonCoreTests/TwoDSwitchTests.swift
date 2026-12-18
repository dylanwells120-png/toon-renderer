import XCTest
@testable import ToonCore

/// Moho-style switch layers (child alternatives chosen by keyed switch data)
/// and the amplitude-based lip-sync helper that keys them from a voice clip.
final class TwoDSwitchTests: XCTestCase {

    // MARK: Switch layer model

    func testSwitchLayerShowsOnlySelectedChild() throws {
        var document = TwoDAnimationDocument(endFrame: 23)
        let switchID = try XCTUnwrap(document.addSwitchLayer(
            name: "Mouth", alternativeNames: ["Closed", "Half", "Open"]
        ))
        let children = document.switchChildren(of: switchID)
        XCTAssertEqual(children.map(\.name), ["Closed", "Half", "Open"])
        XCTAssertTrue(children.allSatisfy { $0.parentID == switchID && $0.kind == .drawing })
        XCTAssertTrue(children.allSatisfy { $0.cel(exactlyAtFrame: 0) != nil })
        let ids = children.map(\.id)

        // First child shows until a switch key picks another.
        XCTAssertEqual(document.switchChildID(forSwitch: switchID, atFrame: 0), ids[0])
        XCTAssertTrue(document.isLayerVisible(ids[0], atFrame: 0))
        XCTAssertFalse(document.isLayerVisible(ids[1], atFrame: 0))
        XCTAssertFalse(document.isLayerVisible(ids[2], atFrame: 0))

        // Keys hold until the next key.
        XCTAssertTrue(document.setSwitchKey(frame: 4, childLayerID: ids[1], forSwitch: switchID))
        XCTAssertTrue(document.setSwitchKey(frame: 8, childLayerID: ids[2], forSwitch: switchID))
        XCTAssertEqual(document.switchChildID(forSwitch: switchID, atFrame: 0), ids[0])
        XCTAssertEqual(document.switchChildID(forSwitch: switchID, atFrame: 3), ids[0])
        XCTAssertEqual(document.switchChildID(forSwitch: switchID, atFrame: 4), ids[1])
        XCTAssertEqual(document.switchChildID(forSwitch: switchID, atFrame: 7), ids[1])
        XCTAssertEqual(document.switchChildID(forSwitch: switchID, atFrame: 8), ids[2])
        XCTAssertEqual(document.switchChildID(forSwitch: switchID, atFrame: 23), ids[2])
        XCTAssertTrue(document.isLayerVisible(ids[1], atFrame: 4))
        XCTAssertFalse(document.isLayerVisible(ids[1], atFrame: 8))
        XCTAssertTrue(document.isLayerVisible(ids[2], atFrame: 8))

        // Re-keying the same frame replaces the key.
        XCTAssertTrue(document.setSwitchKey(frame: 4, childLayerID: ids[2], forSwitch: switchID))
        XCTAssertEqual(document.switchChildID(forSwitch: switchID, atFrame: 4), ids[2])
        XCTAssertEqual(
            document.layers.first { $0.id == switchID }?.switchKeyframes.count, 2
        )

        // Removing a key lets the previous key hold again.
        XCTAssertTrue(document.removeSwitchKey(forSwitch: switchID, atFrame: 8))
        XCTAssertEqual(document.switchChildID(forSwitch: switchID, atFrame: 8), ids[2])
        XCTAssertFalse(document.removeSwitchKey(forSwitch: switchID, atFrame: 8))

        // Invalid keys are refused.
        XCTAssertFalse(document.setSwitchKey(frame: 5, childLayerID: UUID(), forSwitch: switchID))
        XCTAssertFalse(document.setSwitchKey(frame: 99, childLayerID: ids[0], forSwitch: switchID))
        XCTAssertFalse(document.setSwitchKey(frame: 5, childLayerID: ids[0], forSwitch: ids[0]))
        let other = try XCTUnwrap(document.addLayer(name: "Other", kind: .drawing))
        XCTAssertFalse(document.setSwitchKey(frame: 5, childLayerID: other, forSwitch: switchID))
        XCTAssertNil(document.switchChildID(forSwitch: ids[0], atFrame: 0))
        XCTAssertNoThrow(try document.validate())
        XCTAssertEqual(
            document.celpackManifest().layers.first { $0.id == switchID }?
                .switchKeyframes.map(\.frame),
            [4]
        )
    }

    func testSwitchGroupVisibilityFollowsParentsAndHiddenState() throws {
        var document = TwoDAnimationDocument(endFrame: 11)
        let switchID = try XCTUnwrap(document.addSwitchLayer(
            name: "Hand", alternativeNames: ["Open", "Fist"]
        ))
        let ids = document.switchChildren(of: switchID).map(\.id)
        let plain = try XCTUnwrap(document.addLayer(name: "Plain", kind: .drawing))
        let grandchild = try XCTUnwrap(document.addLayer(
            name: "Finger", kind: .cutout, parentID: ids[0]
        ))

        XCTAssertTrue(document.isLayerVisible(plain, atFrame: 0))
        XCTAssertTrue(document.isLayerVisible(grandchild, atFrame: 0))
        XCTAssertTrue(document.setSwitchKey(frame: 2, childLayerID: ids[1], forSwitch: switchID))
        // The hidden alternative takes its own children with it.
        XCTAssertFalse(document.isLayerVisible(ids[0], atFrame: 2))
        XCTAssertFalse(document.isLayerVisible(grandchild, atFrame: 2))
        XCTAssertTrue(document.isLayerVisible(ids[1], atFrame: 2))

        // Hiding the switch layer hides the shown child too.
        let switchIndex = try XCTUnwrap(document.layers.firstIndex { $0.id == switchID })
        document.layers[switchIndex].isVisible = false
        XCTAssertFalse(document.isLayerVisible(ids[1], atFrame: 2))
        XCTAssertFalse(document.isLayerVisible(grandchild, atFrame: 0))
        XCTAssertTrue(document.isLayerVisible(plain, atFrame: 0))
    }

    func testSwitchLayerRejectsDrawingAndCelEdits() throws {
        var document = TwoDAnimationDocument(endFrame: 5)
        let switchID = try XCTUnwrap(document.addSwitchLayer(
            name: "Mouth", alternativeNames: ["Closed", "Open"]
        ))
        XCTAssertFalse(document.appendStroke(
            TwoDStroke(points: [TwoDPoint(1, 1)]), toLayer: switchID, atFrame: 0
        ))
        XCTAssertFalse(document.setCel(TwoDCel(frame: 1), forLayer: switchID))
        XCTAssertNil(document.bucketFill(
            at: TwoDPoint(5, 5), color: Vec4(0, 0, 0, 1), onLayer: switchID, atFrame: 0
        ))
        XCTAssertThrowsError(try document.drawShapes(
            [TwoDShapeSpec(type: "line", from: [0, 0], to: [10, 10])],
            onLayer: switchID, atFrame: 0
        ))

        // Raster import is refused on the switch layer and leaves it valid.
        let image = TwoDRasterImage(filePath: "mouth.png")
        XCTAssertFalse(document.importRasterImage(image, toLayer: switchID, atFrame: 0))
        XCTAssertFalse(document.importRasterSequence(
            filePaths: ["a.png", "b.png"], toLayer: switchID, startingAtFrame: 0
        ))
        XCTAssertNoThrow(try document.validate())

        // Removing a child strips keys that point to it.
        let children = document.switchChildren(of: switchID)
        XCTAssertTrue(document.setSwitchKey(
            frame: 2, childLayerID: children[1].id, forSwitch: switchID
        ))
        XCTAssertTrue(document.removeLeafLayer(children[1].id))
        XCTAssertEqual(
            document.layers.first { $0.id == switchID }?.switchKeyframes.count, 0
        )
        XCTAssertEqual(
            document.switchChildID(forSwitch: switchID, atFrame: 2), children[0].id
        )
        XCTAssertNoThrow(try document.validate())
    }

    func testSwitchRoundTripTimingAndValidation() throws {
        var document = TwoDAnimationDocument(endFrame: 23)
        let switchID = try XCTUnwrap(document.addSwitchLayer(
            name: "Mouth", alternativeNames: ["Closed", "Open"]
        ))
        let children = document.switchChildren(of: switchID)
        XCTAssertTrue(document.setSwitchKey(
            frame: 12, childLayerID: children[1].id, forSwitch: switchID
        ))

        // Save/load keeps switch keys.
        let data = try JSONEncoder().encode(document)
        let decoded = try JSONDecoder().decode(TwoDAnimationDocument.self, from: data)
        XCTAssertEqual(decoded, document)
        XCTAssertEqual(
            decoded.layers.first { $0.id == switchID }?.switchKeyframes.first?.childLayerID,
            children[1].id
        )

        // Timing cannot shrink past a switch key.
        XCTAssertFalse(document.setTiming(fps: 24, startFrame: 0, endFrame: 10))
        XCTAssertTrue(document.setTiming(fps: 24, startFrame: 0, endFrame: 30))

        // Only switch layers carry switch keys.
        var badKeys = document
        let drawingIndex = try XCTUnwrap(badKeys.layers.firstIndex { $0.id == children[0].id })
        badKeys.layers[drawingIndex].switchKeyframes = [
            TwoDSwitchKeyframe(frame: 0, childLayerID: children[1].id)
        ]
        XCTAssertThrowsError(try badKeys.validate())

        // Keys must point at direct children.
        var badChild = document
        let groupIndex = try XCTUnwrap(badChild.layers.firstIndex { $0.id == switchID })
        let outsider = try XCTUnwrap(badChild.addLayer(name: "Outsider", kind: .drawing))
        let outsiderIndex = try XCTUnwrap(badChild.layers.firstIndex { $0.id == outsider })
        badChild.layers[groupIndex].switchKeyframes = [
            TwoDSwitchKeyframe(frame: 0, childLayerID: badChild.layers[outsiderIndex].id)
        ]
        XCTAssertThrowsError(try badChild.validate())

        // Duplicate frames are invalid.
        var duplicates = document
        duplicates.layers[groupIndex].switchKeyframes = [
            TwoDSwitchKeyframe(frame: 4, childLayerID: children[0].id),
            TwoDSwitchKeyframe(frame: 4, childLayerID: children[1].id),
        ]
        XCTAssertThrowsError(try duplicates.validate())

        // Switch layers cannot own cels.
        var withCels = document
        withCels.layers[groupIndex].cels = [TwoDCel(frame: 0)]
        XCTAssertThrowsError(try withCels.validate())
    }

    // MARK: Lip sync helper

    func testLipSyncFrameLevelsNormaliseLoudness() {
        // 4 samples per second at 2 fps = 2 samples per frame.
        let samples: [Float] = [1, 1, 0, 0, 0.5, 0.5, 0.5, 0.5]
        let levels = TwoDSwitchLipSync.frameLevels(
            samples: samples, sampleRate: 4, fps: 2, frameCount: 4
        )
        XCTAssertEqual(levels.count, 4)
        XCTAssertEqual(levels[0], 1.0, accuracy: 0.0001)
        XCTAssertEqual(levels[1], 0.0, accuracy: 0.0001)
        XCTAssertEqual(levels[2], 0.5, accuracy: 0.0001)
        XCTAssertEqual(levels[3], 0.5, accuracy: 0.0001)
        // Silence and missing audio give zero levels.
        XCTAssertEqual(
            TwoDSwitchLipSync.frameLevels(
                samples: [0, 0, 0, 0], sampleRate: 4, fps: 2, frameCount: 2
            ),
            [0, 0]
        )
        XCTAssertEqual(
            TwoDSwitchLipSync.frameLevels(
                samples: [1], sampleRate: 0, fps: 24, frameCount: 2
            ),
            [0, 0]
        )
        XCTAssertEqual(
            TwoDSwitchLipSync.frameLevels(
                samples: [], sampleRate: 24_000, fps: 24, frameCount: 3
            ),
            [0, 0, 0]
        )
    }

    func testLipSyncSwitchKeysPickChildrenOnTwos() {
        let ids = [UUID(), UUID(), UUID()]
        let levels: [Float] = [0, 0, 0.9, 0.9, 0.2, 0.2]
        let keys = TwoDSwitchLipSync.switchKeys(
            levels: levels, startFrame: 0, endFrame: 5,
            childLayerIDs: ids, holdFrames: 2, threshold: 0.08
        )
        // Frame 0 closed, frame 2 open (loud), frame 4 half (quiet).
        XCTAssertEqual(keys.map(\.frame), [0, 2, 4])
        XCTAssertEqual(keys.map(\.childLayerID), [ids[0], ids[2], ids[1]])

        // Start offset is relative to startFrame; past the levels is silence.
        let shifted = TwoDSwitchLipSync.switchKeys(
            levels: [0, 0.9, 0.9], startFrame: 10, endFrame: 15,
            childLayerIDs: ids, holdFrames: 2, threshold: 0.08
        )
        XCTAssertEqual(shifted.map(\.frame), [10, 12, 14])
        XCTAssertEqual(shifted.map(\.childLayerID), [ids[0], ids[2], ids[0]])

        // One child is always selected; no children gives no keys.
        let single = TwoDSwitchLipSync.switchKeys(
            levels: [0.9, 0.9], startFrame: 0, endFrame: 3,
            childLayerIDs: [ids[0]], holdFrames: 2
        )
        XCTAssertEqual(single.map(\.frame), [0])
        XCTAssertEqual(single.first?.childLayerID, ids[0])
        XCTAssertEqual(
            TwoDSwitchLipSync.switchKeys(
                levels: levels, startFrame: 0, endFrame: 5, childLayerIDs: []
            ),
            []
        )
    }

    func testReplaceSwitchKeysValidatesAndSorts() throws {
        var document = TwoDAnimationDocument(endFrame: 9)
        let switchID = try XCTUnwrap(document.addSwitchLayer(
            name: "Mouth", alternativeNames: ["Closed", "Half", "Open"]
        ))
        let ids = document.switchChildren(of: switchID).map(\.id)
        let keys = [
            TwoDSwitchKeyframe(frame: 6, childLayerID: ids[1]),
            TwoDSwitchKeyframe(frame: 0, childLayerID: ids[0]),
        ]
        XCTAssertTrue(document.replaceSwitchKeys(keys, forSwitch: switchID))
        XCTAssertEqual(
            document.layers.first { $0.id == switchID }?.switchKeyframes.map(\.frame),
            [0, 6]
        )
        // Duplicate frames, out-of-range frames and non-children are rejected.
        XCTAssertFalse(document.replaceSwitchKeys([
            TwoDSwitchKeyframe(frame: 2, childLayerID: ids[0]),
            TwoDSwitchKeyframe(frame: 2, childLayerID: ids[1]),
        ], forSwitch: switchID))
        XCTAssertFalse(document.replaceSwitchKeys([
            TwoDSwitchKeyframe(frame: 50, childLayerID: ids[0]),
        ], forSwitch: switchID))
        XCTAssertFalse(document.replaceSwitchKeys([
            TwoDSwitchKeyframe(frame: 2, childLayerID: UUID()),
        ], forSwitch: switchID))
        XCTAssertFalse(document.replaceSwitchKeys(keys, forSwitch: ids[0]))
        XCTAssertTrue(document.clearSwitchKeys(forSwitch: switchID))
        XCTAssertEqual(document.switchChildID(forSwitch: switchID, atFrame: 6), ids[0])
        XCTAssertNoThrow(try document.validate())
    }

    // MARK: Scene builder + studio session

    func testSceneBuilderBuildsSwitchAlternatives() throws {
        let json = """
        {
          "name": "Mouth Switch",
          "layers": [
            { "name": "Mouth", "kind": "switch",
              "switch_keys": [{"frame": 0, "child": "Closed"}, {"frame": 4, "child": "Open"}] },
            { "name": "Closed", "parent": "Mouth", "cels": [
                {"frame": 0, "hold": 12, "shapes": [
                    {"type": "ellipse", "center": [100, 100], "radius_x": 20, "radius_y": 8, "fill": "#000000"}
                ]}
            ]},
            { "name": "Open", "parent": "Mouth", "cels": [
                {"frame": 0, "hold": 12, "shapes": [
                    {"type": "ellipse", "center": [100, 100], "radius_x": 20, "radius_y": 30, "fill": "#000000"}
                ]}
            ]}
          ]
        }
        """
        let spec = try JSONDecoder().decode(TwoDSceneSpec.self, from: Data(json.utf8))
        let document = try TwoDSceneBuilder.build(spec)
        let mouth = try XCTUnwrap(document.layers.first { $0.name == "Mouth" })
        let closed = try XCTUnwrap(document.layers.first { $0.name == "Closed" })
        let open = try XCTUnwrap(document.layers.first { $0.name == "Open" })
        XCTAssertEqual(mouth.kind, .switchGroup)
        XCTAssertEqual(document.switchChildID(forSwitch: mouth.id, atFrame: 0), closed.id)
        XCTAssertEqual(document.switchChildID(forSwitch: mouth.id, atFrame: 4), open.id)
        XCTAssertTrue(document.isLayerVisible(closed.id, atFrame: 0))
        XCTAssertFalse(document.isLayerVisible(open.id, atFrame: 0))
        XCTAssertTrue(document.isLayerVisible(open.id, atFrame: 4))
        XCTAssertNoThrow(try document.validate())

        // Children must name the switch as parent.
        let wrongParent = json.replacingOccurrences(
            of: "\"name\": \"Closed\", \"parent\": \"Mouth\"",
            with: "\"name\": \"Closed\""
        )
        XCTAssertThrowsError(try TwoDSceneBuilder.build(
            JSONDecoder().decode(TwoDSceneSpec.self, from: Data(wrongParent.utf8))
        ))
        // A non-switch layer cannot carry switch_keys.
        let notSwitch = json.replacingOccurrences(
            of: "\"kind\": \"switch\"", with: "\"kind\": \"drawing\""
        )
        XCTAssertThrowsError(try TwoDSceneBuilder.build(
            JSONDecoder().decode(TwoDSceneSpec.self, from: Data(notSwitch.utf8))
        ))
    }

    func testStudioSessionSwitchTool() throws {
        var session = TwoDStudioSession(document: .celAnimationTemplate())
        XCTAssertTrue(TwoDStudioSession.toolNames.contains("studio_2d_set_switch"))
        let added = try session.execute(
            tool: "studio_2d_add_layer",
            arguments: ["name": "Mouth", "kind": "switch"]
        ) as? [String: Any]
        XCTAssertEqual(added?["kind"] as? String, "switch")
        _ = try session.execute(
            tool: "studio_2d_add_layer",
            arguments: ["name": "Closed", "parent": "Mouth"]
        )
        _ = try session.execute(
            tool: "studio_2d_add_layer",
            arguments: ["name": "Open", "parent": "Mouth"]
        )
        // Drawing on the switch layer itself is refused.
        XCTAssertThrowsError(try session.execute(
            tool: "studio_2d_draw",
            arguments: [
                "layer": "Mouth",
                "shapes": [["type": "line", "from": [0, 0], "to": [10, 10]]],
            ]
        ))

        let keyed = try session.execute(
            tool: "studio_2d_set_switch",
            arguments: ["layer": "Mouth", "child": "Open", "frame": 4]
        ) as? [String: Any]
        XCTAssertEqual((keyed?["switch_keys"] as? [[String: Any]])?.count, 1)
        XCTAssertEqual(
            (keyed?["switch_keys"] as? [[String: Any]])?.first?["child_layer_name"] as? String,
            "Open"
        )

        let state = try session.execute(tool: "studio_2d_get_state", arguments: [:])
            as? [String: Any]
        let layers = try XCTUnwrap(state?["layers"] as? [[String: Any]])
        let mouth = try XCTUnwrap(layers.first { $0["name"] as? String == "Mouth" })
        XCTAssertEqual(mouth["kind"] as? String, "switch")
        XCTAssertEqual(mouth["switch_child_at_start"] as? String, "Closed")
        XCTAssertEqual((mouth["switch_keys"] as? [[String: Any]])?.count, 1)
        XCTAssertEqual((mouth["switch_children"] as? [[String: Any]])?.count, 2)

        let replaced = try session.execute(
            tool: "studio_2d_set_switch",
            arguments: [
                "layer": "Mouth",
                "keys": [
                    ["frame": 0, "child": "Open"],
                    ["frame": 6, "child": "Closed"],
                ],
            ]
        ) as? [String: Any]
        XCTAssertEqual((replaced?["switch_keys"] as? [[String: Any]])?.count, 2)
        let cleared = try session.execute(
            tool: "studio_2d_set_switch",
            arguments: ["layer": "Mouth", "clear": true]
        ) as? [String: Any]
        XCTAssertEqual((cleared?["switch_keys"] as? [[String: Any]])?.count, 0)
        XCTAssertThrowsError(try session.execute(
            tool: "studio_2d_set_switch",
            arguments: ["layer": "Mouth", "child": "Nobody", "frame": 0]
        ))
        XCTAssertThrowsError(try session.execute(
            tool: "studio_2d_set_switch",
            arguments: ["layer": "Character", "child": "Closed", "frame": 0]
        ))
    }
}
