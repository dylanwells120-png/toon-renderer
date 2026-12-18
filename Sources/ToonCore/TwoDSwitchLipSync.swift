import Foundation

/// Simplified Moho-style lip sync on a switch layer: the loudness of a voice
/// clip picks which child drawing shows. Children are ordered closed → half →
/// open, and the result is a switch-key track on twos. This is amplitude
/// based (openness), not phoneme recognition.
public enum TwoDSwitchLipSync {
    /// RMS loudness for each timeline frame, normalised so the loudest frame
    /// is 1. Frames with no audio are 0 (silence).
    public static func frameLevels(
        samples: [Float],
        sampleRate: Double,
        fps: Double,
        frameCount: Int
    ) -> [Float] {
        guard frameCount > 0 else { return [] }
        guard !samples.isEmpty, sampleRate.isFinite, sampleRate > 0,
              fps.isFinite, fps > 0 else {
            return [Float](repeating: 0, count: frameCount)
        }
        let samplesPerFrame = sampleRate / fps
        var levels = [Float](repeating: 0, count: frameCount)
        for frame in 0..<frameCount {
            let start = Int((Double(frame) * samplesPerFrame).rounded(.down))
            let end = min(
                samples.count,
                max(start + 1, Int((Double(frame + 1) * samplesPerFrame).rounded(.down)))
            )
            guard start >= 0, start < samples.count, end > start else { continue }
            var sum = 0.0
            for index in start..<end {
                let value = Double(samples[index])
                sum += value * value
            }
            levels[frame] = Float((sum / Double(end - start)).squareRoot())
        }
        guard let peak = levels.max(), peak > 1e-6 else { return levels }
        for index in levels.indices {
            levels[index] = min(max(levels[index] / peak, 0), 1)
        }
        return levels
    }

    /// Switch keys for child alternatives ordered closed → half → open.
    /// `levels` holds one loudness value per timeline frame starting at
    /// `startFrame`. A key is placed at every `holdFrames` slot, and only
    /// when the chosen alternative changes (2 = on twos at 24 fps). Silence
    /// below `threshold` selects the first (closed) child.
    public static func switchKeys(
        levels: [Float],
        startFrame: Int,
        endFrame: Int,
        childLayerIDs: [UUID],
        holdFrames: Int = 2,
        threshold: Float = 0.08
    ) -> [TwoDSwitchKeyframe] {
        guard !childLayerIDs.isEmpty, endFrame >= startFrame, holdFrames >= 1 else {
            return []
        }
        var keys: [TwoDSwitchKeyframe] = []
        var lastIndex: Int?
        var frame = startFrame
        while frame <= endFrame {
            let offset = frame - startFrame
            let level = levels.indices.contains(offset)
                ? min(max(levels[offset], 0), 1)
                : 0
            let index: Int
            if childLayerIDs.count == 1 || level < threshold {
                index = 0
            } else {
                let span = childLayerIDs.count - 1
                index = min(childLayerIDs.count - 1, 1 + Int(level * Float(span)))
            }
            if index != lastIndex {
                keys.append(TwoDSwitchKeyframe(
                    frame: frame, childLayerID: childLayerIDs[index]
                ))
                lastIndex = index
            }
            frame += holdFrames
        }
        return keys
    }
}
