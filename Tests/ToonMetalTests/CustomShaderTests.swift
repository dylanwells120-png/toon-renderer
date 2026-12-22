#if canImport(Metal)
import CoreGraphics
import ImageIO
import XCTest
@testable import ToonCore
@testable import ToonMetal

final class CustomShaderTests: XCTestCase {
    private let width = 160, height = 90

    override func setUpWithError() throws {
        guard TwoDShaderPipeline.isAvailable else { throw XCTSkip("no Metal device") }
    }

    /// Sky-blue paper with a red ball, or the ball alone on nothing.
    private func art(paper: Bool = true) -> CGImage {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        if paper {
            context.setFillColor(CGColor(srgbRed: 0.6, green: 0.8, blue: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        context.setFillColor(CGColor(srgbRed: 0.8, green: 0.2, blue: 0.1, alpha: 1))
        context.fillEllipse(in: CGRect(x: 50, y: 15, width: 60, height: 60))
        return context.makeImage()!
    }

    private func pixels(_ image: CGImage) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: image.width * image.height * 4)
        out.withUnsafeMutableBytes { bytes in
            CGContext(
                data: bytes.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                .draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return out
    }

    private func run(_ entry: TwoDShaderEntry, on image: CGImage, frame: Int = 0) -> [UInt8] {
        pixels(TwoDShaderPipeline.applyShaderStack([entry], to: image, frame: frame))
    }

    private func custom(_ source: String, strength: Float = 1) -> TwoDShaderEntry {
        var entry = TwoDShaderEntry(kind: .custom, source: source)
        entry.parameters.strength = strength
        return entry
    }

    func testEveryTemplateCompilesAndChangesTheArt() throws {
        for template in TwoDShaderTemplate.all {
            XCTAssertNil(TwoDShaderPipeline.problem(in: template.source), template.id)
            let entry = template.makeEntry()
            XCTAssertTrue(entry.isValid)
            // Snow has nothing to settle on in a full picture.
            for paper in template.id == "kestrel_snow" ? [false] : [true, false] {
                let image = art(paper: paper)
                XCTAssertNotEqual(run(entry, on: image, frame: 12), pixels(image), "\(template.id) \(paper)")
            }
            XCTAssertNil(TwoDShaderPipeline.lastError)
            if let folder = ProcessInfo.processInfo.environment["TOON_SHADER_SHEET"] {
                try writeSheet(template, to: folder)
            }
        }
    }

    private func writeSheet(_ template: TwoDShaderTemplate, to folder: String) throws {
        for (paper, name) in [(true, "paper"), (false, "layer")] {
            let context = CGContext(
                data: nil, width: 640, height: 360, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.interpolationQuality = .high
            if paper {
                context.setFillColor(CGColor(srgbRed: 0.6, green: 0.8, blue: 1, alpha: 1))
                context.fill(CGRect(x: 0, y: 0, width: 640, height: 360))
            }
            context.setFillColor(CGColor(srgbRed: 0.85, green: 0.55, blue: 0.3, alpha: 1))
            context.fillEllipse(in: CGRect(x: 200, y: 60, width: 240, height: 240))
            context.fill(CGRect(x: 40, y: 60, width: 110, height: 200))
            let image = TwoDShaderPipeline.applyShaderStack([template.makeEntry()], to: context.makeImage()!, frame: 12)
            let url = URL(fileURLWithPath: folder).appendingPathComponent("\(template.id)_\(name).png")
            let file = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
            CGImageDestinationAddImage(file, image, nil)
            XCTAssertTrue(CGImageDestinationFinalize(file))
        }
    }

    func testShaderReceivesItsInputs() {
        let entry = custom("float4 shade(ShaderInput in, Canvas canvas) { return float4(in.uv, in.time, 1.0); }")
        let out = run(entry, on: art(), frame: 12)
        XCTAssertEqual(Int(out[0]), 1, accuracy: 1)                       // left
        XCTAssertEqual(Int(out[(width - 1) * 4]), 254, accuracy: 1)       // right
        XCTAssertEqual(Int(out[1]), 1, accuracy: 1)                       // top
        XCTAssertEqual(Int(out[(height - 1) * width * 4 + 1]), 254, accuracy: 1)
        XCTAssertEqual(Int(out[2]), 128, accuracy: 1)                     // frame 12 of 24 fps
    }

    func testStrengthBlendsAndUnchangedArtStaysTheSame() {
        let image = art()
        let keep = "float4 shade(ShaderInput in, Canvas canvas) { return in.color; }"
        XCTAssertEqual(run(custom(keep), on: image), pixels(image))
        let black = "float4 shade(ShaderInput in, Canvas canvas) { return float4(0, 0, 0, 1); }"
        XCTAssertEqual(run(custom(black, strength: 0), on: image), pixels(image))
        XCTAssertEqual(Int(run(custom(black, strength: 0.5), on: image)[2]), 128, accuracy: 2)
    }

    func testMistakesNameTheLineAndLeaveTheArtAlone() {
        let broken = "// first line\nfloat4 shade(ShaderInput in, Canvas canvas) {\n    return wobble;\n}"
        let problem = TwoDShaderPipeline.problem(in: broken)
        XCTAssertEqual(problem?.line, 3)
        XCTAssertTrue(problem?.message.contains("wobble") == true, "\(String(describing: problem))")
        let image = art()
        XCTAssertEqual(run(custom(broken), on: image), pixels(image))
        XCTAssertNotNil(TwoDShaderPipeline.lastError)
        for text in ["float x = 1.0;", "float4 shade(ShaderInput in, Canvas canvas) { return in.color;"] {
            XCTAssertNotNil(TwoDShaderPipeline.problem(in: text), text)
        }
        // A bad number does not spread.
        let nan = custom("float4 shade(ShaderInput in, Canvas canvas) { return float4(sqrt(-1.0 - in.uv.x)); }")
        XCTAssertEqual(run(nan, on: image)[3], 0)
        XCTAssertNil(TwoDShaderPipeline.lastError)
    }

    func testToolRefusesBrokenCode() throws {
        TwoDShaderPipeline.installChecker()
        defer { TwoDStudioSession.shaderChecker = nil }
        var session = TwoDStudioSession()
        _ = try session.execute(tool: "studio_2d_create", arguments: ["name": "S"])
        XCTAssertThrowsError(try session.execute(tool: "studio_2d_shader_add", arguments: [
            "kind": "custom", "source": "float4 shade(ShaderInput in, Canvas canvas) {\n return nope; }"])
        ) { XCTAssertTrue("\($0)".contains("line 2"), "\($0)") }
        XCTAssertEqual(session.document?.shaders.count, 0)
        _ = try session.execute(tool: "studio_2d_shader_add", arguments: [
            "kind": "custom", "name": "Mine",
            "source": "float4 shade(ShaderInput in, Canvas canvas) { return in.color.bgra; }"])
        XCTAssertEqual(session.document?.shaders.first?.name, "Mine")
    }
}
#endif
