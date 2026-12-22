import Foundation

// MARK: - 2D Puppet Creator + Rigging (0.37.0)
//
// A puppet is a bone hierarchy bound to cutout/drawing layers.
// Poses are local bone rotations (+ offsets, root motion and face
// state); FK falls out of the existing parented layer transforms,
// so baking a pose writes ordinary transform/switch keyframes and
// canvas, preview and export all agree. IK, walk cycles, idle
// breathing and spring secondary motion are pure core math.

public enum TwoDPuppetPartRole: String, Codable, Sendable, CaseIterable {
    case root, hips, torso, head, hair, brow
    case upperArmLeft, forearmLeft, handLeft
    case upperArmRight, forearmRight, handRight
    case thighLeft, shinLeft, footLeft
    case thighRight, shinRight, footRight
    case clothing, custom

    public var displayName: String {
        switch self {
        case .root: "Root"
        case .hips: "Hips"
        case .torso: "Torso"
        case .head: "Head"
        case .hair: "Hair"
        case .brow: "Brow"
        case .upperArmLeft: "Upper Arm L"
        case .forearmLeft: "Forearm L"
        case .handLeft: "Hand L"
        case .upperArmRight: "Upper Arm R"
        case .forearmRight: "Forearm R"
        case .handRight: "Hand R"
        case .thighLeft: "Thigh L"
        case .shinLeft: "Shin L"
        case .footLeft: "Foot L"
        case .thighRight: "Thigh R"
        case .shinRight: "Shin R"
        case .footRight: "Foot R"
        case .clothing: "Clothing"
        case .custom: "Custom"
        }
    }

    /// Guess a role from a layer name ("Kai Upper Arm L", "hair"…).
    public static func inferred(fromLayerName name: String) -> TwoDPuppetPartRole {
        let n = name.lowercased()
        let left = n.contains("left") || n.hasSuffix(" l") || n.contains(" l ")
        let right = n.contains("right") || n.hasSuffix(" r") || n.contains(" r ")
        if n.contains("upper arm") || n.contains("upperarm") {
            return left ? .upperArmLeft : .upperArmRight
        }
        if n.contains("forearm") || n.contains("lower arm") {
            return left ? .forearmLeft : .forearmRight
        }
        if n.contains("hand") { return left ? .handLeft : .handRight }
        if n.contains("thigh") || n.contains("upper leg") {
            return left ? .thighLeft : .thighRight
        }
        if n.contains("shin") || n.contains("calf") || n.contains("lower leg") {
            return left ? .shinLeft : .shinRight
        }
        if n.contains("foot") || n.contains("boot") || n.contains("shoe") {
            return left ? .footLeft : .footRight
        }
        if n.contains("hair") { return .hair }
        if n.contains("brow") { return .brow }
        if n.contains("head") || n.contains("face") { return .head }
        if n.contains("torso") || n.contains("chest") || n.contains("jacket")
            || n.contains("shirt") || n.contains("body") { return .torso }
        if n.contains("hip") || n.contains("pelvis") || n.contains("jeans")
            || n.contains("pants") { return .hips }
        if n.contains("coat") || n.contains("cloth") || n.contains("scarf") {
            return .clothing
        }
        if n.contains("root") { return .root }
        _ = right
        return .custom
    }
}

public struct TwoDPuppetBone: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var parentID: UUID?
    /// Layer this bone drives. Nil = pure control bone.
    public var layerID: UUID?
    public var role: TwoDPuppetPartRole
    /// Joint position in stage coords at rest.
    public var restPivot: TwoDPoint
    /// Bone tip in stage coords at rest (defines length/direction).
    public var restEnd: TwoDPoint
    /// Mesh-deform bend 0...1: raster parts warp as the bone rotates
    /// so elbows/shoulders bend instead of hinging.
    public var bendAmount: Float
    /// Spring secondary motion (hair, clothing) tuning.
    public var springStiffness: Float
    public var springDamping: Float
    public var isSecondary: Bool

    public init(
        id: UUID = UUID(), name: String, parentID: UUID? = nil,
        layerID: UUID? = nil, role: TwoDPuppetPartRole = .custom,
        restPivot: TwoDPoint, restEnd: TwoDPoint,
        bendAmount: Float = 0.35, springStiffness: Float = 0.18,
        springDamping: Float = 0.72, isSecondary: Bool = false
    ) {
        self.id = id; self.name = name; self.parentID = parentID
        self.layerID = layerID; self.role = role
        self.restPivot = restPivot; self.restEnd = restEnd
        self.bendAmount = bendAmount
        self.springStiffness = springStiffness
        self.springDamping = springDamping
        self.isSecondary = isSecondary
    }

    public var length: Float {
        hypot(restEnd.x - restPivot.x, restEnd.y - restPivot.y)
    }
    /// Rest direction of the bone, degrees (0 = +x, clockwise, y down).
    public var restAngleDegrees: Float {
        atan2(restEnd.y - restPivot.y, restEnd.x - restPivot.x) * 180 / .pi
    }
    public var isValid: Bool {
        !name.isEmpty && length > 0.001
            && restPivot.x.isFinite && restPivot.y.isFinite
            && restEnd.x.isFinite && restEnd.y.isFinite
            && (0...1).contains(bendAmount)
            && springStiffness.isFinite && springDamping.isFinite
    }
}

public struct TwoDPuppetIKChain: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var rootBoneID: UUID
    public var midBoneID: UUID
    public var endBoneID: UUID
    /// +1 bends the middle joint one way, -1 the other (pole).
    public var poleDirection: Float

    public init(id: UUID = UUID(), name: String, rootBoneID: UUID,
                midBoneID: UUID, endBoneID: UUID,
                poleDirection: Float = 1) {
        self.id = id; self.name = name
        self.rootBoneID = rootBoneID; self.midBoneID = midBoneID
        self.endBoneID = endBoneID
        self.poleDirection = poleDirection < 0 ? -1 : 1
    }
}

public struct TwoDPuppetFaceRig: Codable, Equatable, Sendable {
    public var mouthSwitchLayerID: UUID?
    public var blinkSwitchLayerID: UUID?
    public var headBoneID: UUID?
    public var browBoneID: UUID?
    /// Viseme name ("closed"/"half"/"open"/"wide"/"round") → switch child.
    public var mouthChildByViseme: [String: UUID]
    /// "open"/"closed" → blink switch child.
    public var blinkChildByState: [String: UUID]

    public init(mouthSwitchLayerID: UUID? = nil,
                blinkSwitchLayerID: UUID? = nil,
                headBoneID: UUID? = nil, browBoneID: UUID? = nil,
                mouthChildByViseme: [String: UUID] = [:],
                blinkChildByState: [String: UUID] = [:]) {
        self.mouthSwitchLayerID = mouthSwitchLayerID
        self.blinkSwitchLayerID = blinkSwitchLayerID
        self.headBoneID = headBoneID
        self.browBoneID = browBoneID
        self.mouthChildByViseme = mouthChildByViseme
        self.blinkChildByState = blinkChildByState
    }

    public static let visemes = ["closed", "half", "open", "wide", "round"]
}

