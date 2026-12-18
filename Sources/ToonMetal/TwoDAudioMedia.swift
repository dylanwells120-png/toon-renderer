import AVFoundation
import Foundation
import ToonCore

// MARK: - Audio media layer (macOS execution, 0.23.0)
//
// ToonCore owns the timeline model and mix math; this file decodes
// audio files and renders the mix sample-accurately at 48 kHz stereo:
//   * chunked mixdown (1-second chunks, source files read in slices)
//     so a feature-length mix never sits in memory,
//   * two-pass loudness normalize (peak pass, then write pass),
//   * streaming 16-bit WAV writing with atomic replace,
//   * waveform peak extraction cached in an LRU,
//   * synced playback + scrub snippets through AVAudioEngine,
//   * microphone voiceover recording with a live level meter.
// Movie/episode export muxes a rendered mixdown WAV into the MP4
// (AAC via AVAssetExportSession), preserving the streaming/atomic
// video pipeline from 0.17.1.

public enum TwoDAudioMedia {
    public static let sampleRate: Double = 48_000

    public struct MixdownResult {
        public var url: URL
        /// Peak before normalize gain (linear, 1 = 0 dBFS).
        public var peak: Float
        /// Gain applied for normalize (1 when off).
        public var appliedGain: Float
        public var clippedSamples: Int
        public var durationSeconds: Double
        public var status: TwoDMovieAudioStatus
        /// Loudness measurement of the written mix (0.25.0).
        public var loudness: TwoDAudioLoudnessReport?
    }

    public static func resolveURL(
        path: String, documentDirectory: URL?
    ) -> URL? {
        TwoDMovieAudioStatus.resolveURL(
            path: path, documentDirectory: documentDirectory)
    }

    /// Source length in timeline frames at `fps`, probing the file.
    public static func durationFrames(url: URL, fps: Double) -> Int? {
        guard let file = try? AVAudioFile(forReading: url),
              file.processingFormat.sampleRate > 0, fps > 0 else { return nil }
        let seconds = Double(file.length) / file.processingFormat.sampleRate
        return max(Int((seconds * fps).rounded()), 1)
    }

    /// Mono samples for lip-sync analysis / peaks, read in chunks so
    /// a long file does not need a second full-size buffer.
    public static func readMonoSamples(
        from url: URL
    ) throws -> (samples: [Float], sampleRate: Double) {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        guard file.length > 0 else {
            throw TwoDLookMediaError.renderFailed(
                "the audio file is empty or cannot be read: \(url.path)")
        }
        var samples: [Float] = []
        samples.reserveCapacity(Int(min(file.length, 200_000_000)))
        let chunkFrames: AVAudioFrameCount = 65_536
        while file.framePosition < file.length {
            guard let buffer = AVAudioPCMBuffer(
                pcmFormat: format, frameCapacity: chunkFrames) else {
                throw TwoDLookMediaError.renderFailed(
                    "could not allocate an audio buffer for \(url.path)")
            }
            try file.read(into: buffer, frameCount: chunkFrames)
            guard buffer.frameLength > 0,
                  let channels = buffer.floatChannelData else { break }
            let length = Int(buffer.frameLength)
            let channelCount = max(Int(format.channelCount), 1)
            let scale = 1 / Float(channelCount)
            for index in 0..<length {
                var sum: Float = 0
                for channel in 0..<channelCount {
                    sum += channels[channel][index]
                }
                samples.append(sum * scale)
            }
        }
        return (samples, format.sampleRate)
    }

    // MARK: Waveform peaks (cached)

    private static let peakCache = TwoDByteLRUCache<String, [TwoDAudioPeak]>(
        budgetBytes: 64 * 1024 * 1024)

    /// Waveform peaks for a file, cached by path + size + mtime.
    /// Extraction decodes mono and computes buckets across cores.
    public static func waveformPeaks(
        url: URL, bucketCount: Int = 512,
        threads: Int = TwoDPerformanceStore.settings.resolvedThreads()
    ) -> [TwoDAudioPeak] {
        let attributes = try? FileManager.default.attributesOfItem(
            atPath: url.path)
        let size = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        let modified = (attributes?[.modificationDate] as? Date)?
            .timeIntervalSince1970 ?? 0
        let key = "\(url.path)|\(size)|\(modified)|\(bucketCount)"
        if let cached = peakCache.value(forKey: key) { return cached }
        guard let audio = try? readMonoSamples(from: url) else {
            return [TwoDAudioPeak](
                repeating: TwoDAudioPeak(), count: bucketCount)
        }
        let peaks = TwoDAudioPeaks.compute(
            samples: audio.samples, bucketCount: bucketCount,
            threads: threads)
        peakCache.set(
            peaks, forKey: key,
            byteSize: peaks.count * MemoryLayout<TwoDAudioPeak>.stride)
        return peaks
    }

    // MARK: Mixdown rendering

    /// One audible clip with its file open for slice reads.
    private final class ClipSource {
        let track: TwoDAudioTrack
        let clip: TwoDAudioClip
        let file: AVAudioFile
        /// Clip-relative frame range this file sounds for (comp
        /// segments); nil = whole clip.
        let offsetRange: Range<Int>?
        var nativeRate: Double { file.processingFormat.sampleRate }
        var channelCount: Int { max(Int(file.processingFormat.channelCount), 1) }

