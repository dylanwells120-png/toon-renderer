import XCTest
@testable import ToonCore

final class TwoDSymbolTests: XCTestCase {
    private func session() throws -> TwoDStudioSession {
        var session = TwoDStudioSession()
        _ = try session.execute(tool: "studio_2d_create", arguments: ["name": "Sym", "template": false])
        _ = try session.execute(tool: "studio_2d_add_layer", arguments: ["name": "A"])
        return session
    }

    func testPlacementMovesRotatesAndScalesEveryPoint() throws {
        let placed = TwoDSymbolExpander.transform(
            ["type": "rectangle", "x": 0.0, "y": 0.0, "width": 10.0, "height": 20.0,
             "line_width": 4.0],
            by: TwoDSymbolPlacement(at: (100, 50), rotationDegrees: 90, scale: (2, 2)))
        XCTAssertEqual(placed["type"] as? String, "polygon")
        let points = try XCTUnwrap(placed["points"] as? [[Double]])
        // (10, 0) scaled to (20, 0), turned 90° to (0, 20), moved to (100, 70).
        XCTAssertEqual(points[1][0], 100, accuracy: 1e-9)
        XCTAssertEqual(points[1][1], 70, accuracy: 1e-9)
        XCTAssertEqual(placed["line_width"] as? Double ?? 0, 8, accuracy: 1e-9)
    }

    func testRotatedEllipseBecomesSmoothPolygonAroundPlacedCenter() {
        let placed = TwoDSymbolExpander.transform(
            ["type": "ellipse", "center": [0.0, 0.0], "radius_x": 10.0, "radius_y": 5.0],
            by: TwoDSymbolPlacement(at: (300, 200), rotationDegrees: 45))
        XCTAssertEqual(placed["type"] as? String, "polygon")
        XCTAssertEqual(placed["smooth"] as? Bool, true)
        let points = placed["points"] as? [[Double]] ?? []
        let cx = points.map { $0[0] }.reduce(0, +) / Double(points.count)
        let cy = points.map { $0[1] }.reduce(0, +) / Double(points.count)
        XCTAssertEqual(cx, 300, accuracy: 1e-6)
        XCTAssertEqual(cy, 200, accuracy: 1e-6)
    }

    func testDefineNestedSymbolsDrawAndRoundTrip() throws {
        var session = try session()
        _ = try session.execute(tool: "studio_2d_define_symbol", arguments: [
            "name": "dot",
            "shapes": [["type": "circle", "center": [0, 0], "radius": 5, "fill": "#f00"]],
        ])
        _ = try session.execute(tool: "studio_2d_define_symbol", arguments: [
            "name": "pair",
            "shapes": [["type": "symbol", "name": "dot", "at": [-10, 0]],
                       ["type": "symbol", "name": "dot", "at": [10, 0], "flip_x": true]],
        ])
        _ = try session.execute(tool: "studio_2d_draw", arguments: [
            "layer": "A", "shapes": [["type": "symbol", "name": "pair", "at": [100, 100]]],
        ])
        let document = try XCTUnwrap(session.document)
        XCTAssertEqual(document.symbols.map(\.name), ["dot", "pair"])
        let cel = try XCTUnwrap(document.layers.first { $0.name == "A" }?.cels.first)
        XCTAssertFalse(cel.fills.isEmpty && cel.strokes.isEmpty)
        let data = try JSONEncoder().encode(document)
        let decoded = try JSONDecoder().decode(TwoDAnimationDocument.self, from: data)
        XCTAssertEqual(decoded.symbols, document.symbols)
    }

    func testUnknownSymbolNamesTheDefinedOnes() throws {
        var session = try session()
        _ = try session.execute(tool: "studio_2d_define_symbol", arguments: [
            "name": "dot", "shapes": [["type": "circle", "center": [0, 0], "radius": 5]],
        ])
        XCTAssertThrowsError(try session.execute(tool: "studio_2d_draw", arguments: [
            "layer": "A", "shapes": [["type": "symbol", "name": "nope"]],
        ])) { error in
            XCTAssertTrue("\(error)".contains("dot"))
        }
    }
}
