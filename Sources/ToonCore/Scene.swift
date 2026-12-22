import Foundation

/// Axis-aligned bounding box.
public struct AABB: Equatable, Sendable {
    public var min: Vec3
    public var max: Vec3

    public init(min: Vec3, max: Vec3) {
        self.min = min
        self.max = max
    }

    public static let empty = AABB(
        min: Vec3(.greatestFiniteMagnitude, .greatestFiniteMagnitude, .greatestFiniteMagnitude),
        max: Vec3(-.greatestFiniteMagnitude, -.greatestFiniteMagnitude, -.greatestFiniteMagnitude)
    )

    public var isEmpty: Bool {
        min.x > max.x || min.y > max.y || min.z > max.z
    }

    public var center: Vec3 {
        isEmpty ? .zero : (min + max) * 0.5
    }

    public var size: Vec3 {
        isEmpty ? .zero : max - min
    }

    public mutating func expand(_ point: Vec3) {
        min = min.min(point)
        max = max.max(point)
    }
}

/// Something that lies over a material, from the Kestrel engine's shaders.
public enum SurfaceEffect: String, CaseIterable, Codable, Sendable {
    /// Snow settles on the parts that face up.
    case snow
    /// Moving waves with foam and reflections.
    case water
}

/// What a material looked like before a library texture recolored it.
public struct MaterialFinish: Equatable, Sendable, Codable {
    public var baseColor: Vec4
    public var roughness: Float
    public var metallic: Float?
}

/// A surface material. Colors are linear RGB, as glTF stores them.
public struct Material: Equatable, Sendable, Codable {
    /// `texture` value that hides the model's own pictures.
    public static let noTexture = "none"

    public var name: String
    public var baseColor: Vec4
    /// glTF `roughnessFactor`. The clay default is 0.62 (MAT_Sakerton_Clay).
    public var roughness: Float
    /// glTF `emissiveFactor` (linear RGB). Used for lamp glow and eyes.
    public var emissive: Vec3
    /// 0 = not metal, 1 = metal. nil means 0. Used by the realistic and film looks.
    public var metallic: Float?
    /// nil shows the model's own pictures, `noTexture` shows none, and any
    /// other value is the id of a library texture.
    public var texture: String?
    /// Size of the library texture or of the waves; nil means 1.
    public var textureScale: Float?
    public var effect: SurfaceEffect?
    /// How much of `effect` to show, 0...1; nil means 0.6.
    public var effectAmount: Float?
    /// Kept while a library texture is shown, to return to afterwards.
    public var ownFinish: MaterialFinish?

    public init(name: String, baseColor: Vec4, roughness: Float = 0.62, emissive: Vec3 = .zero) {
        self.name = name
        self.baseColor = baseColor
        self.roughness = roughness
        self.emissive = emissive
    }

    /// Goes back to the model's own pictures, or to none, in the colors the
    /// material had before a library texture.
    public mutating func removeLibraryTexture(showingModelPictures: Bool) {
        texture = showingModelPictures ? nil : Self.noTexture
        guard let own = ownFinish else { return }
        baseColor = own.baseColor
        roughness = own.roughness
        metallic = own.metallic
        ownFinish = nil
    }

    /// Shows a library texture in its usual colors. Does nothing when it is
    /// already shown, so a color chosen for it stays.
    public mutating func apply(_ libraryTexture: LibraryTexture) {
        guard texture != libraryTexture.id else { return }
        if ownFinish == nil {
            ownFinish = MaterialFinish(baseColor: baseColor, roughness: roughness, metallic: metallic)
        }
        texture = libraryTexture.id
        let tint = libraryTexture.tintColor
        baseColor = Vec4(tint.x, tint.y, tint.z, baseColor.w)
        roughness = 1
        metallic = nil
    }
}

/// One vertex's skin binding: up to four joint indices and their weights.
public struct SkinInfluence: Codable, Equatable, Sendable {
    public var joints: SIMD4<UInt16>
    public var weights: Vec4

    public init(joints: SIMD4<UInt16>, weights: Vec4) {
        self.joints = joints
        self.weights = weights
    }

