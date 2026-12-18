import Foundation

// MARK: - Audio effects suite (0.25.0)
//
// A full insert-effects system for the multi-track timeline: every
// clip, every track and the master bus carry an ordered effect chain
// (reorder / bypass / presets), volume+pan automation lanes, and the
// master section measures loudness (LUFS + true peak) against
// delivery targets. All DSP is pure, deterministic Swift in core, so
// realtime preview and offline export run the exact same processing
// (the media layer renders chunks with a context warm-up so stateful
// effects — reverb tails, delay feedback, compressor envelopes —
// match across chunk boundaries).
//
// Buffers are interleaved stereo Float at the render sample rate
// (48 kHz in the app; tests use smaller rates).

// MARK: Effect model

public enum TwoDAudioEffectKind: String, Codable, Sendable, CaseIterable {
    case eq
    case compressor
    case deesser
    case noiseGate = "noise_gate"
    case noiseReduction = "noise_reduction"
    case reverb
    case delay
    case pitchShift = "pitch_shift"
    case distortion
    case telephone
    case limiter

    public var displayName: String {
        switch self {
        case .eq: "Parametric EQ"
        case .compressor: "Compressor"
        case .deesser: "De-esser"
        case .noiseGate: "Noise Gate"
        case .noiseReduction: "Noise Reduction"
        case .reverb: "Reverb"
        case .delay: "Delay / Echo"
        case .pitchShift: "Pitch Shift"
        case .distortion: "Distortion"
        case .telephone: "Telephone / Intercom"
        case .limiter: "Limiter"
        }
    }
}

/// One editable parameter of an effect (drives UI sliders, MCP and
/// validation from a single table).
public struct TwoDAudioEffectParameter: Equatable, Sendable {
    public var key: String
    public var label: String
    public var minimum: Float
    public var maximum: Float
    public var defaultValue: Float
    public var unit: String
    public init(_ key: String, _ label: String, _ minimum: Float,
                _ maximum: Float, _ defaultValue: Float, _ unit: String = "") {
        self.key = key; self.label = label
        self.minimum = minimum; self.maximum = maximum
        self.defaultValue = defaultValue; self.unit = unit
    }
}

public enum TwoDAudioEffectSpec {
    public static func parameters(
        for kind: TwoDAudioEffectKind
    ) -> [TwoDAudioEffectParameter] {
        switch kind {
        case .eq:
            return [
                .init("low_gain", "Low Shelf Gain", -18, 18, 0, "dB"),
                .init("low_freq", "Low Shelf Freq", 40, 1000, 200, "Hz"),
                .init("mid_gain", "Mid Gain", -18, 18, 0, "dB"),
                .init("mid_freq", "Mid Freq", 100, 8000, 1000, "Hz"),
                .init("mid_q", "Mid Q", 0.3, 8, 1),
                .init("high_gain", "High Shelf Gain", -18, 18, 0, "dB"),
                .init("high_freq", "High Shelf Freq", 1000, 16000, 6000, "Hz"),
            ]
        case .compressor:
            return [
                .init("threshold", "Threshold", -60, 0, -18, "dB"),
                .init("ratio", "Ratio", 1, 20, 3, ":1"),
                .init("attack_ms", "Attack", 0.1, 200, 10, "ms"),
                .init("release_ms", "Release", 10, 1000, 180, "ms"),
                .init("makeup", "Makeup Gain", 0, 24, 0, "dB"),
            ]
        case .deesser:
            return [
                .init("threshold", "Threshold", -60, 0, -24, "dB"),
                .init("freq", "Sibilance Freq", 3000, 12000, 6500, "Hz"),
                .init("amount", "Amount", 0, 1, 0.7),
            ]
        case .noiseGate:
            return [
                .init("threshold", "Threshold", -80, 0, -45, "dB"),
                .init("attack_ms", "Attack", 0.1, 100, 2, "ms"),
                .init("release_ms", "Release", 10, 1000, 200, "ms"),
                .init("range", "Range (reduction)", 0, 60, 24, "dB"),
            ]
        case .noiseReduction:
            return [
                .init("strength", "Strength", 0, 1, 0.8),
                .init("floor", "Residual Floor", 0.01, 0.5, 0.08),
            ]
        case .reverb:
            return [
                .init("size", "Room Size", 0, 1, 0.55),
                .init("damping", "Damping", 0, 1, 0.45),
                .init("wet", "Wet Mix", 0, 1, 0.28),
                .init("predelay_ms", "Pre-delay", 0, 200, 12, "ms"),
            ]
        case .delay:
            return [
                .init("time_ms", "Delay Time", 10, 2000, 375, "ms"),
                .init("sync_frames", "Sync to Frames (0 = ms)", 0, 96, 0, "f"),
                .init("feedback", "Feedback", 0, 0.92, 0.38),
                .init("wet", "Wet Mix", 0, 1, 0.3),
            ]
        case .pitchShift:
            return [
                .init("semitones", "Semitones", -12, 12, 0, "st"),
                .init("mix", "Mix", 0, 1, 1),
            ]
        case .distortion:
            return [
                .init("drive", "Drive", 0, 1, 0.45),
                .init("tone", "Tone", 0, 1, 0.55),
                .init("mix", "Mix", 0, 1, 1),
            ]
        case .telephone:
            return [
                .init("low_cut", "Low Cut", 100, 1200, 350, "Hz"),
                .init("high_cut", "High Cut", 800, 8000, 3200, "Hz"),
                .init("drive", "Crunch", 0, 1, 0.35),
                .init("mix", "Mix", 0, 1, 1),
            ]
        case .limiter:
            return [
                .init("ceiling", "Ceiling", -12, 0, -1, "dB"),
                .init("release_ms", "Release", 10, 1000, 120, "ms"),
            ]
        }
    }
}

/// One insert effect in a chain.
public struct TwoDAudioEffect: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var kind: TwoDAudioEffectKind
    public var name: String
    public var isBypassed: Bool
    /// Parameter values by spec key; missing = spec default.
    public var params: [String: Float]
    /// Noise-reduction only: captured noise-print magnitudes
    /// (513 bins for a 1024-point FFT), empty = auto-estimate.
    public var noisePrint: [Float]

    public init(
        id: UUID = UUID(), kind: TwoDAudioEffectKind,
        name: String = "", isBypassed: Bool = false,
        params: [String: Float] = [:], noisePrint: [Float] = []
    ) {
        self.id = id
        self.kind = kind
        self.name = name.isEmpty ? kind.displayName : name
        self.isBypassed = isBypassed
        self.params = params
        self.noisePrint = noisePrint
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, name, isBypassed, params, noisePrint
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        kind = try container.decode(TwoDAudioEffectKind.self, forKey: .kind)
        name = try container.decodeIfPresent(String.self, forKey: .name)
            ?? kind.displayName
        isBypassed = try container.decodeIfPresent(Bool.self, forKey: .isBypassed) ?? false
        params = try container.decodeIfPresent(
            [String: Float].self, forKey: .params) ?? [:]
        noisePrint = try container.decodeIfPresent(
            [Float].self, forKey: .noisePrint) ?? []
    }

    public func param(_ key: String) -> Float {
        if let value = params[key], value.isFinite { return value }
        return TwoDAudioEffectSpec.parameters(for: kind)
            .first { $0.key == key }?.defaultValue ?? 0
    }

    public mutating func setParam(_ key: String, _ value: Float) {
        guard let spec = TwoDAudioEffectSpec.parameters(for: kind)
            .first(where: { $0.key == key }), value.isFinite else { return }
        params[key] = min(max(value, spec.minimum), spec.maximum)
    }

    public var isValid: Bool {
        params.allSatisfy { key, value in
            value.isFinite && TwoDAudioEffectSpec.parameters(for: kind)
                .contains { $0.key == key }
        } && noisePrint.count <= 4096
            && noisePrint.allSatisfy { $0.isFinite && $0 >= 0 }
    }

    /// Longest tail this effect can ring, in seconds (context warm-up
    /// sizing for chunked rendering).
    public var tailSeconds: Double {
        guard !isBypassed else { return 0 }
        switch kind {
        case .reverb: return 0.4 + Double(param("size")) * 3.2
        case .delay:
            let feedback = Double(param("feedback"))
            let time = Double(param("time_ms")) / 1000
            return min(time * (feedback > 0.05 ? log(0.001) / log(feedback) : 1), 6)
        case .compressor, .deesser, .noiseGate, .limiter: return 0.35
        case .noiseReduction, .pitchShift: return 0.15
        case .eq, .distortion, .telephone: return 0.05
        }
    }
}

