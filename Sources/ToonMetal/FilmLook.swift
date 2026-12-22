#if canImport(Metal)
import Foundation
import Metal
import ToonCore

/// How much work the film look puts into a frame.
public enum FilmQuality: Sendable {
    /// One pass, for a view that must follow the mouse.
    case interactive
    /// Four passes at full size, for a view that has come to rest.
    case still
    /// Sixteen pictures from slightly shifted views, each with its own set of
    /// lights, averaged into one. For PNG and movie frames.
    case final

    var passes: Int {
        switch self {
        case .interactive: return 1
        case .still: return 4
        case .final: return 16
        }
    }
    var domeLights: Int { self == .final ? 40 : 24 }
    var domeMapSize: Int { self == .final ? 1024 : 512 }

    /// Size to shade at. A large Retina view would take too long to follow
    /// the mouse, so it is shaded smaller and scaled up until it rests.
    func shadingSize(width: Int, height: Int) -> (width: Int, height: Int) {
        let most = 1_600_000.0, pixels = Double(width) * Double(height)
        guard self == .interactive, pixels > most else { return (width, height) }
        let scale = (most / pixels).squareRoot()
        return (max(Int(Double(width) * scale), 1), max(Int(Double(height) * scale), 1))
    }
}

/// Layout matches `struct FilmUniforms` in FilmShaders.swift.
struct FilmUniforms {
    var key: SIMD4<Float> = .zero
    var dome: SIMD4<Float> = .zero
    var pass: SIMD4<Float> = .zero
    var fillDirection: SIMD4<Float> = .zero
    var rimDirection: SIMD4<Float> = .zero
}

/// Layout matches `struct DomeLight` in FilmShaders.swift.
struct FilmDomeLight {
    var viewProjection: Mat4
    var direction: SIMD4<Float>
}

/// Pipelines, textures and light set-up of the film look. `MetalRenderer`
/// makes one the first time a scene uses the look.
final class FilmLook {
    static let hdrFormat = MTLPixelFormat.rgba16Float
    static let samples = 4

    let surfacePipeline: MTLRenderPipelineState
    let backdropPipeline: MTLRenderPipelineState
    let domePipeline: MTLRenderPipelineState
    let addPipeline: MTLRenderPipelineState
    let lensPipeline: MTLRenderPipelineState
    let glowPipeline: MTLRenderPipelineState
    let printPipeline: MTLRenderPipelineState
    let stackPrintPipeline: MTLRenderPipelineState
    let depthSampler: MTLSamplerState
    let glowSampler: MTLSamplerState

    struct Targets {
        let width: Int
        let height: Int
        let color: MTLTexture
        let depth: MTLTexture
        let resolved: MTLTexture
        let sum: MTLTexture
        let lens: MTLTexture
        let glow: MTLTexture
    }

    private let device: MTLDevice
    private var targets: Targets?
    private var domeMaps: MTLTexture?

