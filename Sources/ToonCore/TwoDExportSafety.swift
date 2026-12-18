import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

// MARK: - Export safety (code-review fixes)
//
// Four reliability fixes that share small, testable core logic:
// 1. Movie export renders in bounded batches, so a long export never
//    retains every frame in memory (1920x1080 RGBA is ~7.9 MiB/frame;
//    a few thousand frames would exceed 16 GB).
// 2. Exports write to a temporary file beside the destination and
//    replace it only after success, so a failed overwrite can never
//    destroy the previous movie.
// 3. Saving a document rebases imported asset paths: absolute or
//    non-portable references are copied into a document-adjacent
//    `<name>-assets/` folder and rewritten relative, so moving the
//    studio folder cannot break cels imported before the first save.
// 4. Movie export reports its real audio status instead of always
//    claiming the MP4 is silent.

/// Bounded batch sizing for frame rendering during export.
public enum TwoDExportBatching {
    /// Default ceiling for raw frame pixels held at once (~512 MiB).
    public static let defaultMemoryBudgetBytes = 512 * 1024 * 1024

    /// Frames rendered per batch: enough to feed every core, capped so
    /// the batch's raw pixels stay inside the memory budget. Always at
    /// least 1 and never more than 64, whatever the stage size.
    public static func batchSize(
        threads: Int,
        width: Int,
        height: Int,
        memoryBudgetBytes: Int = defaultMemoryBudgetBytes
    ) -> Int {
        let frameBytes = max(width, 1) * max(height, 1) * 4
        let byMemory = max(memoryBudgetBytes, frameBytes) / frameBytes
        let byThreads = max(threads, 1) * 4
        return max(1, min(64, byThreads, byMemory))
    }

    /// Ordered, non-overlapping ranges covering `0..<count`, each at
    /// most `batchSize` long. Empty when `count <= 0`.
    public static func ranges(count: Int, batchSize: Int) -> [Range<Int>] {
        guard count > 0 else { return [] }
        let size = max(batchSize, 1)
        var result: [Range<Int>] = []
        var start = 0
        while start < count {
            let end = min(start + size, count)
            result.append(start..<end)
            start = end
        }
        return result
    }
}

/// Write-to-temp-then-replace, so an existing destination survives any
/// failure during rendering/encoding.
public enum TwoDAtomicReplace {
    /// A unique temporary URL in the destination's own directory (same
    /// volume, so the final replace is atomic), keeping the extension
    /// so encoders that sniff it still work.
    public static func temporaryURL(for destination: URL) -> URL {
        let directory = destination.deletingLastPathComponent()
        let base = destination.deletingPathExtension().lastPathComponent
        let ext = destination.pathExtension
        let name = ".\(base).toon-tmp-\(UUID().uuidString)"
            + (ext.isEmpty ? "" : ".\(ext)")
        return directory.appendingPathComponent(name)
    }

    /// Replace `destination` with the finished `temporary` file. If the
    /// temporary file is missing or the replace fails, the previous
    /// destination is left untouched.
    public static func replace(temporary: URL, destination: URL) throws {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: temporary.path) else {
            throw TwoDAnimationDocumentError.writeFailed(
                "export did not produce \(temporary.lastPathComponent); "
                    + "the previous file at \(destination.path) was kept")
        }
        try fileManager.createDirectory(
            at: destination.deletingLastPathComponent(),
            withIntermediateDirectories: true)
        // rename(2) within one directory atomically replaces the
        // destination (and behaves identically on macOS and Linux,
        // unlike replaceItemAt).
        guard rename(temporary.path, destination.path) == 0 else {
            throw TwoDAnimationDocumentError.writeFailed(
                "could not replace \(destination.path) "
                    + "(errno \(errno)); the previous file was kept")
        }
    }

    /// Remove a temporary export file if it still exists (failure path).
    public static func discard(_ temporary: URL) {
        try? FileManager.default.removeItem(at: temporary)
    }
}

/// The real audio outcome of a movie export, for UI/MCP reporting.
public struct TwoDMovieAudioStatus: Equatable, Sendable {
    public var hasAudio: Bool
    /// Soundtrack file name when audio was muxed in.
    public var fileName: String?
    /// Human/automation-readable summary.
    public var message: String

