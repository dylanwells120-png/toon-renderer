import XCTest
@testable import ToonCore

final class TwoDShaderTests: XCTestCase {

    // MARK: Parameters and kinds

    func testShaderKindNamesAndDefaults() {
        XCTAssertEqual(TwoDShaderKind.named("outline"), .outline)
        XCTAssertEqual(TwoDShaderKind.named("edge-ink"), .outline)
        XCTAssertEqual(TwoDShaderKind.named("cel shading"), .posterize)
        XCTAssertEqual(TwoDShaderKind.named("glow"), .bloom)
        XCTAssertEqual(TwoDShaderKind.named("chromatic-aberration"), .chromaticAberration)
        XCTAssertEqual(TwoDShaderKind.named("speed lines"), .speedLines)
        XCTAssertEqual(TwoDShaderKind.named("grain"), .filmGrain)
        XCTAssertEqual(TwoDShaderKind.named("screentone"), .halftone)
        XCTAssertNil(TwoDShaderKind.named("sparkle"))
        XCTAssertEqual(Set(TwoDShaderKind.allCases.map(\.metalIndex)).count,
                       TwoDShaderKind.allCases.count)
        for kind in TwoDShaderKind.allCases {
            XCTAssertTrue(kind.defaultParameters.isValid, kind.rawValue)
            XCTAssertFalse(kind.displayName.isEmpty)
            XCTAssertFalse(kind.summary.isEmpty)
        }
    }

    func testShaderParameterValidation() {
        XCTAssertTrue(TwoDShaderParameters().isValid)
        XCTAssertFalse(TwoDShaderParameters(strength: 1.5).isValid)
        XCTAssertFalse(TwoDShaderParameters(strength: -0.1).isValid)
        XCTAssertFalse(TwoDShaderParameters(threshold: 2).isValid)
        XCTAssertFalse(TwoDShaderParameters(density: -1).isValid)
        XCTAssertFalse(TwoDShaderParameters(direction: 200).isValid)
        XCTAssertTrue(TwoDShaderParameters(direction: -180).isValid)
        XCTAssertFalse(TwoDShaderParameters(color: Vec4(1.2, 0, 0, 1)).isValid)
        XCTAssertFalse(TwoDShaderParameters(strength: .nan).isValid)
    }