public extension Array where Element == TwoDAudioEffect {
    var isValidEffectChain: Bool {
        count <= 16 && allSatisfy(\.isValid)
            && Set(map(\.id)).count == count
    }
    /// Context (seconds) a chunk render needs before the chunk so
    /// stateful effects match a continuous render.
    var contextSeconds: Double {
        reduce(0) { $0 + $1.tailSeconds }
    }
    var hasActiveEffects: Bool { contains { !$0.isBypassed } }
}

// MARK: Presets

public struct TwoDAudioEffectPreset: Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var detail: String
    public var effects: [TwoDAudioEffect]
    public init(id: String, name: String, detail: String,
                effects: [TwoDAudioEffect]) {
        self.id = id; self.name = name
        self.detail = detail; self.effects = effects
    }
}

public enum TwoDAudioPresets {
    private static func fx(
        _ kind: TwoDAudioEffectKind, _ name: String = "",
        _ params: [String: Float]
    ) -> TwoDAudioEffect {
        TwoDAudioEffect(kind: kind, name: name, params: params)
    }

    public static let all: [TwoDAudioEffectPreset] = [
        .init(id: "dialogue-clean", name: "Dialogue Clean",
              detail: "Gate + de-ess + gentle compression + presence EQ for recorded lines.",
              effects: [
                fx(.noiseGate, "Room Gate", ["threshold": -48, "range": 18]),
                fx(.eq, "Voice EQ", ["low_gain": -4, "low_freq": 160,
                                      "mid_gain": 2, "mid_freq": 2800, "mid_q": 0.8,
                                      "high_gain": 2.5, "high_freq": 8000]),
                fx(.deesser, "De-esser", ["threshold": -26, "amount": 0.65]),
                fx(.compressor, "Voice Comp", ["threshold": -20, "ratio": 3,
                                                "attack_ms": 8, "release_ms": 160,
                                                "makeup": 3]),
              ]),
        .init(id: "radio-guard", name: "Radio Guard",
              detail: "Mara/guard comms: band-limited, crunchy, compressed.",
              effects: [
                fx(.telephone, "Comms Band", ["low_cut": 420, "high_cut": 2600,
                                              "drive": 0.55]),
                fx(.compressor, "Radio Comp", ["threshold": -24, "ratio": 6,
                                                "attack_ms": 3, "release_ms": 120,
                                                "makeup": 5]),
                fx(.distortion, "Radio Crunch", ["drive": 0.35, "tone": 0.4,
                                                  "mix": 0.5]),
              ]),
        .init(id: "concrete-hall", name: "Concrete Hall",
              detail: "Glass Lung brutalist space: long damped reverb, low rumble kept.",
              effects: [
                fx(.eq, "Hall EQ", ["low_gain": 2, "low_freq": 120,
                                     "high_gain": -3, "high_freq": 7000]),
                fx(.reverb, "Concrete Hall", ["size": 0.82, "damping": 0.55,
                                               "wet": 0.38, "predelay_ms": 28]),
              ]),
        .init(id: "dream-memory", name: "Dream Memory",
              detail: "Grief-simulator memory: soft echo, washed reverb, darkened top.",
              effects: [
                fx(.delay, "Memory Echo", ["sync_frames": 9, "feedback": 0.45,
                                            "wet": 0.32]),
                fx(.reverb, "Memory Wash", ["size": 0.7, "damping": 0.75,
                                             "wet": 0.42, "predelay_ms": 45]),
                fx(.eq, "Memory EQ", ["high_gain": -5, "high_freq": 5000,
                                       "mid_gain": -2, "mid_freq": 900]),
              ]),
        .init(id: "telephone-intercom", name: "Telephone / Intercom",
              detail: "Hab-unit intercom and archive tape playback.",
              effects: [
                fx(.telephone, "Intercom", ["low_cut": 350, "high_cut": 3200,
                                             "drive": 0.3]),
              ]),
        .init(id: "archive-tape", name: "Archive Tape",
              detail: "SUBJECT_404B reels: hiss-friendly band, soft saturation, small room.",
              effects: [
                fx(.eq, "Tape EQ", ["low_gain": -3, "low_freq": 180,
                                     "high_gain": -6, "high_freq": 5500]),
                fx(.distortion, "Tape Sat", ["drive": 0.25, "tone": 0.35,
                                              "mix": 0.6]),
                fx(.reverb, "Booth", ["size": 0.3, "damping": 0.6,
                                       "wet": 0.16, "predelay_ms": 6]),
              ]),
        .init(id: "music-bed", name: "Music Bed (under dialogue)",
              detail: "Carve the middle so lines sit on top; pair with auto-duck.",
              effects: [
                fx(.eq, "Bed EQ", ["mid_gain": -4, "mid_freq": 1800, "mid_q": 0.7,
                                    "low_gain": -2, "low_freq": 140]),
                fx(.compressor, "Bed Glue", ["threshold": -22, "ratio": 2.5,
                                              "attack_ms": 30, "release_ms": 300,
                                              "makeup": 1]),
              ]),
        .init(id: "master-youtube", name: "Master — YouTube",
              detail: "Glue compression + true-peak limiter for -14 LUFS delivery.",
              effects: [
                fx(.compressor, "Master Glue", ["threshold": -18, "ratio": 2,
                                                 "attack_ms": 25, "release_ms": 250,
                                                 "makeup": 2]),
                fx(.limiter, "Ceiling", ["ceiling": -1, "release_ms": 120]),
              ]),
        .init(id: "master-film", name: "Master — Film",
              detail: "Gentle glue + limiter for -23 LUFS theatrical/streaming delivery.",
              effects: [
                fx(.compressor, "Master Glue", ["threshold": -20, "ratio": 1.8,
                                                 "attack_ms": 35, "release_ms": 320,
                                                 "makeup": 1]),
                fx(.limiter, "Ceiling", ["ceiling": -2, "release_ms": 160]),
              ]),
        .init(id: "monster-voice", name: "System Voice",
              detail: "The simulator speaking: pitched down, concrete space, echo.",
              effects: [
                fx(.pitchShift, "Pitch Down", ["semitones": -4, "mix": 1]),
                fx(.reverb, "Core Hall", ["size": 0.9, "damping": 0.5,
                                           "wet": 0.35, "predelay_ms": 35]),
                fx(.delay, "Core Echo", ["sync_frames": 12, "feedback": 0.35,
                                          "wet": 0.22]),
              ]),
    ]

    public static func preset(id: String) -> TwoDAudioEffectPreset? {
        all.first { $0.id == id }
    }

    /// Fresh copies with new ids, ready to insert into a chain.
    public static func instantiate(_ preset: TwoDAudioEffectPreset) -> [TwoDAudioEffect] {
        preset.effects.map {
            TwoDAudioEffect(kind: $0.kind, name: $0.name,
                            params: $0.params, noisePrint: $0.noisePrint)
        }
    }
}

// MARK: Automation

public enum TwoDAudioAutomationParameter: String, Codable, Sendable, CaseIterable {
    case volume
    case pan
    public var displayName: String { self == .volume ? "Volume" : "Pan" }
    public var valueRange: ClosedRange<Float> {
        self == .volume ? 0...2 : -1...1
    }
}

public struct TwoDAudioAutomationPoint: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var frame: Int
    public var value: Float
    /// Curve from this point to the next.
    public var easing: KeyInterpolation
    public init(id: UUID = UUID(), frame: Int, value: Float,
                easing: KeyInterpolation = .linear) {
        self.id = id; self.frame = frame
        self.value = value; self.easing = easing
    }
    private enum CodingKeys: String, CodingKey { case id, frame, value, easing }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        frame = try c.decode(Int.self, forKey: .frame)
        value = try c.decode(Float.self, forKey: .value)
        easing = try c.decodeIfPresent(KeyInterpolation.self, forKey: .easing) ?? .linear
    }
}