    init(
        device: MTLDevice, library: MTLLibrary, targetFormat: MTLPixelFormat, stackFormat: MTLPixelFormat
    ) throws {
        self.device = device
        func pipeline(
            _ vertex: String, _ fragment: String?, color: MTLPixelFormat, depth: MTLPixelFormat = .invalid,
            samples: Int = 1, layered: Bool = false, adds: Bool = false
        ) throws -> MTLRenderPipelineState {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.label = fragment ?? vertex
            guard let vertexFunction = library.makeFunction(name: vertex) else {
                throw MetalRendererError.missingShaderFunction(vertex)
            }
            descriptor.vertexFunction = vertexFunction
            if let fragment {
                guard let function = library.makeFunction(name: fragment) else {
                    throw MetalRendererError.missingShaderFunction(fragment)
                }
                descriptor.fragmentFunction = function
            }
            descriptor.colorAttachments[0].pixelFormat = color
            descriptor.depthAttachmentPixelFormat = depth
            descriptor.rasterSampleCount = samples
            if layered { descriptor.inputPrimitiveTopology = .triangle }
            if adds {
                descriptor.colorAttachments[0].isBlendingEnabled = true
                descriptor.colorAttachments[0].destinationRGBBlendFactor = .one
                descriptor.colorAttachments[0].destinationAlphaBlendFactor = .one
            }
            do {
                return try device.makeRenderPipelineState(descriptor: descriptor)
            } catch {
                throw MetalRendererError.pipelineCreationFailed(String(describing: error))
            }
        }
        let hdr = FilmLook.hdrFormat
        surfacePipeline = try pipeline(
            "clay_vertex", "film_fragment", color: hdr, depth: .depth32Float, samples: FilmLook.samples)
        backdropPipeline = try pipeline(
            "sky_vertex", "film_backdrop_fragment", color: hdr, depth: .depth32Float, samples: FilmLook.samples)
        domePipeline = try pipeline(
            "film_dome_vertex", nil, color: .invalid, depth: .depth16Unorm, layered: true)
        addPipeline = try pipeline("post_vertex", "film_add_fragment", color: hdr, adds: true)
        lensPipeline = try pipeline("post_vertex", "film_lens_fragment", color: hdr)
        glowPipeline = try pipeline("post_vertex", "film_glow_fragment", color: hdr)
        printPipeline = try pipeline("post_vertex", "film_print_fragment", color: targetFormat)
        stackPrintPipeline = try pipeline("post_vertex", "film_print_fragment", color: stackFormat)

        let nearest = MTLSamplerDescriptor()
        nearest.sAddressMode = .clampToEdge
        nearest.tAddressMode = .clampToEdge
        let smooth = MTLSamplerDescriptor()
        smooth.minFilter = .linear
        smooth.magFilter = .linear
        smooth.mipFilter = .linear
        smooth.sAddressMode = .clampToEdge
        smooth.tAddressMode = .clampToEdge
        guard let depthSampler = device.makeSamplerState(descriptor: nearest),
              let glowSampler = device.makeSamplerState(descriptor: smooth) else {
            throw MetalRendererError.pipelineCreationFailed("could not create the film samplers")
        }
        self.depthSampler = depthSampler
        self.glowSampler = glowSampler
    }

