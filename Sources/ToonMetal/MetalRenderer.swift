#if canImport(Metal)
import Foundation
import Metal
import ToonCore

public enum MetalRendererError: Error, LocalizedError {
    case shaderCompilationFailed(String)
    case missingShaderFunction(String)
    case pipelineCreationFailed(String)
    case bufferCreationFailed(String)
    case textureCreationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .shaderCompilationFailed(let detail):
            return "Metal shader compilation failed: \(detail)"
        case .missingShaderFunction(let name):
            return "Metal shader function '\(name)' is missing"
        case .pipelineCreationFailed(let detail):
            return "Metal pipeline creation failed: \(detail)"
        case .bufferCreationFailed(let name):
            return "could not create GPU buffers for '\(name)'"
        case .textureCreationFailed(let name):
            return "could not create the \(name) texture"
        }
    }
}

/// Per-vertex data uploaded to the GPU. Layout matches `struct Vertex` in MSL:
/// two float3 values, a float2 and two more float3 values, 80 bytes stride, 16-byte alignment.
struct GPUVertex {
    var position: SIMD3<Float>
    var normal: SIMD3<Float>
    var uv: SIMD2<Float>
    var rest: SIMD3<Float>
    var restNormal: SIMD3<Float>
}

/// Per-frame uniforms. Layout matches `struct FrameUniforms` in MSL.
struct FrameUniforms {
    var viewProjection: Mat4
    var lightViewProjection: Mat4
    var cameraPosition: SIMD4<Float>
    var lightDirection: SIMD4<Float>
    var shade: SIMD4<Float>
    var clayA: SIMD4<Float>
    var clayB: SIMD4<Float>
    var clayC: SIMD4<Float>
    var keyColor: SIMD4<Float>
    var skyColor: SIMD4<Float>
    var groundColor: SIMD4<Float>
    var subsurfaceColor: SIMD4<Float>
    var focus: SIMD4<Float>
    var shadowParams: SIMD4<Float>
    var viewport: SIMD4<Float>
    var pointPos0: SIMD4<Float>
    var pointPos1: SIMD4<Float>
    var pointPos2: SIMD4<Float>
    var pointPos3: SIMD4<Float>
    var pointColor0: SIMD4<Float>
    var pointColor1: SIMD4<Float>
    var pointColor2: SIMD4<Float>
    var pointColor3: SIMD4<Float>
}

/// Per-draw uniforms. Layout matches `struct ObjectUniforms` in MSL.
struct ObjectUniforms {
    var model: Mat4
    var normalMatrix: Mat4
    var baseColor: SIMD4<Float>
    var materialParams: SIMD4<Float>
    var emissive: SIMD4<Float>
    var maps: SIMD4<Float> = .zero
    var mapParams: SIMD4<Float> = .zero
    var mapping: SIMD4<Float> = .zero
    var stretch: SIMD4<Float> = SIMD4(1, 1, 1, 1)
}

private struct GPUPrimitive {
    let vertexBuffer: MTLBuffer
    let indexBuffer: MTLBuffer
    let indexCount: Int
    let materialIndex: Int
    let maps: SurfaceMaps?

    var hasCutouts: Bool { (maps?.alphaCutoff ?? 0) > 0 && maps?.baseColor != nil }
}

/// Draws a `Scene` in the claymation, toon, realistic or film look.
///
/// One `render` call runs up to three passes on the same command buffer:
/// 1. shadow map from the key light (clay style only),
/// 2. the scene into an off-screen color + depth target,
/// 3. a full-screen post pass (depth-of-field blur for clay, pass-through
///    for toon) into the caller's target (window drawable or export texture).
///
/// When `settings.shaders` has enabled entries, the post pass draws into an
/// off-screen texture instead, the shader stack runs over it with the scene
/// depth, and a copy pass writes the result into the caller's target.
///
/// The film look has its own passes up to the post step: see `encodeFilm`.
///
/// The window and the PNG export use the same `render` call, so they match.
public final class MetalRenderer {
    public let device: MTLDevice
    public let colorPixelFormat: MTLPixelFormat
    public let depthPixelFormat: MTLPixelFormat = .depth32Float
    public var scene: Scene
    public var settings: RenderSettings

    /// Background color. Values are written as-is (sRGB), like the PNG bytes.
    /// Clay: warm dark studio backdrop. Toon: the original blue sky.
    public var clearColor: MTLClearColor {
        if settings.mode != .toon {
            return MTLClearColor(red: 0.055, green: 0.045, blue: 0.04, alpha: 0)
        }
        return MTLClearColor(red: 0.58, green: 0.77, blue: 0.93, alpha: 0)
    }

    private let shadowPipeline: MTLRenderPipelineState
    private let clayPipeline: MTLRenderPipelineState
    private let toonPipeline: MTLRenderPipelineState
    private let outlinePipeline: MTLRenderPipelineState
    private let postPipeline: MTLRenderPipelineState
    private let stackPostPipeline: MTLRenderPipelineState
    private let copyPipeline: MTLRenderPipelineState
    private let realisticPipeline: MTLRenderPipelineState
    private let skyPipeline: MTLRenderPipelineState
    private let skyLutPipeline: MTLRenderPipelineState
    private let skyLut: MTLTexture
    private let skySampler: MTLSamplerState
    private let sceneDepthState: MTLDepthStencilState
    private let shadowDepthState: MTLDepthStencilState
    private let shadowSampler: MTLSamplerState
    private let linearSampler: MTLSamplerState
    private let wrapSampler: MTLSamplerState
    private let textures: SurfaceTextureCache
    private var gpuMeshes: [[GPUPrimitive]]
    /// The meshes as loaded, kept to round them for the film look.
    private var sourceMeshes: [Mesh]
    /// nil where a mesh still has to be rounded.
    private var roundedMeshes: [[GPUPrimitive]?] = []
    private let library: MTLLibrary
    private var film: FilmLook?
    /// Work put into each frame of the film look.
    public var filmQuality = FilmQuality.interactive

