import Foundation

/// A ray in world space used for viewport picking.
public struct ViewportRay: Equatable, Sendable {
    public var origin: Vec3
    public var direction: Vec3

    public init(origin: Vec3, direction: Vec3) {
        self.origin = origin
        self.direction = direction
    }
}

/// What the mouse hit in the viewport.
public struct ViewportPick: Equatable, Sendable {
    /// Index into `Scene.instances`.
    public var instanceIndex: Int
    public var instanceName: String
    public var meshIndex: Int
    /// Distance along the ray from the camera.
    public var distance: Float
    public var worldPoint: Vec3

    public init(instanceIndex: Int, instanceName: String, meshIndex: Int, distance: Float, worldPoint: Vec3) {
        self.instanceIndex = instanceIndex
        self.instanceName = instanceName
        self.meshIndex = meshIndex
        self.distance = distance
        self.worldPoint = worldPoint
    }
}

/// CPU ray casting and drag math for the viewport.
public enum ViewportMath {
    /// Builds a world-space ray through a point in the view.
    /// `normalizedX` and `normalizedY` are 0...1 with (0, 0) at the top-left.
    public static func ray(
        normalizedX: Float,
        normalizedY: Float,
        camera: OrbitCamera,
        aspect: Float
    ) -> ViewportRay {
        let eye = camera.position()
        let forward = (camera.target - eye).normalized()
        let worldUp = Vec3(0, 1, 0)
        var right = forward.cross(worldUp).normalized()
        if right.lengthSquared < 1e-8 {
            right = Vec3(1, 0, 0)
        }
        let up = right.cross(forward).normalized()
        let ndcX = normalizedX * 2 - 1
        let ndcY = 1 - normalizedY * 2
        let tanHalf = tan(camera.fovY * 0.5)
        let direction = (
            forward
                + right * (ndcX * max(aspect, 0.0001) * tanHalf)
                + up * (ndcY * tanHalf)
        ).normalized()
        return ViewportRay(origin: eye, direction: direction)
    }

    /// Returns the nearest mesh hit under the view point, or nil.
    public static func pick(
        scene: Scene,
        camera: OrbitCamera,
        aspect: Float,
        normalizedX: Float,
        normalizedY: Float
    ) -> ViewportPick? {
        let ray = ray(normalizedX: normalizedX, normalizedY: normalizedY, camera: camera, aspect: aspect)
        var best: ViewportPick?
        for (instanceIndex, instance) in scene.instances.enumerated() {
            guard instance.meshIndex >= 0, instance.meshIndex < scene.meshes.count else { continue }
            guard let inverse = instance.worldMatrix.inverted() else { continue }
            let localOrigin = inverse.transformPoint(ray.origin)
            let localDirection = inverse.transformDirection(ray.direction)
            let mesh = scene.meshes[instance.meshIndex]
            for primitive in mesh.primitives {
                let positions = primitive.positions
                let indices = primitive.indices
                guard positions.count >= 3, indices.count >= 3 else { continue }
                var index = 0
                while index + 2 < indices.count {
                    let i0 = Int(indices[index])
                    let i1 = Int(indices[index + 1])
                    let i2 = Int(indices[index + 2])
                    index += 3
                    guard i0 < positions.count, i1 < positions.count, i2 < positions.count else { continue }
                    if let t = intersectTriangle(
                        origin: localOrigin,
                        direction: localDirection,
                        a: positions[i0],
                        b: positions[i1],
                        c: positions[i2]
                    ), t > 0 {
                        if best == nil || t < best!.distance {
                            best = ViewportPick(
                                instanceIndex: instanceIndex,
                                instanceName: instance.name,
                                meshIndex: instance.meshIndex,
                                distance: t,
                                worldPoint: ray.origin + ray.direction * t
                            )
                        }
                    }
                }
            }
        }
        return best
    }

    /// Möller-Trumbore ray/triangle test. Returns the ray distance or nil.
    public static func intersectTriangle(
        origin: Vec3,
        direction: Vec3,
        a: Vec3,
        b: Vec3,
        c: Vec3
    ) -> Float? {
        let epsilon: Float = 1e-7
        let edge1 = b - a
        let edge2 = c - a
        let p = direction.cross(edge2)
        let det = edge1.dot(p)
        if abs(det) < epsilon { return nil }
        let invDet = 1 / det
        let tvec = origin - a
        let u = tvec.dot(p) * invDet
        if u < 0 || u > 1 { return nil }
        let q = tvec.cross(edge1)
        let v = direction.dot(q) * invDet
        if v < 0 || u + v > 1 { return nil }
        let t = edge2.dot(q) * invDet
        return t
    }

    /// World-space move for a screen drag in Move mode. `deltaX` is right and
    /// `deltaY` is down, in view points. `distance` is the distance from the
    /// camera to the selected item.
    public static func dragTranslation(
        deltaX: Float,
        deltaY: Float,
        camera: OrbitCamera,
        viewportHeight: Float,
        distance: Float
    ) -> Vec3 {
        let height = max(viewportHeight, 1)
        let eye = camera.position()
        let forward = (camera.target - eye).normalized()
        let worldUp = Vec3(0, 1, 0)
        var right = forward.cross(worldUp).normalized()
        if right.lengthSquared < 1e-8 {
            right = Vec3(1, 0, 0)
        }
        let up = right.cross(forward).normalized()
        let worldPerPoint = 2 * max(distance, 0.01) * tan(camera.fovY * 0.5) / height
        return right * (deltaX * worldPerPoint) - up * (deltaY * worldPerPoint)
    }

    /// Euler rotation change in degrees for a screen drag in Rotate mode.
    /// Horizontal drag turns around Y; vertical drag turns around X.
    public static func dragRotation(deltaX: Float, deltaY: Float, sensitivity: Float = 0.5) -> Vec3 {
        Vec3(-deltaY * sensitivity, deltaX * sensitivity, 0)
    }
}
