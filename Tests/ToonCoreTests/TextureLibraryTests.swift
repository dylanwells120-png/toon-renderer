import XCTest
@testable import ToonCore

final class TextureLibraryTests: XCTestCase {
    func testEveryTextureHasItsPictures() throws {
        let library = TextureLibrary.shared
        XCTAssertEqual(library.textures.count, 78)
        XCTAssertEqual(Set(library.textures.map(\.id)).count, 78)
        let licences = try String(
            contentsOf: XCTUnwrap(library.folder).appendingPathComponent("LICENCE.md"), encoding: .utf8)
        XCTAssertTrue(licences.contains("CC0"))
        for texture in library.textures {
            let maps = try XCTUnwrap(library.surfaceMaps(texture.id))
            XCTAssertNotNil(maps.baseColor, texture.id)
            XCTAssertNotNil(maps.normal, texture.id)
            XCTAssertNotNil(maps.metallicRoughness, texture.id)
            XCTAssertGreaterThan(texture.tileSize, 0)
            XCTAssertEqual(texture.tint.count, 3)
        }
        XCTAssertEqual(library.texture(named: "Blue Denim")?.id, "denim_blue")
        XCTAssertEqual(library.texture(named: "rock cliff")?.id, "rock_cliff")
        XCTAssertNil(library.texture(named: "none"))
        XCTAssertNil(library.surfaceMaps("../../samples"))
    }

    private func document() -> SceneDocument {
        SceneDocument(name: "T", glbPath: "t.glb", materials: [
            Material(name: "Wall", baseColor: Vec4(0.2, 0.3, 0.4, 0.5), roughness: 0.3)])
    }

    private var scene: Scene {
        Scene(name: "T", materials: [], meshes: [], instances: [], camera: nil,
              bounds: AABB(min: .zero, max: Vec3(1, 1, 1)))
    }

    private func edit(_ tool: String, _ arguments: [String: Any], _ document: inout SceneDocument) throws -> [String: Any] {
        try SceneEditTools.execute(tool: tool, arguments: arguments, document: &document, base: scene, frame: 0)
    }

    func testMaterialToolSetsTextureAndEffect() throws {
        var doc = document()
        _ = try edit("studio_edit_material", [
            "material": "wall", "texture": "Blue Denim", "texture_scale": 2.0,
            "effect": "snow", "effect_amount": 0.25, "metallic": 0.5], &doc)
        let material = doc.materials[0]
        XCTAssertEqual(material.texture, "denim_blue")
        XCTAssertEqual(material.baseColor.z, 0.283, accuracy: 1e-4)
        XCTAssertEqual(material.baseColor.w, 0.5)
        XCTAssertEqual(material.textureScale, 2)
        XCTAssertEqual(material.effect, .snow)
        XCTAssertEqual(material.effectAmount, 0.25)
        XCTAssertEqual(material.metallic, 0.5)
        // The caller's color wins over the texture's usual one.
        _ = try edit("studio_edit_material", ["index": 0, "texture": "linen", "color": [1.0, 0.0, 0.0]], &doc)
        XCTAssertEqual(doc.materials[0].baseColor.x, 1, accuracy: 1e-4)
        XCTAssertEqual(doc.materials[0].baseColor.y, 0, accuracy: 1e-4)
        _ = try edit("studio_edit_material", ["index": 0, "texture": "model", "effect": "none"], &doc)
        XCTAssertNil(doc.materials[0].texture)
        XCTAssertNil(doc.materials[0].effect)
        // The model gets its own look back.
        XCTAssertEqual(doc.materials[0].baseColor, Vec4(0.2, 0.3, 0.4, 0.5))
        XCTAssertEqual(doc.materials[0].roughness, 0.3)
        XCTAssertNil(doc.materials[0].ownFinish)
        XCTAssertThrowsError(try edit("studio_edit_material", ["index": 0, "texture": "chocolate"], &doc))
        XCTAssertThrowsError(try edit("studio_edit_material", ["index": 0, "effect": "lava"], &doc))
    }

    func testChoosingTheSameTextureKeepsItsColor() throws {
        let denim = try XCTUnwrap(TextureLibrary.shared.texture(named: "denim_blue"))
        var material = Material(name: "A", baseColor: Vec4(1, 1, 1, 1))
        material.apply(denim)
        material.baseColor = Vec4(1, 0, 0, 1)
        material.apply(denim)
        XCTAssertEqual(material.baseColor, Vec4(1, 0, 0, 1))
        material.removeLibraryTexture(showingModelPictures: false)
        XCTAssertEqual(material.texture, Material.noTexture)
        XCTAssertEqual(material.baseColor, Vec4(1, 1, 1, 1))
    }

    func testRealisticStyleAndSkyAreSaved() throws {
        var doc = document()
        _ = try edit("studio_set_render_settings", [
            "style": "realistic", "sky": ["cloud_coverage": 0.9, "is_visible": false]], &doc)
        XCTAssertThrowsError(try edit("studio_set_render_settings", ["sky": ["cloud_coverage": 5]], &doc))
        XCTAssertThrowsError(try edit("studio_set_render_settings", ["sky": ["haze": 0]], &doc))
        let reopened = try SceneDocument.decode(JSONEncoder().encode(doc))
        XCTAssertEqual(reopened.style, .realistic)
        XCTAssertEqual(reopened.sky?.cloudCoverage, 0.9)
        XCTAssertEqual(reopened.sky?.isVisible, false)
        XCTAssertEqual(reopened.renderSettings.sky, reopened.sky)
        XCTAssertEqual(reopened.renderSettings(atFrame: 48).time, 2, accuracy: 1e-5)
    }

    func testOlderMaterialsStillOpen() throws {
        let json = #"{"name":"A","baseColor":{"x":1,"y":1,"z":1,"w":1},"roughness":0.5,"emissive":{"x":0,"y":0,"z":0}}"#
        let material = try JSONDecoder().decode(Material.self, from: Data(json.utf8))
        XCTAssertEqual(material, Material(name: "A", baseColor: Vec4(1, 1, 1, 1), roughness: 0.5))
    }

    func testPosedMeshRemembersItsRestShape() {
        let skeleton = Skeleton(
            name: "S", jointNames: ["A"], parentIndices: [nil],
            restLocalMatrices: [.identity], inverseBindMatrices: [.identity])
        let primitive = MeshPrimitive(
            name: "P", positions: [Vec3(1, 0, 0)], normals: [Vec3(0, 1, 0)], indices: [], materialIndex: 0,
            skinInfluences: [SkinInfluence(joints: SIMD4(0, 0, 0, 0), weights: Vec4(1, 0, 0, 0))],
            uvs: [SIMD2(0.25, 0.5)])
        let posed = Skinning.deformedMesh(
            Mesh(name: "M", primitives: [primitive]), skeleton: skeleton,
            jointRotations: [Vec3(0, 0, 90)]).primitives[0]
        XCTAssertNotEqual(posed.positions, primitive.positions)
        XCTAssertEqual(posed.restPositions, primitive.positions)
        XCTAssertEqual(posed.restNormals, primitive.normals)
        XCTAssertEqual(posed.uvs, primitive.uvs)
    }
}
