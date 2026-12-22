import Foundation

// MARK: - Multi-track audio timeline (0.23.0)
//
// A scene's sound is a small DAW timeline living beside the exposure
// sheet: Dialogue / Music / SFX / Ambience tracks (plus custom tracks),
// clips placed in timeline frames, markers/cues, and a master section.
// All editing and mix math is pure core logic (unit-tested on Linux);
// the macOS media layer decodes files, draws waveforms, plays the mix,
// records voiceover and renders mixdowns using exactly this math.
//
// Frames, not seconds, are the unit everywhere in the model, so clips
// stay glued to drawings when the scene is retimed on twos. Source
// trims are also expressed in timeline frames at the document fps.

public enum TwoDAudioTrackKind: String, Codable, Sendable, CaseIterable {
    case dialogue
    case music
    case sfx
    case ambience
    case custom

    public var displayName: String {
        switch self {
        case .dialogue: "Dialogue"
        case .music: "Music"
        case .sfx: "SFX"
        case .ambience: "Ambience"
        case .custom: "Custom"
        }
    }
}

/// One audio file placed on a track.
public struct TwoDAudioClip: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    /// Display name (defaults to the file name when imported).
    public var name: String
    /// Path relative to the .toon2d when possible, like raster cels.
    public var path: String
    /// First timeline frame the clip sounds on.
    public var startFrame: Int
    /// Frames trimmed from the head of the source file.
    public var trimInFrames: Int
    /// Frames trimmed from the tail of the source file.
    public var trimOutFrames: Int
    /// Source file length in timeline frames; 0 = not probed yet.
    public var sourceDurationFrames: Int
    /// How long the clip sounds on the timeline. May exceed the source
    /// segment when `loop` is on; without loop the source simply ends.
    public var durationFrames: Int
    /// Linear gain 0...2 (1 = unity; >1 can clip, Director Check warns).
    public var volume: Float
    /// -1 (hard left) ... 0 (center) ... 1 (hard right).
    public var pan: Float
    public var fadeInFrames: Int
    public var fadeOutFrames: Int
    public var isMuted: Bool
    /// Repeat the trimmed source segment to fill `durationFrames`.
    public var loop: Bool
    /// Loop phase: frames into the segment where playback starts.
    /// Set when a looping clip is split/trimmed so the tail keeps
    /// sounding exactly where the original clip was in its loop.
    public var loopPhaseFrames: Int
    /// Insert effect chain for this clip (0.25.0).
    public var effects: [TwoDAudioEffect]
    /// Volume/pan automation lanes (frames are timeline frames).
    public var automation: [TwoDAudioAutomationLane]
    /// Time-stretch rate: >1 faster/shorter source mapping,
    /// <1 slower. Pitch is preserved (granular) via the media
    /// layer's source mapping + pitch compensation; see
    /// `pitchSemitones` for pitch without speed change.
    public var playbackRate: Float
    /// Pitch shift in semitones without changing duration.
    public var pitchSemitones: Float
    /// Recorded takes for comping (dialogue loop/punch recording).
    public var takes: [TwoDAudioTake]
    public var activeTakeID: UUID?
    /// Comp segments choosing takes per region of the clip.
    public var compSegments: [TwoDAudioCompSegment]

    public init(
        id: UUID = UUID(),
        name: String = "",
        path: String,
        startFrame: Int = 0,
        trimInFrames: Int = 0,
        trimOutFrames: Int = 0,
        sourceDurationFrames: Int = 0,
        durationFrames: Int = 48,
        volume: Float = 1,
        pan: Float = 0,
        fadeInFrames: Int = 0,
        fadeOutFrames: Int = 0,
        isMuted: Bool = false,
        loop: Bool = false,
        loopPhaseFrames: Int = 0,
        effects: [TwoDAudioEffect] = [],
        automation: [TwoDAudioAutomationLane] = [],
        playbackRate: Float = 1,
        pitchSemitones: Float = 0,
        takes: [TwoDAudioTake] = [],
        activeTakeID: UUID? = nil,
        compSegments: [TwoDAudioCompSegment] = []
    ) {
        self.id = id
        self.name = name.isEmpty
            ? (path as NSString).lastPathComponent : name
        self.path = path
        self.startFrame = startFrame
        self.trimInFrames = trimInFrames
        self.trimOutFrames = trimOutFrames
        self.sourceDurationFrames = sourceDurationFrames
        self.durationFrames = durationFrames
        self.volume = volume
        self.pan = pan
        self.fadeInFrames = fadeInFrames
        self.fadeOutFrames = fadeOutFrames
        self.isMuted = isMuted
        self.loop = loop
        self.loopPhaseFrames = loopPhaseFrames
        self.effects = effects
        self.automation = automation
        self.playbackRate = playbackRate
        self.pitchSemitones = pitchSemitones
        self.takes = takes
        self.activeTakeID = activeTakeID
        self.compSegments = compSegments
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, path, startFrame, trimInFrames, trimOutFrames
        case sourceDurationFrames, durationFrames, volume, pan
        case fadeInFrames, fadeOutFrames, isMuted, loop, loopPhaseFrames
        case effects, automation, playbackRate, pitchSemitones
        case takes, activeTakeID, compSegments
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        path = try container.decode(String.self, forKey: .path)
        name = try container.decodeIfPresent(String.self, forKey: .name)
            ?? (path as NSString).lastPathComponent
        startFrame = try container.decodeIfPresent(Int.self, forKey: .startFrame) ?? 0
        trimInFrames = try container.decodeIfPresent(Int.self, forKey: .trimInFrames) ?? 0
        trimOutFrames = try container.decodeIfPresent(Int.self, forKey: .trimOutFrames) ?? 0
        sourceDurationFrames = try container.decodeIfPresent(
            Int.self, forKey: .sourceDurationFrames) ?? 0
        durationFrames = try container.decodeIfPresent(Int.self, forKey: .durationFrames) ?? 48
        volume = try container.decodeIfPresent(Float.self, forKey: .volume) ?? 1
        pan = try container.decodeIfPresent(Float.self, forKey: .pan) ?? 0
        fadeInFrames = try container.decodeIfPresent(Int.self, forKey: .fadeInFrames) ?? 0
        fadeOutFrames = try container.decodeIfPresent(Int.self, forKey: .fadeOutFrames) ?? 0
        isMuted = try container.decodeIfPresent(Bool.self, forKey: .isMuted) ?? false
        loop = try container.decodeIfPresent(Bool.self, forKey: .loop) ?? false
        loopPhaseFrames = try container.decodeIfPresent(
            Int.self, forKey: .loopPhaseFrames) ?? 0
        effects = try container.decodeIfPresent(
            [TwoDAudioEffect].self, forKey: .effects) ?? []
        automation = try container.decodeIfPresent(
            [TwoDAudioAutomationLane].self, forKey: .automation) ?? []
        playbackRate = try container.decodeIfPresent(
            Float.self, forKey: .playbackRate) ?? 1
        pitchSemitones = try container.decodeIfPresent(
            Float.self, forKey: .pitchSemitones) ?? 0
        takes = try container.decodeIfPresent(
            [TwoDAudioTake].self, forKey: .takes) ?? []
        activeTakeID = try container.decodeIfPresent(
            UUID.self, forKey: .activeTakeID)
        compSegments = try container.decodeIfPresent(
            [TwoDAudioCompSegment].self, forKey: .compSegments) ?? []
    }

    /// Exclusive end frame on the timeline.
    public var endFrame: Int { startFrame + durationFrames }

    /// Length of the trimmed source segment in frames. When the source
    /// length is unknown this falls back to the timeline duration.
    public var segmentFrames: Int {
        guard sourceDurationFrames > 0 else { return max(durationFrames, 1) }
        return max(sourceDurationFrames - trimInFrames - trimOutFrames, 1)
    }

    public func contains(frame: Int) -> Bool {
        frame >= startFrame && frame < endFrame
    }

    /// Source-frame offset (from the file head, trim included) that
    /// sounds at a timeline frame, or nil when the clip is silent
    /// there (outside the clip, or past a non-looping source end).
    public func sourceFrame(atTimelineFrame frame: Int) -> Int? {
        let offset = frame - startFrame
        guard offset >= 0, offset < durationFrames else { return nil }
        let segment = segmentFrames
        let scaledOffset = Int((Float(offset) * playbackRate).rounded(.down))
        if loop {
            return trimInFrames + (loopPhaseFrames + scaledOffset) % segment
        }
        guard scaledOffset < segment else { return nil }
        return trimInFrames + scaledOffset
    }

    /// Fade multiplier 0...1 at a timeline frame (equal-power curve).
    public func fadeGain(atTimelineFrame frame: Int) -> Float {
        let offset = frame - startFrame
        guard offset >= 0, offset < durationFrames else { return 0 }
        var gain: Float = 1
        if fadeInFrames > 0, offset < fadeInFrames {
            gain *= Float(sin(Double(offset + 1) / Double(fadeInFrames + 1)
                * Double.pi / 2))
        }
        let remaining = durationFrames - offset
        if fadeOutFrames > 0, remaining <= fadeOutFrames {
            gain *= Float(sin(Double(remaining) / Double(fadeOutFrames + 1)
                * Double.pi / 2))
        }
        return gain
    }

    public var isValid: Bool {
        !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && startFrame >= 0 && startFrame <= TwoDAnimationDocument.maximumFrame
            && trimInFrames >= 0 && trimOutFrames >= 0
            && sourceDurationFrames >= 0
            && durationFrames >= 1 && durationFrames <= 10_000_000
            && (sourceDurationFrames == 0
                || trimInFrames + trimOutFrames < sourceDurationFrames)
            && volume.isFinite && (0...2).contains(volume)
            && pan.isFinite && (-1...1).contains(pan)
            && fadeInFrames >= 0 && fadeOutFrames >= 0
            && fadeInFrames <= durationFrames
            && fadeOutFrames <= durationFrames
            && loopPhaseFrames >= 0
            && effects.isValidEffectChain
            && automation.isValidAutomation
            && playbackRate.isFinite && (0.25...4).contains(playbackRate)
            && pitchSemitones.isFinite && (-12...12).contains(pitchSemitones)
            && takes.allSatisfy(\.isValid)
            && Set(takes.map(\.id)).count == takes.count
            && compSegments.allSatisfy(\.isValid)
            && compSegments.allSatisfy { segment in
                takes.contains { $0.id == segment.takeID }
                    && segment.endOffsetFrames <= durationFrames
            }
    }

    /// Take sounding at a clip-relative offset, if a comp segment
    /// covers it.
    public func compTake(atOffset offset: Int) -> TwoDAudioTake? {
        guard let segment = compSegments.first(where: {
            offset >= $0.startOffsetFrames && offset < $0.endOffsetFrames
        }) else { return nil }
        return takes.first { $0.id == segment.takeID }
    }

    /// Automation-aware volume/pan at a timeline frame.
    public func automatedVolume(atTimelineFrame frame: Int) -> Float {
        automation.value(.volume, atFrame: frame) ?? volume
    }
    public func automatedPan(atTimelineFrame frame: Int) -> Float {
        automation.value(.pan, atFrame: frame) ?? pan
    }
}

