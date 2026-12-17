#if canImport(Metal) && canImport(CoreGraphics) && canImport(ImageIO)
import Foundation
import Metal
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import ToonCore

public enum FrameExportError: Error, LocalizedError {
    case invalidSize
    case noMetalDevice
    case textureCreationFailed
    case commandBufferFailed(String)
    case imageEncodingFailed
    case writeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidSize:
            return "frame size must be at least 1 x 1 pixel"
        case .noMetalDevice:
            return "no Metal device is available on this Mac"
        case .textureCreationFailed:
            return "could not create the off-screen render target"
        case .commandBufferFailed(let detail):
            return "Metal command failed: \(detail)"
        case .imageEncodingFailed:
            return "could not turn the rendered pixels into an image"
        case .writeFailed(let path):
            return "could not write PNG to \(path)"
        }
    }
}

/// Off-screen single-frame renderer. Renders with the same Metal pipelines as
/// the window, reads the pixels back, and saves a PNG.
public enum FrameExporter {
    /// Renders one frame and writes it as an sRGB PNG. Creates parent folders.
    @discardableResult
    public static func writePNG(
        scene: Scene,
        camera: OrbitCamera,
        width: Int,
        height: Int,
        to url: URL,
        style: ToonStyle = ToonStyle()
    ) throws -> URL {
        let image = try renderImage(scene: scene, camera: camera, width: width, height: height, style: style)
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw FrameExportError.writeFailed(url.path)
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw FrameExportError.writeFailed(url.path)
        }
        return url
    }

    /// Renders one frame off-screen and returns it as an sRGB `CGImage`.
    public static func renderImage(
        scene: Scene,
        camera: OrbitCamera,
        width: Int,
        height: Int,
        style: ToonStyle = ToonStyle()
    ) throws -> CGImage {
        guard width > 0, height > 0, width <= 16384, height <= 16384 else {
            throw FrameExportError.invalidSize
        }
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw FrameExportError.noMetalDevice
        }
        let renderer = try MetalRenderer(device: device, scene: scene, style: style)

        let colorDescriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: renderer.colorPixelFormat,
            width: width,
            height: height,
            mipmapped: false
        )
        colorDescriptor.usage = [.renderTarget]
        colorDescriptor.storageMode = .shared
        guard let colorTexture = device.makeTexture(descriptor: colorDescriptor) else {
            throw FrameExportError.textureCreationFailed
        }

        let depthDescriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: renderer.depthPixelFormat,
            width: width,
            height: height,
            mipmapped: false
        )
        depthDescriptor.usage = [.renderTarget]
        depthDescriptor.storageMode = .private
        guard let depthTexture = device.makeTexture(descriptor: depthDescriptor) else {
            throw FrameExportError.textureCreationFailed
        }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = colorTexture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = renderer.clearColor
        pass.depthAttachment.texture = depthTexture
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare
        pass.depthAttachment.clearDepth = 1.0

        guard let queue = device.makeCommandQueue(),
              let commandBuffer = queue.makeCommandBuffer() else {
            throw FrameExportError.commandBufferFailed("could not create a command queue")
        }
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else {
            throw FrameExportError.commandBufferFailed("could not create a render encoder")
        }
        encoder.label = "ToonRenderer export"
        encoder.setViewport(
            MTLViewport(
                originX: 0,
                originY: 0,
                width: Double(width),
                height: Double(height),
                znear: 0,
                zfar: 1
            )
        )
        renderer.encode(into: encoder, camera: camera, aspect: Float(width) / Float(height))
        encoder.endEncoding()
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        if commandBuffer.status != .completed {
            let detail = commandBuffer.error?.localizedDescription ?? "status \(commandBuffer.status.rawValue)"
            throw FrameExportError.commandBufferFailed(detail)
        }

        // The color texture is bgra8Unorm with shared storage, so its bytes
        // can be read directly on Apple Silicon.
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
        pixels.withUnsafeMutableBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            colorTexture.getBytes(
                base,
                bytesPerRow: bytesPerRow,
                from: MTLRegionMake2D(0, 0, width, height),
                mipmapLevel: 0
            )
        }

        let data = Data(pixels)
        guard let provider = CGDataProvider(data: data as CFData) else {
            throw FrameExportError.imageEncodingFailed
        }
        let bitmapInfo = CGBitmapInfo(
            rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        )
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let image = CGImage(
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bitsPerPixel: 32,
                  bytesPerRow: bytesPerRow,
                  space: colorSpace,
                  bitmapInfo: bitmapInfo,
                  provider: provider,
                  decode: nil,
                  shouldInterpolate: false,
                  intent: .defaultIntent
              ) else {
            throw FrameExportError.imageEncodingFailed
        }
        return image
    }
}
#endif
