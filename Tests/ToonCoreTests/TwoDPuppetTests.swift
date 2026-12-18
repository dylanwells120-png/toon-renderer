import XCTest
@testable import ToonCore

final class TwoDPuppetTests: XCTestCase {
    private func armPuppet() -> TwoDPuppet {
        let shoulder = TwoDPuppetBone(
            name: "Upper Arm L", role: .upperArmLeft,
            restPivot: TwoDPoint(0, 0), restEnd: TwoDPoint(100, 0))
        let elbow = TwoDPuppetBone(
            name: "Forearm L", parentID: shoulder.id, role: .forearmLeft,
            restPivot: TwoDPoint(100, 0), restEnd: TwoDPoint(200, 0))
        let hand = TwoDPuppetBone(
            name: "Hand L", parentID: elbow.id, role: .handLeft,
            restPivot: TwoDPoint(200, 0), restEnd: TwoDPoint(240, 0))
        var puppet = TwoDPuppet(
            name: "Arm", bones: [shoulder, elbow, hand])
        puppet.ikChains = [TwoDPuppetIKChain(
            name: "Arm L IK", rootBoneID: shoulder.id,
            midBoneID: elbow.id, endBoneID: hand.id, poleDirection: 1)]
        return puppet
    }

    func testFKHierarchyRotatesChildAboutParentPivot() {
        let puppet = armPuppet()
        var pose = puppet.restPose()
        pose.setRotation(90, for: puppet.bones[0].id)
        let world = puppet.worldBones(pose: pose)
        let elbow = world[puppet.bones[1].id]!
        XCTAssertEqual(elbow.pivot.x, 0, accuracy: 0.01)
        XCTAssertEqual(elbow.pivot.y, 100, accuracy: 0.01)
        XCTAssertEqual(elbow.rotationDegrees, 90, accuracy: 0.01)
        let hand = world[puppet.bones[2].id]!
        XCTAssertEqual(hand.pivot.y, 200, accuracy: 0.01)
    }

    func testTwoBoneIKReachesTargetAndPoleFlipsElbow() {
        var puppet = armPuppet()
        let target = TwoDPoint(100, 100)
        let solved = puppet.solvingIK(
            chainID: puppet.ikChains[0].id, target: target,
            pose: puppet.restPose())
        let world = puppet.worldBones(pose: solved)
        let handPivot = world[puppet.bones[2].id]!.pivot
        XCTAssertEqual(handPivot.x, target.x, accuracy: 0.5)
        XCTAssertEqual(handPivot.y, target.y, accuracy: 0.5)
        let elbowA = world[puppet.bones[1].id]!.pivot

        puppet.ikChains[0].poleDirection = -1
        let flipped = puppet.solvingIK(
            chainID: puppet.ikChains[0].id, target: target,
            pose: puppet.restPose())
        let worldB = puppet.worldBones(pose: flipped)
        let handB = worldB[puppet.bones[2].id]!.pivot
        XCTAssertEqual(handB.x, target.x, accuracy: 0.5)
        XCTAssertEqual(handB.y, target.y, accuracy: 0.5)
        let elbowB = worldB[puppet.bones[1].id]!.pivot
        XCTAssertGreaterThan(
            hypot(elbowA.x - elbowB.x, elbowA.y - elbowB.y), 50,
            "pole flip must move the elbow to the other side")
    }

    func testIKClampsUnreachableTarget() {
        let puppet = armPuppet()
        let solved = puppet.solvingIK(
            chainID: puppet.ikChains[0].id,
            target: TwoDPoint(10_000, 0), pose: puppet.restPose())
        let world = puppet.worldBones(pose: solved)
        let hand = world[puppet.bones[2].id]!.pivot
        XCTAssertEqual(hand.x, 200, accuracy: 1)
        XCTAssertEqual(hand.y, 0, accuracy: 1)
    }