public struct TwoDPuppetPoseEntry: Codable, Equatable, Sendable {
    public var boneID: UUID
    /// Local rotation offset from rest, degrees.
    public var rotationDegrees: Float
    public var offset: TwoDPoint
    public init(boneID: UUID, rotationDegrees: Float = 0,
                offset: TwoDPoint = .zero) {
        self.boneID = boneID
        self.rotationDegrees = rotationDegrees
        self.offset = offset
    }
}

public struct TwoDPuppetPose: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var entries: [TwoDPuppetPoseEntry]
    public var rootOffset: TwoDPoint
    public var mouthViseme: String?
    public var blink: Bool
    /// -1...1 brow raise.
    public var browRaise: Float
    /// -1...1 head turn (drives head bone + slight scale squash).
    public var headTurn: Float

    public init(id: UUID = UUID(), name: String = "Pose",
                entries: [TwoDPuppetPoseEntry] = [],
                rootOffset: TwoDPoint = .zero,
                mouthViseme: String? = nil, blink: Bool = false,
                browRaise: Float = 0, headTurn: Float = 0) {
        self.id = id; self.name = name; self.entries = entries
        self.rootOffset = rootOffset; self.mouthViseme = mouthViseme
        self.blink = blink; self.browRaise = browRaise
        self.headTurn = headTurn
    }

    public func rotation(for boneID: UUID) -> Float {
        entries.first { $0.boneID == boneID }?.rotationDegrees ?? 0
    }
    public func offset(for boneID: UUID) -> TwoDPoint {
        entries.first { $0.boneID == boneID }?.offset ?? .zero
    }
    public mutating func setRotation(_ degrees: Float, for boneID: UUID) {
        if let i = entries.firstIndex(where: { $0.boneID == boneID }) {
            entries[i].rotationDegrees = degrees
        } else {
            entries.append(TwoDPuppetPoseEntry(
                boneID: boneID, rotationDegrees: degrees))
        }
    }
    public mutating func setOffset(_ offset: TwoDPoint, for boneID: UUID) {
        if let i = entries.firstIndex(where: { $0.boneID == boneID }) {
            entries[i].offset = offset
        } else {
            entries.append(TwoDPuppetPoseEntry(
                boneID: boneID, offset: offset))
        }
    }
}

public struct TwoDPuppetPoseKeyframe: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var frame: Int
    public var interpolation: KeyInterpolation
    public var pose: TwoDPuppetPose
    public init(id: UUID = UUID(), frame: Int,
                interpolation: KeyInterpolation = .easeInOut,
                pose: TwoDPuppetPose) {
        self.id = id; self.frame = frame
        self.interpolation = interpolation; self.pose = pose
    }
}

public enum TwoDPuppetWalkStyle: String, Codable, Sendable, CaseIterable {
    case walk, run
    public var displayName: String { self == .walk ? "Walk" : "Run" }
    /// Frames per full cycle at 24fps.
    public var cycleFrames: Int { self == .walk ? 24 : 16 }
    public var swingDegrees: Float { self == .walk ? 28 : 48 }
    public var bobPixels: Float { self == .walk ? 10 : 26 }
    public var leanDegrees: Float { self == .walk ? 3 : 10 }
}

