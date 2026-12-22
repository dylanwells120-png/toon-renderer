import Foundation
import ToonCore

public struct MovieRenderedFrames: Sendable {
    public var urls: [URL]
    public var width: Int
    public var height: Int
    public var totalFrames: Int
}

public enum MovieFrameRenderer {
    /// Renders the movie timeline. A non-nil `maximumDimension` marks a
    /// preview, so preview size (960 px) and frame (3,600) limits apply.
    public static func render(
        project: EpisodeProject,
        projectURL: URL,
        timeline: MovieTimeline,
        outputDirectory: URL,
        maximumDimension: Int? = nil,
        animationEnabled: Bool,
        isCancelled: @Sendable () -> Bool,
        progress: @Sendable (Int, Int, String) -> Void
    ) throws -> MovieRenderedFrames {
        guard maximumDimension.map({ $0 >= 2 }) ?? true else {
            throw EpisodeProjectError.invalidProject("movie preview dimension must be at least 2 pixels")
        }
        guard !timeline.clips.isEmpty else {
            throw EpisodeProjectError.invalidProject("movie timeline contains no clips")
        }
        let shotsByID = Dictionary(uniqueKeysWithValues: project.shots.map { ($0.id, $0) })
        for clip in timeline.clips {
            guard clip.frameCount != nil, shotsByID[clip.shotID] != nil else {
                throw EpisodeProjectError.invalidProject("movie timeline contains an invalid shot clip")
            }
        }
        let isPreview = maximumDimension != nil
        let totalFrames: Int
        do {
            totalFrames = try MovieRenderLimits.totalFrames(
                of: timeline.clips,
                limit: MovieRenderLimits.maximumFrames(isPreview: isPreview)
            )
        } catch MovieFrameLimitError.tooManyFrames(_) {
            if isPreview {
                throw EpisodeProjectError.invalidProject("movie preview is limited to 3,600 frames")
            }
            throw EpisodeProjectError.invalidProject("movie timeline is limited to 1,000,000 frames")
        } catch {
            throw EpisodeProjectError.invalidProject("movie timeline contains an invalid shot clip")
        }
        guard totalFrames > 0 else {
            throw EpisodeProjectError.invalidProject("movie timeline contains no frames")
        }
        try FileManager.default.createDirectory(
            at: outputDirectory,
            withIntermediateDirectories: true
        )

        var renderedFrames: [URL] = []
        renderedFrames.reserveCapacity(totalFrames)
        var outputWidth: Int?
        var outputHeight: Int?
        var completedFrames = 0

        for (clipIndex, clip) in timeline.clips.enumerated() {
            guard !isCancelled() else { throw MovieFrameRenderError.cancelled }
            guard let shot = shotsByID[clip.shotID] else {
                throw EpisodeProjectError.invalidProject("movie timeline references a missing shot")
            }
            let document = shot.sceneDocument
            let baseScene = try document.loadBaseScene(relativeTo: projectURL)
            let sceneTimeline = Timeline(
                fps: document.fps,
                startFrame: document.startFrame,
                endFrame: document.endFrame,
                currentFrame: clip.inFrame,
                stepSize: document.stepSize,
                stepOffset: document.stepOffset
            )
            let firstEvaluated = document.evaluated(atFrame: sceneTimeline.steppedCurrentFrame)
            if outputWidth == nil || outputHeight == nil {
                let size = MovieRenderLimits.outputSize(
                    width: firstEvaluated.width,
                    height: firstEvaluated.height,
                    maximumDimension: maximumDimension
                )
                outputWidth = size.width
                outputHeight = size.height
            }
            let firstScene = firstEvaluated.makeScene(base: baseScene)
            let exporter = try FrameSequenceExporter(
                scene: firstScene,
                settings: firstEvaluated.renderSettings(atFrame: sceneTimeline.steppedCurrentFrame)
            )
            let animator = StopMotionAnimator(
                enabled: animationEnabled && document.animationEnabled
            )
            let clipDirectory = outputDirectory.appendingPathComponent(
                String(format: "clip_%04ld", clipIndex + 1),
                isDirectory: true
            )
            try FileManager.default.createDirectory(
                at: clipDirectory,
                withIntermediateDirectories: true
            )

            var frame = clip.inFrame
            while true {
                guard !isCancelled() else { throw MovieFrameRenderError.cancelled }
                let poseFrame = sceneTimeline.steppedFrame(forFrame: frame)
                let evaluated = document.evaluated(atFrame: poseFrame)
                var scene = evaluated.makeScene(base: baseScene)
                if animationEnabled && evaluated.animationEnabled {
                    scene = animator.animatedScene(
                        scene,
                        time: sceneTimeline.steppedTime(forFrame: frame)
                    )
                }
                let outputURL = clipDirectory.appendingPathComponent(
                    String(format: "frame_%06ld.png", completedFrames)
                )
                _ = try autoreleasepool {
                    try exporter.writePNG(
                        scene: scene,
                        camera: evaluated.shotCamera(sceneCenter: baseScene.bounds.center),
                        width: outputWidth ?? evaluated.width,
                        height: outputHeight ?? evaluated.height,
                        to: outputURL,
                        settings: evaluated.renderSettings(atFrame: poseFrame),
                        updateMeshes: !evaluated.sceneCharacters.isEmpty
                            || evaluated.objects.contains {
                                !($0.rigging?.poseKeyframes ?? []).isEmpty
                            }
                    )
                }
                renderedFrames.append(outputURL)
                completedFrames += 1
                progress(completedFrames, totalFrames, shot.name)

                if frame == clip.outFrame { break }
                frame += 1
            }
        }

        guard let outputWidth, let outputHeight else {
            throw EpisodeProjectError.invalidProject("movie timeline contains no renderable shots")
        }
        return MovieRenderedFrames(
            urls: renderedFrames,
            width: outputWidth,
            height: outputHeight,
            totalFrames: totalFrames
        )
    }

}

private enum MovieFrameRenderError: Error, LocalizedError {
    case cancelled

    var errorDescription: String? {
        "Movie rendering was cancelled."
    }
}
