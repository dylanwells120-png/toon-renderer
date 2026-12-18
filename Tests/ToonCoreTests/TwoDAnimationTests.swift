import XCTest
@testable import ToonCore

final class TwoDAnimationTests: XCTestCase {
    func testDrawingCelsHoldUntilNextExposure() throws {
        var document = TwoDAnimationDocument()
        let layerID = try XCTUnwrap(document.addLayer(name: "Ink", kind: .drawing))
        let first = TwoDStroke(points: [TwoDPoint(10, 20), TwoDPoint(30, 40)])
        let second = TwoDStroke(points: [TwoDPoint(50, 60)])

        XCTAssertTrue(document.appendStroke(first, toLayer: layerID, atFrame: 0))
        XCTAssertTrue(document.appendStroke(second, toLayer: layerID, atFrame: 4))

        let layer = try XCTUnwrap(document.layers.first)
        XCTAssertEqual(layer.exposedCel(atFrame: 3)?.strokes, [first])
        XCTAssertEqual(layer.exposedCel(atFrame: 4)?.strokes, [second])
    }

    func testCutoutHierarchyTransformsAndInversePointMapping() throws {
        var document = TwoDAnimationDocument()
        let parentID = try XCTUnwrap(document.addLayer(name: "Body", kind: .cutout))
        let childID = try XCTUnwrap(document.addLayer(name: "Arm", kind: .cutout, parentID: parentID))
        XCTAssertTrue(
            document.setTransformKey(
                TwoDTransform(position: TwoDPoint(100, 50)),
                forLayer: parentID,
                atFrame: 0
            )
        )
        XCTAssertTrue(
            document.setTransformKey(
                TwoDTransform(position: TwoDPoint(10, 0)),
                forLayer: childID,
                atFrame: 0
            )
        )

        let local = TwoDPoint(5, 7)
        let world = try XCTUnwrap(document.worldPoint(local, onLayer: childID, atFrame: 0))
        XCTAssertEqual(world, TwoDPoint(115, 57))
        XCTAssertEqual(document.localPoint(world, fromLayer: childID, atFrame: 0), local)
        XCTAssertEqual(document.flattenedLayers.map(\.depth), [0, 1])
    }

    func testTransformKeyInterpolationUsesSelectedMode() throws {
        var document = TwoDAnimationDocument()
        let layerID = try XCTUnwrap(document.addLayer(name: "Hair", kind: .cutout))
        XCTAssertTrue(document.setTransformKey(.identity, forLayer: layerID, atFrame: 0, interpolation: .linear))
        XCTAssertTrue(
            document.setTransformKey(
                TwoDTransform(position: TwoDPoint(100, 40), rotationDegrees: 20),
                forLayer: layerID,
                atFrame: 10
            )
        )

        let transform = try XCTUnwrap(document.layers.first).transform(atFrame: 5)
        XCTAssertEqual(transform.position, TwoDPoint(50, 20))
        XCTAssertEqual(transform.rotationDegrees, 10)
    }

    func testDocumentSaveLoadRoundTrip() throws {
        var document = TwoDAnimationDocument(name: "Opening", width: 1280, height: 720, endFrame: 23)
        let layerID = try XCTUnwrap(document.addLayer(name: "Roughs", kind: .drawing))
        XCTAssertTrue(
            document.appendStroke(
                TwoDStroke(points: [TwoDPoint(1, 2), TwoDPoint(3, 4)], color: Vec4(0.1, 0.2, 0.3, 1)),
                toLayer: layerID,
                atFrame: 2
            )
        )
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("toon2d")
        defer { try? FileManager.default.removeItem(at: url) }

        try document.save(to: url)
        XCTAssertEqual(try TwoDAnimationDocument.load(from: url), document)
    }

    func testValidationRejectsCyclicLayerHierarchy() {
        let firstID = UUID()
        let secondID = UUID()
        let document = TwoDAnimationDocument(
            layers: [
                TwoDLayer(id: firstID, name: "A", kind: .cutout, parentID: secondID),
                TwoDLayer(id: secondID, name: "B", kind: .cutout, parentID: firstID),
            ]
        )
        XCTAssertThrowsError(try document.validate())
    }