        init?(track: TwoDAudioTrack, clip: TwoDAudioClip, url: URL,
              offsetRange: Range<Int>? = nil) {
            guard let file = try? AVAudioFile(forReading: url) else {
                return nil
            }
            self.track = track
            self.clip = clip
            self.file = file
            self.offsetRange = offsetRange
        }

        /// Interleaved stereo native-rate samples for a source range.
        /// Out-of-range samples are silence.
        func readStereo(
            startSample: Int64, count: Int
        ) -> [Float] {
            var result = [Float](repeating: 0, count: count * 2)
            guard count > 0 else { return result }
            let clampedStart = max(startSample, 0)
            let available = Int64(file.length) - clampedStart
            guard available > 0 else { return result }
            let wanted = min(Int64(count) - (clampedStart - startSample),
                             available)
            guard wanted > 0 else { return result }
            let offset = Int(clampedStart - startSample)
            file.framePosition = clampedStart
            guard let buffer = AVAudioPCMBuffer(
                pcmFormat: file.processingFormat,
                frameCapacity: AVAudioFrameCount(wanted)),
                  (try? file.read(
                    into: buffer,
                    frameCount: AVAudioFrameCount(wanted))) != nil,
                  let channels = buffer.floatChannelData else {
                return result
            }
            let length = Int(buffer.frameLength)
            for index in 0..<length {
                let left = channels[0][index]
                let right = channelCount > 1 ? channels[1][index] : left
                result[(offset + index) * 2] = left
                result[(offset + index) * 2 + 1] = right
            }
            return result
        }
    }

    private static func clipSources(
        document: TwoDAnimationDocument, documentDirectory: URL?
    ) -> [ClipSource] {
        var sources: [ClipSource] = []
        for track in document.audioTimeline.tracks
        where document.audioTimeline.isTrackAudible(track) {
            for clip in track.clips where !clip.isMuted {
                // Comp segments sound from their takes; the rest of
                // the clip sounds from the main file. Emit one source
                // per region so the renderer can stage per clip.
                var regions: [(path: String, range: Range<Int>?)] = []
                if clip.compSegments.isEmpty {
                    regions.append((clip.path, nil))
                } else {
                    var cursor = 0
                    for segment in clip.compSegments.sorted(
                        by: { $0.startOffsetFrames < $1.startOffsetFrames }) {
                        if segment.startOffsetFrames > cursor {
                            regions.append((clip.path,
                                            cursor..<segment.startOffsetFrames))
                        }
                        if let take = clip.takes.first(
                            where: { $0.id == segment.takeID }) {
                            regions.append((take.path,
                                            segment.startOffsetFrames..<segment.endOffsetFrames))
                        }
                        cursor = max(cursor, segment.endOffsetFrames)
                    }
                    if cursor < clip.durationFrames {
                        regions.append((clip.path, cursor..<clip.durationFrames))
                    }
                }
                for region in regions {
                    guard let url = resolveURL(
                        path: region.path, documentDirectory: documentDirectory),
                          FileManager.default.fileExists(atPath: url.path),
                          let source = ClipSource(
                            track: track, clip: clip, url: url,
                            offsetRange: region.range) else { continue }
                    sources.append(source)
                }
            }
        }
        return sources
    }

    /// Render one chunk of the scene mix as interleaved stereo
    /// Float at 48 kHz. `sampleRange` is relative to `startFrame`
    /// (the first rendered timeline frame). Gains come from core
    /// mix math (volume/pan/fades/solo/mute/loop/master).
    public static func renderChunk(
        document: TwoDAnimationDocument,
        documentDirectory: URL?,
        startFrame: Int,
        sampleRange: Range<Int>,
        masterVolumeOverride: Float? = nil
    ) -> [Float] {
        var timeline = document.audioTimeline
        if let masterVolumeOverride {
            timeline.masterVolume = masterVolumeOverride
        }
        let sources = clipSources(
            document: document, documentDirectory: documentDirectory)
        return renderChunk(
            timeline: timeline, fps: document.fps, sources: sources,
            startFrame: startFrame, sampleRange: sampleRange)
    }