public struct TwoDAudioAutomationLane: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var parameter: TwoDAudioAutomationParameter
    public var points: [TwoDAudioAutomationPoint]
    public init(id: UUID = UUID(),
                parameter: TwoDAudioAutomationParameter,
                points: [TwoDAudioAutomationPoint] = []) {
        self.id = id; self.parameter = parameter
        self.points = points.sorted { $0.frame < $1.frame }
    }
    private enum CodingKeys: String, CodingKey { case id, parameter, points }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        parameter = try c.decode(TwoDAudioAutomationParameter.self, forKey: .parameter)
        points = (try c.decodeIfPresent(
            [TwoDAudioAutomationPoint].self, forKey: .points) ?? [])
            .sorted { $0.frame < $1.frame }
    }

    public var isValid: Bool {
        points.allSatisfy {
            $0.frame >= 0 && $0.value.isFinite
                && parameter.valueRange.contains($0.value)
        } && Set(points.map(\.frame)).count == points.count
    }

    /// Value at a frame; nil when the lane is empty (caller uses the
    /// static volume/pan). Before the first / after the last point
    /// the end values hold.
    public func value(atFrame frame: Int) -> Float? {
        guard let first = points.first, let last = points.last else { return nil }
        if frame <= first.frame { return first.value }
        if frame >= last.frame { return last.value }
        for index in 0..<(points.count - 1) {
            let a = points[index], b = points[index + 1]
            guard frame >= a.frame, frame < b.frame else { continue }
            let t = Float(frame - a.frame) / Float(max(b.frame - a.frame, 1))
            let shaped: Float
            switch a.easing {
            case .constant: shaped = 0
            case .linear: shaped = t
            case .ease, .easeInOut: shaped = t * t * (3 - 2 * t)
            case .easeIn: shaped = t * t
            case .easeOut: shaped = 1 - (1 - t) * (1 - t)
            }
            return a.value + (b.value - a.value) * shaped
        }
        return last.value
    }

    public mutating func setPoint(frame: Int, value: Float,
                                  easing: KeyInterpolation = .linear) {
        let clamped = min(max(value, parameter.valueRange.lowerBound),
                          parameter.valueRange.upperBound)
        if let index = points.firstIndex(where: { $0.frame == frame }) {
            points[index].value = clamped
            points[index].easing = easing
        } else {
            points.append(TwoDAudioAutomationPoint(
                frame: frame, value: clamped, easing: easing))
            points.sort { $0.frame < $1.frame }
        }
    }

    @discardableResult
    public mutating func removePoint(id: UUID) -> Bool {
        let before = points.count
        points.removeAll { $0.id == id }
        return points.count != before
    }
}

public extension Array where Element == TwoDAudioAutomationLane {
    func lane(_ parameter: TwoDAudioAutomationParameter) -> TwoDAudioAutomationLane? {
        first { $0.parameter == parameter }
    }
    func value(_ parameter: TwoDAudioAutomationParameter, atFrame frame: Int) -> Float? {
        lane(parameter)?.value(atFrame: frame)
    }
    var isValidAutomation: Bool {
        allSatisfy(\.isValid)
            && Set(map(\.parameter)).count == count
    }
    mutating func setAutomationPoint(
        _ parameter: TwoDAudioAutomationParameter,
        frame: Int, value: Float, easing: KeyInterpolation = .linear
    ) {
        if let index = firstIndex(where: { $0.parameter == parameter }) {
            self[index].setPoint(frame: frame, value: value, easing: easing)
        } else {
            var lane = TwoDAudioAutomationLane(parameter: parameter)
            lane.setPoint(frame: frame, value: value, easing: easing)
            append(lane)
        }
    }
}

/// Auto-ducking: music/ambience tracks dip under dialogue.
public struct TwoDAudioDucking: Codable, Equatable, Sendable {
    public var isEnabled: Bool
    /// How far the track dips under dialogue, dB (positive number).
    public var amountDB: Float
    public var attackMs: Float
    public var releaseMs: Float
    /// Dialogue level (dBFS) that triggers full ducking.
    public var thresholdDB: Float
    public init(isEnabled: Bool = false, amountDB: Float = 8,
                attackMs: Float = 60, releaseMs: Float = 450,
                thresholdDB: Float = -32) {
        self.isEnabled = isEnabled
        self.amountDB = amountDB
        self.attackMs = attackMs
        self.releaseMs = releaseMs
        self.thresholdDB = thresholdDB
    }
    private enum CodingKeys: String, CodingKey {
        case isEnabled, amountDB, attackMs, releaseMs, thresholdDB
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
        amountDB = try c.decodeIfPresent(Float.self, forKey: .amountDB) ?? 8
        attackMs = try c.decodeIfPresent(Float.self, forKey: .attackMs) ?? 60
        releaseMs = try c.decodeIfPresent(Float.self, forKey: .releaseMs) ?? 450
        thresholdDB = try c.decodeIfPresent(Float.self, forKey: .thresholdDB) ?? -32
    }
    public var isValid: Bool {
        amountDB.isFinite && (0...24).contains(amountDB)
            && attackMs.isFinite && (1...2000).contains(attackMs)
            && releaseMs.isFinite && (10...5000).contains(releaseMs)
            && thresholdDB.isFinite && (-80...0).contains(thresholdDB)
    }
}

// MARK: Takes / comping

/// One recorded take for a dialogue clip (loop/punch recording).
public struct TwoDAudioTake: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var path: String
    public var durationFrames: Int
    public init(id: UUID = UUID(), name: String, path: String,
                durationFrames: Int = 0) {
        self.id = id; self.name = name
        self.path = path; self.durationFrames = durationFrames
    }
    private enum CodingKeys: String, CodingKey { case id, name, path, durationFrames }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decode(String.self, forKey: .name)
        path = try c.decode(String.self, forKey: .path)
        durationFrames = try c.decodeIfPresent(Int.self, forKey: .durationFrames) ?? 0
    }
    public var isValid: Bool {
        !path.isEmpty && durationFrames >= 0
    }
}

/// A comp segment: from `startOffsetFrames` (relative to clip start)
/// for `durationFrames`, the clip sounds from this take instead of
/// the clip's main file. Segments tile the comp; gaps use main file.
public struct TwoDAudioCompSegment: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var startOffsetFrames: Int
    public var durationFrames: Int
    public var takeID: UUID
    public init(id: UUID = UUID(), startOffsetFrames: Int,
                durationFrames: Int, takeID: UUID) {
        self.id = id
        self.startOffsetFrames = startOffsetFrames
        self.durationFrames = durationFrames
        self.takeID = takeID
    }
    private enum CodingKeys: String, CodingKey {
        case id, startOffsetFrames, durationFrames, takeID
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        startOffsetFrames = try c.decode(Int.self, forKey: .startOffsetFrames)
        durationFrames = try c.decode(Int.self, forKey: .durationFrames)
        takeID = try c.decode(UUID.self, forKey: .takeID)
    }
    public var endOffsetFrames: Int { startOffsetFrames + durationFrames }
    public var isValid: Bool { startOffsetFrames >= 0 && durationFrames >= 1 }
}

// MARK: Loudness targets / mastering

public enum TwoDAudioLoudnessTarget: String, Codable, Sendable, CaseIterable {
    case none
    case youtube
    case film
    case podcast
    case broadcast
    public var displayName: String {
        switch self {
        case .none: "Off (peak normalize only)"
        case .youtube: "YouTube / streaming −14 LUFS"
        case .film: "Film −23 LUFS"
        case .podcast: "Podcast −16 LUFS"
        case .broadcast: "Broadcast −23 LUFS"
        }
    }
    public var integratedLUFS: Float? {
        switch self {
        case .none: nil
        case .youtube: -14
        case .film, .broadcast: -23
        case .podcast: -16
        }
    }
    public var truePeakCeilingDB: Float {
        switch self {
        case .none, .youtube, .podcast: -1
        case .film, .broadcast: -2
        }
    }
}

