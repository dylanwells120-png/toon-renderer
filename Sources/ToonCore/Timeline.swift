import Foundation

/// Frame-accurate timeline.
///
/// Frames are integers and the scene time is always `frame / fps`. Playback
/// only moves the current frame when a whole frame has elapsed, and loops
/// from `endFrame` back to `startFrame`. Rendering a frame never depends on
/// wall-clock time, so the same frame gives the same image.
public struct Timeline: Equatable, Sendable {
    public let fps: Double
    public let startFrame: Int
    public let endFrame: Int
    /// Stop-motion hold in frames: 2 = "on twos" (12 fps on a 24 fps
    /// timeline), 1 = "on ones" (hero close-ups).
    public let stepSize: Int
    /// Shifts the hold pattern so two characters do not pop on the same
    /// frames (Blender STEPPED modifier `frame_offset`).
    public let stepOffset: Int
    public private(set) var currentFrame: Int
    public private(set) var isPlaying: Bool

    /// Fractional frames carried over while playing.
    private var frameAccumulator: Double

    public init(
        fps: Double = 24,
        startFrame: Int = 0,
        endFrame: Int = 23,
        currentFrame: Int = 0,
        stepSize: Int = 2,
        stepOffset: Int = 0
    ) {
        precondition(fps > 0 && fps.isFinite, "fps must be a positive number")
        let low = min(startFrame, endFrame)
        let high = max(startFrame, endFrame)
        self.fps = fps
        self.startFrame = low
        self.endFrame = high
        self.stepSize = max(1, stepSize)
        self.stepOffset = stepOffset
        self.currentFrame = min(max(currentFrame, low), high)
        self.isPlaying = false
        self.frameAccumulator = 0
    }

    /// Frame rate the animation actually moves at. "On twos" at 24 fps
    /// gives 12 fps.
    public var effectiveFPS: Double {
        fps / Double(stepSize)
    }

    /// The frame whose pose is shown at `frame`. With step size 2 the pose
    /// holds for two frames: 0,1 -> 0; 2,3 -> 2. With step offset 1 the hold
    /// pattern shifts by one frame: 1,2 -> 1; 3,4 -> 3.
    public func steppedFrame(forFrame frame: Int) -> Int {
        let relative = frame - startFrame - stepOffset
        let held = Int((Double(relative) / Double(stepSize)).rounded(.down)) * stepSize + stepOffset
        return min(max(startFrame + held, startFrame), endFrame)
    }

    /// Scene time of the held pose shown at `frame`.
    public func steppedTime(forFrame frame: Int) -> Double {
        time(forFrame: steppedFrame(forFrame: frame))
    }

    /// The held pose frame for the current timeline frame.
    public var steppedCurrentFrame: Int {
        steppedFrame(forFrame: currentFrame)
    }

    /// Scene time of the held pose for the current timeline frame.
    public var steppedCurrentTime: Double {
        steppedTime(forFrame: currentFrame)
    }

    /// Number of frames in the range, inclusive.
    public var frameCount: Int {
        endFrame - startFrame + 1
    }

    /// Length of the range in seconds.
    public var duration: Double {
        Double(frameCount) / fps
    }

    /// Scene time of a frame in seconds.
    public func time(forFrame frame: Int) -> Double {
        Double(frame) / fps
    }

    /// Scene time of the current frame in seconds.
    public var currentTime: Double {
        time(forFrame: currentFrame)
    }

    public mutating func seek(to frame: Int) {
        currentFrame = min(max(frame, startFrame), endFrame)
    }

    public mutating func step(by delta: Int) {
        seek(to: currentFrame + delta)
    }

    public mutating func play() {
        isPlaying = true
        frameAccumulator = 0
    }

    public mutating func pause() {
        isPlaying = false
        frameAccumulator = 0
    }

    public mutating func togglePlayback() {
        if isPlaying {
            pause()
        } else {
            play()
        }
    }

    /// Advances playback by `seconds` of elapsed time. Does nothing when
    /// paused. Playback loops and only lands on whole frames.
    public mutating func advance(bySeconds seconds: Double) {
        guard isPlaying, seconds > 0, seconds.isFinite else { return }
        frameAccumulator += seconds * fps
        let whole = Int(frameAccumulator.rounded(.down))
        guard whole > 0 else { return }
        frameAccumulator -= Double(whole)
        let offset = (currentFrame - startFrame + whole) % frameCount
        currentFrame = startFrame + offset
    }
}
