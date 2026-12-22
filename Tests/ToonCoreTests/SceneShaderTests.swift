import Foundation
import XCTest
@testable import ToonCore

/// Shader stacks on 3D scene documents.
final class SceneShaderTests: XCTestCase {
    private func document() -> SceneDocument {
        SceneDocument(name: "Shaded", glbPath: "scene.glb")
    }

    func testStackEditingAndRoundTrip() throws {
        var doc = document()
        let outline = try XCTUnwrap(doc.addShader(.outline))
        let grain = try XCTUnwrap(doc.addShader(.filmGrain))
        XCTAssertTrue(doc.moveShader(id: grain, toIndex: 0, forLayer: nil))
        XCTAssertTrue(doc.updateShader(id: outline, forLayer: nil) { $0.parameters.strength = 0.3 })

        let decoded = try SceneDocument.decode(JSONEncoder().encode(doc))
        XCTAssertEqual(decoded, doc)
        XCTAssertEqual(decoded.shaders?.map(\.kind), [.filmGrain, .outline])
        XCTAssertTrue(decoded.hasEnabledShaders)

        XCTAssertTrue(doc.setShaderStack([], forLayer: nil))
        XCTAssertNil(doc.shaders)
    }

    func testScenesHaveNoLayerStacks() {
        var doc = document()
        XCTAssertNil(doc.addShader(.bloom, forLayer: UUID()))
        XCTAssertNil(doc.shaders)
    }

    func testFilesWithoutShadersStillLoad() throws {
        let data = try JSONEncoder().encode(document())
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("shaders"))
        XCTAssertNil(try SceneDocument.decode(data).shaders)
    }

    func testInvalidStacksAreRejected() throws {
        var doc = document()
        let entry = TwoDShaderEntry(kind: .bloom)
        XCTAssertFalse(doc.setShaderStack([entry, entry], forLayer: nil))
        doc.shaders = [entry, entry]
        XCTAssertThrowsError(try SceneDocument.decode(JSONEncoder().encode(doc)))
        XCTAssertTrue(doc.setShaderStack(
            (0..<32).map { _ in TwoDShaderEntry(kind: .bloom) }, forLayer: nil))
        XCTAssertNil(doc.addShader(.outline))
    }

    func testStackAndFrameReachRenderSettings() {
        var doc = document()
        XCTAssertTrue(doc.renderSettings.shaders.isEmpty)
        doc.addShader(.halftone)
        let settings = doc.evaluated(atFrame: 4).renderSettings(atFrame: 5)
        XCTAssertEqual(settings.shaders.map(\.kind), [.halftone])
        XCTAssertEqual(settings.shaderFrame, 5)
    }

    func testRenderSettingsToolEditsTheStack() throws {
        var doc = document()
        let base = Scene(
            name: "Empty", materials: [], meshes: [], instances: [], camera: nil,
            bounds: AABB(min: .zero, max: Vec3(1, 1, 1)), skeletons: [])
        func set(_ shaders: Any) throws -> [[String: Any]] {
            let result = try SceneEditTools.execute(
                tool: "studio_set_render_settings", arguments: ["shaders": shaders],
                document: &doc, base: base, frame: 0)
            return try XCTUnwrap(result["shaders"] as? [[String: Any]])
        }
        let added = try set([
            ["kind": "kestrel_snow", "density": 0.8], ["kind": "film_grain", "enabled": false],
        ])
        XCTAssertEqual(added.map { $0["name"] as? String }, ["Kestrel Snow", "Film Grain"])
        XCTAssertEqual(doc.shaders?.first?.parameters.density, 0.8)
        XCTAssertEqual(doc.shaders?.last?.isEnabled, false)

        // Keep the second one by id, turned on, and drop the first.
        let grain = try XCTUnwrap(doc.shaders?.last)
        _ = try set([["id": grain.id.uuidString, "enabled": true]])
        XCTAssertEqual(doc.shaders?.map(\.id), [grain.id])
        XCTAssertEqual(doc.shaders?.first?.isEnabled, true)

        let before = doc
        XCTAssertThrowsError(try set([["kind": "sparkle"]]))
        XCTAssertThrowsError(try set([["id": UUID().uuidString]]))
        XCTAssertThrowsError(try set([["kind": "bloom", "strength": 3]]))
        XCTAssertThrowsError(try set("bloom"))
        XCTAssertEqual(doc, before)
        _ = try set([[String: Any]]())
        XCTAssertNil(doc.shaders)
    }
}
