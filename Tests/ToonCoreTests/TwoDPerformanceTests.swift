import Foundation
import XCTest
@testable import ToonCore

/// 0.14.0: pro-animation limits removed + performance engine.
final class TwoDPerformanceTests: XCTestCase {

    private func solidBuffer(
        width: Int, height: Int, rgba: (UInt8, UInt8, UInt8, UInt8)
    ) -> TwoDRGBABuffer {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for index in 0..<(width * height) {
            pixels[index * 4] = rgba.0
            pixels[index * 4 + 1] = rgba.1
            pixels[index * 4 + 2] = rgba.2
            pixels[index * 4 + 3] = rgba.3
        }
        return TwoDRGBABuffer(width: width, height: height, pixels: pixels)
    }

    // MARK: Parallel correctness = serial

    func testParallelMapOrderedAndIdentical() {
        let serial = (0..<500).map { $0 * $0 }
        let parallel = TwoDParallel.map(count: 500, threads: 8) { $0 * $0 }
        XCTAssertEqual(parallel, serial)
        XCTAssertEqual(TwoDParallel.map(count: 0, threads: 8) { $0 }, [])
    }

    func testParallelMapReleasesItsResults() {
        final class Token: Sendable {}
        final class WeakToken { weak var token: Token? }
        let results = (0..<100).map { _ in WeakToken() }
        do {
            let tokens = TwoDParallel.map(count: 100, threads: 8) { _ in Token() }
            for (result, token) in zip(results, tokens) { result.token = token }
            XCTAssertEqual(results.filter { $0.token != nil }.count, 100)
        }
        XCTAssertEqual(results.filter { $0.token != nil }.count, 0)
    }

    func testParallelBlendAndCleanupMatchSerial() {
        var a = solidBuffer(width: 64, height: 48, rgba: (200, 40, 30, 255))
        var b = solidBuffer(width: 64, height: 48, rgba: (20, 90, 220, 255))
        // Add variation so cleanup has work to do.
        for index in stride(from: 0, to: a.pixels.count, by: 16) {
            a.pixels[index] = UInt8(index % 251)
            b.pixels[index] = UInt8((index * 7) % 251)
        }
        XCTAssertEqual(
            a.blendedParallel(with: b, t: 0.35, threads: 8)?.pixels,
            a.blended(with: b, t: 0.35)?.pixels)
        XCTAssertEqual(
            a.paletteCleanedParallel(threads: 8)?.pixels,
            a.paletteCleaned()?.pixels)
    }

    func testFloodFillParallelMatchesSerialThreads() {
        // White field, black box outline; fill inside.
        var buffer = solidBuffer(width: 120, height: 90, rgba: (255, 255, 255, 255))
        for x in 20...100 {
            for y in [15, 75] {
                let i = (y * 120 + x) * 4
                buffer.pixels[i] = 0; buffer.pixels[i + 1] = 0; buffer.pixels[i + 2] = 0
            }
        }
        for y in 15...75 {
            for x in [20, 100] {
                let i = (y * 120 + x) * 4
                buffer.pixels[i] = 0; buffer.pixels[i + 1] = 0; buffer.pixels[i + 2] = 0
            }
        }
        let one = TwoDFloodFill.region(
            in: buffer, seedX: 60, seedY: 45, tolerance: 40, gapClose: 4, threads: 1)
        let many = TwoDFloodFill.region(
            in: buffer, seedX: 60, seedY: 45, tolerance: 40, gapClose: 4, threads: 8)
        XCTAssertEqual(one, many)
        XCTAssertEqual(one?[45 * 120 + 60], true)
        XCTAssertEqual(one?[5 * 120 + 5], false)
    }

    // MARK: Settings + cache

