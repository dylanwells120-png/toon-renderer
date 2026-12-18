import Foundation
import XCTest
@testable import ToonCore

final class TwoDAudioEffectsTests: XCTestCase {
    private let sampleRate = 48_000.0

    private func sine(freq: Double, seconds: Double,
                      amplitude: Float = 0.5) -> [Float] {
        let frames = Int(seconds * sampleRate)
        var buffer = [Float](repeating: 0, count: frames * 2)
        for frame in 0..<frames {
            let value = amplitude
                * Float(sin(2 * Double.pi * freq * Double(frame) / sampleRate))
            buffer[frame * 2] = value
            buffer[frame * 2 + 1] = value
        }
        return buffer
    }

    private func rms(_ buffer: [Float], from: Int = 0, to: Int? = nil) -> Float {
        let end = min(to ?? buffer.count, buffer.count)
        guard end > from else { return 0 }
        var sum = 0.0
        for index in from..<end { sum += Double(buffer[index]) * Double(buffer[index]) }
        return Float((sum / Double(end - from)).squareRoot())
    }

    private func dominantFrequency(_ mono: [Float]) -> Double {
        // Zero-crossing estimate, good enough for sine tests.
        var crossings = 0
        for index in 1..<mono.count where (mono[index - 1] < 0) != (mono[index] < 0) {
            crossings += 1
        }
        return Double(crossings) / 2 / (Double(mono.count) / sampleRate)
    }

    private func mono(_ stereo: [Float]) -> [Float] {
        stride(from: 0, to: stereo.count, by: 2).map { stereo[$0] }
    }

    // MARK: EQ

    func testEQBoostsAndCutsBands() {
        let low = sine(freq: 100, seconds: 0.5)
        let boosted = TwoDAudioDSP.process(
            low, effect: TwoDAudioEffect(kind: .eq, params: [
                "low_gain": 12, "low_freq": 200]),
            sampleRate: sampleRate).buffer
        XCTAssertGreaterThan(rms(boosted), rms(low) * 1.8)

        let high = sine(freq: 8000, seconds: 0.5)
        let cut = TwoDAudioDSP.process(
            high, effect: TwoDAudioEffect(kind: .eq, params: [
                "high_gain": -15, "high_freq": 6000]),
            sampleRate: sampleRate).buffer
        XCTAssertLessThan(rms(cut), rms(high) * 0.45)

        // Flat EQ is transparent.
        let flat = TwoDAudioDSP.process(
            low, effect: TwoDAudioEffect(kind: .eq),
            sampleRate: sampleRate).buffer
        XCTAssertEqual(rms(flat), rms(low), accuracy: 0.01)
    }

    // MARK: Dynamics

    func testCompressorReducesLoudSignal() {
        let loud = sine(freq: 440, seconds: 0.5, amplitude: 0.9)
        let (out, result) = TwoDAudioDSP.process(
            loud, effect: TwoDAudioEffect(kind: .compressor, params: [
                "threshold": -20, "ratio": 4, "attack_ms": 1,
                "release_ms": 100]),
            sampleRate: sampleRate)
        XCTAssertGreaterThan(result.maxGainReductionDB, 3)
        XCTAssertLessThan(rms(out), rms(loud) * 0.75)
        // Makeup gain brings level back up.
        let (madeUp, _) = TwoDAudioDSP.process(
            loud, effect: TwoDAudioEffect(kind: .compressor, params: [
                "threshold": -20, "ratio": 4, "attack_ms": 1,
                "makeup": 6]),
            sampleRate: sampleRate)
        XCTAssertGreaterThan(rms(madeUp), rms(out) * 1.5)
    }

    func testGateSuppressesQuietParts() {
        var buffer = sine(freq: 440, seconds: 0.25, amplitude: 0.7)
        buffer += sine(freq: 440, seconds: 0.25, amplitude: 0.002)
        let out = TwoDAudioDSP.process(
            buffer, effect: TwoDAudioEffect(kind: .noiseGate, params: [
                "threshold": -40, "range": 36, "release_ms": 20]),
            sampleRate: sampleRate).buffer
        let half = buffer.count / 2
        XCTAssertGreaterThan(rms(out, to: half), 0.3)
        XCTAssertLessThan(rms(out, from: half + 9600), 0.001)
    }