public struct TwoDAudioLoudnessReport: Equatable, Sendable {
    public var integratedLUFS: Float
    public var truePeakDB: Float
    public var samplePeakDB: Float
    public var appliedGainDB: Float
    public init(integratedLUFS: Float, truePeakDB: Float,
                samplePeakDB: Float, appliedGainDB: Float = 0) {
        self.integratedLUFS = integratedLUFS
        self.truePeakDB = truePeakDB
        self.samplePeakDB = samplePeakDB
        self.appliedGainDB = appliedGainDB
    }
    public var summary: String {
        String(format: "%.1f LUFS integrated, true peak %.1f dBTP",
               integratedLUFS, truePeakDB)
            + (appliedGainDB != 0
                ? String(format: " (loudness gain %+.1f dB)", appliedGainDB)
                : "")
    }
}

// MARK: - DSP primitives

/// RBJ biquad, stereo with independent state per channel.
struct TwoDBiquad {
    var b0: Float = 1, b1: Float = 0, b2: Float = 0
    var a1: Float = 0, a2: Float = 0
    private var x1: [Float] = [0, 0], x2: [Float] = [0, 0]
    private var y1: [Float] = [0, 0], y2: [Float] = [0, 0]

    mutating func process(_ input: Float, channel: Int) -> Float {
        let output = b0 * input + b1 * x1[channel] + b2 * x2[channel]
            - a1 * y1[channel] - a2 * y2[channel]
        x2[channel] = x1[channel]; x1[channel] = input
        y2[channel] = y1[channel]; y1[channel] = output
        return output
    }

    static func lowShelf(freq: Float, gainDB: Float, sampleRate: Double) -> TwoDBiquad {
        let a = pow(10, Double(gainDB) / 40)
        let w = 2 * Double.pi * Double(freq) / sampleRate
        let alpha = sin(w) / 2 * sqrt(2)
        let cosW = cos(w)
        let a0 = (a + 1) + (a - 1) * cosW + 2 * sqrt(a) * alpha
        return TwoDBiquad(
            b0: Float(a * ((a + 1) - (a - 1) * cosW + 2 * sqrt(a) * alpha) / a0),
            b1: Float(2 * a * ((a - 1) - (a + 1) * cosW) / a0),
            b2: Float(a * ((a + 1) - (a - 1) * cosW - 2 * sqrt(a) * alpha) / a0),
            a1: Float(-2 * ((a - 1) + (a + 1) * cosW) / a0),
            a2: Float(((a + 1) + (a - 1) * cosW - 2 * sqrt(a) * alpha) / a0))
    }

    static func highShelf(freq: Float, gainDB: Float, sampleRate: Double) -> TwoDBiquad {
        let a = pow(10, Double(gainDB) / 40)
        let w = 2 * Double.pi * Double(freq) / sampleRate
        let alpha = sin(w) / 2 * sqrt(2)
        let cosW = cos(w)
        let a0 = (a + 1) - (a - 1) * cosW + 2 * sqrt(a) * alpha
        return TwoDBiquad(
            b0: Float(a * ((a + 1) + (a - 1) * cosW + 2 * sqrt(a) * alpha) / a0),
            b1: Float(-2 * a * ((a - 1) + (a + 1) * cosW) / a0),
            b2: Float(a * ((a + 1) + (a - 1) * cosW - 2 * sqrt(a) * alpha) / a0),
            a1: Float(2 * ((a - 1) - (a + 1) * cosW) / a0),
            a2: Float(((a + 1) - (a - 1) * cosW - 2 * sqrt(a) * alpha) / a0))
    }

    static func peaking(freq: Float, gainDB: Float, q: Float,
                        sampleRate: Double) -> TwoDBiquad {
        let a = pow(10, Double(gainDB) / 40)
        let w = 2 * Double.pi * Double(freq) / sampleRate
        let alpha = sin(w) / (2 * Double(max(q, 0.1)))
        let cosW = cos(w)
        let a0 = 1 + alpha / a
        return TwoDBiquad(
            b0: Float((1 + alpha * a) / a0),
            b1: Float(-2 * cosW / a0),
            b2: Float((1 - alpha * a) / a0),
            a1: Float(-2 * cosW / a0),
            a2: Float((1 - alpha / a) / a0))
    }

    static func lowpass(freq: Float, q: Float = 0.7071,
                        sampleRate: Double) -> TwoDBiquad {
        let w = 2 * Double.pi * Double(min(freq, Float(sampleRate) * 0.45)) / sampleRate
        let alpha = sin(w) / (2 * Double(q))
        let cosW = cos(w)
        let a0 = 1 + alpha
        return TwoDBiquad(
            b0: Float(((1 - cosW) / 2) / a0),
            b1: Float((1 - cosW) / a0),
            b2: Float(((1 - cosW) / 2) / a0),
            a1: Float(-2 * cosW / a0),
            a2: Float((1 - alpha) / a0))
    }

    static func highpass(freq: Float, q: Float = 0.7071,
                         sampleRate: Double) -> TwoDBiquad {
        let w = 2 * Double.pi * Double(max(freq, 10)) / sampleRate
        let alpha = sin(w) / (2 * Double(q))
        let cosW = cos(w)
        let a0 = 1 + alpha
        return TwoDBiquad(
            b0: Float(((1 + cosW) / 2) / a0),
            b1: Float(-(1 + cosW) / a0),
            b2: Float(((1 + cosW) / 2) / a0),
            a1: Float(-2 * cosW / a0),
            a2: Float((1 - alpha) / a0))
    }

    static func bandpass(freq: Float, q: Float,
                         sampleRate: Double) -> TwoDBiquad {
        let w = 2 * Double.pi * Double(freq) / sampleRate
        let alpha = sin(w) / (2 * Double(max(q, 0.1)))
        let cosW = cos(w)
        let a0 = 1 + alpha
        return TwoDBiquad(
            b0: Float(alpha / a0), b1: 0, b2: Float(-alpha / a0),
            a1: Float(-2 * cosW / a0),
            a2: Float((1 - alpha) / a0))
    }
}

/// Iterative radix-2 FFT (power-of-two sizes).
enum TwoDFFT {
    static func transform(real: inout [Float], imag: inout [Float],
                          inverse: Bool) {
        let n = real.count
        guard n > 1, n & (n - 1) == 0 else { return }
        // Bit reversal.
        var j = 0
        for i in 1..<n {
            var bit = n >> 1
            while j & bit != 0 { j ^= bit; bit >>= 1 }
            j ^= bit
            if i < j {
                real.swapAt(i, j)
                imag.swapAt(i, j)
            }
        }
        var length = 2
        while length <= n {
            let angle = 2 * Double.pi / Double(length) * (inverse ? 1 : -1)
            let wReal = Float(cos(angle)), wImag = Float(sin(angle))
            for start in stride(from: 0, to: n, by: length) {
                var curReal: Float = 1, curImag: Float = 0
                for k in 0..<(length / 2) {
                    let even = start + k
                    let odd = start + k + length / 2
                    let oddReal = real[odd] * curReal - imag[odd] * curImag
                    let oddImag = real[odd] * curImag + imag[odd] * curReal
                    real[odd] = real[even] - oddReal
                    imag[odd] = imag[even] - oddImag
                    real[even] += oddReal
                    imag[even] += oddImag
                    let nextReal = curReal * wReal - curImag * wImag
                    curImag = curReal * wImag + curImag * wReal
                    curReal = nextReal
                }
            }
            length <<= 1
        }
        if inverse {
            let scale = 1 / Float(n)
            for i in 0..<n { real[i] *= scale; imag[i] *= scale }
        }
    }
}

// MARK: - DSP engine

public enum TwoDAudioDSP {
    /// Result metadata for meters/reports.
    public struct ProcessResult: Equatable, Sendable {
        public var maxGainReductionDB: Float = 0
        public var outputPeak: Float = 0
    }

