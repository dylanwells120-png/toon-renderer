#if canImport(Metal) && canImport(CoreGraphics) && canImport(ImageIO)
import CoreGraphics
import Foundation
import ImageIO
import Metal
import ToonCore

/// Turns encoded pictures into GPU textures, once per picture.
final class SurfaceTextureCache {
    /// Stands in for a missing picture.
    let white: MTLTexture

    private struct Key: Hashable {
        let image: ObjectIdentifier
        let isColor: Bool
    }

    /// Keeps the picture alive so its identity is never reused. `texture` is
    /// nil for a picture that could not be read, so it is tried only once.
    private struct Entry {
        let image: EncodedImage
        let texture: MTLTexture?
        var lastFrame: Int
        var bytes: Int { texture?.allocatedSize ?? 0 }
    }

    /// Pictures no longer on screen are dropped past this many bytes.
    private let budget: Int
    private var frame = 0
    private static let maximumSize = 4096
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private var entries: [Key: Entry] = [:]

    init(device: MTLDevice, budget: Int = 400_000_000) throws {
        self.budget = budget
        self.device = device
        guard let queue = device.makeCommandQueue(),
              let white = Self.makeTexture(
                device: device, pixels: [255, 255, 255, 255], width: 1, height: 1, isColor: false)
        else { throw MetalRendererError.textureCreationFailed("blank surface") }
        self.queue = queue
        self.white = white
    }

    /// `isColor` pictures are sRGB and read back as linear light; the others
    /// hold plain numbers.
    func texture(for image: EncodedImage, isColor: Bool) -> MTLTexture? {
        let key = Key(image: ObjectIdentifier(image), isColor: isColor)
        if let entry = entries[key] {
            entries[key]?.lastFrame = frame
            return entry.texture
        }
        let texture = load(image, isColor: isColor)
        entries[key] = Entry(image: image, texture: texture, lastFrame: frame)
        return texture
    }

    var bytes: Int { entries.values.reduce(0) { $0 + $1.bytes } }

    /// Call before drawing a frame. Drops the pictures unused for longest
    /// until the rest fit, but never one that the last frame used.
    func beginFrame() {
        var total = bytes
        if total > budget {
            for (key, entry) in entries.sorted(by: { $0.value.lastFrame < $1.value.lastFrame })
            where total > budget && entry.lastFrame < frame {
                entries[key] = nil
                total -= entry.bytes
            }
        }
        frame += 1
    }

    private func load(_ image: EncodedImage, isColor: Bool) -> MTLTexture? {
        guard let source = CGImageSourceCreateWithData(image.data as CFData, nil),
              var picture = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let sRGB = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        // Numbers must not go through a color conversion.
        if !isColor, let plain = picture.copy(colorSpace: sRGB) { picture = plain }
        let shrink = min(1, Double(Self.maximumSize) / Double(max(picture.width, picture.height)))
        let width = max(1, Int(Double(picture.width) * shrink))
        let height = max(1, Int(Double(picture.height) * shrink))
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(
                data: bytes.baseAddress, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width * 4, space: sRGB,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .high
            context.draw(picture, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        // Core Graphics darkens see-through pixels; undo it.
        if ![.none, .noneSkipLast, .noneSkipFirst].contains(picture.alphaInfo) {
            for i in stride(from: 0, to: pixels.count, by: 4) {
                let alpha = Int(pixels[i + 3])
                guard alpha > 0, alpha < 255 else { continue }
                for c in i..<(i + 3) { pixels[c] = UInt8(min(255, (Int(pixels[c]) * 255 + alpha / 2) / alpha)) }
            }
        }
        guard let texture = Self.makeTexture(
            device: device, pixels: pixels, width: width, height: height, isColor: isColor) else { return nil }
        if texture.mipmapLevelCount > 1, let commands = queue.makeCommandBuffer(),
           let blit = commands.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: texture)
            blit.endEncoding()
            commands.commit()
            commands.waitUntilCompleted()
        }
        return texture
    }

    private static func makeTexture(
        device: MTLDevice, pixels: [UInt8], width: Int, height: Int, isColor: Bool
    ) -> MTLTexture? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: isColor ? .rgba8Unorm_srgb : .rgba8Unorm,
            width: width, height: height, mipmapped: width > 1 || height > 1)
        descriptor.usage = [.shaderRead]
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        texture.replace(
            region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0,
            withBytes: pixels, bytesPerRow: width * 4)
        return texture
    }
}
#endif