    func testPoseBlendWrapsAngles() {
        let puppet = armPuppet()
        var a = puppet.restPose()
        var b = puppet.restPose()
        a.setRotation(170, for: puppet.bones[0].id)
        b.setRotation(-170, for: puppet.bones[0].id)
        let mid = puppet.blendedPose(a, b, amount: 0.5)
        XCTAssertEqual(
            abs(mid.rotation(for: puppet.bones[0].id)), 180,
            accuracy: 0.01)
    }

    func testPoseKeysHoldOnTwosAndEase() {
        var puppet = armPuppet()
        var bent = puppet.restPose()
        bent.setRotation(90, for: puppet.bones[0].id)
        puppet.keyPose(puppet.restPose(), atFrame: 0,
                       interpolation: .linear)
        puppet.keyPose(bent, atFrame: 10, interpolation: .linear)
        // Frame 5 quantizes to 4 on twos.
        XCTAssertEqual(
            puppet.pose(atFrame: 5).rotation(for: puppet.bones[0].id),
            36, accuracy: 0.01)
        XCTAssertEqual(
            puppet.pose(atFrame: 5, onTwos: false)
                .rotation(for: puppet.bones[0].id),
            45, accuracy: 0.01)
    }

    func testWalkCycleCounterSwingsAndBobs() {
        var doc = TwoDPuppetSample.kaiDocument()
        let puppet = doc.puppets[0]
        let a = puppet.walkPose(phase: 0.25, style: .walk)
        let thighL = puppet.bone(role: .thighLeft)!
        let thighR = puppet.bone(role: .thighRight)!
        let armL = puppet.bone(role: .upperArmLeft)!
        XCTAssertGreaterThan(a.rotation(for: thighL.id), 20)
        XCTAssertLessThan(a.rotation(for: thighR.id), -20)
        XCTAssertLessThan(a.rotation(for: armL.id), 0,
                          "arms counter-swing against same-side leg")
        let b = puppet.walkPose(phase: 0.75, style: .walk)
        XCTAssertLessThan(b.rotation(for: thighL.id), -20)
        XCTAssertLessThan(a.rootOffset.y, 0, "bob lifts at passing pose")
        doc.puppets[0].generateWalk(startFrame: 0, frames: 48, style: .run)
        XCTAssertFalse(doc.puppets[0].poseKeyframes.isEmpty)
    }

    func testSpringSecondaryLagsAndSettles() {
        var puppet = TwoDPuppetSample.kaiDocument().puppets[0]
        puppet.idleEnabled = false
        var turned = puppet.restPose()
        turned.setRotation(40, for: puppet.bone(role: .head)!.id)
        puppet.poseKeyframes = []
        puppet.keyPose(puppet.restPose(), atFrame: 0,
                       interpolation: .linear)
        puppet.keyPose(turned, atFrame: 6, interpolation: .linear)
        puppet.keyPose(turned, atFrame: 96, interpolation: .linear)
        let hair = puppet.bone(role: .hair)!
        let during = puppet.evaluatedPose(atFrame: 8, startFrame: 0)
        let settled = puppet.evaluatedPose(atFrame: 96, startFrame: 0)
        XCTAssertGreaterThan(
            abs(during.rotation(for: hair.id)),
            abs(settled.rotation(for: hair.id)),
            "hair should overshoot during the turn, then settle")
    }

