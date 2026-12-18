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

// MARK: - Viseme-ish analysis (0.23.0)
//
// Amplitude alone makes every loud sound an open mouth. This upgrade
// also measures where the energy sits (Goertzel band energies) and the
// zero-crossing rate, then classifies each frame into a mouth shape:
//   closed  silence / stop consonants
//   round   low-band dominant ("oo", "oh", hums)
//   wide    high-band dominant ("ee", "ss", "sh")
//   open    loud, mid-band ("ah", shouts)
//   half    everything else voiced
// It is still not phoneme recognition — it is a better cartoon mouth.

public enum TwoDViseme: String, Codable, Sendable, CaseIterable {
    case closed, half, open, wide, round

    public var displayName: String {
        switch self {
        case .closed: "Closed"
        case .half: "Half"
        case .open: "Open"
        case .wide: "Wide"
        case .round: "Round"
        }
    }

    /// Index into switch children ordered
    /// closed → half → open → wide → round, degrading gracefully
    /// when fewer mouth drawings exist.
    public func childIndex(childCount: Int) -> Int {
        guard childCount > 1 else { return 0 }
        let fullOrder: [TwoDViseme] = [.closed, .half, .open, .wide, .round]
        if childCount >= fullOrder.count {
            return fullOrder.firstIndex(of: self) ?? 0
        }
        switch (self, childCount) {
        case (.closed, _): return 0
        case (.half, _): return 1
        case (.open, _): return min(2, childCount - 1)
        case (.wide, 4): return 3
        case (.round, 4): return 2
        case (.wide, _), (.round, _): return min(2, childCount - 1)
        }
    }
}

public struct TwoDLipSyncFrameAnalysis: Equatable, Sendable {
    public var frame: Int
    /// RMS loudness normalized to the clip peak (0...1).
    public var level: Float
    /// Fraction of energy in low / mid / high bands (sums to ~1).
    public var lowRatio: Float
    public var midRatio: Float
    public var highRatio: Float
    /// Zero crossings per sample (0...1); fricatives run high.
    public var zeroCrossingRate: Float
    /// Energy-weighted mean band frequency, Hz.
    public var spectralCentroidHz: Float
    public var viseme: TwoDViseme
}

public struct TwoDLipSyncPreview: Equatable, Sendable {
    public var keys: [TwoDSwitchKeyframe]
    public var analysis: [TwoDLipSyncFrameAnalysis]
    /// How many keyed slots chose each viseme.
    public var visemeCounts: [TwoDViseme: Int]
    public var sensitivity: Float

    public var summary: String {
        let parts = TwoDViseme.allCases.compactMap { viseme -> String? in
            guard let count = visemeCounts[viseme], count > 0 else { return nil }
            return "\(viseme.displayName) \(count)"
        }
        return "\(keys.count) keys on twos"
            + (parts.isEmpty ? "" : " — " + parts.joined(separator: ", "))
    }
}

extension TwoDSwitchLipSync {
    /// Band centers for the Goertzel analysis (Hz).
    static let bandCenters: [Double] = [
        150, 250, 400, 650, 1000, 1600, 2500, 4000, 6000,
    ]

    /// Classify one frame from its measurements. `sensitivity`
    /// 0...1: higher hears quieter speech as voiced (lower silence
    /// threshold, more open mouths).
    public static func classify(
        level: Float, lowRatio: Float, midRatio: Float,
        highRatio: Float, zeroCrossingRate: Float,
        sensitivity: Float = 0.5
    ) -> TwoDViseme {
        let sens = min(max(sensitivity, 0), 1)
        let silenceThreshold = 0.16 - 0.12 * sens
        guard level >= silenceThreshold else { return .closed }
        // Fricatives / "ee": bright, hissy.
        if highRatio > 0.45 || (highRatio > 0.32 && zeroCrossingRate > 0.22) {
            return .wide
        }
        // Rounded vowels / hums: energy pooled low. Strongly
        // low-dominant stays round even when loud (a loud "oo");
        // moderately low only when not shouting.
        if lowRatio > 0.7
            || (lowRatio > 0.55 && level < 0.72 - 0.2 * sens) {
            return .round
        }
        if level >= 0.62 - 0.25 * sens, midRatio >= lowRatio {
            return .open
        }
        if level >= 0.85 - 0.2 * sens {
            return .open
        }
        return .half
    }

