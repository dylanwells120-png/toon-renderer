import Foundation

/// How the value moves from one keyframe to the next.
public enum KeyInterpolation: String, Codable, Sendable, CaseIterable {
    /// Stop-motion hold: the value stays until the next key, then snaps.
    case constant
    /// Straight line between the two keys.
    case linear
    /// Smooth ease in and out (smoothstep) between the two keys.
    case ease
    /// Slow start, fast finish.
    case easeIn = "ease_in"
    /// Fast start, slow finish (settles into the pose).
    case easeOut = "ease_out"
    /// Smoothstep ease in and out (explicit name for `ease`).
    case easeInOut = "ease_in_out"

    public var displayName: String {
        switch self {
        case .constant: return "Constant (Hold)"
        case .linear: return "Linear"
        case .ease: return "Ease"
        case .easeIn: return "Ease In"
        case .easeOut: return "Ease Out"
        case .easeInOut: return "Ease In-Out"
        }
    }
}

/// A property that can be keyframed.
///
/// The channel meaning depends on the target:
/// - mesh object: `position`, `rotation`, `scale`
/// - camera: `position`, `rotation`, `fov`
/// - light: `color`, `intensity`
public enum AnimationChannel: String, Codable, Sendable, CaseIterable {
    case position
    case rotation
    case scale
    case fov
    case color
    case intensity

    public var displayName: String {
        switch self {
        case .position: return "Position"
        case .rotation: return "Rotation"
        case .scale: return "Scale"
        case .fov: return "FOV"
        case .color: return "Color"
        case .intensity: return "Intensity"
        }
    }
}

/// One key: a value at an integer frame. Scalar channels (FOV, intensity)
/// store their value in `value.x`.
public struct Keyframe: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var frame: Int
    public var interpolation: KeyInterpolation
    public var value: Vec3

    public init(
        id: UUID = UUID(),
        frame: Int,
        interpolation: KeyInterpolation = .constant,
        value: Vec3
    ) {
        self.id = id
        self.frame = frame
        self.interpolation = interpolation
        self.value = value
    }
}

/// Keyframes for one property of one object, camera or light.
public struct KeyframeTrack: Codable, Equatable, Sendable {
    public var targetID: UUID
    public var channel: AnimationChannel
    public var keyframes: [Keyframe]

    public init(targetID: UUID, channel: AnimationChannel, keyframes: [Keyframe] = []) {
        self.targetID = targetID
        self.channel = channel
        self.keyframes = keyframes.sorted { $0.frame < $1.frame }
    }

    /// Keys in frame order.
    public var sortedKeyframes: [Keyframe] {
        keyframes.sorted { $0.frame < $1.frame }
    }

    /// Frames that have a key, in order.
    public var frames: [Int] {
        sortedKeyframes.map(\.frame)
    }

    /// Value at `frame`. Before the first key and after the last key the
    /// value holds. Between two keys the earlier key's interpolation is used.
    /// Returns nil only when the track has no keys.
    public func value(atFrame frame: Int) -> Vec3? {
        let keys = sortedKeyframes
        guard let first = keys.first, let last = keys.last else { return nil }
        if frame <= first.frame { return first.value }
        if frame >= last.frame { return last.value }

        for index in 0..<(keys.count - 1) {
            let a = keys[index]
            let b = keys[index + 1]
            guard frame >= a.frame, frame <= b.frame else { continue }
            if b.frame == a.frame || frame == b.frame { return b.value }
            let t = Float(frame - a.frame) / Float(b.frame - a.frame)
            let curved = a.interpolation.amount(at: t)
            return a.value + (b.value - a.value) * curved
        }
        return last.value
    }
}
