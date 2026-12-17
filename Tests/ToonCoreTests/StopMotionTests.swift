import XCTest
@testable import ToonCore

final class StopMotionTests: XCTestCase {
    private func makeScene() -> Scene {
        let mesh = Mesh(name: "Box", primitives: [
            MeshPrimitive(
                name: "Box/0",
                positions: [Vec3(0, 0, 0), Vec3(1, 0, 0), Vec3(0, 1, 0)],
                normals: [Vec3(0, 0, 1), Vec3(0, 0, 1), Vec3(0, 0, 1)],
                indices: [0, 1, 2] as [UInt32],
                materialIndex: 0
            )
        ])
        let material = Material(name: "Clay", baseColor: Vec4(0.2, 0.2, 0.2, 1))
        let instances = [
            MeshInstance(name: "Sakerton", meshIndex: 0, worldMatrix: Mat4.translation(Vec3(0, 0, 0.15))),
            MeshInstance(name: "Head", meshIndex: 0, worldMatrix: Mat4.translation(Vec3(0, 0.66, 0.36))),
            MeshInstance(name: "Tail", meshIndex: 0, worldMatrix: Mat4.translation(Vec3(0, 0.5, -0.4))),
            MeshInstance(name: "Ear.R", meshIndex: 0, worldMatrix: Mat4.translation(Vec3(-0.085, 0.76, 0.36))),
            MeshInstance(name: "Scarf", meshIndex: 0, worldMatrix: Mat4.translation(Vec3(0, 0.5, 0.3))),
            MeshInstance(name: "Floor", meshIndex: 0, worldMatrix: Mat4.translation(Vec3(0, -0.04, 0))),
        ]
        return Scene(
            name: "Test",
            materials: [material],
            meshes: [mesh],
            instances: instances,
            camera: nil,
            bounds: AABB(min: Vec3(-1, -1, -1), max: Vec3(1, 1, 1))
        )
    }

    func testMovesNamedNodesAndLeavesTheSetAlone() {
        let scene = makeScene()
        let animator = StopMotionAnimator()
        let animated = animator.animatedScene(scene, time: 0.375) // quarter of the 1.5 s ear cycle

        // The set does not move.
        XCTAssertEqual(animated.instances[5].worldMatrix, scene.instances[5].worldMatrix)
        // The dog root bobs and sways.
        XCTAssertNotEqual(animated.instances[0].worldMatrix, scene.instances[0].worldMatrix)
        // The tail wags (0.375 s is half of its 0.75 s period).
        XCTAssertNotEqual(animated.instances[2].worldMatrix, scene.instances[2].worldMatrix)
        // The floppy ear flaps.
        XCTAssertNotEqual(animated.instances[3].worldMatrix, scene.instances[3].worldMatrix)
        // The original scene is not changed.
        XCTAssertEqual(scene.instances[0].worldMatrix, Mat4.translation(Vec3(0, 0, 0.15)))
    }

    func testSameTimeGivesSamePose() {
        let scene = makeScene()
        let animator = StopMotionAnimator()
        let a = animator.animatedScene(scene, time: 0.5)
        let b = animator.animatedScene(scene, time: 0.5)
        for index in scene.instances.indices {
            XCTAssertEqual(a.instances[index].worldMatrix, b.instances[index].worldMatrix)
        }
    }

    func testOnTwosHoldsThePoseForTwoFrames() {
        let scene = makeScene()
        let animator = StopMotionAnimator()
        let timeline = Timeline(fps: 24, stepSize: 2)
        let pose0 = animator.animatedScene(scene, time: timeline.steppedTime(forFrame: 0))
        let pose1 = animator.animatedScene(scene, time: timeline.steppedTime(forFrame: 1))
        let pose2 = animator.animatedScene(scene, time: timeline.steppedTime(forFrame: 2))
        // Frames 0 and 1 show the same pose; frame 2 moves.
        XCTAssertEqual(pose0.instances[2].worldMatrix, pose1.instances[2].worldMatrix)
        XCTAssertNotEqual(pose1.instances[2].worldMatrix, pose2.instances[2].worldMatrix)
    }

    func testDisabledAnimatorReturnsSceneUnchanged() {
        let scene = makeScene()
        let animator = StopMotionAnimator(enabled: false)
        let animated = animator.animatedScene(scene, time: 0.375)
        for index in scene.instances.indices {
            XCTAssertEqual(animated.instances[index].worldMatrix, scene.instances[index].worldMatrix)
        }
    }

    func testInvalidTimeIsIgnored() {
        let scene = makeScene()
        let animator = StopMotionAnimator()
        XCTAssertEqual(animator.animatedScene(scene, time: .nan).instances[0].worldMatrix, scene.instances[0].worldMatrix)
        XCTAssertEqual(animator.animatedScene(scene, time: .infinity).instances[0].worldMatrix, scene.instances[0].worldMatrix)
    }
}
