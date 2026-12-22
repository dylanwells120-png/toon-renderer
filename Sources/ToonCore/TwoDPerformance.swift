import Foundation

// MARK: - Performance engine (0.14.0)
//
// Dylan's Mac has 8 cores and 16 GB of RAM, so the studio should use
// them: parallel frame rendering for export/assemble, tile-parallel
// pixel work (flood fill, smudge, cleanup, blend, warp, halation), a
// generous LRU image/frame cache, background pre-render around the
// playhead, and a dab cache so long strokes redraw instantly.
// Everything here is deterministic: parallel output is byte-identical
// to serial output (unit-tested), only faster.

/// User-tunable performance settings. `threads == 0` means "use every
/// core". Defaults are sized for an 8-core / 16 GB Mac: all cores, a
/// 4 GB cache budget, and a day of frames pre-rendered around the
/// playhead (24 frames = 1 s at 24 fps each way is 48; we store the
/// total window).
public struct TwoDPerformanceSettings: Codable, Equatable, Sendable {
    public var threads: Int
    public var cacheMegabytes: Int
    public var preRenderFrames: Int

    public init(threads: Int = 0, cacheMegabytes: Int = 4096, preRenderFrames: Int = 48) {
        self.threads = threads
        self.cacheMegabytes = cacheMegabytes
        self.preRenderFrames = preRenderFrames
    }

    public static let standard = TwoDPerformanceSettings()

    public var isValid: Bool {
        (0...256).contains(threads)
            && (64...65_536).contains(cacheMegabytes)
            && (0...10_000).contains(preRenderFrames)
    }

    /// Worker count actually used. Auto = every core the OS reports.
    public func resolvedThreads(
        activeProcessorCount: Int = ProcessInfo.processInfo.activeProcessorCount
    ) -> Int {
        let cores = max(activeProcessorCount, 1)
        return threads > 0 ? min(threads, 256) : cores
    }

    public var cacheBytes: Int { max(cacheMegabytes, 1) * 1024 * 1024 }

    public func summary(
        activeProcessorCount: Int = ProcessInfo.processInfo.activeProcessorCount,
        physicalMemoryBytes: UInt64 = ProcessInfo.processInfo.physicalMemory
    ) -> String {
        let cores = max(activeProcessorCount, 1)
        let ramGB = Double(physicalMemoryBytes) / 1_073_741_824
        return "\(cores) cores · \(String(format: "%.0f", ramGB)) GB RAM · "
            + "\(resolvedThreads(activeProcessorCount: cores)) render threads · "
            + "\(cacheMegabytes / 1024) GB cache"
    }
}

/// Deterministic parallel helpers. Work is split into chunks run with
/// `concurrentPerform`; results land in index order, so output matches
/// the serial version exactly.
public enum TwoDParallel {
    /// Ordered parallel map over `0..<count`.
    public static func map<T: Sendable>(
        count: Int,
        threads: Int = TwoDPerformanceSettings.standard.resolvedThreads(),
        _ transform: @Sendable (Int) -> T
    ) -> [T] {
        guard count > 0 else { return [] }
        let workers = max(1, min(threads, count))
        if workers == 1 { return (0..<count).map(transform) }
        // Each index is written by exactly one chunk, so filling a
        // preallocated buffer concurrently is safe and ordered.
        let buffer = UnsafeMutableBufferPointer<T>.allocate(capacity: count)
        // The returned array holds its own references, so release the
        // buffer's too. Deallocating alone leaks every result.
        defer {
            buffer.deinitialize()
            buffer.deallocate()
        }
        let chunks = min(count, workers * 4)
        DispatchQueue.concurrentPerform(iterations: chunks) { chunk in
            let start = count * chunk / chunks
            let end = count * (chunk + 1) / chunks
            for index in start..<end {
                buffer.initializeElement(at: index, to: transform(index))
            }
        }
        return Array(UnsafeBufferPointer(buffer))
    }