public struct TwoDPuppet: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var bones: [TwoDPuppetBone]
    public var ikChains: [TwoDPuppetIKChain]
    public var faceRig: TwoDPuppetFaceRig
    /// Pose library.
    public var poses: [TwoDPuppetPose]
    public var poseKeyframes: [TwoDPuppetPoseKeyframe]
    public var secondaryEnabled: Bool
    public var idleEnabled: Bool

    public init(id: UUID = UUID(), name: String,
                bones: [TwoDPuppetBone] = [],
                ikChains: [TwoDPuppetIKChain] = [],
                faceRig: TwoDPuppetFaceRig = TwoDPuppetFaceRig(),
                poses: [TwoDPuppetPose] = [],
                poseKeyframes: [TwoDPuppetPoseKeyframe] = [],
                secondaryEnabled: Bool = true,
                idleEnabled: Bool = true) {
        self.id = id; self.name = name; self.bones = bones
        self.ikChains = ikChains; self.faceRig = faceRig
        self.poses = poses; self.poseKeyframes = poseKeyframes
        self.secondaryEnabled = secondaryEnabled
        self.idleEnabled = idleEnabled
    }

    public func bone(id: UUID) -> TwoDPuppetBone? {
        bones.first { $0.id == id }
    }
    public func bone(role: TwoDPuppetPartRole) -> TwoDPuppetBone? {
        bones.first { $0.role == role }
    }
    public var rootBone: TwoDPuppetBone? {
        bones.first { $0.parentID == nil } ?? bones.first
    }
    public var isValid: Bool {
        !name.isEmpty && !bones.isEmpty
            && bones.allSatisfy(\.isValid)
            && Set(bones.map(\.id)).count == bones.count
            && bones.allSatisfy { bone in
                bone.parentID == nil
                    || bones.contains { $0.id == bone.parentID }
            }
    }

    public func restPose() -> TwoDPuppetPose {
        TwoDPuppetPose(name: "Rest", entries: bones.map {
            TwoDPuppetPoseEntry(boneID: $0.id)
        })
    }

    // MARK: Pose evaluation

    static func wrappedAngleDelta(_ from: Float, _ to: Float) -> Float {
        var d = (to - from).truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 }
        if d < -180 { d += 360 }
        return d
    }

    public func blendedPose(_ a: TwoDPuppetPose, _ b: TwoDPuppetPose,
                            amount rawAmount: Float) -> TwoDPuppetPose {
        let t = min(max(rawAmount, 0), 1)
        var result = a
        result.name = t < 0.5 ? a.name : b.name
        var idList: [UUID] = a.entries.map(\.boneID)
        idList += b.entries.map(\.boneID)
        idList += bones.map(\.id)
        let ids = Set(idList)
        result.entries = ids.map { id in
            let ra = a.rotation(for: id), rb = b.rotation(for: id)
            let oa = a.offset(for: id), ob = b.offset(for: id)
            return TwoDPuppetPoseEntry(
                boneID: id,
                rotationDegrees: ra + Self.wrappedAngleDelta(ra, rb) * t,
                offset: TwoDPoint(oa.x + (ob.x - oa.x) * t,
                                  oa.y + (ob.y - oa.y) * t))
        }
        result.rootOffset = TwoDPoint(
            a.rootOffset.x + (b.rootOffset.x - a.rootOffset.x) * t,
            a.rootOffset.y + (b.rootOffset.y - a.rootOffset.y) * t)
        result.mouthViseme = t < 0.5 ? a.mouthViseme : b.mouthViseme
        result.blink = t < 0.5 ? a.blink : b.blink
        result.browRaise = a.browRaise + (b.browRaise - a.browRaise) * t
        result.headTurn = a.headTurn + (b.headTurn - a.headTurn) * t
        return result
    }

    /// Pose from keyframes. `onTwos` quantizes sampling to even
    /// frames so motion holds like hand-drawn animation.
    public func pose(atFrame frame: Int, onTwos: Bool = true) -> TwoDPuppetPose {
        let sample = onTwos ? frame - ((frame % 2 + 2) % 2) : frame
        let keys = poseKeyframes.sorted { $0.frame < $1.frame }
        guard let first = keys.first, let last = keys.last else {
            return restPose()
        }
        if sample <= first.frame { return first.pose }
        if sample >= last.frame { return last.pose }
        for i in 0..<(keys.count - 1) {
            let a = keys[i], b = keys[i + 1]
            guard sample >= a.frame, sample <= b.frame else { continue }
            if sample == b.frame || a.interpolation == .constant {
                return sample == b.frame ? b.pose : a.pose
            }
            let t = Float(sample - a.frame) / Float(b.frame - a.frame)
            return blendedPose(a.pose, b.pose,
                               amount: a.interpolation.amount(at: t))
        }
        return last.pose
    }

    /// Full evaluation: keyframed pose + idle breathing/blink +
    /// spring secondary motion (deterministic from `startFrame`).
    public func evaluatedPose(atFrame frame: Int,
                              startFrame: Int = 0) -> TwoDPuppetPose {
        var result = pose(atFrame: frame)
        if idleEnabled {
            result = applyingIdle(to: result, frame: frame)
        }
        if secondaryEnabled {
            result = applyingSecondary(
                to: result, frame: frame, startFrame: startFrame)
        }
        return result
    }

    func applyingIdle(to pose: TwoDPuppetPose, frame: Int) -> TwoDPuppetPose {
        var result = pose
        let breath = sin(Float(frame) / 24 * 2 * .pi / 3.2) // ~3.2s breath
        if let torso = bone(role: .torso) {
            result.setRotation(
                result.rotation(for: torso.id) + breath * 1.2,
                for: torso.id)
        }
        if let head = bone(role: .head) {
            result.setRotation(
                result.rotation(for: head.id) + breath * 0.7,
                for: head.id)
        }
        result.rootOffset.y += breath * 2
        // Blink ~2 frames every ~3.5s unless the pose already blinks.
        let cycle = ((frame % 84) + 84) % 84
        if cycle < 2 { result.blink = true }
        return result
    }

    /// Spring follow-through for secondary bones (hair/clothes):
    /// each lags its parent's world rotation with stiffness/damping.
    func applyingSecondary(to pose: TwoDPuppetPose, frame: Int,
                           startFrame: Int) -> TwoDPuppetPose {
        let secondaries = bones.filter(\.isSecondary)
        guard !secondaries.isEmpty, frame >= startFrame else { return pose }
        var result = pose
        for bone in secondaries {
            guard let parentID = bone.parentID else { continue }
            var angle: Float = 0
            var velocity: Float = 0
            var previousParent: Float = 0
            let steps = min(frame - startFrame, 24 * 30)
            for step in 0...steps {
                let f = startFrame + step
                let p = self.pose(atFrame: f)
                let world = worldBones(pose: p)
                let parentAngle = world[parentID]?.rotationDegrees ?? 0
                let parentDelta = step == 0
                    ? 0 : Self.wrappedAngleDelta(previousParent, parentAngle)
                previousParent = parentAngle
                // Spring toward rest (0 local), kicked by parent motion.
                let accel = -bone.springStiffness * angle * 10
                    - (1 - min(max(bone.springDamping, 0), 0.99)) * velocity * 2
                    - parentDelta * 1.6
                velocity += accel / 24
                angle += velocity
            }
            result.setRotation(
                result.rotation(for: bone.id) + angle, for: bone.id)
        }
        return result
    }

    // MARK: FK

    public struct BoneWorld: Equatable, Sendable {
        public var pivot: TwoDPoint
        public var end: TwoDPoint
        /// World rotation offset from rest, degrees.
        public var rotationDegrees: Float
    }

    public func worldBones(pose: TwoDPuppetPose) -> [UUID: BoneWorld] {
        var result: [UUID: BoneWorld] = [:]
        func resolve(_ bone: TwoDPuppetBone, depth: Int) -> BoneWorld {
            if let cached = result[bone.id] { return cached }
            let local = pose.rotation(for: bone.id)
            let offset = pose.offset(for: bone.id)
            let world: BoneWorld
            if let parentID = bone.parentID, let parent = self.bone(id: parentID),
               depth < 64 {
                let pw = resolve(parent, depth: depth + 1)
                // Rest pivot carried by parent's rotation about its pivot.
                let restParent = parent.restPivot
                let dx = bone.restPivot.x - restParent.x
                let dy = bone.restPivot.y - restParent.y
                let r = pw.rotationDegrees * .pi / 180
                let pivot = TwoDPoint(
                    pw.pivot.x + dx * cos(r) - dy * sin(r) + offset.x,
                    pw.pivot.y + dx * sin(r) + dy * cos(r) + offset.y)
                let rotation = pw.rotationDegrees + local
                let angle = (bone.restAngleDegrees + rotation) * .pi / 180
                world = BoneWorld(
                    pivot: pivot,
                    end: TwoDPoint(pivot.x + cos(angle) * bone.length,
                                   pivot.y + sin(angle) * bone.length),
                    rotationDegrees: rotation)
            } else {
                let pivot = TwoDPoint(
                    bone.restPivot.x + pose.rootOffset.x + offset.x,
                    bone.restPivot.y + pose.rootOffset.y + offset.y)
                let angle = (bone.restAngleDegrees + local) * .pi / 180
                world = BoneWorld(
                    pivot: pivot,
                    end: TwoDPoint(pivot.x + cos(angle) * bone.length,
                                   pivot.y + sin(angle) * bone.length),
                    rotationDegrees: local)
            }
            result[bone.id] = world
            return world
        }
        for bone in bones { _ = resolve(bone, depth: 0) }
        return result
    }

    // MARK: IK

    /// Two-bone IK: rotate root+mid bones so the chain end reaches
    /// `target` (stage coords). Pole direction picks elbow/knee side.
    public func solvingIK(chainID: UUID, target: TwoDPoint,
                          pose: TwoDPuppetPose) -> TwoDPuppetPose {
        guard let chain = ikChains.first(where: { $0.id == chainID }),
              let root = bone(id: chain.rootBoneID),
              let mid = bone(id: chain.midBoneID),
              let end = bone(id: chain.endBoneID) else { return pose }
        var result = pose
        let world = worldBones(pose: pose)
        guard let rootWorld = world[root.id] else { return pose }
        let l1 = root.length
        let l2 = hypot(end.restPivot.x - mid.restPivot.x,
                       end.restPivot.y - mid.restPivot.y)
        guard l1 > 0, l2 > 0 else { return pose }
        let dx = target.x - rootWorld.pivot.x
        let dy = target.y - rootWorld.pivot.y
        var dist = hypot(dx, dy)
        dist = min(max(dist, abs(l1 - l2) + 0.001), l1 + l2 - 0.001)
        let targetAngle = atan2(dy, dx)
        let cosA = min(max((l1 * l1 + dist * dist - l2 * l2)
                           / (2 * l1 * dist), -1), 1)
        let a = acos(cosA)
        let pole: Float = chain.poleDirection < 0 ? -1 : 1
        let rootWorldAngle = targetAngle + pole * a
        // Elbow position, then mid direction.
        let elbow = TwoDPoint(
            rootWorld.pivot.x + cos(rootWorldAngle) * l1,
            rootWorld.pivot.y + sin(rootWorldAngle) * l1)
        let clampedTarget = TwoDPoint(
            rootWorld.pivot.x + cos(targetAngle) * dist,
            rootWorld.pivot.y + sin(targetAngle) * dist)
        let midWorldAngle = atan2(clampedTarget.y - elbow.y,
                                  clampedTarget.x - elbow.x)
        // Convert world directions to local pose rotations: local =
        // world direction - rest direction - ancestors' rotation.
        let ancestorRotation: Float = {
            guard let parentID = root.parentID else { return 0 }
            return world[parentID]?.rotationDegrees ?? 0
        }()
        let rootLocal = rootWorldAngle * 180 / .pi
            - root.restAngleDegrees - ancestorRotation
        let rootWorldRotation = ancestorRotation + rootLocal
        let midLocal = midWorldAngle * 180 / .pi
            - mid.restAngleDegrees - rootWorldRotation
        result.setRotation(rootLocal, for: root.id)
        result.setRotation(midLocal, for: mid.id)
        return result
    }

    // MARK: Pose library / keys

    public mutating func keyPose(_ pose: TwoDPuppetPose, atFrame frame: Int,
                                 interpolation: KeyInterpolation = .easeInOut) {
        if let i = poseKeyframes.firstIndex(where: { $0.frame == frame }) {
            poseKeyframes[i].pose = pose
            poseKeyframes[i].interpolation = interpolation
        } else {
            poseKeyframes.append(TwoDPuppetPoseKeyframe(
                frame: frame, interpolation: interpolation, pose: pose))
        }
        poseKeyframes.sort { $0.frame < $1.frame }
    }

    public mutating func savePose(_ pose: TwoDPuppetPose, named name: String) {
        var saved = pose
        saved.name = name
        if let i = poses.firstIndex(where: { $0.name == name }) {
            saved.id = poses[i].id
            poses[i] = saved
        } else {
            poses.append(saved)
        }
    }

    // MARK: Walk / run

    public func walkPose(phase rawPhase: Float,
                         style: TwoDPuppetWalkStyle) -> TwoDPuppetPose {
        var pose = restPose()
        pose.name = style.displayName
        let phase = rawPhase.truncatingRemainder(dividingBy: 1)
        let s = sin(phase * 2 * .pi)
        let swing = style.swingDegrees
        func set(_ role: TwoDPuppetPartRole, _ degrees: Float) {
            if let bone = bone(role: role) {
                pose.setRotation(degrees, for: bone.id)
            }
        }
        set(.thighLeft, s * swing)
        set(.thighRight, -s * swing)
        // Knees bend most as the leg swings through.
        set(.shinLeft, max(0, -cos(phase * 2 * .pi)) * swing * 1.1)
        set(.shinRight, max(0, cos(phase * 2 * .pi)) * swing * 1.1)
        set(.footLeft, s * swing * 0.35)
        set(.footRight, -s * swing * 0.35)
        // Arms counter-swing, elbows soft.
        set(.upperArmLeft, -s * swing * 0.75)
        set(.upperArmRight, s * swing * 0.75)
        set(.forearmLeft, -12 - max(0, s) * 14)
        set(.forearmRight, -12 - max(0, -s) * 14)
        set(.torso, style.leanDegrees + s * 2)
        set(.hips, -s * 3)
        set(.head, -style.leanDegrees * 0.6)
        pose.rootOffset.y = -abs(cos(phase * 2 * .pi)) * style.bobPixels
        return pose
    }

    public mutating func generateWalk(startFrame: Int, frames: Int,
                                      style: TwoDPuppetWalkStyle) {
        guard frames > 0 else { return }
        let cycle = style.cycleFrames
        var frame = startFrame
        while frame <= startFrame + frames {
            let phase = Float(frame - startFrame) / Float(cycle)
            keyPose(walkPose(phase: phase, style: style),
                    atFrame: frame, interpolation: .linear)
            frame += 4 // keys every 4 frames, holds on twos
        }
    }
}

