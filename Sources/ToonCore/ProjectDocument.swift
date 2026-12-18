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

    public init(version: Int = EpisodeProject.currentVersion, name: String, shots: [EpisodeShot] = []) {
        self.version = version
        self.name = name
        self.shots = shots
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