    func testDeesserTamesSibilance() {
        let hiss = sine(freq: 7000, seconds: 0.4, amplitude: 0.6)
        let (out, result) = TwoDAudioDSP.process(
            hiss, effect: TwoDAudioEffect(kind: .deesser, params: [
                "threshold": -30, "freq": 7000, "amount": 1]),
            sampleRate: sampleRate)
        XCTAssertGreaterThan(result.maxGainReductionDB, 1)
        XCTAssertLessThan(rms(out), rms(hiss))
    }

    func testLimiterRespectsCeiling() {
        let loud = sine(freq: 220, seconds: 0.5, amplitude: 1.4)
        let (out, result) = TwoDAudioDSP.process(
            loud, effect: TwoDAudioEffect(kind: .limiter, params: [
                "ceiling": -3]),
            sampleRate: sampleRate)
        let ceiling = TwoDAudioMix.linear(decibels: -3)
        XCTAssertLessThanOrEqual(
            out.reduce(0) { max($0, abs($1)) }, ceiling + 0.001)
        XCTAssertGreaterThan(result.maxGainReductionDB, 2)
    }

    // MARK: Noise reduction

    func testNoiseReductionImprovesSNR() {
        // Deterministic pseudo-noise.
        var seed: UInt64 = 88172645463325252
        func noise() -> Float {
            seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17
            return Float(seed % 20000) / 10000 - 1
        }
        let frames = Int(sampleRate)
        var noisy = [Float](repeating: 0, count: frames * 2)
        var clean = [Float](repeating: 0, count: frames * 2)
        var noiseOnlyMono: [Float] = []
        for frame in 0..<frames {
            let tone = 0.45 * Float(sin(
                2 * Double.pi * 300 * Double(frame) / sampleRate))
            let hiss = noise() * 0.22
            clean[frame * 2] = tone
            clean[frame * 2 + 1] = tone
            noisy[frame * 2] = tone + hiss
            noisy[frame * 2 + 1] = tone + hiss
            if frame < Int(sampleRate / 2) { noiseOnlyMono.append(hiss) }
        }
        let print = TwoDAudioDSP.captureNoisePrint(monoSamples: noiseOnlyMono)
        XCTAssertEqual(print.count, TwoDAudioDSP.noiseFFTSize / 2 + 1)
        var effect = TwoDAudioEffect(kind: .noiseReduction, params: [
            "strength": 0.9, "floor": 0.05])
        effect.noisePrint = print
        let cleaned = TwoDAudioDSP.process(
            noisy, effect: effect, sampleRate: sampleRate).buffer
        func errorRMS(_ buffer: [Float]) -> Float {
            var sum = 0.0
            for index in buffer.indices {
                let diff = Double(buffer[index] - clean[index])
                sum += diff * diff
            }
            return Float((sum / Double(buffer.count)).squareRoot())
        }
        XCTAssertLessThan(errorRMS(cleaned), errorRMS(noisy) * 0.75)
    }

    // MARK: Space

    func testReverbHasDecayingTail() {
        var impulse = [Float](repeating: 0, count: Int(sampleRate) * 2 * 2)
        impulse[0] = 0.9
        impulse[1] = 0.9
        let out = TwoDAudioDSP.process(
            impulse, effect: TwoDAudioEffect(kind: .reverb, params: [
                "size": 0.8, "damping": 0.4, "wet": 0.6,
                "predelay_ms": 0]),
            sampleRate: sampleRate).buffer
        let early = rms(out, from: 4800, to: 24000)
        let late = rms(out, from: 72000, to: 96000)
        XCTAssertGreaterThan(early, 0.005)
        XCTAssertGreaterThan(late, 0.0001)
        XCTAssertLessThan(late, early)
    }