// MARK: - Document integration

extension TwoDAnimationDocument {
    /// Build a puppet from the document's cutout/drawing layers:
    /// layer parenting becomes the bone hierarchy, pivots come from
    /// artwork bounds, roles are inferred from layer names, and
    /// arm/leg IK chains + face rig are wired when parts exist.
    public mutating func addPuppetFromLayers(name: String) -> TwoDPuppet? {
        let switchIDs = Set(layers.filter { $0.kind == .switchGroup }
            .map(\.id))
        let partLayers = layers.filter { layer in
            (layer.kind == .cutout || layer.kind == .drawing)
                && !(layer.parentID.map { switchIDs.contains($0) } ?? false)
                && !layer.name.lowercased().contains("background")
        }
        guard !partLayers.isEmpty else { return nil }
        var boneByLayer: [UUID: UUID] = [:]
        var bones: [TwoDPuppetBone] = []
        for layer in partLayers {
            let bounds = Self.artworkBounds(of: layer)
                ?? (min: TwoDPoint(Float(width) / 2 - 60, Float(height) / 2 - 60),
                    max: TwoDPoint(Float(width) / 2 + 60, Float(height) / 2 + 60))
            let role = TwoDPuppetPartRole.inferred(fromLayerName: layer.name)
            // Pivot at the joint end: top-center for limbs/head,
            // center otherwise.
            let pivot = TwoDPoint((bounds.min.x + bounds.max.x) / 2,
                                  bounds.min.y)
            let end = TwoDPoint(pivot.x, max(bounds.max.y, pivot.y + 40))
            let bone = TwoDPuppetBone(
                name: layer.name, layerID: layer.id, role: role,
                restPivot: pivot, restEnd: end,
                isSecondary: role == .hair || role == .clothing)
            boneByLayer[layer.id] = bone.id
            bones.append(bone)
        }
        for i in bones.indices {
            if let layerID = bones[i].layerID,
               let layer = layers.first(where: { $0.id == layerID }),
               let parentLayer = layer.parentID,
               let parentBone = boneByLayer[parentLayer] {
                bones[i].parentID = parentBone
            }
        }
        // Parent orphan parts under torso/hips so FK carries them.
        let anchor = bones.first { $0.role == .torso }
            ?? bones.first { $0.role == .hips }
            ?? bones.first { $0.role == .root }
        if let anchor {
            for i in bones.indices
            where bones[i].id != anchor.id && bones[i].parentID == nil {
                bones[i].parentID = anchor.id
            }
        }
        var puppet = TwoDPuppet(name: name, bones: bones)
        func chain(_ title: String, _ a: TwoDPuppetPartRole,
                   _ b: TwoDPuppetPartRole, _ c: TwoDPuppetPartRole,
                   pole: Float) {
            guard let root = puppet.bone(role: a),
                  let mid = puppet.bone(role: b),
                  let end = puppet.bone(role: c) else { return }
            puppet.ikChains.append(TwoDPuppetIKChain(
                name: title, rootBoneID: root.id, midBoneID: mid.id,
                endBoneID: end.id, poleDirection: pole))
        }
        chain("Arm L IK", .upperArmLeft, .forearmLeft, .handLeft, pole: 1)
        chain("Arm R IK", .upperArmRight, .forearmRight, .handRight, pole: -1)
        chain("Leg L IK", .thighLeft, .shinLeft, .footLeft, pole: -1)
        chain("Leg R IK", .thighRight, .shinRight, .footRight, pole: 1)
        // Face rig from switch layers named mouth/blink.
        for layer in layers where layer.kind == .switchGroup {
            let n = layer.name.lowercased()
            let children = layers.filter { $0.parentID == layer.id }
            if n.contains("mouth") {
                puppet.faceRig.mouthSwitchLayerID = layer.id
                for child in children {
                    let cn = child.name.lowercased()
                    for viseme in TwoDPuppetFaceRig.visemes
                    where cn.contains(viseme) {
                        puppet.faceRig.mouthChildByViseme[viseme] = child.id
                    }
                }
            }
            if n.contains("blink") || n.contains("eye") {
                puppet.faceRig.blinkSwitchLayerID = layer.id
                for child in children {
                    let cn = child.name.lowercased()
                    if cn.contains("closed") {
                        puppet.faceRig.blinkChildByState["closed"] = child.id
                    } else if cn.contains("open") {
                        puppet.faceRig.blinkChildByState["open"] = child.id
                    }
                }
            }
        }
        puppet.faceRig.headBoneID = puppet.bone(role: .head)?.id
        puppet.faceRig.browBoneID = puppet.bone(role: .brow)?.id
        puppet.poses = [puppet.restPose()]
        puppets.append(puppet)
        return puppet
    }