    /// Process an interleaved stereo buffer through a chain, in
    /// place semantics (returns a new buffer). `fps` resolves
    /// frame-synced delay times.
    @discardableResult
    public static func processChain(
        _ input: [Float], effects: [TwoDAudioEffect],
        sampleRate: Double, fps: Double = 24
    ) -> (buffer: [Float], result: ProcessResult) {
        var buffer = input
        var result = ProcessResult()
        for effect in effects where !effect.isBypassed {
            let step = process(buffer, effect: effect,
                               sampleRate: sampleRate, fps: fps)
            buffer = step.buffer
            result.maxGainReductionDB = max(
                result.maxGainReductionDB, step.result.maxGainReductionDB)
        }
        result.outputPeak = buffer.reduce(0) { max($0, abs($1)) }
        return (buffer, result)
    }

    public static func process(
        _ input: [Float], effect: TwoDAudioEffect,
        sampleRate: Double, fps: Double = 24
    ) -> (buffer: [Float], result: ProcessResult) {
        guard input.count >= 2, sampleRate > 0 else {
            return (input, ProcessResult())
        }
        switch effect.kind {
        case .eq: return (eq(input, effect, sampleRate), ProcessResult())
        case .compressor: return compressor(input, effect, sampleRate)
        case .deesser: return deesser(input, effect, sampleRate)
        case .noiseGate: return gate(input, effect, sampleRate)
        case .noiseReduction:
            return (noiseReduce(input, effect, sampleRate), ProcessResult())
        case .reverb: return (reverb(input, effect, sampleRate), ProcessResult())
        case .delay: return (delay(input, effect, sampleRate, fps), ProcessResult())
        case .pitchShift:
            return (pitchShift(input, semitones: effect.param("semitones"),
                               mix: effect.param("mix"), sampleRate: sampleRate),
                    ProcessResult())
        case .distortion: return (distortion(input, effect, sampleRate), ProcessResult())
        case .telephone: return (telephone(input, effect, sampleRate), ProcessResult())
        case .limiter: return limiter(input, effect, sampleRate)
        }
    }

    // MARK: EQ

    static func eq(_ input: [Float], _ effect: TwoDAudioEffect,
                   _ sampleRate: Double) -> [Float] {
        var bands = [
            TwoDBiquad.lowShelf(freq: effect.param("low_freq"),
                                gainDB: effect.param("low_gain"),
                                sampleRate: sampleRate),
            TwoDBiquad.peaking(freq: effect.param("mid_freq"),
                               gainDB: effect.param("mid_gain"),
                               q: effect.param("mid_q"),
                               sampleRate: sampleRate),
            TwoDBiquad.highShelf(freq: effect.param("high_freq"),
                                 gainDB: effect.param("high_gain"),
                                 sampleRate: sampleRate),
        ]
        var output = input
        for frame in 0..<(input.count / 2) {
            for channel in 0..<2 {
                var value = input[frame * 2 + channel]
                for band in bands.indices {
                    value = bands[band].process(value, channel: channel)
                }
                output[frame * 2 + channel] = value
            }
        }
        return output
    }

    // MARK: Dynamics

    private static func envelopeCoefficient(ms: Float, sampleRate: Double) -> Float {
        Float(exp(-1.0 / (Double(max(ms, 0.01)) / 1000 * sampleRate)))
    }

    static func compressor(
        _ input: [Float], _ effect: TwoDAudioEffect, _ sampleRate: Double
    ) -> (buffer: [Float], result: ProcessResult) {
        let threshold = effect.param("threshold")
        let ratio = max(effect.param("ratio"), 1)
        let attack = envelopeCoefficient(ms: effect.param("attack_ms"), sampleRate: sampleRate)
        let release = envelopeCoefficient(ms: effect.param("release_ms"), sampleRate: sampleRate)
        let makeup = TwoDAudioMix.linear(decibels: effect.param("makeup"))
        var output = input
        var envelope: Float = 0
        var maxGR: Float = 0
        for frame in 0..<(input.count / 2) {
            let level = max(abs(input[frame * 2]), abs(input[frame * 2 + 1]))
            let coeff = level > envelope ? attack : release
            envelope = coeff * envelope + (1 - coeff) * level
            let levelDB = TwoDAudioMix.decibels(linear: envelope)
            var gainDB: Float = 0
            if levelDB > threshold {
                gainDB = (threshold - levelDB) * (1 - 1 / ratio)
            }
            maxGR = max(maxGR, -gainDB)
            let gain = TwoDAudioMix.linear(decibels: gainDB) * makeup
            output[frame * 2] = input[frame * 2] * gain
            output[frame * 2 + 1] = input[frame * 2 + 1] * gain
        }
        return (output, ProcessResult(maxGainReductionDB: maxGR))
    }

    static func gate(
        _ input: [Float], _ effect: TwoDAudioEffect, _ sampleRate: Double
    ) -> (buffer: [Float], result: ProcessResult) {
        let threshold = TwoDAudioMix.linear(decibels: effect.param("threshold"))
        let attack = envelopeCoefficient(ms: effect.param("attack_ms"), sampleRate: sampleRate)
        let release = envelopeCoefficient(ms: effect.param("release_ms"), sampleRate: sampleRate)
        let floorGain = TwoDAudioMix.linear(decibels: -effect.param("range"))
        var output = input
        var envelope: Float = 0
        var gain: Float = floorGain
        var maxGR: Float = 0
        for frame in 0..<(input.count / 2) {
            let level = max(abs(input[frame * 2]), abs(input[frame * 2 + 1]))
            let coeff = level > envelope ? attack : release
            envelope = coeff * envelope + (1 - coeff) * level
            let target: Float = envelope >= threshold ? 1 : floorGain
            // Smooth gain changes to avoid clicks.
            let smoothing: Float = target > gain ? 0.02 : 0.002
            gain += (target - gain) * smoothing
            maxGR = max(maxGR, -TwoDAudioMix.decibels(linear: max(gain, 1e-6)))
            output[frame * 2] = input[frame * 2] * gain
            output[frame * 2 + 1] = input[frame * 2 + 1] * gain
        }
        return (output, ProcessResult(maxGainReductionDB: maxGR))
    }

    static func deesser(
        _ input: [Float], _ effect: TwoDAudioEffect, _ sampleRate: Double
    ) -> (buffer: [Float], result: ProcessResult) {
        var detector = TwoDBiquad.bandpass(
            freq: effect.param("freq"), q: 1.2, sampleRate: sampleRate)
        let threshold = TwoDAudioMix.linear(decibels: effect.param("threshold"))
        let amount = effect.param("amount")
        let attack = envelopeCoefficient(ms: 1, sampleRate: sampleRate)
        let release = envelopeCoefficient(ms: 60, sampleRate: sampleRate)
        var output = input
        var envelope: Float = 0
        var maxGR: Float = 0
        for frame in 0..<(input.count / 2) {
            let mono = (input[frame * 2] + input[frame * 2 + 1]) / 2
            let sibilant = abs(detector.process(mono, channel: 0))
            let coeff = sibilant > envelope ? attack : release
            envelope = coeff * envelope + (1 - coeff) * sibilant
            var gain: Float = 1
            if envelope > threshold, threshold > 0 {
                let excess = envelope / threshold
                gain = max(1 - amount * min(excess - 1, 1) * 0.8, 0.15)
            }
            maxGR = max(maxGR, -TwoDAudioMix.decibels(linear: gain))
            output[frame * 2] = input[frame * 2] * gain
            output[frame * 2 + 1] = input[frame * 2 + 1] * gain
        }
        return (output, ProcessResult(maxGainReductionDB: maxGR))
    }

