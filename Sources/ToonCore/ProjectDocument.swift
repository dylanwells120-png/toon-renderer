import Foundation

/// Errors raised while reading or writing an episode project.
public enum EpisodeProjectError: Error, Equatable, LocalizedError, CustomStringConvertible {
    case unsupportedVersion(Int)
    case invalidProject(String)
    case readFailed(String)
    case writeFailed(String)
    case assetNotFound(String)
    case assetCopyFailed(String)

    public var errorDescription: String? {
        description
    }

    public var description: String {
        switch self {
        case .unsupportedVersion(let version):
            return "project file version \(version) is newer than this app supports (\(EpisodeProject.currentVersion))"
        case .invalidProject(let reason):
            return "invalid project file: \(reason)"
        case .readFailed(let reason):
            return "could not read project file: \(reason)"
        case .writeFailed(let reason):
            return "could not write project file: \(reason)"
        case .assetNotFound(let path):
            return "project asset could not be found: \(path)"
        case .assetCopyFailed(let reason):
            return "could not package project asset: \(reason)"
        }
    }
}

/// One ordered shot in an episode. Scene state is stored in the project;
/// geometry remains in the GLB files referenced by its scene document.
public struct EpisodeShot: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var sceneDocument: SceneDocument

    public init(id: UUID = UUID(), name: String, sceneDocument: SceneDocument) {
        self.id = id
        self.name = name
        self.sceneDocument = sceneDocument
    }
}

public struct MovieClip: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var shotID: UUID
    public var inFrame: Int
    public var outFrame: Int

    public init(
        id: UUID = UUID(),
        shotID: UUID,
        inFrame: Int,
        outFrame: Int
    ) {
        self.id = id
        self.shotID = shotID
        self.inFrame = inFrame
        self.outFrame = outFrame
    }

    public var frameCount: Int? {
        let difference = outFrame.subtractingReportingOverflow(inFrame)
        guard !difference.overflow, difference.partialValue >= 0 else { return nil }
        let count = difference.partialValue.addingReportingOverflow(1)
        return count.overflow ? nil : count.partialValue
    }
}

public struct MovieAudioClip: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var path: String
    public var timelineStartFrame: Int
    public var sourceStartSeconds: Double
    public var sourceEndSeconds: Double?
    public var volume: Float

    public init(
        id: UUID = UUID(),
        path: String,
        timelineStartFrame: Int = 0,
        sourceStartSeconds: Double = 0,
        sourceEndSeconds: Double? = nil,
        volume: Float = 1
    ) {
        self.id = id
        self.path = path
        self.timelineStartFrame = timelineStartFrame
        self.sourceStartSeconds = sourceStartSeconds
        self.sourceEndSeconds = sourceEndSeconds
        self.volume = volume
    }
}

public struct MovieTimeline: Codable, Equatable, Sendable {
    public var frameRate: Double
    public var clips: [MovieClip]
    public var audioClips: [MovieAudioClip]

    public init(
        frameRate: Double,
        clips: [MovieClip] = [],
        audioClips: [MovieAudioClip] = []
    ) {
        self.frameRate = frameRate
        self.clips = clips
        self.audioClips = audioClips
    }

    public init(project: EpisodeProject) {
        frameRate = project.shots.first?.sceneDocument.fps ?? 24
        clips = project.shots.map {
            MovieClip(
                shotID: $0.id,
                inFrame: $0.sceneDocument.startFrame,
                outFrame: $0.sceneDocument.endFrame
            )
        }
        audioClips = []
    }

    @discardableResult
    public mutating func moveClip(_ id: UUID, by offset: Int) -> Bool {
        guard let sourceIndex = clips.firstIndex(where: { $0.id == id }) else { return false }
        let destinationIndex = sourceIndex + offset
        guard clips.indices.contains(destinationIndex) else { return false }
        let clip = clips.remove(at: sourceIndex)
        clips.insert(clip, at: destinationIndex)
        return true
    }

    @discardableResult
    public mutating func removeClip(_ id: UUID) -> Bool {
        guard let index = clips.firstIndex(where: { $0.id == id }) else { return false }
        clips.remove(at: index)
        return true
    }

    public mutating func addClip(for shot: EpisodeShot) {
        clips.append(
            MovieClip(
                shotID: shot.id,
                inFrame: shot.sceneDocument.startFrame,
                outFrame: shot.sceneDocument.endFrame
            )
        )
    }

    @discardableResult
    public mutating func trimClip(_ id: UUID, inFrame: Int, outFrame: Int) -> Bool {
        guard inFrame <= outFrame,
              let index = clips.firstIndex(where: { $0.id == id }) else {
            return false
        }
        clips[index].inFrame = inFrame
        clips[index].outFrame = outFrame
        return true
    }
}