    private enum CodingKeys: String, CodingKey {
        case joints
        case weights
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let joints = try container.decode([UInt16].self, forKey: .joints)
        guard joints.count == 4 else {
            throw DecodingError.dataCorruptedError(
                forKey: .joints,
                in: container,
                debugDescription: "skin influence must contain exactly four joint indices"
            )
        }
        self.joints = SIMD4(joints[0], joints[1], joints[2], joints[3])
        weights = try container.decode(Vec4.self, forKey: .weights)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode([joints.x, joints.y, joints.z, joints.w], forKey: .joints)
        try container.encode(weights, forKey: .weights)
    }
}

/// One triangle-list primitive of a mesh.
public struct MeshPrimitive: Equatable, Sendable {
    public var name: String
    public var positions: [Vec3]
    public var normals: [Vec3]
    public var indices: [UInt32]
    public var materialIndex: Int
    /// Per-vertex skin binding, or nil for a static mesh.
    public var skinInfluences: [SkinInfluence]?
    /// Texture coordinates (0, 0 = top left of the picture), one per vertex,
    /// or empty when the model has none.
    public var uvs: [SIMD2<Float>]
    /// Pictures the model wraps around this part.
    public var maps: SurfaceMaps?
    /// Positions and normals before posing, so library textures stay put on
    /// a character that moves. nil means the mesh is not posed.
    public var restPositions: [Vec3]?
    public var restNormals: [Vec3]?

    public init(
        name: String,
        positions: [Vec3],
        normals: [Vec3],
        indices: [UInt32],
        materialIndex: Int,
        skinInfluences: [SkinInfluence]? = nil,
        uvs: [SIMD2<Float>] = [],
        maps: SurfaceMaps? = nil
    ) {
        self.name = name
        self.positions = positions
        self.normals = normals
        self.indices = indices
        self.materialIndex = materialIndex
        self.skinInfluences = skinInfluences
        self.uvs = uvs
        self.maps = maps
    }
}

public struct Mesh: Equatable, Sendable {
    public var name: String
    public var primitives: [MeshPrimitive]

    public init(name: String, primitives: [MeshPrimitive]) {
        self.name = name
        self.primitives = primitives
    }
}

/// A mesh placed in the world by a node transform.
public struct MeshInstance: Equatable, Sendable {
    public var name: String
    public var meshIndex: Int
    public var worldMatrix: Mat4
    /// Index into `Scene.skeletons` when this mesh is skinned.
    public var skinIndex: Int?

    public init(name: String, meshIndex: Int, worldMatrix: Mat4, skinIndex: Int? = nil) {
        self.name = name
        self.meshIndex = meshIndex
        self.worldMatrix = worldMatrix
        self.skinIndex = skinIndex
    }
}

/// A skeleton loaded from a rigged `.glb`: joint hierarchy, rest local
/// transforms and inverse bind matrices.
public struct Skeleton: Equatable, Sendable {
    public var name: String
    public var jointNames: [String]
    /// Parent joint index for each joint, or nil for a root joint.
    public var parentIndices: [Int?]
    /// Rest local transform of each joint in the skeleton hierarchy.
    public var restLocalMatrices: [Mat4]
    /// Inverse bind matrix of each joint (bind pose space -> joint space).
    public var inverseBindMatrices: [Mat4]

    public init(
        name: String,
        jointNames: [String],
        parentIndices: [Int?],
        restLocalMatrices: [Mat4],
        inverseBindMatrices: [Mat4]
    ) {
        self.name = name
        self.jointNames = jointNames
        self.parentIndices = parentIndices
        self.restLocalMatrices = restLocalMatrices
        self.inverseBindMatrices = inverseBindMatrices
    }

    public var jointCount: Int {
        jointNames.count
    }

    private func worldMatrices(jointRotations: [Vec3]?) -> [Mat4] {
        let count = jointNames.count
        guard count > 0 else { return [] }
        var cache = [Mat4?](repeating: nil, count: count)

        func compute(_ index: Int, depth: Int) -> Mat4 {
            if let cached = cache[index] { return cached }
            guard depth < 512 else { return .identity }
            let rest = index < restLocalMatrices.count ? restLocalMatrices[index] : .identity
            let rotation: Vec3
            if let rotations = jointRotations, index < rotations.count {
                rotation = rotations[index]
            } else {
                rotation = .zero
            }
            var world = rest * Mat4.eulerRotation(degrees: rotation)
            if index < parentIndices.count,
               let parent = parentIndices[index],
               parent >= 0, parent < count, parent != index {
                world = compute(parent, depth: depth + 1) * world
            }
            cache[index] = world
            return world
        }

        return (0..<count).map { compute($0, depth: 0) }
    }