    static func limiter(
        _ input: [Float], _ effect: TwoDAudioEffect, _ sampleRate: Double
    ) -> (buffer: [Float], result: ProcessResult) {
        let ceiling = TwoDAudioMix.linear(decibels: effect.param("ceiling"))
        let frames = input.count / 2
        let lookahead = max(Int(sampleRate * 0.005), 1)
        // Required gain per frame from the lookahead peak.
        var required = [Float](repeating: 1, count: frames)
        var windowPeak: Float = 0
        // Backward pass: peak of [frame, frame+lookahead].
        var peaks = [Float](repeating: 0, count: frames)
        for frame in 0..<frames {
            peaks[frame] = max(abs(input[frame * 2]), abs(input[frame * 2 + 1]))
        }
        windowPeak = 0
        for frame in stride(from: frames - 1, through: 0, by: -1) {
            windowPeak = max(windowPeak, peaks[frame])
            if frame + lookahead < frames {
                // Approximate sliding max with decay; exact enough for
                // a ceiling and fully deterministic.
                windowPeak = max(windowPeak * 0.9995, peaks[frame])
            }
            required[frame] = windowPeak > ceiling
                ? ceiling / windowPeak : 1
        }
        let release = envelopeCoefficient(
            ms: effect.param("release_ms"), sampleRate: sampleRate)
        var output = input
        var gain: Float = 1
        var maxGR: Float = 0
        for frame in 0..<frames {
            if required[frame] < gain {
                gain = required[frame]
            } else {
                gain = release * gain + (1 - release) * required[frame]
                gain = min(gain, required[frame])
            }
            maxGR = max(maxGR, -TwoDAudioMix.decibels(linear: max(gain, 1e-6)))
            // Final safety clamp at the ceiling.
            output[frame * 2] = min(max(input[frame * 2] * gain, -ceiling), ceiling)
            output[frame * 2 + 1] = min(
                max(input[frame * 2 + 1] * gain, -ceiling), ceiling)
        }
        return (output, ProcessResult(maxGainReductionDB: maxGR))
    }

    // MARK: Noise reduction (spectral subtraction)

    public static let noiseFFTSize = 1024