/// Versioned JSON document for one episode, saved with the `.toonproj` extension.
///
/// Shot order is the order of `shots`. Each shot contains its complete editable
/// scene state; geometry files remain external and are resolved relative to the
/// project file when paths are relative.
public struct EpisodeProject: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public var version: Int
    public var name: String
    public var shots: [EpisodeShot]
    public var movieTimeline: MovieTimeline?

    public init(
        version: Int = EpisodeProject.currentVersion,
        name: String,
        shots: [EpisodeShot] = [],
        movieTimeline: MovieTimeline? = nil
    ) {
        self.version = version
        self.name = name
        self.shots = shots
        self.movieTimeline = movieTimeline
    }

    @discardableResult
    public mutating func addShot(name: String, sceneDocument: SceneDocument) -> EpisodeShot {
        let shot = EpisodeShot(name: name, sceneDocument: sceneDocument)
        shots.append(shot)
        return shot
    }

    @discardableResult
    public mutating func renameShot(_ id: UUID, to name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = shots.firstIndex(where: { $0.id == id }) else {
            return false
        }
        shots[index].name = trimmed
        return true
    }

    @discardableResult
    public mutating func duplicateShot(_ id: UUID, named name: String? = nil) -> EpisodeShot? {
        guard let source = shots.first(where: { $0.id == id }) else { return nil }
        let copy = EpisodeShot(
            name: name ?? "\(source.name) Copy",
            sceneDocument: source.sceneDocument
        )
        guard !copy.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        shots.append(copy)
        return copy
    }

    @discardableResult
    public mutating func removeShot(_ id: UUID) -> Bool {
        guard let index = shots.firstIndex(where: { $0.id == id }) else { return false }
        shots.remove(at: index)
        // Drop movie timeline clips that point at the removed shot.
        movieTimeline?.clips.removeAll { $0.shotID == id }
        return true
    }

    /// Loads the geometry for a shot, resolving relative GLB paths from the
    /// project file's directory.
    public func loadBaseScene(forShot id: UUID, relativeTo projectURL: URL) throws -> Scene {
        guard let shot = shots.first(where: { $0.id == id }) else {
            throw EpisodeProjectError.invalidProject("shot \(id) does not exist")
        }
        return try shot.sceneDocument.loadBaseScene(relativeTo: projectURL)
    }

    public func save(to url: URL) throws {
        try validate()
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            let data = try encoder.encode(self)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: url, options: .atomic)
        } catch {
            throw EpisodeProjectError.writeFailed(error.localizedDescription)
        }
    }

    /// Copies every shot's source GLB files next to the project and rewrites
    /// their paths, returning the packaged project. Existing source files are
    /// never modified.
    public func savePackaged(
        to url: URL,
        resolvingAssetsRelativeTo sourceURL: URL? = nil
    ) throws -> EpisodeProject {
        var packaged = self
        let projectFolder = url.deletingLastPathComponent()

        for shotIndex in packaged.shots.indices {
            let shotID = packaged.shots[shotIndex].id
            var scene = packaged.shots[shotIndex].sceneDocument
            let assetFolder = "Assets/\(shotID.uuidString)"

            let sourceGLB = scene.resolveGLBURL(relativeTo: sourceURL)
            let packagedGLBPath = "\(assetFolder)/scene.glb"
            try packageResource(
                sourceGLB,
                at: packagedGLBPath,
                projectFolder: projectFolder
            )
            scene.glbPath = packagedGLBPath

            if var assets = scene.assets {
                for assetIndex in assets.indices {
                    let sourceAsset = scene.resolveResourceURL(assets[assetIndex].glbPath, relativeTo: sourceURL)
                    let packagedAssetPath = "\(assetFolder)/asset-\(assetIndex).glb"
                    try packageResource(
                        sourceAsset,
                        at: packagedAssetPath,
                        projectFolder: projectFolder
                    )
                    assets[assetIndex].glbPath = packagedAssetPath
                }
                scene.assets = assets
            }

            packaged.shots[shotIndex].sceneDocument = scene
        }

        if var timeline = packaged.movieTimeline {
            for audioIndex in timeline.audioClips.indices {
                let clip = timeline.audioClips[audioIndex]
                let sourceURL = resourceURL(clip.path, relativeTo: sourceURL, projectFolder: projectFolder)
                let fileExtension = sourceURL.pathExtension.isEmpty ? "audio" : sourceURL.pathExtension
                let relativePath = "Assets/movie-audio/\(clip.id.uuidString).\(fileExtension)"
                try packageResource(sourceURL, at: relativePath, projectFolder: projectFolder)
                timeline.audioClips[audioIndex].path = relativePath
            }
            packaged.movieTimeline = timeline
        }

        try packaged.save(to: url)
        return packaged
    }

    public static func load(from url: URL) throws -> EpisodeProject {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw EpisodeProjectError.readFailed(error.localizedDescription)
        }
        return try decode(data)
    }

    public static func decode(_ data: Data) throws -> EpisodeProject {
        let project: EpisodeProject
        do {
            project = try JSONDecoder().decode(EpisodeProject.self, from: data)
        } catch {
            throw EpisodeProjectError.invalidProject(String(describing: error))
        }
        try project.validate()
        return project
    }

    private func validate() throws {
        guard version >= 1 else {
            throw EpisodeProjectError.invalidProject("version must be at least 1")
        }
        guard version <= EpisodeProject.currentVersion else {
            throw EpisodeProjectError.unsupportedVersion(version)
        }
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw EpisodeProjectError.invalidProject("project name must not be empty")
        }
        guard Set(shots.map(\.id)).count == shots.count else {
            throw EpisodeProjectError.invalidProject("shot IDs must be unique")
        }
        for shot in shots {
            guard !shot.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw EpisodeProjectError.invalidProject("shot names must not be empty")
            }
            do {
                let data = try JSONEncoder().encode(shot.sceneDocument)
                _ = try SceneDocument.decode(data)
            } catch {
                throw EpisodeProjectError.invalidProject(
                    "shot '\(shot.name)' has an invalid scene document: \(error.localizedDescription)"
                )
            }
        }
        if let movieTimeline {
            guard movieTimeline.frameRate.isFinite,
                  (1...120).contains(movieTimeline.frameRate) else {
                throw EpisodeProjectError.invalidProject("movie frame rate must be between 1 and 120")
            }
            guard Set(movieTimeline.clips.map(\.id)).count == movieTimeline.clips.count else {
                throw EpisodeProjectError.invalidProject("movie clip IDs must be unique")
            }
            for clip in movieTimeline.clips {
                guard let shot = shots.first(where: { $0.id == clip.shotID }) else {
                    throw EpisodeProjectError.invalidProject("movie clip references a missing shot")
                }
                guard clip.inFrame >= shot.sceneDocument.startFrame,
                      clip.outFrame <= shot.sceneDocument.endFrame,
                      clip.inFrame <= clip.outFrame,
                      clip.frameCount != nil else {
                    throw EpisodeProjectError.invalidProject("movie clip frame range is invalid")
                }
            }
            guard Set(movieTimeline.audioClips.map(\.id)).count == movieTimeline.audioClips.count else {
                throw EpisodeProjectError.invalidProject("movie audio clip IDs must be unique")
            }
            for clip in movieTimeline.audioClips {
                guard !clip.path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      clip.timelineStartFrame >= 0,
                      clip.sourceStartSeconds.isFinite,
                      clip.sourceStartSeconds >= 0,
                      clip.sourceEndSeconds.map({ $0.isFinite && $0 > clip.sourceStartSeconds }) ?? true,
                      clip.volume.isFinite,
                      (0...1).contains(clip.volume) else {
                    throw EpisodeProjectError.invalidProject("movie audio clip settings are invalid")
                }
            }
        }
    }

    private func resourceURL(_ path: String, relativeTo sourceURL: URL?, projectFolder: URL) -> URL {
        if path.hasPrefix("/") {
            return URL(fileURLWithPath: path).standardizedFileURL
        }
        let baseURL = sourceURL?.deletingLastPathComponent() ?? projectFolder
        return baseURL.appendingPathComponent(path).standardizedFileURL
    }

    private func packageResource(
        _ sourceURL: URL,
        at relativePath: String,
        projectFolder: URL
    ) throws {
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: sourceURL.path, isDirectory: &isDirectory),
              !isDirectory.boolValue else {
            throw EpisodeProjectError.assetNotFound(sourceURL.path)
        }

        let destinationURL = projectFolder.appendingPathComponent(relativePath)
        if sourceURL.standardizedFileURL == destinationURL.standardizedFileURL {
            return
        }
        if fileManager.fileExists(atPath: destinationURL.path) {
            if fileManager.contentsEqual(atPath: sourceURL.path, andPath: destinationURL.path) {
                return
            }
            throw EpisodeProjectError.assetCopyFailed(
                "destination already exists with different content: \(destinationURL.path)"
            )
        }

        do {
            try fileManager.createDirectory(
                at: destinationURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try fileManager.copyItem(at: sourceURL, to: destinationURL)
        } catch {
            throw EpisodeProjectError.assetCopyFailed(
                "\(sourceURL.path) -> \(destinationURL.path): \(error.localizedDescription)"
            )
        }
    }
}