    func testShaderEntryCodableAndBackCompat() throws {
        let entry = TwoDShaderEntry(
            kind: .halftone,
            parameters: TwoDShaderParameters(
                strength: 0.6, threshold: 0.4,
                color: Vec4(0.1, 0.2, 0.3, 1), direction: 30, density: 0.7))
        let data = try JSONEncoder().encode(entry)
        let decoded = try JSONDecoder().decode(TwoDShaderEntry.self, from: data)
        XCTAssertEqual(decoded, entry)

        // Partial JSON falls back to the kind defaults.
        let partial = #"{"kind":"bloom","parameters":{"strength":0.5}}"#
        let partialEntry = try JSONDecoder().decode(
            TwoDShaderEntry.self, from: Data(partial.utf8))
        XCTAssertTrue(partialEntry.isEnabled)
        XCTAssertEqual(partialEntry.kind, .bloom)
        XCTAssertEqual(partialEntry.parameters.strength, 0.5, accuracy: 0.0001)
        XCTAssertEqual(partialEntry.parameters.threshold,
                       TwoDShaderKind.bloom.defaultParameters.threshold, accuracy: 0.0001)

        // Unknown kind fails decoding.
        XCTAssertThrowsError(try JSONDecoder().decode(
            TwoDShaderEntry.self, from: Data(#"{"kind":"sparkle"}"#.utf8)))
    }

    // MARK: Stack editing

    func testDocumentAddUpdateMoveRemoveShaders() throws {
        var document = TwoDAnimationDocument(name: "Shaders")
        let layerID = try XCTUnwrap(document.addLayer(name: "Kai", kind: .drawing))
        let outlineID = try XCTUnwrap(document.addShader(.outline))
        let bloomID = try XCTUnwrap(document.addShader(.bloom))
        XCTAssertEqual(document.shaders.map(\.kind), [.outline, .bloom])

        // Layer stack is separate from the frame stack.
        let layerOutlineID = try XCTUnwrap(
            document.addShader(.outline, forLayer: layerID))
        XCTAssertEqual(document.shaders.count, 2)
        XCTAssertEqual(document.shaderStack(forLayer: layerID).map(\.kind), [.outline])

        // Update parameters and toggle off.
        XCTAssertTrue(document.updateShader(id: bloomID, forLayer: nil) {
            $0.parameters.strength = 0.32
            $0.parameters.threshold = 0.7
            $0.parameters.density = 0.8
            $0.parameters.direction = 15
            $0.parameters.color = Vec4(1, 0.5, 0.25, 1)
            $0.isEnabled = false
        })
        let updated = try XCTUnwrap(document.shaders.first { $0.id == bloomID })
        XCTAssertEqual(updated.parameters.strength, 0.32, accuracy: 0.0001)
        XCTAssertEqual(updated.parameters.threshold, 0.7, accuracy: 0.0001)
        XCTAssertEqual(updated.parameters.color.y, 0.5, accuracy: 0.0001)
        XCTAssertFalse(updated.isEnabled)

        // Invalid update is rejected and leaves the stack unchanged.
        let before = document
        XCTAssertFalse(document.updateShader(id: bloomID, forLayer: nil) {
            $0.parameters.strength = 9
        })
        XCTAssertEqual(document, before)
        XCTAssertTrue(document.updateShader(id: layerOutlineID, forLayer: layerID) {
            $0.isEnabled = false
        })

        // Reorder: move bloom to the front.
        XCTAssertTrue(document.moveShader(id: bloomID, toIndex: 0, forLayer: nil))
        XCTAssertEqual(document.shaders.map(\.id), [bloomID, outlineID])
        XCTAssertTrue(document.moveShader(id: bloomID, toIndex: 99, forLayer: nil))
        XCTAssertEqual(document.shaders.map(\.id), [outlineID, bloomID])

        // The frame outline is still on; switching it off clears the flag.
        XCTAssertTrue(document.hasEnabledShaders)
        XCTAssertTrue(document.updateShader(id: outlineID, forLayer: nil) {
            $0.isEnabled = false
        })
        XCTAssertFalse(document.hasEnabledShaders)

        // Remove.
        XCTAssertTrue(document.removeShader(id: outlineID, forLayer: nil))
        XCTAssertEqual(document.shaders.map(\.id), [bloomID])
        XCTAssertFalse(document.removeShader(id: outlineID, forLayer: nil))
        XCTAssertTrue(document.removeShader(id: layerOutlineID, forLayer: layerID))
        XCTAssertTrue(document.shaderStack(forLayer: layerID).isEmpty)
        try document.validate()
    }

    func testShaderStackLimitsAndUnknownLayer() throws {
        var document = TwoDAnimationDocument(name: "Limits")
        for _ in 0..<TwoDAnimationDocument.maximumShaderCount {
            XCTAssertNotNil(document.addShader(.outline))
        }
        XCTAssertNil(document.addShader(.bloom))
        XCTAssertNil(document.addShader(.outline, forLayer: UUID()))
        XCTAssertFalse(document.setShaderStack(
            [TwoDShaderEntry(kind: .outline, parameters: TwoDShaderParameters(strength: 4))],
            forLayer: nil))
        let duplicate = TwoDShaderEntry(kind: .outline)
        XCTAssertFalse(document.setShaderStack([duplicate, duplicate], forLayer: nil))
        try document.validate()
    }

    // MARK: Save / load

    func testShaderStacksSaveAndReloadWithDocument() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("two-d-shader-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }

        var document = TwoDAnimationDocument(name: "Shader Scene", endFrame: 23)
        let layerID = try XCTUnwrap(document.addLayer(name: "Kai", kind: .drawing))
        var cel = TwoDCel(frame: 0)
        cel.strokes = [TwoDStroke(points: [TwoDPoint(100, 100), TwoDPoint(500, 900)])]
        if let index = document.layers.firstIndex(where: { $0.id == layerID }) {
            document.layers[index].cels = [cel]
        }
        let frameShaderID = try XCTUnwrap(document.addShader(.posterize))
        let layerShaderID = try XCTUnwrap(document.addShader(.outline, forLayer: layerID))
        try document.validate()

        let url = directory.appendingPathComponent("scene.toon2d")
        try document.save(to: url)
        let loaded = try TwoDAnimationDocument.load(from: url)
        XCTAssertEqual(loaded, document)
        XCTAssertEqual(loaded.shaders.count, 1)
        XCTAssertEqual(loaded.shaders.first?.id, frameShaderID)
        XCTAssertEqual(loaded.shaders.first?.kind, .posterize)
        XCTAssertEqual(loaded.shaderStack(forLayer: layerID).first?.id, layerShaderID)
        XCTAssertEqual(loaded.shaderStack(forLayer: layerID).first?.kind, .outline)
        XCTAssertTrue(loaded.hasEnabledShaders)
    }

    func testOldDocumentWithoutShadersLoadsEmptyStacks() throws {
        let json = """
        {"version":1,"name":"Old","width":1920,"height":1080,"fps":24,
         "startFrame":0,"endFrame":23,"backgroundColor":{"x":1,"y":1,"z":1,"w":1},
         "layers":[{"id":"\(UUID().uuidString)","name":"BG","kind":"drawing",
           "isVisible":true,"opacity":1,
           "cels":[{"id":"\(UUID().uuidString)","frame":0,"strokes":[]}],
           "transformKeyframes":[]}]}
        """
        let document = try JSONDecoder().decode(
            TwoDAnimationDocument.self, from: Data(json.utf8))
        XCTAssertTrue(document.shaders.isEmpty)
        XCTAssertTrue(document.layers[0].shaders.isEmpty)
        XCTAssertFalse(document.hasEnabledShaders)
        try document.validate()
    }

    func testInvalidShaderStackFailsValidation() throws {
        var document = TwoDAnimationDocument(name: "Bad")
        document.shaders = [
            TwoDShaderEntry(kind: .outline, parameters: TwoDShaderParameters(density: 3)),
        ]
        XCTAssertThrowsError(try document.validate())
    }

    func testShaderParameterClampingAndLenientDecode() throws {
        let wild = TwoDShaderParameters(
            strength: 4, threshold: -2, color: Vec4(2, -1, .nan, 9),
            direction: 720, density: .infinity)
        let clamped = wild.clamped
        XCTAssertTrue(clamped.isValid)
        XCTAssertEqual(clamped.strength, 1)
        XCTAssertEqual(clamped.threshold, 0)
        XCTAssertEqual(clamped.direction, 180)
        XCTAssertEqual(clamped.density, 0.5, accuracy: 0.0001)
        // Out-of-range JSON loads clamped instead of poisoning the doc.
        let json = #"{"kind":"outline","parameters":{"strength":9,"direction":-999}}"#
        let entry = try JSONDecoder().decode(
            TwoDShaderEntry.self, from: Data(json.utf8))
        XCTAssertTrue(entry.isValid)
        XCTAssertEqual(entry.parameters.strength, 1)
        XCTAssertEqual(entry.parameters.direction, -180)
    }

    func testShaderPresetsApplyAndReplace() throws {
        XCTAssertFalse(TwoDShaderPreset.all.isEmpty)
        for preset in TwoDShaderPreset.all {
            XCTAssertFalse(preset.kinds.isEmpty, preset.id)
            XCTAssertTrue(preset.makeStack().allSatisfy(\.isValid), preset.id)
            XCTAssertEqual(TwoDShaderPreset.named(preset.id)?.id, preset.id)
            XCTAssertEqual(TwoDShaderPreset.named(preset.name)?.id, preset.id)
        }
        var document = TwoDAnimationDocument(name: "Preset")
        _ = document.addShader(.filmGrain)
        let preset = try XCTUnwrap(TwoDShaderPreset.named("anime ink"))
        XCTAssertTrue(document.applyShaderPreset(preset, forLayer: nil))
        XCTAssertEqual(document.shaders.map(\.kind), [.posterize, .outline])
        XCTAssertFalse(document.applyShaderPreset(preset, forLayer: UUID()))
        try document.validate()
    }

    // MARK: MCP session tools

    func testSessionShaderTools() throws {
        var session = TwoDStudioSession()
        _ = try session.execute(tool: "studio_2d_create", arguments: ["name": "Shader MCP"])
        _ = try session.execute(tool: "studio_2d_add_layer", arguments: ["name": "Kai"])

        // Add to the frame stack.
        let added = try XCTUnwrap(session.execute(
            tool: "studio_2d_shader_add",
            arguments: [
                "kind": "glow", "strength": 0.5, "threshold": 0.6,
                "density": 0.4, "color": "sickly-cyan",
            ]) as? [String: Any])
        let addedID = try XCTUnwrap(added["added_id"] as? String)
        XCTAssertEqual((added["target"] as? String), "frame")
        let stack = try XCTUnwrap(added["stack"] as? [[String: Any]])
        XCTAssertEqual(stack.count, 1)
        XCTAssertEqual(stack[0]["kind"] as? String, "bloom")
        XCTAssertEqual(stack[0]["strength"] as? Double ?? 0, 0.5, accuracy: 0.001)
        let color = try XCTUnwrap(stack[0]["color"] as? [Double])
        XCTAssertGreaterThan(color[2], color[0]) // sickly-cyan

        // Add to a layer stack with defaults.
        let layerAdd = try XCTUnwrap(session.execute(
            tool: "studio_2d_shader_add",
            arguments: ["kind": "outline", "target": "layer", "layer": "Kai"])
            as? [String: Any])
        XCTAssertEqual(layerAdd["target"] as? String, "layer")
        XCTAssertEqual((layerAdd["stack"] as? [[String: Any]])?.count, 1)

        // Update by index and reorder.
        let updated = try XCTUnwrap(session.execute(
            tool: "studio_2d_shader_update",
            arguments: ["target": "layer", "layer": "Kai", "index": 0,
                        "strength": 0.9, "direction": 30, "density": 0.2,
                        "enabled": false]) as? [String: Any])
        let updatedStack = try XCTUnwrap(updated["stack"] as? [[String: Any]])
        XCTAssertEqual(updatedStack[0]["enabled"] as? Bool, false)
        XCTAssertEqual(updatedStack[0]["strength"] as? Double ?? 0, 0.9, accuracy: 0.001)
        XCTAssertEqual(updatedStack[0]["direction"] as? Double ?? 0, 30, accuracy: 0.001)

        // Add a second frame shader, move the first to index 1, then remove by id.
        _ = try session.execute(tool: "studio_2d_shader_add", arguments: ["kind": "halftone"])
        let moved = try XCTUnwrap(session.execute(
            tool: "studio_2d_shader_update",
            arguments: ["id": addedID, "move_to": 1]) as? [String: Any])
        let movedStack = try XCTUnwrap(moved["stack"] as? [[String: Any]])
        XCTAssertEqual(movedStack.map { $0["kind"] as! String }, ["halftone", "bloom"])
        let removed = try XCTUnwrap(session.execute(
            tool: "studio_2d_shader_remove", arguments: ["id": addedID])
            as? [String: Any])
        XCTAssertEqual((removed["stack"] as? [[String: Any]])?.count, 1)

        // State exposes both stacks.
        let state = try XCTUnwrap(session.execute(
            tool: "studio_2d_get_state", arguments: [:]) as? [String: Any])
        let shaderState = try XCTUnwrap(state["shaders"] as? [String: Any])
        XCTAssertEqual((shaderState["frame"] as? [[String: Any]])?.count, 1)
        let layerStacks = try XCTUnwrap(shaderState["layers"] as? [[String: Any]])
        let kaiState = try XCTUnwrap(layerStacks.first { ($0["layer"] as? String) == "Kai" })
        XCTAssertEqual((kaiState["shaders"] as? [[String: Any]])?.count, 1)
        let characterState = try XCTUnwrap(layerStacks.first { ($0["layer"] as? String) == "Character" })
        XCTAssertEqual((characterState["shaders"] as? [[String: Any]])?.count, 0)

        // Get returns kinds and defaults.
        let get = try XCTUnwrap(session.execute(
            tool: "studio_2d_shaders_get", arguments: [:]) as? [String: Any])
        XCTAssertEqual((get["available_kinds"] as? [[String: Any]])?.count,
                       TwoDStudioSession.shaderKindNames.count)

        // Clear and errors.
        let cleared = try XCTUnwrap(session.execute(
            tool: "studio_2d_shaders_clear", arguments: ["target": "layer", "layer": "Kai"])
            as? [String: Any])
        XCTAssertEqual((cleared["stack"] as? [[String: Any]])?.count, 0)
        XCTAssertThrowsError(try session.execute(
            tool: "studio_2d_shader_add", arguments: ["kind": "sparkle"]))
        XCTAssertThrowsError(try session.execute(
            tool: "studio_2d_shader_add",
            arguments: ["kind": "outline", "strength": 4]))
        XCTAssertThrowsError(try session.execute(
            tool: "studio_2d_shader_remove", arguments: ["index": 5]))
        XCTAssertThrowsError(try session.execute(
            tool: "studio_2d_shader_add",
            arguments: ["kind": "outline", "target": "layer", "layer": "Nobody"]))
    }

    func testShaderUpdateFindsLayerShaderByIDWithoutTarget() throws {
        var session = TwoDStudioSession()
        _ = try session.execute(tool: "studio_2d_create", arguments: ["name": "Shader Find"])
        _ = try session.execute(tool: "studio_2d_add_layer", arguments: ["name": "Kai"])
        let frameAdd = try XCTUnwrap(session.execute(
            tool: "studio_2d_shader_add",
            arguments: ["kind": "bloom", "strength": 0.4]) as? [String: Any])
        let frameShaderID = try XCTUnwrap(frameAdd["added_id"] as? String)
        let layerAdd = try XCTUnwrap(session.execute(
            tool: "studio_2d_shader_add",
            arguments: ["kind": "outline", "target": "layer", "layer": "Kai",
                        "strength": 0.55]) as? [String: Any])
        let layerShaderID = try XCTUnwrap(layerAdd["added_id"] as? String)

        // A layer shader id resolves to its layer with no target argument.
        let updated = try XCTUnwrap(session.execute(
            tool: "studio_2d_shader_update",
            arguments: ["id": layerShaderID, "strength": 0.25,
                        "threshold": 0.3]) as? [String: Any])
        XCTAssertEqual(updated["target"] as? String, "layer")
        let stack = try XCTUnwrap(updated["stack"] as? [[String: Any]])
        XCTAssertEqual(stack.count, 1)
        XCTAssertEqual(stack[0]["id"] as? String, layerShaderID)
        XCTAssertEqual(stack[0]["strength"] as? Double ?? 0, 0.25, accuracy: 0.001)
        XCTAssertEqual(stack[0]["threshold"] as? Double ?? 0, 0.3, accuracy: 0.001)

        // The frame stack is untouched, and a frame id still updates the frame.
        let state = try XCTUnwrap(session.execute(
            tool: "studio_2d_get_state", arguments: [:]) as? [String: Any])
        let shaders = try XCTUnwrap(state["shaders"] as? [String: Any])
        let frameStack = try XCTUnwrap(shaders["frame"] as? [[String: Any]])
        XCTAssertEqual(frameStack.count, 1)
        XCTAssertEqual(frameStack[0]["strength"] as? Double ?? 0, 0.4, accuracy: 0.001)
        let frameUpdate = try XCTUnwrap(session.execute(
            tool: "studio_2d_shader_update",
            arguments: ["id": frameShaderID, "strength": 0.7]) as? [String: Any])
        XCTAssertEqual(frameUpdate["target"] as? String, "frame")
        XCTAssertEqual((frameUpdate["stack"] as? [[String: Any]])?.first?["strength"] as? Double ?? 0,
                       0.7, accuracy: 0.001)

        // An explicit target=frame still rejects a layer shader id.
        XCTAssertThrowsError(try session.execute(
            tool: "studio_2d_shader_update",
            arguments: ["id": layerShaderID, "target": "frame", "strength": 0.2]))
        // An unknown id is still an error.
        XCTAssertThrowsError(try session.execute(
            tool: "studio_2d_shader_update",
            arguments: ["id": UUID().uuidString, "strength": 0.2]))
    }

    func testShaderStackRoundTripsThroughSessionSave() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("two-d-shader-session-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("shaders.toon2d")

        var session = TwoDStudioSession()
        _ = try session.execute(tool: "studio_2d_create", arguments: ["name": "Save Test"])
        _ = try session.execute(tool: "studio_2d_shader_add", arguments: ["kind": "outline"])
        _ = try session.execute(tool: "studio_2d_shader_add",
                                arguments: ["kind": "speed_lines", "target": "layer",
                                            "layer": "Character"])
        _ = try session.execute(tool: "studio_2d_save", arguments: ["path": url.path])

        let loaded = try TwoDAnimationDocument.load(from: url)
        XCTAssertEqual(loaded.shaders.map(\.kind), [.outline])
        let character = try XCTUnwrap(loaded.layers.first { $0.name == "Character" })
        XCTAssertEqual(character.shaders.map(\.kind), [.speedLines])
        try loaded.validate()
    }
}
