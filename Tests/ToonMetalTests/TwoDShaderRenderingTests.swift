import CoreGraphics
import Foundation
import Metal
import XCTest
import ToonCore
@testable import ToonMetal

final class TwoDShaderRenderingTests: XCTestCase {

    private func sampleDocument() throws -> (TwoDAnimationDocument, UUID) {
        var document = TwoDAnimationDocument(
            name: "Shader Look", width: 160, height: 90, endFrame: 3,
            backgroundColor: Vec4(1, 1, 1, 1))
        let background = try XCTUnwrap(document.addLayer(name: "BG", kind: .drawing))
        let ink = try XCTUnwrap(document.addLayer(name: "Ink", kind: .drawing))
        let bgCel = TwoDCel(frame: 0, fills: [
            TwoDFill(
                points: [
                    TwoDPoint(0, 0), TwoDPoint(160, 0),
                    TwoDPoint(160, 90), TwoDPoint(0, 90),
                ],
                color: Vec4(0.12, 0.22, 0.46, 1)),
            TwoDFill(
                points: [
                    TwoDPoint(24, 18), TwoDPoint(112, 18),
                    TwoDPoint(112, 74), TwoDPoint(24, 74),
                ],
                color: Vec4(0.94, 0.72, 0.42, 1)),
        ])
        let inkCel = TwoDCel(
            frame: 0,
            strokes: [
                TwoDStroke(
                    points: [TwoDPoint(12, 12), TwoDPoint(148, 12), TwoDPoint(148, 78)],
                    color: Vec4(0.05, 0.04, 0.08, 1), width: 4),
            ],
            fills: [
                TwoDFill(
                    points: [
                        TwoDPoint(92, 42), TwoDPoint(146, 42),
                        TwoDPoint(146, 80), TwoDPoint(92, 80),
                    ],
                    color: Vec4(0.96, 0.95, 0.9, 1)),
            ])
        if let index = document.layers.firstIndex(where: { $0.id == background }) {
            document.layers[index].cels = [bgCel]
        }
        if let index = document.layers.firstIndex(where: { $0.id == ink }) {
            document.layers[index].cels = [inkCel]
        }
        try document.validate()
        return (document, ink)
    }

    private func render(_ document: TwoDAnimationDocument, frame: Int = 0) throws -> TwoDRGBABuffer {
        let cache = TwoDImageCache()
        let image = try XCTUnwrap(TwoDLookMedia.renderFrame(
            document: document, frame: frame, width: document.width,
            height: document.height, documentDirectory: nil,
            cache: cache, performance: .standard))
        return try XCTUnwrap(TwoDLookMedia.rgbaBuffer(from: image))
    }

    private func meanAbsoluteDifference(
        _ a: TwoDRGBABuffer, _ b: TwoDRGBABuffer
    ) -> Double {
        guard a.pixels.count == b.pixels.count, !a.pixels.isEmpty else { return 0 }
        var total = 0.0
        for index in a.pixels.indices {
            total += abs(Double(a.pixels[index]) - Double(b.pixels[index]))
        }
        return total / Double(a.pixels.count)
    }

    func testShaderKernelIsAvailable() throws {
        guard MTLCreateSystemDefaultDevice() != nil else {
            throw XCTSkip("Metal is not available")
        }
        XCTAssertTrue(TwoDShaderPipeline.isAvailable)
    }

    func testEveryShaderChangesTheRenderedFrame() throws {
        guard MTLCreateSystemDefaultDevice() != nil else {
            throw XCTSkip("Metal is not available")
        }
        var (baseDocument, _) = try sampleDocument()
        baseDocument.look = .none
        let base = try render(baseDocument)

        for kind in TwoDShaderKind.allCases {
            var document = baseDocument
            XCTAssertNotNil(document.addShader(kind))
            let entry = try XCTUnwrap(document.shaders.first)
            XCTAssertEqual(entry.kind, kind)
            XCTAssertEqual(entry.parameters, kind.defaultParameters)
            let shaded = try render(document)
            let diff = meanAbsoluteDifference(base, shaded)
            XCTAssertGreaterThan(
                diff, 0.15,
                "\(kind.rawValue) should visibly change the frame (mean diff \(diff))")
        }
    }