    private static func renderChunk(
        timeline: TwoDAudioTimeline, fps: Double,
        sources: [ClipSource], startFrame: Int,
        sampleRange: Range<Int>
    ) -> [Float] {
        let count = max(sampleRange.count, 0)
        guard count > 0, fps > 0 else {
            return [Float](repeating: 0, count: count * 2)
        }
        // Context warm-up: render extra audio before the chunk so
        // stateful effects (reverb/delay/compressor) match a
        // continuous render, then crop. Preview == export.
        let contextSamples = timeline.hasActiveProcessing
            ? Int(min(timeline.processingContextSeconds + 0.25, 4.25)
                * sampleRate)
            : 0
        let extended: Range<Int> = (sampleRange.lowerBound - contextSamples)..<sampleRange.upperBound
        let extendedCount = extended.count
        let samplesPerFrame = sampleRate / fps

        // Stage 1: per-clip buffers (clip gain/fade/pan/automation,
        // pitch/time compensation, clip effect chain).
        // Stage 2: per-track sum + track automation/pan + track chain.
        // Stage 3: ducking from the dialogue sidechain.
        // Stage 4: master volume + master chain.
        var trackBuffers: [UUID: [Float]] = [:]
        var dialogueSidechain = [Float](repeating: 0, count: extendedCount * 2)

        // Dialogue first so its sidechain exists for ducking.
        let orderedTracks = timeline.tracks.sorted {
            ($0.kind == .dialogue ? 0 : 1) < ($1.kind == .dialogue ? 0 : 1)
        }
        for track in orderedTracks where timeline.isTrackAudible(track) {
            var trackBuffer = [Float](repeating: 0, count: extendedCount * 2)
            for clip in track.clips where !clip.isMuted {
                let clipSources = sources.filter {
                    $0.track.id == track.id && $0.clip.id == clip.id
                }
                guard !clipSources.isEmpty else { continue }
                var clipBuffer = renderClipRaw(
                    clip: clip, sources: clipSources, fps: fps,
                    startFrame: startFrame, sampleRange: extended)
                // Pitch without speed + time-stretch pitch compensation.
                let compensation = clip.pitchSemitones
                    - 12 * Float(log2(Double(max(clip.playbackRate, 0.01))))
                if abs(compensation) > 0.01 {
                    clipBuffer = TwoDAudioDSP.pitchShift(
                        clipBuffer, semitones: compensation, mix: 1,
                        sampleRate: sampleRate)
                }
                if clip.effects.hasActiveEffects {
                    clipBuffer = TwoDAudioDSP.processChain(
                        clipBuffer, effects: clip.effects,
                        sampleRate: sampleRate, fps: fps).buffer
                }
                for index in trackBuffer.indices {
                    trackBuffer[index] += clipBuffer[index]
                }
            }
            // Track automation + pan (balance law around center).
            for index in 0..<extendedCount {
                let outputSample = extended.lowerBound + index
                let timelineFrame = startFrame + Int(
                    (Double(outputSample) / samplesPerFrame).rounded(.down))
                let volume = track.automatedVolume(
                    atTimelineFrame: timelineFrame)
                let pan = TwoDAudioMix.panGains(
                    pan: track.automatedPan(atTimelineFrame: timelineFrame))
                let center = Float(0.70710678)
                let leftGain = Float(volume) * Float(pan.left) / center
                let rightGain = Float(volume) * Float(pan.right) / center
                trackBuffer[index * 2] *= leftGain
                trackBuffer[index * 2 + 1] *= rightGain
            }
            if track.effects.hasActiveEffects {
                trackBuffer = TwoDAudioDSP.processChain(
                    trackBuffer, effects: track.effects,
                    sampleRate: sampleRate, fps: fps).buffer
            }
            if track.kind == .dialogue {
                for index in dialogueSidechain.indices {
                    dialogueSidechain[index] += trackBuffer[index]
                }
            }
            trackBuffers[track.id] = trackBuffer
        }

        var output = [Float](repeating: 0, count: extendedCount * 2)
        for track in timeline.tracks where timeline.isTrackAudible(track) {
            guard var trackBuffer = trackBuffers[track.id] else { continue }
            if track.ducking.isEnabled, track.kind != .dialogue {
                let gains = TwoDAudioDSP.duckingGains(
                    sidechain: dialogueSidechain, ducking: track.ducking,
                    sampleRate: sampleRate)
                for frame in 0..<extendedCount {
                    trackBuffer[frame * 2] *= gains[frame]
                    trackBuffer[frame * 2 + 1] *= gains[frame]
                }
            }
            for index in output.indices {
                output[index] += trackBuffer[index] * timeline.masterVolume
            }
        }
        if timeline.masterEffects.hasActiveEffects {
            output = TwoDAudioDSP.processChain(
                output, effects: timeline.masterEffects,
                sampleRate: sampleRate, fps: fps).buffer
        }
        // Crop the context warm-up.
        let cropStart = contextSamples * 2
        return Array(output[cropStart..<(cropStart + count * 2)])
    }