    /// Full per-frame analysis of a voice clip. `startFrame` is the
    /// timeline frame the clip starts on (its dialogue-clip position),
    /// so keys land in sync with the placed clip, not the file head.
    public static func analyze(
        samples: [Float], sampleRate: Double, fps: Double,
        frameCount: Int, startFrame: Int = 0,
        sensitivity: Float = 0.5
    ) -> [TwoDLipSyncFrameAnalysis] {
        guard frameCount > 0 else { return [] }
        let levels = frameLevels(
            samples: samples, sampleRate: sampleRate, fps: fps,
            frameCount: frameCount)
        guard !samples.isEmpty, sampleRate > 0, fps > 0 else {
            return (0..<frameCount).map { offset in
                TwoDLipSyncFrameAnalysis(
                    frame: startFrame + offset, level: 0,
                    lowRatio: 0, midRatio: 0, highRatio: 0,
                    zeroCrossingRate: 0, spectralCentroidHz: 0,
                    viseme: .closed)
            }
        }
        let samplesPerFrame = sampleRate / fps
        // Frames are independent: analyze across cores, in order.
        return TwoDParallel.map(count: frameCount) { offset in
            let start = Int((Double(offset) * samplesPerFrame).rounded(.down))
            let end = min(
                samples.count,
                max(start + 1,
                    Int((Double(offset + 1) * samplesPerFrame).rounded(.down))))
            guard start >= 0, start < samples.count, end > start else {
                return TwoDLipSyncFrameAnalysis(
                    frame: startFrame + offset, level: 0,
                    lowRatio: 0, midRatio: 0, highRatio: 0,
                    zeroCrossingRate: 0, spectralCentroidHz: 0,
                    viseme: .closed)
            }
            let slice = Array(samples[start..<end])
            var crossings = 0
            for index in 1..<slice.count
            where (slice[index - 1] < 0) != (slice[index] < 0) {
                crossings += 1
            }
            let zcr = Float(crossings) / Float(max(slice.count - 1, 1))
            var bandEnergy = [Double](repeating: 0, count: bandCenters.count)
            for (band, center) in bandCenters.enumerated()
            where center < sampleRate / 2 {
                bandEnergy[band] = goertzelPower(
                    slice, frequency: center, sampleRate: sampleRate)
            }
            let total = bandEnergy.reduce(0, +)
            let low = bandEnergy[0] + bandEnergy[1] + bandEnergy[2]
            let mid = bandEnergy[3] + bandEnergy[4] + bandEnergy[5]
            let high = bandEnergy[6] + bandEnergy[7] + bandEnergy[8]
            let lowRatio = total > 0 ? Float(low / total) : 0
            let midRatio = total > 0 ? Float(mid / total) : 0
            let highRatio = total > 0 ? Float(high / total) : 0
            var centroid = 0.0
            if total > 0 {
                for (band, center) in bandCenters.enumerated() {
                    centroid += center * bandEnergy[band] / total
                }
            }
            let level = levels.indices.contains(offset) ? levels[offset] : 0
            return TwoDLipSyncFrameAnalysis(
                frame: startFrame + offset,
                level: level,
                lowRatio: lowRatio, midRatio: midRatio, highRatio: highRatio,
                zeroCrossingRate: zcr,
                spectralCentroidHz: Float(centroid),
                viseme: classify(
                    level: level, lowRatio: lowRatio, midRatio: midRatio,
                    highRatio: highRatio, zeroCrossingRate: zcr,
                    sensitivity: sensitivity))
        }
    }

    /// Preview (keys + counts) without applying anything, so the UI
    /// can show "23 keys — Open 9, Wide 4…" before the user commits.
    /// Keys are on twos (`holdFrames`), only on viseme changes, and
    /// clipped to `endFrame`.
    public static func preview(
        samples: [Float], sampleRate: Double, fps: Double,
        startFrame: Int, endFrame: Int,
        childLayerIDs: [UUID],
        holdFrames: Int = 2, sensitivity: Float = 0.5
    ) -> TwoDLipSyncPreview {
        let frameCount = max(endFrame - startFrame + 1, 0)
        let analysis = analyze(
            samples: samples, sampleRate: sampleRate, fps: fps,
            frameCount: frameCount, startFrame: startFrame,
            sensitivity: sensitivity)
        guard !childLayerIDs.isEmpty, holdFrames >= 1 else {
            return TwoDLipSyncPreview(
                keys: [], analysis: analysis, visemeCounts: [:],
                sensitivity: sensitivity)
        }
        var keys: [TwoDSwitchKeyframe] = []
        var counts: [TwoDViseme: Int] = [:]
        var lastIndex: Int?
        var offset = 0
        while offset < frameCount {
            // Majority viseme across the hold slot, so one noisy frame
            // does not flap the mouth.
            var slotCounts: [TwoDViseme: Int] = [:]
            for index in offset..<min(offset + holdFrames, frameCount) {
                slotCounts[analysis[index].viseme, default: 0] += 1
            }
            // Fixed viseme order makes ties deterministic across runs.
            let viseme = TwoDViseme.allCases.max { a, b in
                (slotCounts[a] ?? 0) < (slotCounts[b] ?? 0)
            } ?? .closed
            counts[viseme, default: 0] += 1
            let childIndex = viseme.childIndex(childCount: childLayerIDs.count)
            if childIndex != lastIndex {
                keys.append(TwoDSwitchKeyframe(
                    frame: startFrame + offset,
                    childLayerID: childLayerIDs[childIndex]))
                lastIndex = childIndex
            }
            offset += holdFrames
        }
        return TwoDLipSyncPreview(
            keys: keys, analysis: analysis, visemeCounts: counts,
            sensitivity: sensitivity)
    }

    /// Goertzel power at one frequency (single-bin DFT magnitude²,
    /// normalized by slice length²).
    static func goertzelPower(
        _ samples: [Float], frequency: Double, sampleRate: Double
    ) -> Double {
        guard !samples.isEmpty else { return 0 }
        let omega = 2 * Double.pi * frequency / sampleRate
        let coefficient = 2 * cos(omega)
        var previous = 0.0
        var previous2 = 0.0
        for sample in samples {
            let current = Double(sample) + coefficient * previous - previous2
            previous2 = previous
            previous = current
        }
        let power = previous2 * previous2 + previous * previous
            - coefficient * previous * previous2
        let scale = Double(samples.count) * Double(samples.count)
        return max(power, 0) / scale
    }
}
