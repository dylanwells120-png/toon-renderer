import Foundation
import ToonCore

/// Renders an episode's movie timeline and writes the finished movie. The app
/// and the headless MCP server both export through this.
public enum MovieJob {
    public enum Stage: Sendable {
        case rendering(shot: String)
        case encoding
    }

    /// Checks the cut before any work starts and returns its frame count.
    public static func frameCount(
        project: EpisodeProject, timeline: MovieTimeline, isPreview: Bool = false
    ) throws -> Int {
        guard !timeline.clips.isEmpty else {
            throw EpisodeProjectError.invalidProject("the movie timeline has no clips")
        }
        guard timeline.frameRate.isFinite, (1...120).contains(timeline.frameRate) else {
            throw EpisodeProjectError.invalidProject("the movie frame rate must be 1 to 120")
        }
        for clip in timeline.clips {
            guard let shot = project.shots.first(where: { $0.id == clip.shotID }),
                  clip.inFrame >= shot.sceneDocument.startFrame,
                  clip.outFrame <= shot.sceneDocument.endFrame,
                  clip.frameCount != nil else {
                throw EpisodeProjectError.invalidProject(
                    "a movie clip uses a missing shot or frames outside its shot")
            }
        }
        let limit = MovieRenderLimits.maximumFrames(isPreview: isPreview)
        do {
            return try MovieRenderLimits.totalFrames(of: timeline.clips, limit: limit)
        } catch {
            throw EpisodeProjectError.invalidProject("the movie is longer than \(limit) frames")
        }
    }

    /// `workDirectory` holds the rendered frames. The caller removes it.
    public static func run(
        project: EpisodeProject,
        projectURL: URL,
        timeline: MovieTimeline,
        workDirectory: URL,
        to outputURL: URL,
        overwrite: Bool,
        maximumDimension: Int? = nil,
        animationEnabled: Bool = true,
        isCancelled: @escaping @Sendable () -> Bool,
        progress: @escaping @Sendable (Stage, Int, Int) -> Void
    ) async throws {
        // Find missing audio before spending time on the frames.
        let audio = try timeline.audioClips.map { clip -> MovieAudioSource in
            let url = clip.path.hasPrefix("/")
                ? URL(fileURLWithPath: clip.path)
                : projectURL.deletingLastPathComponent().appendingPathComponent(clip.path)
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw EpisodeProjectError.assetNotFound(url.standardizedFileURL.path)
            }
            return MovieAudioSource(
                url: url.standardizedFileURL,
                timelineStartFrame: clip.timelineStartFrame,
                sourceStartSeconds: clip.sourceStartSeconds,
                sourceEndSeconds: clip.sourceEndSeconds,
                volume: clip.volume
            )
        }
        let rendered = try MovieFrameRenderer.render(
            project: project,
            projectURL: projectURL,
            timeline: timeline,
            outputDirectory: workDirectory,
            maximumDimension: maximumDimension,
            animationEnabled: animationEnabled,
            isCancelled: isCancelled,
            progress: { progress(.rendering(shot: $2), $0, $1) }
        )
        try await MovieExporter.export(
            frames: rendered.urls,
            frameRate: timeline.frameRate,
            width: rendered.width,
            height: rendered.height,
            audio: audio,
            to: outputURL,
            overwrite: overwrite,
            isCancelled: isCancelled,
            progress: { progress(.encoding, $0, $1) }
        )
    }
}