    func testPerformanceSettingsDefaultsAndSummary() {
        let settings = TwoDPerformanceSettings.standard
        XCTAssertEqual(settings.threads, 0)
        XCTAssertEqual(settings.cacheMegabytes, 4096)
        XCTAssertTrue(settings.isValid)
        XCTAssertEqual(settings.resolvedThreads(activeProcessorCount: 8), 8)
        XCTAssertEqual(
            TwoDPerformanceSettings(threads: 4).resolvedThreads(activeProcessorCount: 8), 4)
        XCTAssertEqual(
            TwoDPerformanceSettings(threads: 64).resolvedThreads(activeProcessorCount: 8), 64)
        let summary = settings.summary(
            activeProcessorCount: 8,
            physicalMemoryBytes: 16 * 1024 * 1024 * 1024)
        XCTAssertTrue(summary.contains("8 cores"), summary)
        XCTAssertTrue(summary.contains("16 GB RAM"), summary)
        XCTAssertTrue(summary.contains("4 GB cache"), summary)
    }

    func testByteLRUEvictsOldestAndSkipsOversize() {
        let cache = TwoDByteLRUCache<String, Int>(budgetBytes: 100)
        cache.set(1, forKey: "a", byteSize: 40)
        cache.set(2, forKey: "b", byteSize: 40)
        XCTAssertEqual(cache.value(forKey: "a"), 1) // a now most-recent
        cache.set(3, forKey: "c", byteSize: 40)      // evicts b
        XCTAssertNil(cache.value(forKey: "b"))
        XCTAssertEqual(cache.value(forKey: "a"), 1)
        XCTAssertEqual(cache.value(forKey: "c"), 3)
        XCTAssertLessThanOrEqual(cache.currentBytes, 100)
        cache.set(9, forKey: "huge", byteSize: 10_000)
        XCTAssertNil(cache.value(forKey: "huge"))
        XCTAssertGreaterThan(cache.hits, 0)
        XCTAssertGreaterThan(cache.misses, 0)
        XCTAssertGreaterThan(cache.evictions, 0)
    }

    func testDabCacheStamp() {
        let stamp = TwoDDabCache.stamp(
            kind: .paint, radius: 20, hardness: 0.55, alpha: 0.85,
            color: Vec4(1, 0, 0, 1), seed: 7)
        XCTAssertTrue(stamp.isValid)
        XCTAssertGreaterThan(stamp.width, 30)
        let center = stamp.pixel(x: stamp.width / 2, y: stamp.height / 2)
        XCTAssertGreaterThan(center?.3 ?? 0, 150)
        let corner = stamp.pixel(x: 0, y: 0)
        XCTAssertEqual(corner?.3, 0)
    }

    // MARK: Raster sculpt warp

    func testWarpIdentityAndShift() {
        // Left half red, right half blue.
        var source = solidBuffer(width: 40, height: 20, rgba: (255, 0, 0, 255))
        for y in 0..<20 {
            for x in 20..<40 {
                let i = (y * 40 + x) * 4
                source.pixels[i] = 0; source.pixels[i + 2] = 255
            }
        }
        let identity = TwoDRasterWarp()
        XCTAssertTrue(identity.isIdentity)
        let same = identity.warped(
            source, width: 40, height: 20,
            imageSize: TwoDPoint(40, 20), threads: 4)
        XCTAssertEqual(same.pixels, source.pixels)

        var warp = TwoDRasterWarp()
        let moved = warp.sculpt(
            center: TwoDPoint(20, 10), delta: TwoDPoint(10, 0),
            radius: 30, strength: 1, mode: .push,
            imagePosition: .zero, imageSize: TwoDPoint(40, 20))
        XCTAssertGreaterThan(moved, 0)
        XCTAssertFalse(warp.isIdentity)
        let warped = warp.warped(
            source, width: 40, height: 20,
            imageSize: TwoDPoint(40, 20), threads: 4)
        // The red/blue boundary moved right: a pixel that was blue
        // just right of center is now red-ish.
        let boundary = warped.pixel(x: 24, y: 10)
        XCTAssertGreaterThan(boundary?.0 ?? 0, boundary?.2 ?? 255)
    }

