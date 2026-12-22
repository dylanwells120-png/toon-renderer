import CoreGraphics
import Foundation
import ImageIO
import ToonCore

// MARK: - Performance engine (macOS side, 0.13.0)
//
// Dylan's Mac: 8 cores, 16GB RAM. Defaults use all cores for export
// and pixel work and keep up to ~4GB of decoded cels/frames cached.
// Settings persist in UserDefaults and are editable in the 2D
// window's Performance card.

public enum TwoDPerformanceStore {
    private static let key = "ToonStudioPerformanceSettings"

    public static var settings: TwoDPerformanceSettings {
        get {
            guard let data = UserDefaults.standard.data(forKey: key),
                  let decoded = try? JSONDecoder().decode(
                    TwoDPerformanceSettings.self, from: data),
                  decoded.isValid
            else { return .standard }
            return decoded
        }
        set {
            guard newValue.isValid,
                  let data = try? JSONEncoder().encode(newValue) else { return }
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    /// One-line summary for About/status: cores, RAM, threads, cache.
    public static var summary: String {
        let info = ProcessInfo.processInfo
        return settings.summary(
            activeProcessorCount: info.activeProcessorCount,
            physicalMemoryBytes: info.physicalMemory)
    }
}

/// Thread-safe decoded-cel cache with a generous byte budget (LRU).
/// Parallel export threads share one cache; warped variants are cached
/// under a warp-signature key so sculpted cels render fast every frame.
public final class TwoDImageCache: @unchecked Sendable {
    private let cache: TwoDByteLRUCache<String, CGImage>
    public let performance: TwoDPerformanceSettings

    public init(performance: TwoDPerformanceSettings = TwoDPerformanceStore.settings) {
        self.performance = performance
        self.cache = TwoDByteLRUCache(budgetBytes: performance.cacheBytes)
    }

    public var cachedBytes: Int { cache.currentBytes }
    public var hits: Int { cache.hits }
    public var misses: Int { cache.misses }

    public func image(path: String, documentDirectory: URL?) -> CGImage? {
        if let cached = cache.value(forKey: path) { return cached }
        guard let url = Self.resolve(path: path, documentDirectory: documentDirectory),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }
        cache.set(image, forKey: path, byteSize: image.width * image.height * 4)
        return image
    }

    /// The cel image with its sculpt warp applied (cached). Unwarped
    /// images return the plain decoded image.
    public func warpedImage(
        _ raster: TwoDRasterImage, documentDirectory: URL?
    ) -> CGImage? {
        guard let warp = raster.warp, !warp.isIdentity else {
            return image(path: raster.filePath, documentDirectory: documentDirectory)
        }
        let key = raster.filePath + "#warp#" + Self.warpSignature(warp)
            + "#\(Int(raster.size.x))x\(Int(raster.size.y))"
        if let cached = cache.value(forKey: key) { return cached }
        guard let decoded = image(path: raster.filePath, documentDirectory: documentDirectory),
              let buffer = TwoDLookMedia.topDownBuffer(from: decoded)
        else { return nil }
        let width = max(Int(raster.size.x.rounded()), 1)
        let height = max(Int(raster.size.y.rounded()), 1)
        let warped = warp.warped(
            buffer, width: width, height: height,
            imageSize: raster.size,
            threads: performance.resolvedThreads())
        guard let image = TwoDLookMedia.cgImage(from: warped) else { return nil }
        cache.set(image, forKey: key, byteSize: width * height * 4)
        return image
    }

    /// Decodes a raster file to a core buffer (JPEG/PNG via ImageIO) —
    /// the headless flood-fill path for imported cels.
    public func decodedBuffer(path: String, documentDirectory: URL?) -> TwoDRGBABuffer? {
        guard let image = image(path: path, documentDirectory: documentDirectory)
        else { return nil }
        return TwoDLookMedia.topDownBuffer(from: image)
    }

    public func removeAll() { cache.removeAll() }

    public static func resolve(path: String, documentDirectory: URL?) -> URL? {
        if path.hasPrefix("/") { return URL(fileURLWithPath: path) }
        return documentDirectory?.appendingPathComponent(path)
    }

    static func warpSignature(_ warp: TwoDRasterWarp) -> String {
        // Quantized FNV hash: stable per mesh, cheap to compute.
        var hash: UInt64 = 1469598103934665603
        for point in warp.displacements {
            for value in [point.x, point.y] {
                var bits = UInt64(bitPattern: Int64((value * 16).rounded()))
                for _ in 0..<8 {
                    hash ^= bits & 0xff
                    hash &*= 1099511628211
                    bits >>= 8
                }
            }
        }
        return String(hash, radix: 16)
    }
}

/// Pre-rendered frame cache for playback/scrubbing: renders neighboring
/// frames on background cores into an LRU, so scrubbing hits memory
/// instead of re-rendering. Keys are "documentRevision:frame".
public final class TwoDFrameCache: @unchecked Sendable {
    private let cache: TwoDByteLRUCache<String, CGImage>
    private let queue = DispatchQueue(
        label: "toonstudio.prerender", qos: .userInitiated, attributes: .concurrent)
    private let lock = NSLock()
    private var pending: Set<String> = []

    public init(capacityBytes: Int) {
        cache = TwoDByteLRUCache(budgetBytes: max(capacityBytes, 1 << 20))
    }

    public func frame(key: String) -> CGImage? { cache.value(forKey: key) }

    public func store(_ image: CGImage, key: String) {
        cache.set(image, forKey: key, byteSize: image.width * image.height * 4)
    }

    /// Schedules background renders for frames around `center` that are
    /// not already cached/pending. `render` runs on background cores.
    public func preRender(
        keys: [String], render: @escaping @Sendable (String) -> CGImage?
    ) {
        lock.lock()
        let wanted = keys.filter { cache.value(forKey: $0) == nil && !pending.contains($0) }
        pending.formUnion(wanted)
        lock.unlock()
        for key in wanted {
            queue.async { [weak self] in
                let image = render(key)
                guard let self else { return }
                if let image { self.store(image, key: key) }
                self.lock.lock()
                self.pending.remove(key)
                self.lock.unlock()
            }
        }
    }

    public func invalidateAll() {
        cache.removeAll()
        lock.lock()
        pending.removeAll()
        lock.unlock()
    }
}