    func testDisabledShaderLeavesFrameIdenticalAndStackIsDeterministic() throws {
        guard MTLCreateSystemDefaultDevice() != nil else {
            throw XCTSkip("Metal is not available")
        }
        var (baseDocument, _) = try sampleDocument()
        baseDocument.look = .none
        let base = try render(baseDocument)

        var disabled = baseDocument
        XCTAssertNotNil(disabled.addShader(.outline, isEnabled: false))
        let disabledImage = try render(disabled)
        XCTAssertEqual(base.pixels, disabledImage.pixels)

        var stacked = baseDocument
        XCTAssertNotNil(stacked.addShader(.posterize))
        XCTAssertNotNil(stacked.addShader(.outline))
        XCTAssertNotNil(stacked.addShader(.halftone))
        let first = try render(stacked)
        let second = try render(stacked)
        XCTAssertEqual(first.pixels, second.pixels)
        XCTAssertGreaterThan(meanAbsoluteDifference(base, first), 0.2)
    }

    func testLayerScopedShaderChangesOnlyThatLayer() throws {
        guard MTLCreateSystemDefaultDevice() != nil else {
            throw XCTSkip("Metal is not available")
        }
        var (document, inkLayerID) = try sampleDocument()
        document.look = .none
        let base = try render(document)

        // Add a halftone shader only on the Ink layer.
        XCTAssertNotNil(document.addShader(.halftone, forLayer: inkLayerID))
        let shaded = try render(document)
        XCTAssertGreaterThan(meanAbsoluteDifference(base, shaded), 0.08)
        // The frame stack itself is still empty.
        XCTAssertTrue(document.shaders.isEmpty)
        XCTAssertEqual(document.shaderStack(forLayer: inkLayerID).count, 1)

        // A/B: removing the layer shader restores the base frame exactly.
        XCTAssertNotNil(document.setShaderStack([], forLayer: inkLayerID))
        let restored = try render(document)
        XCTAssertEqual(base.pixels, restored.pixels)
    }

    func testShaderParametersAffectOutput() throws {
        guard MTLCreateSystemDefaultDevice() != nil else {
            throw XCTSkip("Metal is not available")
        }
        let (baseDocument, inkLayerID) = try sampleDocument()

        var faint = baseDocument
        let faintID = try XCTUnwrap(faint.addShader(.outline, forLayer: inkLayerID))
        XCTAssertTrue(faint.updateShader(id: faintID, forLayer: inkLayerID) {
            $0.parameters.strength = 0.1
            $0.parameters.threshold = 0.9
        })
        let faintImage = try render(faint)

        var strong = baseDocument
        let strongID = try XCTUnwrap(strong.addShader(.outline, forLayer: inkLayerID))
        XCTAssertTrue(strong.updateShader(id: strongID, forLayer: inkLayerID) {
            $0.parameters.strength = 1
            $0.parameters.threshold = 0.05
            $0.parameters.color = Vec4(0.9, 0.1, 0.1, 1)
            $0.parameters.density = 0.8
        })
        let strongImage = try render(strong)
        XCTAssertGreaterThan(meanAbsoluteDifference(faintImage, strongImage), 0.1)
    }

    func testFrameStackAppliesWithFilmLookEnabled() throws {
        guard MTLCreateSystemDefaultDevice() != nil else {
            throw XCTSkip("Metal is not available")
        }
        var (document, _) = try sampleDocument()
        document.look = .glassLung
        let base = try render(document)
        let frameID = try XCTUnwrap(document.addShader(.bloom))
        XCTAssertTrue(document.updateShader(id: frameID, forLayer: nil) {
            $0.parameters.strength = 0.9
            $0.parameters.threshold = 0.4
            $0.parameters.density = 0.6
        })
        let shaded = try render(document, frame: 0)
        XCTAssertGreaterThan(meanAbsoluteDifference(base, shaded), 0.15)
        try document.validate()
    }
}
