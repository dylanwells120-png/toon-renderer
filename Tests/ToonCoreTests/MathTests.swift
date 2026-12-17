import XCTest
@testable import ToonCore

final class MathTests: XCTestCase {
    private func assertVec(
        _ a: Vec3,
        _ b: Vec3,
        accuracy: Float = 1e-4,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(a.x, b.x, accuracy: accuracy, "x of \(a) vs \(b)", file: file, line: line)
        XCTAssertEqual(a.y, b.y, accuracy: accuracy, "y of \(a) vs \(b)", file: file, line: line)
        XCTAssertEqual(a.z, b.z, accuracy: accuracy, "z of \(a) vs \(b)", file: file, line: line)
    }

    private func assertMat(
        _ a: Mat4,
        _ b: Mat4,
        accuracy: Float = 1e-3,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let av = [a.c0, a.c1, a.c2, a.c3]
        let bv = [b.c0, b.c1, b.c2, b.c3]
        for column in 0..<4 {
            for row in 0..<4 {
                XCTAssertEqual(
                    av[column][row],
                    bv[column][row],
                    accuracy: accuracy,
                    "column \(column) row \(row)",
                    file: file,
                    line: line
                )
            }
        }
    }

    private func clip(_ m: Mat4, _ p: Vec3) -> SIMD4<Float> {
        m.c0 * p.x + m.c1 * p.y + m.c2 * p.z + m.c3
    }

    private func ndc(_ m: Mat4, _ p: Vec3) -> Vec3 {
        let r = clip(m, p)
        return Vec3(r.x / r.w, r.y / r.w, r.z / r.w)
    }

    func testVectorBasics() {
        let a = Vec3(1, 2, 3)
        let b = Vec3(4, -5, 6)
        assertVec(a + b, Vec3(5, -3, 9))
        assertVec(a - b, Vec3(-3, 7, -3))
        assertVec(a * 2, Vec3(2, 4, 6))
        assertVec(2 * a, Vec3(2, 4, 6))
        assertVec(-a, Vec3(-1, -2, -3))
        XCTAssertEqual(a.dot(b), 4 - 10 + 18, accuracy: 1e-6)
        assertVec(Vec3(3, 4, 0).normalized(), Vec3(0.6, 0.8, 0))
        assertVec(Vec3.zero.normalized(), Vec3.zero)
        XCTAssertEqual(Vec3(3, 4, 0).length, 5, accuracy: 1e-6)
        XCTAssertEqual(Vec3(1, 2, 3)[1], 2)
    }

    func testCrossProductIsRightHanded() {
        assertVec(Vec3.unitX.cross(.unitY), .unitZ)
        assertVec(Vec3.unitY.cross(.unitZ), .unitX)
        assertVec(Vec3.unitZ.cross(.unitX), .unitY)
    }

    func testQuaternionRotationAboutZ() {
        let half = Float.pi / 4
        let q = Quaternion(0, 0, sin(half), cos(half))
        let m = q.rotationMatrix()
        assertVec(m.transformPoint(Vec3(1, 0, 0)), Vec3(0, 1, 0))
        assertVec(m.transformPoint(Vec3(0, 1, 0)), Vec3(-1, 0, 0))
        assertVec(m.transformPoint(Vec3(0, 0, 1)), Vec3(0, 0, 1))
        // A non-unit quaternion is normalized before use.
        let scaled = Quaternion(0, 0, 2 * sin(half), 2 * cos(half))
        assertVec(scaled.rotationMatrix().transformPoint(Vec3(1, 0, 0)), Vec3(0, 1, 0))
    }

    func testMatrixMultiplicationOrder() {
        let translate = Mat4.translation(Vec3(1, 2, 3))
        let scale = Mat4.scale(Vec3(2, 2, 2))
        // translate * scale: scale first, then translate.
        let m = translate * scale
        assertVec(m.transformPoint(Vec3(1, 0, 0)), Vec3(3, 2, 3))
        // Translation is stored in the last column.
        assertVec(m.translation, Vec3(1, 2, 3))
    }

    func testInverseRoundTrip() {
        let matrix = Mat4.translation(Vec3(1.5, -2, 4))
            * Mat4.rotationZ(0.7)
            * Mat4.rotationX(-0.3)
            * Mat4.scale(Vec3(1.5, 2.0, 0.5))
        let inverse = matrix.inverted()
        XCTAssertNotNil(inverse)
        guard let inverse else { return }

        assertMat(matrix * inverse, .identity)
        assertMat(inverse * matrix, .identity)

        let point = Vec3(0.4, -1.2, 2.5)
        assertVec(inverse.transformPoint(matrix.transformPoint(point)), point)
    }

    func testSingularMatrixHasNoInverse() {
        XCTAssertNil(Mat4.scale(Vec3(0, 1, 1)).inverted())
    }

