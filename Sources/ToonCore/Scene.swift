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

/// A surface material. Colors are linear RGB, as glTF stores them.
public struct Material: Equatable, Sendable, Codable {
    public var name: String
    public var baseColor: Vec4
    /// glTF `roughnessFactor`. The clay default is 0.62 (MAT_Sakerton_Clay).
    public var roughness: Float
    /// glTF `emissiveFactor` (linear RGB). Used for lamp glow and eyes.
    public var emissive: Vec3

    public init(name: String, baseColor: Vec4, roughness: Float = 0.62, emissive: Vec3 = .zero) {
        self.name = name
        self.baseColor = baseColor
        self.roughness = roughness
        self.emissive = emissive
    }
}

/// One triangle-list primitive of a mesh.
public struct MeshPrimitive: Equatable, Sendable {
    public var name: String
    public var positions: [Vec3]
    public var normals: [Vec3]
    public var indices: [UInt32]
    public var materialIndex: Int

    public init(name: String, positions: [Vec3], normals: [Vec3], indices: [UInt32], materialIndex: Int) {
        self.name = name
        self.positions = positions
        self.normals = normals
        self.indices = indices
        self.materialIndex = materialIndex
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

    public init(name: String, meshIndex: Int, worldMatrix: Mat4) {
        self.name = name
        self.meshIndex = meshIndex
        self.worldMatrix = worldMatrix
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

    public init(
        name: String,
        materials: [Material],
        meshes: [Mesh],
        instances: [MeshInstance],
        camera: CameraDescription?,
        bounds: AABB
    ) {
        self.name = name
        self.materials = materials
        self.meshes = meshes
        self.instances = instances
        self.camera = camera
        self.bounds = bounds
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