    /// Capture a noise print: average magnitude spectrum of a quiet
    /// region (mono samples). Store it on the effect.
    public static func captureNoisePrint(monoSamples: [Float]) -> [Float] {
        let size = noiseFFTSize
        let hop = size / 4
        var print = [Float](repeating: 0, count: size / 2 + 1)
        var frames = 0
        var start = 0
        while start + size <= monoSamples.count {
            var real = [Float](repeating: 0, count: size)
            var imag = [Float](repeating: 0, count: size)
            for i in 0..<size {
                let window = 0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(size))
                real[i] = monoSamples[start + i] * Float(window)
            }
            TwoDFFT.transform(real: &real, imag: &imag, inverse: false)
            for bin in 0...size / 2 {
                print[bin] += sqrt(real[bin] * real[bin] + imag[bin] * imag[bin])
            }
            frames += 1
            start += hop
        }
        guard frames > 0 else { return print }
        return print.map { $0 / Float(frames) }
    }

    static func noiseReduce(
        _ input: [Float], _ effect: TwoDAudioEffect, _ sampleRate: Double
    ) -> [Float] {
        let strength = effect.param("strength")
        let floorGain = effect.param("floor")
        guard strength > 0 else { return input }
        let frames = input.count / 2
        var output = [Float](repeating: 0, count: input.count)
        for channel in 0..<2 {
            let mono = stride(from: channel, to: input.count, by: 2)
                .map { input[$0] }
            let print: [Float]
            if effect.noisePrint.count == noiseFFTSize / 2 + 1 {
                print = effect.noisePrint
            } else {
                // Auto-estimate: quietest 10% of frames.
                print = autoNoisePrint(monoSamples: mono)
            }
            let cleaned = spectralSubtract(
                mono, noisePrint: print, strength: strength, floor: floorGain)
            for frame in 0..<frames {
                output[frame * 2 + channel] = cleaned[frame]
            }
        }
        return output
    }

    static func autoNoisePrint(monoSamples: [Float]) -> [Float] {
        let size = noiseFFTSize
        let hop = size / 4
        var spectra: [[Float]] = []
        var energies: [Float] = []
        var start = 0
        while start + size <= monoSamples.count {
            var real = [Float](repeating: 0, count: size)
            var imag = [Float](repeating: 0, count: size)
            var energy: Float = 0
            for i in 0..<size {
                let window = 0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(size))
                real[i] = monoSamples[start + i] * Float(window)
                energy += monoSamples[start + i] * monoSamples[start + i]
            }
            TwoDFFT.transform(real: &real, imag: &imag, inverse: false)
            spectra.append((0...size / 2).map {
                sqrt(real[$0] * real[$0] + imag[$0] * imag[$0])
            })
            energies.append(energy)
            start += hop
        }
        guard !spectra.isEmpty else {
            return [Float](repeating: 0, count: size / 2 + 1)
        }
        let order = energies.indices.sorted { energies[$0] < energies[$1] }
        let take = max(1, order.count / 10)
        var print = [Float](repeating: 0, count: size / 2 + 1)
        for index in order.prefix(take) {
            for bin in print.indices { print[bin] += spectra[index][bin] }
        }
        return print.map { $0 / Float(take) }
    }

    static func spectralSubtract(
        _ mono: [Float], noisePrint: [Float],
        strength: Float, floor floorGain: Float
    ) -> [Float] {
        let size = noiseFFTSize
        let hop = size / 4
        guard mono.count >= size else { return mono }
        var output = [Float](repeating: 0, count: mono.count + size)
        var windowSum = [Float](repeating: 0, count: mono.count + size)
        var smoothedGain = [Float](repeating: 1, count: size / 2 + 1)
        var start = 0
        while start < mono.count {
            var real = [Float](repeating: 0, count: size)
            var imag = [Float](repeating: 0, count: size)
            for i in 0..<size {
                let index = start + i
                let window = 0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(size))
                real[i] = (index < mono.count ? mono[index] : 0) * Float(window)
            }
            TwoDFFT.transform(real: &real, imag: &imag, inverse: false)
            for bin in 0...size / 2 {
                let magnitude = sqrt(real[bin] * real[bin] + imag[bin] * imag[bin])
                let noise = bin < noisePrint.count ? noisePrint[bin] : 0
                var gain: Float = 1
                if magnitude > 1e-9 {
                    gain = max(1 - strength * 1.6 * noise / magnitude, floorGain)
                }
                // Smooth gains across frames to avoid musical noise.
                smoothedGain[bin] = 0.55 * smoothedGain[bin] + 0.45 * gain
                let applied = smoothedGain[bin]
                real[bin] *= applied
                imag[bin] *= applied
                if bin > 0, bin < size / 2 {
                    real[size - bin] *= applied
                    imag[size - bin] *= applied
                }
            }
            TwoDFFT.transform(real: &real, imag: &imag, inverse: true)
            for i in 0..<size {
                let index = start + i
                let window = Float(
                    0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(size)))
                output[index] += real[i] * window
                windowSum[index] += window * window
            }
            start += hop
        }
        return (0..<mono.count).map { index in
            windowSum[index] > 1e-6 ? output[index] / windowSum[index] : 0
        }
    }

    // MARK: Reverb (Schroeder: parallel combs -> series allpass)

    static func reverb(
        _ input: [Float], _ effect: TwoDAudioEffect, _ sampleRate: Double
    ) -> [Float] {
        let size = Double(effect.param("size"))
        let damping = Double(effect.param("damping"))
        let wet = effect.param("wet")
        let predelay = Int(Double(effect.param("predelay_ms")) / 1000 * sampleRate)
        let frames = input.count / 2
        // Classic Freeverb-ish tunings at 44.1k, scaled.
        let scale = sampleRate / 44100 * (0.55 + size * 1.15)
        let combTunings = [1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617]
        let allpassTunings = [556, 441, 341, 225]
        let feedback = Float(0.72 + size * 0.24)
        let dampCoeff = Float(damping * 0.72)

        struct Comb {
            var buffer: [Float]
            var index = 0
            var filterState: Float = 0
        }
        struct Allpass {
            var buffer: [Float]
            var index = 0
        }
        var output = input
        for channel in 0..<2 {
            let spread = channel == 0 ? 0 : 23
            var combs = combTunings.map {
                Comb(buffer: [Float](
                    repeating: 0,
                    count: max(Int(Double($0 + spread) * scale), 16)))
            }
            var allpasses = allpassTunings.map {
                Allpass(buffer: [Float](
                    repeating: 0,
                    count: max(Int(Double($0 + spread) * scale), 8)))
            }
            for frame in 0..<frames {
                let dry = input[frame * 2 + channel]
                let sourceFrame = frame - predelay
                let feed: Float = sourceFrame >= 0
                    ? input[sourceFrame * 2 + channel] : 0
                var wetSum: Float = 0
                for combIndex in combs.indices {
                    var comb = combs[combIndex]
                    let delayed = comb.buffer[comb.index]
                    comb.filterState = delayed * (1 - dampCoeff)
                        + comb.filterState * dampCoeff
                    comb.buffer[comb.index] = feed * 0.28
                        + comb.filterState * feedback
                    comb.index = (comb.index + 1) % comb.buffer.count
                    combs[combIndex] = comb
                    wetSum += delayed
                }
                var value = wetSum / Float(combs.count) * 2.4
                for apIndex in allpasses.indices {
                    var ap = allpasses[apIndex]
                    let delayed = ap.buffer[ap.index]
                    let apOutput = -value + delayed
                    ap.buffer[ap.index] = value + delayed * 0.5
                    ap.index = (ap.index + 1) % ap.buffer.count
                    allpasses[apIndex] = ap
                    value = apOutput
                }
                output[frame * 2 + channel] = dry * (1 - wet * 0.55)
                    + value * wet
            }
        }
        return output
    }

    // MARK: Delay

    static func delay(
        _ input: [Float], _ effect: TwoDAudioEffect,
        _ sampleRate: Double, _ fps: Double
    ) -> [Float] {
        let syncFrames = effect.param("sync_frames")
        let timeSeconds = syncFrames > 0 && fps > 0
            ? Double(syncFrames) / fps
            : Double(effect.param("time_ms")) / 1000
        let delaySamples = max(Int(timeSeconds * sampleRate), 1)
        let feedback = effect.param("feedback")
        let wet = effect.param("wet")
        let frames = input.count / 2
        var output = input
        for channel in 0..<2 {
            var line = [Float](repeating: 0, count: delaySamples)
            var index = 0
            var lowpassState: Float = 0
            for frame in 0..<frames {
                let dry = input[frame * 2 + channel]
                let delayed = line[index]
                // Darken repeats slightly, like a real echo.
                lowpassState = delayed * 0.72 + lowpassState * 0.28
                line[index] = dry + lowpassState * feedback
                index = (index + 1) % delaySamples
                output[frame * 2 + channel] = dry + delayed * wet
            }
        }
        return output
    }

    // MARK: Granular pitch shift / time stretch

    /// Pitch shift without changing duration (granular overlap-add).
    public static func pitchShift(
        _ input: [Float], semitones: Float, mix: Float, sampleRate: Double
    ) -> [Float] {
        guard abs(semitones) > 0.01, mix > 0 else { return input }
        let ratio = pow(2.0, Double(semitones) / 12)
        let shifted = granular(input, readRate: ratio, outputFrames: input.count / 2)
        return zip(input, shifted).map { $0 * (1 - mix) + $1 * mix }
    }

    /// Time-stretch without changing pitch. `rate` > 1 = faster
    /// (shorter), < 1 = slower (longer). Output frame count scales
    /// by 1/rate.
    public static func timeStretch(
        _ input: [Float], rate: Float, sampleRate: Double
    ) -> [Float] {
        guard rate > 0.05, abs(rate - 1) > 0.001 else { return input }
        let outputFrames = Int(Double(input.count / 2) / Double(rate))
        return granular(input, readRate: 1, outputFrames: outputFrames,
                        advanceRate: Double(rate))
    }

    /// Granular engine. Grains of `grainSize` are windowed and
    /// overlap-added every `hop` output frames. Inside a grain the
    /// source is read at `readRate` (pitch), while grain start
    /// positions advance through the source at `advanceRate` relative
    /// to output time (time-stretch). Pitch shift: readRate = ratio,
    /// advanceRate = 1. Time-stretch: readRate = 1,
    /// advanceRate = rate.
    static func granular(
        _ input: [Float], readRate: Double, outputFrames: Int,
        advanceRate: Double = 1
    ) -> [Float] {
        let inputFrames = input.count / 2
        guard inputFrames > 0, outputFrames > 0 else { return [] }
        let grainSize = 2048
        let hop = 512
        var output = [Float](repeating: 0, count: outputFrames * 2)
        var windowSum = [Float](repeating: 0, count: outputFrames)
        var grainStart = 0
        while grainStart < outputFrames {
            let sourceCenter = Double(grainStart) * advanceRate
            for offset in 0..<grainSize {
                let outFrame = grainStart + offset
                guard outFrame < outputFrames else { break }
                let window = Float(
                    0.5 - 0.5 * cos(2 * Double.pi * Double(offset) / Double(grainSize)))
                // Read around the grain center at readRate.
                let sourcePosition = sourceCenter
                    + (Double(offset) - Double(grainSize) / 2) * readRate
                    + Double(grainSize) / 2 * advanceRate
                let base = Int(sourcePosition.rounded(.down))
                let fraction = Float(sourcePosition - Double(base))
                guard base >= 0, base + 1 < inputFrames else { continue }
                for channel in 0..<2 {
                    let a = input[base * 2 + channel]
                    let b = input[(base + 1) * 2 + channel]
                    output[outFrame * 2 + channel] +=
                        (a + (b - a) * fraction) * window
                }
                windowSum[outFrame] += window
            }
            grainStart += hop
        }
        for frame in 0..<outputFrames where windowSum[frame] > 1e-6 {
            output[frame * 2] /= windowSum[frame]
            output[frame * 2 + 1] /= windowSum[frame]
        }
        return output
    }

    // MARK: Distortion / telephone

    static func distortion(
        _ input: [Float], _ effect: TwoDAudioEffect, _ sampleRate: Double
    ) -> [Float] {
        let drive = 1 + effect.param("drive") * 24
        let toneFreq = Float(800 + effect.param("tone") * 9000)
        let mix = effect.param("mix")
        var tone = TwoDBiquad.lowpass(freq: toneFreq, sampleRate: sampleRate)
        var output = input
        for frame in 0..<(input.count / 2) {
            for channel in 0..<2 {
                let dry = input[frame * 2 + channel]
                var wet = Float(tanh(Double(dry * drive))) / Float(tanh(Double(drive)) + 0.35)
                wet = tone.process(wet, channel: channel)
                output[frame * 2 + channel] = dry * (1 - mix) + wet * mix
            }
        }
        return output
    }

    static func telephone(
        _ input: [Float], _ effect: TwoDAudioEffect, _ sampleRate: Double
    ) -> [Float] {
        var highpass = TwoDBiquad.highpass(
            freq: effect.param("low_cut"), q: 0.9, sampleRate: sampleRate)
        var highpass2 = TwoDBiquad.highpass(
            freq: effect.param("low_cut"), q: 0.9, sampleRate: sampleRate)
        var lowpass = TwoDBiquad.lowpass(
            freq: effect.param("high_cut"), q: 0.9, sampleRate: sampleRate)
        var lowpass2 = TwoDBiquad.lowpass(
            freq: effect.param("high_cut"), q: 0.9, sampleRate: sampleRate)
        let drive = 1 + effect.param("drive") * 10
        let mix = effect.param("mix")
        var output = input
        for frame in 0..<(input.count / 2) {
            for channel in 0..<2 {
                let dry = input[frame * 2 + channel]
                var wet = highpass.process(dry, channel: channel)
                wet = highpass2.process(wet, channel: channel)
                wet = lowpass.process(wet, channel: channel)
                wet = lowpass2.process(wet, channel: channel)
                wet = Float(tanh(Double(wet * drive))) * 0.9
                output[frame * 2 + channel] = dry * (1 - mix) + wet * mix
            }
        }
        return output
    }

    // MARK: Ducking

    /// Per-sample ducking gain from a dialogue sidechain buffer.
    public static func duckingGains(
        sidechain: [Float], ducking: TwoDAudioDucking, sampleRate: Double
    ) -> [Float] {
        let frames = sidechain.count / 2
        guard ducking.isEnabled, frames > 0 else {
            return [Float](repeating: 1, count: frames)
        }
        let threshold = TwoDAudioMix.linear(decibels: ducking.thresholdDB)
        let duckGain = TwoDAudioMix.linear(decibels: -ducking.amountDB)
        let attack = envelopeCoefficient(ms: ducking.attackMs, sampleRate: sampleRate)
        let release = envelopeCoefficient(ms: ducking.releaseMs, sampleRate: sampleRate)
        var gains = [Float](repeating: 1, count: frames)
        var envelope: Float = 0
        var gain: Float = 1
        for frame in 0..<frames {
            let level = max(abs(sidechain[frame * 2]),
                            abs(sidechain[frame * 2 + 1]))
            let coeff = level > envelope ? attack : release
            envelope = coeff * envelope + (1 - coeff) * level
            // Smooth knee: partial duck near threshold.
            let ratio = min(envelope / max(threshold, 1e-6), 1)
            let target = 1 - (1 - duckGain) * ratio
            let smoothing: Float = target < gain ? 0.01 : 0.001
            gain += (target - gain) * smoothing
            gains[frame] = gain
        }
        return gains
    }

    // MARK: Spectrogram

    /// Magnitude spectrogram in dB (frames × frequency bins, low to
    /// high), for the spectral view. Bins are log-spaced summaries.
    public static func spectrogram(
        monoSamples: [Float], sampleRate: Double,
        fftSize: Int = 1024, hop: Int = 512, binCount: Int = 96
    ) -> [[Float]] {
        guard monoSamples.count >= fftSize, binCount > 0 else { return [] }
        var result: [[Float]] = []
        var start = 0
        while start + fftSize <= monoSamples.count {
            var real = [Float](repeating: 0, count: fftSize)
            var imag = [Float](repeating: 0, count: fftSize)
            for i in 0..<fftSize {
                let window = 0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(fftSize))
                real[i] = monoSamples[start + i] * Float(window)
            }
            TwoDFFT.transform(real: &real, imag: &imag, inverse: false)
            var column = [Float](repeating: -90, count: binCount)
            let maxBin = fftSize / 2
            for bin in 0..<binCount {
                // Log spacing from ~40 Hz to Nyquist.
                let fraction = Double(bin) / Double(binCount)
                let low = Int(pow(Double(maxBin), fraction * 0.92)) + 1
                let high = max(low + 1,
                               Int(pow(Double(maxBin),
                                       Double(bin + 1) / Double(binCount) * 0.92)) + 1)
                var peak: Float = 0
                for index in low..<min(high, maxBin) {
                    peak = max(peak, sqrt(real[index] * real[index]
                        + imag[index] * imag[index]))
                }
                column[bin] = max(-90, TwoDAudioMix.decibels(
                    linear: peak / Float(fftSize) * 4))
            }
            result.append(column)
            start += hop
        }
        return result
    }
}