    /// Joint world matrices in the rest pose.
    public func restWorldMatrices() -> [Mat4] {
        worldMatrices(jointRotations: nil)
    }

    /// Skinning matrices for a pose. `jointRotations` are Euler angles in
    /// degrees applied around each joint's local rest axes.
    public func skinMatrices(jointRotations: [Vec3]) -> [Mat4] {
        let worlds = worldMatrices(jointRotations: jointRotations)
        return worlds.enumerated().map { index, world in
            let inverseBind = index < inverseBindMatrices.count ? inverseBindMatrices[index] : .identity
            return world * inverseBind
        }
    }
}

/// A perspective camera from the scene file. It looks down its local -Z axis.
public struct CameraDescription: Equatable, Sendable {
    public var name: String
    public var worldMatrix: Mat4
    public var yfov: Float
    public var znear: Float
    public var zfar: Float

    public init(name: String, worldMatrix: Mat4, yfov: Float, znear: Float, zfar: Float) {
        self.name = name
        self.worldMatrix = worldMatrix
        self.yfov = yfov
        self.znear = znear
        self.zfar = zfar
    }

    public var position: Vec3 {
        worldMatrix.translation
    }

    /// Unit vector the camera looks along (its local -Z axis in world space).
    public var forward: Vec3 {
        (-worldMatrix.transformDirection(Vec3(0, 0, 1))).normalized()
    }

    public var viewMatrix: Mat4 {
        worldMatrix.inverted() ?? .identity
    }

    public func projectionMatrix(aspect: Float) -> Mat4 {
        Mat4.perspective(fovY: yfov, aspect: aspect, near: znear, far: zfar)
    }
}

/// A flat draw command: one primitive, its world matrix and its material.
public struct DrawItem: Equatable, Sendable {
    public var instanceName: String
    public var model: Mat4
    public var normalMatrix: Mat4
    public var primitive: MeshPrimitive
    public var material: Material
}

/// A scene loaded from a `.glb` file: flat mesh instances, materials, one camera.
public struct Scene: Equatable, Sendable {
    public var name: String
    public var materials: [Material]
    public var meshes: [Mesh]
    public var instances: [MeshInstance]
    public var camera: CameraDescription?
    public var bounds: AABB
    /// Skeletons from rigged `.glb` files.
    public var skeletons: [Skeleton]

    public init(
        name: String,
        materials: [Material],
        meshes: [Mesh],
        instances: [MeshInstance],
        camera: CameraDescription?,
        bounds: AABB,
        skeletons: [Skeleton] = []
    ) {
        self.name = name
        self.materials = materials
        self.meshes = meshes
        self.instances = instances
        self.camera = camera
        self.bounds = bounds
        self.skeletons = skeletons
    }

    /// Flattens instances into per-primitive draw items, in scene order.
    public func drawItems() -> [DrawItem] {
        var items: [DrawItem] = []
        items.reserveCapacity(instances.count * 2)
        for instance in instances {
            guard instance.meshIndex >= 0, instance.meshIndex < meshes.count else { continue }
            let mesh = meshes[instance.meshIndex]
            let normalMatrix = instance.worldMatrix.normalMatrix()
            for primitive in mesh.primitives {
                let material: Material
                if primitive.materialIndex >= 0, primitive.materialIndex < materials.count {
                    material = materials[primitive.materialIndex]
                } else {
                    material = Material(name: "Default", baseColor: Vec4(1, 1, 1, 1))
                }
                items.append(
                    DrawItem(
                        instanceName: instance.name,
                        model: instance.worldMatrix,
                        normalMatrix: normalMatrix,
                        primitive: primitive,
                        material: material
                    )
                )
            }
        }
        return items
    }
}