public struct TwoDAudioTrack: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var kind: TwoDAudioTrackKind
    /// Linear gain 0...2.
    public var volume: Float
    /// -1...1, combined with each clip's pan.
    public var pan: Float
    public var isMuted: Bool
    public var isSolo: Bool
    public var clips: [TwoDAudioClip]
    /// Insert effect chain for the whole track (0.25.0).
    public var effects: [TwoDAudioEffect]
    public var automation: [TwoDAudioAutomationLane]
    /// Auto-duck under dialogue (music/ambience beds).
    public var ducking: TwoDAudioDucking

    public init(
        id: UUID = UUID(),
        name: String,
        kind: TwoDAudioTrackKind = .custom,
        volume: Float = 1,
        pan: Float = 0,
        isMuted: Bool = false,
        isSolo: Bool = false,
        clips: [TwoDAudioClip] = [],
        effects: [TwoDAudioEffect] = [],
        automation: [TwoDAudioAutomationLane] = [],
        ducking: TwoDAudioDucking = TwoDAudioDucking()
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.volume = volume
        self.pan = pan
        self.isMuted = isMuted
        self.isSolo = isSolo
        self.clips = clips
        self.effects = effects
        self.automation = automation
        self.ducking = ducking
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, kind, volume, pan, isMuted, isSolo, clips
        case effects, automation, ducking
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try container.decode(String.self, forKey: .name)
        kind = try container.decodeIfPresent(TwoDAudioTrackKind.self, forKey: .kind)
            ?? .custom
        volume = try container.decodeIfPresent(Float.self, forKey: .volume) ?? 1
        pan = try container.decodeIfPresent(Float.self, forKey: .pan) ?? 0
        isMuted = try container.decodeIfPresent(Bool.self, forKey: .isMuted) ?? false
        isSolo = try container.decodeIfPresent(Bool.self, forKey: .isSolo) ?? false
        clips = try container.decodeIfPresent([TwoDAudioClip].self, forKey: .clips) ?? []
        effects = try container.decodeIfPresent(
            [TwoDAudioEffect].self, forKey: .effects) ?? []
        automation = try container.decodeIfPresent(
            [TwoDAudioAutomationLane].self, forKey: .automation) ?? []
        ducking = try container.decodeIfPresent(
            TwoDAudioDucking.self, forKey: .ducking) ?? TwoDAudioDucking()
    }

    public func automatedVolume(atTimelineFrame frame: Int) -> Float {
        automation.value(.volume, atFrame: frame) ?? volume
    }
    public func automatedPan(atTimelineFrame frame: Int) -> Float {
        automation.value(.pan, atFrame: frame) ?? pan
    }

    public var isValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && volume.isFinite && (0...2).contains(volume)
            && pan.isFinite && (-1...1).contains(pan)
            && clips.allSatisfy(\.isValid)
            && Set(clips.map(\.id)).count == clips.count
            && effects.isValidEffectChain
            && automation.isValidAutomation
            && ducking.isValid
    }
}

