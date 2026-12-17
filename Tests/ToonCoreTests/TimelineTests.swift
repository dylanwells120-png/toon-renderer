import XCTest
@testable import ToonCore

final class TimelineTests: XCTestCase {
    func testDefaultsAt24FPS() {
        let timeline = Timeline()
        XCTAssertEqual(timeline.fps, 24)
        XCTAssertEqual(timeline.startFrame, 0)
        XCTAssertEqual(timeline.endFrame, 23)
        XCTAssertEqual(timeline.currentFrame, 0)
        XCTAssertEqual(timeline.frameCount, 24)
        XCTAssertEqual(timeline.duration, 1.0, accuracy: 1e-12)
        XCTAssertFalse(timeline.isPlaying)
        XCTAssertEqual(timeline.time(forFrame: 0), 0)
        XCTAssertEqual(timeline.time(forFrame: 12), 0.5, accuracy: 1e-12)
        XCTAssertEqual(timeline.time(forFrame: 23), 23.0 / 24.0, accuracy: 1e-12)
        XCTAssertEqual(timeline.currentTime, 0)
    }

    func testInitClampsAndNormalizes() {
        let clampedLow = Timeline(fps: 24, startFrame: 0, endFrame: 10, currentFrame: -5)
        XCTAssertEqual(clampedLow.currentFrame, 0)
        let clampedHigh = Timeline(fps: 24, startFrame: 0, endFrame: 10, currentFrame: 99)
        XCTAssertEqual(clampedHigh.currentFrame, 10)
        let reversed = Timeline(fps: 24, startFrame: 10, endFrame: 2, currentFrame: 5)
        XCTAssertEqual(reversed.startFrame, 2)
        XCTAssertEqual(reversed.endFrame, 10)
        XCTAssertEqual(reversed.frameCount, 9)
        XCTAssertEqual(reversed.currentFrame, 5)
    }

    func testSeekAndStepClampToRange() {
        var timeline = Timeline(fps: 24, startFrame: 10, endFrame: 20, currentFrame: 15)
        timeline.seek(to: 3)
        XCTAssertEqual(timeline.currentFrame, 10)
        timeline.seek(to: 100)
        XCTAssertEqual(timeline.currentFrame, 20)
        timeline.step(by: -1)
        XCTAssertEqual(timeline.currentFrame, 19)
        timeline.step(by: 5)
        XCTAssertEqual(timeline.currentFrame, 20)
        timeline.seek(to: 17)
        XCTAssertEqual(timeline.currentTime, 17.0 / 24.0, accuracy: 1e-12)
    }

    func testAdvanceOnlyMovesOnWholeFrames() {
        var timeline = Timeline(fps: 24, startFrame: 0, endFrame: 23, currentFrame: 0)
        timeline.play()
        timeline.advance(bySeconds: 1.0 / 48.0) // half a frame
        XCTAssertEqual(timeline.currentFrame, 0)
        timeline.advance(bySeconds: 1.0 / 48.0) // second half: one full frame
        XCTAssertEqual(timeline.currentFrame, 1)
        timeline.advance(bySeconds: 0.5) // 12 frames
        XCTAssertEqual(timeline.currentFrame, 13)
    }

    func testPlaybackLoopsFromEndToStart() {
        var timeline = Timeline(fps: 24, startFrame: 0, endFrame: 23, currentFrame: 0)
        timeline.play()
        timeline.advance(bySeconds: 1.0 + 1e-9) // exactly 24 frames
        XCTAssertEqual(timeline.currentFrame, 0)
        timeline.seek(to: 22)
        timeline.advance(bySeconds: 3.0 / 24.0 + 1e-9)
        XCTAssertEqual(timeline.currentFrame, 1)
    }

    func testPlaybackWithOffsetRange() {
        var timeline = Timeline(fps: 24, startFrame: 10, endFrame: 12, currentFrame: 11)
        timeline.play()
        // 11 -> 12 -> 10 -> 11 -> 12 (three-frame loop).
        timeline.advance(bySeconds: 4.0 / 24.0 + 1e-9)
        XCTAssertEqual(timeline.currentFrame, 12)
        timeline.advance(bySeconds: 2.0 / 24.0 + 1e-9)
        XCTAssertEqual(timeline.currentFrame, 11)
    }

    func testPausedTimelineDoesNotAdvance() {
        var timeline = Timeline(fps: 24, startFrame: 0, endFrame: 23, currentFrame: 5)
        timeline.advance(bySeconds: 1.0)
        XCTAssertEqual(timeline.currentFrame, 5)
    }

    func testPauseAndPlayResetPartialFrame() {
        var timeline = Timeline(fps: 24, startFrame: 0, endFrame: 23, currentFrame: 0)
        timeline.togglePlayback()
        XCTAssertTrue(timeline.isPlaying)
        timeline.advance(bySeconds: 0.9 / 24.0) // 0.9 frames, not enough
        timeline.pause()
        XCTAssertFalse(timeline.isPlaying)
        timeline.play()
        timeline.advance(bySeconds: 0.2 / 24.0) // would be 1.1 frames without the reset
        XCTAssertEqual(timeline.currentFrame, 0)
        timeline.advance(bySeconds: 0.8 / 24.0) // 1.0 frames
        XCTAssertEqual(timeline.currentFrame, 1)
    }

    func testInvalidAdvanceValuesAreIgnored() {
        var timeline = Timeline(fps: 24, startFrame: 0, endFrame: 23, currentFrame: 4)
        timeline.play()
        timeline.advance(bySeconds: 0)
        timeline.advance(bySeconds: -1)
        timeline.advance(bySeconds: .nan)
        timeline.advance(bySeconds: .infinity)
        XCTAssertEqual(timeline.currentFrame, 4)
    }

    func testTogglePlayback() {
        var timeline = Timeline()
        timeline.togglePlayback()
        XCTAssertTrue(timeline.isPlaying)
        timeline.togglePlayback()
        XCTAssertFalse(timeline.isPlaying)
    }

    func testSceneTimeIsFrameOverFPS() {
        let timeline = Timeline(fps: 30, startFrame: 0, endFrame: 29, currentFrame: 0)
        XCTAssertEqual(timeline.duration, 1.0, accuracy: 1e-12)
        XCTAssertEqual(timeline.time(forFrame: 15), 0.5, accuracy: 1e-12)
        XCTAssertEqual(timeline.time(forFrame: 29), 29.0 / 30.0, accuracy: 1e-12)
    }
}
