import Foundation

// Small, dependency-free math types for ToonCore.
// Matrices are column-major, the same layout as Metal's float4x4, and are
// right-handed with clip-space depth 0...1 (Metal and glTF conventions).

public struct Vec3: Equatable, Sendable, Codable {
    public var x: Float
    public var y: Float
    public var z: Float

    public init(_ x: Float, _ y: Float, _ z: Float) {
        self.x = x
        self.y = y
        self.z = z
    }

    public init(_ v: SIMD4<Float>) {
        self.init(v.x, v.y, v.z)
    }

    public static let zero = Vec3(0, 0, 0)
    public static let one = Vec3(1, 1, 1)
    public static let unitX = Vec3(1, 0, 0)
    public static let unitY = Vec3(0, 1, 0)
    public static let unitZ = Vec3(0, 0, 1)

    public subscript(index: Int) -> Float {
        get {
            switch index {
            case 0: return x
            case 1: return y
            default: return z
            }
        }
        set {
            switch index {
            case 0: x = newValue
            case 1: y = newValue
            default: z = newValue
            }
        }
    }

    public static func + (a: Vec3, b: Vec3) -> Vec3 {
        Vec3(a.x + b.x, a.y + b.y, a.z + b.z)
    }

    public static func - (a: Vec3, b: Vec3) -> Vec3 {
        Vec3(a.x - b.x, a.y - b.y, a.z - b.z)
    }

    public static prefix func - (v: Vec3) -> Vec3 {
        Vec3(-v.x, -v.y, -v.z)
    }

    public static func * (v: Vec3, s: Float) -> Vec3 {
        Vec3(v.x * s, v.y * s, v.z * s)
    }

    public static func * (s: Float, v: Vec3) -> Vec3 {
        Vec3(v.x * s, v.y * s, v.z * s)
    }

    public static func / (v: Vec3, s: Float) -> Vec3 {
        Vec3(v.x / s, v.y / s, v.z / s)
    }

    public static func += (a: inout Vec3, b: Vec3) {
        a = a + b
    }

    public func dot(_ other: Vec3) -> Float {
        x * other.x + y * other.y + z * other.z
    }

    public func cross(_ other: Vec3) -> Vec3 {
        Vec3(
            y * other.z - z * other.y,
            z * other.x - x * other.z,
            x * other.y - y * other.x
        )
    }

    public var lengthSquared: Float {
        x * x + y * y + z * z
    }

    public var length: Float {
        lengthSquared.squareRoot()
    }

    public func distance(to other: Vec3) -> Float {
        (self - other).length
    }

    /// Returns a unit-length vector. A zero-length vector stays zero.
    public func normalized() -> Vec3 {
        let len = length
        guard len > 1e-8 else { return .zero }
        return self / len
    }

    public func min(_ other: Vec3) -> Vec3 {
        Vec3(Swift.min(x, other.x), Swift.min(y, other.y), Swift.min(z, other.z))
    }

    public func max(_ other: Vec3) -> Vec3 {
        Vec3(Swift.max(x, other.x), Swift.max(y, other.y), Swift.max(z, other.z))
    }
}

public struct Vec4: Equatable, Sendable, Codable {
    public var x: Float
    public var y: Float
    public var z: Float
    public var w: Float

    public init(_ x: Float, _ y: Float, _ z: Float, _ w: Float) {
        self.x = x
        self.y = y
        self.z = z
        self.w = w
    }

    public init(_ v: Vec3, _ w: Float) {
        self.init(v.x, v.y, v.z, w)
    }

    public var xyz: Vec3 {
        Vec3(x, y, z)
    }
}

public struct Quaternion: Equatable, Sendable, Codable {
    public var x: Float
    public var y: Float
    public var z: Float
    public var w: Float

    public init(_ x: Float, _ y: Float, _ z: Float, _ w: Float) {
        self.x = x
        self.y = y
        self.z = z
        self.w = w
    }

    public static let identity = Quaternion(0, 0, 0, 1)

    public func normalized() -> Quaternion {
        let len = (x * x + y * y + z * z + w * w).squareRoot()
        guard len > 1e-8 else { return .identity }
        return Quaternion(x / len, y / len, z / len, w / len)
    }

    /// Column-major rotation matrix for this (unit) quaternion.
    public func rotationMatrix() -> Mat4 {
        let q = normalized()
        let xx = q.x * q.x
        let yy = q.y * q.y
        let zz = q.z * q.z
        let xy = q.x * q.y
        let xz = q.x * q.z
        let yz = q.y * q.z
        let wx = q.w * q.x
        let wy = q.w * q.y
        let wz = q.w * q.z

        return Mat4(
            c0: SIMD4(1 - 2 * (yy + zz), 2 * (xy + wz), 2 * (xz - wy), 0),
            c1: SIMD4(2 * (xy - wz), 1 - 2 * (xx + zz), 2 * (yz + wx), 0),
            c2: SIMD4(2 * (xz + wy), 2 * (yz - wx), 1 - 2 * (xx + yy), 0),
            c3: SIMD4(0, 0, 0, 1)
        )
    }
}

