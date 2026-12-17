#if canImport(Metal)
import Foundation
import Metal
import ToonCore

public enum MetalRendererError: Error, LocalizedError {
    case shaderCompilationFailed(String)
    case missingShaderFunction(String)
    case pipelineCreationFailed(String)
    case bufferCreationFailed(String)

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
        }
    }
}

/// Art direction knobs for the toon look.
public struct ToonStyle: Equatable, Sendable {
    /// How far the outline hull is pushed out, in world units.
    public var outlineWidth: Float
    /// Strength of the rim light (0 turns it off).
    public var rimStrength: Float
    /// Rim sharpness; bigger values keep the rim thinner.
    public var rimPower: Float
    /// Unit vector that points from the scene toward the key light.
    public var lightDirection: Vec3

    public init(
        outlineWidth: Float = 0.018,
        rimStrength: Float = 0.30,
        rimPower: Float = 2.5,
        lightDirection: Vec3 = Vec3(-0.45, 0.8, 0.55).normalized()
    ) {
        self.outlineWidth = outlineWidth
        self.rimStrength = rimStrength
        self.rimPower = rimPower
        self.lightDirection = lightDirection.normalized()
    }
}

/// Per-vertex data uploaded to the GPU. Layout matches `struct Vertex` in MSL:
/// two float3 values, 32 bytes stride, 16-byte alignment.
struct GPUVertex {
    var position: SIMD3<Float>
    var normal: SIMD3<Float>
}

/// Per-frame uniforms. Layout matches `struct FrameUniforms` in MSL.
struct FrameUniforms {
    var viewProjection: Mat4
    var cameraPosition: SIMD4<Float>
    var lightDirection: SIMD4<Float>
    var shade: SIMD4<Float>
}

/// Per-draw uniforms. Layout matches `struct ObjectUniforms` in MSL.
struct ObjectUniforms {
    var model: Mat4
    var normalMatrix: Mat4
    var baseColor: SIMD4<Float>
}

private struct GPUPrimitive {
    let vertexBuffer: MTLBuffer
    let indexBuffer: MTLBuffer
    let indexCount: Int
    let materialIndex: Int
}

/// Draws a `Scene` with toon shading and inverted-hull outlines.
///
/// The same `encode` call is used for the on-screen view and the off-screen
/// frame export, so the window and the PNG have the same look.
public final class MetalRenderer {
    public let device: MTLDevice
    public let colorPixelFormat: MTLPixelFormat
    public let depthPixelFormat: MTLPixelFormat = .depth32Float
    /// Sky color. Values are written as-is (sRGB), like the PNG bytes.
    public let clearColor = MTLClearColor(red: 0.58, green: 0.77, blue: 0.93, alpha: 1.0)
    public let scene: Scene
    public var style: ToonStyle

    private let toonPipeline: MTLRenderPipelineState
    private let outlinePipeline: MTLRenderPipelineState
    private let depthState: MTLDepthStencilState
    private let gpuMeshes: [[GPUPrimitive]]

