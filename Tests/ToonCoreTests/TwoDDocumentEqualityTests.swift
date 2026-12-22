import XCTest
@testable import ToonCore

/// The document's `==` is written by hand. A field it forgets makes undo and
/// MCP edits drop changes to that field.
final class TwoDDocumentEqualityTests: XCTestCase {
    func testEqualityNoticesEveryKindOfEdit() {
        let base = TwoDAnimationDocument.celAnimationTemplate()
        func differs(_ name: String, _ edit: (inout TwoDAnimationDocument) -> Void) {
            var copy = base
            edit(&copy)
            XCTAssertNotEqual(copy, base, "== ignores \(name)")
        }
        differs("palette") { $0.palette.name += "!" }
        differs("shaders") { $0.shaders.append(TwoDShaderEntry(kind: .halftone)) }
        differs("paper") { $0.paper.amount += 0.25 }
        differs("references") {
            $0.references.append(ProductionReference(name: "Ref", kind: .turnaround))
        }
        differs("puppets") { $0.puppets.append(TwoDPuppet(name: "Kai")) }
        differs("symbols") { $0.symbols.append(TwoDSymbol(name: "Dot", shapesJSON: "[]")) }
    }

    /// Fails when a stored property is added: compare it in `==` (TwoDAudio.swift),
    /// check it above, then list it here.
    func testNoNewFieldIsForgotten() {
        let fields = Mirror(reflecting: TwoDAnimationDocument.celAnimationTemplate())
            .children.compactMap(\.label)
        XCTAssertEqual(Set(fields), [
            "version", "name", "width", "height", "fps", "startFrame", "endFrame",
            "backgroundColor", "palette", "layers", "cameraKeyframes", "look",
            "shaders", "paper", "audioFilePath", "audioTimeline", "references",
            "puppets", "symbols",
        ])
    }
}