public struct Mat4: Equatable, Sendable {
    public var c0: SIMD4<Float>
    public var c1: SIMD4<Float>
    public var c2: SIMD4<Float>
    public var c3: SIMD4<Float>

    public init(c0: SIMD4<Float>, c1: SIMD4<Float>, c2: SIMD4<Float>, c3: SIMD4<Float>) {
        self.c0 = c0
        self.c1 = c1
        self.c2 = c2
        self.c3 = c3
    }

    /// Builds a matrix from 4 columns. Traps if there are not exactly 4.
    public init(columns: [SIMD4<Float>]) {
        precondition(columns.count == 4, "Mat4 needs exactly 4 columns")
        self.init(c0: columns[0], c1: columns[1], c2: columns[2], c3: columns[3])
    }

    public static let identity = Mat4(
        c0: SIMD4(1, 0, 0, 0),
        c1: SIMD4(0, 1, 0, 0),
        c2: SIMD4(0, 0, 1, 0),
        c3: SIMD4(0, 0, 0, 1)
    )

    public static func translation(_ t: Vec3) -> Mat4 {
        var m = Mat4.identity
        m.c3 = SIMD4(t.x, t.y, t.z, 1)
        return m
    }

    public static func scale(_ s: Vec3) -> Mat4 {
        Mat4(
            c0: SIMD4(s.x, 0, 0, 0),
            c1: SIMD4(0, s.y, 0, 0),
            c2: SIMD4(0, 0, s.z, 0),
            c3: SIMD4(0, 0, 0, 1)
        )
    }

    public static func rotation(_ q: Quaternion) -> Mat4 {
        q.rotationMatrix()
    }

    public static func rotationX(_ angle: Float) -> Mat4 {
        let c = cos(angle)
        let s = sin(angle)
        return Mat4(
            c0: SIMD4(1, 0, 0, 0),
            c1: SIMD4(0, c, s, 0),
            c2: SIMD4(0, -s, c, 0),
            c3: SIMD4(0, 0, 0, 1)
        )
    }

    public static func rotationY(_ angle: Float) -> Mat4 {
        let c = cos(angle)
        let s = sin(angle)
        return Mat4(
            c0: SIMD4(c, 0, -s, 0),
            c1: SIMD4(0, 1, 0, 0),
            c2: SIMD4(s, 0, c, 0),
            c3: SIMD4(0, 0, 0, 1)
        )
    }

    public static func rotationZ(_ angle: Float) -> Mat4 {
        let c = cos(angle)
        let s = sin(angle)
        return Mat4(
            c0: SIMD4(c, s, 0, 0),
            c1: SIMD4(-s, c, 0, 0),
            c2: SIMD4(0, 0, 1, 0),
            c3: SIMD4(0, 0, 0, 1)
        )
    }

    /// Matrix product `a * b`: applies `b` first, then `a`.
    public static func * (a: Mat4, b: Mat4) -> Mat4 {
        func multiply(_ col: SIMD4<Float>) -> SIMD4<Float> {
            a.c0 * col.x + a.c1 * col.y + a.c2 * col.z + a.c3 * col.w
        }
        return Mat4(c0: multiply(b.c0), c1: multiply(b.c1), c2: multiply(b.c2), c3: multiply(b.c3))
    }

    public var translation: Vec3 {
        Vec3(c3.x, c3.y, c3.z)
    }

    public func transformPoint(_ p: Vec3) -> Vec3 {
        let r = c0 * p.x + c1 * p.y + c2 * p.z + c3
        return Vec3(r.x, r.y, r.z)
    }

    /// Transforms a direction (ignores translation, keeps length).
    public func transformDirection(_ d: Vec3) -> Vec3 {
        let r = c0 * d.x + c1 * d.y + c2 * d.z
        return Vec3(r.x, r.y, r.z)
    }

