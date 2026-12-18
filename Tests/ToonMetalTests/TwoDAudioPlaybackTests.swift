import Foundation
import XCTest
import ToonCore
@testable import ToonMetal

/// Audio playback chunks render on a background queue. A chunk rendered
/// for an old session must never be scheduled after stop or a new play.
final class TwoDAudioPlaybackTests: XCTestCase {

    private final class TokenLog: @unchecked Sendable {
        private let lock = NSLock()
        private var tokens: [Int] = []
        func append(_ token: Int) {
            lock.lock()
            tokens.append(token)
            lock.unlock()
        }
        var snapshot: [Int] {
            lock.lock()
            defer { lock.unlock() }
            return tokens
        }
    }

    func testStopDropsChunkStillRendering() {
        let engine = TwoDAudioPlaybackEngine()
        let log = TokenLog()
        let renderStarted = expectation(description: "render started")
        let pipelineFinished = expectation(description: "pipeline finished")
        let release = DispatchSemaphore(value: 0)

        engine.startChunkPipelineForTesting(
            totalSamples: 4, chunkSamples: 2,
            render: { range in
                if range.lowerBound == 0 {
                    renderStarted.fulfill()
                    _ = release.wait(timeout: .now() + 3)
                }
                return [Float](repeating: 0.1, count: range.count * 2)
            },
            schedule: { token, _, _ in log.append(token) },
            completion: { pipelineFinished.fulfill() }
        )
        wait(for: [renderStarted], timeout: 2)
        engine.stop()
        release.signal()
        wait(for: [pipelineFinished], timeout: 3)
        XCTAssertEqual(log.snapshot, [], "stopped session must drop its chunk")
    }

    func testNewPlayDropsOldSessionChunkAndSchedulesNewOne() {
        let engine = TwoDAudioPlaybackEngine()
        let log = TokenLog()
        let renderStarted = expectation(description: "old render started")
        let oldFinished = expectation(description: "old pipeline finished")
        let newScheduled = expectation(description: "new session chunk scheduled")
        let release = DispatchSemaphore(value: 0)

        let oldToken = engine.startChunkPipelineForTesting(
            totalSamples: 4, chunkSamples: 2,
            render: { range in
                if range.lowerBound == 0 {
                    renderStarted.fulfill()
                    _ = release.wait(timeout: .now() + 3)
                }
                return [Float](repeating: 0.1, count: range.count * 2)
            },
            schedule: { token, _, _ in log.append(token) },
            completion: { oldFinished.fulfill() }
        )
        wait(for: [renderStarted], timeout: 2)

        // A new playback session starts while the old chunk renders.
        let newToken = engine.startChunkPipelineForTesting(
            totalSamples: 2, chunkSamples: 2,
            render: { range in
                [Float](repeating: 0.2, count: range.count * 2)
            },
            schedule: { token, _, _ in
                log.append(token)
                newScheduled.fulfill()
            }
        )
        XCTAssertNotEqual(oldToken, newToken)
        release.signal()
        wait(for: [oldFinished, newScheduled], timeout: 4)

        XCTAssertEqual(
            log.snapshot, [newToken],
            "only the current session's chunk may be scheduled")
    }

    func testSchedulerEndSessionRejectsOldToken() {
        let scheduler = TwoDPlaybackScheduler()
        let token = scheduler.beginSession()
        var ran = false
        XCTAssertTrue(scheduler.schedule(token: token) { ran = true })
        XCTAssertTrue(ran)
        scheduler.endSession()
        ran = false
        XCTAssertFalse(scheduler.schedule(token: token) { ran = true })
        XCTAssertFalse(ran)
        let fresh = scheduler.beginSession()
        XCTAssertTrue(scheduler.schedule(token: fresh) { ran = true })
        XCTAssertTrue(ran)
    }
}