    public init(hasAudio: Bool, fileName: String?, message: String) {
        self.hasAudio = hasAudio
        self.fileName = fileName
        self.message = message
    }

    /// Resolve the document's soundtrack the same way the exporter
    /// does: absolute as-is, relative against the document folder, and
    /// only when the file actually exists.
    public static func resolve(
        document: TwoDAnimationDocument, documentDirectory: URL?
    ) -> TwoDMovieAudioStatus {
        guard let path = document.audioFilePath, !path.isEmpty else {
            return TwoDMovieAudioStatus(
                hasAudio: false, fileName: nil,
                message: "none (silent MP4; add sound in an editor)")
        }
        let url = path.hasPrefix("/")
            ? URL(fileURLWithPath: path)
            : documentDirectory?.appendingPathComponent(path)
        guard let url, FileManager.default.fileExists(atPath: url.path) else {
            return TwoDMovieAudioStatus(
                hasAudio: false, fileName: nil,
                message: "none (soundtrack \(path) was not found; MP4 is silent)")
        }
        return TwoDMovieAudioStatus(
            hasAudio: true, fileName: url.lastPathComponent,
            message: "soundtrack mixed in (\(url.lastPathComponent))")
    }
}

/// What a save-time asset rebase did, for reporting/tests.
public struct TwoDAssetRebaseReport: Equatable, Sendable {
    /// Asset files copied into the document-adjacent assets folder.
    public var copiedFiles: [String] = []
    /// Stored paths rewritten to a portable relative form.
    public var rewrittenPaths: Int = 0
    /// Referenced files that could not be found (left as stored).
    public var missingFiles: [String] = []

    public init() {}
}

extension TwoDAnimationDocument {
    /// Folder (beside the .toon2d) that rebased assets are copied into.
    public static func assetsFolderName(forDocumentURL url: URL) -> String {
        url.deletingPathExtension().lastPathComponent + "-assets"
    }