    func testNormalMatrixForNonUniformScale() {
        let model = Mat4.rotationZ(0.4) * Mat4.scale(Vec3(2, 1, 0.5))
        let normalMatrix = model.normalMatrix()

        // Local tangent along +X and local normal along +Y must stay perpendicular.
        let worldTangent = model.transformDirection(Vec3(1, 0, 0))
        let worldNormal = normalMatrix.transformDirection(Vec3(0, 1, 0)).normalized()
        XCTAssertEqual(worldTangent.dot(worldNormal), 0, accuracy: 1e-5)

        // The normal must point the same way as the transformed local +Y.
        let plainNormal = model.transformDirection(Vec3(0, 1, 0)).normalized()
        XCTAssertEqual(worldNormal.dot(plainNormal), 1, accuracy: 1e-5)

        // Pure non-uniform scale: normal scales by 1 / scale.
        let scaled = Mat4.scale(Vec3(2, 4, 0.5)).normalMatrix()
        assertVec(scaled.transformDirection(Vec3(1, 1, 1)), Vec3(0.5, 0.25, 2))
    }

    func testNormalMatrixFallsBackWhenSingular() {
        let normalMatrix = Mat4.scale(Vec3(0, 2, 2)).normalMatrix()
        assertVec(normalMatrix.transformDirection(Vec3(0, 1, 0)), Vec3(0, 2, 0))
    }

    func testLookAtPutsTargetOnNegativeZ() {
        let view = Mat4.lookAt(eye: Vec3(0, 0, 5), target: .zero, up: Vec3(0, 1, 0))
        let origin = view.transformPoint(.zero)
        assertVec(origin, Vec3(0, 0, -5))
        // A point to the right in the world stays to the right.
        let right = view.transformPoint(Vec3(1, 0, 0))
        assertVec(right, Vec3(1, 0, -5))
    }

    func testPerspectiveMapsNearToZeroAndFarToOne() {
        let view = Mat4.lookAt(eye: Vec3(0, 0, 5), target: .zero, up: Vec3(0, 1, 0))
        let projection = Mat4.perspective(fovY: Float.pi / 2, aspect: 1, near: 1, far: 10)
        let viewProjection = projection * view

        let center = ndc(viewProjection, .zero)
        XCTAssertEqual(center.x, 0, accuracy: 1e-5)
        XCTAssertEqual(center.y, 0, accuracy: 1e-5)
        XCTAssertEqual(center.z, 8.0 / 9.0, accuracy: 1e-5)

        let nearPoint = ndc(viewProjection, Vec3(0, 0, 4))
        XCTAssertEqual(nearPoint.z, 0, accuracy: 1e-5)

        let farPoint = ndc(viewProjection, Vec3(0, 0, -5))
        XCTAssertEqual(farPoint.z, 1, accuracy: 1e-5)

        // fov 90 degrees, aspect 1: x = 1 at view depth 5 lands at NDC x = 0.2.
        let side = ndc(viewProjection, Vec3(1, 0, 0))
        XCTAssertEqual(side.x, 0.2, accuracy: 1e-5)
        XCTAssertEqual(side.y, 0, accuracy: 1e-5)

        // A point behind the camera gets a negative w (clipped by the GPU).
        let behind = clip(viewProjection, Vec3(0, 0, 6))
        XCTAssertLessThan(behind.w, 0)
    }

    func testOrthographicMapsBoxToClipSpace() {
        let view = Mat4.lookAt(eye: Vec3(0, 0, 5), target: .zero, up: Vec3(0, 1, 0))
        let projection = Mat4.orthographic(width: 4, height: 2, near: 1, far: 10)
        let viewProjection = projection * view

        // Center of the box: view depth 5, so NDC z = (5 - 1) / (10 - 1).
        let center = ndc(viewProjection, .zero)
        XCTAssertEqual(center.x, 0, accuracy: 1e-5)
        XCTAssertEqual(center.y, 0, accuracy: 1e-5)
        XCTAssertEqual(center.z, 4.0 / 9.0, accuracy: 1e-5)

        // Half width / half height land on the NDC edges.
        let right = ndc(viewProjection, Vec3(2, 0, 0))
        XCTAssertEqual(right.x, 1, accuracy: 1e-5)
        let top = ndc(viewProjection, Vec3(0, 1, 0))
        XCTAssertEqual(top.y, 1, accuracy: 1e-5)

        // Near and far planes map to 0 and 1.
        let nearPoint = ndc(viewProjection, Vec3(0, 0, 4))
        XCTAssertEqual(nearPoint.z, 0, accuracy: 1e-5)
        let farPoint = ndc(viewProjection, Vec3(0, 0, -5))
        XCTAssertEqual(farPoint.z, 1, accuracy: 1e-5)

        // Orthographic projection keeps w = 1 (no perspective divide).
        let clipPoint = clip(viewProjection, Vec3(1, 0.5, 0))
        XCTAssertEqual(clipPoint.w, 1, accuracy: 1e-5)
    }

    func testPerspectiveAspectSqueezesX() {
        let view = Mat4.lookAt(eye: Vec3(0, 0, 5), target: .zero, up: Vec3(0, 1, 0))
        let projection = Mat4.perspective(fovY: Float.pi / 2, aspect: 2, near: 1, far: 10)
        let side = ndc(projection * view, Vec3(1, 0, 0))
        XCTAssertEqual(side.x, 0.1, accuracy: 1e-5)
        let up = ndc(projection * view, Vec3(0, 1, 0))
        XCTAssertEqual(up.y, 0.2, accuracy: 1e-5)
    }
}