    func targets(width: Int, height: Int) throws -> Targets {
        if let targets, targets.width == width, targets.height == height { return targets }
        targets = nil
        func texture(
            _ name: String, _ format: MTLPixelFormat, scale: Int = 1, samples: Int = 1, mipmapped: Bool = false
        ) throws -> MTLTexture {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: format, width: max(width / scale, 1), height: max(height / scale, 1),
                mipmapped: mipmapped)
            descriptor.usage = samples > 1 ? .renderTarget : [.renderTarget, .shaderRead]
            descriptor.storageMode = .private
            if samples > 1 {
                descriptor.textureType = .type2DMultisample
                descriptor.sampleCount = samples
                // Apple GPUs resolve these inside the tile, so they need no memory.
                if device.supportsFamily(.apple2) { descriptor.storageMode = .memoryless }
            }
            guard let texture = device.makeTexture(descriptor: descriptor) else {
                throw MetalRendererError.textureCreationFailed(name)
            }
            texture.label = name
            return texture
        }
        let hdr = FilmLook.hdrFormat
        let made = Targets(
            width: width, height: height,
            color: try texture("film color", hdr, samples: FilmLook.samples),
            depth: try texture("film depth", .depth32Float, samples: FilmLook.samples),
            resolved: try texture("film picture", hdr),
            sum: try texture("film sum", hdr),
            lens: try texture("film lens", hdr),
            glow: try texture("film glow", hdr, scale: 2, mipmapped: true))
        targets = made
        return made
    }

    func domeMaps(_ quality: FilmQuality) throws -> MTLTexture {
        if let domeMaps, domeMaps.width == quality.domeMapSize, domeMaps.arrayLength == quality.domeLights {
            return domeMaps
        }
        let descriptor = MTLTextureDescriptor()
        descriptor.textureType = .type2DArray
        descriptor.pixelFormat = .depth16Unorm
        descriptor.width = quality.domeMapSize
        descriptor.height = quality.domeMapSize
        descriptor.arrayLength = quality.domeLights
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        guard let maps = device.makeTexture(descriptor: descriptor) else {
            throw MetalRendererError.textureCreationFailed("film light maps")
        }
        domeMaps = maps
        return maps
    }

    // MARK: - Lights

    /// The part of the scene that gets sharp shadows: all of it, or what is
    /// around the camera's target when the scene is much larger than the shot.
    struct Region {
        var center: Vec3
        var radius: Float
        private var sceneCenter: Vec3
        private var sceneRadius: Float

        init(bounds: AABB, camera: OrbitCamera) {
            sceneCenter = bounds.center
            sceneRadius = max(bounds.size.length * 0.5, 0.05)
            let reach = camera.distance * 1.5
            center = reach < sceneRadius ? camera.target : sceneCenter
            radius = min(reach, sceneRadius) * 1.02
        }

        var width: Float { radius * 2 }
        /// Everything that can throw a shadow lies inside this depth.
        var depth: Float { (sceneRadius + center.distance(to: sceneCenter)) * 2.05 }

        func matrix(toward direction: Vec3) -> Mat4 {
            let up = abs(direction.y) > 0.95 ? Vec3(0, 0, 1) : Vec3(0, 1, 0)
            let near = depth * 0.01
            let view = Mat4.lookAt(eye: center + direction * (depth * 0.5 + near), target: center, up: up)
            return Mat4.orthographic(width: width, height: width, near: near, far: near + depth) * view
        }
    }

    /// Directions spread evenly over the upper half of the sky. Every pass
    /// uses other directions, so the average of the passes has very many.
    static func domeDirections(count: Int, pass: Int, passes: Int) -> [Vec3] {
        let shift = (Float(pass) + 0.5) / Float(passes)
        let turn = Float(pass) * 2.39996323 / Float(max(passes, 1)) * 3
        return (0..<count).map { i in
            let y = min((Float(i) + shift) / Float(count) * 1.02 - 0.02, 1)
            let across = max(1 - y * y, 0).squareRoot()
            let angle = Float(i) * 2.39996323 + turn
            return Vec3(cos(angle) * across, y, sin(angle) * across).normalized()
        }
    }

    /// Shifts of the picture inside one pixel, -0.5...0.5. The first is none.
    static func jitter(pass: Int) -> SIMD2<Float> {
        func halton(_ index: Int, _ base: Int) -> Float {
            var result: Float = 0, fraction: Float = 1, i = index
            while i > 0 {
                fraction /= Float(base)
                result += fraction * Float(i % base)
                i /= base
            }
            return result
        }
        return pass == 0 ? .zero : SIMD2(halton(pass, 2) - 0.5, halton(pass, 3) - 0.5)
    }

    /// The fill comes from the side away from the key, the rim from behind.
    static func uniforms(
        settings: RenderSettings, region: Region, keyMapSize: Int, quality: FilmQuality, pass: Int, hasFocus: Bool
    ) -> FilmUniforms {
        let key = settings.lightDirection.normalized()
        var flat = Vec3(key.x, 0, key.z)
        flat = flat.length > 0.05 ? flat.normalized() : Vec3(-0.6, 0, 0.8)
        let side = Vec3(-flat.z, 0, flat.x)
        // Keep the fill on the camera's side for the usual key from the left.
        let fill = (flat * 0.35 + side * (flat.x < 0 ? -0.9 : 0.9) + Vec3(0, 0.45, 0)).normalized()
        let rim = (flat * -0.85 + Vec3(0, 0.6, 0)).normalized()
        return FilmUniforms(
            key: SIMD4(
                1 / Float(keyMapSize), region.width, region.depth,
                min(max(settings.clay.shadowSoftness, 0), 12) * 0.07),
            dome: SIMD4(Float(quality.domeLights), 1 / Float(quality.domeMapSize), region.width, region.depth),
            pass: SIMD4(Float(pass), Float(quality.passes), hasFocus ? 1 : 0, 0),
            fillDirection: SIMD4(fill.x, fill.y, fill.z, 0),
            rimDirection: SIMD4(rim.x, rim.y, rim.z, 0))
    }
}
#endif
