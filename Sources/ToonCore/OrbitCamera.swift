import Foundation

/// A perspective camera that orbits a target point. Used for the window view
/// and for frame export when the scene has no camera of its own.
public struct OrbitCamera: Equatable, Sendable {
    public var target: Vec3
    /// Horizontal angle in radians. 0 puts the camera on the +Z side.
    public var azimuth: Float
    /// Vertical angle in radians, clamped below straight up/down.
    public var elevation: Float
    public var distance: Float
    public var fovY: Float
    public var znear: Float
    public var zfar: Float
    /// Lens f-stop for depth of field. Smaller is blurrier (2.8 in the film).
    public var fstop: Float
    /// Focus distance in meters. nil focuses on the orbit target.
    public var focusDistance: Float?
    /// Turns depth of field on or off.
    public var dofEnabled: Bool

    public static let minDistance: Float = 0.05
    public static let maxDistance: Float = 2000
    public static let maxElevation: Float = 1.5

    public init(
        target: Vec3,
        azimuth: Float,
        elevation: Float,
        distance: Float,
        fovY: Float = 40 * .pi / 180,
        znear: Float = 0.05,
        zfar: Float = 500,
        fstop: Float = 2.8,
        focusDistance: Float? = nil,
        dofEnabled: Bool = true
    ) {
        self.target = target
        self.azimuth = azimuth
        self.elevation = min(max(elevation, -OrbitCamera.maxElevation), OrbitCamera.maxElevation)
        self.distance = min(max(distance, OrbitCamera.minDistance), OrbitCamera.maxDistance)
        self.fovY = fovY
        self.znear = znear
        self.zfar = zfar
        self.fstop = min(max(fstop, 0.5), 64)
        self.focusDistance = focusDistance
        self.dofEnabled = dofEnabled
    }

    /// Focus distance actually used: the explicit one, or the distance to
    /// the orbit target.
    public var resolvedFocusDistance: Float {
        if let focus = focusDistance, focus > 0, focus.isFinite {
            return focus
        }
        return distance
    }

    public func position() -> Vec3 {
        // Clamp here too, so setting `elevation` directly cannot flip the view.
        let el = min(max(elevation, -OrbitCamera.maxElevation), OrbitCamera.maxElevation)
        let cosElevation = cos(el)
        let offset = Vec3(
            cosElevation * sin(azimuth),
            sin(el),
            cosElevation * cos(azimuth)
        )
        return target + offset * distance
    }

    public func viewMatrix() -> Mat4 {
        Mat4.lookAt(eye: position(), target: target, up: Vec3(0, 1, 0))
    }

    public func projectionMatrix(aspect: Float) -> Mat4 {
        Mat4.perspective(fovY: fovY, aspect: max(aspect, 0.0001), near: znear, far: zfar)
    }

    public func viewProjectionMatrix(aspect: Float) -> Mat4 {
        projectionMatrix(aspect: aspect) * viewMatrix()
    }

    /// Orbits around the target. Deltas are in radians.
    public mutating func orbit(deltaAzimuth: Float, deltaElevation: Float) {
        azimuth += deltaAzimuth
        elevation = min(max(elevation + deltaElevation, -OrbitCamera.maxElevation), OrbitCamera.maxElevation)
    }

    /// Multiplies the orbit distance. A factor below 1 moves closer.
    public mutating func zoom(by factor: Float) {
        guard factor > 0, factor.isFinite else { return }
        distance = min(max(distance * factor, OrbitCamera.minDistance), OrbitCamera.maxDistance)
    }

    /// Makes an orbit camera that starts with exactly the view of a scene
    /// camera: same eye point and same look direction.
    public static func from(camera: CameraDescription, sceneCenter: Vec3) -> OrbitCamera {
        let eye = camera.position
        let forward = camera.forward
        let aimDistance = max(eye.distance(to: sceneCenter), 1)
        let target = eye + forward * aimDistance
        let offset = eye - target
        let orbitDistance = max(offset.length, OrbitCamera.minDistance)
        let elevation = asin(min(max(offset.y / orbitDistance, -1), 1))
        let azimuth = atan2(offset.x, offset.z)
        return OrbitCamera(
            target: target,
            azimuth: azimuth,
            elevation: elevation,
            distance: orbitDistance,
            fovY: camera.yfov,
            znear: camera.znear,
            zfar: camera.zfar
        )
    }

    /// A sensible three-quarter view for a scene without a camera.
    public static func defaultView(for bounds: AABB) -> OrbitCamera {
        let center = bounds.center
        let size = bounds.size
        let extent = max(size.x, max(size.y, size.z), 1)
        let distance = extent * 2.2
        return OrbitCamera(
            target: center,
            azimuth: 0.55,
            elevation: 0.22,
            distance: distance,
            fovY: 40 * .pi / 180,
            znear: 0.05,
            zfar: max(500, distance * 20)
        )
    }
}
