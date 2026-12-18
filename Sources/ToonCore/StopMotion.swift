import Foundation

/// Procedural stop-motion motion for the Sakerton sample scene.
///
/// The motion is a pure function of the (stepped) scene time, so the same
/// frame always gives the same pose. With `Timeline.stepSize == 2` the pose
/// holds for two frames ("on twos", 12 fps on a 24 fps timeline), like the
/// Blender STEPPED F-curve modifier in the film.
public struct StopMotionAnimator: Equatable, Sendable {
    /// One gentle idle motion, applied around the node's own origin.
    public struct Motion: Equatable, Sendable {
        /// Vertical bob in meters.
        public var bob: Float
        /// Sway around the Y axis in radians.
        public var swayY: Float
        /// Nod around the X axis in radians.
        public var nodX: Float
        /// Seconds for one full cycle.
        public var period: Double
        /// Phase offset, 0...1 of a cycle.
        public var phase: Double

        public init(bob: Float = 0, swayY: Float = 0, nodX: Float = 0, period: Double = 2.0, phase: Double = 0) {
            self.bob = bob
            self.swayY = swayY
            self.nodX = nodX
            self.period = period
            self.phase = phase
        }
    }

    /// Motions keyed by node name.
    public var motions: [String: Motion]
    /// When false, `animatedScene` returns the scene unchanged.
    public var enabled: Bool

    public init(enabled: Bool = true) {
        self.enabled = enabled
        self.motions = [
            // Root of the hero dog: slow breathing bob and a small weight shift.
            "Sakerton": Motion(bob: 0.010, swayY: 0.020, period: 3.0, phase: 0.0),
            // Head: gentle nod and look-around.
            "Head": Motion(swayY: 0.030, nodX: 0.045, period: 2.0, phase: 0.25),
            // Tail: quick wag.
            "Tail": Motion(swayY: 0.30, period: 0.75, phase: 0.0),
            // Floppy right ear: soft flap.
            "Ear.R": Motion(nodX: 0.12, period: 1.5, phase: 0.1),
            // Scarf tail: small flutter.
            "Scarf": Motion(swayY: 0.05, nodX: 0.02, period: 2.5, phase: 0.4),
        ]
    }

    /// Returns a copy of the scene with the named instances moved for `time`
    /// (seconds of stepped scene time).
    public func animatedScene(_ scene: Scene, time: Double) -> Scene {
        guard enabled, time.isFinite else { return scene }
        var copy = scene
        for index in copy.instances.indices {
            let name = copy.instances[index].name
            guard let motion = motions[name], motion.period > 0 else { continue }
            let angle = 2 * Double.pi * (time / motion.period + motion.phase)
            let bob = motion.bob * Float(sin(angle))
            let sway = motion.swayY * Float(sin(angle))
            let nod = motion.nodX * Float(sin(angle * 2.0))
            let delta = Mat4.translation(Vec3(0, bob, 0)) * Mat4.rotationY(sway) * Mat4.rotationX(nod)
            // Apply the motion in the node's local space so it rotates
            // around its own origin and keeps its placed translation.
            copy.instances[index].worldMatrix = copy.instances[index].worldMatrix * delta
        }
        return copy
    }
}
