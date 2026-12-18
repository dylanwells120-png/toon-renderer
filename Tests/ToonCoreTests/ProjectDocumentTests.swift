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