    private let shadowMapSize = 2048
    private let shadowMap: MTLTexture
    private var sceneColor: MTLTexture?
    private var sceneDepth: MTLTexture?
    /// Created on first use, so scenes without shaders pay nothing.
    private var stackEncoder: ShaderStackEncoder?
    private var stackTextures: (source: MTLTexture, scratch: MTLTexture)?
    private var targetWidth = 0
    private var targetHeight = 0

    public init(
        device: MTLDevice,
        scene: Scene,
        settings: RenderSettings = RenderSettings(),
        colorPixelFormat: MTLPixelFormat = .bgra8Unorm
    ) throws {
        self.device = device
        self.scene = scene
        self.settings = settings
        self.colorPixelFormat = colorPixelFormat

        let library: MTLLibrary
        do {
            library = try device.makeLibrary(source: ToonShaders.source, options: nil)
        } catch {
            throw MetalRendererError.shaderCompilationFailed(String(describing: error))
        }
        self.library = library
        self.sourceMeshes = scene.meshes

        func function(_ name: String) throws -> MTLFunction {
            guard let function = library.makeFunction(name: name) else {
                throw MetalRendererError.missingShaderFunction(name)
            }
            return function
        }

        func makePipeline(
            vertexName: String,
            fragmentName: String?,
            colorFormat: MTLPixelFormat,
            depthFormat: MTLPixelFormat
        ) throws -> MTLRenderPipelineState {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.label = fragmentName.map { "\(vertexName) + \($0)" } ?? vertexName
            descriptor.vertexFunction = try function(vertexName)
            if let fragmentName = fragmentName {
                descriptor.fragmentFunction = try function(fragmentName)
            }
            descriptor.colorAttachments[0].pixelFormat = colorFormat
            descriptor.depthAttachmentPixelFormat = depthFormat
            do {
                return try device.makeRenderPipelineState(descriptor: descriptor)
            } catch {
                throw MetalRendererError.pipelineCreationFailed(String(describing: error))
            }
        }

        // Depth-only pass: no color attachment and no fragment function.
        self.shadowPipeline = try makePipeline(
            vertexName: "shadow_vertex",
            fragmentName: nil,
            colorFormat: .invalid,
            depthFormat: .depth32Float
        )
        self.clayPipeline = try makePipeline(
            vertexName: "clay_vertex",
            fragmentName: "clay_fragment",
            colorFormat: colorPixelFormat,
            depthFormat: .depth32Float
        )
        self.toonPipeline = try makePipeline(
            vertexName: "toon_vertex",
            fragmentName: "toon_fragment",
            colorFormat: colorPixelFormat,
            depthFormat: .depth32Float
        )
        self.outlinePipeline = try makePipeline(
            vertexName: "outline_vertex",
            fragmentName: "outline_fragment",
            colorFormat: colorPixelFormat,
            depthFormat: .depth32Float
        )
        self.realisticPipeline = try makePipeline(
            vertexName: "clay_vertex",
            fragmentName: "realistic_fragment",
            colorFormat: colorPixelFormat,
            depthFormat: .depth32Float
        )
        self.skyPipeline = try makePipeline(
            vertexName: "sky_vertex",
            fragmentName: "sky_fragment",
            colorFormat: colorPixelFormat,
            depthFormat: .depth32Float
        )
        self.skyLutPipeline = try makePipeline(
            vertexName: "sky_vertex",
            fragmentName: "sky_lut_fragment",
            colorFormat: .rgba16Float,
            depthFormat: .invalid
        )
        self.postPipeline = try makePipeline(
            vertexName: "post_vertex",
            fragmentName: "post_fragment",
            colorFormat: colorPixelFormat,
            depthFormat: .invalid
        )

        self.stackPostPipeline = try makePipeline(
            vertexName: "post_vertex",
            fragmentName: "post_fragment",
            colorFormat: MetalRenderer.stackPixelFormat,
            depthFormat: .invalid
        )
        self.copyPipeline = try makePipeline(
            vertexName: "post_vertex",
            fragmentName: "copy_fragment",
            colorFormat: colorPixelFormat,
            depthFormat: .invalid
        )

        func makeDepthState(_ label: String) throws -> MTLDepthStencilState {
            let descriptor = MTLDepthStencilDescriptor()
            descriptor.label = label
            descriptor.depthCompareFunction = .lessEqual
            descriptor.isDepthWriteEnabled = true
            guard let state = device.makeDepthStencilState(descriptor: descriptor) else {
                throw MetalRendererError.pipelineCreationFailed("could not create depth state '\(label)'")
            }
            return state
        }
        self.sceneDepthState = try makeDepthState("Scene depth")
        self.shadowDepthState = try makeDepthState("Shadow depth")

        let shadowSamplerDescriptor = MTLSamplerDescriptor()
        shadowSamplerDescriptor.label = "Shadow sampler"
        shadowSamplerDescriptor.minFilter = .linear
        shadowSamplerDescriptor.magFilter = .linear
        shadowSamplerDescriptor.sAddressMode = .clampToEdge
        shadowSamplerDescriptor.tAddressMode = .clampToEdge
        shadowSamplerDescriptor.compareFunction = .lessEqual
        guard let shadowSampler = device.makeSamplerState(descriptor: shadowSamplerDescriptor) else {
            throw MetalRendererError.pipelineCreationFailed("could not create the shadow sampler")
        }
        self.shadowSampler = shadowSampler

        let linearSamplerDescriptor = MTLSamplerDescriptor()
        linearSamplerDescriptor.label = "Linear sampler"
        linearSamplerDescriptor.minFilter = .linear
        linearSamplerDescriptor.magFilter = .linear
        linearSamplerDescriptor.sAddressMode = .clampToEdge
        linearSamplerDescriptor.tAddressMode = .clampToEdge
        guard let linearSampler = device.makeSamplerState(descriptor: linearSamplerDescriptor) else {
            throw MetalRendererError.pipelineCreationFailed("could not create the linear sampler")
        }
        self.linearSampler = linearSampler

        let wrapDescriptor = MTLSamplerDescriptor()
        wrapDescriptor.label = "Surface texture sampler"
        wrapDescriptor.minFilter = .linear
        wrapDescriptor.magFilter = .linear
        wrapDescriptor.mipFilter = .linear
        wrapDescriptor.maxAnisotropy = 8
        wrapDescriptor.sAddressMode = .repeat
        wrapDescriptor.tAddressMode = .repeat
        guard let wrapSampler = device.makeSamplerState(descriptor: wrapDescriptor) else {
            throw MetalRendererError.pipelineCreationFailed("could not create the texture sampler")
        }
        self.wrapSampler = wrapSampler

        let skyDescriptor = MTLSamplerDescriptor()
        skyDescriptor.label = "Sky sampler"
        skyDescriptor.minFilter = .linear
        skyDescriptor.magFilter = .linear
        skyDescriptor.mipFilter = .linear
        skyDescriptor.sAddressMode = .repeat
        skyDescriptor.tAddressMode = .clampToEdge
        let lutDescriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba16Float, width: 256, height: 128, mipmapped: true)
        lutDescriptor.usage = [.renderTarget, .shaderRead]
        lutDescriptor.storageMode = .private
        guard let skySampler = device.makeSamplerState(descriptor: skyDescriptor),
              let skyLut = device.makeTexture(descriptor: lutDescriptor) else {
            throw MetalRendererError.textureCreationFailed("sky")
        }
        self.skySampler = skySampler
        self.skyLut = skyLut
        self.textures = try SurfaceTextureCache(device: device)

