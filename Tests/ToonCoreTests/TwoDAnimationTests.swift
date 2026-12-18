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

    func testCelAnimationTemplateStartsReadyForDrawing() throws {
        let document = TwoDAnimationDocument.celAnimationTemplate()
        XCTAssertNoThrow(try document.validate())
        XCTAssertEqual(document.layers.map(\.name), ["Background", "Character"])
        XCTAssertEqual(document.layers.map(\.kind), [.drawing, .drawing])
        for layer in document.layers {
            XCTAssertEqual(layer.cels.map(\.frame), [document.startFrame])
            XCTAssertEqual(layer.cels.first?.strokes, [])
            XCTAssertEqual(
                document.exposureLength(forLayer: layer.id, atFrame: document.startFrame),
                document.endFrame - document.startFrame + 1
            )
        }
    }

    func testAdjustExposureMovesFollowingCelsAndRespectsRange() throws {
        var document = TwoDAnimationDocument(endFrame: 12)
        let layerID = try XCTUnwrap(document.addLayer(name: "Character", kind: .drawing))
        let first = TwoDStroke(points: [TwoDPoint(1, 1)])
        let second = TwoDStroke(points: [TwoDPoint(2, 2)])
        let third = TwoDStroke(points: [TwoDPoint(3, 3)])
        XCTAssertTrue(document.setCel(TwoDCel(frame: 0, strokes: [first]), forLayer: layerID))
        XCTAssertTrue(document.setCel(TwoDCel(frame: 4, strokes: [second]), forLayer: layerID))
        XCTAssertTrue(document.setCel(TwoDCel(frame: 10, strokes: [third]), forLayer: layerID))
        XCTAssertEqual(document.exposureLength(forLayer: layerID, atFrame: 2), 4)

        XCTAssertTrue(document.adjustExposure(ofLayer: layerID, atFrame: 0, delta: 2))
        XCTAssertEqual(try XCTUnwrap(document.layers.first).cels.map(\.frame), [0, 6, 12])
        XCTAssertEqual(document.exposureLength(forLayer: layerID, atFrame: 0), 6)
        XCTAssertEqual(document.exposureLength(forLayer: layerID, atFrame: 12), 1)

        XCTAssertTrue(document.adjustExposure(ofLayer: layerID, atFrame: 0, delta: -1))
        XCTAssertEqual(try XCTUnwrap(document.layers.first).cels.map(\.frame), [0, 5, 11])
        XCTAssertEqual(try XCTUnwrap(document.layers.first).cels.map(\.strokes), [[first], [second], [third]])

        XCTAssertFalse(document.adjustExposure(ofLayer: layerID, atFrame: 0, delta: -5))
        XCTAssertFalse(document.adjustExposure(ofLayer: layerID, atFrame: 5, delta: 2))
        XCTAssertFalse(document.adjustExposure(ofLayer: layerID, atFrame: 0, delta: 0))
        XCTAssertEqual(try XCTUnwrap(document.layers.first).cels.map(\.frame), [0, 5, 11])
    }

    func testLastDrawingHoldAdjustsDocumentEnd() throws {
        var document = TwoDAnimationDocument(endFrame: 10)
        let layerID = try XCTUnwrap(document.addLayer(name: "Character", kind: .drawing))
        XCTAssertTrue(document.setCel(TwoDCel(frame: 0), forLayer: layerID))
        XCTAssertTrue(document.setCel(TwoDCel(frame: 4), forLayer: layerID))

        XCTAssertTrue(document.adjustExposure(ofLayer: layerID, atFrame: 4, delta: 2))
        XCTAssertEqual(document.endFrame, 12)
        XCTAssertEqual(document.exposureLength(forLayer: layerID, atFrame: 4), 9)

        XCTAssertTrue(document.adjustExposure(ofLayer: layerID, atFrame: 4, delta: -5))
        XCTAssertEqual(document.endFrame, 7)
        XCTAssertEqual(document.exposureLength(forLayer: layerID, atFrame: 4), 4)
        XCTAssertTrue(document.adjustExposure(ofLayer: layerID, atFrame: 4, delta: -3))
        XCTAssertEqual(document.endFrame, 4)
        XCTAssertEqual(document.exposureLength(forLayer: layerID, atFrame: 4), 1)
        XCTAssertFalse(document.adjustExposure(ofLayer: layerID, atFrame: 4, delta: -1))
        XCTAssertFalse(document.adjustExposure(ofLayer: layerID, atFrame: 0, delta: 3))
        XCTAssertEqual(document.endFrame, 4)
        XCTAssertNoThrow(try document.validate())
    }

    func testTimingUpdateIsAllOrNothing() throws {
        var document = TwoDAnimationDocument.celAnimationTemplate()
        XCTAssertTrue(document.setTiming(fps: 30, startFrame: 0, endFrame: 71))
        XCTAssertEqual(document.fps, 30)
        XCTAssertEqual(document.endFrame, 71)
        XCTAssertNoThrow(try document.validate())

        XCTAssertFalse(document.setTiming(fps: 0, startFrame: 0, endFrame: 71))
        XCTAssertFalse(document.setTiming(fps: 121, startFrame: 0, endFrame: 71))
        XCTAssertFalse(document.setTiming(fps: 24, startFrame: 1, endFrame: 71))
        XCTAssertFalse(document.setTiming(fps: 24, startFrame: 0, endFrame: -1))
        XCTAssertFalse(document.setTiming(fps: 24, startFrame: 2, endFrame: 1))
        XCTAssertFalse(document.setTiming(
            fps: 24,
            startFrame: 9_000_000_000_000_000_000,
            endFrame: 9_000_000_000_000_000_000
        ))
        XCTAssertEqual(document.fps, 30)
        XCTAssertEqual(document.startFrame, 0)
        XCTAssertEqual(document.endFrame, 71)

        let huge = TwoDAnimationDocument(
            startFrame: 9_000_000_000_000_000_000,
            endFrame: 9_000_000_000_000_000_000
        )
        XCTAssertThrowsError(try huge.validate())
    }

    func testLastDrawingHoldKeepsOtherLayersInRange() throws {
        var document = TwoDAnimationDocument(endFrame: 10)
        let firstID = try XCTUnwrap(document.addLayer(name: "A", kind: .drawing))
        let secondID = try XCTUnwrap(document.addLayer(name: "B", kind: .drawing))
        XCTAssertTrue(document.setCel(TwoDCel(frame: 0), forLayer: firstID))
        XCTAssertTrue(document.setCel(TwoDCel(frame: 4), forLayer: firstID))
        XCTAssertTrue(document.setCel(TwoDCel(frame: 8), forLayer: secondID))
        XCTAssertTrue(document.setTransformKey(.identity, forLayer: secondID, atFrame: 8))

        XCTAssertFalse(document.adjustExposure(ofLayer: firstID, atFrame: 4, delta: -3))
        XCTAssertEqual(document.endFrame, 10)
        XCTAssertTrue(document.adjustExposure(ofLayer: firstID, atFrame: 4, delta: -2))
        XCTAssertEqual(document.endFrame, 8)
        XCTAssertNoThrow(try document.validate())
        XCTAssertFalse(document.adjustExposure(ofLayer: firstID, atFrame: 4, delta: 2_000_000))
        XCTAssertLessThanOrEqual(document.endFrame, TwoDAnimationDocument.maximumFrame)
    }

    func testExposureEdgeCasesAndUnsortedCels() throws {
        var document = TwoDAnimationDocument(endFrame: 10)
        let layerID = try XCTUnwrap(document.addLayer(name: "Character", kind: .drawing))
        XCTAssertNil(document.exposureLength(forLayer: UUID(), atFrame: 0))
        XCTAssertNil(document.exposureLength(forLayer: layerID, atFrame: 0))
        document.layers[0].cels = [TwoDCel(frame: 3), TwoDCel(frame: 0)]
        XCTAssertTrue(document.adjustExposure(ofLayer: layerID, atFrame: 0, delta: 1))
        XCTAssertEqual(try XCTUnwrap(document.layers.first).cels.map(\.frame), [0, 4])
        XCTAssertNil(document.exposureLength(forLayer: layerID, atFrame: -1))
        XCTAssertTrue(document.removeCel(forLayer: layerID, atFrame: 0))
        XCTAssertTrue(document.removeCel(forLayer: layerID, atFrame: 4))
        XCTAssertNil(document.exposureLength(forLayer: layerID, atFrame: 0))
        XCTAssertFalse(document.removeCel(forLayer: layerID, atFrame: 0))
        XCTAssertFalse(document.adjustExposure(ofLayer: UUID(), atFrame: 0, delta: 1))
    }

    func testDuplicateAndRemoveCel() throws {
        var document = TwoDAnimationDocument(endFrame: 20)
        let layerID = try XCTUnwrap(document.addLayer(name: "Character", kind: .drawing))
        let first = TwoDStroke(points: [TwoDPoint(1, 1), TwoDPoint(2, 2)])
        let second = TwoDStroke(points: [TwoDPoint(4, 4)])
        XCTAssertTrue(document.setCel(TwoDCel(frame: 0, strokes: [first]), forLayer: layerID))
        XCTAssertTrue(document.setCel(TwoDCel(frame: 6, strokes: [second]), forLayer: layerID))

        XCTAssertTrue(document.duplicateCel(forLayer: layerID, fromFrame: 0, toFrame: 3))
        let layer = try XCTUnwrap(document.layers.first)
        XCTAssertEqual(layer.cels.map(\.frame), [0, 3, 6])
        XCTAssertEqual(layer.exposedCel(atFrame: 1)?.strokes, [first])
        XCTAssertEqual(layer.exposedCel(atFrame: 3)?.strokes, [first])
        XCTAssertEqual(layer.exposedCel(atFrame: 5)?.strokes, [first])
        XCTAssertEqual(layer.exposedCel(atFrame: 6)?.strokes, [second])
        XCTAssertEqual(document.exposureLength(forLayer: layerID, atFrame: 0), 3)

        XCTAssertFalse(document.duplicateCel(forLayer: layerID, fromFrame: 0, toFrame: 3))
        XCTAssertFalse(document.duplicateCel(forLayer: layerID, fromFrame: 9, toFrame: 10))
        XCTAssertFalse(document.duplicateCel(forLayer: layerID, fromFrame: 0, toFrame: 21))
        XCTAssertTrue(document.removeCel(forLayer: layerID, atFrame: 3))
        XCTAssertEqual(document.exposureLength(forLayer: layerID, atFrame: 1), 6)
        XCTAssertEqual(try XCTUnwrap(document.layers.first).exposedCel(atFrame: 1)?.strokes, [first])
        XCTAssertFalse(document.removeCel(forLayer: layerID, atFrame: 3))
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