    func testTransformRoundTripWithRotationScaleAndPivot() throws {
        var document = TwoDAnimationDocument()
        let parentID = try XCTUnwrap(document.addLayer(name: "Body", kind: .cutout))
        let childID = try XCTUnwrap(document.addLayer(name: "Arm", kind: .cutout, parentID: parentID))
        XCTAssertTrue(
            document.setTransformKey(
                TwoDTransform(
                    position: TwoDPoint(40, -15),
                    rotationDegrees: 30,
                    scale: TwoDPoint(1.5, 0.75),
                    pivot: TwoDPoint(12, 8)
                ),
                forLayer: parentID,
                atFrame: 0
            )
        )
        let childTransform = TwoDTransform(
            position: TwoDPoint(-20, 6),
            rotationDegrees: -45,
            scale: TwoDPoint(2, 0.5),
            pivot: TwoDPoint(3, -4)
        )
        XCTAssertTrue(document.setTransformKey(childTransform, forLayer: childID, atFrame: 0))

        let point = TwoDPoint(17, -9)
        let applied = childTransform.applying(to: point)
        let removed = try XCTUnwrap(childTransform.removing(from: applied))
        XCTAssertEqual(removed.x, point.x, accuracy: 0.0001)
        XCTAssertEqual(removed.y, point.y, accuracy: 0.0001)

        let world = try XCTUnwrap(document.worldPoint(point, onLayer: childID, atFrame: 0))
        let local = try XCTUnwrap(document.localPoint(world, fromLayer: childID, atFrame: 0))
        XCTAssertEqual(local.x, point.x, accuracy: 0.0001)
        XCTAssertEqual(local.y, point.y, accuracy: 0.0001)
    }

    func testTransformKeyInterpolationConstantAndEase() throws {
        var document = TwoDAnimationDocument(endFrame: 4)
        let constantID = try XCTUnwrap(document.addLayer(name: "Hold", kind: .cutout))
        let easeID = try XCTUnwrap(document.addLayer(name: "Ease", kind: .cutout))
        XCTAssertTrue(document.setTransformKey(.identity, forLayer: constantID, atFrame: 0, interpolation: .constant))
        XCTAssertTrue(document.setTransformKey(TwoDTransform(position: TwoDPoint(100, 0)), forLayer: constantID, atFrame: 4))
        XCTAssertTrue(document.setTransformKey(.identity, forLayer: easeID, atFrame: 0, interpolation: .ease))
        XCTAssertTrue(document.setTransformKey(TwoDTransform(position: TwoDPoint(100, 0)), forLayer: easeID, atFrame: 4))

        let constant = try XCTUnwrap(document.layers.first { $0.id == constantID }).transform(atFrame: 1)
        XCTAssertEqual(constant.position, .zero)
        let ease = try XCTUnwrap(document.layers.first { $0.id == easeID }).transform(atFrame: 1)
        XCTAssertEqual(ease.position.x, 100 * 0.25 * 0.25 * (3 - 2 * 0.25), accuracy: 0.0001)
    }

    func testLayerRemovalAndFrameRangeValidation() throws {
        var document = TwoDAnimationDocument(endFrame: 10)
        let parentID = try XCTUnwrap(document.addLayer(name: "Body", kind: .cutout))
        let childID = try XCTUnwrap(document.addLayer(name: "Arm", kind: .cutout, parentID: parentID))
        let stroke = TwoDStroke(points: [TwoDPoint(1, 1), TwoDPoint(2, 2)])

        XCTAssertFalse(document.removeLeafLayer(parentID))
        XCTAssertFalse(document.appendStroke(stroke, toLayer: childID, atFrame: 11))
        XCTAssertFalse(document.setTransformKey(.identity, forLayer: childID, atFrame: -1))
        XCTAssertTrue(document.removeLeafLayer(childID))
        XCTAssertTrue(document.removeLeafLayer(parentID))

        let orphan = TwoDAnimationDocument(
            layers: [TwoDLayer(name: "Orphan", kind: .cutout, parentID: UUID())]
        )
        XCTAssertThrowsError(try orphan.validate())
    }
}
