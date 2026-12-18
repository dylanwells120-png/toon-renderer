import XCTest
@testable import ToonCore

/// Multi-track audio timeline (0.23.0): migration, editing ops,
/// mix math, peaks, viseme lip sync, markers, normalize, assemble
/// plan, MCP session tools, and Director Check audio notes.
final class TwoDAudioTests: XCTestCase {

    private func clip(
        _ path: String = "voice.wav", start: Int = 0, duration: Int = 48,
        source: Int = 48, volume: Float = 1, pan: Float = 0,
        fadeIn: Int = 0, fadeOut: Int = 0, loop: Bool = false
    ) -> TwoDAudioClip {
        TwoDAudioClip(
            path: path, startFrame: start,
            sourceDurationFrames: source, durationFrames: duration,
            volume: volume, pan: pan,
            fadeInFrames: fadeIn, fadeOutFrames: fadeOut, loop: loop)
    }

    // MARK: Model + migration

    func testStandardTracksAndDefaults() {
        let timeline = TwoDAudioTimeline.standard
        XCTAssertEqual(
            timeline.tracks.map(\.kind),
            [.dialogue, .music, .sfx, .ambience])
        XCTAssertEqual(timeline.masterVolume, 1)
        XCTAssertFalse(timeline.normalizeOnExport)
        XCTAssertTrue(timeline.isValid)
        // Every new document carries the standard tracks.
        XCTAssertEqual(
            TwoDAnimationDocument().audioTimeline.tracks.count, 4)
    }