    /// Parallel loop over image rows (tile-parallel pixel work). The
    /// body receives a row index; rows are independent by construction
    /// in every caller (each writes only its own row).
    public static func forEachRow(
        height: Int,
        threads: Int = TwoDPerformanceSettings.standard.resolvedThreads(),
        _ body: @Sendable (Int) -> Void
    ) {
        guard height > 0 else { return }
        let workers = max(1, min(threads, height))
        if workers == 1 {
            for row in 0..<height { body(row) }
            return
        }
        let chunks = min(height, workers * 8)
        DispatchQueue.concurrentPerform(iterations: chunks) { chunk in
            let start = height * chunk / chunks
            let end = height * (chunk + 1) / chunks
            for row in start..<end { body(row) }
        }
    }
}

/// Thread-safe LRU cache with a byte budget. Used for decoded cel
/// images, warped bitmaps, dab stamps and pre-rendered playback
/// frames. Evicts least-recently-used entries until the new entry
/// fits; an entry larger than the whole budget is not stored.
public final class TwoDByteLRUCache<Key: Hashable, Value>: @unchecked Sendable {
    public let budgetBytes: Int
    private let lock = NSLock()
    private var values: [Key: Value] = [:]
    private var sizes: [Key: Int] = [:]
    private var order: [Key] = [] // oldest first
    public private(set) var currentBytes = 0
    public private(set) var hits = 0
    public private(set) var misses = 0
    public private(set) var evictions = 0

    public init(budgetBytes: Int) {
        self.budgetBytes = max(budgetBytes, 1)
    }

    public var count: Int {
        lock.lock(); defer { lock.unlock() }
        return values.count
    }

    public func value(forKey key: Key) -> Value? {
        lock.lock(); defer { lock.unlock() }
        guard let value = values[key] else {
            misses += 1
            return nil
        }
        hits += 1
        touch(key)
        return value
    }

    public func set(_ value: Value, forKey key: Key, byteSize: Int) {
        lock.lock(); defer { lock.unlock() }
        let size = max(byteSize, 1)
        if let old = sizes[key] {
            currentBytes -= old
            values[key] = nil
            sizes[key] = nil
            order.removeAll { $0 == key }
        }
        guard size <= budgetBytes else { return }
        while currentBytes + size > budgetBytes, let victim = order.first {
            order.removeFirst()
            currentBytes -= sizes[victim] ?? 0
            values[victim] = nil
            sizes[victim] = nil
            evictions += 1
        }
        values[key] = value
        sizes[key] = size
        currentBytes += size
        order.append(key)
    }

    public func removeAll() {
        lock.lock(); defer { lock.unlock() }
        values.removeAll()
        sizes.removeAll()
        order.removeAll()
        currentBytes = 0
    }

    private func touch(_ key: Key) {
        order.removeAll { $0 == key }
        order.append(key)
    }
}

// MARK: Dab cache

/// Cache key for a stamped brush dab bitmap: everything that changes
/// the stamp. Long strokes re-stamp the same dab thousands of times;
/// caching the bitmap makes redraws and exports stamp, not recompute.
public struct TwoDDabCacheKey: Hashable, Sendable {
    public var kind: TwoDBrushKind
    public var radiusTenths: Int
    public var hardnessPercent: Int
    public var alphaPercent: Int
    public var red: UInt8
    public var green: UInt8
    public var blue: UInt8
    public var colorAlpha: UInt8
    public var seed: UInt32

    public init(
        kind: TwoDBrushKind, radius: Float, hardness: Float, alpha: Float,
        color: Vec4, seed: UInt32 = 0
    ) {
        self.kind = kind
        radiusTenths = Int((radius * 10).rounded())
        hardnessPercent = Int((hardness * 100).rounded())
        alphaPercent = Int((alpha * 100).rounded())
        red = UInt8(min(max(color.x * 255, 0), 255))
        green = UInt8(min(max(color.y * 255, 0), 255))
        blue = UInt8(min(max(color.z * 255, 0), 255))
        colorAlpha = UInt8(min(max(color.w * 255, 0), 255))
        self.seed = seed
    }
}