    func testDelayTapsAndFrameSync() {
        var impulse = [Float](repeating: 0, count: Int(sampleRate) * 2)
        impulse[0] = 1
        impulse[1] = 1
        let out = TwoDAudioDSP.process(
            impulse, effect: TwoDAudioEffect(kind: .delay, params: [
                "time_ms": 250, "feedback": 0.5, "wet": 0.8]),
            sampleRate: sampleRate).buffer
        let tap1 = Int(0.25 * sampleRate) * 2
        let tap2 = Int(0.5 * sampleRate) * 2
        XCTAssertGreaterThan(abs(out[tap1]), 0.5)
        XCTAssertGreaterThan(abs(out[tap2]), 0.15)
        XCTAssertLessThan(abs(out[tap2]), abs(out[tap1]))
        // Frame sync: 12 frames at 24 fps = 500 ms.
        let synced = TwoDAudioDSP.process(
            impulse, effect: TwoDAudioEffect(kind: .delay, params: [
                "sync_frames": 12, "feedback": 0, "wet": 0.9]),
            sampleRate: sampleRate, fps: 24).buffer
        XCTAssertGreaterThan(abs(synced[Int(0.5 * sampleRate) * 2]), 0.5)
    }

    // MARK: Pitch / time

    func testPitchShiftUpOctave() {
        let tone = sine(freq: 300, seconds: 1)
        let shifted = TwoDAudioDSP.pitchShift(
            tone, semitones: 12, mix: 1, sampleRate: sampleRate)
        XCTAssertEqual(shifted.count, tone.count)
        let freq = dominantFrequency(Array(mono(shifted).dropFirst(9600)
            .prefix(24000)))
        XCTAssertEqual(freq, 600, accuracy: 90)
    }

    func testTimeStretchKeepsPitch() {
        let tone = sine(freq: 300, seconds: 1)
        let slower = TwoDAudioDSP.timeStretch(
            tone, rate: 0.5, sampleRate: sampleRate)
        XCTAssertEqual(slower.count, tone.count * 2, accuracy: 4096)
        let freq = dominantFrequency(Array(mono(slower).dropFirst(9600)
            .prefix(24000)))
        XCTAssertEqual(freq, 300, accuracy: 60)
    }

    func testDistortionAndTelephone() {
        let tone = sine(freq: 440, seconds: 0.3, amplitude: 0.4)
        let distorted = TwoDAudioDSP.process(
            tone, effect: TwoDAudioEffect(kind: .distortion, params: [
                "drive": 0.8, "mix": 1]),
            sampleRate: sampleRate).buffer
        XCTAssertGreaterThan(rms(distorted), rms(tone))
        // Telephone kills deep bass.
        let bass = sine(freq: 60, seconds: 0.4, amplitude: 0.6)
        let phone = TwoDAudioDSP.process(
            bass, effect: TwoDAudioEffect(kind: .telephone),
            sampleRate: sampleRate).buffer
        XCTAssertLessThan(rms(phone), rms(bass) * 0.25)
    }

    // MARK: Automation / ducking

    func testAutomationInterpolationAndEasing() {
        var lane = TwoDAudioAutomationLane(parameter: .volume)
        lane.setPoint(frame: 0, value: 0, easing: .linear)
        lane.setPoint(frame: 100, value: 1)
        XCTAssertEqual(lane.value(atFrame: 50) ?? -1, 0.5, accuracy: 0.001)
        XCTAssertEqual(lane.value(atFrame: -10) ?? -1, 0, accuracy: 0.001)
        XCTAssertEqual(lane.value(atFrame: 500) ?? -1, 1, accuracy: 0.001)
        var held = TwoDAudioAutomationLane(parameter: .pan)
        held.setPoint(frame: 0, value: -1, easing: .constant)
        held.setPoint(frame: 10, value: 1)
        XCTAssertEqual(held.value(atFrame: 9) ?? 0, -1, accuracy: 0.001)
        // Re-keying replaces.
        lane.setPoint(frame: 50, value: 0.25)
        XCTAssertEqual(lane.value(atFrame: 50) ?? -1, 0.25, accuracy: 0.001)
        XCTAssertTrue(lane.isValid)
    }