    func testLegacySoundtrackMigratesToMusicTrackOnDecode() throws {
        let legacyJSON = """
        {"version":1,"name":"Old","width":1920,"height":1080,"fps":24,
         "startFrame":0,"endFrame":95,
         "backgroundColor":{"x":1,"y":1,"z":1,"w":1},
         "layers":[],"cameraKeyframes":[],
         "audioFilePath":"theme.wav"}
        """
        // look key absent too (older file); Vec4 shape may differ, so
        // build via a real document and strip the timeline instead.
        _ = legacyJSON
        var document = TwoDAnimationDocument(name: "Old", endFrame: 95)
        document.audioFilePath = "theme.wav"
        let data = try JSONEncoder().encode(document)
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any])
        object.removeValue(forKey: "audioTimeline")
        object["audioFilePath"] = "theme.wav"
        let stripped = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder().decode(
            TwoDAnimationDocument.self, from: stripped)
        let music = try XCTUnwrap(
            decoded.audioTimeline.tracks.first { $0.kind == .music })
        XCTAssertEqual(music.clips.count, 1)
        XCTAssertEqual(music.clips[0].path, "theme.wav")
        XCTAssertEqual(music.clips[0].startFrame, 0)
        XCTAssertEqual(music.clips[0].durationFrames, 96)
        try decoded.validate()
    }

    func testLegacyMirrorEncodingAndRoundTrip() throws {
        var document = TwoDAnimationDocument(name: "Mix", endFrame: 47)
        let dialogue = document.audioTimeline.tracks[0]
        XCTAssertTrue(document.audioTimeline.addClip(
            clip("line.wav"), toTrack: dialogue.id))
        let data = try JSONEncoder().encode(document)
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any])
        // Older builds see the first clip as the soundtrack.
        XCTAssertEqual(object["audioFilePath"] as? String, "line.wav")
        XCTAssertNotNil(object["audioTimeline"])
        let decoded = try JSONDecoder().decode(
            TwoDAnimationDocument.self, from: data)
        XCTAssertEqual(decoded, document)
        // Deleting every clip silences the legacy mirror too.
        var silent = document
        silent.audioTimeline.tracks[0].clips.removeAll()
        let silentObject = try XCTUnwrap(JSONSerialization.jsonObject(
            with: JSONEncoder().encode(silent)) as? [String: Any])
        XCTAssertNil(silentObject["audioFilePath"])
    }

    func testSettingAudioFilePathPreservesOtherTracks() {
        var document = TwoDAnimationDocument(endFrame: 47)
        let sfx = document.audioTimeline.tracks[2]
        XCTAssertTrue(document.audioTimeline.addClip(
            clip("slam.wav"), toTrack: sfx.id))
        document.audioFilePath = "theme.wav"
        XCTAssertEqual(document.audioTimeline.clipCount, 2)
        XCTAssertEqual(
            document.audioTimeline.tracks
                .first { $0.kind == .music }?.clips.first?.path,
            "theme.wav")
    }

    func testValidationRejectsBadAudio() {
        var document = TwoDAnimationDocument(endFrame: 47)
        document.audioTimeline.masterVolume = 3
        XCTAssertThrowsError(try document.validate())
        document.audioTimeline.masterVolume = 1
        document.audioTimeline.markers = [
            TwoDAudioMarker(name: "late", frame: 999)]
        XCTAssertThrowsError(try document.validate())
        document.audioTimeline.markers = []
        var bad = clip()
        bad.pan = 2
        XCTAssertFalse(bad.isValid)
        XCTAssertFalse(document.audioTimeline.addClip(
            bad, toTrack: document.audioTimeline.tracks[0].id))
    }

    // MARK: Editing ops

    func testTrackAddRenameDeleteReorder() {
        var timeline = TwoDAudioTimeline.standard
        let id = timeline.addTrack(name: "Kai Dialogue")
        XCTAssertNotNil(id)
        XCTAssertNil(timeline.addTrack(name: "kai dialogue")) // dup
        XCTAssertTrue(timeline.renameTrack(id: id!, to: "Mara Dialogue"))
        XCTAssertTrue(timeline.moveTrack(id: id!, by: -1))
        XCTAssertEqual(timeline.tracks[3].name, "Mara Dialogue")
        XCTAssertFalse(timeline.moveTrack(id: timeline.tracks[0].id, by: -1))
        XCTAssertTrue(timeline.removeTrack(id: id!))
        XCTAssertEqual(timeline.tracks.count, 4)
    }

    func testClipMoveTrimSplit() {
        var timeline = TwoDAudioTimeline.standard
        let trackID = timeline.tracks[0].id
        let original = clip(start: 10, duration: 48, source: 96)
        XCTAssertTrue(timeline.addClip(original, toTrack: trackID))

        // Move.
        XCTAssertTrue(timeline.moveClip(id: original.id, toStartFrame: 20))
        XCTAssertEqual(timeline.clip(id: original.id)?.clip.startFrame, 20)

        // Leading trim: start + trimIn move together, sound stays put.
        XCTAssertTrue(timeline.trimClip(
            id: original.id, edge: .leading, byFrames: 8))
        var edited = timeline.clip(id: original.id)!.clip
        XCTAssertEqual(edited.startFrame, 28)
        XCTAssertEqual(edited.trimInFrames, 8)
        XCTAssertEqual(edited.durationFrames, 40)
        // Extend back out.
        XCTAssertTrue(timeline.trimClip(
            id: original.id, edge: .leading, byFrames: -8))
        edited = timeline.clip(id: original.id)!.clip
        XCTAssertEqual(edited.startFrame, 20)
        XCTAssertEqual(edited.trimInFrames, 0)

        // Trailing trim + extend up to the source segment.
        XCTAssertTrue(timeline.trimClip(
            id: original.id, edge: .trailing, byFrames: -16))
        edited = timeline.clip(id: original.id)!.clip
        XCTAssertEqual(edited.durationFrames, 32)
        XCTAssertEqual(edited.trimOutFrames, 96 - 32)
        XCTAssertFalse(timeline.trimClip(
            id: original.id, edge: .trailing, byFrames: 200))

        // Split: head + tail cover the same source span.
        let tailID = timeline.splitClip(id: original.id, atFrame: 36)
        XCTAssertNotNil(tailID)
        let head = timeline.clip(id: original.id)!.clip
        let tail = timeline.clip(id: tailID!)!.clip
        XCTAssertEqual(head.durationFrames, 16)
        XCTAssertEqual(tail.startFrame, 36)
        XCTAssertEqual(tail.durationFrames, 16)
        XCTAssertEqual(tail.trimInFrames, 16)
        XCTAssertEqual(
            head.sourceFrame(atTimelineFrame: 35),
            tail.sourceFrame(atTimelineFrame: 36).map { $0 - 1 })
        XCTAssertNil(timeline.splitClip(id: original.id, atFrame: 20))
    }

    func testSplitLoopingClipKeepsLoopPhase() {
        var timeline = TwoDAudioTimeline.standard
        let trackID = timeline.tracks[3].id
        let rain = clip(
            "rain.wav", start: 0, duration: 96, source: 24, loop: true)
        XCTAssertTrue(timeline.addClip(rain, toTrack: trackID))
        // At frame 30 the loop is 6 frames into its segment.
        XCTAssertEqual(rain.sourceFrame(atTimelineFrame: 30), 6)
        let tailID = timeline.splitClip(id: rain.id, atFrame: 30)
        XCTAssertNotNil(tailID)
        let tail = timeline.clip(id: tailID!)!.clip
        XCTAssertEqual(tail.sourceFrame(atTimelineFrame: 30), 6)
        XCTAssertEqual(tail.sourceFrame(atTimelineFrame: 48), 0)
        XCTAssertEqual(
            tail.sourceFrame(atTimelineFrame: 60),
            rain.sourceFrame(atTimelineFrame: 60))
    }

    func testMarkersNextPrevious() {
        var timeline = TwoDAudioTimeline.standard
        XCTAssertNotNil(timeline.addMarker(name: "line", frame: 24))
        XCTAssertNotNil(timeline.addMarker(name: "slam", frame: 48))
        XCTAssertNotNil(timeline.addMarker(name: "swell", frame: 72))
        XCTAssertEqual(timeline.nextMarker(after: 24)?.name, "slam")
        XCTAssertEqual(timeline.previousMarker(before: 48)?.name, "line")
        XCTAssertNil(timeline.nextMarker(after: 72))
        XCTAssertNil(timeline.previousMarker(before: 24))
        XCTAssertEqual(timeline.sortedMarkers.map(\.frame), [24, 48, 72])
    }

    // MARK: Mix math

    func testPanLawEqualPower() {
        let center = TwoDAudioMix.panGains(pan: 0)
        XCTAssertEqual(center.left, center.right, accuracy: 0.001)
        XCTAssertEqual(center.left, 0.7071, accuracy: 0.001)
        let left = TwoDAudioMix.panGains(pan: -1)
        XCTAssertEqual(left.left, 1, accuracy: 0.001)
        XCTAssertEqual(left.right, 0, accuracy: 0.001)
        let right = TwoDAudioMix.panGains(pan: 1)
        XCTAssertEqual(right.left, 0, accuracy: 0.001)
        XCTAssertEqual(right.right, 1, accuracy: 0.001)
        // Constant power across the arc.
        for pan: Float in [-0.7, -0.3, 0.2, 0.6] {
            let gains = TwoDAudioMix.panGains(pan: pan)
            XCTAssertEqual(
                gains.left * gains.left + gains.right * gains.right,
                1, accuracy: 0.001)
        }
    }

    func testMixGainsVolumeFadeSoloMuteMaster() {
        var timeline = TwoDAudioTimeline.standard
        timeline.masterVolume = 0.5
        let dialogueID = timeline.tracks[0].id
        let musicID = timeline.tracks[1].id
        let voice = clip(volume: 1, fadeIn: 10, fadeOut: 10)
        let theme = clip("theme.wav", volume: 0.8)
        XCTAssertTrue(timeline.addClip(voice, toTrack: dialogueID))
        XCTAssertTrue(timeline.addClip(theme, toTrack: musicID))
        let dialogue = timeline.track(id: dialogueID)!
        let music = timeline.track(id: musicID)!

        // Mid-clip: voice 1 * track 1 * master 0.5, center pan.
        var gains = TwoDAudioMix.gains(
            timeline: timeline, track: dialogue, clip: voice, atFrame: 24)
        XCTAssertEqual(gains.left, 0.5 * 0.7071, accuracy: 0.001)
        // Fade-in starts near silence and rises.
        let fadeStart = TwoDAudioMix.gains(
            timeline: timeline, track: dialogue, clip: voice, atFrame: 0)
        XCTAssertLessThan(fadeStart.left, gains.left * 0.3)
        // Outside the clip: silence.
        gains = TwoDAudioMix.gains(
            timeline: timeline, track: dialogue, clip: voice, atFrame: 99)
        XCTAssertEqual(gains.left, 0)

        // Solo dialogue silences music.
        timeline.tracks[0].isSolo = true
        XCTAssertEqual(timeline.audibleClipCount, 1)
        gains = TwoDAudioMix.gains(
            timeline: timeline, track: music, clip: theme, atFrame: 24)
        XCTAssertEqual(gains.left, 0)
        // Muted track silences even when soloed.
        timeline.tracks[0].isMuted = true
        XCTAssertEqual(timeline.audibleClipCount, 0)
    }

    func testLoopSourceFramesAndPeakEstimate() {
        let rain = clip("rain.wav", duration: 96, source: 24, loop: true)
        XCTAssertEqual(rain.sourceFrame(atTimelineFrame: 0), 0)
        XCTAssertEqual(rain.sourceFrame(atTimelineFrame: 25), 1)
        XCTAssertNil(rain.sourceFrame(atTimelineFrame: 96))
        let short = clip(duration: 96, source: 24)
        XCTAssertNil(short.sourceFrame(atTimelineFrame: 30))

        var timeline = TwoDAudioTimeline.standard
        XCTAssertTrue(timeline.addClip(
            clip(volume: 1.2), toTrack: timeline.tracks[0].id))
        XCTAssertTrue(timeline.addClip(
            clip("b.wav", volume: 0.9), toTrack: timeline.tracks[1].id))
        XCTAssertGreaterThan(
            TwoDAudioMix.maxPeakGainEstimate(
                timeline: timeline, startFrame: 0, endFrame: 47), 1)
    }

    func testNormalizeGainMath() {
        // Peak at 0.5 -> gain to -1 dBFS (0.891).
        XCTAssertEqual(
            TwoDAudioMix.normalizeGain(peak: 0.5),
            0.891 / 0.5, accuracy: 0.01)
        // Silence never boosts.
        XCTAssertEqual(TwoDAudioMix.normalizeGain(peak: 0), 1)
        // Only-attenuate leaves quiet mixes alone.
        XCTAssertEqual(
            TwoDAudioMix.normalizeGain(peak: 0.1, onlyAttenuate: true), 1)
        // Boost capped at +24 dB.
        XCTAssertLessThanOrEqual(
            TwoDAudioMix.normalizeGain(peak: 0.0001),
            TwoDAudioMix.linear(decibels: 24) + 0.001)
        XCTAssertEqual(
            TwoDAudioMix.decibels(linear: 1), 0, accuracy: 0.001)
        XCTAssertEqual(
            TwoDAudioMix.linear(decibels: -6), 0.501, accuracy: 0.001)
    }

    // MARK: Peaks

    func testWaveformPeaksParallel() {
        var samples = [Float](repeating: 0, count: 4000)
        for index in 1000..<2000 { samples[index] = index % 2 == 0 ? 0.8 : -0.8 }
        for index in 3000..<4000 { samples[index] = 0.25 }
        let peaks = TwoDAudioPeaks.compute(
            samples: samples, bucketCount: 4, threads: 4)
        XCTAssertEqual(peaks.count, 4)
        XCTAssertEqual(peaks[0].maximum, 0)
        XCTAssertEqual(peaks[1].maximum, 0.8, accuracy: 0.001)
        XCTAssertEqual(peaks[1].minimum, -0.8, accuracy: 0.001)
        XCTAssertEqual(peaks[1].rms, 0.8, accuracy: 0.001)
        XCTAssertEqual(peaks[3].maximum, 0.25, accuracy: 0.001)
        // Serial and parallel agree.
        XCTAssertEqual(
            peaks,
            TwoDAudioPeaks.compute(samples: samples, bucketCount: 4, threads: 1))
        XCTAssertEqual(
            TwoDAudioPeaks.compute(samples: [], bucketCount: 3).count, 3)
    }

    func testClipPeaksRespectTrimAndLoop() {
        let sourcePeaks = (0..<10).map {
            TwoDAudioPeak(minimum: -Float($0) / 10, maximum: Float($0) / 10)
        }
        var trimmed = clip(duration: 10, source: 100)
        trimmed.trimInFrames = 50
        let peaks = TwoDAudioPeaks.clipPeaks(
            clip: trimmed, sourcePeaks: sourcePeaks, bucketCount: 10)
        XCTAssertEqual(peaks[0].maximum, 0.5, accuracy: 0.001)
        let looping = clip(duration: 40, source: 10, loop: true)
        let loopPeaks = TwoDAudioPeaks.clipPeaks(
            clip: looping, sourcePeaks: sourcePeaks, bucketCount: 40)
        XCTAssertEqual(loopPeaks[10].maximum, loopPeaks[0].maximum)
        XCTAssertEqual(loopPeaks[25].maximum, 0.5, accuracy: 0.001)
    }

    // MARK: Lip sync visemes

    private func tone(
        frequency: Double, seconds: Double, amplitude: Float,
        sampleRate: Double = 48_000
    ) -> [Float] {
        (0..<Int(seconds * sampleRate)).map { index in
            amplitude * Float(sin(
                2 * Double.pi * frequency * Double(index) / sampleRate))
        }
    }

    func testVisemeClassificationBands() {
        // Silence -> closed.
        XCTAssertEqual(
            TwoDSwitchLipSync.classify(
                level: 0.01, lowRatio: 0, midRatio: 0, highRatio: 0,
                zeroCrossingRate: 0),
            .closed)
        // Bright/hissy -> wide.
        XCTAssertEqual(
            TwoDSwitchLipSync.classify(
                level: 0.5, lowRatio: 0.1, midRatio: 0.2, highRatio: 0.7,
                zeroCrossingRate: 0.3),
            .wide)
        // Low-pooled, moderate -> round.
        XCTAssertEqual(
            TwoDSwitchLipSync.classify(
                level: 0.4, lowRatio: 0.8, midRatio: 0.15, highRatio: 0.05,
                zeroCrossingRate: 0.02),
            .round)
        // Loud mid -> open.
        XCTAssertEqual(
            TwoDSwitchLipSync.classify(
                level: 0.9, lowRatio: 0.2, midRatio: 0.6, highRatio: 0.2,
                zeroCrossingRate: 0.05),
            .open)
        // Sensitivity hears quieter speech.
        XCTAssertEqual(
            TwoDSwitchLipSync.classify(
                level: 0.08, lowRatio: 0.3, midRatio: 0.5, highRatio: 0.2,
                zeroCrossingRate: 0.05, sensitivity: 0),
            .closed)
        XCTAssertNotEqual(
            TwoDSwitchLipSync.classify(
                level: 0.08, lowRatio: 0.3, midRatio: 0.5, highRatio: 0.2,
                zeroCrossingRate: 0.05, sensitivity: 1),
            .closed)
        // Child mapping degrades with fewer mouths.
        XCTAssertEqual(TwoDViseme.round.childIndex(childCount: 5), 4)
        XCTAssertEqual(TwoDViseme.wide.childIndex(childCount: 3), 2)
        XCTAssertEqual(TwoDViseme.closed.childIndex(childCount: 3), 0)
    }

    func testLipSyncAnalysisSyntheticTones() {
        // 0.5s low hum, 0.5s bright tone, 0.5s silence at 24fps.
        let samples = tone(frequency: 180, seconds: 0.5, amplitude: 0.5)
            + tone(frequency: 4000, seconds: 0.5, amplitude: 0.5)
            + [Float](repeating: 0, count: 24_000)
        let analysis = TwoDSwitchLipSync.analyze(
            samples: samples, sampleRate: 48_000, fps: 24, frameCount: 36)
        XCTAssertEqual(analysis.count, 36)
        XCTAssertEqual(analysis[6].viseme, .round, "\(analysis[6])")
        XCTAssertEqual(analysis[18].viseme, .wide, "\(analysis[18])")
        XCTAssertEqual(analysis[30].viseme, .closed)
        XCTAssertGreaterThan(
            analysis[18].spectralCentroidHz, analysis[6].spectralCentroidHz)
    }

    func testLipSyncPreviewKeysOnTwosWithOffset() {
        let samples = tone(frequency: 800, seconds: 0.5, amplitude: 0.9)
            + [Float](repeating: 0, count: 24_000)
        let children = (0..<5).map { _ in UUID() }
        let preview = TwoDSwitchLipSync.preview(
            samples: samples, sampleRate: 48_000, fps: 24,
            startFrame: 48, endFrame: 71,
            childLayerIDs: children, sensitivity: 0.5)
        XCTAssertFalse(preview.keys.isEmpty)
        XCTAssertTrue(preview.keys.allSatisfy { ($0.frame - 48) % 2 == 0 })
        XCTAssertEqual(preview.keys.first?.frame, 48)
        XCTAssertEqual(preview.keys.last?.childLayerID, children[0]) // closed
        XCTAssertFalse(preview.summary.isEmpty)
        XCTAssertGreaterThan(preview.visemeCounts[.closed] ?? 0, 0)
    }

    // MARK: Assemble plan

    func testAssemblePlanOffsetsAndCrossfade() {
        let plan = TwoDAudioAssemblePlan.plan(
            sceneFrameCounts: [96, 48, 120],
            crossfadeFrames: 12, masterVolume: 0.9, normalize: true)
        XCTAssertEqual(plan.totalFrames, 264)
        XCTAssertEqual(plan.scenes.map(\.startFrame), [0, 96, 144])
        XCTAssertEqual(plan.scenes[0].fadeInFrames, 0)
        XCTAssertEqual(plan.scenes[0].fadeOutFrames, 12)
        XCTAssertEqual(plan.scenes[1].fadeInFrames, 12)
        XCTAssertEqual(plan.scenes[2].fadeOutFrames, 0)
        // Fade gain dips at boundaries, unity mid-scene.
        XCTAssertLessThan(
            plan.fadeGain(scene: plan.scenes[1], atEpisodeFrame: 96), 0.3)
        XCTAssertEqual(
            plan.fadeGain(scene: plan.scenes[1], atEpisodeFrame: 120),
            1, accuracy: 0.001)
        XCTAssertEqual(
            plan.fadeGain(scene: plan.scenes[1], atEpisodeFrame: 200), 0)
        // Crossfade capped at half a short scene.
        let short = TwoDAudioAssemblePlan.plan(
            sceneFrameCounts: [10, 10], crossfadeFrames: 12)
        XCTAssertEqual(short.scenes[0].fadeOutFrames, 5)
        // Hard cuts.
        let hard = TwoDAudioAssemblePlan.plan(
            sceneFrameCounts: [48, 48], crossfadeFrames: 0)
        XCTAssertEqual(hard.scenes[0].fadeOutFrames, 0)
    }

    // MARK: Status, rebase, director check

    func testAudioStatusTruthfulCounts() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("toon-audio-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data("x".utf8).write(
            to: directory.appendingPathComponent("voice.wav"))

        var document = TwoDAnimationDocument(endFrame: 47)
        var status = TwoDMovieAudioStatus.resolve(
            document: document, documentDirectory: directory)
        XCTAssertFalse(status.hasAudio)
        XCTAssertEqual(status.clipCount, 0)

        XCTAssertTrue(document.audioTimeline.addClip(
            clip("voice.wav"), toTrack: document.audioTimeline.tracks[0].id))
        XCTAssertTrue(document.audioTimeline.addClip(
            clip("missing.wav"), toTrack: document.audioTimeline.tracks[1].id))
        status = TwoDMovieAudioStatus.resolve(
            document: document, documentDirectory: directory)
        XCTAssertTrue(status.hasAudio)
        XCTAssertEqual(status.trackCount, 2)
        XCTAssertEqual(status.clipCount, 2)
        XCTAssertEqual(status.audibleClipCount, 1)
        XCTAssertEqual(status.missingClipCount, 1)

        document.audioTimeline.tracks[0].isMuted = true
        status = TwoDMovieAudioStatus.resolve(
            document: document, documentDirectory: directory)
        XCTAssertFalse(status.hasAudio)
        XCTAssertTrue(status.message.contains("silent"))
    }

    func testSaveRebasesAudioClips() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("toon-audio-rebase-\(UUID().uuidString)")
        let elsewhere = directory.appendingPathComponent("elsewhere")
        let sceneDir = directory.appendingPathComponent("Scenes")
        try FileManager.default.createDirectory(
            at: elsewhere, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: sceneDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let voiceURL = elsewhere.appendingPathComponent("take1.wav")
        try Data("voice".utf8).write(to: voiceURL)

        var document = TwoDAnimationDocument(name: "Scene", endFrame: 47)
        XCTAssertTrue(document.audioTimeline.addClip(
            clip(voiceURL.path), toTrack: document.audioTimeline.tracks[0].id))
        let sceneURL = sceneDir.appendingPathComponent("Scene.toon2d")
        let report = try document.saveRebasingAssets(to: sceneURL)
        XCTAssertEqual(report.copiedFiles.count, 1)
        let stored = document.audioTimeline.tracks[0].clips[0].path
        XCTAssertEqual(stored, "Scene-assets/take1.wav")
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: sceneDir.appendingPathComponent(stored).path))
        // Reloaded scene resolves its clip.
        let loaded = try TwoDAnimationDocument.load(from: sceneURL)
        XCTAssertEqual(loaded, document)
    }

    func testDirectorCheckAudioNotes() {
        var document = TwoDAnimationDocument.celAnimationTemplate()
        document.endFrame = 191 // 8 seconds
        // Give it artwork so the check runs past the empty-scene exit.
        document.layers[1].cels = [TwoDCel(
            frame: 0,
            strokes: [TwoDStroke(points: [TwoDPoint(0, 0), TwoDPoint(10, 10)])])]
        var ids = DirectorCheck.analyze(document).map(\.id)
        XCTAssertTrue(ids.contains("no-audio"), "\(ids)")

        XCTAssertTrue(document.audioTimeline.addClip(
            clip(volume: 1.4), toTrack: document.audioTimeline.tracks[0].id))
        XCTAssertTrue(document.audioTimeline.addClip(
            clip("b.wav", volume: 1.2),
            toTrack: document.audioTimeline.tracks[1].id))
        ids = DirectorCheck.analyze(document).map(\.id)
        XCTAssertTrue(ids.contains("audio-clipping"), "\(ids)")
        XCTAssertTrue(ids.contains("audio-no-markers"), "\(ids)")

        document.audioTimeline.tracks[0].isMuted = true
        document.audioTimeline.tracks[1].isMuted = true
        ids = DirectorCheck.analyze(document).map(\.id)
        XCTAssertTrue(ids.contains("audio-muted-all"), "\(ids)")
    }

    // MARK: MCP session

    func testMCPAudioTools() throws {
        var session = TwoDStudioSession()
        _ = try session.execute(
            tool: "studio_2d_create", arguments: ["name": "Audio MCP"])
        XCTAssertTrue(TwoDStudioSession.toolNames.contains(
            "studio_2d_audio_list"))
        let added = try XCTUnwrap(session.execute(
            tool: "studio_2d_audio_add_clip",
            arguments: [
                "path": "/tmp/theme.wav", "track": "music",
                "start_frame": 0, "duration_frames": 48,
                "source_duration_frames": 96, "trim_in_frames": 4,
                "volume": 0.6, "pan": -0.25,
                "fade_in_frames": 6, "fade_out_frames": 6,
                "loop": true, "master_volume": 0.9, "normalize": true,
            ]) as? [String: Any])
        XCTAssertEqual(added["clip_count"] as? Int, 1)
        XCTAssertEqual(added["track"] as? String, "Music")

        // Custom track creation + marker.
        _ = try session.execute(
            tool: "studio_2d_audio_add_clip",
            arguments: [
                "path": "rain.wav", "track": "Rain Bed",
                "start_frame": 0, "duration_frames": 48, "loop": true,
            ])
        let marker = try XCTUnwrap(session.execute(
            tool: "studio_2d_audio_add_marker",
            arguments: ["name": "Door slam", "frame": 24])
            as? [String: Any])
        XCTAssertNotNil(marker["added_marker_id"])

        let list = try XCTUnwrap(session.execute(
            tool: "studio_2d_audio_list", arguments: [:])
            as? [String: Any])
        XCTAssertEqual(list["clip_count"] as? Int, 2)
        XCTAssertEqual((list["tracks"] as? [[String: Any]])?.count, 5)
        XCTAssertEqual((list["markers"] as? [[String: Any]])?.count, 1)
        XCTAssertEqual(list["normalize_on_export"] as? Bool, true)

        // get_state carries the mix status too.
        let state = try XCTUnwrap(session.execute(
            tool: "studio_2d_get_state", arguments: [:])
            as? [String: Any])
        let audio = try XCTUnwrap(state["audio"] as? [String: Any])
        XCTAssertEqual(audio["clip_count"] as? Int, 2)

        // Export plan reports audio counts.
        let plan = try XCTUnwrap(session.execute(
            tool: "studio_2d_export_movie", arguments: [:])
            as? [String: Any])
        XCTAssertEqual(plan["audio_clips"] as? Int, 2)
        XCTAssertEqual(plan["audio_markers"] as? Int, 1)

        // Invalid clip settings are rejected.
        XCTAssertThrowsError(try session.execute(
            tool: "studio_2d_audio_add_clip",
            arguments: ["path": "x.wav", "volume": 9]))
        XCTAssertThrowsError(try session.execute(
            tool: "studio_2d_audio_add_marker",
            arguments: ["name": "late", "frame": 9999]))
    }

    func testAudioPanelVisibilityPreferenceDefaultsShownAndRoundTrips() {
        let suite = "TwoDAudioPanelPrefs-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertTrue(TwoDAudioPanelPreferences.isVisible(in: defaults))
        TwoDAudioPanelPreferences.setVisible(false, in: defaults)
        XCTAssertFalse(TwoDAudioPanelPreferences.isVisible(in: defaults))
        TwoDAudioPanelPreferences.setVisible(true, in: defaults)
        XCTAssertTrue(TwoDAudioPanelPreferences.isVisible(in: defaults))
    }
}
