import AVFoundation
import Foundation
import MCP
import ToonCore
import ToonMetal
@testable import ToonStudioMCP
import XCTest

/// The editing tools through the headless server, as an MCP client uses them.
final class EditingToolsTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ToonEditing-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    private func text(_ result: CallTool.Result) -> String {
        result.content.compactMap { item -> String? in
            if case .text(let text, _, _) = item { return text } else { return nil }
        }.joined()
    }

    @discardableResult
    private func call(
        _ executor: HeadlessStudioExecutor, _ tool: String, _ arguments: [String: Value] = [:],
        file: StaticString = #filePath, line: UInt = #line
    ) async throws -> [String: Any] {
        let result = await executor.execute(tool: tool, arguments: arguments)
        XCTAssertNotEqual(result.isError, true, "\(tool): \(text(result))", file: file, line: line)
        return (try? JSONSerialization.jsonObject(with: Data(text(result).utf8))) as? [String: Any] ?? [:]
    }

    private func fails(
        _ executor: HeadlessStudioExecutor, _ tool: String, _ arguments: [String: Value] = [:],
        file: StaticString = #filePath, line: UInt = #line
    ) async -> String {
        let result = await executor.execute(tool: tool, arguments: arguments)
        XCTAssertEqual(result.isError, true, "\(tool) should fail", file: file, line: line)
        return text(result)
    }

    private func copiedModel() throws -> URL {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = directory.appendingPathComponent("model.glb")
        try FileManager.default.copyItem(
            at: root.appendingPathComponent("samples/sakerton_state_a_set01.glb"), to: url)
        return url
    }

    func testAdvertisedToolsMatchImplementedTools() {
        let names = StudioMCPServer.tools.map(\.name)
        XCTAssertEqual(names.count, Set(names).count, "a tool is advertised twice")
        let implemented = TwoDStudioSession.toolNames
            .union(TwoDStudioSession.hostToolNames).union(SceneEditTools.toolNames)
        XCTAssertEqual(implemented.subtracting(names), [], "implemented but not advertised")
        // Generators run in the server itself, not in the session.
        let extra = Set(names.filter { $0.hasPrefix("studio_2d_") }).subtracting(implemented)
        XCTAssertEqual(extra, ["studio_2d_copilot_generate", "studio_2d_copilot_generate_image"])
        XCTAssertTrue(TwoDLookToolRunner.toolNames.isSubset(of: TwoDStudioSession.toolNames))
    }

    func testSavingASceneNeverOverwritesItsModel() async throws {
        let model = try copiedModel()
        let original = try Data(contentsOf: model)
        let executor = HeadlessStudioExecutor()
        try await call(executor, "studio_open_scene", ["path": .string(model.path)])
        _ = await fails(executor, "studio_save")
        _ = await fails(executor, "studio_save", ["path": .string(model.path)])
        XCTAssertEqual(try Data(contentsOf: model), original)

        let scene = directory.appendingPathComponent("scene.toonscene")
        try await call(executor, "studio_save", ["path": .string(scene.path)])
        XCTAssertNoThrow(try SceneDocument.load(from: scene))
        try await call(executor, "studio_save")
    }

    func testSelectingTheActiveShotKeepsItsEdits() async throws {
        let executor = HeadlessStudioExecutor()
        try await call(executor, "studio_open_scene", ["path": .string(copiedModel().path)])
        try await call(executor, "studio_create_project", [
            "path": .string(directory.appendingPathComponent("p.toonproj").path)])
        try await call(executor, "studio_edit_light", ["action": .string("add"), "name": .string("Test Rim")])
        let state = try await call(executor, "studio_get_state")
        let shot = try XCTUnwrap(state["active_shot_id"] as? String)
        try await call(executor, "studio_select_shot", ["shot_id": .string(shot)])
        let lights = try await call(executor, "studio_list_scene")["lights"] as? [[String: Any]]
        XCTAssertTrue(lights?.contains { $0["name"] as? String == "Test Rim" } ?? false)
    }

    func testDuplicatingAShotThatIsNotOpenShowsTheCopy() async throws {
        let executor = HeadlessStudioExecutor()
        try await call(executor, "studio_open_scene", ["path": .string(copiedModel().path)])
        try await call(executor, "studio_create_project", [
            "path": .string(directory.appendingPathComponent("p.toonproj").path)])
        let state = try await call(executor, "studio_get_state")
        let first = try XCTUnwrap(state["active_shot_id"] as? String)
        try await call(executor, "studio_manage_shot", ["action": .string("add"), "name": .string("Second")])
        try await call(executor, "studio_edit_light", ["action": .string("add"), "name": .string("Only In Second")])
        try await call(executor, "studio_manage_shot", ["action": .string("duplicate"), "shot_id": .string(first)])
        let scene = try await call(executor, "studio_list_scene")
        let lights = try XCTUnwrap(scene["lights"] as? [[String: Any]])
        XCTAssertFalse(lights.contains { $0["name"] as? String == "Only In Second" })
        _ = await fails(executor, "studio_undo")
    }

    func testSceneEditsCanBeUndoneAndRedone() async throws {
        let executor = HeadlessStudioExecutor()
        _ = await fails(executor, "studio_undo")
        try await call(executor, "studio_open_scene", ["path": .string(copiedModel().path)])
        let original = try await call(executor, "studio_get_scene_document")
        try await call(executor, "studio_set_timeline", ["frame": .int(1)])
        _ = await fails(executor, "studio_undo")

        try await call(executor, "studio_set_timeline", ["fps": .int(12), "end_frame": .int(5)])
        var changed = original
        changed["name"] = "Replaced"
        let json = String(decoding: try JSONSerialization.data(withJSONObject: changed), as: UTF8.self)
        try await call(executor, "studio_replace_scene_document", ["document_json": .string(json)])
        try await call(executor, "studio_undo")
        var state = try await call(executor, "studio_get_state")
        XCTAssertEqual(state["fps"] as? Double, 12)
        try await call(executor, "studio_undo")
        let restored = try await call(executor, "studio_get_scene_document")
        XCTAssertEqual(restored as NSDictionary, original as NSDictionary)
        try await call(executor, "studio_redo")
        state = try await call(executor, "studio_get_state")
        XCTAssertEqual(state["end_frame"] as? Int, 5)
    }

    func testRenderedFrameComesBackAsAPicture() async throws {
        let executor = HeadlessStudioExecutor()
        try await call(executor, "studio_open_scene", ["path": .string(copiedModel().path)])
        try await call(executor, "studio_set_render_settings", ["width": .int(320), "height": .int(180)])
        let result = await executor.execute(tool: "studio_render_frame", arguments: [
            "output_path": .string(directory.appendingPathComponent("f.png").path)])
        let content = StudioMCPServer.withImageContent(result).content
        XCTAssertTrue(content.contains {
            if case .image(let data, let mime, _, _) = $0 { return mime == "image/png" && !data.isEmpty }
            return false
        })
    }

    func testNewScenesStartInTheFilmLookAndCanLeaveIt() async throws {
        let executor = HeadlessStudioExecutor()
        try await call(executor, "studio_open_scene", ["path": .string(copiedModel().path)])
        func style() async throws -> String {
            let result = await executor.execute(tool: "studio_list_scene", arguments: [:])
            return String(describing: result.content)
        }
        var listed = try await style()
        XCTAssertTrue(listed.contains("film"), listed)
        try await call(executor, "studio_set_render_settings", ["style": .string("clay")])
        listed = try await style()
        XCTAssertFalse(listed.contains("film"), listed)
        try await call(executor, "studio_set_render_settings", ["style": .string("film")])
        listed = try await style()
        XCTAssertTrue(listed.contains("film"), listed)
    }

    func test3DShadersRefuseBrokenCodeAndRender() async throws {
        let executor = HeadlessStudioExecutor()
        try await call(executor, "studio_open_scene", ["path": .string(copiedModel().path)])
        func shaders(_ source: String) -> [String: Value] {
            ["shaders": .array([.object(["kind": .string("custom"), "source": .string(source)])])]
        }
        let message = await fails(executor, "studio_set_render_settings", shaders(
            "float4 shade(ShaderInput in, Canvas canvas) { return nope; }"))
        XCTAssertTrue(message.contains("nope"), message)
        try await call(executor, "studio_set_render_settings", shaders(
            "float4 shade(ShaderInput in, Canvas canvas) { return float4(canvas.world(in.uv), 1.0); }"))
    }

    func testEpisodeExportsAsAMovie() async throws {
        let executor = HeadlessStudioExecutor()
        let movie = directory.appendingPathComponent("episode.mov")
        _ = await fails(executor, "studio_export_movie", ["output_path": .string(movie.path)])
        try await call(executor, "studio_open_scene", ["path": .string(copiedModel().path)])
        try await call(executor, "studio_set_render_settings", ["width": .int(160), "height": .int(90)])
        try await call(executor, "studio_set_timeline", ["fps": .int(12), "start_frame": .int(0), "end_frame": .int(3)])
        try await call(executor, "studio_create_project", [
            "path": .string(directory.appendingPathComponent("p.toonproj").path)])
        _ = await fails(executor, "studio_export_movie", [
            "output_path": .string(directory.appendingPathComponent("p.toonproj").path), "overwrite": .bool(true)])
        let started = try await call(executor, "studio_export_movie", ["output_path": .string(movie.path)])
        XCTAssertEqual(started["total_frames"] as? Int, 4)
        var status: [String: Any] = [:]
        for _ in 0..<600 {
            status = try await call(executor, "studio_render_status")
            if status["state"] as? String != "running" { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertEqual(status["state"] as? String, "completed", "\(status)")
        XCTAssertEqual(status["completed_frames"] as? Int, 4)
        XCTAssertGreaterThan(try Data(contentsOf: movie).count, 0)
        let leftovers = (try? FileManager.default.contentsOfDirectory(
            atPath: directory.appendingPathComponent("out").path)) ?? []
        XCTAssertFalse(leftovers.contains { $0.hasPrefix("movie-work") })
        _ = await fails(executor, "studio_export_movie", ["output_path": .string(movie.path)])
    }

    func testSceneEditingAndMovieTimeline() async throws {
        let executor = HeadlessStudioExecutor()
        try await call(executor, "studio_open_scene", ["path": .string(copiedModel().path)])
        let scene = try await call(executor, "studio_list_scene")
        let object = try XCTUnwrap((scene["objects"] as? [[String: Any]])?.first?["id"] as? String)
        let moved = try await call(executor, "studio_edit_object", [
            "action": .string("update"), "object": .string(object),
            "position": .array([.int(1), .int(2), .int(3)])])
        XCTAssertEqual(moved["position"] as? [Double], [1, 2, 3])
        try await call(executor, "studio_set_keyframe", [
            "action": .string("set"), "target": .string(object),
            "channel": .string("position"), "frame": .int(0)])
        try await call(executor, "studio_edit_camera", [
            "action": .string("update"), "look_at": .array([.int(0), .double(0.3), .int(0)])])
        try await call(executor, "studio_edit_material", ["index": .int(0), "color": .string("#336699")])
        try await call(executor, "studio_set_render_settings", ["style": .string("toon"), "width": .int(320), "height": .int(180)])
        try await call(executor, "studio_rig", ["action": .string("create"), "object": .string(object)])
        let image = directory.appendingPathComponent("frame.png")
        try await call(executor, "studio_render_frame", ["output_path": .string(image.path)])
        XCTAssertTrue(FileManager.default.fileExists(atPath: image.path))

        _ = await fails(executor, "studio_movie_timeline", ["action": .string("get")])
        try await call(executor, "studio_create_project", [
            "path": .string(directory.appendingPathComponent("m.toonproj").path)])
        let cut = try await call(executor, "studio_movie_timeline", ["action": .string("get")])
        XCTAssertEqual((cut["clips"] as? [Any])?.count, 1)
        let topics = try await call(executor, "studio_guide")["topics"] as? [String]
        XCTAssertFalse(topics?.isEmpty ?? true)
        try await call(executor, "studio_list_library")
    }

    func testUndoAndRedo() async throws {
        let executor = HeadlessStudioExecutor()
        try await call(executor, "studio_2d_create", ["name": .string("Undo")])
        _ = await fails(executor, "studio_2d_undo")
        try await call(executor, "studio_2d_add_layer", ["name": .string("Extra"), "kind": .string("drawing")])
        try await call(executor, "studio_2d_undo")
        _ = await fails(executor, "studio_2d_update_layer", ["layer": .string("Extra"), "visible": .bool(false)])
        try await call(executor, "studio_2d_redo")
        try await call(executor, "studio_2d_update_layer", ["layer": .string("Extra"), "visible": .bool(false)])
    }

    // MARK: Media tools

    /// A PNG whose top half and bottom half are different colors.
    private func splitImage(_ name: String, top: CGColor, bottom: CGColor) throws -> URL {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(bottom)
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 32))
        context.setFillColor(top)
        context.fill(CGRect(x: 0, y: 32, width: 64, height: 32))
        let url = directory.appendingPathComponent(name)
        try TwoDLookMedia.writePNG(try XCTUnwrap(context.makeImage()), to: url)
        return url
    }

    /// RGBA at a stage pixel (y down) of a rendered frame.
    private func pixel(_ url: URL, frame: Int, x: Int, y: Int) throws -> [Int] {
        let document = try TwoDAnimationDocument.load(from: url)
        let image = try XCTUnwrap(TwoDLookMedia.renderFrame(
            document: document, frame: frame, width: document.width, height: document.height,
            documentDirectory: directory, cache: TwoDImageCache(),
            performance: TwoDPerformanceStore.settings))
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(CGContext(
            data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(
            x: -x, y: -(document.height - 1 - y), width: document.width, height: document.height))
        return bytes.map(Int.init)
    }

    func testBlendAndCleanupKeepImagesUpright() async throws {
        let executor = HeadlessStudioExecutor()
        let scene = directory.appendingPathComponent("blend.toon2d")
        let red = CGColor(red: 1, green: 0, blue: 0, alpha: 1)
        let blue = CGColor(red: 0, green: 0, blue: 1, alpha: 1)
        let image = try splitImage("a.png", top: red, bottom: blue)
        try await call(executor, "studio_2d_create", ["name": .string("Blend"), "width": .int(320), "height": .int(180)])
        try await call(executor, "studio_2d_add_layer", ["name": .string("Art"), "kind": .string("drawing")])
        for frame in [0, 8] {
            try await call(executor, "studio_2d_import_raster", [
                "layer": .string("Art"), "path": .string(image.path), "frame": .int(frame),
                "x": .int(40), "y": .int(20), "width": .int(100), "height": .int(100)])
        }
        _ = await fails(executor, "studio_2d_blend_inbetween", ["layer": .string("Art"), "frame": .int(2)])
        try await call(executor, "studio_2d_save", ["path": .string(scene.path)])
        let blend = try await call(executor, "studio_2d_blend_inbetween", ["layer": .string("Art"), "frame": .int(2)])
        XCTAssertEqual(blend["inserted_frame"] as? Int, 4)
        let cleaned = try await call(executor, "studio_2d_palette_cleanup", ["layer": .string("Art"), "frame": .int(8)])
        try await call(executor, "studio_2d_save")

        // Both halves of the blend sit where the source had them.
        let top = try pixel(scene, frame: 4, x: 90, y: 40)
        let bottom = try pixel(scene, frame: 4, x: 90, y: 100)
        XCTAssertGreaterThan(top[0], top[2] + 60, "top should stay red: \(top)")
        XCTAssertGreaterThan(bottom[2], bottom[0] + 60, "bottom should stay blue: \(bottom)")

        let path = try XCTUnwrap(cleaned["image_path"] as? String)
        XCTAssertTrue(FileManager.default.fileExists(atPath: path))
    }

    func testSmudgeMovesPaintAlongThePath() async throws {
        let executor = HeadlessStudioExecutor()
        let scene = directory.appendingPathComponent("smudge.toon2d")
        try await call(executor, "studio_2d_create", ["name": .string("Smudge"), "width": .int(400), "height": .int(300)])
        try await call(executor, "studio_2d_add_layer", ["name": .string("Paint"), "kind": .string("drawing")])
        // Paint only near the top, so a vertical flip would miss it.
        try await call(executor, "studio_2d_draw", [
            "layer": .string("Paint"), "frame": .int(0),
            "shapes": .array([.object([
                "type": .string("rectangle"), "x": .int(40), "y": .int(20),
                "width": .int(80), "height": .int(60), "fill": .string("#CC0000")])])])
        try await call(executor, "studio_2d_save", ["path": .string(scene.path)])
        let before = try pixel(scene, frame: 0, x: 145, y: 50)
        try await call(executor, "studio_2d_smudge", [
            "layer": .string("Paint"), "frame": .int(0), "size": .int(20), "strength": .int(1),
            "points": .array([.array([.int(80), .int(50)]), .array([.int(170), .int(50)])])])
        try await call(executor, "studio_2d_save")
        let after = try pixel(scene, frame: 0, x: 145, y: 50)
        XCTAssertGreaterThan(before[1] - after[1], 20, "paint should smear right: \(before) -> \(after)")
        // The paint it did not cross stays put.
        XCTAssertGreaterThan(try pixel(scene, frame: 0, x: 50, y: 26)[0], 150)
    }

    private func tone(_ name: String) throws -> URL {
        let url = directory.appendingPathComponent(name)
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1))
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 24_000))
        buffer.frameLength = 24_000
        let samples = try XCTUnwrap(buffer.floatChannelData)[0]
        for i in 0..<24_000 {
            // Loud and silent quarters, so the mouth has something to do.
            samples[i] = (i / 6_000).isMultiple(of: 2) ? 0.5 * sin(Float(i) * 0.05) : 0
        }
        try file.write(from: buffer)
        return url
    }

    func testImportsSkipEffectLayersWhenNoLayerIsNamed() async throws {
        let picture = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("scripts/AppIcon-1024.png").path
        let executor = HeadlessStudioExecutor()
        try await call(executor, "studio_2d_create", ["name": "Scene", "width": 320, "height": 180])
        try await call(executor, "studio_2d_add_layer", ["name": "Paint", "kind": "drawing"])
        try await call(executor, "studio_2d_add_fx", ["kind": "glow", "name": "Glow"])
        try await call(executor, "studio_2d_import_sheet", [
            "path": .string(picture), "output_directory": .string(directory.path),
            "columns": 2, "rows": 2,
        ])
        let request = try await call(executor, "studio_2d_copilot_prepare_request", [
            "description": "A lamp", "project_directory": .string(directory.path),
        ])
        let result = try await call(executor, "studio_2d_copilot_fulfill", [
            "request_path": .string(try XCTUnwrap(request["request_path"] as? String)),
            "result_paths": [.string(picture)],
        ])
        XCTAssertEqual(result["layer"] as? String, "Paint")
    }

    func testLipSyncWAVAndEpisode() async throws {
        let executor = HeadlessStudioExecutor()
        let voice = try tone("voice.wav")
        let scene = directory.appendingPathComponent("talk.toon2d")
        try await call(executor, "studio_2d_build_scene", [
            "path": .string(scene.path),
            "scene": .object([
                "name": .string("Talk"), "width": .int(320), "height": .int(180),
                "end_frame": .int(23),
                "layers": .array([
                    .object(["name": .string("Mouth"), "kind": .string("switch")]),
                ] + ["Closed", "Half", "Open"].map {
                    .object(["name": .string($0), "parent": .string("Mouth")])
                }),
            ]),
        ])
        let preview = try await call(executor, "studio_2d_lip_sync", [
            "layer": .string("Mouth"), "path": .string(voice.path), "preview_only": .bool(true)])
        XCTAssertEqual(preview["applied"] as? Bool, false)
        let synced = try await call(executor, "studio_2d_lip_sync", [
            "layer": .string("Mouth"), "path": .string(voice.path)])
        XCTAssertGreaterThan(synced["key_count"] as? Int ?? 0, 1)
        try await call(executor, "studio_2d_audio_add_clip", [
            "path": .string(voice.path), "track": .string("Dialogue"), "start_frame": .int(0)])
        try await call(executor, "studio_2d_save")

        let wav = directory.appendingPathComponent("mix.wav")
        let mix = try await call(executor, "studio_2d_audio_export_wav", ["path": .string(wav.path)])
        XCTAssertEqual(mix["has_audio"] as? Bool, true)
        XCTAssertGreaterThan(mix["peak"] as? Double ?? 0, 0.1)
        _ = await fails(executor, "studio_2d_audio_export_wav", ["path": .string(wav.path)])

        let movie = directory.appendingPathComponent("episode.mp4")
        let episode = try await call(executor, "studio_2d_assemble_episode", [
            "scenes": .array([.string(scene.path), .string(scene.path)]),
            "path": .string(movie.path), "width": .int(320), "height": .int(180)])
        XCTAssertEqual(episode["scene_count"] as? Int, 2)
        let asset = AVURLAsset(url: movie)
        let seconds = try await asset.load(.duration).seconds
        XCTAssertEqual(seconds, episode["duration_seconds"] as? Double ?? 0, accuracy: 0.1)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(audioTracks.count, 1)
    }
}
