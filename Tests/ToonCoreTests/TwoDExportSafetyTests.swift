import XCTest
@testable import ToonCore

/// Code-review fixes: bounded export batching, atomic overwrite,
/// save-time asset rebasing, honest audio status.
final class TwoDExportSafetyTests: XCTestCase {
    private func tempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("toon-export-safety-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    // MARK: Batching bounds

    func testBatchSizeIsBoundedByMemoryAndThreads() {
        // 1920x1080 RGBA = ~7.9 MiB/frame; the 512 MiB budget allows
        // ~64 frames, 8 threads x4 = 32 wins.
        XCTAssertEqual(
            TwoDExportBatching.batchSize(threads: 8, width: 1920, height: 1080),
            32)
        // 4K frames are ~31.6 MiB; memory caps the batch at 16 even
        // with many threads.
        XCTAssertEqual(
            TwoDExportBatching.batchSize(threads: 64, width: 3840, height: 2160),
            16)
        // Tiny stage, many threads: hard ceiling 64.
        XCTAssertEqual(
            TwoDExportBatching.batchSize(threads: 64, width: 320, height: 180),
            64)
        // Degenerate inputs still make progress one frame at a time.
        XCTAssertEqual(
            TwoDExportBatching.batchSize(threads: 0, width: 0, height: 0), 4)
        // A long export's in-flight pixels stay inside the budget.
        let size = TwoDExportBatching.batchSize(
            threads: 8, width: 1920, height: 1080)
        XCTAssertLessThanOrEqual(
            size * 1920 * 1080 * 4,
            TwoDExportBatching.defaultMemoryBudgetBytes)
    }

    func testBatchRangesCoverExactlyOnce() {
        XCTAssertEqual(TwoDExportBatching.ranges(count: 0, batchSize: 8), [])
        let ranges = TwoDExportBatching.ranges(count: 5000, batchSize: 32)
        XCTAssertEqual(ranges.first, 0..<32)
        XCTAssertEqual(ranges.last?.upperBound, 5000)
        XCTAssertTrue(ranges.allSatisfy { $0.count <= 32 })
        XCTAssertEqual(ranges.flatMap { Array($0) }, Array(0..<5000))
    }

    // MARK: Atomic replace

    func testFailedReplaceKeepsPreviousMovie() throws {
        let directory = try tempDirectory()
        let movie = directory.appendingPathComponent("scene.mp4")
        try Data("previous movie".utf8).write(to: movie)
        // Simulates an encode that failed before producing output.
        let missingTemp = TwoDAtomicReplace.temporaryURL(for: movie)
        XCTAssertThrowsError(
            try TwoDAtomicReplace.replace(
                temporary: missingTemp, destination: movie))
        XCTAssertEqual(
            try String(contentsOf: movie, encoding: .utf8), "previous movie")
    }

    func testSuccessfulReplaceSwapsAndTempLivesBesideDestination() throws {
        let directory = try tempDirectory()
        let movie = directory.appendingPathComponent("scene.mp4")
        try Data("old".utf8).write(to: movie)
        let temp = TwoDAtomicReplace.temporaryURL(for: movie)
        XCTAssertEqual(
            temp.deletingLastPathComponent().path, directory.path)
        XCTAssertEqual(temp.pathExtension, "mp4")
        try Data("new".utf8).write(to: temp)
        try TwoDAtomicReplace.replace(temporary: temp, destination: movie)
        XCTAssertEqual(try String(contentsOf: movie, encoding: .utf8), "new")
        XCTAssertFalse(FileManager.default.fileExists(atPath: temp.path))
        // Replace also works when there is no previous file.
        let fresh = directory.appendingPathComponent("fresh.mp4")
        let freshTemp = TwoDAtomicReplace.temporaryURL(for: fresh)
        try Data("first".utf8).write(to: freshTemp)
        try TwoDAtomicReplace.replace(temporary: freshTemp, destination: fresh)
        XCTAssertEqual(try String(contentsOf: fresh, encoding: .utf8), "first")
    }

    // MARK: Asset rebasing

    private func documentWithImage(_ path: String) -> TwoDAnimationDocument {
        var document = TwoDAnimationDocument.celAnimationTemplate()
        document.layers[1].cels = [TwoDCel(
            frame: document.startFrame,
            images: [TwoDRasterImage(filePath: path)])]
        return document
    }

    func testSaveCopiesAbsoluteImportBesideDocument() throws {
        let root = try tempDirectory()
        let elsewhere = root.appendingPathComponent("Downloads")
        try FileManager.default.createDirectory(
            at: elsewhere, withIntermediateDirectories: true)
        let cel = elsewhere.appendingPathComponent("cel_001.png")
        try Data("png".utf8).write(to: cel)

        // Imported before first save: absolute path stored.
        var document = documentWithImage(cel.path)
        let scene = root.appendingPathComponent("Scenes/scene.toon2d")
        let report = try document.saveRebasingAssets(to: scene)

        XCTAssertEqual(report.copiedFiles.count, 1)
        let stored = document.layers[1].cels[0].images[0].filePath
        XCTAssertEqual(stored, "scene-assets/cel_001.png")
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: root.appendingPathComponent(
                "Scenes/scene-assets/cel_001.png").path))
        // On-disk document carries the portable path too.
        let loaded = try TwoDAnimationDocument.load(from: scene)
        XCTAssertEqual(loaded.layers[1].cels[0].images[0].filePath, stored)
        // Repeat save does not recopy or rename.
        let again = try document.saveRebasingAssets(
            to: scene, previousDocumentURL: scene)
        XCTAssertTrue(again.copiedFiles.isEmpty)
        XCTAssertEqual(document.layers[1].cels[0].images[0].filePath, stored)
    }

    func testSaveAsRebasesRelativePathsFromOldFolder() throws {
        let root = try tempDirectory()
        let oldFolder = root.appendingPathComponent("Studio/Scenes")
        let assets = root.appendingPathComponent("Studio/Assets")
        try FileManager.default.createDirectory(
            at: oldFolder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: assets, withIntermediateDirectories: true)
        try Data("png".utf8).write(
            to: assets.appendingPathComponent("cel.png"))

        var document = documentWithImage("../Assets/cel.png")
        let oldScene = oldFolder.appendingPathComponent("scene.toon2d")
        // Saving inside the workspace keeps the portable ../Assets path.
        _ = try document.saveRebasingAssets(
            to: oldScene, previousDocumentURL: oldScene)
        XCTAssertEqual(
            document.layers[1].cels[0].images[0].filePath, "../Assets/cel.png")
        // Save-as outside the workspace copies the asset along.
        let moved = root.appendingPathComponent("Desktop/scene.toon2d")
        let report = try document.saveRebasingAssets(
            to: moved, previousDocumentURL: oldScene)
        XCTAssertEqual(report.copiedFiles.count, 1)
        XCTAssertEqual(
            document.layers[1].cels[0].images[0].filePath,
            "scene-assets/cel.png")
    }

    func testPlainSaveNeverWritesAbsolutePaths() throws {
        let root = try tempDirectory()
        let cel = root.appendingPathComponent("cel.png")
        try Data("png".utf8).write(to: cel)
        let document = documentWithImage(cel.path)
        let scene = root.appendingPathComponent("scene.toon2d")
        try document.save(to: scene)
        let loaded = try TwoDAnimationDocument.load(from: scene)
        XCTAssertFalse(
            loaded.layers[1].cels[0].images[0].filePath.hasPrefix("/"))
    }

    func testMissingAssetDoesNotBlockSave() throws {
        let root = try tempDirectory()
        var document = documentWithImage("/nonexistent/cel.png")
        let scene = root.appendingPathComponent("scene.toon2d")
        let report = try document.saveRebasingAssets(to: scene)
        XCTAssertEqual(report.missingFiles, ["/nonexistent/cel.png"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: scene.path))
    }

    func testNameCollisionsGetSuffixesAndSameFileCopiesOnce() throws {
        let root = try tempDirectory()
        for folder in ["a", "b"] {
            let dir = root.appendingPathComponent(folder)
            try FileManager.default.createDirectory(
                at: dir, withIntermediateDirectories: true)
            try Data(folder.utf8).write(
                to: dir.appendingPathComponent("cel.png"))
        }
        var document = TwoDAnimationDocument.celAnimationTemplate()
        document.layers[1].cels = [TwoDCel(
            frame: document.startFrame,
            images: [
                TwoDRasterImage(
                    filePath: root.appendingPathComponent("a/cel.png").path),
                TwoDRasterImage(
                    filePath: root.appendingPathComponent("b/cel.png").path),
                TwoDRasterImage(
                    filePath: root.appendingPathComponent("a/cel.png").path),
            ])]
        let scene = root.appendingPathComponent("Scenes/scene.toon2d")
        let report = try document.saveRebasingAssets(to: scene)
        XCTAssertEqual(report.copiedFiles.count, 2)
        XCTAssertEqual(
            document.layers[1].cels[0].images.map(\.filePath),
            ["scene-assets/cel.png", "scene-assets/cel-2.png",
             "scene-assets/cel.png"])
    }

    // MARK: Audio status

    func testAudioStatusReportsRealSoundtrack() throws {
        let root = try tempDirectory()
        var document = TwoDAnimationDocument.celAnimationTemplate()

        var status = TwoDMovieAudioStatus.resolve(
            document: document, documentDirectory: root)
        XCTAssertFalse(status.hasAudio)
        XCTAssertTrue(status.message.contains("silent"))

        document.audioFilePath = "missing.wav"
        status = TwoDMovieAudioStatus.resolve(
            document: document, documentDirectory: root)
        XCTAssertFalse(status.hasAudio)
        XCTAssertTrue(status.message.contains("not found"))

        try Data("wav".utf8).write(
            to: root.appendingPathComponent("mix.wav"))
        document.audioFilePath = "mix.wav"
        status = TwoDMovieAudioStatus.resolve(
            document: document, documentDirectory: root)
        XCTAssertTrue(status.hasAudio)
        XCTAssertEqual(status.fileName, "mix.wav")
        XCTAssertTrue(status.message.contains("mix.wav"))
    }
}
