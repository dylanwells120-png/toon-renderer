import XCTest
@testable import ToonCore

final class OrbitCameraTests: XCTestCase {
    private func assertVec(
        _ a: Vec3,
        _ b: Vec3,
        accuracy: Float = 1e-3,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(a.x, b.x, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(a.y, b.y, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(a.z, b.z, accuracy: accuracy, file: file, line: line)
    }

    /// A camera world matrix placed at `eye` and looking at `target`.
    private func cameraWorld(eye: Vec3, target: Vec3) -> Mat4 {
        let forward = (target - eye).normalized()
        let right = forward.cross(Vec3(0, 1, 0)).normalized()
        let up = right.cross(forward)
        return Mat4(
            c0: SIMD4(right.x, right.y, right.z, 0),
            c1: SIMD4(up.x, up.y, up.z, 0),
            c2: SIMD4(-forward.x, -forward.y, -forward.z, 0),
            c3: SIMD4(eye.x, eye.y, eye.z, 1)
        )
    }

    func testPositionMatchesOrbitAngles() {
        let camera = OrbitCamera(target: Vec3(0, 1, 0), azimuth: 0, elevation: 0, distance: 5)
        assertVec(camera.position(), Vec3(0, 1, 5))
        var turned = camera
        turned.azimuth = Float.pi / 2
        assertVec(turned.position(), Vec3(5, 1, 0))
        var raised = camera
        raised.elevation = Float.pi / 2
        // Elevation is clamped, so the camera never reaches straight up.
        assertVec(raised.position(), Vec3(0, 1 + 5 * sin(OrbitCamera.maxElevation), 5 * cos(OrbitCamera.maxElevation)))
    }

    func testOrbitAndZoomClamp() {
        var camera = OrbitCamera(target: .zero, azimuth: 0, elevation: 0, distance: 5)
        camera.orbit(deltaAzimuth: 1.0, deltaElevation: 10.0)
        XCTAssertEqual(camera.azimuth, 1.0, accuracy: 1e-6)
        XCTAssertEqual(camera.elevation, OrbitCamera.maxElevation, accuracy: 1e-6)
        camera.orbit(deltaAzimuth: 0, deltaElevation: -100)
        XCTAssertEqual(camera.elevation, -OrbitCamera.maxElevation, accuracy: 1e-6)

        camera.zoom(by: 0.0)
        XCTAssertEqual(camera.distance, 5, accuracy: 1e-6)
        camera.zoom(by: 1e-6)
        XCTAssertEqual(camera.distance, OrbitCamera.minDistance, accuracy: 1e-6)
        camera.zoom(by: 1e9)
        XCTAssertEqual(camera.distance, OrbitCamera.maxDistance, accuracy: 1e-3)
    }

    func testFromSceneCameraKeepsExactView() {
        let eye = Vec3(2.5, 2.2, 5.6)
        let target = Vec3(0, 1.25, 0)
        let world = cameraWorld(eye: eye, target: target)
        let sceneCamera = CameraDescription(name: "ShotCam", worldMatrix: world, yfov: 0.66, znear: 0.1, zfar: 100)
        let center = Vec3(0, 1.2, 0)

        assertVec(sceneCamera.position, eye)
        assertVec(sceneCamera.forward, (target - eye).normalized())

        let orbit = OrbitCamera.from(camera: sceneCamera, sceneCenter: center)
        assertVec(orbit.position(), eye)
        XCTAssertEqual(orbit.fovY, 0.66)
        XCTAssertEqual(orbit.znear, 0.1)
        XCTAssertEqual(orbit.zfar, 100)

        // Both cameras project the scene center to the same screen position.
        let aspect: Float = 16.0 / 9.0
        let orbitPoint = orbit.viewMatrix().transformPoint(center)
        let scenePoint = sceneCamera.viewMatrix.transformPoint(center)
        assertVec(orbitPoint, scenePoint)
        XCTAssertLessThan(orbitPoint.z, 0)
    }

    func testFromSceneCameraWithCameraInsideScene() {
        // Eye at the scene center: the helper must not divide by zero.
        let world = cameraWorld(eye: .zero, target: Vec3(0, 0, -1))
        let sceneCamera = CameraDescription(name: "Inside", worldMatrix: world, yfov: 0.8, znear: 0.1, zfar: 50)
        let orbit = OrbitCamera.from(camera: sceneCamera, sceneCenter: .zero)
        assertVec(orbit.position(), .zero)
        assertVec(orbit.viewMatrix().transformPoint(Vec3(0, 0, -1)), Vec3(0, 0, -1))
    }

    func testDefaultViewFramesBounds() {
        let bounds = AABB(min: Vec3(-1, 0, -1), max: Vec3(1, 2, 1))
        let orbit = OrbitCamera.defaultView(for: bounds)
        XCTAssertEqual(orbit.target, bounds.center)
        XCTAssertEqual(orbit.distance, 4.4, accuracy: 1e-4)
        XCTAssertEqual(orbit.position().distance(to: bounds.center), 4.4, accuracy: 1e-4)
        XCTAssertGreaterThanOrEqual(orbit.zfar, 500)
        XCTAssertLessThan(orbit.znear, 0.1)
    }

    func testDefaultViewForEmptyBoundsIsFinite() {
        let orbit = OrbitCamera.defaultView(for: .empty)
        XCTAssertEqual(orbit.target, .zero)
        XCTAssertTrue(orbit.position().x.isFinite)
        XCTAssertGreaterThan(orbit.distance, 0)
    }

    func testDepthOfFieldDefaultsAndFocus() {
        let camera = OrbitCamera(target: Vec3(0, 1, 0), azimuth: 0, elevation: 0, distance: 5)
        XCTAssertEqual(camera.fstop, 2.8, accuracy: 1e-6)
        XCTAssertTrue(camera.dofEnabled)
        XCTAssertNil(camera.focusDistance)
        // Without an explicit focus distance, focus on the orbit target.
        XCTAssertEqual(camera.resolvedFocusDistance, 5, accuracy: 1e-6)

        var focused = camera
        focused.focusDistance = 1.4
        XCTAssertEqual(focused.resolvedFocusDistance, 1.4, accuracy: 1e-6)

        // Invalid values fall back to the orbit target.
        focused.focusDistance = 0
        XCTAssertEqual(focused.resolvedFocusDistance, 5, accuracy: 1e-6)
        focused.focusDistance = .nan
        XCTAssertEqual(focused.resolvedFocusDistance, 5, accuracy: 1e-6)

        // f-stop is clamped to a sane lens range.
        let wide = OrbitCamera(target: .zero, azimuth: 0, elevation: 0, distance: 5, fstop: 0.01)
        XCTAssertEqual(wide.fstop, 0.5, accuracy: 1e-6)
        let narrow = OrbitCamera(target: .zero, azimuth: 0, elevation: 0, distance: 5, fstop: 1000)
        XCTAssertEqual(narrow.fstop, 64, accuracy: 1e-6)
    }

    func testViewProjectionIsFinite() {
        let camera = OrbitCamera(target: Vec3(0, 1, 0), azimuth: 0.5, elevation: 0.2, distance: 6)
        let matrix = camera.viewProjectionMatrix(aspect: 16.0 / 9.0)
        for value in [matrix.c0, matrix.c1, matrix.c2, matrix.c3] {
            for component in [value.x, value.y, value.z, value.w] {
                XCTAssertTrue(component.isFinite)
            }
        }
    }
}