    /// Raw clip audio (source regions incl. comp takes, loop/trim/
    /// rate mapping, clip volume/automation/fade/pan) for a sample
    /// range relative to `startFrame`. No track/master processing.
    private static func renderClipRaw(
        clip: TwoDAudioClip, sources: [ClipSource], fps: Double,
        startFrame: Int, sampleRange: Range<Int>
    ) -> [Float] {
        let count = max(sampleRange.count, 0)
        var output = [Float](repeating: 0, count: count * 2)
        guard count > 0, fps > 0 else { return output }
        let samplesPerFrame = sampleRate / fps
        let rate = Double(max(clip.playbackRate, 0.01))
        let effectiveDuration = clip.loop
            ? clip.durationFrames
            : min(clip.durationFrames,
                  Int(Double(clip.segmentFrames) / rate))
        for source in sources {
            let regionStart = source.offsetRange?.lowerBound ?? 0
            let regionEnd = min(source.offsetRange?.upperBound
                ?? effectiveDuration, effectiveDuration)
            guard regionEnd > regionStart else { continue }
            let clipStartSample = Int(
                (Double(clip.startFrame + regionStart - startFrame)
                    * samplesPerFrame).rounded())
            let clipEndSample = Int(
                (Double(clip.startFrame + regionEnd - startFrame)
                    * samplesPerFrame).rounded())
            let overlapStart = max(sampleRange.lowerBound, clipStartSample)
            let overlapEnd = min(sampleRange.upperBound, clipEndSample)
            guard overlapEnd > overlapStart else { continue }

            var runStart = overlapStart
            while runStart < overlapEnd {
                let offsetFrames = Double(regionStart)
                    + Double(runStart - clipStartSample) / samplesPerFrame
                let segment = Double(clip.segmentFrames)
                let positionInSegment: Double
                var runEnd = overlapEnd
                if clip.loop {
                    positionInSegment = (Double(clip.loopPhaseFrames)
                        + offsetFrames * rate)
                        .truncatingRemainder(dividingBy: segment)
                    let framesToWrap = (segment - positionInSegment) / rate
                    let wrapSample = runStart
                        + Int((framesToWrap * samplesPerFrame).rounded())
                    runEnd = min(overlapEnd, max(wrapSample, runStart + 1))
                } else {
                    positionInSegment = offsetFrames * rate
                }
                let sourceStartFrame = Double(clip.trimInFrames)
                    + positionInSegment
                let runSamples = runEnd - runStart
                let nativeStart = Int64(
                    (sourceStartFrame / fps * source.nativeRate).rounded(.down))
                let nativeCount = Int(
                    (Double(runSamples) / sampleRate * rate
                        * source.nativeRate).rounded(.up)) + 2
                let slice = source.readStereo(
                    startSample: nativeStart, count: nativeCount)
                let sliceStartSeconds = Double(nativeStart) / source.nativeRate
                for index in 0..<runSamples {
                    let outputSample = runStart + index
                    let timelineFrame = startFrame + Int(
                        (Double(outputSample) / samplesPerFrame).rounded(.down))
                    guard clip.contains(frame: timelineFrame) else { continue }
                    let gain = clip.automatedVolume(
                        atTimelineFrame: timelineFrame)
                        * clip.fadeGain(atTimelineFrame: timelineFrame)
                    if gain == 0 { continue }
                    let pan = TwoDAudioMix.panGains(
                        pan: clip.automatedPan(atTimelineFrame: timelineFrame))
                    let sourceSeconds = sourceStartFrame / fps
                        + Double(index) / sampleRate * rate
                    let nativePosition = (sourceSeconds - sliceStartSeconds)
                        * source.nativeRate
                    let base = Int(nativePosition.rounded(.down))
                    let fraction = Float(nativePosition - Double(base))
                    guard base >= 0, base + 1 < nativeCount else { continue }
                    let left = slice[base * 2]
                        + (slice[(base + 1) * 2] - slice[base * 2]) * fraction
                    let right = slice[base * 2 + 1]
                        + (slice[(base + 1) * 2 + 1] - slice[base * 2 + 1])
                        * fraction
                    let outIndex = (outputSample - sampleRange.lowerBound) * 2
                    output[outIndex] += left * gain * pan.left
                    output[outIndex + 1] += right * gain * pan.right
                }
                runStart = runEnd
            }
        }
        return output
    }

    /// Stream a mix to a 16-bit WAV. Two passes when normalizing:
    /// peak first, then write with the normalize gain. The chunk
    /// provider must be deterministic (it is called twice).
    private static func writeWAV(
        to url: URL, totalSamples: Int, normalize: Bool,
        loudnessTarget: TwoDAudioLoudnessTarget = .none,
        chunkProvider: (Range<Int>) -> [Float]
    ) throws -> (peak: Float, appliedGain: Float, clipped: Int,
                 loudness: TwoDAudioLoudnessReport) {
        let chunkSamples = Int(sampleRate)
        var peak: Float = 0
        var gain: Float = 1
        var measuredReport: TwoDAudioLoudnessReport?
        if normalize || loudnessTarget != .none {
            // Measure pass (deterministic provider), then write pass
            // with peak-normalize or LUFS mastering gain.
            let meter = TwoDAudioLoudnessMeter(sampleRate: sampleRate)
            var start = 0
            while start < totalSamples {
                let range = start..<min(start + chunkSamples, totalSamples)
                let chunk = chunkProvider(range)
                meter.feed(chunk)
                for value in chunk { peak = max(peak, abs(value)) }
                start = range.upperBound
            }
            measuredReport = meter.report
            if loudnessTarget != .none {
                gain = TwoDAudioMix.linear(decibels:
                    TwoDAudioLoudnessMeter.masteringGainDB(
                        report: meter.report, target: loudnessTarget))
            } else {
                gain = TwoDAudioMix.normalizeGain(peak: peak, targetDBFS: -1)
            }
        }
        let writeMeter = TwoDAudioLoudnessMeter(sampleRate: sampleRate)

        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        // Placeholder header, patched with real sizes at the end.
        try handle.write(contentsOf: wavHeader(dataBytes: 0))
        var clipped = 0
        var start = 0
        while start < totalSamples {
            let range = start..<min(start + chunkSamples, totalSamples)
            let chunk = chunkProvider(range)
            if !normalize {
                for value in chunk { peak = max(peak, abs(value)) }
            }
            writeMeter.feed(chunk.map { $0 * gain })
            var data = Data(capacity: chunk.count * 2)
            for value in chunk {
                let scaled = value * gain
                if scaled > 1 || scaled < -1 { clipped += 1 }
                let clamped = min(max(scaled, -1), 1)
                var int16 = Int16((clamped * 32_767).rounded()).littleEndian
                withUnsafeBytes(of: &int16) { data.append(contentsOf: $0) }
            }
            try handle.write(contentsOf: data)
            start = range.upperBound
        }
        try handle.seek(toOffset: 0)
        try handle.write(contentsOf: wavHeader(
            dataBytes: totalSamples * 2 * 2))
        var report = writeMeter.report
        report.appliedGainDB = TwoDAudioMix.decibels(linear: gain)
        _ = measuredReport
        return (peak, gain, clipped, report)
    }