    func testWarpSmoothAndPinchAndDocumentSculpt() throws {
        var document = TwoDAnimationDocument.celAnimationTemplate()
        let layerID = try XCTUnwrap(document.layers.last?.id)
        var cel = TwoDCel(frame: document.startFrame)
        cel.images = [TwoDRasterImage(
            filePath: "cels/kai.jpg", position: .zero,
            size: TwoDPoint(1920, 1080))]
        document.layers[document.layers.count - 1].cels = [cel]
        let moved = document.sculpt(
            onLayer: layerID, atFrame: document.startFrame,
            center: TwoDPoint(960, 540), delta: TwoDPoint(60, 0),
            radius: 300, strength: 1, mode: .push)
        XCTAssertGreaterThan(moved ?? 0, 0)
        let warp = try XCTUnwrap(
            document.layers.last?.cels.first?.images.first?.warp)
        XCTAssertTrue(warp.isValid)
        // Smooth reduces displacement variance; pinch pulls inward.
        var smoothed = warp
        _ = smoothed.sculpt(
            center: TwoDPoint(960, 540), delta: .zero,
            radius: 600, strength: 1, mode: .smooth,
            imagePosition: .zero, imageSize: TwoDPoint(1920, 1080))
        XCTAssertNotEqual(smoothed.displacements, warp.displacements)
        var pinched = TwoDRasterWarp()
        _ = pinched.sculpt(
            center: TwoDPoint(960, 540), delta: .zero,
            radius: 600, strength: 1, mode: .pinch,
            imagePosition: .zero, imageSize: TwoDPoint(1920, 1080))
        XCTAssertFalse(pinched.isIdentity)
        // Warp survives Codable; old files without warp still decode.
        let data = try JSONEncoder().encode(document)
        let decoded = try JSONDecoder().decode(
            TwoDAnimationDocument.self, from: data)
        XCTAssertEqual(decoded, document)
        let legacy = #"{"id":"\#(UUID().uuidString)","filePath":"a.jpg","position":{"x":0,"y":0},"size":{"x":100,"y":100},"opacity":1}"#
        let image = try JSONDecoder().decode(
            TwoDRasterImage.self, from: Data(legacy.utf8))
        XCTAssertNil(image.warp)
    }

    // MARK: Smudge patch merging

    func testPatchAutoMergeBoundsFileGrowth() throws {
        var document = TwoDAnimationDocument.celAnimationTemplate()
        let layerID = try XCTUnwrap(document.layers.last?.id)
        func patch(_ offset: Float) -> TwoDRasterPatch {
            TwoDRasterPatch(
                x: 100 + offset, y: 100, scale: 1,
                width: 30, height: 30,
                pixels: Data(repeating: 200, count: 30 * 30 * 4))
        }
        for index in 0..<12 {
            XCTAssertTrue(document.addPatch(
                patch(Float(index * 5)), onLayer: layerID,
                atFrame: document.startFrame))
        }
        let cel = try XCTUnwrap(document.resolvedCel(
            forLayer: layerID, atFrame: document.startFrame))
        // Auto-merge keeps the stack at the threshold, never 12.
        XCTAssertLessThan(cel.patches.count, 12)
        XCTAssertLessThanOrEqual(
            cel.patches.count, TwoDAnimationDocument.patchMergeThreshold)
        let mergedCount = document.mergePatches(
            onLayer: layerID, atFrame: document.startFrame)
        if cel.patches.count > 1 {
            XCTAssertEqual(mergedCount, cel.patches.count)
        }
        let after = try XCTUnwrap(document.resolvedCel(
            forLayer: layerID, atFrame: document.startFrame))
        XCTAssertEqual(after.patches.count, 1)
        // Merged patch is cropped and valid.
        XCTAssertTrue(after.patches[0].isValid)
        XCTAssertLessThanOrEqual(after.patches[0].width, 30 + 55)
    }