/// A named cue on the timeline ("door slam", "Kai line 2", ...).
public struct TwoDAudioMarker: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var frame: Int
    public var note: String

    public init(id: UUID = UUID(), name: String, frame: Int, note: String = "") {
        self.id = id
        self.name = name
        self.frame = frame
        self.note = note
    }

    private enum CodingKeys: String, CodingKey { case id, name, frame, note }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try container.decode(String.self, forKey: .name)
        frame = try container.decode(Int.self, forKey: .frame)
        note = try container.decodeIfPresent(String.self, forKey: .note) ?? ""
    }

    public var isValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && frame >= 0 && frame <= TwoDAnimationDocument.maximumFrame
    }
}

/// The whole audio timeline stored in a document.
public struct TwoDAudioTimeline: Codable, Equatable, Sendable {
    public var tracks: [TwoDAudioTrack]
    public var markers: [TwoDAudioMarker]
    /// Master linear gain 0...2 applied to every mixdown/playback.
    public var masterVolume: Float
    /// Peak-normalize mixdowns to -1 dBFS on export.
    public var normalizeOnExport: Bool
    /// Assemble Episode: fade length at scene cuts, in frames
    /// (0 = hard cuts). Sync-preserving dip crossfade; see
    /// `TwoDAudioAssemblePlan`.
    public var assembleCrossfadeFrames: Int
    /// Master insert chain (EQ/comp/limiter…) (0.25.0).
    public var masterEffects: [TwoDAudioEffect]
    /// Delivery loudness target applied on export/assemble.
    public var loudnessTarget: TwoDAudioLoudnessTarget
    /// Punch-in/out region for loop recording (nil = unset).
    public var punchInFrame: Int?
    public var punchOutFrame: Int?
    public var loopRecord: Bool

    public init(
        tracks: [TwoDAudioTrack] = TwoDAudioTimeline.standardTracks,
        markers: [TwoDAudioMarker] = [],
        masterVolume: Float = 1,
        normalizeOnExport: Bool = false,
        assembleCrossfadeFrames: Int = 12,
        masterEffects: [TwoDAudioEffect] = [],
        loudnessTarget: TwoDAudioLoudnessTarget = .none,
        punchInFrame: Int? = nil,
        punchOutFrame: Int? = nil,
        loopRecord: Bool = false
    ) {
        self.tracks = tracks
        self.markers = markers
        self.masterVolume = masterVolume
        self.normalizeOnExport = normalizeOnExport
        self.assembleCrossfadeFrames = assembleCrossfadeFrames
        self.masterEffects = masterEffects
        self.loudnessTarget = loudnessTarget
        self.punchInFrame = punchInFrame
        self.punchOutFrame = punchOutFrame
        self.loopRecord = loopRecord
    }

