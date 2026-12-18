import XCTest
@testable import ToonCore

final class MovieRenderLimitsTests: XCTestCase {
    private let shotID = UUID()

    private func clip(inFrame: Int, outFrame: Int) -> MovieClip {
        MovieClip(shotID: shotID, inFrame: inFrame, outFrame: outFrame)
    }

    func testPreviewLimitsMatchDocumentedValues() {
        XCTAssertEqual(MovieRenderLimits.previewMaximumDimension, 960)
        XCTAssertEqual(MovieRenderLimits.previewMaximumFrames, 3_600)
        XCTAssertEqual(MovieRenderLimits.fullMaximumFrames, 1_000_000)
        XCTAssertEqual(MovieRenderLimits.maximumFrames(isPreview: true), 3_600)
        XCTAssertEqual(MovieRenderLimits.maximumFrames(isPreview: false), 1_000_000)
    }

    func testPreviewSizeScalesLongestSideDownTo960() {
        let cases: [(width: Int, height: Int, expected: MovieVideoSize)] = [
            (1920, 1080, MovieVideoSize(width: 960, height: 540)),
            (3840, 2160, MovieVideoSize(width: 960, height: 540)),
            (1280, 720, MovieVideoSize(width: 960, height: 540)),
            (1000, 1000, MovieVideoSize(width: 960, height: 960)),
            (1080, 1920, MovieVideoSize(width: 540, height: 960)),
            (800, 600, MovieVideoSize(width: 800, height: 600)),
            (960, 540, MovieVideoSize(width: 960, height: 540)),
            (961, 541, MovieVideoSize(width: 960, height: 540)),
            (1919, 1079, MovieVideoSize(width: 960, height: 538)),
            (3, 1000, MovieVideoSize(width: 2, height: 960)),
        ]
        for testCase in cases {
            let size = MovieRenderLimits.outputSize(
                width: testCase.width,
                height: testCase.height,
                maximumDimension: MovieRenderLimits.previewMaximumDimension
            )
            XCTAssertEqual(
                size,
                testCase.expected,
                "unexpected preview size for \(testCase.width)x\(testCase.height)"
            )
            XCTAssertLessThanOrEqual(max(size.width, size.height), 960)
            XCTAssertEqual(size.width % 2, 0)
            XCTAssertEqual(size.height % 2, 0)
        }
    }

    func testFullExportKeepsResolutionAndRoundsOddSidesUp() {
        XCTAssertEqual(
            MovieRenderLimits.outputSize(width: 1920, height: 1080, maximumDimension: nil),
            MovieVideoSize(width: 1920, height: 1080)
        )
        XCTAssertEqual(
            MovieRenderLimits.outputSize(width: 1279, height: 719, maximumDimension: nil),
            MovieVideoSize(width: 1280, height: 720)
        )
        XCTAssertEqual(
            MovieRenderLimits.outputSize(width: 961, height: 541, maximumDimension: nil),
            MovieVideoSize(width: 962, height: 542)
        )
    }

    func testPreviewAllowsExactly3600Frames() throws {
        let clips = [
            clip(inFrame: 0, outFrame: 1799),
            clip(inFrame: 0, outFrame: 1799),
        ]
        XCTAssertEqual(
            try MovieRenderLimits.totalFrames(of: clips, limit: MovieRenderLimits.previewMaximumFrames),
            3_600
        )
    }

    func testPreviewRejectsMoreThan3600Frames() {
        let singleClip = [clip(inFrame: 0, outFrame: 3_600)]
        XCTAssertThrowsError(
            try MovieRenderLimits.totalFrames(of: singleClip, limit: MovieRenderLimits.previewMaximumFrames)
        ) { error in
            XCTAssertEqual(error as? MovieFrameLimitError, .tooManyFrames(limit: 3_600))
        }

        let multipleClips = [
            clip(inFrame: 0, outFrame: 1799),
            clip(inFrame: 0, outFrame: 1800),
        ]
        XCTAssertThrowsError(
            try MovieRenderLimits.totalFrames(of: multipleClips, limit: MovieRenderLimits.previewMaximumFrames)
        ) { error in
            XCTAssertEqual(error as? MovieFrameLimitError, .tooManyFrames(limit: 3_600))
        }
    }

    func testFullExportAllowsMillionFramesAndRejectsOneMore() throws {
        let fullLimit = MovieRenderLimits.maximumFrames(isPreview: false)
        let allowed = [clip(inFrame: 0, outFrame: 999_999)]
        XCTAssertEqual(try MovieRenderLimits.totalFrames(of: allowed, limit: fullLimit), 1_000_000)

        let rejected = [clip(inFrame: 0, outFrame: 1_000_000)]
        XCTAssertThrowsError(try MovieRenderLimits.totalFrames(of: rejected, limit: fullLimit)) { error in
            XCTAssertEqual(error as? MovieFrameLimitError, .tooManyFrames(limit: 1_000_000))
        }
    }

    func testRejectsInvalidClipRangeAndOverflow() {
        XCTAssertThrowsError(
            try MovieRenderLimits.totalFrames(
                of: [clip(inFrame: 10, outFrame: 5)],
                limit: MovieRenderLimits.previewMaximumFrames
            )
        ) { error in
            XCTAssertEqual(error as? MovieFrameLimitError, .invalidClipRange)
        }
        XCTAssertThrowsError(
            try MovieRenderLimits.totalFrames(
                of: [clip(inFrame: Int.min, outFrame: Int.max)],
                limit: MovieRenderLimits.previewMaximumFrames
            )
        ) { error in
            XCTAssertEqual(error as? MovieFrameLimitError, .invalidClipRange)
        }
    }
}