    static func artworkBounds(
        of layer: TwoDLayer
    ) -> (min: TwoDPoint, max: TwoDPoint)? {
        var points: [TwoDPoint] = []
        for cel in layer.cels {
            for stroke in cel.strokes { points += stroke.points }
            for fill in cel.fills { points += fill.points }
            for image in cel.images {
                points.append(image.position)
                points.append(TwoDPoint(image.position.x + image.size.x,
                                        image.position.y + image.size.y))
            }
        }
        guard let first = points.first else { return nil }
        var lo = first, hi = first
        for p in points {
            lo.x = min(lo.x, p.x); lo.y = min(lo.y, p.y)
            hi.x = max(hi.x, p.x); hi.y = max(hi.y, p.y)
        }
        return (lo, hi)
    }

    /// Bake evaluated poses into layer transform + switch keyframes
    /// every `step` frames (2 = on twos). Returns false if unknown.
    @discardableResult
    public mutating func bakePuppet(id: UUID, fromFrame: Int,
                                    toFrame: Int, step: Int = 2) -> Bool {
        guard let puppet = puppets.first(where: { $0.id == id }),
              fromFrame <= toFrame, step > 0 else { return false }
        var frame = fromFrame
        while frame <= toFrame {
            let pose = puppet.evaluatedPose(
                atFrame: frame, startFrame: fromFrame)
            applyPuppetPose(puppet, pose: pose, atFrame: frame)
            frame += step
        }
        return true
    }

    mutating func applyPuppetPose(_ puppet: TwoDPuppet,
                                  pose: TwoDPuppetPose, atFrame frame: Int) {
        for bone in puppet.bones {
            guard let layerID = bone.layerID,
                  layers.contains(where: { $0.id == layerID }) else { continue }
            var rotation = pose.rotation(for: bone.id)
            if bone.id == puppet.faceRig.browBoneID {
                rotation += pose.browRaise * -8
            }
            if bone.id == puppet.faceRig.headBoneID {
                rotation += pose.headTurn * 6
            }
            let isRoot = bone.parentID == nil
            let position = TwoDPoint(
                pose.offset(for: bone.id).x
                    + (isRoot ? pose.rootOffset.x : 0),
                pose.offset(for: bone.id).y
                    + (isRoot ? pose.rootOffset.y : 0))
            let scaleX: Float = bone.id == puppet.faceRig.headBoneID
                ? 1 - abs(pose.headTurn) * 0.12 : 1
            _ = setTransformKey(
                TwoDTransform(position: position,
                              rotationDegrees: rotation,
                              scale: TwoDPoint(scaleX, 1),
                              pivot: bone.restPivot),
                forLayer: layerID, atFrame: frame,
                interpolation: .constant)
            applyBendWarp(bone: bone, rotation: rotation)
        }
        // Face switches.
        if let mouthID = puppet.faceRig.mouthSwitchLayerID,
           let viseme = pose.mouthViseme,
           let child = puppet.faceRig.mouthChildByViseme[viseme] {
            setSwitchKey(childLayerID: child, forLayer: mouthID,
                         atFrame: frame)
        }
        if let blinkID = puppet.faceRig.blinkSwitchLayerID,
           let child = puppet.faceRig.blinkChildByState[
               pose.blink ? "closed" : "open"] {
            setSwitchKey(childLayerID: child, forLayer: blinkID,
                         atFrame: frame)
        }
    }

    /// Mesh-deform bend: warp raster parts proportionally to bone
    /// rotation so joints bend smoothly instead of hinging.
    mutating func applyBendWarp(bone: TwoDPuppetBone, rotation: Float) {
        guard bone.bendAmount > 0, abs(rotation) > 0.5,
              let layerID = bone.layerID,
              let li = layers.firstIndex(where: { $0.id == layerID })
        else { return }
        let bend = min(abs(rotation) / 90, 1) * bone.bendAmount * 36
            * (rotation < 0 ? -1 : 1)
        for ci in layers[li].cels.indices {
            for ii in layers[li].cels[ci].images.indices {
                var warp = TwoDRasterWarp(columns: 8, rows: 8)
                for row in 0...8 {
                    let v = Float(row) / 8
                    let dx = sin(v * .pi) * bend
                    for col in 0...8 {
                        warp.displacements[row * 9 + col] =
                            TwoDPoint(dx, 0)
                    }
                }
                layers[li].cels[ci].images[ii].warp =
                    warp.isIdentity ? nil : warp
            }
        }
    }

    mutating func setSwitchKey(childLayerID: UUID, forLayer id: UUID,
                               atFrame frame: Int) {
        guard let li = layers.firstIndex(where: { $0.id == id }) else { return }
        if let ki = layers[li].switchKeyframes.firstIndex(
            where: { $0.frame == frame }) {
            layers[li].switchKeyframes[ki].childLayerID = childLayerID
        } else {
            layers[li].switchKeyframes.append(TwoDSwitchKeyframe(
                frame: frame, childLayerID: childLayerID))
            layers[li].switchKeyframes.sort { $0.frame < $1.frame }
        }
    }