        let shadowDescriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .depth32Float,
            width: shadowMapSize,
            height: shadowMapSize,
            mipmapped: false
        )
        shadowDescriptor.usage = [.renderTarget, .shaderRead]
        shadowDescriptor.storageMode = .private
        guard let shadowMap = device.makeTexture(descriptor: shadowDescriptor) else {
            throw MetalRendererError.textureCreationFailed("shadow map")
        }
        self.shadowMap = shadowMap

        self.gpuMeshes = try MetalRenderer.buildGPUMeshes(device: device, meshes: scene.meshes)
    }

    /// Rebuilds the GPU vertex and index buffers for a new mesh list. Call
    /// this when CPU-skinned character meshes change.
    public func updateMeshes(_ meshes: [Mesh]) throws {
        gpuMeshes = try MetalRenderer.buildGPUMeshes(device: device, meshes: meshes)
        // Posing changes the characters only; keep the rounded set and props.
        roundedMeshes = meshes.indices.map { i in
            guard i < roundedMeshes.count, i < sourceMeshes.count, meshes[i] == sourceMeshes[i] else { return nil }
            return roundedMeshes[i]
        }
        sourceMeshes = meshes
    }

    /// Low-polygon models rounded to follow their smooth shading.
    private func filmMeshes() throws -> [[GPUPrimitive]] {
        let built = try sourceMeshes.enumerated().map { i, mesh -> [GPUPrimitive] in
            if i < roundedMeshes.count, let known = roundedMeshes[i] { return known }
            let rounded = Mesh(name: mesh.name, primitives: mesh.primitives.map(SurfaceSmoothing.smoothed))
            return try MetalRenderer.buildGPUMeshes(device: device, meshes: [rounded])[0]
        }
        roundedMeshes = built
        return built
    }

    private static func buildGPUMeshes(device: MTLDevice, meshes: [Mesh]) throws -> [[GPUPrimitive]] {
        var builtMeshes: [[GPUPrimitive]] = []
        for mesh in meshes {
            var primitives: [GPUPrimitive] = []
            for primitive in mesh.primitives {
                let vertexCount = min(primitive.positions.count, primitive.normals.count)
                var vertices: [GPUVertex] = []
                vertices.reserveCapacity(vertexCount)
                for i in 0..<vertexCount {
                    let p = primitive.positions[i]
                    let n = primitive.normals[i]
                    vertices.append(
                        GPUVertex(
                            position: SIMD3<Float>(p.x, p.y, p.z),
                            normal: SIMD3<Float>(n.x, n.y, n.z),
                            uv: i < primitive.uvs.count ? primitive.uvs[i] : .zero,
                            rest: simd(primitive.restPositions, i) ?? SIMD3(p.x, p.y, p.z),
                            restNormal: simd(primitive.restNormals, i) ?? SIMD3(n.x, n.y, n.z)
                        )
                    )
                }
                guard !vertices.isEmpty, !primitive.indices.isEmpty else { continue }
                guard let vertexBuffer = device.makeBuffer(
                    bytes: vertices,
                    length: MemoryLayout<GPUVertex>.stride * vertices.count,
                    options: .storageModeShared
                ) else {
                    throw MetalRendererError.bufferCreationFailed(primitive.name)
                }
                guard let indexBuffer = device.makeBuffer(
                    bytes: primitive.indices,
                    length: MemoryLayout<UInt32>.stride * primitive.indices.count,
                    options: .storageModeShared
                ) else {
                    throw MetalRendererError.bufferCreationFailed(primitive.name)
                }
                primitives.append(
                    GPUPrimitive(
                        vertexBuffer: vertexBuffer,
                        indexBuffer: indexBuffer,
                        indexCount: primitive.indices.count,
                        materialIndex: primitive.materialIndex,
                        maps: primitive.uvs.isEmpty ? nil : primitive.maps
                    )
                )
            }
            builtMeshes.append(primitives)
        }
        return builtMeshes
    }

    private static func simd(_ values: [Vec3]?, _ index: Int) -> SIMD3<Float>? {
        guard let values, index < values.count else { return nil }
        return SIMD3(values[index].x, values[index].y, values[index].z)
    }

    // MARK: - Targets

    private func ensureTargets(width: Int, height: Int) throws {
        guard width > 0, height > 0 else { return }
        if sceneColor != nil, sceneDepth != nil, targetWidth == width, targetHeight == height {
            return
        }
        let colorDescriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: colorPixelFormat,
            width: width,
            height: height,
            mipmapped: false
        )
        colorDescriptor.usage = [.renderTarget, .shaderRead]
        colorDescriptor.storageMode = .private
        guard let color = device.makeTexture(descriptor: colorDescriptor) else {
            throw MetalRendererError.textureCreationFailed("scene color")
        }
        let depthDescriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: depthPixelFormat,
            width: width,
            height: height,
            mipmapped: false
        )
        depthDescriptor.usage = [.renderTarget, .shaderRead]
        depthDescriptor.storageMode = .private
        guard let depth = device.makeTexture(descriptor: depthDescriptor) else {
            throw MetalRendererError.textureCreationFailed("scene depth")
        }
        sceneColor = color
        sceneDepth = depth
        stackTextures = nil
        targetWidth = width
        targetHeight = height
    }

    /// Compute shaders can write this format on every Mac GPU.
    private static let stackPixelFormat = MTLPixelFormat.rgba8Unorm

    private func ensureStack(
        width: Int, height: Int
    ) throws -> (encoder: ShaderStackEncoder, source: MTLTexture, scratch: MTLTexture) {
        let encoder: ShaderStackEncoder
        if let stackEncoder {
            encoder = stackEncoder
        } else {
            do {
                encoder = try ShaderStackEncoder(device: device)
            } catch {
                throw MetalRendererError.shaderCompilationFailed(String(describing: error))
            }
            stackEncoder = encoder
        }
        if let stackTextures {
            return (encoder, stackTextures.source, stackTextures.scratch)
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: MetalRenderer.stackPixelFormat,
            width: width,
            height: height,
            mipmapped: false
        )
        descriptor.usage = [.renderTarget, .shaderRead, .shaderWrite]
        descriptor.storageMode = .private
        guard let source = device.makeTexture(descriptor: descriptor),
              let scratch = device.makeTexture(descriptor: descriptor) else {
            throw MetalRendererError.textureCreationFailed("shader stack")
        }
        stackTextures = (source, scratch)
        return (encoder, source, scratch)
    }

    // MARK: - Frame uniforms

    private func makeShadowMatrix() -> Mat4 {
        let center = scene.bounds.center
        let radius = max(scene.bounds.size.length * 0.5, 0.5)
        let direction = settings.lightDirection.normalized()
        let up = abs(direction.y) > 0.95 ? Vec3(0, 0, 1) : Vec3(0, 1, 0)
        let eye = center + direction * (radius * 2.0 + 1.0)
        let view = Mat4.lookAt(eye: eye, target: center, up: up)
        let projection = Mat4.orthographic(
            width: radius * 2.2,
            height: radius * 2.2,
            near: 0.1,
            far: radius * 4.0 + 4.0
        )
        return projection * view
    }

    private func makeFrameUniforms(camera: OrbitCamera, width: Int, height: Int) -> FrameUniforms {
        let eye = camera.position()
        let light = settings.lightDirection.normalized()
        let clay = settings.clay
        let toon = settings.toon
        let isToon = settings.mode == .toon
        let w = Float(max(width, 1))
        let h = Float(max(height, 1))
        let points = Array(settings.pointLights.prefix(4))
        func pointPosition(_ index: Int) -> SIMD4<Float> {
            guard index < points.count else { return SIMD4<Float>(0, 0, 0, 0) }
            let p = points[index].position
            return SIMD4<Float>(p.x, p.y, p.z, 1)
        }
        func pointColor(_ index: Int) -> SIMD4<Float> {
            guard index < points.count else { return SIMD4<Float>(0, 0, 0, 0) }
            let c = points[index].color
            return SIMD4<Float>(c.x, c.y, c.z, 0)
        }
        return FrameUniforms(
            viewProjection: camera.viewProjectionMatrix(aspect: w / h),
            lightViewProjection: makeShadowMatrix(),
            cameraPosition: SIMD4<Float>(eye.x, eye.y, eye.z, 1),
            lightDirection: SIMD4<Float>(light.x, light.y, light.z, isToon ? 1 : 0),
            shade: SIMD4<Float>(toon.outlineWidth, toon.rimStrength, toon.rimPower, clay.shadowStrength),
            clayA: SIMD4<Float>(clay.roughnessScale, clay.subsurfaceWeight, clay.bumpStrength, clay.fingerprintScale),
            clayB: SIMD4<Float>(clay.keyIntensity, clay.ambientIntensity, clay.shadowSoftness, clay.exposure),
            clayC: SIMD4<Float>(clay.warmTint, clay.vignette, clay.dofMaxRadius, camera.dofEnabled ? 1 : 0),
            keyColor: SIMD4<Float>(clay.keyColor.x, clay.keyColor.y, clay.keyColor.z, 1),
            skyColor: SIMD4<Float>(clay.skyColor.x, clay.skyColor.y, clay.skyColor.z, 1),
            groundColor: SIMD4<Float>(clay.groundColor.x, clay.groundColor.y, clay.groundColor.z, 1),
            subsurfaceColor: SIMD4<Float>(clay.subsurfaceColor.x, clay.subsurfaceColor.y, clay.subsurfaceColor.z, 1),
            focus: SIMD4<Float>(camera.resolvedFocusDistance, camera.fstop, camera.znear, camera.zfar),
            shadowParams: SIMD4<Float>(1.0 / Float(shadowMapSize), clay.toolMarkScale, clay.specular, 0),
            viewport: SIMD4<Float>(w, h, 1.0 / w, 1.0 / h),
            pointPos0: pointPosition(0),
            pointPos1: pointPosition(1),
            pointPos2: pointPosition(2),
            pointPos3: pointPosition(3),
            pointColor0: pointColor(0),
            pointColor1: pointColor(1),
            pointColor2: pointColor(2),
            pointColor3: pointColor(3)
        )
    }

    /// Fills in the picture settings of `object` and binds the pictures.
    private func bindSurface(
        of primitive: GPUPrimitive, material: Material,
        object: inout ObjectUniforms, encoder: MTLRenderCommandEncoder
    ) {
        let library = material.texture.flatMap { TextureLibrary.shared.surfaceMaps($0) }
        let maps = library ?? (material.texture == nil ? primitive.maps : nil)
        let scale = max(material.textureScale ?? 1, 0.001)
        if library != nil, let texture = material.texture.flatMap({ TextureLibrary.shared.texture(named: $0) }) {
            object.mapping.x = 1
            object.mapping.y = 1 / (max(texture.tileSize, 0.001) * scale)
        }
        object.mapping.z = material.effect == .snow ? 1 : material.effect == .water ? 2 : 0
        object.mapping.w = min(max(material.effectAmount ?? 0.6, 0), 1)
        let m = object.model
        object.stretch = SIMD4<Float>(
            m.transformDirection(Vec3(1, 0, 0)).length, m.transformDirection(Vec3(0, 1, 0)).length,
            m.transformDirection(Vec3(0, 0, 1)).length, material.effect == nil ? 1 : scale)
        object.materialParams.y = material.metallic ?? 0
        let bound = [
            maps?.baseColor.flatMap { textures.texture(for: $0, isColor: true) },
            maps?.normal.flatMap { textures.texture(for: $0, isColor: false) },
            maps?.metallicRoughness.flatMap { textures.texture(for: $0, isColor: false) },
            maps?.emissive.flatMap { textures.texture(for: $0, isColor: true) },
        ]
        for (index, texture) in bound.enumerated() {
            object.maps[index] = texture == nil ? 0 : 1
            encoder.setFragmentTexture(texture ?? textures.white, index: index + 1)
        }
        object.mapParams = SIMD4<Float>(maps?.normalScale ?? 1, maps?.alphaCutoff ?? 0, 0, 0)
        encoder.setCullMode(maps?.isDoubleSided == true ? .none : .back)
        encoder.setFragmentBytes(&object, length: MemoryLayout<ObjectUniforms>.stride, index: 2)
    }

    private static let fallbackMaterial = Material(name: "Default", baseColor: Vec4(1, 1, 1, 1))

    /// Draws the scene's shapes without materials, for shadow maps.
    private func drawShapes(
        _ scene: Scene, meshes: [[GPUPrimitive]], frame: FrameUniforms,
        encoder: MTLRenderCommandEncoder, copies: Int = 1
    ) {
        var frame = frame
        for instance in scene.instances {
            guard instance.meshIndex >= 0, instance.meshIndex < meshes.count else { continue }
            let normalMatrix = instance.worldMatrix.normalMatrix()
            for gpuPrimitive in meshes[instance.meshIndex] {
                var object = ObjectUniforms(
                    model: instance.worldMatrix,
                    normalMatrix: normalMatrix,
                    baseColor: SIMD4<Float>(1, 1, 1, 0),
                    materialParams: SIMD4<Float>(0.62, 0, 0, 0),
                    emissive: SIMD4<Float>(0, 0, 0, 0)
                )
                encoder.setVertexBuffer(gpuPrimitive.vertexBuffer, offset: 0, index: 0)
                encoder.setVertexBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: 1)
                encoder.setVertexBytes(&object, length: MemoryLayout<ObjectUniforms>.stride, index: 2)
                encoder.drawIndexedPrimitives(
                    type: .triangle,
                    indexCount: gpuPrimitive.indexCount,
                    indexType: .uint32,
                    indexBuffer: gpuPrimitive.indexBuffer,
                    indexBufferOffset: 0,
                    instanceCount: copies
                )
            }
        }
    }

    /// Draws the scene with its materials through the current pipeline.
    private func drawSurfaces(
        _ scene: Scene, meshes: [[GPUPrimitive]], frame: inout FrameUniforms, encoder: MTLRenderCommandEncoder
    ) {
        for instance in scene.instances {
            guard instance.meshIndex >= 0, instance.meshIndex < meshes.count else { continue }
            let normalMatrix = instance.worldMatrix.normalMatrix()
            for gpuPrimitive in meshes[instance.meshIndex] {
                let material: Material
                if gpuPrimitive.materialIndex >= 0, gpuPrimitive.materialIndex < scene.materials.count {
                    material = scene.materials[gpuPrimitive.materialIndex]
                } else {
                    material = MetalRenderer.fallbackMaterial
                }
                let base = material.baseColor
                let emissive = material.emissive
                var object = ObjectUniforms(
                    model: instance.worldMatrix,
                    normalMatrix: normalMatrix,
                    baseColor: SIMD4<Float>(base.x, base.y, base.z, base.w),
                    materialParams: SIMD4<Float>(material.roughness, 0, 0, 0),
                    emissive: SIMD4<Float>(emissive.x, emissive.y, emissive.z, 0)
                )
                bindSurface(of: gpuPrimitive, material: material, object: &object, encoder: encoder)
                encoder.setVertexBuffer(gpuPrimitive.vertexBuffer, offset: 0, index: 0)
                encoder.setVertexBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: 1)
                encoder.setVertexBytes(&object, length: MemoryLayout<ObjectUniforms>.stride, index: 2)
                encoder.setFragmentBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: 1)
                encoder.drawIndexedPrimitives(
                    type: .triangle,
                    indexCount: gpuPrimitive.indexCount,
                    indexType: .uint32,
                    indexBuffer: gpuPrimitive.indexBuffer,
                    indexBufferOffset: 0
                )
            }
        }
    }

    // MARK: - Rendering

    /// Renders `scene` (which may be an animated copy) into `targetPass`.
    ///
    /// The caller creates the command buffer and the final target pass
    /// descriptor (window drawable or export texture), then commits the
    /// command buffer. This method creates the shadow, scene and post
    /// encoders in order on that command buffer.
    public func render(
        commandBuffer: MTLCommandBuffer,
        scene: Scene,
        camera: OrbitCamera,
        width: Int,
        height: Int,
        targetPass: MTLRenderPassDescriptor
    ) throws {
        textures.beginFrame()
        try ensureTargets(width: width, height: height)
        guard let sceneColor = sceneColor, let sceneDepth = sceneDepth else { return }

        var frame = makeFrameUniforms(camera: camera, width: width, height: height)
        let isFilm = settings.mode == .film
        let shaders = settings.shaders.filter(\.isEnabled)
        let stack = shaders.isEmpty ? nil : try ensureStack(width: width, height: height)
        let isToon = settings.mode == .toon
        let isRealistic = settings.mode == .realistic
        var kestrel = KestrelFrame(settings: settings, eye: camera.position())
        var waves = KestrelWave.set(steepness: 0.65, time: settings.time)

        // The sky's light in every direction, blurred by the smaller levels.
        if isRealistic {
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = skyLut
            pass.colorAttachments[0].loadAction = .dontCare
            pass.colorAttachments[0].storeAction = .store
            if let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) {
                encoder.label = "ToonRenderer sky light"
                encoder.setRenderPipelineState(skyLutPipeline)
                encoder.setFragmentBytes(&kestrel, length: MemoryLayout<KestrelFrame>.stride, index: 3)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                encoder.endEncoding()
            }
            if let blit = commandBuffer.makeBlitCommandEncoder() {
                blit.generateMipmaps(for: skyLut)
                blit.endEncoding()
            }
        }

        // Pass 1: shadow map from the key light (not in the toon style).
        if !isToon, !isFilm {
            let shadowPass = MTLRenderPassDescriptor()
            shadowPass.depthAttachment.texture = shadowMap
            shadowPass.depthAttachment.loadAction = .clear
            shadowPass.depthAttachment.storeAction = .store
            shadowPass.depthAttachment.clearDepth = 1.0
            if let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: shadowPass) {
                encoder.label = "ToonRenderer shadow"
                encoder.setViewport(
                    MTLViewport(
                        originX: 0,
                        originY: 0,
                        width: Double(shadowMapSize),
                        height: Double(shadowMapSize),
                        znear: 0,
                        zfar: 1
                    )
                )
                encoder.setDepthStencilState(shadowDepthState)
                encoder.setFrontFacing(.counterClockwise)
                encoder.setCullMode(.back)
                encoder.setDepthBias(0.0015, slopeScale: 2.0, clamp: 0.01)
                encoder.setRenderPipelineState(shadowPipeline)
                drawShapes(scene, meshes: gpuMeshes, frame: frame, encoder: encoder)
                encoder.endEncoding()
            }
        }

        // Pass 2: the scene into the off-screen color + depth targets.
        let scenePass = MTLRenderPassDescriptor()
        scenePass.colorAttachments[0].texture = sceneColor
        scenePass.colorAttachments[0].loadAction = .clear
        scenePass.colorAttachments[0].storeAction = .store
        scenePass.colorAttachments[0].clearColor = clearColor
        scenePass.depthAttachment.texture = sceneDepth
        scenePass.depthAttachment.loadAction = .clear
        scenePass.depthAttachment.storeAction = stack == nil ? .dontCare : .store
        scenePass.depthAttachment.clearDepth = 1.0
        if !isFilm, let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: scenePass) {
            encoder.label = "ToonRenderer scene"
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
            encoder.setDepthStencilState(sceneDepthState)
            // glTF and Blender use counter-clockwise front faces in right-handed space.
            encoder.setFrontFacing(.counterClockwise)

            encoder.setFragmentBytes(&kestrel, length: MemoryLayout<KestrelFrame>.stride, index: 3)
            encoder.setFragmentBytes(&waves, length: MemoryLayout<KestrelWave>.stride * waves.count, index: 4)
            if isRealistic, settings.sky.isVisible,
               var inverse = frame.viewProjection.inverted() {
                encoder.setRenderPipelineState(skyPipeline)
                encoder.setCullMode(.none)
                encoder.setFragmentBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: 1)
                encoder.setFragmentBytes(&inverse, length: MemoryLayout<Mat4>.stride, index: 5)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            }

            if !isToon {
                encoder.setRenderPipelineState(isRealistic ? realisticPipeline : clayPipeline)
                encoder.setFragmentTexture(skyLut, index: 5)
                encoder.setFragmentSamplerState(skySampler, index: 2)
                encoder.setCullMode(.back)
                encoder.setFragmentTexture(shadowMap, index: 0)
                encoder.setFragmentSamplerState(shadowSampler, index: 0)
                encoder.setFragmentSamplerState(wrapSampler, index: 1)
                drawSurfaces(scene, meshes: gpuMeshes, frame: &frame, encoder: encoder)
            } else {
                // Toon pass 1: outline hull (back faces only, pushed out along the normal).
                encoder.setRenderPipelineState(outlinePipeline)
                encoder.setCullMode(.front)
                for instance in scene.instances {
                    guard instance.meshIndex >= 0, instance.meshIndex < gpuMeshes.count else { continue }
                    let normalMatrix = instance.worldMatrix.normalMatrix()
                    // The hull would fill the holes of a cut-out picture with ink.
                    for gpuPrimitive in gpuMeshes[instance.meshIndex] {
                        let index = gpuPrimitive.materialIndex
                        let ownPictures = !scene.materials.indices.contains(index)
                            || scene.materials[index].texture == nil
                        if gpuPrimitive.hasCutouts, ownPictures { continue }
                        var object = ObjectUniforms(
                            model: instance.worldMatrix,
                            normalMatrix: normalMatrix,
                            baseColor: SIMD4<Float>(1, 1, 1, 0),
                            materialParams: SIMD4<Float>(0, 0, 0, 0),
                            emissive: SIMD4<Float>(0, 0, 0, 0)
                        )
                        encoder.setVertexBuffer(gpuPrimitive.vertexBuffer, offset: 0, index: 0)
                        encoder.setVertexBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: 1)
                        encoder.setVertexBytes(&object, length: MemoryLayout<ObjectUniforms>.stride, index: 2)
                        encoder.drawIndexedPrimitives(
                            type: .triangle,
                            indexCount: gpuPrimitive.indexCount,
                            indexType: .uint32,
                            indexBuffer: gpuPrimitive.indexBuffer,
                            indexBufferOffset: 0
                        )
                    }
                }

                // Toon pass 2: cel-shaded surfaces.
                encoder.setRenderPipelineState(toonPipeline)
                encoder.setFragmentSamplerState(wrapSampler, index: 1)
                encoder.setCullMode(.back)
                for instance in scene.instances {
                    guard instance.meshIndex >= 0, instance.meshIndex < gpuMeshes.count else { continue }
                    let normalMatrix = instance.worldMatrix.normalMatrix()
                    for gpuPrimitive in gpuMeshes[instance.meshIndex] {
                        let material: Material
                        if gpuPrimitive.materialIndex >= 0, gpuPrimitive.materialIndex < scene.materials.count {
                            material = scene.materials[gpuPrimitive.materialIndex]
                        } else {
                            material = MetalRenderer.fallbackMaterial
                        }
                        let base = material.baseColor
                        var object = ObjectUniforms(
                            model: instance.worldMatrix,
                            normalMatrix: normalMatrix,
                            baseColor: SIMD4<Float>(base.x, base.y, base.z, base.w),
                            materialParams: SIMD4<Float>(0, 0, 0, 0),
                            emissive: SIMD4<Float>(0, 0, 0, 0)
                        )
                        bindSurface(of: gpuPrimitive, material: material, object: &object, encoder: encoder)
                        encoder.setVertexBuffer(gpuPrimitive.vertexBuffer, offset: 0, index: 0)
                        encoder.setVertexBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: 1)
                        encoder.setVertexBytes(&object, length: MemoryLayout<ObjectUniforms>.stride, index: 2)
                        encoder.setFragmentBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: 1)
                        encoder.drawIndexedPrimitives(
                            type: .triangle,
                            indexCount: gpuPrimitive.indexCount,
                            indexType: .uint32,
                            indexBuffer: gpuPrimitive.indexBuffer,
                            indexBufferOffset: 0
                        )
                    }
                }
            }
            encoder.endEncoding()
        }

        let filmPicture = isFilm ? try encodeFilm(
            commandBuffer: commandBuffer, scene: scene, camera: camera, frame: &frame, kestrel: &kestrel,
            waves: &waves, sceneDepth: sceneDepth, keepsDepth: stack != nil) : nil

        func fullScreenPass(
            _ label: String,
            into pass: MTLRenderPassDescriptor,
            pipeline: MTLRenderPipelineState,
            texture: MTLTexture
        ) {
            guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
            encoder.label = label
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
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: 1)
            encoder.setFragmentTexture(texture, index: 0)
            encoder.setFragmentSamplerState(linearSampler, index: 0)
            if let filmPicture {
                encoder.setFragmentTexture(filmPicture.glow, index: 1)
                encoder.setFragmentSamplerState(filmPicture.look.glowSampler, index: 1)
            }
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
        }

        // Pass 3: post (depth of field for clay, pass-through for toon).
        guard let stack else {
            fullScreenPass(
                "ToonRenderer post", into: targetPass, pipeline: filmPicture?.look.printPipeline ?? postPipeline,
                texture: filmPicture?.image ?? sceneColor)
            return
        }

        // With shaders: post off-screen, run the stack, copy into the target.
        let stackPass = MTLRenderPassDescriptor()
        stackPass.colorAttachments[0].texture = stack.source
        stackPass.colorAttachments[0].loadAction = .dontCare
        stackPass.colorAttachments[0].storeAction = .store
        fullScreenPass(
            "ToonRenderer post", into: stackPass, pipeline: filmPicture?.look.stackPrintPipeline ?? stackPostPipeline,
            texture: filmPicture?.image ?? sceneColor)
        guard let (shaded, problem) = stack.encoder.encode(
            shaders,
            commandBuffer: commandBuffer,
            source: stack.source,
            scratch: stack.scratch,
            scene: .init(
                depth: sceneDepth,
                view: ShaderSceneView(
                    camera: camera, aspect: Float(width) / Float(height), bounds: scene.bounds)),
            frame: settings.shaderFrame,
            time: settings.time
        ) else {
            throw MetalRendererError.pipelineCreationFailed("could not encode the shader stack")
        }
        TwoDShaderPipeline.setLastError(problem)
        fullScreenPass(
            "ToonRenderer shader copy", into: targetPass, pipeline: copyPipeline, texture: shaded)
    }

    // MARK: - Film look

    private struct FilmPicture {
        let look: FilmLook
        let image: MTLTexture
        let glow: MTLTexture
    }

    /// Draws the scene in the film look up to the final color step, which
    /// runs in place of the post pass.
    private func encodeFilm(
        commandBuffer: MTLCommandBuffer, scene: Scene, camera: OrbitCamera, frame: inout FrameUniforms,
        kestrel: inout KestrelFrame, waves: inout [KestrelWave], sceneDepth: MTLTexture, keepsDepth: Bool
    ) throws -> FilmPicture {
        let look = try film ?? FilmLook(
            device: device, library: library, targetFormat: colorPixelFormat,
            stackFormat: MetalRenderer.stackPixelFormat)
        film = look
        // Shaders read the depth pixel for pixel, so with them the size stays.
        let size = keepsDepth ? (width: sceneDepth.width, height: sceneDepth.height)
            : filmQuality.shadingSize(width: sceneDepth.width, height: sceneDepth.height)
        let targets = try look.targets(width: size.width, height: size.height)
        let viewport = frame.viewport
        frame.viewport = SIMD4(
            Float(size.width), Float(size.height), 1 / Float(size.width), 1 / Float(size.height))
        defer { frame.viewport = viewport }
        let domeMaps = try look.domeMaps(filmQuality)
        let meshes = try filmMeshes()
        let region = FilmLook.Region(bounds: scene.bounds, camera: camera)
        let view = frame.viewProjection
        var inverseView = view.inverted() ?? .identity
        frame.lightViewProjection = region.matrix(toward: settings.lightDirection.normalized())
        var uniforms = FilmUniforms()

        func encoder(_ label: String, _ pass: MTLRenderPassDescriptor) throws -> MTLRenderCommandEncoder {
            guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else {
                throw MetalRendererError.pipelineCreationFailed("could not encode the film pass '\(label)'")
            }
            encoder.label = "ToonRenderer film \(label)"
            return encoder
        }
        func depthPass(_ texture: MTLTexture) -> MTLRenderPassDescriptor {
            let pass = MTLRenderPassDescriptor()
            pass.depthAttachment.texture = texture
            pass.depthAttachment.loadAction = .clear
            pass.depthAttachment.storeAction = .store
            pass.depthAttachment.clearDepth = 1
            return pass
        }
        func picturePass(
            _ label: String, from source: MTLTexture, into target: MTLTexture,
            pipeline: MTLRenderPipelineState, load: MTLLoadAction = .dontCare
        ) throws {
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = target
            pass.colorAttachments[0].loadAction = load
            pass.colorAttachments[0].storeAction = .store
            pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            let encoder = try encoder(label, pass)
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: 1)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<FilmUniforms>.stride, index: 6)
            encoder.setFragmentTexture(source, index: 0)
            encoder.setFragmentSamplerState(linearSampler, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
        }

        let keyEncoder = try encoder("key shadow", depthPass(shadowMap))
        keyEncoder.setDepthStencilState(shadowDepthState)
        keyEncoder.setCullMode(.none)
        keyEncoder.setRenderPipelineState(shadowPipeline)
        drawShapes(scene, meshes: meshes, frame: frame, encoder: keyEncoder)
        keyEncoder.endEncoding()

        let passes = filmQuality.passes
        for pass in 0..<passes {
            uniforms = FilmLook.uniforms(
                settings: settings, region: region, keyMapSize: shadowMapSize, quality: filmQuality,
                pass: pass, hasFocus: camera.dofEnabled)
            let dome = FilmLook.domeDirections(count: filmQuality.domeLights, pass: pass, passes: passes).map {
                FilmDomeLight(viewProjection: region.matrix(toward: $0), direction: SIMD4($0.x, $0.y, $0.z, 0))
            }
            guard let domeBuffer = device.makeBuffer(
                bytes: dome, length: MemoryLayout<FilmDomeLight>.stride * dome.count, options: .storageModeShared)
            else { throw MetalRendererError.bufferCreationFailed("film lights") }

            let domePass = depthPass(domeMaps)
            domePass.renderTargetArrayLength = dome.count
            let domeEncoder = try encoder("soft lights", domePass)
            domeEncoder.setDepthStencilState(shadowDepthState)
            domeEncoder.setCullMode(.none)
            domeEncoder.setRenderPipelineState(look.domePipeline)
            domeEncoder.setVertexBuffer(domeBuffer, offset: 0, index: 7)
            // Nobody sees the corners of a rough shape in light this soft.
            drawShapes(
                scene, meshes: filmQuality == .final ? meshes : gpuMeshes, frame: frame,
                encoder: domeEncoder, copies: dome.count)
            domeEncoder.endEncoding()

            let jitter = FilmLook.jitter(pass: pass)
            frame.viewProjection = Mat4.translation(
                Vec3(jitter.x * 2 * frame.viewport.z, jitter.y * 2 * frame.viewport.w, 0)) * view

            let scenePass = depthPass(targets.depth)
            scenePass.colorAttachments[0].texture = targets.color
            scenePass.colorAttachments[0].resolveTexture = targets.resolved
            scenePass.colorAttachments[0].loadAction = .clear
            scenePass.colorAttachments[0].storeAction = .multisampleResolve
            scenePass.depthAttachment.storeAction = .dontCare
            if keepsDepth, pass == 0 {
                scenePass.depthAttachment.resolveTexture = sceneDepth
                scenePass.depthAttachment.storeAction = .multisampleResolve
            }
            let sceneEncoder = try encoder("scene", scenePass)
            sceneEncoder.setDepthStencilState(sceneDepthState)
            sceneEncoder.setFrontFacing(.counterClockwise)
            sceneEncoder.setFragmentBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: 1)
            sceneEncoder.setFragmentBytes(&kestrel, length: MemoryLayout<KestrelFrame>.stride, index: 3)
            sceneEncoder.setFragmentBytes(&waves, length: MemoryLayout<KestrelWave>.stride * waves.count, index: 4)
            sceneEncoder.setFragmentBytes(&inverseView, length: MemoryLayout<Mat4>.stride, index: 5)
            sceneEncoder.setFragmentBytes(&uniforms, length: MemoryLayout<FilmUniforms>.stride, index: 6)
            sceneEncoder.setFragmentBuffer(domeBuffer, offset: 0, index: 7)
            sceneEncoder.setRenderPipelineState(look.backdropPipeline)
            sceneEncoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            sceneEncoder.setRenderPipelineState(look.surfacePipeline)
            sceneEncoder.setFragmentTexture(shadowMap, index: 0)
            sceneEncoder.setFragmentTexture(domeMaps, index: 6)
            sceneEncoder.setFragmentSamplerState(shadowSampler, index: 0)
            sceneEncoder.setFragmentSamplerState(wrapSampler, index: 1)
            sceneEncoder.setFragmentSamplerState(look.depthSampler, index: 3)
            drawSurfaces(scene, meshes: meshes, frame: &frame, encoder: sceneEncoder)
            sceneEncoder.endEncoding()

            if passes > 1 {
                try picturePass(
                    "average", from: targets.resolved, into: targets.sum, pipeline: look.addPipeline,
                    load: pass == 0 ? .clear : .load)
            }
        }
        frame.viewProjection = view

        try picturePass(
            "lens", from: passes > 1 ? targets.sum : targets.resolved, into: targets.lens,
            pipeline: look.lensPipeline)
        try picturePass("glow", from: targets.lens, into: targets.glow, pipeline: look.glowPipeline)
        if targets.glow.mipmapLevelCount > 1, let blit = commandBuffer.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: targets.glow)
            blit.endEncoding()
        }
        return FilmPicture(look: look, image: targets.lens, glow: targets.glow)
    }
}
#endif