    private static func wavHeader(dataBytes: Int) -> Data {
        var data = Data()
        func appendString(_ string: String) { data.append(contentsOf: string.utf8) }
        func appendUInt32(_ value: UInt32) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        func appendUInt16(_ value: UInt16) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        appendString("RIFF")
        appendUInt32(UInt32(36 + dataBytes))
        appendString("WAVE")
        appendString("fmt ")
        appendUInt32(16)
        appendUInt16(1) // PCM
        appendUInt16(2) // stereo
        appendUInt32(UInt32(sampleRate))
        appendUInt32(UInt32(sampleRate) * 4)
        appendUInt16(4)
        appendUInt16(16)
        appendString("data")
        appendUInt32(UInt32(dataBytes))
        return data
    }

    /// Render a scene mixdown WAV (frames `startFrame..<startFrame +
    /// frameCount`) to `url` directly (caller handles atomicity).
    public static func renderMixdown(
        document: TwoDAnimationDocument,
        documentDirectory: URL?,
        startFrame: Int,
        frameCount: Int,
        to url: URL,
        normalize: Bool? = nil,
        masterVolumeOverride: Float? = nil,
        loudnessTargetOverride: TwoDAudioLoudnessTarget? = nil
    ) throws -> MixdownResult {
        var timeline = document.audioTimeline
        if let masterVolumeOverride {
            timeline.masterVolume = masterVolumeOverride
        }
        let sources = clipSources(
            document: document, documentDirectory: documentDirectory)
        let totalSamples = max(
            Int((Double(frameCount) / document.fps * sampleRate).rounded()), 0)
        let result = try writeWAV(
            to: url, totalSamples: totalSamples,
            normalize: normalize ?? timeline.normalizeOnExport,
            loudnessTarget: loudnessTargetOverride ?? timeline.loudnessTarget
        ) { range in
            renderChunk(
                timeline: timeline, fps: document.fps, sources: sources,
                startFrame: startFrame, sampleRange: range)
        }
        return MixdownResult(
            url: url, peak: result.peak, appliedGain: result.appliedGain,
            clippedSamples: result.clipped,
            durationSeconds: Double(totalSamples) / sampleRate,
            status: TwoDMovieAudioStatus.resolve(
                document: document, documentDirectory: documentDirectory),
            loudness: result.loudness)
    }

    /// Export ▾ WAV Mixdown: whole scene, atomic replace.
    public static func exportWAVMixdown(
        document: TwoDAnimationDocument,
        documentDirectory: URL?,
        to url: URL,
        overwrite: Bool = false
    ) throws -> MixdownResult {
        if FileManager.default.fileExists(atPath: url.path), !overwrite {
            throw TwoDLookMediaError.outputExists(url)
        }
        let temporary = TwoDAtomicReplace.temporaryURL(for: url)
        do {
            let result = try renderMixdown(
                document: document, documentDirectory: documentDirectory,
                startFrame: document.startFrame,
                frameCount: document.endFrame - document.startFrame + 1,
                to: temporary)
            try TwoDAtomicReplace.replace(
                temporary: temporary, destination: url)
            return MixdownResult(
                url: url, peak: result.peak,
                appliedGain: result.appliedGain,
                clippedSamples: result.clippedSamples,
                durationSeconds: result.durationSeconds,
                status: result.status,
                loudness: result.loudness)
        } catch {
            TwoDAtomicReplace.discard(temporary)
            throw error
        }
    }

