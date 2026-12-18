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
        var nativeRate: Double { file.processingFormat.sampleRate }
        var channelCount: Int { max(Int(file.processingFormat.channelCount), 1) }

        init?(track: TwoDAudioTrack, clip: TwoDAudioClip, url: URL) {
            guard let file = try? AVAudioFile(forReading: url) else {
                return nil
            }
            self.track = track
            self.clip = clip
            self.file = file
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
                guard let url = resolveURL(
                    path: clip.path, documentDirectory: documentDirectory),
                      FileManager.default.fileExists(atPath: url.path),
                      let source = ClipSource(
                        track: track, clip: clip, url: url) else { continue }
                sources.append(source)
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
        var output = [Float](repeating: 0, count: count * 2)
        guard count > 0, fps > 0 else { return output }
        let samplesPerFrame = sampleRate / fps
        for source in sources {
            let clip = source.clip
            let effectiveDuration = clip.loop
                ? clip.durationFrames
                : min(clip.durationFrames, clip.segmentFrames)
            // Overlap of this clip with the chunk, in output samples.
            let clipStartSample = Int(
                (Double(clip.startFrame - startFrame) * samplesPerFrame)
                    .rounded())
            let clipEndSample = Int(
                (Double(clip.startFrame + effectiveDuration - startFrame)
                    * samplesPerFrame).rounded())
            let overlapStart = max(sampleRange.lowerBound, clipStartSample)
            let overlapEnd = min(sampleRange.upperBound, clipEndSample)
            guard overlapEnd > overlapStart else { continue }

            // Split the overlap into runs where the source position
            // is continuous (loop wraps start a new run).
            var runStart = overlapStart
            while runStart < overlapEnd {
                let offsetFrames = Double(runStart - clipStartSample)
                    / samplesPerFrame
                let segment = Double(clip.segmentFrames)
                let positionInSegment: Double
                var runEnd = overlapEnd
                if clip.loop {
                    positionInSegment = (Double(clip.loopPhaseFrames)
                        + offsetFrames).truncatingRemainder(dividingBy: segment)
                    let framesToWrap = segment - positionInSegment
                    let wrapSample = runStart
                        + Int((framesToWrap * samplesPerFrame).rounded())
                    runEnd = min(overlapEnd, max(wrapSample, runStart + 1))
                } else {
                    positionInSegment = offsetFrames
                }
                let sourceStartFrame = Double(clip.trimInFrames)
                    + positionInSegment
                let runSamples = runEnd - runStart
                // Native-rate slice covering the run (+1 for interp).
                let nativeStart = Int64(
                    (sourceStartFrame / fps * source.nativeRate).rounded(.down))
                let nativeCount = Int(
                    (Double(runSamples) / sampleRate * source.nativeRate)
                        .rounded(.up)) + 2
                let slice = source.readStereo(
                    startSample: nativeStart, count: nativeCount)
                let sliceStartSeconds = Double(nativeStart) / source.nativeRate
                for index in 0..<runSamples {
                    let outputSample = runStart + index
                    let timelineFrame = startFrame + Int(
                        (Double(outputSample) / samplesPerFrame).rounded(.down))
                    let gains = TwoDAudioMix.gains(
                        timeline: timeline, track: source.track,
                        clip: clip, atFrame: timelineFrame)
                    if gains.left == 0, gains.right == 0 { continue }
                    let sourceSeconds = sourceStartFrame / fps
                        + Double(index) / sampleRate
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
                    output[outIndex] += left * gains.left
                    output[outIndex + 1] += right * gains.right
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
        chunkProvider: (Range<Int>) -> [Float]
    ) throws -> (peak: Float, appliedGain: Float, clipped: Int) {
        let chunkSamples = Int(sampleRate)
        var peak: Float = 0
        if normalize {
            var start = 0
            while start < totalSamples {
                let range = start..<min(start + chunkSamples, totalSamples)
                for value in chunkProvider(range) {
                    peak = max(peak, abs(value))
                }
                start = range.upperBound
            }
        }
        let gain = normalize
            ? TwoDAudioMix.normalizeGain(peak: peak, targetDBFS: -1) : 1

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
        return (peak, gain, clipped)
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
        masterVolumeOverride: Float? = nil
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
            normalize: normalize ?? timeline.normalizeOnExport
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
                document: document, documentDirectory: documentDirectory))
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
                status: result.status)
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
                to: sceneURL, normalize: false)
            if result.status.hasAudio { audibleScenes += 1 }
            sceneFiles.append(try? AVAudioFile(forReading: sceneURL))
        }

        let totalSamples = max(
            Int((Double(plan.totalFrames) / fps * sampleRate).rounded()), 0)
        let samplesPerFrame = sampleRate / fps
        let result = try writeWAV(
            to: url, totalSamples: totalSamples, normalize: plan.normalize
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
                    + (plan.normalize ? ", normalized" : "") + ")"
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
            status: status)
    }
}

// MARK: - Playback (synced mix + scrub)

/// Plays the scene mix from a playhead frame through AVAudioEngine.
/// The mix is rendered in 0.5-second chunks ahead of the playhead
/// (first chunk synchronously, the rest on a background queue), so
/// what you hear is exactly the export mix: volume, pan, fades,
/// loop, mute/solo and master included, starting frame-accurately
/// at the playhead.
public final class TwoDAudioPlaybackEngine: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let scrubPlayer = AVAudioPlayerNode()
    private var isConfigured = false
    private let lock = NSLock()
    private var generation = 0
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

    private func makeBuffer(interleaved: [Float]) -> AVAudioPCMBuffer? {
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
        lock.lock()
        generation += 1
        let token = generation
        lock.unlock()
        let chunkSamples = Int(TwoDAudioMedia.sampleRate / 2)
        // First chunk now, so sound starts with the picture.
        let firstRange = 0..<min(chunkSamples, totalSamples)
        if let buffer = makeBuffer(interleaved: TwoDAudioMedia.renderChunk(
            document: document, documentDirectory: documentDirectory,
            startFrame: fromFrame, sampleRange: firstRange)) {
            player.scheduleBuffer(buffer, completionHandler: nil)
        }
        player.play()
        // Render and schedule the rest ahead of the playhead.
        renderQueue.async { [weak self] in
            guard let self else { return }
            var start = firstRange.upperBound
            while start < totalSamples {
                self.lock.lock()
                let current = self.generation
                self.lock.unlock()
                guard current == token else { return }
                let range = start..<min(start + chunkSamples, totalSamples)
                let chunk = TwoDAudioMedia.renderChunk(
                    document: document,
                    documentDirectory: documentDirectory,
                    startFrame: fromFrame, sampleRange: range)
                if let buffer = self.makeBuffer(interleaved: chunk) {
                    self.player.scheduleBuffer(buffer, completionHandler: nil)
                }
                start = range.upperBound
            }
        }
        return true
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
        let chunk = TwoDAudioMedia.renderChunk(
            document: document, documentDirectory: documentDirectory,
            startFrame: frame, sampleRange: 0..<samples)
        guard chunk.contains(where: { abs($0) > 0.0001 }),
              let buffer = makeBuffer(interleaved: chunk) else { return }
        scrubPlayer.stop()
        scrubPlayer.scheduleBuffer(buffer, completionHandler: nil)
        scrubPlayer.play()
    }

    public func stop() {
        lock.lock()
        generation += 1
        lock.unlock()
        if isConfigured {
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
        try engine.start()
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