    /// Convert puppet animation to hand-editable cels: bake on twos,
    /// then stamp a cel per drawing on each puppet layer (artwork
    /// copied from the rest cel) and clear transform keys in range,
    /// leaving ordinary cels + holds an animator can redraw.
    @discardableResult
    public mutating func convertPuppetToCels(
        id: UUID, fromFrame: Int, toFrame: Int
    ) -> Bool {
        guard let puppet = puppets.first(where: { $0.id == id }) else {
            return false
        }
        guard bakePuppet(id: id, fromFrame: fromFrame,
                         toFrame: toFrame, step: 2) else { return false }
        for bone in puppet.bones {
            guard let layerID = bone.layerID,
                  let li = layers.firstIndex(where: { $0.id == layerID }),
                  let restCel = layers[li].exposedCel(atFrame: fromFrame)
            else { continue }
            var frame = fromFrame
            while frame <= toFrame {
                if let existing = layers[li].cels.firstIndex(
                    where: { $0.frame == frame }) {
                    if layers[li].cels[existing].role == nil {
                        layers[li].cels[existing].role =
                            frame == fromFrame ? .key : .inbetween
                    }
                } else {
                    var cel = restCel
                    cel.id = UUID()
                    cel.frame = frame
                    cel.role = frame == fromFrame ? .key : .inbetween
                    layers[li].cels.append(cel)
                }
                frame += 2
            }
            layers[li].cels.sort { $0.frame < $1.frame }
            layers[li].kind = .drawing
        }
        return true
    }

    // MARK: Puppet library (.toonpuppet JSON)

    public func puppetLibraryData(id: UUID) -> Data? {
        guard let puppet = puppets.first(where: { $0.id == id }) else {
            return nil
        }
        var layerIDList: [UUID] = puppet.bones.compactMap(\.layerID)
        if let mouth = puppet.faceRig.mouthSwitchLayerID {
            layerIDList.append(mouth)
        }
        if let blink = puppet.faceRig.blinkSwitchLayerID {
            layerIDList.append(blink)
        }
        let layerIDs = Set(layerIDList)
        let partLayers = layers.filter {
            layerIDs.contains($0.id)
                || ($0.parentID.map { layerIDs.contains($0) } ?? false)
        }
        let file = TwoDPuppetLibraryFile(puppet: puppet, layers: partLayers)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try? encoder.encode(file)
    }

    @discardableResult
    public mutating func importPuppetLibrary(data: Data) -> Bool {
        guard let file = try? JSONDecoder().decode(
            TwoDPuppetLibraryFile.self, from: data),
            file.puppet.isValid else { return false }
        // Keys outside the scene range make the document invalid, so grow
        // the range to fit the imported motion instead of dropping keys.
        let keyFrames = file.puppet.poseKeyframes.map(\.frame)
            + file.layers.flatMap { layer in
                layer.transformKeyframes.map(\.frame)
                    + layer.switchKeyframes.map(\.frame) + layer.cels.map(\.frame)
            }
        startFrame = min(startFrame, keyFrames.min() ?? startFrame)
        endFrame = max(endFrame, keyFrames.max() ?? endFrame)
        // Remap every id so importing twice never collides.
        var layerMap: [UUID: UUID] = [:]
        for layer in file.layers { layerMap[layer.id] = UUID() }
        var boneMap: [UUID: UUID] = [:]
        for bone in file.puppet.bones { boneMap[bone.id] = UUID() }
        for var layer in file.layers {
            layer.id = layerMap[layer.id] ?? layer.id
            layer.parentID = layer.parentID.flatMap { layerMap[$0] }
            layer.switchKeyframes = layer.switchKeyframes.map {
                TwoDSwitchKeyframe(
                    frame: $0.frame,
                    childLayerID: layerMap[$0.childLayerID] ?? $0.childLayerID)
            }
            layers.append(layer)
        }
        var puppet = file.puppet
        puppet.id = UUID()
        puppet.bones = puppet.bones.map { bone in
            var b = bone
            b.id = boneMap[bone.id] ?? bone.id
            b.parentID = bone.parentID.flatMap { boneMap[$0] }
            b.layerID = bone.layerID.flatMap { layerMap[$0] }
            return b
        }
        puppet.ikChains = puppet.ikChains.map { chain in
            var c = chain
            c.id = UUID()
            c.rootBoneID = boneMap[chain.rootBoneID] ?? chain.rootBoneID
            c.midBoneID = boneMap[chain.midBoneID] ?? chain.midBoneID
            c.endBoneID = boneMap[chain.endBoneID] ?? chain.endBoneID
            return c
        }
        puppet.faceRig.mouthSwitchLayerID =
            puppet.faceRig.mouthSwitchLayerID.flatMap { layerMap[$0] }
        puppet.faceRig.blinkSwitchLayerID =
            puppet.faceRig.blinkSwitchLayerID.flatMap { layerMap[$0] }
        puppet.faceRig.headBoneID =
            puppet.faceRig.headBoneID.flatMap { boneMap[$0] }
        puppet.faceRig.browBoneID =
            puppet.faceRig.browBoneID.flatMap { boneMap[$0] }
        puppet.faceRig.mouthChildByViseme =
            puppet.faceRig.mouthChildByViseme.mapValues {
                layerMap[$0] ?? $0
            }
        puppet.faceRig.blinkChildByState =
            puppet.faceRig.blinkChildByState.mapValues {
                layerMap[$0] ?? $0
            }
        func remapPose(_ pose: TwoDPuppetPose) -> TwoDPuppetPose {
            var p = pose
            p.entries = pose.entries.map {
                TwoDPuppetPoseEntry(
                    boneID: boneMap[$0.boneID] ?? $0.boneID,
                    rotationDegrees: $0.rotationDegrees, offset: $0.offset)
            }
            return p
        }
        puppet.poses = puppet.poses.map(remapPose)
        puppet.poseKeyframes = puppet.poseKeyframes.map {
            TwoDPuppetPoseKeyframe(
                frame: $0.frame, interpolation: $0.interpolation,
                pose: remapPose($0.pose))
        }
        puppets.append(puppet)
        return true
    }
}

public struct TwoDPuppetLibraryFile: Codable, Equatable, Sendable {
    public var version: Int = 1
    public var puppet: TwoDPuppet
    public var layers: [TwoDLayer]
    public init(puppet: TwoDPuppet, layers: [TwoDLayer]) {
        self.puppet = puppet
        self.layers = layers
    }
}

// MARK: - Sample puppets (Kai / Mara)

/// Programmatic sample puppets built from drawn parts in the Glass
/// Lung palette — Kai locked (short dark hair, olive jacket, white
/// tee, blue jeans), Mara locked (dark bob, maroon suit). Ships as
/// the tutorial practice scene and a starting point in the library.
public enum TwoDPuppetSample {
    private static func uuid(_ seed: String, _ index: Int) -> UUID {
        var hash: UInt32 = 5381
        for byte in seed.utf8 { hash = hash &* 33 &+ UInt32(byte) }
        hash = hash &* 33 &+ UInt32(index >> 16)
        let text = String(format: "7e570000-0000-4000-8000-%08x%04x",
                          hash, index & 0xffff)
        return UUID(uuidString: text) ?? UUID()
    }
    private static func color(_ name: String) -> Vec4 {
        GlassLungPalette.color(named: name)?.vec4 ?? Vec4(1, 1, 1, 1)
    }