    /// General 4x4 inverse. Returns nil when the matrix is singular.
    public func inverted() -> Mat4? {
        let a00 = c0.x, a01 = c0.y, a02 = c0.z, a03 = c0.w
        let a10 = c1.x, a11 = c1.y, a12 = c1.z, a13 = c1.w
        let a20 = c2.x, a21 = c2.y, a22 = c2.z, a23 = c2.w
        let a30 = c3.x, a31 = c3.y, a32 = c3.z, a33 = c3.w

        let b00 = a00 * a11 - a01 * a10
        let b01 = a00 * a12 - a02 * a10
        let b02 = a00 * a13 - a03 * a10
        let b03 = a01 * a12 - a02 * a11
        let b04 = a01 * a13 - a03 * a11
        let b05 = a02 * a13 - a03 * a12
        let b06 = a20 * a31 - a21 * a30
        let b07 = a20 * a32 - a22 * a30
        let b08 = a20 * a33 - a23 * a30
        let b09 = a21 * a32 - a22 * a31
        let b10 = a21 * a33 - a23 * a31
        let b11 = a22 * a33 - a23 * a32

        let det = b00 * b11 - b01 * b10 + b02 * b09 + b03 * b08 - b04 * b07 + b05 * b06
        guard abs(det) > 1e-12 else { return nil }
        let inv = 1 / det

        return Mat4(
            c0: SIMD4(
                (a11 * b11 - a12 * b10 + a13 * b09) * inv,
                (a02 * b10 - a01 * b11 - a03 * b09) * inv,
                (a31 * b05 - a32 * b04 + a33 * b03) * inv,
                (a22 * b04 - a21 * b05 - a23 * b03) * inv
            ),
            c1: SIMD4(
                (a12 * b08 - a10 * b11 - a13 * b07) * inv,
                (a00 * b11 - a02 * b08 + a03 * b07) * inv,
                (a32 * b02 - a30 * b05 - a33 * b01) * inv,
                (a20 * b05 - a22 * b02 + a23 * b01) * inv
            ),
            c2: SIMD4(
                (a10 * b10 - a11 * b08 + a13 * b06) * inv,
                (a01 * b08 - a00 * b10 - a03 * b06) * inv,
                (a30 * b04 - a31 * b02 + a33 * b00) * inv,
                (a21 * b02 - a20 * b04 - a23 * b00) * inv
            ),
            c3: SIMD4(
                (a11 * b07 - a10 * b09 - a12 * b06) * inv,
                (a00 * b09 - a01 * b07 + a02 * b06) * inv,
                (a31 * b01 - a30 * b03 - a32 * b00) * inv,
                (a20 * b03 - a21 * b01 + a22 * b00) * inv
            )
        )
    }

    /// Inverse-transpose of the upper-left 3x3, stored as a float4x4 with
    /// zero in the w column. Use it to transform normals. Falls back to the
    /// upper-left 3x3 when the matrix is singular (for example scale 0).
    public func normalMatrix() -> Mat4 {
        let m00 = c0.x, m01 = c1.x, m02 = c2.x
        let m10 = c0.y, m11 = c1.y, m12 = c2.y
        let m20 = c0.z, m21 = c1.z, m22 = c2.z

        let c00 = m11 * m22 - m12 * m21
        let c01 = m12 * m20 - m10 * m22
        let c02 = m10 * m21 - m11 * m20
        let c10 = m02 * m21 - m01 * m22
        let c11 = m00 * m22 - m02 * m20
        let c12 = m01 * m20 - m00 * m21
        let c20 = m01 * m12 - m02 * m11
        let c21 = m02 * m10 - m00 * m12
        let c22 = m00 * m11 - m01 * m10

        let det = m00 * c00 + m01 * c01 + m02 * c02
        guard abs(det) > 1e-12 else {
            return Mat4(
                c0: SIMD4(m00, m10, m20, 0),
                c1: SIMD4(m01, m11, m21, 0),
                c2: SIMD4(m02, m12, m22, 0),
                c3: SIMD4(0, 0, 0, 1)
            )
        }
        let inv = 1 / det
        // normal = cofactor matrix / det, so its columns are cofactor columns.
        return Mat4(
            c0: SIMD4(c00 * inv, c10 * inv, c20 * inv, 0),
            c1: SIMD4(c01 * inv, c11 * inv, c21 * inv, 0),
            c2: SIMD4(c02 * inv, c12 * inv, c22 * inv, 0),
            c3: SIMD4(0, 0, 0, 1)
        )
    }

    /// Right-handed view matrix. The camera sits at `eye` and looks at `target`.
    public static func lookAt(eye: Vec3, target: Vec3, up: Vec3) -> Mat4 {
        let f = (target - eye).normalized()
        let s = f.cross(up).normalized()
        let u = s.cross(f)
        return Mat4(
            c0: SIMD4(s.x, u.x, -f.x, 0),
            c1: SIMD4(s.y, u.y, -f.y, 0),
            c2: SIMD4(s.z, u.z, -f.z, 0),
            c3: SIMD4(-s.dot(eye), -u.dot(eye), f.dot(eye), 1)
        )
    }

    /// Right-handed orthographic projection for Metal: looks down -Z, clip
    /// depth 0...1. Used for the directional-light shadow map.
    public static func orthographic(width: Float, height: Float, near: Float, far: Float) -> Mat4 {
        let w = max(width, 1e-4)
        let h = max(height, 1e-4)
        let range = max(far - near, 1e-4)
        return Mat4(
            c0: SIMD4(2 / w, 0, 0, 0),
            c1: SIMD4(0, 2 / h, 0, 0),
            c2: SIMD4(0, 0, -1 / range, 0),
            c3: SIMD4(0, 0, -near / range, 1)
        )
    }

    /// Right-handed perspective for Metal: looks down -Z, clip depth 0...1.
    public static func perspective(fovY: Float, aspect: Float, near: Float, far: Float) -> Mat4 {
        let f = 1 / tan(fovY / 2)
        let range = near - far
        return Mat4(
            c0: SIMD4(f / aspect, 0, 0, 0),
            c1: SIMD4(0, f, 0, 0),
            c2: SIMD4(0, 0, far / range, -1),
            c3: SIMD4(0, 0, near * far / range, 0)
        )
    }
}