    /// Deterministic IDs for the four standard tracks so every new
    /// document (and every migrated old document) has the same shape.
    public static func standardTrackID(_ kind: TwoDAudioTrackKind) -> UUID {
        switch kind {
        case .dialogue: UUID(uuidString: "A0D10000-0000-4000-8000-000000000001")!
        case .music: UUID(uuidString: "A0D10000-0000-4000-8000-000000000002")!
        case .sfx: UUID(uuidString: "A0D10000-0000-4000-8000-000000000003")!
        case .ambience: UUID(uuidString: "A0D10000-0000-4000-8000-000000000004")!
        case .custom: UUID()
        }
    }

    public static var standardTracks: [TwoDAudioTrack] {
        [.dialogue, .music, .sfx, .ambience].map { kind in
            TwoDAudioTrack(
                id: standardTrackID(kind),
                name: kind.displayName, kind: kind)
        }
    }

    public static var standard: TwoDAudioTimeline { TwoDAudioTimeline() }

    /// Legacy migration: a pre-0.22 document's single soundtrack becomes
    /// one clip on the Music track spanning the scene.
    public static func migrated(
        legacyPath: String, startFrame: Int, endFrame: Int
    ) -> TwoDAudioTimeline {
        var timeline = TwoDAudioTimeline.standard
        let duration = max(endFrame - startFrame + 1, 1)
        if let index = timeline.tracks.firstIndex(where: { $0.kind == .music }) {
            timeline.tracks[index].clips.append(TwoDAudioClip(
                id: UUID(uuidString: "A0D10000-0000-4000-8000-0000000000FF")!,
                path: legacyPath,
                startFrame: startFrame,
                durationFrames: duration))
        }
        return timeline
    }

    private enum CodingKeys: String, CodingKey {
        case tracks, markers, masterVolume, normalizeOnExport
        case assembleCrossfadeFrames, masterEffects, loudnessTarget
        case punchInFrame, punchOutFrame, loopRecord
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        tracks = try container.decodeIfPresent([TwoDAudioTrack].self, forKey: .tracks)
            ?? Self.standardTracks
        markers = try container.decodeIfPresent([TwoDAudioMarker].self, forKey: .markers)
            ?? []
        masterVolume = try container.decodeIfPresent(Float.self, forKey: .masterVolume) ?? 1
        normalizeOnExport = try container.decodeIfPresent(
            Bool.self, forKey: .normalizeOnExport) ?? false
        assembleCrossfadeFrames = try container.decodeIfPresent(
            Int.self, forKey: .assembleCrossfadeFrames) ?? 12
        masterEffects = try container.decodeIfPresent(
            [TwoDAudioEffect].self, forKey: .masterEffects) ?? []
        loudnessTarget = try container.decodeIfPresent(
            TwoDAudioLoudnessTarget.self, forKey: .loudnessTarget) ?? .none
        punchInFrame = try container.decodeIfPresent(Int.self, forKey: .punchInFrame)
        punchOutFrame = try container.decodeIfPresent(Int.self, forKey: .punchOutFrame)
        loopRecord = try container.decodeIfPresent(Bool.self, forKey: .loopRecord) ?? false
    }

    public var clipCount: Int { tracks.reduce(0) { $0 + $1.clips.count } }
    public var hasClips: Bool { clipCount > 0 }
    public var anySolo: Bool { tracks.contains(where: \.isSolo) }

    /// Clips that can actually be heard (not muted, solo respected).
    public var audibleClipCount: Int {
        tracks.reduce(0) { total, track in
            total + (isTrackAudible(track)
                ? track.clips.filter { !$0.isMuted }.count : 0)
        }
    }

    public func isTrackAudible(_ track: TwoDAudioTrack) -> Bool {
        !track.isMuted && (!anySolo || track.isSolo)
    }

    public func track(id: UUID) -> TwoDAudioTrack? {
        tracks.first { $0.id == id }
    }

    public func track(named name: String) -> TwoDAudioTrack? {
        tracks.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
            ?? tracks.first { $0.kind.rawValue == name.lowercased() }
    }

    public func clip(id: UUID) -> (track: TwoDAudioTrack, clip: TwoDAudioClip)? {
        for track in tracks {
            if let clip = track.clips.first(where: { $0.id == id }) {
                return (track, clip)
            }
        }
        return nil
    }

    /// First clip path for the legacy `audioFilePath` mirror (Music
    /// preferred, so old builds play the soundtrack).
    public var legacySoundtrackPath: String? {
        if let music = tracks.first(where: { $0.kind == .music }),
           let clip = music.clips.first {
            return clip.path
        }
        return tracks.lazy.flatMap(\.clips).first?.path
    }

    public var isValid: Bool {
        masterVolume.isFinite && (0...2).contains(masterVolume)
            && (0...10_000).contains(assembleCrossfadeFrames)
            && tracks.allSatisfy(\.isValid)
            && Set(tracks.map(\.id)).count == tracks.count
            && Set(tracks.flatMap(\.clips).map(\.id)).count == clipCount
            && markers.allSatisfy(\.isValid)
            && Set(markers.map(\.id)).count == markers.count
            && masterEffects.isValidEffectChain
            && (punchInFrame == nil || punchInFrame! >= 0)
            && (punchOutFrame == nil || punchOutFrame! >= 0)
            && (punchInFrame == nil || punchOutFrame == nil
                || punchOutFrame! > punchInFrame!)
    }

    /// True when any effect/automation/ducking/master processing is
    /// active (chunk renders need context warm-up).
    public var hasActiveProcessing: Bool {
        masterEffects.hasActiveEffects
            || tracks.contains { track in
                track.effects.hasActiveEffects
                    || track.ducking.isEnabled
                    || track.clips.contains {
                        $0.effects.hasActiveEffects
                            || abs($0.pitchSemitones) > 0.01
                            || abs($0.playbackRate - 1) > 0.001
                    }
            }
    }

