import XCTest
@testable import ToonCore

final class ProjectDocumentTests: XCTestCase {
    private func makeSceneDocument(path: String = "Assets/set.glb") -> SceneDocument {
        let camera = StudioCamera(name: "Main Camera")
        return SceneDocument(
            name: "Workshop",
            glbPath: path,
            cameras: [camera],
            activeCameraID: camera.id,
            fps: 24,
            startFrame: 0,
            endFrame: 47,
            width: 1280,
            height: 720
        )
    }

    private func tempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("toon-project-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: url)
        }
        return url
    }

    func testSaveAndLoadRoundTripPreservesOrderedShotSceneState() throws {
        let first = EpisodeShot(
            name: "01 - Establishing",
            sceneDocument: makeSceneDocument()
        )
        var closeupScene = makeSceneDocument(path: "Assets/closeup.glb")
        closeupScene.stepSize = 1
        closeupScene.cameras[0].name = "Close-up Camera"
        let second = EpisodeShot(
            name: "02 - Close-up",
            sceneDocument: closeupScene
        )
        let project = EpisodeProject(name: "The Attic", shots: [first, second])
        let url = try tempDirectory().appendingPathComponent("episode.toonproj")

        try project.save(to: url)
        let loaded = try EpisodeProject.load(from: url)

        XCTAssertEqual(loaded, project)
        XCTAssertEqual(loaded.shots.map(\.name), ["01 - Establishing", "02 - Close-up"])
        XCTAssertEqual(loaded.shots[1].sceneDocument.stepSize, 1)
        XCTAssertEqual(loaded.shots[1].sceneDocument.activeCamera?.name, "Close-up Camera")
    }

    func testShotCanBeDuplicatedAndRemovedWithoutChangingSource() throws {
        var project = EpisodeProject(
            name: "The Attic",
            shots: [EpisodeShot(name: "01 - Establishing", sceneDocument: makeSceneDocument())]
        )
        let originalID = project.shots[0].id

        XCTAssertTrue(project.renameShot(originalID, to: "  Establishing  "))
        XCTAssertEqual(project.shots[0].name, "Establishing")
        XCTAssertFalse(project.renameShot(originalID, to: " "))
        let original = project.shots[0]

        let copy = try XCTUnwrap(project.duplicateShot(original.id))
        XCTAssertNotEqual(copy.id, original.id)
        XCTAssertEqual(copy.name, "Establishing Copy")
        XCTAssertEqual(copy.sceneDocument, original.sceneDocument)
        XCTAssertEqual(project.shots.count, 2)

        XCTAssertTrue(project.removeShot(copy.id))
        XCTAssertFalse(project.removeShot(copy.id))
        XCTAssertEqual(project.shots, [original])
    }

    func testMovieTimelinePersistsOrderTrimsAndAudioClips() throws {
        let first = EpisodeShot(name: "Establishing", sceneDocument: makeSceneDocument())
        let second = EpisodeShot(name: "Close-up", sceneDocument: makeSceneDocument())
        var timeline = MovieTimeline(project: EpisodeProject(name: "The Attic", shots: [first, second]))
        let firstClipID = try XCTUnwrap(timeline.clips.first?.id)
        XCTAssertTrue(timeline.trimClip(firstClipID, inFrame: 4, outFrame: 20))
        XCTAssertTrue(timeline.moveClip(firstClipID, by: 1))
        timeline.addClip(for: first)
        let appendedClipID = try XCTUnwrap(timeline.clips.last?.id)
        XCTAssertTrue(timeline.removeClip(appendedClipID))
        XCTAssertFalse(timeline.removeClip(appendedClipID))
        timeline.audioClips = [
            MovieAudioClip(path: "Assets/movie-audio/theme.wav", timelineStartFrame: 12, volume: 0.6),
        ]
        let project = EpisodeProject(
            name: "The Attic",
            shots: [first, second],
            movieTimeline: timeline
        )
        let url = try tempDirectory().appendingPathComponent("episode.toonproj")

        try project.save(to: url)
        let loaded = try EpisodeProject.load(from: url)

        XCTAssertEqual(loaded.movieTimeline, timeline)
        XCTAssertEqual(loaded.movieTimeline?.clips.map(\.shotID), [second.id, first.id])
        XCTAssertEqual(loaded.movieTimeline?.clips[1].inFrame, 4)
        XCTAssertEqual(loaded.movieTimeline?.clips[1].frameCount, 17)
    }

    func testMovieTimelineRejectsOutOfRangeClipAndInvalidAudioSettings() throws {
        let shot = EpisodeShot(name: "Establishing", sceneDocument: makeSceneDocument())
        let badClip = MovieClip(shotID: shot.id, inFrame: 0, outFrame: 48)
        let invalidRangeProject = EpisodeProject(
            name: "The Attic",
            shots: [shot],
            movieTimeline: MovieTimeline(frameRate: 24, clips: [badClip])
        )
        XCTAssertThrowsError(try invalidRangeProject.save(to: tempDirectory().appendingPathComponent("bad.toonproj")))

        var timeline = MovieTimeline(project: EpisodeProject(name: "The Attic", shots: [shot]))
        timeline.audioClips = [MovieAudioClip(path: "music.wav", volume: 1.5)]
        let invalidAudioProject = EpisodeProject(
            name: "The Attic",
            shots: [shot],
            movieTimeline: timeline
        )
        XCTAssertThrowsError(try invalidAudioProject.save(to: tempDirectory().appendingPathComponent("bad-audio.toonproj")))
    }

    func testSavePackagedIncludesMovieAudioAssets() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let sample = root.appendingPathComponent("samples/toon_sample.glb")
        guard FileManager.default.fileExists(atPath: sample.path) else {
            throw XCTSkip("sample GLB is not next to the package")
        }

        let directory = try tempDirectory()
        let audioURL = directory.appendingPathComponent("theme.wav")
        try Data("audio placeholder".utf8).write(to: audioURL)
        var scene = makeSceneDocument(path: sample.path)
        scene.endFrame = 2
        let shot = EpisodeShot(name: "Opening", sceneDocument: scene)
        var movieTimeline = MovieTimeline(project: EpisodeProject(name: "The Attic", shots: [shot]))
        movieTimeline.audioClips = [MovieAudioClip(path: audioURL.path)]
        let project = EpisodeProject(
            name: "The Attic",
            shots: [shot],
            movieTimeline: movieTimeline
        )
        let projectURL = directory.appendingPathComponent("Episode/episode.toonproj")

        let packaged = try project.savePackaged(to: projectURL)

        let packagedAudioPath = try XCTUnwrap(packaged.movieTimeline?.audioClips.first?.path)
        XCTAssertEqual(packagedAudioPath, "Assets/movie-audio/\(movieTimeline.audioClips[0].id.uuidString).wav")
        let packagedAudioURL = projectURL.deletingLastPathComponent().appendingPathComponent(packagedAudioPath)
        XCTAssertEqual(try Data(contentsOf: packagedAudioURL), try Data(contentsOf: audioURL))
        XCTAssertEqual(try EpisodeProject.load(from: projectURL).movieTimeline, packaged.movieTimeline)
        let resaved = try packaged.savePackaged(to: projectURL, resolvingAssetsRelativeTo: projectURL)
        let resavedAudioPath = try XCTUnwrap(resaved.movieTimeline?.audioClips.first?.path)
        XCTAssertEqual(
            try Data(contentsOf: projectURL.deletingLastPathComponent().appendingPathComponent(resavedAudioPath)),
            try Data(contentsOf: audioURL)
        )
    }

    func testRelativeGeometryPathResolvesFromProjectDirectory() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let sample = root.appendingPathComponent("samples/toon_sample.glb")
        guard FileManager.default.fileExists(atPath: sample.path) else {
            throw XCTSkip("sample GLB is not next to the package")
        }

        let directory = try tempDirectory()
        let assets = directory.appendingPathComponent("Assets", isDirectory: true)
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        let projectURL = directory.appendingPathComponent("episode.toonproj")
        try FileManager.default.copyItem(
            at: sample,
            to: assets.appendingPathComponent("set.glb")
        )
        let shot = EpisodeShot(name: "01 - Establishing", sceneDocument: makeSceneDocument())
        let project = EpisodeProject(name: "The Attic", shots: [shot])

        let loadedScene = try project.loadBaseScene(forShot: shot.id, relativeTo: projectURL)
        XCTAssertEqual(loadedScene.name, "ToonSample")
    }

    func testSavePackagedCopiesMainAndAddedAssetGLBs() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let sample = root.appendingPathComponent("samples/toon_sample.glb")
        guard FileManager.default.fileExists(atPath: sample.path) else {
            throw XCTSkip("sample GLB is not next to the package")
        }

        let directory = try tempDirectory()
        let source = directory.appendingPathComponent("source.glb")
        try FileManager.default.copyItem(at: sample, to: source)

        var scene = makeSceneDocument(path: source.path)
        scene.assets = [
            SceneAsset(
                name: "Prop",
                glbPath: source.path,
                meshOffset: 0,
                materialOffset: 0,
                skeletonOffset: 0,
                isCharacter: false
            ),
        ]
        let shot = EpisodeShot(name: "01 - Establishing", sceneDocument: scene)
        let project = EpisodeProject(name: "The Attic", shots: [shot])
        let projectURL = directory.appendingPathComponent("Episode/episode.toonproj")

        let packaged = try project.savePackaged(to: projectURL)

        let packagedShot = try XCTUnwrap(packaged.shots.first)
        XCTAssertEqual(packagedShot.sceneDocument.glbPath, "Assets/\(shot.id.uuidString)/scene.glb")
        XCTAssertEqual(
            packagedShot.sceneDocument.assets?.first?.glbPath,
            "Assets/\(shot.id.uuidString)/asset-0.glb"
        )
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: projectURL.deletingLastPathComponent()
                .appendingPathComponent(packagedShot.sceneDocument.glbPath).path
        ))
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: projectURL.deletingLastPathComponent()
                .appendingPathComponent(try XCTUnwrap(packagedShot.sceneDocument.assets?.first?.glbPath)).path
        ))
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))

        let reopened = try EpisodeProject.load(from: projectURL)
        let loadedScene = try reopened.loadBaseScene(forShot: shot.id, relativeTo: projectURL)
        XCTAssertGreaterThan(loadedScene.meshes.count, 1)

        let resaved = try reopened.savePackaged(to: projectURL, resolvingAssetsRelativeTo: projectURL)
        let movedURL = directory.appendingPathComponent("Moved/episode.toonproj")
        let movedProject = try resaved.savePackaged(to: movedURL, resolvingAssetsRelativeTo: projectURL)
        let movedScene = try movedProject.loadBaseScene(forShot: shot.id, relativeTo: movedURL)
        XCTAssertEqual(movedScene.name, loadedScene.name)
    }

    func testDecodeRejectsUnsupportedAndInvalidProjects() throws {
        var future = EpisodeProject(name: "The Attic")
        future.version = EpisodeProject.currentVersion + 1
        XCTAssertThrowsError(try EpisodeProject.decode(JSONEncoder().encode(future))) { error in
            XCTAssertEqual(
                error as? EpisodeProjectError,
                .unsupportedVersion(EpisodeProject.currentVersion + 1)
            )
        }

        let duplicateID = UUID()
        let duplicateShots = EpisodeProject(
            name: "The Attic",
            shots: [
                EpisodeShot(id: duplicateID, name: "A", sceneDocument: makeSceneDocument()),
                EpisodeShot(id: duplicateID, name: "B", sceneDocument: makeSceneDocument()),
            ]
        )
        XCTAssertThrowsError(try EpisodeProject.decode(JSONEncoder().encode(duplicateShots))) { error in
            XCTAssertEqual(error as? EpisodeProjectError, .invalidProject("shot IDs must be unique"))
        }

        XCTAssertThrowsError(try EpisodeProject.decode(Data("not json".utf8))) { error in
            guard case .invalidProject? = error as? EpisodeProjectError else {
                return XCTFail("unexpected error: \(error)")
            }
        }
    }
}