    func testMergedPatchCompositesInOrder() {
        let red = TwoDRasterPatch(
            x: 0, y: 0, scale: 1, width: 4, height: 4,
            pixels: Data((0..<16).flatMap { _ in [UInt8(255), 0, 0, 255] }))
        let blueHalf = TwoDRasterPatch(
            x: 2, y: 0, scale: 1, width: 4, height: 4,
            pixels: Data((0..<16).flatMap { _ in [UInt8(0), 0, 255, 128] }))
        let merged = TwoDRasterPatch.merged([red, blueHalf])
        XCTAssertEqual(merged?.width, 6)
        let left = merged?.buffer.pixel(x: 0, y: 0)
        XCTAssertEqual(left?.0, 255)
        let overlap = merged?.buffer.pixel(x: 3, y: 0)
        XCTAssertGreaterThan(overlap?.2 ?? 0, 100) // blue over red
        XCTAssertGreaterThan(overlap?.0 ?? 0, 100)
    }

    // MARK: Halation + shadow wipe

    func testHalationBloomsOnlyBrightAreas() {
        var scene = solidBuffer(width: 80, height: 60, rgba: (10, 10, 14, 255))
        for y in 25..<35 {
            for x in 35..<45 {
                let i = (y * 80 + x) * 4
                scene.pixels[i] = 255; scene.pixels[i + 1] = 240
                scene.pixels[i + 2] = 200
            }
        }
        let glow = TwoDHalation.glowLayer(
            from: scene, amount: 1, tint: Vec4(1, 0.9, 0.7, 1),
            radius: 6, threads: 4)
        XCTAssertNotNil(glow)
        let center = glow?.pixel(x: 40, y: 30)
        XCTAssertGreaterThan(center?.0 ?? 0, 60)
        // Halo spreads beyond the bright block.
        let halo = glow?.pixel(x: 52, y: 30)
        XCTAssertGreaterThan(halo?.0 ?? 0, 0)
        // Far corner stays dark.
        let corner = glow?.pixel(x: 2, y: 2)
        XCTAssertLessThan(corner?.0 ?? 255, 8)
        // Amount 0 = no glow layer.
        XCTAssertNil(TwoDHalation.glowLayer(
            from: scene, amount: 0, tint: Vec4(1, 1, 1, 1), threads: 2))
        // Glow FX produces no fake primitives anymore.
        let primitives = TwoDFXGenerator.primitives(
            settings: TwoDFXSettings(kind: .glow, amount: 0.8),
            frame: 10, stageWidth: 1920, stageHeight: 1080)
        XCTAssertTrue(primitives.isEmpty)
    }

    func testShadowWipeCycleAndPositionKeys() throws {
        // Custom cycle: frame 0 and frame 48 of a 48-frame cycle match.
        let cycling = TwoDFXSettings(
            kind: .shadowWipe, amount: 0.8, speed: 1, cycleFrames: 48)
        let a = TwoDFXGenerator.primitives(
            settings: cycling, frame: 0, stageWidth: 1920, stageHeight: 1080)
        let b = TwoDFXGenerator.primitives(
            settings: cycling, frame: 48, stageWidth: 1920, stageHeight: 1080)
        XCTAssertEqual(a, b)
        let mid = TwoDFXGenerator.primitives(
            settings: cycling, frame: 24, stageWidth: 1920, stageHeight: 1080)
        XCTAssertNotEqual(a, mid)
        // Position keys drive the edge directly, no cycle.
        var keyed = TwoDFXSettings(kind: .shadowWipe, amount: 0.8)
        keyed.positionKeyframes = [
            TwoDFXAmountKeyframe(frame: 0, amount: 0, interpolation: .linear),
            TwoDFXAmountKeyframe(frame: 24, amount: 1, interpolation: .linear),
        ]
        XCTAssertEqual(keyed.position(atFrame: 12) ?? -1, 0.5, accuracy: 0.001)
        XCTAssertEqual(keyed.position(atFrame: 500) ?? -1, 1, accuracy: 0.001)
        let atStart = TwoDFXGenerator.primitives(
            settings: keyed, frame: 0, stageWidth: 1920, stageHeight: 1080)
        let atEnd = TwoDFXGenerator.primitives(
            settings: keyed, frame: 24, stageWidth: 1920, stageHeight: 1080)
        let held = TwoDFXGenerator.primitives(
            settings: keyed, frame: 500, stageWidth: 1920, stageHeight: 1080)
        XCTAssertNotEqual(atStart, atEnd)
        XCTAssertEqual(atEnd, held)
        // Back-compat: pre-0.14.0 FX JSON has no cycle/position keys.
        let legacy = """
        {"kind":"shadow_wipe","amount":0.8,"speed":1,
         "color":{"x":0,"y":0,"z":0,"w":1},"seed":7,"amountKeyframes":[]}
        """
        let decoded = try JSONDecoder().decode(
            TwoDFXSettings.self, from: Data(legacy.utf8))
        XCTAssertEqual(decoded.cycleFrames, 192)
        XCTAssertTrue(decoded.positionKeyframes.isEmpty)
    }