    /// Longest effect tail in the timeline (seconds).
    public var processingContextSeconds: Double {
        var context = masterEffects.contextSeconds
        for track in tracks {
            context = max(context, track.effects.contextSeconds
                + (track.clips.map(\.effects.contextSeconds).max() ?? 0))
        }
        return min(context, 4)
    }

    /// Legacy `audioFilePath` assignment: replace (or add) the first
    /// Music-track clip, preserving every other track/clip.
    public mutating func setLegacySoundtrack(
        path: String, startFrame: Int, durationFrames: Int
    ) {
        if !tracks.contains(where: { $0.kind == .music }) {
            tracks.append(TwoDAudioTrack(
                id: Self.standardTrackID(.music), name: "Music", kind: .music))
        }
        guard let index = tracks.firstIndex(where: { $0.kind == .music })
        else { return }
        let clip = TwoDAudioClip(
            id: tracks[index].clips.first?.id
                ?? UUID(uuidString: "A0D10000-0000-4000-8000-0000000000FF")!,
            path: path, startFrame: startFrame,
            durationFrames: max(durationFrames, 1))
        if tracks[index].clips.isEmpty {
            tracks[index].clips.append(clip)
        } else {
            tracks[index].clips[0] = clip
        }
    }

    // MARK: Track editing