    /// Assemble Episode mix: each scene rendered to a temp mixdown,
    /// then streamed together at plan offsets with boundary fades,
    /// episode master volume and optional normalize.
    public static func renderEpisodeMixdown(
        scenes: [(document: TwoDAnimationDocument, directory: URL?)],
        plan: TwoDAudioAssemblePlan,
        fps: Double,
        to url: URL
    ) throws -> MixdownResult {
        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "toon-episode-audio-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: temporaryDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        // Per-scene mixdowns (scene master applied, no normalize yet:
        // loudness is judged across the whole episode).
        var sceneFiles: [AVAudioFile?] = []
        var audibleScenes = 0
        for (index, scene) in scenes.enumerated() {
            let sceneURL = temporaryDirectory
                .appendingPathComponent("scene-\(index).wav")
            let frameCount = plan.scenes.indices.contains(index)
                ? plan.scenes[index].frameCount
                : scene.document.endFrame - scene.document.startFrame + 1
            // Scene frames may run at the scene fps; the episode
            // timeline is `fps`, so render the scene's own range and
            // let sample counts carry the duration.
            let result = try renderMixdown(
                document: scene.document,
                documentDirectory: scene.directory,
                startFrame: scene.document.startFrame,
                frameCount: Int(
                    Double(frameCount) / fps * scene.document.fps),
                to: sceneURL, normalize: false,
                loudnessTargetOverride: .none)
            if result.status.hasAudio { audibleScenes += 1 }
            sceneFiles.append(try? AVAudioFile(forReading: sceneURL))
        }

        let totalSamples = max(
            Int((Double(plan.totalFrames) / fps * sampleRate).rounded()), 0)
        let samplesPerFrame = sampleRate / fps
        let result = try writeWAV(
            to: url, totalSamples: totalSamples, normalize: plan.normalize,
            loudnessTarget: plan.loudnessTarget
        ) { range in
            var output = [Float](repeating: 0, count: range.count * 2)
            for scene in plan.scenes {
                guard sceneFiles.indices.contains(scene.index),
                      let file = sceneFiles[scene.index] else { continue }
                let sceneStartSample = Int(
                    (Double(scene.startFrame) * samplesPerFrame).rounded())
                let sceneEndSample = Int(
                    (Double(scene.endFrame) * samplesPerFrame).rounded())
                let overlapStart = max(range.lowerBound, sceneStartSample)
                let overlapEnd = min(range.upperBound, sceneEndSample)
                guard overlapEnd > overlapStart else { continue }
                let sourceStart = Int64(overlapStart - sceneStartSample)
                let wanted = overlapEnd - overlapStart
                guard sourceStart < file.length else { continue }
                file.framePosition = sourceStart
                let readable = min(Int64(wanted), file.length - sourceStart)
                guard readable > 0,
                      let buffer = AVAudioPCMBuffer(
                        pcmFormat: file.processingFormat,
                        frameCapacity: AVAudioFrameCount(readable)),
                      (try? file.read(
                        into: buffer,
                        frameCount: AVAudioFrameCount(readable))) != nil,
                      let channels = buffer.floatChannelData else { continue }
                let channelCount = max(
                    Int(file.processingFormat.channelCount), 1)
                for index in 0..<Int(buffer.frameLength) {
                    let episodeSample = overlapStart + index
                    let episodeFrame = Int(
                        (Double(episodeSample) / samplesPerFrame)
                            .rounded(.down))
                    let gain = plan.fadeGain(
                        scene: scene, atEpisodeFrame: episodeFrame)
                        * plan.masterVolume
                    if gain == 0 { continue }
                    let left = channels[0][index]
                    let right = channelCount > 1
                        ? channels[1][index] : left
                    let outIndex = (episodeSample - range.lowerBound) * 2
                    output[outIndex] += left * gain
                    output[outIndex + 1] += right * gain
                }
            }
            return output
        }
        let status = TwoDMovieAudioStatus(
            hasAudio: audibleScenes > 0,
            fileName: nil,
            message: audibleScenes > 0
                ? "episode audio mixed in (\(audibleScenes) of "
                    + "\(scenes.count) scenes have audible clips"
                    + (plan.crossfadeFrames > 0
                        ? ", \(plan.crossfadeFrames)-frame cut crossfades"
                        : "")
                    + (plan.normalize ? ", normalized" : "")
                    + (plan.loudnessTarget != .none
                        ? ", mastered to \(plan.loudnessTarget.displayName)"
                        : "") + ")"
                : "none (no scene has audible audio; episode is silent)",
            trackCount: scenes.reduce(0) {
                $0 + $1.document.audioTimeline.tracks
                    .filter { !$0.clips.isEmpty }.count
            },
            clipCount: scenes.reduce(0) {
                $0 + $1.document.audioTimeline.clipCount
            },
            audibleClipCount: scenes.reduce(0) {
                $0 + $1.document.audioTimeline.audibleClipCount
            })
        return MixdownResult(
            url: url, peak: result.peak, appliedGain: result.appliedGain,
            clippedSamples: result.clipped,
            durationSeconds: Double(totalSamples) / sampleRate,
            status: status,
            loudness: result.loudness)
    }
}

// MARK: - Playback (synced mix + scrub)

/// Plays the scene mix from a playhead frame through AVAudioEngine.
/// The mix is rendered in 0.5-second chunks ahead of the playhead
/// (first chunk synchronously, the rest on a background queue), so
/// what you hear is exactly the export mix: volume, pan, fades,
/// loop, mute/solo and master included, starting frame-accurately
/// at the playhead.
/// Owns the playback session generation and serializes node scheduling
/// with stop/new-play, so a background chunk rendered for an old session
/// can never be scheduled onto the shared player.
final class TwoDPlaybackScheduler: @unchecked Sendable {
    private let lock = NSLock()
    private var generation = 0