    /// Return a copy whose asset references (raster cel images and the
    /// soundtrack) are portable relative to a document saved at
    /// `destinationURL`, copying files into `<name>-assets/` beside it
    /// when they live anywhere else.
    ///
    /// - Paths already relative and resolving inside the destination
    ///   folder (or the sibling `Assets/` workspace folder) are kept.
    /// - Absolute paths inside those portable zones are relativized
    ///   without copying.
    /// - Everything else that exists is copied in (name collisions get
    ///   a numeric suffix; the same source file is copied once).
    /// - Missing files are left as stored and reported, never fatal:
    ///   a save must not fail because one cel image was moved.
    ///
    /// `previousDocumentURL` is where the document lived before this
    /// save (nil for a first save), used to resolve existing relative
    /// paths. When nil, relative paths are assumed to already be
    /// relative to the destination folder.
    public func rebasingAssets(
        forSaveTo destinationURL: URL,
        previousDocumentURL: URL? = nil
    ) throws -> (document: TwoDAnimationDocument, report: TwoDAssetRebaseReport) {
        let fileManager = FileManager.default
        let destinationDirectory = destinationURL
            .deletingLastPathComponent().standardizedFileURL
        let previousDirectory = previousDocumentURL?
            .deletingLastPathComponent().standardizedFileURL
        let assetsDirectory = destinationDirectory.appendingPathComponent(
            Self.assetsFolderName(forDocumentURL: destinationURL),
            isDirectory: true)
        var report = TwoDAssetRebaseReport()
        var copiedBySource: [String: String] = [:]
        var usedNames: Set<String> = []

        func portableRelativePath(for resolved: URL) -> String? {
            let target = resolved.standardizedFileURL.path
            let folder = destinationDirectory.path
            if target.hasPrefix(folder + "/") {
                return String(target.dropFirst(folder.count + 1))
            }
            // Sibling Assets/ is the studio workspace convention
            // (Scenes/ + Assets/ move together), so it stays portable.
            let workspaceRoot = destinationDirectory.deletingLastPathComponent()
            let assetsPath = workspaceRoot.appendingPathComponent("Assets").path
            if target.hasPrefix(assetsPath + "/") {
                return "../" + String(target.dropFirst(workspaceRoot.path.count + 1))
            }
            return nil
        }

        func rebase(_ stored: String) throws -> String {
            guard !stored.isEmpty else { return stored }
            let resolved: URL
            if stored.hasPrefix("/") {
                resolved = URL(fileURLWithPath: stored).standardizedFileURL
            } else if let previousDirectory {
                resolved = previousDirectory
                    .appendingPathComponent(stored).standardizedFileURL
            } else {
                // No previous home: a relative path is already
                // destination-relative (the common in-folder case).
                return stored
            }
            if let relative = portableRelativePath(for: resolved) {
                if relative != stored { report.rewrittenPaths += 1 }
                return relative
            }
            guard fileManager.fileExists(atPath: resolved.path) else {
                if !report.missingFiles.contains(stored) {
                    report.missingFiles.append(stored)
                }
                return stored
            }
            if let existing = copiedBySource[resolved.path] {
                if existing != stored { report.rewrittenPaths += 1 }
                return existing
            }
            try fileManager.createDirectory(
                at: assetsDirectory, withIntermediateDirectories: true)
            var name = resolved.lastPathComponent
            if usedNames.contains(name)
                || fileManager.fileExists(
                    atPath: assetsDirectory.appendingPathComponent(name).path) {
                // Reuse an identical file already in place (repeat
                // saves); otherwise pick a fresh suffixed name.
                let candidate = assetsDirectory.appendingPathComponent(name)
                let sameFile = (try? Data(contentsOf: candidate))
                    == (try? Data(contentsOf: resolved))
                if !sameFile {
                    let base = resolved.deletingPathExtension().lastPathComponent
                    let ext = resolved.pathExtension
                    var suffix = 2
                    repeat {
                        name = "\(base)-\(suffix)" + (ext.isEmpty ? "" : ".\(ext)")
                        suffix += 1
                    } while usedNames.contains(name)
                        || fileManager.fileExists(
                            atPath: assetsDirectory
                                .appendingPathComponent(name).path)
                }
            }
            usedNames.insert(name)
            let destination = assetsDirectory.appendingPathComponent(name)
            if !fileManager.fileExists(atPath: destination.path) {
                try fileManager.copyItem(at: resolved, to: destination)
                report.copiedFiles.append(destination.path)
            }
            let relative = Self.assetsFolderName(forDocumentURL: destinationURL)
                + "/" + name
            copiedBySource[resolved.path] = relative
            if relative != stored { report.rewrittenPaths += 1 }
            return relative
        }

        var rebased = self
        for layerIndex in rebased.layers.indices {
            for celIndex in rebased.layers[layerIndex].cels.indices {
                for imageIndex
                    in rebased.layers[layerIndex].cels[celIndex].images.indices {
                    let stored = rebased.layers[layerIndex]
                        .cels[celIndex].images[imageIndex].filePath
                    rebased.layers[layerIndex].cels[celIndex]
                        .images[imageIndex].filePath = try rebase(stored)
                }
            }
        }
        if let audio = rebased.audioFilePath {
            rebased.audioFilePath = try rebase(audio)
        }
        return (rebased, report)
    }

    /// Save with asset rebasing and adopt the rebased document, so the
    /// in-memory paths match what landed on disk. This is the save
    /// path the app and MCP session use; plain `save(to:)` also
    /// rebases absolute paths so no caller can write a non-portable
    /// document by accident.
    @discardableResult
    public mutating func saveRebasingAssets(
        to url: URL, previousDocumentURL: URL? = nil
    ) throws -> TwoDAssetRebaseReport {
        let (rebased, report) = try rebasingAssets(
            forSaveTo: url, previousDocumentURL: previousDocumentURL)
        try rebased.writeJSON(to: url)
        self = rebased
        return report
    }

    /// JSON write shared by `save(to:)` and `saveRebasingAssets`.
    func writeJSON(to url: URL) throws {
        do {
            try validate()
            let encoder = JSONEncoder()
            encoder.outputFormatting = [
                .prettyPrinted, .sortedKeys, .withoutEscapingSlashes,
            ]
            let data = try encoder.encode(self)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch let error as TwoDAnimationDocumentError {
            throw error
        } catch {
            throw TwoDAnimationDocumentError.writeFailed(error.localizedDescription)
        }
    }
}