    @discardableResult
    public mutating func addTrack(
        name: String, kind: TwoDAudioTrackKind = .custom
    ) -> UUID? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !tracks.contains(where: {
                  $0.name.caseInsensitiveCompare(trimmed) == .orderedSame
              }) else { return nil }
        let track = TwoDAudioTrack(name: trimmed, kind: kind)
        tracks.append(track)
        return track.id
    }

    @discardableResult
    public mutating func renameTrack(id: UUID, to name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let index = tracks.firstIndex(where: { $0.id == id }),
              !tracks.contains(where: {
                  $0.id != id
                      && $0.name.caseInsensitiveCompare(trimmed) == .orderedSame
              }) else { return false }
        tracks[index].name = trimmed
        return true
    }

    @discardableResult
    public mutating func removeTrack(id: UUID) -> Bool {
        guard tracks.count > 1,
              let index = tracks.firstIndex(where: { $0.id == id })
        else { return false }
        tracks.remove(at: index)
        return true
    }

    /// Move a track up (-1) or down (+1) in the stack.
    @discardableResult
    public mutating func moveTrack(id: UUID, by delta: Int) -> Bool {
        guard let index = tracks.firstIndex(where: { $0.id == id }) else {
            return false
        }
        let target = index + delta
        guard tracks.indices.contains(target) else { return false }
        tracks.swapAt(index, target)
        return true
    }

    // MARK: Clip editing

    @discardableResult
    public mutating func addClip(
        _ clip: TwoDAudioClip, toTrack trackID: UUID
    ) -> Bool {
        guard clip.isValid,
              let index = tracks.firstIndex(where: { $0.id == trackID }),
              self.clip(id: clip.id) == nil else { return false }
        tracks[index].clips.append(clip)
        tracks[index].clips.sort { $0.startFrame < $1.startFrame }
        return true
    }

    @discardableResult
    public mutating func removeClip(id: UUID) -> Bool {
        for index in tracks.indices {
            if let clipIndex = tracks[index].clips.firstIndex(
                where: { $0.id == id }) {
                tracks[index].clips.remove(at: clipIndex)
                return true
            }
        }
        return false
    }

    /// Replace a clip in place (inspector edits). Validates first.
    @discardableResult
    public mutating func updateClip(_ clip: TwoDAudioClip) -> Bool {
        guard clip.isValid else { return false }
        for index in tracks.indices {
            if let clipIndex = tracks[index].clips.firstIndex(
                where: { $0.id == clip.id }) {
                tracks[index].clips[clipIndex] = clip
                tracks[index].clips.sort { $0.startFrame < $1.startFrame }
                return true
            }
        }
        return false
    }

    /// Drag a clip to a new start frame, optionally onto another track.
    @discardableResult
    public mutating func moveClip(
        id: UUID, toStartFrame frame: Int, toTrack trackID: UUID? = nil
    ) -> Bool {
        guard frame >= 0, let found = clip(id: id) else { return false }
        var moved = found.clip
        moved.startFrame = frame
        guard moved.isValid else { return false }
        let destinationID = trackID ?? found.track.id
        guard tracks.contains(where: { $0.id == destinationID }) else {
            return false
        }
        _ = removeClip(id: id)
        return addClip(moved, toTrack: destinationID)
    }

    public enum ClipEdge: Sendable { case leading, trailing }

    /// Edge-trim by a frame delta. Leading trim moves the start and
    /// the source trim together (the sound under the playhead stays
    /// put); trailing trim changes duration (and source tail trim when
    /// the source length is known and the clip is not looping past it).
    @discardableResult
    public mutating func trimClip(
        id: UUID, edge: ClipEdge, byFrames delta: Int
    ) -> Bool {
        guard delta != 0, var clip = clip(id: id)?.clip else { return false }
        switch edge {
        case .leading:
            if clip.loop {
                // Keep the segment; advance the loop phase so the
                // sound under the new head is unchanged.
                let applied = min(max(delta, -clip.startFrame), clip.durationFrames - 1)
                guard applied != 0 else { return false }
                clip.startFrame += applied
                clip.durationFrames -= applied
                let segment = clip.segmentFrames
                clip.loopPhaseFrames = ((clip.loopPhaseFrames + applied) % segment
                    + segment) % segment
                break
            }
            // delta > 0 trims the head; delta < 0 extends it back.
            let applied = min(max(delta, -clip.trimInFrames), clip.durationFrames - 1)
            guard applied != 0, clip.startFrame + applied >= 0 else { return false }
            clip.startFrame += applied
            clip.trimInFrames += applied
            clip.durationFrames -= applied
        case .trailing:
            let newDuration = clip.durationFrames + delta
            guard newDuration >= 1 else { return false }
            if clip.sourceDurationFrames > 0, !clip.loop {
                // Cannot extend past the trimmed source segment.
                let maxDuration = clip.segmentFrames
                guard newDuration <= maxDuration else { return false }
                clip.trimOutFrames = clip.sourceDurationFrames
                    - clip.trimInFrames - newDuration
            }
            clip.durationFrames = newDuration
        }
        clip.fadeInFrames = min(clip.fadeInFrames, clip.durationFrames)
        clip.fadeOutFrames = min(clip.fadeOutFrames, clip.durationFrames)
        return updateClip(clip)
    }

    /// Split a clip at a timeline frame into two clips (the second
    /// keeps the tail, with its source trim advanced; fades move to
    /// the outer edges). Returns the new clip's id.
    @discardableResult
    public mutating func splitClip(id: UUID, atFrame frame: Int) -> UUID? {
        guard let found = clip(id: id) else { return nil }
        let clip = found.clip
        let offset = frame - clip.startFrame
        guard offset >= 1, offset < clip.durationFrames else { return nil }
        var head = clip
        head.durationFrames = offset
        head.fadeOutFrames = 0
        if clip.sourceDurationFrames > 0, !clip.loop {
            head.trimOutFrames = clip.sourceDurationFrames
                - clip.trimInFrames - offset
        }
        var tail = clip
        tail.id = UUID()
        tail.startFrame = frame
        tail.durationFrames = clip.durationFrames - offset
        tail.fadeInFrames = 0
        // Advance the tail's source position, wrapping when looping
        // (loop phase keeps the exact spot in the loop).
        if clip.loop {
            tail.loopPhaseFrames = (clip.loopPhaseFrames + offset) % clip.segmentFrames
        } else {
            tail.trimInFrames = clip.trimInFrames
                + Int((Float(offset) * clip.playbackRate).rounded())
        }
        // Comp segments split with the clip.
        head.compSegments = clip.compSegments.compactMap { segment in
            guard segment.startOffsetFrames < offset else { return nil }
            var kept = segment
            kept.durationFrames = min(segment.durationFrames,
                                      offset - segment.startOffsetFrames)
            return kept.durationFrames >= 1 ? kept : nil
        }
        tail.compSegments = clip.compSegments.compactMap { segment in
            guard segment.endOffsetFrames > offset else { return nil }
            var kept = segment
            kept.id = UUID()
            kept.startOffsetFrames = max(segment.startOffsetFrames - offset, 0)
            kept.durationFrames = min(
                segment.endOffsetFrames - max(segment.startOffsetFrames, offset),
                tail.durationFrames - kept.startOffsetFrames)
            return kept.durationFrames >= 1 ? kept : nil
        }
        head.fadeInFrames = min(head.fadeInFrames, head.durationFrames)
        tail.fadeOutFrames = min(tail.fadeOutFrames, tail.durationFrames)
        guard head.isValid, tail.isValid else { return nil }
        guard updateClip(head) else { return nil }
        guard addClip(tail, toTrack: found.track.id) else {
            _ = updateClip(clip)
            return nil
        }
        return tail.id
    }

    // MARK: Markers

    public var sortedMarkers: [TwoDAudioMarker] {
        markers.sorted { $0.frame < $1.frame }
    }

    @discardableResult
    public mutating func addMarker(
        name: String, frame: Int, note: String = ""
    ) -> UUID? {
        let marker = TwoDAudioMarker(name: name, frame: frame, note: note)
        guard marker.isValid else { return nil }
        markers.append(marker)
        markers.sort { $0.frame < $1.frame }
        return marker.id
    }

    @discardableResult
    public mutating func removeMarker(id: UUID) -> Bool {
        let before = markers.count
        markers.removeAll { $0.id == id }
        return markers.count != before
    }

    public func nextMarker(after frame: Int) -> TwoDAudioMarker? {
        sortedMarkers.first { $0.frame > frame }
    }

    public func previousMarker(before frame: Int) -> TwoDAudioMarker? {
        sortedMarkers.last { $0.frame < frame }
    }
}

// MARK: - Mix math

public enum TwoDAudioMix {
    /// Equal-power pan law: center is -3 dB per side, hard pan is
    /// unity on one side, total power stays constant across the arc.
    public static func panGains(pan: Float) -> (left: Float, right: Float) {
        let clamped = min(max(pan, -1), 1)
        let angle = (Double(clamped) + 1) * Double.pi / 4
        return (Float(cos(angle)), Float(sin(angle)))
    }

    /// Combined clip+track pan (clamped), as used by the mixer.
    public static func combinedPan(track: TwoDAudioTrack, clip: TwoDAudioClip) -> Float {
        min(max(track.pan + clip.pan, -1), 1)
    }

    /// Stereo gains for one clip at one timeline frame, master
    /// included. Zero when muted/soloed-out/outside the clip or past
    /// a non-looping source end.
    public static func gains(
        timeline: TwoDAudioTimeline,
        track: TwoDAudioTrack,
        clip: TwoDAudioClip,
        atFrame frame: Int
    ) -> (left: Float, right: Float) {
        guard timeline.isTrackAudible(track), !clip.isMuted,
              clip.sourceFrame(atTimelineFrame: frame) != nil else {
            return (0, 0)
        }
        let gain = clip.automatedVolume(atTimelineFrame: frame)
            * track.automatedVolume(atTimelineFrame: frame)
            * timeline.masterVolume
            * clip.fadeGain(atTimelineFrame: frame)
        let pan = panGains(pan: min(max(
            track.automatedPan(atTimelineFrame: frame)
                + clip.automatedPan(atTimelineFrame: frame), -1), 1))
        return (gain * pan.left, gain * pan.right)
    }