public enum TwoDDabCache {
    /// Shared stamp cache (256 MB of the cache budget is plenty for
    /// dabs; the rest goes to images/frames).
    public static let shared = TwoDByteLRUCache<TwoDDabCacheKey, TwoDRGBABuffer>(
        budgetBytes: 256 * 1024 * 1024)

    /// A premultiplied RGBA stamp for one dab, diameter = 2*radius+1.
    /// Grease dabs get deterministic grain from the seed.
    public static func stamp(
        kind: TwoDBrushKind, radius: Float, hardness: Float, alpha: Float,
        color: Vec4, seed: UInt32 = 0
    ) -> TwoDRGBABuffer {
        let key = TwoDDabCacheKey(
            kind: kind, radius: radius, hardness: hardness,
            alpha: alpha, color: color, seed: seed)
        if let cached = shared.value(forKey: key) { return cached }
        let r = max(radius, 0.5)
        let diameter = Int((r * 2).rounded()) + 1
        var pixels = [UInt8](repeating: 0, count: diameter * diameter * 4)
        let center = Float(diameter - 1) / 2
        for y in 0..<diameter {
            for x in 0..<diameter {
                let distance = hypot(Float(x) - center, Float(y) - center)
                guard distance <= r else { continue }
                var falloff: Float
                if hardness > 0.85 {
                    falloff = 1
                } else {
                    let t = min(max(1 - distance / r, 0), 1)
                    falloff = min(1, t / max(1 - hardness, 0.05))
                }
                if kind == .greasePencil {
                    let grain = TwoDBrushEngine.hash01(
                        seed: seed, index: y * diameter + x, salt: 41)
                    falloff *= 0.55 + grain * 0.45
                }
                let a = min(max(alpha * color.w * falloff, 0), 1)
                let i = (y * diameter + x) * 4
                pixels[i] = UInt8(min(max(color.x * 255 * a, 0), 255))
                pixels[i + 1] = UInt8(min(max(color.y * 255 * a, 0), 255))
                pixels[i + 2] = UInt8(min(max(color.z * 255 * a, 0), 255))
                pixels[i + 3] = UInt8(min(max(255 * a, 0), 255))
            }
        }
        let buffer = TwoDRGBABuffer(width: diameter, height: diameter, pixels: pixels)
        shared.set(buffer, forKey: key, byteSize: pixels.count)
        return buffer
    }
}

// MARK: Parallel pixel ops on buffers

extension TwoDRGBABuffer {
    /// Tile-parallel blend (identical output to `blended`).
    public func blendedParallel(
        with other: TwoDRGBABuffer, t: Double, threads: Int
    ) -> TwoDRGBABuffer? {
        guard isValid, other.isValid,
              width == other.width, height == other.height else { return nil }
        let clamped = min(1, max(0, t))
        let rows: [[UInt8]] = TwoDParallel.map(count: height, threads: threads) { y in
            var row = [UInt8](repeating: 0, count: width * 4)
            let base = y * width * 4
            for i in 0..<(width * 4) {
                let a = Double(pixels[base + i])
                let b = Double(other.pixels[base + i])
                row[i] = UInt8((a + (b - a) * clamped).rounded())
            }
            return row
        }
        return TwoDRGBABuffer(
            width: width, height: height, pixels: rows.flatMap { $0 })
    }

