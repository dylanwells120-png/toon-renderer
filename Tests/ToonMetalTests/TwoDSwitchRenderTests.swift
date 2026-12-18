import CoreGraphics
import Foundation
import XCTest
import ToonCore
@testable import ToonMetal

/// Offscreen 2D rendering honours switch layers: only the child chosen by the
/// switch track at each frame is drawn.
final class TwoDSwitchRenderTests: XCTestCase {
    func testRenderShowsOnlyKeyedSwitchChild() throws {
        var document = TwoDAnimationDocument(
            name: "Switch Render", width: 40, height: 40, endFrame: 5,
            backgroundColor: Vec4(1, 1, 1, 1)
        )
        let switchID = try XCTUnwrap(document.addSwitchLayer(
            name: "Mouth", alternativeNames: ["Closed", "Open"]
        ))
        let children = document.switchChildren(of: switchID)
        let square = [TwoDPoint(0, 0), TwoDPoint(40, 0), TwoDPoint(40, 40), TwoDPoint(0, 40)]
        for (index, color) in [Vec4(1, 0, 0, 1), Vec4(0, 0, 1, 1)].enumerated() {
            let childID = children[index].id
            let layerIndex = try XCTUnwrap(document.layers.firstIndex { $0.id == childID })
            document.layers[layerIndex].cels[0].fills = [
                TwoDFill(points: square, color: color)
            ]
        }
        XCTAssertTrue(document.setSwitchKey(
            frame: 2, childLayerID: children[1].id, forSwitch: switchID
        ))

        var cache: [String: CGImage] = [:]
        func centerPixel(frame: Int) throws -> (r: UInt8, g: UInt8, b: UInt8) {
            let image = try XCTUnwrap(TwoDLookMedia.renderFrame(
                document: document, frame: frame, width: 40, height: 40,
                documentDirectory: nil, imageCache: &cache
            ))
            let data = try XCTUnwrap(image.dataProvider?.data) as Data
            let offset = 20 * image.bytesPerRow + 20 * 4
            return (data[offset], data[offset + 1], data[offset + 2])
        }

        // Frame 0 shows the first child (red square), not the blue one.
        let first = try centerPixel(frame: 0)
        XCTAssertGreaterThan(first.r, 200)
        XCTAssertLessThan(first.b, 60)
        // Frame 2 switches to the second child (blue square).
        let second = try centerPixel(frame: 2)
        XCTAssertGreaterThan(second.b, 200)
        XCTAssertLessThan(second.r, 60)
        // Frame 5 holds the keyed child.
        let held = try centerPixel(frame: 5)
        XCTAssertGreaterThan(held.b, 200)
        XCTAssertLessThan(held.r, 60)
    }
}