    /// Worst-case summed gain at a frame (all audible clips at full
    /// scale). >1 means clipping is possible — Director Check input.
    public static func peakGainEstimate(
        timeline: TwoDAudioTimeline, atFrame frame: Int
    ) -> Float {
        var peak: Float = 0
        for track in timeline.tracks {
            for clip in track.clips {
                let gains = gains(
                    timeline: timeline, track: track, clip: clip, atFrame: frame)
                peak = max(peak, gains.left, gains.right)
                // Overlapping clips sum; approximate with the sum of the
                // louder side of each clip.
            }
        }
        var sum: Float = 0
        for track in timeline.tracks where timeline.isTrackAudible(track) {
            for clip in track.clips where !clip.isMuted
                && clip.sourceFrame(atTimelineFrame: frame) != nil {
                sum += clip.automatedVolume(atTimelineFrame: frame)
                    * track.automatedVolume(atTimelineFrame: frame)
                    * timeline.masterVolume
                    * clip.fadeGain(atTimelineFrame: frame)
            }
        }
        return max(peak, sum)
    }

    public static func maxPeakGainEstimate(
        timeline: TwoDAudioTimeline, startFrame: Int, endFrame: Int
    ) -> Float {
        guard endFrame >= startFrame else { return 0 }
        var peak: Float = 0
        // Clip boundaries are where the sum changes; checking every
        // clip start/end (and the range start) is exact enough.
        var frames: Set<Int> = [startFrame]
        for track in timeline.tracks {
            for clip in track.clips {
                frames.insert(min(max(clip.startFrame, startFrame), endFrame))
                frames.insert(min(max(clip.endFrame - 1, startFrame), endFrame))
            }
        }
        for frame in frames {
            peak = max(peak, peakGainEstimate(timeline: timeline, atFrame: frame))
        }
        return peak
    }

    // MARK: Loudness normalize

    /// Gain that brings `peak` (linear, 1 = 0 dBFS) to the target
    /// ceiling. Never boosts silence, never boosts by more than
    /// +24 dB, and is 1 when already at/above target if `onlyAttenuate`.
    public static func normalizeGain(
        peak: Float, targetDBFS: Float = -1, onlyAttenuate: Bool = false
    ) -> Float {
        guard peak.isFinite, peak > 1e-6 else { return 1 }
        let target = pow(Float(10), targetDBFS / 20)
        var gain = target / peak
        if onlyAttenuate { gain = min(gain, 1) }
        return min(max(gain, 0), pow(Float(10), 24 / 20))
    }

    public static func decibels(linear: Float) -> Float {
        guard linear > 1e-9 else { return -120 }
        return 20 * log10(linear)
    }

    public static func linear(decibels: Float) -> Float {
        pow(Float(10), decibels / 20)
    }
}

// MARK: - Waveform peaks

public struct TwoDAudioPeak: Equatable, Sendable {
    public var minimum: Float
    public var maximum: Float
    public var rms: Float
    public init(minimum: Float = 0, maximum: Float = 0, rms: Float = 0) {
        self.minimum = minimum
        self.maximum = maximum
        self.rms = rms
    }
}

public enum TwoDAudioPeaks {
    /// Min/max/RMS per bucket, computed across cores with
    /// `TwoDParallel` (deterministic, bucket-ordered). Buckets beyond
    /// the samples are silence.
    public static func compute(
        samples: [Float], bucketCount: Int,
        threads: Int = TwoDPerformanceSettings.standard.resolvedThreads()
    ) -> [TwoDAudioPeak] {
        guard bucketCount > 0 else { return [] }
        guard !samples.isEmpty else {
            return [TwoDAudioPeak](repeating: TwoDAudioPeak(), count: bucketCount)
        }
        return TwoDParallel.map(count: bucketCount, threads: threads) { bucket in
            let start = samples.count * bucket / bucketCount
            let end = max(start + 1, samples.count * (bucket + 1) / bucketCount)
            var minimum: Float = 0
            var maximum: Float = 0
            var sumSquares = 0.0
            var count = 0
            for index in start..<min(end, samples.count) {
                let value = samples[index]
                minimum = min(minimum, value)
                maximum = max(maximum, value)
                sumSquares += Double(value) * Double(value)
                count += 1
            }
            return TwoDAudioPeak(
                minimum: minimum, maximum: maximum,
                rms: count > 0 ? Float((sumSquares / Double(count)).squareRoot()) : 0)
        }
    }

    /// Peaks for the visible slice of a clip (trim/loop aware): the
    /// bucket for timeline offset `i` reads the source position the
    /// mixer would play. `sourcePeaks` covers the whole source file.
    public static func clipPeaks(
        clip: TwoDAudioClip, sourcePeaks: [TwoDAudioPeak], bucketCount: Int
    ) -> [TwoDAudioPeak] {
        guard bucketCount > 0, !sourcePeaks.isEmpty else {
            return [TwoDAudioPeak](repeating: TwoDAudioPeak(), count: max(bucketCount, 0))
        }
        let sourceFrames = max(clip.sourceDurationFrames, 1)
        return (0..<bucketCount).map { bucket in
            let offset = clip.durationFrames * bucket / bucketCount
            guard let sourceFrame = clip.sourceFrame(
                atTimelineFrame: clip.startFrame + offset) else {
                return TwoDAudioPeak()
            }
            let index: Int
            if clip.sourceDurationFrames > 0 {
                index = min(
                    sourcePeaks.count - 1,
                    max(0, sourceFrame * sourcePeaks.count / sourceFrames))
            } else {
                // Source length not probed yet: spread the peaks across the clip.
                index = min(
                    sourcePeaks.count - 1,
                    max(0, offset * sourcePeaks.count / max(clip.durationFrames, 1)))
            }
            return sourcePeaks[index]
        }
    }
}