    public static func kaiDocument() -> TwoDAnimationDocument {
        document(seed: "puppet-kai", name: "Kai",
                 outfit: "kai-jacket", pants: "kai-pants",
                 hairStyle: .kai)
    }
    public static func maraDocument() -> TwoDAnimationDocument {
        document(seed: "puppet-mara", name: "Mara",
                 outfit: "mara-maroon", pants: "mara-maroon",
                 hairStyle: .mara)
    }

    private enum HairStyle { case kai, mara }

    private static func document(
        seed: String, name: String, outfit: String, pants: String,
        hairStyle: HairStyle
    ) -> TwoDAnimationDocument {
        // Part spec: index, layer name, role, parent index, polygon,
        // fill color, pivot, tip.
        struct Part {
            var index: Int; var title: String
            var role: TwoDPuppetPartRole; var parent: Int?
            var points: [(Float, Float)]; var fill: String
            var pivot: (Float, Float); var tip: (Float, Float)
            var secondary = false
        }
        // Character centered x=960, head ~170-380, feet ~990.
        let hairPoints: [(Float, Float)] = hairStyle == .kai
            ? [(862, 285), (870, 185), (950, 150), (1040, 175),
               (1062, 270), (1015, 235), (960, 255), (905, 230)]
            : [(855, 360), (858, 190), (940, 148), (1045, 170),
               (1068, 365), (1020, 300), (1005, 225),
               (915, 225), (900, 305)]
        let parts: [Part] = [
            Part(index: 10, title: "\(name) Upper Arm R",
                 role: .upperArmRight, parent: 2,
                 points: [(830, 430), (770, 450), (720, 620), (790, 640)],
                 fill: outfit, pivot: (825, 445), tip: (755, 630)),
            Part(index: 11, title: "\(name) Forearm R",
                 role: .forearmRight, parent: 10,
                 points: [(720, 620), (790, 640), (770, 790), (705, 775)],
                 fill: outfit, pivot: (755, 630), tip: (738, 782)),
            Part(index: 12, title: "\(name) Hand R",
                 role: .handRight, parent: 11,
                 points: [(705, 775), (770, 790), (762, 845), (700, 832)],
                 fill: "kai-skin", pivot: (738, 782), tip: (732, 838)),
            Part(index: 13, title: "\(name) Thigh R",
                 role: .thighRight, parent: 1,
                 points: [(880, 680), (950, 680), (940, 830), (872, 830)],
                 fill: pants, pivot: (915, 685), tip: (906, 828)),
            Part(index: 14, title: "\(name) Shin R",
                 role: .shinRight, parent: 13,
                 points: [(872, 830), (940, 830), (935, 965), (878, 965)],
                 fill: pants, pivot: (906, 828), tip: (906, 962)),
            Part(index: 15, title: "\(name) Foot R",
                 role: .footRight, parent: 14,
                 points: [(878, 962), (935, 962), (975, 992), (870, 992)],
                 fill: "ink", pivot: (906, 962), tip: (960, 990)),
            Part(index: 1, title: "\(name) Hips",
                 role: .hips, parent: nil,
                 points: [(845, 600), (1075, 600), (1060, 700), (860, 700)],
                 fill: pants, pivot: (960, 640), tip: (960, 700)),
            Part(index: 2, title: "\(name) Torso",
                 role: .torso, parent: 1,
                 points: [(825, 405), (1095, 405), (1075, 615), (845, 615)],
                 fill: outfit, pivot: (960, 600), tip: (960, 410)),
            Part(index: 3, title: "\(name) Head",
                 role: .head, parent: 2,
                 points: [(875, 200), (1045, 200), (1055, 330),
                          (990, 395), (930, 395), (865, 330)],
                 fill: "kai-skin", pivot: (960, 385), tip: (960, 205)),
            Part(index: 4, title: "\(name) Hair",
                 role: .hair, parent: 3,
                 points: hairPoints,
                 fill: "kai-hair", pivot: (960, 210), tip: (960, 155),
                 secondary: true),
            Part(index: 16, title: "\(name) Thigh L",
                 role: .thighLeft, parent: 1,
                 points: [(970, 680), (1045, 680), (1052, 830), (982, 830)],
                 fill: pants, pivot: (1008, 685), tip: (1016, 828)),
            Part(index: 17, title: "\(name) Shin L",
                 role: .shinLeft, parent: 16,
                 points: [(982, 830), (1052, 830), (1046, 965), (990, 965)],
                 fill: pants, pivot: (1016, 828), tip: (1018, 962)),
            Part(index: 18, title: "\(name) Foot L",
                 role: .footLeft, parent: 17,
                 points: [(990, 962), (1046, 962), (1088, 992), (982, 992)],
                 fill: "ink", pivot: (1018, 962), tip: (1072, 990)),
            Part(index: 19, title: "\(name) Upper Arm L",
                 role: .upperArmLeft, parent: 2,
                 points: [(1090, 430), (1152, 450), (1202, 620), (1132, 640)],
                 fill: outfit, pivot: (1096, 445), tip: (1167, 630)),
            Part(index: 20, title: "\(name) Forearm L",
                 role: .forearmLeft, parent: 19,
                 points: [(1132, 640), (1202, 620), (1218, 775), (1152, 790)],
                 fill: outfit, pivot: (1167, 630), tip: (1185, 782)),
            Part(index: 21, title: "\(name) Hand L",
                 role: .handLeft, parent: 20,
                 points: [(1152, 790), (1218, 775), (1222, 832), (1160, 845)],
                 fill: "kai-skin", pivot: (1185, 782), tip: (1190, 838)),
        ]
        func layerID(_ index: Int) -> UUID { uuid(seed, index) }
        var layers: [TwoDLayer] = [
            TwoDLayer(
                id: uuid(seed, 90), name: "Background", kind: .drawing,
                cels: [TwoDCel(
                    id: uuid(seed, 900), frame: 0,
                    fills: [TwoDFill(
                        id: uuid(seed, 901),
                        points: [TwoDPoint(0, 0), TwoDPoint(1920, 0),
                                 TwoDPoint(1920, 1080), TwoDPoint(0, 1080)],
                        color: color("wall-dark"))])]),
        ]
        for part in parts {
            let pts = part.points.map { TwoDPoint($0.0, $0.1) }
            layers.append(TwoDLayer(
                id: layerID(part.index), name: part.title, kind: .cutout,
                parentID: part.parent.map(layerID),
                cels: [TwoDCel(
                    id: uuid(seed, part.index * 100), frame: 0,
                    strokes: [TwoDStroke(
                        id: uuid(seed, part.index * 100 + 1),
                        points: pts + [pts[0]], color: color("ink"),
                        width: 7)],
                    fills: [TwoDFill(
                        id: uuid(seed, part.index * 100 + 2),
                        points: pts, color: color(part.fill),
                        shadeColor: color("teal-grey"))])]))
        }
        // Face: mouth + blink switch layers parented to the head.
        func switchLayer(
            _ index: Int, _ title: String,
            _ children: [(String, [(Float, Float)])]
        ) -> [TwoDLayer] {
            var result = [TwoDLayer(
                id: layerID(index), name: title, kind: .switchGroup,
                parentID: layerID(3))]
            for (offset, child) in children.enumerated() {
                result.append(TwoDLayer(
                    id: uuid(seed, index * 10 + offset + 1),
                    name: child.0, kind: .drawing,
                    parentID: layerID(index),
                    cels: [TwoDCel(
                        id: uuid(seed, index * 100 + offset), frame: 0,
                        strokes: [TwoDStroke(
                            id: uuid(seed, index * 100 + 50 + offset),
                            points: child.1.map { TwoDPoint($0.0, $0.1) },
                            color: color("ink"), width: 9)])]))
            }
            return result
        }
        layers += switchLayer(30, "\(name) Mouth (switch)", [
            ("Mouth Closed", [(918, 345), (960, 350), (1002, 345)]),
            ("Mouth Half", [(918, 340), (960, 332), (1002, 340),
                            (960, 362), (918, 340)]),
            ("Mouth Open", [(912, 335), (960, 325), (1008, 335),
                            (995, 375), (960, 385), (925, 375),
                            (912, 335)]),
            ("Mouth Wide", [(905, 342), (960, 335), (1015, 342),
                            (960, 358), (905, 342)]),
            ("Mouth Round", [(942, 332), (978, 332), (985, 352),
                             (978, 372), (942, 372), (935, 352),
                             (942, 332)]),
        ])
        layers += switchLayer(40, "\(name) Blink (switch)", [
            ("Eyes Open", [(905, 285), (928, 278), (950, 285),
                           (970, 285), (993, 278), (1015, 285)]),
            ("Eyes Closed", [(905, 288), (928, 292), (950, 288),
                             (970, 288), (993, 292), (1015, 288)]),
        ])
        var doc = TwoDAnimationDocument(
            name: "\(name) Puppet — Tutorial Practice",
            width: 1920, height: 1080, fps: 24,
            startFrame: 0, endFrame: 95,
            backgroundColor: color("wall-dark"),
            layers: layers, look: .glassLung)
        guard var puppet = doc.addPuppetFromLayers(name: name) else {
            return doc
        }
        // Correct pivots/tips to the authored joints (bounds-based
        // guesses from addPuppetFromLayers are only a starting point).
        for part in parts {
            if let i = puppet.bones.firstIndex(
                where: { $0.layerID == layerID(part.index) }) {
                puppet.bones[i].restPivot =
                    TwoDPoint(part.pivot.0, part.pivot.1)
                puppet.bones[i].restEnd =
                    TwoDPoint(part.tip.0, part.tip.1)
                puppet.bones[i].isSecondary = part.secondary
            }
        }
        // Pose library.
        func pose(_ title: String,
                   _ rotations: [(TwoDPuppetPartRole, Float)],
                   mouth: String? = "closed", brow: Float = 0,
                   headTurn: Float = 0) -> TwoDPuppetPose {
            var p = puppet.restPose()
            p.name = title
            p.mouthViseme = mouth
            p.browRaise = brow
            p.headTurn = headTurn
            for (role, degrees) in rotations {
                if let bone = puppet.bone(role: role) {
                    p.setRotation(degrees, for: bone.id)
                }
            }
            return p
        }
        puppet.poses = [TwoDPuppetPose]([
            puppet.restPose(),
            pose("Wave", [(.upperArmLeft, -140), (.forearmLeft, -25),
                          (.head, 6)], mouth: "half", brow: 0.5),
            pose("Point", [(.upperArmLeft, -82), (.forearmLeft, -4),
                           (.torso, 5), (.head, -4)],
                 mouth: "open", brow: -0.4),
            pose("Listening", [(.upperArmRight, -55),
                               (.forearmRight, -120), (.head, 9),
                               (.torso, 4)], mouth: "closed"),
            pose("Resolve", [(.torso, 7), (.head, -5),
                             (.upperArmLeft, 18), (.upperArmRight, -18),
                             (.forearmLeft, -30), (.forearmRight, 30)],
                 mouth: "closed", brow: -0.7),
        ])
        // Deterministic ids so the shipped sample is stable.
        var boneMap: [UUID: UUID] = [:]
        for (offset, bone) in puppet.bones.enumerated() {
            boneMap[bone.id] = uuid(seed, 500 + offset)
        }
        puppet.id = uuid(seed, 499)
        puppet.bones = puppet.bones.map { bone in
            var b = bone
            b.id = boneMap[bone.id] ?? bone.id
            b.parentID = bone.parentID.flatMap { boneMap[$0] }
            return b
        }
        puppet.ikChains = puppet.ikChains.enumerated().map { offset, chain in
            var c = chain
            c.id = uuid(seed, 600 + offset)
            c.rootBoneID = boneMap[chain.rootBoneID] ?? chain.rootBoneID
            c.midBoneID = boneMap[chain.midBoneID] ?? chain.midBoneID
            c.endBoneID = boneMap[chain.endBoneID] ?? chain.endBoneID
            return c
        }
        puppet.faceRig.headBoneID =
            puppet.faceRig.headBoneID.flatMap { boneMap[$0] }
        puppet.faceRig.browBoneID =
            puppet.faceRig.browBoneID.flatMap { boneMap[$0] }
        puppet.poses = puppet.poses.enumerated().map { offset, pose in
            var p = pose
            p.id = uuid(seed, 700 + offset)
            p.entries = pose.entries.map {
                TwoDPuppetPoseEntry(
                    boneID: boneMap[$0.boneID] ?? $0.boneID,
                    rotationDegrees: $0.rotationDegrees, offset: $0.offset)
            }
            return p
        }
        // Walk cycle keyed + baked so Play works immediately.
        puppet.generateWalk(startFrame: 0, frames: 95, style: .walk)
        doc.puppets = [puppet]
        _ = doc.bakePuppet(id: puppet.id, fromFrame: 0, toFrame: 95, step: 2)
        // Deterministic key ids (bake mints random UUIDs).
        for li in doc.layers.indices {
            for ki in doc.layers[li].transformKeyframes.indices {
                doc.layers[li].transformKeyframes[ki].id = uuid(
                    seed, 10_000 + li * 1000
                        + doc.layers[li].transformKeyframes[ki].frame)
            }
            for ki in doc.layers[li].switchKeyframes.indices {
                doc.layers[li].switchKeyframes[ki].id = uuid(
                    seed, 50_000 + li * 1000
                        + doc.layers[li].switchKeyframes[ki].frame)
            }
        }
        for pi in doc.puppets.indices {
            for ki in doc.puppets[pi].poseKeyframes.indices {
                doc.puppets[pi].poseKeyframes[ki].id = uuid(
                    seed, 90_000 + doc.puppets[pi].poseKeyframes[ki].frame)
                doc.puppets[pi].poseKeyframes[ki].pose.id = uuid(
                    seed, 95_000 + doc.puppets[pi].poseKeyframes[ki].frame)
            }
        }
        return doc
    }
}
