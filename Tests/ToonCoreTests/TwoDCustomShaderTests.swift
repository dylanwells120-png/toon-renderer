import XCTest
@testable import ToonCore

final class TwoDCustomShaderTests: XCTestCase {
    func testTemplatesHaveUniqueNamesAndAreFound() {
        let all = TwoDShaderTemplate.all
        XCTAssertEqual(Set(all.map(\.id)).count, all.count)
        for template in all {
            XCTAssertEqual(TwoDShaderTemplate.named(template.id)?.id, template.id)
            XCTAssertEqual(TwoDShaderTemplate.named(template.name)?.id, template.id)
            XCTAssertNil(TwoDShaderKind.builtIn.first { $0.rawValue == template.id })
            if let texture = template.texture {
                XCTAssertNotNil(TextureLibrary.shared.texture(named: texture))
            }
        }
    }

    func testCustomShaderSurvivesSaving() throws {
        var document = TwoDAnimationDocument(name: "S")
        var entry = try XCTUnwrap(TwoDShaderTemplate.named("kestrel_texture")).makeEntry()
        entry.setTexture("denim_blue")
        XCTAssertNotEqual(entry.parameters.color, Vec4(1, 1, 1, 1))
        var cleared = entry
        cleared.setTexture("")
        XCTAssertNil(cleared.texture)
        XCTAssertEqual(cleared.parameters.color, Vec4(1, 1, 1, 1))
        XCTAssertNotNil(document.addShader(entry))
        let reopened = try JSONDecoder().decode(TwoDAnimationDocument.self, from: JSONEncoder().encode(document))
        XCTAssertEqual(reopened.shaders, [entry])
        XCTAssertEqual(reopened.shaders[0].texture, "denim_blue")
    }

    func testFixedShadersSaveAsBefore() throws {
        let data = try JSONEncoder().encode(TwoDShaderEntry(kind: .bloom))
        let raw = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(raw.keys), ["id", "kind", "isEnabled", "parameters"])
    }

    func testCodeThatReadsFilesIsRefused() {
        for source in [
            "", "  \n", "#include \"/etc/passwd\"", "# /* x */ import <a>", "#inc\\\nlude \"a\"",
            "%:include \"a\"", "#pragma once", String(repeating: "a", count: 70_000),
        ] {
            XCTAssertNotNil(TwoDShaderEntry.sourceProblem(source), String(source.prefix(20)))
            XCTAssertFalse(TwoDShaderEntry(kind: .custom, source: source).isValid)
        }
        XCTAssertNil(TwoDShaderEntry.sourceProblem("#define A 1\nfloat4 shade() { return A; }"))
    }

    func testToolsAddAndEditCustomShaders() throws {
        var session = TwoDStudioSession()
        _ = try session.execute(tool: "studio_2d_create", arguments: ["name": "S"])
        _ = try session.execute(tool: "studio_2d_shader_add", arguments: [
            "kind": "kestrel_texture", "texture": "linen", "density": 0.7])
        let entry = try XCTUnwrap(session.document?.shaders.first)
        XCTAssertEqual(entry.texture, "linen")
        XCTAssertEqual(entry.parameters.density, 0.7)
        _ = try session.execute(tool: "studio_2d_shader_update", arguments: ["index": 0, "source": "float4 shade() {}", "name": "B"])
        XCTAssertEqual(session.document?.shaders.first?.source, "float4 shade() {}")
        XCTAssertThrowsError(try session.execute(
            tool: "studio_2d_shader_update", arguments: ["index": 0, "texture": "chocolate"]))
        _ = try session.execute(tool: "studio_2d_shader_add", arguments: ["kind": "bloom"])
        XCTAssertThrowsError(try session.execute(
            tool: "studio_2d_shader_update", arguments: ["index": 1, "source": "float4 shade() {}"]))
        let state = try session.execute(tool: "studio_2d_shaders_get", arguments: [:])
        XCTAssertTrue(((state as? [String: Any])?["custom_shader_reference"] as? String)?.contains("canvas.art") == true)
    }
}