    public init(
        device: MTLDevice,
        scene: Scene,
        style: ToonStyle = ToonStyle(),
        colorPixelFormat: MTLPixelFormat = .bgra8Unorm
    ) throws {
        self.device = device
        self.scene = scene
        self.style = style
        self.colorPixelFormat = colorPixelFormat

        let library: MTLLibrary
        do {
            library = try device.makeLibrary(source: ToonShaders.source, options: nil)
        } catch {
            throw MetalRendererError.shaderCompilationFailed(String(describing: error))
        }

        func function(_ name: String) throws -> MTLFunction {
            guard let function = library.makeFunction(name: name) else {
                throw MetalRendererError.missingShaderFunction(name)
            }
            return function
        }

        func makePipeline(vertexName: String, fragmentName: String) throws -> MTLRenderPipelineState {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.label = "\(vertexName) + \(fragmentName)"
            descriptor.vertexFunction = try function(vertexName)
            descriptor.fragmentFunction = try function(fragmentName)
            descriptor.colorAttachments[0].pixelFormat = colorPixelFormat
            descriptor.depthAttachmentPixelFormat = depthPixelFormat
            do {
                return try device.makeRenderPipelineState(descriptor: descriptor)
            } catch {
                throw MetalRendererError.pipelineCreationFailed(String(describing: error))
            }
        }

        self.toonPipeline = try makePipeline(vertexName: "toon_vertex", fragmentName: "toon_fragment")
        self.outlinePipeline = try makePipeline(vertexName: "outline_vertex", fragmentName: "outline_fragment")

        let depthDescriptor = MTLDepthStencilDescriptor()
        depthDescriptor.label = "Toon depth"
        depthDescriptor.depthCompareFunction = .lessEqual
        depthDescriptor.isDepthWriteEnabled = true
        guard let depthState = device.makeDepthStencilState(descriptor: depthDescriptor) else {
            throw MetalRendererError.pipelineCreationFailed("could not create depth state")
        }
        self.depthState = depthState

        var builtMeshes: [[GPUPrimitive]] = []
        for mesh in scene.meshes {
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
                            normal: SIMD3<Float>(n.x, n.y, n.z)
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
                        materialIndex: primitive.materialIndex
                    )
                )
            }
            builtMeshes.append(primitives)
        }
        self.gpuMeshes = builtMeshes
    }

    /// Encodes all draw calls into an open render command encoder.
    /// The caller sets the viewport, presents or stores the target, and ends
    /// the encoder.
    public func encode(into encoder: MTLRenderCommandEncoder, camera: OrbitCamera, aspect: Float) {
        let eye = camera.position()
        let light = style.lightDirection.normalized()
        var frame = FrameUniforms(
            viewProjection: camera.viewProjectionMatrix(aspect: aspect),
            cameraPosition: SIMD4<Float>(eye.x, eye.y, eye.z, 1),
            lightDirection: SIMD4<Float>(light.x, light.y, light.z, 0),
            shade: SIMD4<Float>(style.outlineWidth, style.rimStrength, style.rimPower, 0)
        )

        encoder.setDepthStencilState(depthState)
        // glTF and Blender use counter-clockwise front faces in right-handed space.
        encoder.setFrontFacing(.counterClockwise)

        // Pass 1: outline hull (back faces only, pushed out along the normal).
        encoder.setRenderPipelineState(outlinePipeline)
        encoder.setCullMode(.front)
        for instance in scene.instances {
            guard instance.meshIndex >= 0, instance.meshIndex < gpuMeshes.count else { continue }
            let normalMatrix = instance.worldMatrix.normalMatrix()
            for gpuPrimitive in gpuMeshes[instance.meshIndex] {
                var object = ObjectUniforms(
                    model: instance.worldMatrix,
                    normalMatrix: normalMatrix,
                    baseColor: SIMD4<Float>(1, 1, 1, 0)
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

        // Pass 2: cel-shaded surfaces.
        encoder.setRenderPipelineState(toonPipeline)
        encoder.setCullMode(.back)
        let fallbackMaterial = Material(name: "Default", baseColor: Vec4(1, 1, 1, 1))
        for instance in scene.instances {
            guard instance.meshIndex >= 0, instance.meshIndex < gpuMeshes.count else { continue }
            let normalMatrix = instance.worldMatrix.normalMatrix()
            for gpuPrimitive in gpuMeshes[instance.meshIndex] {
                let material: Material
                if gpuPrimitive.materialIndex >= 0, gpuPrimitive.materialIndex < scene.materials.count {
                    material = scene.materials[gpuPrimitive.materialIndex]
                } else {
                    material = fallbackMaterial
                }
                let base = material.baseColor
                var object = ObjectUniforms(
                    model: instance.worldMatrix,
                    normalMatrix: normalMatrix,
                    baseColor: SIMD4<Float>(base.x, base.y, base.z, base.w)
                )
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
}
#endif
