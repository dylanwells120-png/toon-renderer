import Foundation
import ImageIO
import Metal
import XCTest
import ToonCore
@testable import ToonMetal

final class MovieFrameRendererTests: XCTestCase {
    private func tempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("toon-frame-renderer-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: url)
        }
        return url
    }

    private func projectForRange(endFrame: Int) -> EpisodeProject {
        let scene = SceneDocument(
            name: "Preview Scene",
            glbPath: "missing.glb",
            fps: 24,
            startFrame: 0,
            endFrame: endFrame,
            width: 1280,
            height: 720
        )
        let shot = EpisodeShot(name: "Shot", sceneDocument: scene)
        return EpisodeProject(name: "Preview", shots: [shot])
    }

    private func render(
        project: EpisodeProject,
        projectURL: URL,
        timeline: MovieTimeline,
        outputDirectory: URL,
        maximumDimension: Int?
    ) throws -> MovieRenderedFrames {
        try MovieFrameRenderer.render(
            project: project,
            projectURL: projectURL,
            timeline: timeline,
            outputDirectory: outputDirectory,
            maximumDimension: maximumDimension,
            animationEnabled: false,
            isCancelled: { false },
            progress: { _, _, _ in }
        )
    }

    func testPreviewRejectsMoreThan3600Frames() throws {
        let directory = try tempDirectory()
        let project = projectForRange(endFrame: 3_600)
        let timeline = MovieTimeline(project: project)

        XCTAssertThrowsError(
            try render(
                project: project,
                projectURL: directory.appendingPathComponent("episode.toonproj"),
                timeline: timeline,
                outputDirectory: directory.appendingPathComponent("frames"),
                maximumDimension: MovieRenderLimits.previewMaximumDimension
            )
        ) { error in
            XCTAssertEqual(
                error as? EpisodeProjectError,
                .invalidProject("movie preview is limited to 3,600 frames")
            )
        }
    }

    func testFullExportRejectsMoreThanMillionFrames() throws {
        let directory = try tempDirectory()
        let project = projectForRange(endFrame: 1_000_000)
        let timeline = MovieTimeline(project: project)

        XCTAssertThrowsError(
            try render(
                project: project,
                projectURL: directory.appendingPathComponent("episode.toonproj"),
                timeline: timeline,
                outputDirectory: directory.appendingPathComponent("frames"),
                maximumDimension: nil
            )
        ) { error in
            XCTAssertEqual(
                error as? EpisodeProjectError,
                .invalidProject("movie timeline is limited to 1,000,000 frames")
            )
        }
    }

    func testPreviewRenderCapsOutputAt960Pixels() throws {
        guard MTLCreateSystemDefaultDevice() != nil else {
            throw XCTSkip("Metal is not available")
        }
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let sample = root.appendingPathComponent("samples/toon_sample.glb")
        guard FileManager.default.fileExists(atPath: sample.path) else {
            throw XCTSkip("sample GLB is not next to the package")
        }

        let base = try GLBLoader.load(contentsOf: sample)
        var document = SceneDocument(importing: base, name: base.name, glbPath: sample.path)
        document.width = 1280
        document.height = 720
        document.startFrame = 0
        document.endFrame = 0
        let shot = EpisodeShot(name: "Preview Shot", sceneDocument: document)
        let project = EpisodeProject(name: "Preview", shots: [shot])
        let timeline = MovieTimeline(project: project)
        let directory = try tempDirectory()

        let rendered = try render(
            project: project,
            projectURL: directory.appendingPathComponent("episode.toonproj"),
            timeline: timeline,
            outputDirectory: directory.appendingPathComponent("frames"),
            maximumDimension: MovieRenderLimits.previewMaximumDimension
        )

        XCTAssertEqual(rendered.width, 960)
        XCTAssertEqual(rendered.height, 540)
        XCTAssertEqual(rendered.totalFrames, 1)
        let frameURL = try XCTUnwrap(rendered.urls.first)
        let size = try pngPixelSize(at: frameURL)
        XCTAssertEqual(size.width, 960)
        XCTAssertEqual(size.height, 540)
    }

    private func pngPixelSize(at url: URL) throws -> (width: Int, height: Int) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw MovieFrameRendererTestError.couldNotReadPNG
        }
        return (image.width, image.height)
    }
}

private enum MovieFrameRendererTestError: Error {
    case couldNotReadPNG
}