    func testKaiSampleRigFaceAndBake() {
        var doc = TwoDPuppetSample.kaiDocument()
        XCTAssertEqual(doc.puppets.count, 1)
        let puppet = doc.puppets[0]
        XCTAssertTrue(puppet.isValid)
        XCTAssertEqual(puppet.ikChains.count, 4)
        XCTAssertNotNil(puppet.faceRig.mouthSwitchLayerID)
        XCTAssertEqual(puppet.faceRig.mouthChildByViseme.count, 5)
        XCTAssertEqual(puppet.poses.count, 5)
        // Walk baked: thigh layer has transform keys on twos.
        let thigh = puppet.bone(role: .thighLeft)!
        let layer = doc.layers.first { $0.id == thigh.layerID }!
        XCTAssertGreaterThan(layer.transformKeyframes.count, 20)
        // Mouth switch keyed by bake (walk pose mouth = nil is fine,
        // key a face pose and rebake one frame).
        var face = puppet.restPose()
        face.mouthViseme = "open"
        face.blink = true
        doc.puppets[0].keyPose(face, atFrame: 0)
        XCTAssertTrue(doc.bakePuppet(
            id: puppet.id, fromFrame: 0, toFrame: 0, step: 1))
        let mouth = doc.layers.first {
            $0.id == puppet.faceRig.mouthSwitchLayerID
        }!
        XCTAssertEqual(
            mouth.switchKeyframes.first { $0.frame == 0 }?.childLayerID,
            puppet.faceRig.mouthChildByViseme["open"])
    }

    func testConvertToCelsStampsDrawingsOnTwos() {
        var doc = TwoDPuppetSample.kaiDocument()
        let puppet = doc.puppets[0]
        XCTAssertTrue(doc.convertPuppetToCels(
            id: puppet.id, fromFrame: 0, toFrame: 22))
        let torso = puppet.bone(role: .torso)!
        let layer = doc.layers.first { $0.id == torso.layerID }!
        XCTAssertEqual(layer.kind, .drawing)
        XCTAssertGreaterThanOrEqual(layer.cels.count, 12)
        XCTAssertEqual(layer.cels.first?.role, .key)
    }

    func testPuppetLibraryRoundTripRemapsIDs() {
        var doc = TwoDPuppetSample.kaiDocument()
        let puppet = doc.puppets[0]
        let data = doc.puppetLibraryData(id: puppet.id)
        XCTAssertNotNil(data)
        var fresh = TwoDAnimationDocument(name: "Fresh")
        XCTAssertTrue(fresh.importPuppetLibrary(data: data!))
        XCTAssertTrue(fresh.importPuppetLibrary(data: data!),
                      "second import must not collide")
        XCTAssertEqual(fresh.puppets.count, 2)
        XCTAssertNotEqual(fresh.puppets[0].id, fresh.puppets[1].id)
        XCTAssertTrue(fresh.puppets.allSatisfy(\.isValid))
        XCTAssertTrue(fresh.bakePuppet(
            id: fresh.puppets[0].id, fromFrame: 0, toFrame: 10, step: 2))
    }

    func testDocumentRoundTripAndLegacyDecode() throws {
        let doc = TwoDPuppetSample.maraDocument()
        let data = try JSONEncoder().encode(doc)
        let decoded = try JSONDecoder().decode(
            TwoDAnimationDocument.self, from: data)
        XCTAssertEqual(decoded.puppets.count, 1)
        XCTAssertEqual(decoded.puppets[0].name, "Mara")
        // Legacy file without puppets key still loads.
        var object = try JSONSerialization.jsonObject(with: data)
            as! [String: Any]
        object.removeValue(forKey: "puppets")
        let legacy = try JSONSerialization.data(withJSONObject: object)
        let old = try JSONDecoder().decode(
            TwoDAnimationDocument.self, from: legacy)
        XCTAssertTrue(old.puppets.isEmpty)
    }

    func testCreatePuppetFromLayersInfersRolesAndChains() {
        var doc = TwoDPuppetSample.kaiDocument()
        doc.puppets = []
        let puppet = doc.addPuppetFromLayers(name: "Rebuilt")
        XCTAssertNotNil(puppet)
        XCTAssertEqual(puppet?.ikChains.count, 4)
        XCTAssertNotNil(puppet?.bone(role: .hair))
        XCTAssertTrue(puppet?.bone(role: .hair)?.isSecondary ?? false)
    }
}