// MARK: - Assemble Episode audio plan

/// Where each scene's mix lands in the episode and how cuts fade.
/// Scene start offsets are the plain cumulative frame counts (audio
/// stays in sync with the picture); a crossfade is a sync-preserving
/// dip: the outgoing scene fades out over its last
/// `crossfadeFrames`, the incoming scene fades in over its first
/// `crossfadeFrames`. With handles in the source clips this reads as
/// a crossfade at the cut without drifting sync.
public struct TwoDAudioAssemblePlan: Equatable, Sendable {
    public struct Scene: Equatable, Sendable {
        public var index: Int
        public var startFrame: Int
        public var frameCount: Int
        public var fadeInFrames: Int
        public var fadeOutFrames: Int
        public var endFrame: Int { startFrame + frameCount }
    }

    public var scenes: [Scene]
    public var totalFrames: Int
    public var crossfadeFrames: Int
    public var masterVolume: Float
    public var normalize: Bool
    public var loudnessTarget: TwoDAudioLoudnessTarget = .none

    public static func plan(
        sceneFrameCounts: [Int],
        crossfadeFrames: Int,
        masterVolume: Float = 1,
        normalize: Bool = false,
        loudnessTarget: TwoDAudioLoudnessTarget = .none
    ) -> TwoDAudioAssemblePlan {
        let counts = sceneFrameCounts.map { max($0, 0) }
        var scenes: [Scene] = []
        var offset = 0
        for (index, count) in counts.enumerated() {
            // A fade never eats more than half the scene.
            let fadeCap = max(count / 2, 0)
            let fade = min(max(crossfadeFrames, 0), fadeCap)
            scenes.append(Scene(
                index: index,
                startFrame: offset,
                frameCount: count,
                fadeInFrames: index == 0 ? 0 : fade,
                fadeOutFrames: index == counts.count - 1 ? 0 : fade))
            offset += count
        }
        return TwoDAudioAssemblePlan(
            scenes: scenes,
            totalFrames: offset,
            crossfadeFrames: max(crossfadeFrames, 0),
            masterVolume: min(max(masterVolume, 0), 2),
            normalize: normalize,
            loudnessTarget: loudnessTarget)
    }

    /// Boundary fade multiplier for a scene at an episode frame.
    public func fadeGain(scene: Scene, atEpisodeFrame frame: Int) -> Float {
        let offset = frame - scene.startFrame
        guard offset >= 0, offset < scene.frameCount else { return 0 }
        var gain: Float = 1
        if scene.fadeInFrames > 0, offset < scene.fadeInFrames {
            gain *= Float(sin(Double(offset + 1)
                / Double(scene.fadeInFrames + 1) * Double.pi / 2))
        }
        let remaining = scene.frameCount - offset
        if scene.fadeOutFrames > 0, remaining <= scene.fadeOutFrames {
            gain *= Float(sin(Double(remaining)
                / Double(scene.fadeOutFrames + 1) * Double.pi / 2))
        }
        return gain
    }
}


extension TwoDAnimationDocument {
    /// `audioFilePath` is a derived legacy mirror of the audio
    /// timeline, so equality ignores it (the timeline is the truth).
    /// Every other field must be compared: undo, unsaved-change checks and
    /// MCP edits skip a change that leaves two documents "equal".
    public static func == (
        lhs: TwoDAnimationDocument, rhs: TwoDAnimationDocument
    ) -> Bool {
        lhs.version == rhs.version && lhs.name == rhs.name
            && lhs.width == rhs.width && lhs.height == rhs.height
            && lhs.fps == rhs.fps
            && lhs.startFrame == rhs.startFrame
            && lhs.endFrame == rhs.endFrame
            && lhs.backgroundColor == rhs.backgroundColor
            && lhs.layers == rhs.layers
            && lhs.cameraKeyframes == rhs.cameraKeyframes
            && lhs.look == rhs.look
            && lhs.audioTimeline == rhs.audioTimeline
            && lhs.palette == rhs.palette
            && lhs.shaders == rhs.shaders
            && lhs.paper == rhs.paper
            && lhs.references == rhs.references
            && lhs.puppets == rhs.puppets
            && lhs.symbols == rhs.symbols
    }

    /// Keep the legacy mirror in step after direct timeline edits.
    public mutating func syncLegacyAudioPath() {
        // Assigning through didSet would re-migrate; only update when
        // the mirror already names a clip in the timeline or is nil.
        let mirror = audioTimeline.legacySoundtrackPath
        if audioFilePath != mirror {
            // Bypass migration by clearing first, then setting a path
            // that already exists as a clip (didSet no-ops then).
            audioFilePath = nil
            audioFilePath = mirror
        }
    }
}

/// User preference for the 2D window's collapsible audio panel.
/// Hidden/shown state survives launches; audio data itself is untouched.
public enum TwoDAudioPanelPreferences {
    public static let visibleKey = "toon.2d.audioPanelVisible"

    public static func isVisible(
        in defaults: UserDefaults = .standard
    ) -> Bool {
        if defaults.object(forKey: visibleKey) == nil { return true }
        return defaults.bool(forKey: visibleKey)
    }

    public static func setVisible(
        _ visible: Bool, in defaults: UserDefaults = .standard
    ) {
        defaults.set(visible, forKey: visibleKey)
    }
}