    // MARK: Headless flood fill on raster cels

    func testSessionFloodFillUsesDecodedRaster() throws {
        var document = TwoDAnimationDocument.celAnimationTemplate()
        document.width = 200
        document.height = 120
        document.endFrame = document.startFrame + 23
        let layerIndex = document.layers.count - 1
        let imageID = UUID()
        var cel = TwoDCel(frame: document.startFrame)
        cel.images = [TwoDRasterImage(
            id: imageID, filePath: "cel.jpg", position: .zero,
            size: TwoDPoint(200, 120))]
        document.layers[layerIndex].cels = [cel]
        // Decoded cel: white with a black box outline.
        var buffer = solidBuffer(width: 200, height: 120, rgba: (255, 255, 255, 255))
        for x in 40...160 {
            for y in [25, 95] {
                let i = (y * 200 + x) * 4
                buffer.pixels[i] = 0; buffer.pixels[i + 1] = 0; buffer.pixels[i + 2] = 0
                buffer.pixels[i + 3] = 255
            }
        }
        for y in 25...95 {
            for x in [40, 160] {
                let i = (y * 200 + x) * 4
                buffer.pixels[i] = 0; buffer.pixels[i + 1] = 0; buffer.pixels[i + 2] = 0
                buffer.pixels[i + 3] = 255
            }
        }
        var session = TwoDStudioSession()
        // Open via build path: use execute create then swap document by
        // saving/loading through a temp file.
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("flood-raster-\(UUID().uuidString).toon2d")
        try JSONEncoder().encode(document).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        _ = try session.execute(
            tool: "studio_2d_open", arguments: ["path": url.path])
        session.rasterImageBuffers = [imageID: buffer]
        let layerName = document.layers[layerIndex].name
        let result = try session.execute(
            tool: "studio_2d_flood_fill",
            arguments: [
                "layer": layerName,
                "frame": document.startFrame,
                "point": [100, 60],
                "color": "#e8a33d",
            ]) as? [String: Any]
        let filled = result?["filled_pixels"] as? Int ?? 0
        // Full-res fill of the box interior (~120x70), not half-res.
        XCTAssertGreaterThan(filled, 6000)
        XCTAssertLessThan(filled, 200 * 120)
    }

    // MARK: Benchmark (informational; correctness asserted)