    func testDuckingDipsUnderDialogue() {
        let sidechain = sine(freq: 300, seconds: 1, amplitude: 0.5)
        let gains = TwoDAudioDSP.duckingGains(
            sidechain: sidechain,
            ducking: TwoDAudioDucking(isEnabled: true, amountDB: 12),
            sampleRate: sampleRate)
        XCTAssertEqual(gains.count, Int(sampleRate))
        XCTAssertLessThan(gains[gains.count - 1], 0.45)
        let silent = TwoDAudioDSP.duckingGains(
            sidechain: [Float](repeating: 0, count: 9600),
            ducking: TwoDAudioDucking(isEnabled: true, amountDB: 12),
            sampleRate: sampleRate)
        XCTAssertEqual(silent.last ?? 0, 1, accuracy: 0.001)
    }

    // MARK: Loudness

    func testLoudnessMeasurementAndMasteringGain() {
        // -20 dBFS sine, stereo: roughly -23 LUFS (K-weighting +
        // sine crest), definitely not silence or 0.
        let tone = sine(freq: 1000, seconds: 2, amplitude: 0.1)
        let report = TwoDAudioLoudnessMeter.measure(
            tone, sampleRate: sampleRate)
        XCTAssertGreaterThan(report.integratedLUFS, -30)
        XCTAssertLessThan(report.integratedLUFS, -16)
        XCTAssertEqual(report.samplePeakDB, -20, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(report.truePeakDB, report.samplePeakDB - 0.1)
        let gain = TwoDAudioLoudnessMeter.masteringGainDB(
            report: report, target: .youtube)
        XCTAssertGreaterThan(gain, 0)
        // Ceiling wins over loudness when peaks are hot.
        let hot = TwoDAudioLoudnessReport(
            integratedLUFS: -20, truePeakDB: -0.2, samplePeakDB: -0.3)
        XCTAssertLessThanOrEqual(
            TwoDAudioLoudnessMeter.masteringGainDB(
                report: hot, target: .youtube), -0.8 + 0.001)
        let silence = TwoDAudioLoudnessMeter.measure(
            [Float](repeating: 0, count: 96000), sampleRate: sampleRate)
        XCTAssertEqual(silence.integratedLUFS, -70, accuracy: 0.001)
    }

    func testSpectrogramShape() {
        let tone = sine(freq: 1000, seconds: 0.5)
        let columns = TwoDAudioDSP.spectrogram(
            monoSamples: mono(tone), sampleRate: sampleRate)
        XCTAssertFalse(columns.isEmpty)
        XCTAssertEqual(columns.first?.count, 96)
        // Peak bin is somewhere in the lower-middle (log spacing).
        let column = columns[columns.count / 2]
        let peakBin = column.indices.max { column[$0] < column[$1] } ?? 0
        XCTAssertGreaterThan(column[peakBin], -30)
    }

    // MARK: Model / presets / compatibility

    func testPresetsAreValidChains() {
        XCTAssertGreaterThanOrEqual(TwoDAudioPresets.all.count, 8)
        for preset in TwoDAudioPresets.all {
            let chain = TwoDAudioPresets.instantiate(preset)
            XCTAssertTrue(chain.isValidEffectChain, preset.id)
            XCTAssertFalse(chain.isEmpty, preset.id)
        }
        XCTAssertNotNil(TwoDAudioPresets.preset(id: "radio-guard"))
        XCTAssertNotNil(TwoDAudioPresets.preset(id: "concrete-hall"))
    }

    func testOldDocumentDecodesWithoutEffects() throws {
        // A 0.23-era timeline JSON (no fx fields) still decodes.
        let json = """
        {"tracks":[{"name":"Dialogue","kind":"dialogue","volume":1,
        "pan":0,"isMuted":false,"isSolo":false,"clips":[
        {"path":"line.wav","startFrame":0,"durationFrames":48,
        "volume":1,"pan":0}]}],
        "markers":[],"masterVolume":1,"normalizeOnExport":false,
        "assembleCrossfadeFrames":12}
        """
        let timeline = try JSONDecoder().decode(
            TwoDAudioTimeline.self, from: Data(json.utf8))
        XCTAssertTrue(timeline.isValid)
        XCTAssertTrue(timeline.masterEffects.isEmpty)
        XCTAssertEqual(timeline.loudnessTarget, .none)
        XCTAssertEqual(timeline.tracks[0].clips[0].playbackRate, 1)
        XCTAssertFalse(timeline.hasActiveProcessing)
    }

    func testChainProcessingDeterministicAndBypass() {
        let tone = sine(freq: 440, seconds: 0.25)
        let chain = TwoDAudioPresets.instantiate(
            TwoDAudioPresets.preset(id: "dialogue-clean")!)
        let first = TwoDAudioDSP.processChain(
            tone, effects: chain, sampleRate: sampleRate).buffer
        let second = TwoDAudioDSP.processChain(
            tone, effects: chain, sampleRate: sampleRate).buffer
        XCTAssertEqual(first, second)
        var bypassed = chain
        for index in bypassed.indices { bypassed[index].isBypassed = true }
        let dry = TwoDAudioDSP.processChain(
            tone, effects: bypassed, sampleRate: sampleRate).buffer
        XCTAssertEqual(dry, tone)
    }

    func testCompTakeLookupAndSplit() {
        var timeline = TwoDAudioTimeline.standard
        var clip = TwoDAudioClip(
            path: "take1.wav", startFrame: 0,
            sourceDurationFrames: 96, durationFrames: 96)
        let take2 = TwoDAudioTake(name: "Take 2", path: "take2.wav",
                                  durationFrames: 96)
        clip.takes = [TwoDAudioTake(name: "Take 1", path: "take1.wav",
                                    durationFrames: 96), take2]
        clip.compSegments = [TwoDAudioCompSegment(
            startOffsetFrames: 48, durationFrames: 48, takeID: take2.id)]
        XCTAssertNil(clip.compTake(atOffset: 10))
        XCTAssertEqual(clip.compTake(atOffset: 60)?.id, take2.id)
        let dialogue = timeline.tracks.first { $0.kind == .dialogue }!
        XCTAssertTrue(timeline.addClip(clip, toTrack: dialogue.id))
        let tailID = timeline.splitClip(id: clip.id, atFrame: 48)
        XCTAssertNotNil(tailID)
        let tail = timeline.clip(id: tailID!)!.clip
        XCTAssertEqual(tail.compSegments.count, 1)
        XCTAssertEqual(tail.compSegments[0].startOffsetFrames, 0)
        XCTAssertTrue(timeline.isValid)
    }

    func testSessionAudioFXAndAutomationTools() throws {
        var session = TwoDStudioSession()
        _ = try session.execute(tool: "studio_2d_create", arguments: [
            "name": "FX Test", "confirm_discard": true,
        ])
        _ = try session.execute(tool: "studio_2d_audio_add_clip", arguments: [
            "path": "line.wav", "track": "Dialogue",
            "duration_frames": 96,
        ])
        let fxResult = try session.execute(
            tool: "studio_2d_audio_fx", arguments: [
                "target": "track", "track": "Dialogue",
                "action": "preset", "preset": "dialogue-clean",
            ]) as? [String: Any]
        XCTAssertEqual((fxResult?["fx_chain"] as? [[String: Any]])?.count, 4)
        _ = try session.execute(tool: "studio_2d_audio_fx", arguments: [
            "target": "master", "action": "add", "kind": "limiter",
            "params": ["ceiling": -2],
        ])
        let autoResult = try session.execute(
            tool: "studio_2d_audio_automation", arguments: [
                "target": "track", "track": "Music",
                "parameter": "volume", "frame": 24, "value": 0.4,
                "ducking": true, "ducking_amount_db": 9,
                "loudness_target": "youtube",
            ]) as? [String: Any]
        XCTAssertEqual(autoResult?["loudness_target"] as? String, "youtube")
        let tracks = autoResult?["tracks"] as? [[String: Any]]
        let music = tracks?.first { $0["name"] as? String == "Music" }
        XCTAssertEqual(music?["ducking_enabled"] as? Bool, true)
        XCTAssertThrowsError(try session.execute(
            tool: "studio_2d_audio_fx", arguments: [
                "action": "add", "kind": "nope",
            ]))
    }
}