    /// Tile-parallel palette cleanup (identical output to
    /// `paletteCleaned`).
    public func paletteCleanedParallel(
        palette: [TwoDPaletteColor] = GlassLungPalette.colors,
        strength: Double = 0.85,
        contrast: Double = 1.08,
        lineDarken: Double = 0.82,
        threads: Int
    ) -> TwoDRGBABuffer? {
        guard isValid, !palette.isEmpty else { return nil }
        let swatches: [(r: Double, g: Double, b: Double)] = palette.map {
            let v = $0.vec4
            return (Double(v.x) * 255, Double(v.y) * 255, Double(v.z) * 255)
        }
        let pull = min(1, max(0, strength))
        let rows: [[UInt8]] = TwoDParallel.map(count: height, threads: threads) { y in
            var row = Array(pixels[(y * width * 4)..<((y + 1) * width * 4)])
            for x in 0..<width {
                let i = x * 4
                guard row[i + 3] > 0 else { continue }
                var r = Double(row[i]), g = Double(row[i + 1]), b = Double(row[i + 2])
                r = (r - 128) * contrast + 128
                g = (g - 128) * contrast + 128
                b = (b - 128) * contrast + 128
                let luminance = 0.299 * r + 0.587 * g + 0.114 * b
                if luminance < 90 {
                    r *= lineDarken; g *= lineDarken; b *= lineDarken
                }
                var best = swatches[0]
                var bestDistance = Double.greatestFiniteMagnitude
                for swatch in swatches {
                    let dr = (r - swatch.r) * 0.30
                    let dg = (g - swatch.g) * 0.59
                    let db = (b - swatch.b) * 0.11
                    let distance = dr * dr + dg * dg + db * db
                    if distance < bestDistance {
                        bestDistance = distance
                        best = swatch
                    }
                }
                r += (best.r - r) * pull
                g += (best.g - g) * pull
                b += (best.b - b) * pull
                row[i] = UInt8(min(255, max(0, r.rounded())))
                row[i + 1] = UInt8(min(255, max(0, g.rounded())))
                row[i + 2] = UInt8(min(255, max(0, b.rounded())))
            }
            return row
        }
        return TwoDRGBABuffer(
            width: width, height: height, pixels: rows.flatMap { $0 })
    }

    /// Bilinear sample at fractional pixel coordinates (clamped edge).
    public func sampleBilinear(x: Float, y: Float) -> (Float, Float, Float, Float) {
        let cx = min(max(x, 0), Float(width - 1))
        let cy = min(max(y, 0), Float(height - 1))
        let x0 = Int(cx), y0 = Int(cy)
        let x1 = min(x0 + 1, width - 1), y1 = min(y0 + 1, height - 1)
        let tx = cx - Float(x0), ty = cy - Float(y0)
        func channel(_ px: Int, _ py: Int, _ c: Int) -> Float {
            Float(pixels[(py * width + px) * 4 + c])
        }
        var result: [Float] = []
        for c in 0..<4 {
            let top = channel(x0, y0, c) + (channel(x1, y0, c) - channel(x0, y0, c)) * tx
            let bottom = channel(x0, y1, c) + (channel(x1, y1, c) - channel(x0, y1, c)) * tx
            result.append(top + (bottom - top) * ty)
        }
        return (result[0], result[1], result[2], result[3])
    }

    /// Resized copy (bilinear), tile-parallel. Identity size returns self.
    public func resized(width newWidth: Int, height newHeight: Int, threads: Int) -> TwoDRGBABuffer {
        guard isValid, newWidth > 0, newHeight > 0 else { return self }
        if newWidth == width, newHeight == height { return self }
        let rows: [[UInt8]] = TwoDParallel.map(count: newHeight, threads: threads) { y in
            var row = [UInt8](repeating: 0, count: newWidth * 4)
            let sourceY = (Float(y) + 0.5) * Float(height) / Float(newHeight) - 0.5
            for x in 0..<newWidth {
                let sourceX = (Float(x) + 0.5) * Float(width) / Float(newWidth) - 0.5
                let p = sampleBilinear(x: sourceX, y: sourceY)
                let i = x * 4
                row[i] = UInt8(min(max(p.0.rounded(), 0), 255))
                row[i + 1] = UInt8(min(max(p.1.rounded(), 0), 255))
                row[i + 2] = UInt8(min(max(p.2.rounded(), 0), 255))
                row[i + 3] = UInt8(min(max(p.3.rounded(), 0), 255))
            }
            return row
        }
        return TwoDRGBABuffer(
            width: newWidth, height: newHeight, pixels: rows.flatMap { $0 })
    }
}
