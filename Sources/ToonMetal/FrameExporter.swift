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
        settings: RenderSettings = RenderSettings()
    ) throws -> URL {
        let exporter = try FrameSequenceExporter(scene: scene, settings: settings)
        return try exporter.writePNG(scene: scene, camera: camera, width: width, height: height, to: url)
    }

    /// Renders one frame off-screen and returns it as an sRGB `CGImage`.
    public static func renderImage(
        scene: Scene,
        camera: OrbitCamera,
        width: Int,
        height: Int,
        settings: RenderSettings = RenderSettings()
    ) throws -> CGImage {
        let exporter = try FrameSequenceExporter(scene: scene, settings: settings)
        return try exporter.renderImage(scene: scene, camera: camera, width: width, height: height)
    }

    fileprivate static func writePNG(_ image: CGImage, to url: URL) throws -> URL {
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
}

/// Reuses a Metal renderer and export target while writing a frame sequence.
public final class FrameSequenceExporter {
    private let device: MTLDevice
    private let renderer: MetalRenderer
    private let commandQueue: MTLCommandQueue
    private var colorTexture: MTLTexture?
    private var targetWidth = 0
    private var targetHeight = 0
    /// Seconds the GPU worked on the last frame.
    private(set) var lastGPUTime: TimeInterval = 0
    /// Work put into each frame of the film look.
    public var filmQuality: FilmQuality {
        get { renderer.filmQuality }
        set { renderer.filmQuality = newValue }
    }

    public init(scene: Scene, settings: RenderSettings = RenderSettings()) throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw FrameExportError.noMetalDevice
        }
        guard let commandQueue = device.makeCommandQueue() else {
            throw FrameExportError.commandBufferFailed("could not create a command queue")
        }
        self.device = device
        self.commandQueue = commandQueue
        self.renderer = try MetalRenderer(device: device, scene: scene, settings: settings)
        renderer.filmQuality = .final
    }

    /// Renders a frame and writes it as an sRGB PNG. Set `updateMeshes` when
    /// CPU-deformed mesh vertices changed since the preceding frame.
    @discardableResult
    public func writePNG(
        scene: Scene,
        camera: OrbitCamera,
        width: Int,
        height: Int,
        to url: URL,
        settings: RenderSettings? = nil,
        updateMeshes: Bool = false
    ) throws -> URL {
        let image = try renderImage(
            scene: scene,
            camera: camera,
            width: width,
            height: height,
            settings: settings,
            updateMeshes: updateMeshes
        )
        return try FrameExporter.writePNG(image, to: url)
    }

    /// Renders one frame off-screen and returns it as an sRGB `CGImage`.
    public func renderImage(
        scene: Scene,
        camera: OrbitCamera,
        width: Int,
        height: Int,
        settings: RenderSettings? = nil,
        updateMeshes: Bool = false
    ) throws -> CGImage {
        guard width > 0, height > 0, width <= 16384, height <= 16384 else {
            throw FrameExportError.invalidSize
        }

        renderer.scene = scene
        if let settings = settings {
            renderer.settings = settings
        }
        if updateMeshes {
            try renderer.updateMeshes(scene.meshes)
        }

        if colorTexture == nil || targetWidth != width || targetHeight != height {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: renderer.colorPixelFormat,
                width: width,
                height: height,
                mipmapped: false
            )
            descriptor.usage = [.renderTarget]
            descriptor.storageMode = .shared
            guard let texture = device.makeTexture(descriptor: descriptor) else {
                throw FrameExportError.textureCreationFailed
            }
            colorTexture = texture
            targetWidth = width
            targetHeight = height
        }
        guard let colorTexture = colorTexture else {
            throw FrameExportError.textureCreationFailed
        }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = colorTexture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = renderer.clearColor

        guard let commandBuffer = commandQueue.makeCommandBuffer() else {
            throw FrameExportError.commandBufferFailed("could not create a command queue")
        }
        do {
            try renderer.render(
                commandBuffer: commandBuffer,
                scene: scene,
                camera: camera,
                width: width,
                height: height,
                targetPass: pass
            )
        } catch {
            throw FrameExportError.commandBufferFailed(error.localizedDescription)
        }
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        lastGPUTime = commandBuffer.gpuEndTime - commandBuffer.gpuStartTime
        if commandBuffer.status != .completed {
            let detail = commandBuffer.error?.localizedDescription ?? "status \(commandBuffer.status.rawValue)"
            throw FrameExportError.commandBufferFailed(detail)
        }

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
