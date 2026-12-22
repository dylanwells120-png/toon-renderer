import Foundation
import MCP
import ToonCore
import ToonMetal

private struct HeadlessRenderShot: Sendable {
    var name: String
    var document: SceneDocument
    var sourceURL: URL?
}

private struct HeadlessRenderProgress: Codable, Sendable {
    var jobID: UUID
    var state: String
    var completedFrames: Int
    var totalFrames: Int
    var outputPath: String
    var error: String?
}

private final class RenderCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock()
        defer { lock.unlock() }
        cancelled = true
    }
}

actor HeadlessStudioExecutor: StudioMCPToolExecutor {
    private var document: SceneDocument?
    private var baseScene: Scene?
    private var documentURL: URL?
    private var project: EpisodeProject?
    private var activeShotID: UUID?
    private var currentFrame = 0
    private var renderProgress: HeadlessRenderProgress?
    private var renderCancellation: RenderCancellation?
    private var renderTask: Task<Void, Never>?
    /// 2D cel document state, alongside (not replacing) the 3D scene state.
    private var twoDSession = TwoDStudioSession()
    private var twoDUndo = UndoHistory<TwoDAnimationDocument>()
    private struct SceneSnapshot {
        var document: SceneDocument
        var baseScene: Scene
    }
    private var sceneUndo = UndoHistory<SceneSnapshot>()

    func execute(tool: String, arguments: [String: Value]) async -> CallTool.Result {
        if TwoDStudioSession.shaderChecker == nil { TwoDShaderPipeline.installChecker() }
        do {
            if TwoDStudioSession.hostToolNames.contains(tool) {
                return try success(try twoDHostTool(tool))
            }
            if SceneEditTools.toolNames.contains(tool) {
                return try success(try editScene(tool, try Self.jsonArguments(arguments)))
            }
            if TwoDStudioSession.toolNames.contains(tool) {
                let json = try Self.jsonArguments(arguments)
                let before = twoDSession.document
                // Look-pipeline media tools (video/sheet import, movie
                // export) run for real headless via AVFoundation +
                // CoreGraphics; without a path they return core plans.
                var mediaSession = twoDSession
                if let media = try await TwoDLookToolRunner.run(
                    tool: tool, arguments: json, session: &mediaSession
                ) {
                    // Another call may have edited the scene while this
                    // one was rendering or decoding.
                    if mediaSession.document != before {
                        guard twoDSession.document == before else {
                            throw StudioMCPError("The 2D scene changed while \(tool) was running, so its result was not applied. Run it again.")
                        }
                        twoDSession = mediaSession
                        recordTwoDUndo(before, tool: tool)
                    }
                    return try success(media)
                }
                let result = try twoDSession.execute(tool: tool, arguments: json)
                recordTwoDUndo(before, tool: tool)
                return try success(result)
            }
            switch tool {
            case "studio_get_state":
                return try success(state())
            case "studio_get_scene_document":
                return textSuccess(try encode(documentRequired()))
            case "studio_replace_scene_document":
                try replaceSceneDocument(requiredString("document_json", arguments))
                return try success(state())
            case "studio_open_scene":
                try requireDiscardConfirmation(arguments)
                try openScene(at: requiredURL("path", arguments))
                return try success(state())
            case "studio_open_project":
                try requireDiscardConfirmation(arguments)
                try openProject(at: requiredURL("path", arguments))
                return try success(state())
            case "studio_create_project":
                try createProject(
                    at: requiredURL("path", arguments),
                    name: arguments["name"]?.stringValue,
                    confirmDiscard: arguments["confirm_discard"]?.boolValue == true,
                    overwrite: arguments["overwrite"]?.boolValue == true
                )
                return try success(state())
            case "studio_save":
                try save(to: arguments["path"]?.stringValue.map(absoluteURL))
                return try success(["saved": true, "path": documentURL?.path ?? ""])
            case "studio_list_shots":
                return try success(shotList())
            case "studio_select_shot":
                try selectShot(requiredUUID("shot_id", arguments))
                return try success(state())
            case "studio_manage_shot":
                try manageShot(arguments)
                return try success(state())
            case "studio_set_timeline":
                try setTimeline(arguments)
                return try success(state())
            case "studio_import_asset":
                try importAsset(at: requiredURL("path", arguments))
                return try success(state())
            case "studio_render_frame":
                return try success(try renderFrame(arguments))
            case "studio_start_render":
                return try success(try startRender(scope: requiredString("scope", arguments)))
            case "studio_export_movie":
                return try success(try exportMovie(arguments))
            case "studio_undo", "studio_redo":
                return try success(try stepSceneHistory(redo: tool == "studio_redo"))
            case "studio_render_status":
                return try success(renderProgress.map(renderDictionary) ?? ["state": "idle"])
            case "studio_cancel_render":
                guard let renderCancellation else {
                    throw StudioMCPError("There is no active render to cancel.")
                }
                renderCancellation.cancel()
                return try success(["cancelled": true, "job_id": renderProgress?.jobID.uuidString ?? ""])
            case "studio_set_view":
                throw StudioMCPError("Preview view controls are available only when Toon Studio is running.")
            default:
                throw StudioMCPError("Unknown studio tool: \(tool)")
            }
        } catch {
            return failure(error.localizedDescription)
        }
    }

    private func recordTwoDUndo(_ before: TwoDAnimationDocument?, tool: String) {
        if tool == "studio_2d_create" || tool == "studio_2d_open" {
            twoDUndo.clear()
        } else if let before, twoDSession.document != before {
            twoDUndo.record(before)
        }
    }

    private func twoDHostTool(_ tool: String) throws -> [String: Any] {
        guard tool != "studio_2d_transport" else {
            throw StudioMCPError("Playback is available only when Toon Studio is running. Use studio_2d_render_preview to look at frames.")
        }
        guard let current = twoDSession.document else {
            throw StudioMCPError("No 2D document is open.")
        }
        let isRedo = tool == "studio_2d_redo"
        guard let restored = isRedo
            ? twoDUndo.redo(current: current) : twoDUndo.undo(current: current) else {
            throw StudioMCPError("Nothing to \(isRedo ? "redo" : "undo").")
        }
        twoDSession.adopt(document: restored, url: twoDSession.documentURL, isDirty: true)
        return ["done": isRedo ? "redo" : "undo",
                "can_undo": twoDUndo.canUndo, "can_redo": twoDUndo.canRedo]
    }

    /// Call before an edit is stored, so the scene can go back to it.
    private func recordSceneUndo() {
        guard let document, let baseScene else { return }
        sceneUndo.record(SceneSnapshot(document: document, baseScene: baseScene))
    }

    private func stepSceneHistory(redo: Bool) throws -> [String: Any] {
        let current = SceneSnapshot(
            document: try documentRequired(), baseScene: try baseSceneRequired())
        guard let target = redo
            ? sceneUndo.redo(current: current) : sceneUndo.undo(current: current) else {
            throw StudioMCPError("Nothing to \(redo ? "redo" : "undo").")
        }
        document = target.document
        baseScene = target.baseScene
        currentFrame = min(max(currentFrame, target.document.startFrame), target.document.endFrame)
        storeActiveDocumentInProject()
        return ["done": redo ? "redo" : "undo",
                "can_undo": sceneUndo.canUndo, "can_redo": sceneUndo.canRedo]
    }

    private func baseSceneRequired() throws -> Scene {
        guard let baseScene else { throw StudioMCPError("The active scene geometry is unavailable.") }
        return baseScene
    }

    private func editScene(_ tool: String, _ arguments: [String: Any]) throws -> [String: Any] {
        switch tool {
        case "studio_guide":
            return try SceneEditTools.guide(topic: arguments["topic"] as? String)
        case "studio_list_textures":
            return SceneEditTools.listTextures(arguments)
        case "studio_list_library":
            return SceneEditTools.library(
                folders: PropLibrary.defaultFolders(sceneURL: documentURL),
                query: arguments["query"] as? String)
        case "studio_movie_timeline":
            storeActiveDocumentInProject()
            guard var project else { throw StudioMCPError("Open or create an episode project first.") }
            let result = try SceneEditTools.movieTimeline(arguments, project: &project)
            self.project = project
            return result
        default:
            var document = try documentRequired()
            guard let baseScene else {
                throw StudioMCPError("The active scene geometry is unavailable.")
            }
            let poseFrame = Timeline(
                fps: document.fps, startFrame: document.startFrame,
                endFrame: document.endFrame, currentFrame: currentFrame,
                stepSize: document.stepSize, stepOffset: document.stepOffset
            ).steppedCurrentFrame
            let result = try SceneEditTools.execute(
                tool: tool, arguments: arguments, document: &document,
                base: baseScene, frame: poseFrame)
            if !SceneEditTools.isReadOnly(tool: tool, arguments: arguments) {
                recordSceneUndo()
                self.document = document
                storeActiveDocumentInProject()
            }
            return result
        }
    }

    /// Converts MCP argument values to plain JSON objects for the shared
    /// ToonCore 2D session (the live app passes the same shape).
    private static func jsonArguments(_ arguments: [String: Value]) throws -> [String: Any] {
        let data = try JSONEncoder().encode(arguments)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw StudioMCPError("Tool arguments must be a JSON object.")
        }
        return object
    }

    private func state() throws -> [String: Any] {
        guard let document else {
            return [
                "mode": "headless",
                "document_open": false,
                "project_open": false,
                "two_d": twoDSession.state(),
                "render": renderProgress.map(renderDictionary) ?? ["state": "idle"],
            ]
        }
        let shotIndex = project?.shots.firstIndex(where: { $0.id == activeShotID }) ?? -1
        return [
            "mode": "headless",
            "document_open": true,
            "scene_name": document.name,
            "scene_path": documentURL?.path as Any? ?? NSNull(),
            "project_name": project?.name as Any? ?? NSNull(),
            "active_shot_id": activeShotID?.uuidString as Any? ?? NSNull(),
            "shot_index": shotIndex >= 0 ? shotIndex + 1 : 0,
            "shot_count": project?.shots.count ?? 0,
            "style": document.style.rawValue,
            "frame": currentFrame,
            "pose_frame": Timeline(
                fps: document.fps,
                startFrame: document.startFrame,
                endFrame: document.endFrame,
                currentFrame: currentFrame,
                stepSize: document.stepSize,
                stepOffset: document.stepOffset
            ).steppedCurrentFrame,
            "fps": document.fps,
            "start_frame": document.startFrame,
            "end_frame": document.endFrame,
            "step_size": document.stepSize,
            "object_count": document.objects.count,
            "character_count": document.sceneCharacters.count,
            "light_count": document.lights.count,
            "camera_count": document.cameras.count,
            "two_d": twoDSession.state(),
            "render": renderProgress.map(renderDictionary) ?? ["state": "idle"],
        ]
    }

    private func shotList() throws -> [[String: Any]] {
        guard let project else { throw StudioMCPError("Open an episode project first.") }
        return project.shots.enumerated().map { index, shot in
            [
                "id": shot.id.uuidString,
                "name": shot.name,
                "index": index + 1,
                "active": shot.id == activeShotID,
                "start_frame": shot.sceneDocument.startFrame,
                "end_frame": shot.sceneDocument.endFrame,
            ]
        }
    }

    private func openScene(at url: URL) throws {
        if url.pathExtension.lowercased() == "glb" {
            let base = try GLBLoader.load(contentsOf: url)
            let sceneDocument = SceneDocument(
                importing: base,
                name: base.name,
                glbPath: url.standardizedFileURL.path,
                settings: RenderSettings(mode: .film)
            )
            document = sceneDocument
            baseScene = base
        } else {
            let sceneDocument = try SceneDocument.load(from: url)
            let base = try sceneDocument.loadBaseScene(relativeTo: url)
            document = sceneDocument
            baseScene = base
        }
        documentURL = url.standardizedFileURL
        project = nil
        activeShotID = nil
        currentFrame = document?.startFrame ?? 0
        sceneUndo.clear()
    }

    private func openProject(at url: URL) throws {
        let loadedProject = try EpisodeProject.load(from: url)
        guard let firstShot = loadedProject.shots.first else {
            throw StudioMCPError("The episode project does not contain any shots.")
        }
        let base = try loadedProject.loadBaseScene(forShot: firstShot.id, relativeTo: url)
        project = loadedProject
        activeShotID = firstShot.id
        document = firstShot.sceneDocument
        baseScene = base
        documentURL = url.standardizedFileURL
        currentFrame = firstShot.sceneDocument.startFrame
        sceneUndo.clear()
    }

    private func createProject(at url: URL, name: String?, confirmDiscard: Bool, overwrite: Bool) throws {
        let sceneDocument = try documentRequired()
        if project != nil, !confirmDiscard {
            throw StudioMCPError("Creating a project from this shot will replace the active project session. Set confirm_discard=true to continue.")
        }
        guard overwrite || !FileManager.default.fileExists(atPath: url.path) else {
            throw StudioMCPError("The destination already exists. Choose another path.")
        }
        let projectName = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        var newProject = EpisodeProject(
            name: projectName.flatMap { $0.isEmpty ? nil : $0 } ?? sceneDocument.name,
            shots: [EpisodeShot(name: "Shot 01", sceneDocument: sceneDocument)]
        )
        newProject = try newProject.savePackaged(to: url, resolvingAssetsRelativeTo: documentURL)
        project = newProject
        activeShotID = newProject.shots.first?.id
        document = newProject.shots.first?.sceneDocument
        documentURL = url.standardizedFileURL
        sceneUndo.clear()
    }

    private func save(to destination: URL?) throws {
        guard let target = destination ?? documentURL else {
            throw StudioMCPError("No current file path. Pass path, open a file or create a project first.")
        }
        let expected = project == nil ? "toonscene" : "toonproj"
        guard target.pathExtension.lowercased() == expected else {
            throw StudioMCPError("Pass path ending in .\(expected); \(target.lastPathComponent) cannot hold this document.")
        }
        if var project {
            guard let activeShotID,
                  let index = project.shots.firstIndex(where: { $0.id == activeShotID }),
                  let document else {
                throw StudioMCPError("The active project shot is unavailable.")
            }
            project.shots[index].sceneDocument = document
            self.project = try project.savePackaged(
                to: target,
                resolvingAssetsRelativeTo: documentURL
            )
            self.document = self.project?.shots[index].sceneDocument
        } else {
            try documentRequired().save(to: target)
        }
        // Older snapshots point at files relative to the old location.
        if target != documentURL { sceneUndo.clear() }
        documentURL = target
    }

    private func replaceSceneDocument(_ json: String) throws {
        let data = Data(json.utf8)
        let replacement = try SceneDocument.decode(data)
        let base = try replacement.loadBaseScene(relativeTo: documentURL)
        recordSceneUndo()
        document = replacement
        baseScene = base
        currentFrame = min(max(currentFrame, replacement.startFrame), replacement.endFrame)
        storeActiveDocumentInProject()
    }

    private func selectShot(_ id: UUID) throws {
        // Store first: the requested shot can be the active one.
        storeActiveDocumentInProject()
        guard let updatedProject = project,
              let shot = updatedProject.shots.first(where: { $0.id == id }),
              let projectURL = documentURL else {
            throw StudioMCPError("The requested shot does not exist in the active project.")
        }
        let base = try updatedProject.loadBaseScene(forShot: id, relativeTo: projectURL)
        document = shot.sceneDocument
        baseScene = base
        activeShotID = id
        currentFrame = shot.sceneDocument.startFrame
        sceneUndo.clear()
    }

    private func manageShot(_ arguments: [String: Value]) throws {
        guard var project, var document else {
            throw StudioMCPError("Open or create an episode project first.")
        }
        let previousShotID = activeShotID
        let action = try requiredString("action", arguments)
        switch action {
        case "add":
            let name = arguments["name"]?.stringValue ?? "Shot \(String(format: "%02d", project.shots.count + 1))"
            let shot = project.addShot(name: name, sceneDocument: document)
            activeShotID = shot.id
        case "rename":
            let id = try requiredUUID("shot_id", arguments)
            guard project.renameShot(id, to: try requiredString("name", arguments)) else {
                throw StudioMCPError("The shot could not be renamed; check its ID and non-empty name.")
            }
        case "duplicate":
            let id = arguments["shot_id"]?.stringValue.flatMap(UUID.init(uuidString:)) ?? activeShotID
            if let id, id == activeShotID,
               let index = project.shots.firstIndex(where: { $0.id == id }) {
                project.shots[index].sceneDocument = document
            }
            guard let id, let copy = project.duplicateShot(id) else {
                throw StudioMCPError("The shot could not be duplicated.")
            }
            activeShotID = copy.id
            document = copy.sceneDocument
            if let projectURL = documentURL {
                baseScene = try project.loadBaseScene(forShot: copy.id, relativeTo: projectURL)
            }
        case "delete":
            guard arguments["confirm"]?.boolValue == true else {
                throw StudioMCPError("Deleting a shot requires confirm=true.")
            }
            guard let projectURL = documentURL else {
                throw StudioMCPError("The project must be saved before deleting a shot.")
            }
            let id = try requiredUUID("shot_id", arguments)
            guard project.shots.count > 1,
                  let index = project.shots.firstIndex(where: { $0.id == id }) else {
                throw StudioMCPError("The shot does not exist, or it is the project's last shot.")
            }
            let replacement = project.shots[index == 0 ? 1 : index - 1]
            project.removeShot(id)
            activeShotID = replacement.id
            document = replacement.sceneDocument
            baseScene = try project.loadBaseScene(forShot: replacement.id, relativeTo: projectURL)
            currentFrame = replacement.sceneDocument.startFrame
        default:
            throw StudioMCPError("Unsupported shot action: \(action)")
        }
        // History belongs to one shot.
        if activeShotID != previousShotID { sceneUndo.clear() }
        self.project = project
        self.document = document
        storeActiveDocumentInProject()
    }

    private func setTimeline(_ arguments: [String: Value]) throws {
        guard var document else { throw StudioMCPError("Open a scene or project first. studio_open_scene also accepts a .glb model.") }
        // JSON clients send a whole number as an integer.
        if let fps = arguments["fps"], let value = fps.doubleValue ?? fps.intValue.map(Double.init) {
            document.fps = value
        }
        if let value = arguments["start_frame"]?.intValue { document.startFrame = value }
        if let value = arguments["end_frame"]?.intValue { document.endFrame = value }
        if let value = arguments["step_size"]?.intValue { document.stepSize = value }
        if let value = arguments["step_offset"]?.intValue { document.stepOffset = value }
        let encoded = try JSONEncoder().encode(document)
        document = try SceneDocument.decode(encoded)
        // Moving the playhead alone is not an edit.
        if document != self.document { recordSceneUndo() }
        self.document = document
        currentFrame = min(
            max(arguments["frame"]?.intValue ?? currentFrame, document.startFrame),
            document.endFrame
        )
        storeActiveDocumentInProject()
    }

    private func importAsset(at url: URL) throws {
        guard url.pathExtension.lowercased() == "glb",
              var document,
              var baseScene else {
            throw StudioMCPError("Import requires an open scene and a .glb file.")
        }
        let assetScene = try GLBLoader.load(contentsOf: url)
        let name = url.deletingPathExtension().lastPathComponent
        _ = document.addAsset(
            from: assetScene,
            baseScene: &baseScene,
            name: name,
            glbPath: url.standardizedFileURL.path,
            placement: .zero
        )
        recordSceneUndo()
        self.document = document
        self.baseScene = baseScene
        storeActiveDocumentInProject()
    }

    private func renderFrame(_ arguments: [String: Value]) throws -> [String: Any] {
        let document = try documentRequired()
        guard let baseScene else { throw StudioMCPError("The active scene geometry is unavailable.") }
        let frame = arguments["frame"]?.intValue ?? currentFrame
        let timeline = Timeline(
            fps: document.fps,
            startFrame: document.startFrame,
            endFrame: document.endFrame,
            currentFrame: frame,
            stepSize: document.stepSize,
            stepOffset: document.stepOffset
        )
        let evaluated = document.evaluated(atFrame: timeline.steppedCurrentFrame)
        let animator = StopMotionAnimator(enabled: evaluated.animationEnabled)
        let scene = animator.animatedScene(
            evaluated.makeScene(base: baseScene),
            time: timeline.steppedCurrentTime
        )
        let outputURL: URL
        if let path = arguments["output_path"]?.stringValue {
            outputURL = try absoluteURL(path)
        } else {
            outputURL = outputDirectory().appendingPathComponent(String(format: "frame_%04ld.png", frame))
        }
        if FileManager.default.fileExists(atPath: outputURL.path),
           arguments["overwrite"]?.boolValue != true {
            throw StudioMCPError("The output PNG already exists. Set overwrite=true to replace it.")
        }
        try FrameExporter.writePNG(
            scene: scene,
            camera: evaluated.shotCamera(sceneCenter: baseScene.bounds.center),
            width: evaluated.width,
            height: evaluated.height,
            to: outputURL,
            settings: evaluated.renderSettings(atFrame: timeline.steppedCurrentFrame)
        )
        return FramePreview.fields(pngAt: outputURL).merging([
            "frame": frame, "pose_frame": timeline.steppedCurrentFrame, "output_path": outputURL.path,
        ]) { $1 }
    }

    private func startRender(scope: String) throws -> [String: Any] {
        guard renderTask == nil else { throw StudioMCPError("A render is already running.") }
        let shots: [HeadlessRenderShot]
        switch scope {
        case "current_shot":
            guard let document else { throw StudioMCPError("Open a scene or project first. studio_open_scene also accepts a .glb model.") }
            shots = [HeadlessRenderShot(name: document.name, document: document, sourceURL: documentURL)]
        case "project":
            guard let documentURL else {
                throw StudioMCPError("Open an episode project to render all shots.")
            }
            storeActiveDocumentInProject()
            guard let project else {
                throw StudioMCPError("Open an episode project to render all shots.")
            }
            shots = project.shots.map {
                HeadlessRenderShot(name: $0.name, document: $0.sceneDocument, sourceURL: documentURL)
            }
        default:
            throw StudioMCPError("Render scope must be current_shot or project.")
        }
        guard let total = frameCount(shots), total > 0 else {
            throw StudioMCPError("The render range is invalid or too large.")
        }

        let outputRoot = outputDirectory()
            .appendingPathComponent("renders-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: outputRoot, withIntermediateDirectories: true)
        let jobID = UUID()
        let cancellation = RenderCancellation()
        renderCancellation = cancellation
        renderProgress = HeadlessRenderProgress(
            jobID: jobID,
            state: "running",
            completedFrames: 0,
            totalFrames: total,
            outputPath: outputRoot.path,
            error: nil
        )

        renderTask = Task.detached { [weak self] in
            var completed = 0
            var failure: String?
            do {
                for (shotIndex, shot) in shots.enumerated() {
                    if cancellation.isCancelled { break }
                    let base = try shot.document.loadBaseScene(relativeTo: shot.sourceURL)
                    let timeline = Timeline(
                        fps: shot.document.fps,
                        startFrame: shot.document.startFrame,
                        endFrame: shot.document.endFrame,
                        currentFrame: shot.document.startFrame,
                        stepSize: shot.document.stepSize,
                        stepOffset: shot.document.stepOffset
                    )
                    let firstDocument = shot.document.evaluated(atFrame: timeline.steppedCurrentFrame)
                    let firstScene = firstDocument.makeScene(base: base)
                    let exporter = try FrameSequenceExporter(
                        scene: firstScene,
                        settings: firstDocument.renderSettings(atFrame: timeline.steppedCurrentFrame)
                    )
                    let animator = StopMotionAnimator(enabled: shot.document.animationEnabled)
                    let shotDirectory = outputRoot.appendingPathComponent(
                        String(format: "shot_%02ld", shotIndex + 1),
                        isDirectory: true
                    )

                    var frame = shot.document.startFrame
                    while true {
                        if cancellation.isCancelled { break }
                        let poseFrame = timeline.steppedFrame(forFrame: frame)
                        let evaluated = shot.document.evaluated(atFrame: poseFrame)
                        let scene = animator.animatedScene(
                            evaluated.makeScene(base: base),
                            time: timeline.steppedTime(forFrame: frame)
                        )
                        let outputURL = shotDirectory.appendingPathComponent(
                            String(format: "frame_%04ld.png", frame)
                        )
                        _ = try autoreleasepool {
                            try exporter.writePNG(
                                scene: scene,
                                camera: evaluated.shotCamera(sceneCenter: base.bounds.center),
                                width: evaluated.width,
                                height: evaluated.height,
                                to: outputURL,
                                settings: evaluated.renderSettings(atFrame: poseFrame),
                                updateMeshes: !evaluated.sceneCharacters.isEmpty
                                    || evaluated.objects.contains {
                                        !($0.rigging?.poseKeyframes ?? []).isEmpty
                                    }
                            )
                        }
                        completed += 1
                        await self?.updateProgress(completedFrames: completed)
                        if frame == shot.document.endFrame { break }
                        frame += 1
                    }
                }
            } catch {
                failure = error.localizedDescription
            }
            await self?.completeRender(
                completedFrames: completed,
                cancelled: cancellation.isCancelled,
                error: failure
            )
        }
        return ["job_id": jobID.uuidString, "output_path": outputRoot.path, "total_frames": total]
    }

    private func exportMovie(_ arguments: [String: Value]) throws -> [String: Any] {
        guard renderTask == nil else { throw StudioMCPError("A render is already running.") }
        storeActiveDocumentInProject()
        guard let project, let documentURL else {
            throw StudioMCPError("Open or create an episode project first.")
        }
        let outputURL = try requiredURL("output_path", arguments)
        guard outputURL.pathExtension.lowercased() == "mov" else {
            throw StudioMCPError("output_path must end in .mov.")
        }
        let overwrite = arguments["overwrite"]?.boolValue == true
        guard overwrite || !FileManager.default.fileExists(atPath: outputURL.path) else {
            throw StudioMCPError("The movie already exists. Set overwrite=true to replace it.")
        }
        let timeline = project.movieTimeline ?? MovieTimeline(project: project)
        let total = try MovieJob.frameCount(project: project, timeline: timeline)
        let workDirectory = outputDirectory()
            .appendingPathComponent("movie-work-\(UUID().uuidString)", isDirectory: true)
        let jobID = UUID()
        let cancellation = RenderCancellation()
        renderCancellation = cancellation
        renderProgress = HeadlessRenderProgress(
            jobID: jobID, state: "running", completedFrames: 0, totalFrames: total,
            outputPath: outputURL.path, error: nil)
        renderTask = Task.detached { [weak self] in
            var failure: String?
            do {
                try await MovieJob.run(
                    project: project, projectURL: documentURL, timeline: timeline,
                    workDirectory: workDirectory, to: outputURL, overwrite: overwrite,
                    isCancelled: { cancellation.isCancelled },
                    progress: { [weak self] stage, completed, _ in
                        guard case .rendering = stage else { return }
                        Task { await self?.updateProgress(completedFrames: completed) }
                    })
            } catch {
                if !cancellation.isCancelled { failure = error.localizedDescription }
            }
            try? FileManager.default.removeItem(at: workDirectory)
            await self?.completeRender(
                completedFrames: nil, cancelled: cancellation.isCancelled, error: failure)
        }
        return ["job_id": jobID.uuidString, "output_path": outputURL.path, "total_frames": total]
    }

    private func updateProgress(completedFrames: Int) {
        guard let current = renderProgress, current.state == "running" else { return }
        renderProgress?.completedFrames = max(current.completedFrames, completedFrames)
    }

    /// nil `completedFrames`: every frame when the job succeeded.
    private func completeRender(completedFrames: Int?, cancelled: Bool, error: String?) {
        if var progress = renderProgress {
            if let completedFrames {
                progress.completedFrames = completedFrames
            } else if error == nil, !cancelled {
                progress.completedFrames = progress.totalFrames
            }
            progress.state = error == nil ? (cancelled ? "cancelled" : "completed") : "failed"
            progress.error = error
            renderProgress = progress
        }
        renderTask = nil
        renderCancellation = nil
    }

    private func frameCount(_ shots: [HeadlessRenderShot]) -> Int? {
        var total = 0
        for shot in shots {
            let range = shot.document.endFrame.subtractingReportingOverflow(shot.document.startFrame)
            guard !range.overflow, range.partialValue >= 0 else { return nil }
            let count = range.partialValue.addingReportingOverflow(1)
            guard !count.overflow else { return nil }
            let nextTotal = total.addingReportingOverflow(count.partialValue)
            guard !nextTotal.overflow else { return nil }
            total = nextTotal.partialValue
        }
        return total
    }

    private func outputDirectory() -> URL {
        let parent = documentURL?.deletingLastPathComponent()
            ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        return parent.appendingPathComponent("out", isDirectory: true)
    }

    private func storeActiveDocumentInProject() {
        guard var project, let activeShotID, let document,
              let index = project.shots.firstIndex(where: { $0.id == activeShotID }) else { return }
        project.shots[index].sceneDocument = document
        self.project = project
    }

    private func documentRequired() throws -> SceneDocument {
        guard let document else { throw StudioMCPError("Open a scene or project first. studio_open_scene also accepts a .glb model.") }
        return document
    }

    private func requiredString(_ key: String, _ arguments: [String: Value]) throws -> String {
        guard let value = arguments[key]?.stringValue, !value.isEmpty else {
            throw StudioMCPError("Missing required string argument '\(key)'.")
        }
        return value
    }

    private func requiredUUID(_ key: String, _ arguments: [String: Value]) throws -> UUID {
        guard let value = arguments[key]?.stringValue, let id = UUID(uuidString: value) else {
            throw StudioMCPError("Argument '\(key)' must be a UUID.")
        }
        return id
    }

    private func requiredURL(_ key: String, _ arguments: [String: Value]) throws -> URL {
        try absoluteURL(requiredString(key, arguments))
    }

    private func absoluteURL(_ path: String) throws -> URL {
        guard path.hasPrefix("/") else { throw StudioMCPError("File paths must be absolute.") }
        return URL(fileURLWithPath: path).standardizedFileURL
    }

    private func requireDiscardConfirmation(_ arguments: [String: Value]) throws {
        if document != nil, arguments["confirm_discard"]?.boolValue != true {
            throw StudioMCPError("An active document exists. Pass confirm_discard=true to replace it.")
        }
    }

    private func encode<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }

    private func success(_ value: Any) throws -> CallTool.Result {
        guard JSONSerialization.isValidJSONObject(value) else {
            throw StudioMCPError("Could not encode the tool result.")
        }
        let data = try JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys])
        return textSuccess(String(decoding: data, as: UTF8.self))
    }

    private func textSuccess(_ text: String) -> CallTool.Result {
        .init(content: [.text(text: text, annotations: nil, _meta: nil)], isError: false)
    }

    private func failure(_ message: String) -> CallTool.Result {
        .init(content: [.text(text: message, annotations: nil, _meta: nil)], isError: true)
    }

    private func renderDictionary(_ progress: HeadlessRenderProgress) -> [String: Any] {
        [
            "job_id": progress.jobID.uuidString,
            "state": progress.state,
            "completed_frames": progress.completedFrames,
            "total_frames": progress.totalFrames,
            "output_path": progress.outputPath,
            "error": progress.error as Any? ?? NSNull(),
        ]
    }
}

private struct StudioMCPError: LocalizedError {
    var message: String

    init(_ message: String) {
        self.message = message
    }

    var errorDescription: String? { message }
}

private extension HeadlessRenderProgress {
    subscript(key: String) -> Any {
        switch key {
        case "state": state
        case "job_id": jobID.uuidString
        case "completed_frames": completedFrames
        case "total_frames": totalFrames
        case "output_path": outputPath
        default: NSNull()
        }
    }
}