// MARK: - Loudness measurement (BS.1770-style)

/// Streaming K-weighted loudness meter: feed interleaved stereo
/// chunks, then read integrated LUFS (gated) and true peak.
public final class TwoDAudioLoudnessMeter: @unchecked Sendable {
    private let sampleRate: Double
    private var shelfL: TwoDBiquad
    private var shelfR: TwoDBiquad
    private var highpassL: TwoDBiquad
    private var highpassR: TwoDBiquad
    /// Mean-square per 100 ms hop (400 ms blocks, 75% overlap).
    private var hopEnergies: [Double] = []
    private var currentHopEnergy = 0.0
    private var currentHopSamples = 0
    private let hopSamples: Int
    public private(set) var samplePeak: Float = 0
    public private(set) var truePeak: Float = 0
    private var previousSamples: [Float] = [0, 0, 0, 0] // L/R history

    public init(sampleRate: Double) {
        self.sampleRate = sampleRate
        // K-weighting stage 1: high shelf ~+4 dB above ~1.7 kHz.
        shelfL = TwoDBiquad.highShelf(freq: 1680, gainDB: 4, sampleRate: sampleRate)
        shelfR = shelfL
        // Stage 2: high-pass ~38 Hz.
        highpassL = TwoDBiquad.highpass(freq: 38, q: 0.5, sampleRate: sampleRate)
        highpassR = highpassL
        hopSamples = max(Int(sampleRate * 0.1), 1)
    }

    public func feed(_ interleaved: [Float]) {
        let frames = interleaved.count / 2
        for frame in 0..<frames {
            let left = interleaved[frame * 2]
            let right = interleaved[frame * 2 + 1]
            samplePeak = max(samplePeak, abs(left), abs(right))
            // 4x true-peak estimate via cubic interpolation midpoints.
            for channel in 0..<2 {
                let history = channel == 0
                    ? [previousSamples[0], previousSamples[1]]
                    : [previousSamples[2], previousSamples[3]]
                let current = channel == 0 ? left : right
                // Catmull-Rom midpoint between history[1] and current.
                let midpoint = 0.5 * (2 * history[1]
                    + (-history[0] + current) * 0.5
                    + (2 * history[0] - 5 * history[1] + 4 * current) * 0.25
                    + (-history[0] + 3 * history[1] - 3 * current) * 0.125)
                truePeak = max(truePeak, abs(current), abs(midpoint))
            }
            previousSamples = [previousSamples[1], left,
                               previousSamples[3], right]
            let weightedL = highpassL.process(
                shelfL.process(left, channel: 0), channel: 0)
            let weightedR = highpassR.process(
                shelfR.process(right, channel: 1), channel: 1)
            currentHopEnergy += Double(weightedL) * Double(weightedL)
                + Double(weightedR) * Double(weightedR)
            currentHopSamples += 1
            if currentHopSamples >= hopSamples {
                hopEnergies.append(currentHopEnergy / Double(hopSamples))
                currentHopEnergy = 0
                currentHopSamples = 0
            }
        }
    }

    /// Gated integrated loudness. -70 LUFS floor for silence.
    public var integratedLUFS: Float {
        var energies = hopEnergies
        if currentHopSamples > hopSamples / 4 {
            energies.append(currentHopEnergy / Double(max(currentHopSamples, 1)))
        }
        guard energies.count >= 4 else {
            // Shorter than one 400 ms block: plain mean square.
            guard !energies.isEmpty else { return -70 }
            let mean = energies.reduce(0, +) / Double(energies.count)
            return Float(max(-70, -0.691 + 10 * log10(max(mean, 1e-12))))
        }
        // 400 ms blocks = 4 hops.
        var blocks: [Double] = []
        for start in 0...(energies.count - 4) {
            blocks.append(energies[start..<(start + 4)].reduce(0, +) / 4)
        }
        func loudness(_ blockEnergies: [Double]) -> Double {
            guard !blockEnergies.isEmpty else { return -70 }
            let mean = blockEnergies.reduce(0, +) / Double(blockEnergies.count)
            return -0.691 + 10 * log10(max(mean, 1e-12))
        }
        // Absolute gate -70 LUFS, then relative gate -10 LU.
        let absolute = blocks.filter { loudness([$0]) > -70 }
        guard !absolute.isEmpty else { return -70 }
        let ungated = loudness(absolute)
        let relative = absolute.filter { loudness([$0]) > ungated - 10 }
        return Float(max(-70, loudness(relative.isEmpty ? absolute : relative)))
    }

    public var report: TwoDAudioLoudnessReport {
        TwoDAudioLoudnessReport(
            integratedLUFS: integratedLUFS,
            truePeakDB: TwoDAudioMix.decibels(linear: max(truePeak, samplePeak)),
            samplePeakDB: TwoDAudioMix.decibels(linear: samplePeak))
    }

    /// One-shot measurement of a whole buffer.
    public static func measure(
        _ interleaved: [Float], sampleRate: Double
    ) -> TwoDAudioLoudnessReport {
        let meter = TwoDAudioLoudnessMeter(sampleRate: sampleRate)
        meter.feed(interleaved)
        return meter.report
    }

    /// Gain (dB) to hit a loudness target without breaking the
    /// true-peak ceiling. Boost capped at +18 dB.
    public static func masteringGainDB(
        report: TwoDAudioLoudnessReport,
        target: TwoDAudioLoudnessTarget
    ) -> Float {
        guard let targetLUFS = target.integratedLUFS,
              report.integratedLUFS > -69 else { return 0 }
        let loudnessGain = targetLUFS - report.integratedLUFS
        let ceilingGain = target.truePeakCeilingDB - report.truePeakDB
        return min(max(min(loudnessGain, ceilingGain), -24), 18)
    }
}