    func testBenchmarkParallelPixelOps() {
        let width = 1920, height = 1080
        var buffer = solidBuffer(
            width: width, height: height, rgba: (240, 235, 220, 255))
        for x in 200...1700 {
            for y in [150, 930] {
                let i = (y * width + x) * 4
                buffer.pixels[i] = 0; buffer.pixels[i + 1] = 0; buffer.pixels[i + 2] = 0
            }
        }
        for y in 150...930 {
            for x in [200, 1700] {
                let i = (y * width + x) * 4
                buffer.pixels[i] = 0; buffer.pixels[i + 1] = 0; buffer.pixels[i + 2] = 0
            }
        }
        let cores = ProcessInfo.processInfo.activeProcessorCount
        func time(_ label: String, _ body: () -> Void) -> Double {
            let start = Date()
            body()
            let elapsed = Date().timeIntervalSince(start)
            print("[bench] \(label): \(String(format: "%.3f", elapsed))s on \(cores) cores")
            return elapsed
        }
        var serialRegion: [Bool]?
        var parallelRegion: [Bool]?
        _ = time("flood 1920x1080 threads=1") {
            serialRegion = TwoDFloodFill.region(
                in: buffer, seedX: 960, seedY: 540,
                tolerance: 40, gapClose: 4, threads: 1)
        }
        _ = time("flood 1920x1080 threads=\(cores)") {
            parallelRegion = TwoDFloodFill.region(
                in: buffer, seedX: 960, seedY: 540,
                tolerance: 40, gapClose: 4, threads: cores)
        }
        XCTAssertEqual(serialRegion, parallelRegion)
        _ = time("halation 1920x1080 threads=\(cores)") {
            _ = TwoDHalation.glowLayer(
                from: buffer, amount: 0.8, tint: Vec4(1, 0.9, 0.7, 1),
                radius: 15, threads: cores)
        }
        var warp = TwoDRasterWarp()
        _ = warp.sculpt(
            center: TwoDPoint(960, 540), delta: TwoDPoint(80, 0),
            radius: 400, strength: 1, mode: .push,
            imagePosition: .zero, imageSize: TwoDPoint(1920, 1080))
        _ = time("warp 1920x1080 threads=\(cores)") {
            _ = warp.warped(
                buffer, width: width, height: height,
                imageSize: TwoDPoint(1920, 1080), threads: cores)
        }
    }

    func testShadowWipeFullyClearsStageAtPhaseOne() {
        var settings = TwoDFXSettings(kind: .shadowWipe, amount: 0.85)
        settings.positionKeyframes = [
            TwoDFXAmountKeyframe(frame: 0, amount: 0, interpolation: .linear),
            TwoDFXAmountKeyframe(frame: 10, amount: 1, interpolation: .linear),
        ]
        let width: Float = 1920, height: Float = 1080
        func maxX(_ frame: Int) -> Float {
            let primitives = TwoDFXGenerator.primitives(
                settings: settings, frame: frame,
                stageWidth: Int(width), stageHeight: Int(height))
            guard case .polygon(let points)? = primitives.first?.shape else {
                return -.greatestFiniteMagnitude
            }
            return points.map(\.x).max() ?? -.greatestFiniteMagnitude
        }
        // Phase 0: shadow is fully off the left edge.
        XCTAssertLessThanOrEqual(maxX(0), 0)
        // Phase 1: shadow has swept fully past the right edge.
        XCTAssertGreaterThanOrEqual(maxX(10), width)
    }

    func testGlowLayerIsTransparentWhereDark() {
        var scene = solidBuffer(width: 40, height: 30, rgba: (8, 8, 10, 255))
        for y in 12..<18 {
            for x in 16..<24 {
                let i = (y * 40 + x) * 4
                scene.pixels[i] = 255; scene.pixels[i + 1] = 240
                scene.pixels[i + 2] = 200
            }
        }
        let glow = TwoDHalation.glowLayer(
            from: scene, amount: 1, tint: Vec4(1, 1, 1, 1),
            radius: 4, threads: 2)
        let corner = glow?.pixel(x: 0, y: 0)
        XCTAssertEqual(corner?.3 ?? 255, 0)
        let center = glow?.pixel(x: 20, y: 15)
        XCTAssertGreaterThan(center?.3 ?? 0, 60)
    }
}