    /// Starts a new session and returns its token.
    func beginSession() -> Int {
        lock.lock()
        defer { lock.unlock() }
        generation += 1
        return generation
    }

    /// Invalidates the current session, then runs `stop` while holding
    /// the lock so no schedule call can interleave with the stop.
    @discardableResult
    func endSession(_ stop: () -> Void = {}) -> Int {
        lock.lock()
        defer { lock.unlock() }
        generation += 1
        stop()
        return generation
    }

    /// Runs `action` only when `token` is still the current session.
    /// The check and the schedule happen atomically under the lock.
    @discardableResult
    func schedule(token: Int, _ action: () -> Void) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard generation == token else { return false }
        action()
        return true
    }

    func currentToken() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return generation
    }

    func synchronized(_ action: () -> Void) {
        lock.lock()
        defer { lock.unlock() }
        action()
    }
}

public final class TwoDAudioPlaybackEngine: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let scrubPlayer = AVAudioPlayerNode()
    private var isConfigured = false
    private let scheduler = TwoDPlaybackScheduler()
    private let renderQueue = DispatchQueue(
        label: "toon.audio.playback-render", qos: .userInitiated)

    public init() {}

    private func configureIfNeeded() {
        guard !isConfigured else { return }
        let format = AVAudioFormat(
            standardFormatWithSampleRate: TwoDAudioMedia.sampleRate,
            channels: 2)
        engine.attach(player)
        engine.attach(scrubPlayer)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        engine.connect(scrubPlayer, to: engine.mainMixerNode, format: format)
        isConfigured = true
    }

    private static func makeBuffer(interleaved: [Float]) -> AVAudioPCMBuffer? {
        guard let format = AVAudioFormat(
            standardFormatWithSampleRate: TwoDAudioMedia.sampleRate,
            channels: 2) else { return nil }
        let frames = interleaved.count / 2
        guard frames > 0,
              let buffer = AVAudioPCMBuffer(
                pcmFormat: format,
                frameCapacity: AVAudioFrameCount(frames)),
              let channels = buffer.floatChannelData else { return nil }
        buffer.frameLength = AVAudioFrameCount(frames)
        for index in 0..<frames {
            channels[0][index] = interleaved[index * 2]
            channels[1][index] = interleaved[index * 2 + 1]
        }
        return buffer
    }

    private func makeBuffer(interleaved: [Float]) -> AVAudioPCMBuffer? {
        Self.makeBuffer(interleaved: interleaved)
    }

    /// Start the mix at `fromFrame`. Returns false when nothing
    /// audible exists (caller just plays the picture silently).
    @discardableResult
    public func play(
        document: TwoDAnimationDocument,
        documentDirectory: URL?,
        fromFrame: Int
    ) -> Bool {
        stop()
        let status = TwoDMovieAudioStatus.resolve(
            document: document, documentDirectory: documentDirectory)
        guard status.hasAudio else { return false }
        configureIfNeeded()
        do {
            if !engine.isRunning { try engine.start() }
        } catch {
            return false
        }
        let totalSamples = max(Int(
            (Double(document.endFrame - fromFrame + 1) / document.fps
                * TwoDAudioMedia.sampleRate).rounded()), 0)
        guard totalSamples > 0 else { return false }
        let token = scheduler.beginSession()
        let chunkSamples = Int(TwoDAudioMedia.sampleRate / 2)
        // First chunk now, so sound starts with the picture.
        let firstRange = 0..<min(chunkSamples, totalSamples)
        let firstBuffer = makeBuffer(interleaved: TwoDAudioMedia.renderChunk(
            document: document, documentDirectory: documentDirectory,
            startFrame: fromFrame, sampleRange: firstRange))
        let player = self.player
        var started = false
        scheduler.schedule(token: token) {
            if let firstBuffer {
                player.scheduleBuffer(firstBuffer, completionHandler: nil)
            }
            player.play()
            started = true
        }
        guard started else { return false }
        // Render and schedule the rest ahead of the playhead. Each chunk
        // is re-checked against the session token at schedule time.
        pumpChunks(
            token: token,
            totalSamples: totalSamples,
            chunkSamples: chunkSamples,
            startAt: firstRange.upperBound,
            render: { range in
                TwoDAudioMedia.renderChunk(
                    document: document,
                    documentDirectory: documentDirectory,
                    startFrame: fromFrame, sampleRange: range)
            },
            schedule: { _, chunk in
                if let buffer = TwoDAudioPlaybackEngine.makeBuffer(
                    interleaved: chunk) {
                    player.scheduleBuffer(buffer, completionHandler: nil)
                }
            }
        )
        return true
    }

    /// Renders chunks on the background queue, then passes each one to
    /// `schedule` only while its session token is still current. Stops
    /// silently when the session ended (stop or a new play).
    private func pumpChunks(
        token: Int,
        totalSamples: Int,
        chunkSamples: Int,
        startAt: Int,
        render: @escaping (Range<Int>) -> [Float],
        schedule: @escaping (Range<Int>, [Float]) -> Void,
        completion: (() -> Void)? = nil
    ) {
        renderQueue.async { [weak self] in
            guard let self else {
                completion?()
                return
            }
            var start = startAt
            while start < totalSamples {
                let range = start..<min(start + chunkSamples, totalSamples)
                let chunk = render(range)
                var accepted = false
                accepted = self.scheduler.schedule(token: token) {
                    schedule(range, chunk)
                }
                guard accepted else {
                    completion?()
                    return
                }
                start = range.upperBound
            }
            completion?()
        }
    }

    /// Test seam: runs the same background chunk pipeline and session
    /// gate as play() without touching AVAudioEngine or audio files.
    @discardableResult
    func startChunkPipelineForTesting(
        totalSamples: Int,
        chunkSamples: Int,
        render: @escaping (Range<Int>) -> [Float],
        schedule: @escaping (Int, Range<Int>, [Float]) -> Void,
        completion: @escaping () -> Void = {}
    ) -> Int {
        let token = scheduler.beginSession()
        pumpChunks(
            token: token, totalSamples: totalSamples,
            chunkSamples: chunkSamples, startAt: 0,
            render: render,
            schedule: { range, chunk in schedule(token, range, chunk) },
            completion: completion
        )
        return token
    }

    /// Short snippet at a frame while scrubbing (0.3 s of mix).
    public func playScrub(
        document: TwoDAnimationDocument,
        documentDirectory: URL?,
        frame: Int
    ) {
        let status = TwoDMovieAudioStatus.resolve(
            document: document, documentDirectory: documentDirectory)
        guard status.hasAudio else { return }
        configureIfNeeded()
        do {
            if !engine.isRunning { try engine.start() }
        } catch { return }
        let samples = Int(TwoDAudioMedia.sampleRate * 0.3)
        let token = scheduler.currentToken()
        let chunk = TwoDAudioMedia.renderChunk(
            document: document, documentDirectory: documentDirectory,
            startFrame: frame, sampleRange: 0..<samples)
        guard chunk.contains(where: { abs($0) > 0.0001 }),
              let buffer = TwoDAudioPlaybackEngine.makeBuffer(
                interleaved: chunk) else { return }
        scheduler.schedule(token: token) {
            scrubPlayer.stop()
            scrubPlayer.scheduleBuffer(buffer, completionHandler: nil)
            scrubPlayer.play()
        }
    }

    public func stop() {
        scheduler.endSession { [weak self] in
            guard let self, isConfigured else { return }
            player.stop()
            scrubPlayer.stop()
        }
    }
}

// MARK: - Voiceover recording

/// Microphone capture onto a WAV file with a live level meter.
/// Permission is the standard macOS microphone prompt
/// (NSMicrophoneUsageDescription in the app bundle).
public final class TwoDAudioRecorder: @unchecked Sendable {
    public var onLevel: ((Float) -> Void)?
    private let engine = AVAudioEngine()
    private var file: AVAudioFile?
    private var fileURL: URL?
    private var startedAt: Date?
    public private(set) var isRecording = false

    public init() {}

    public static func requestMicrophoneAccess(
        completion: @escaping @MainActor (Bool) -> Void
    ) {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            Task { @MainActor in completion(true) }
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                Task { @MainActor in completion(granted) }
            }
        default:
            Task { @MainActor in completion(false) }
        }
    }

    public func start(to url: URL) throws {
        guard !isRecording else { return }
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true)
        let input = engine.inputNode
        let format = input.inputFormat(forBus: 0)
        guard format.sampleRate > 0 else {
            throw TwoDLookMediaError.renderFailed(
                "no microphone input is available")
        }
        let file = try AVAudioFile(
            forWriting: url, settings: format.settings,
            commonFormat: format.commonFormat, interleaved: format.isInterleaved)
        self.file = file
        fileURL = url
        input.installTap(onBus: 0, bufferSize: 1024, format: format) {
            [weak self] buffer, _ in
            guard let self, let file = self.file else { return }
            try? file.write(from: buffer)
            if let channels = buffer.floatChannelData,
               buffer.frameLength > 0 {
                var sum = 0.0
                let length = Int(buffer.frameLength)
                for index in 0..<length {
                    let value = Double(channels[0][index])
                    sum += value * value
                }
                let rms = Float((sum / Double(length)).squareRoot())
                let level = min(rms * 3, 1)
                DispatchQueue.main.async { self.onLevel?(level) }
            }
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            self.file = nil
            fileURL = nil
            try? FileManager.default.removeItem(at: url)
            throw error
        }
        startedAt = Date()
        isRecording = true
    }

    /// Stop and return the take (nil when nothing was recorded).
    public func stop() -> (url: URL, durationSeconds: Double)? {
        guard isRecording else { return nil }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        isRecording = false
        let duration = startedAt.map { Date().timeIntervalSince($0) } ?? 0
        startedAt = nil
        // Releasing the file flushes the WAV header.
        file = nil
        guard let fileURL, duration > 0.05 else {
            if let fileURL {
                try? FileManager.default.removeItem(at: fileURL)
            }
            self.fileURL = nil
            return nil
        }
        self.fileURL = nil
        onLevel?(0)
        return (fileURL, duration)
    }
}
