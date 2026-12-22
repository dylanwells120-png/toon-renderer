#if os(macOS)
import AppKit
import Metal
import MetalKit
import QuartzCore
import UniformTypeIdentifiers
import ToonCore
import ToonMetal
import StudioMCPBridge

/// What a viewport drag does.
enum TransformMode: Int {
    case select = 0
    case move = 1
    case rotate = 2
}

private struct StudioControlError: LocalizedError {
    var message: String

    init(_ message: String) {
        self.message = message
    }

    var errorDescription: String? { message }
}

private struct RenderQueueShot: Sendable {
    var name: String
    var document: SceneDocument
    var sourceURL: URL?
}

private final class RenderQueueCancellationToken: @unchecked Sendable {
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

/// Owns the studio window: scene editor sidebar, Metal preview, timeline
/// strip and the editable scene document.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, MTKViewDelegate {
    private struct EditorSnapshot {
        var document: SceneDocument
        var baseScene: Scene
    }

    private struct PendingMovieJob {
        var timeline: MovieTimeline
        var outputURL: URL
        var overwrite: Bool
        var isPreview: Bool
        var previewDirectory: URL?
    }

    private enum DragTarget {
        case orbit
        case moveObject(UUID)
        case rotateObject(UUID)
        case moveCharacter(UUID)
        case rotateCharacter(UUID)
        case rotateJoint(UUID, Int)
    }

    private static let default3DModelPath = "samples/toon_sample.glb"
    private let options: CLIOptions
    private let animator: StopMotionAnimator

    /// Geometry loaded from the `.glb` file. Meshes stay fixed; objects in the
    /// document place them.
    private var baseScene: Scene?
    private var document: SceneDocument?
    private var currentSceneURL: URL?
    private var episodeProject: EpisodeProject?
    private var activeShotID: UUID?

    private var renderer: MetalRenderer?
    private var commandQueue: MTLCommandQueue?
    /// Free orbit view. Never used for Render Frame.
    private var camera: OrbitCamera = OrbitCamera(target: .zero, azimuth: 0.55, elevation: 0.22, distance: 5)
    /// True when the preview looks through the active shot camera.
    private var lookThroughCamera = false
    private var transformMode: TransformMode = .select
    private var timeline = Timeline()
    private var preferredInterpolation: KeyInterpolation = .constant
    private var undoHistory = UndoHistory<EditorSnapshot>()
    private var isDirty = false

    private var dragTarget: DragTarget?
    private var dragPushedUndo = false

    private var window: NSWindow?
    private var renderView: RenderView?
    private var editorPanel: SceneEditorPanel?
    private var titleLabel: NSTextField?

    // Timeline strip controls
    private var timelineView: TimelineView?
    private var playButton: NSButton?
    private var frameField: NSTextField?
    private var frameCountLabel: NSTextField?
    private var frameInfoLabel: NSTextField?
    private var startField: NSTextField?
    private var endField: NSTextField?
    private var stepPopup: NSPopUpButton?
    private var interpolationPopup: NSPopUpButton?
    private var statusLabel: NSTextField?
    private var cameraButton: NSButton?
    private var cameraViewMenuItem: NSMenuItem?
    private var modeControl: NSSegmentedControl?
    private var shotPositionLabel: NSTextField?
    private var previousShotButton: NSButton?
    private var nextShotButton: NSButton?
    private var versionLabel: NSTextField?
    private var updateSheet: NSWindow?
    private var updateSheetLabel: NSTextField?
    private var updateSheetDetailLabel: NSTextField?
    private var updateSpinner: NSProgressIndicator?
    private var updateInstallButton: NSButton?
    private var updateCloseButton: NSButton?
    private var updateNoticePanel: NSPanel?
    private var updateAvailableVersion: String?
    private var noticeUpdateVersion: String?
    private var isInstallingUpdate = false
    private var isCheckingForUpdates = false
    private var isUpdatingTimelineFields = false
    private var renderQueueWindow: NSPanel?
    private var renderQueueStatus: NSTextField?
    private var renderQueueProgress: NSProgressIndicator?
    private var renderQueueCancelButton: NSButton?
    private var renderQueueCancellation: RenderQueueCancellationToken?
    private var renderQueueState = "idle"
    private var renderQueueCompletedFrames = 0
    private var renderQueueTotalFrames = 0
    private var renderQueueOutputURL: URL?
    private var renderQueueError: String?
    private var mcpBridge: StudioBridgeServer?
    private var movieAssemblyWindow: MovieAssemblyWindow?
    private var movieExportWindow: NSPanel?
    private var movieExportStatus: NSTextField?
    private var movieExportProgress: NSProgressIndicator?
    private var movieExportCancelButton: NSButton?
    private var movieExportCancellation: RenderQueueCancellationToken?
    private var movieJobIsPreview = false
    private var pendingMovieJob: PendingMovieJob?
    private var activeMoviePreviewDirectory: URL?
    private var moviePreviewWindow: MoviePreviewWindow?
    private var twoDAnimationWindow: TwoDAnimationWindow?
    private var isClosing2DForReplacement = false
    /// Shaders window for the 3D scene; the 2D window owns its own.
    private var shadersWindow: ShadersWindow?
    private var shaderPreviewExporter: FrameSequenceExporter?
    /// Redraws a resting view of the film look at a higher quality.
    private var filmRefinement: DispatchWorkItem?
    private var isRefiningView = false

    private var playTimer: Timer?
    private var lastTickTime: CFTimeInterval = 0
    private var keyMonitor: Any?

    init(options: CLIOptions) {
        self.options = options
        self.animator = StopMotionAnimator(enabled: options.animationEnabled)
        super.init()
    }

    // MARK: - App lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        StudioTheme.applyToApp()
        TwoDShaderPipeline.installChecker()
        StudioWorkspace.ensureFolders()
        // Opening a scene file or passing --glb goes straight to the 3D
        // window. A normal launch opens the 2D studio; the hidden 3D window
        // keeps its prepared renderer for later 3D projects and scene opens.
        let explicit3DLaunch = options.scenePath != nil
            || CommandLine.arguments.contains("--glb")
        let launchInto2D = !explicit3DLaunch
        let loadedDocument: SceneDocument
        let loadedBase: Scene
        let loadedURL: URL?
        do {
            if let scenePath = options.scenePath {
                let url = URL(fileURLWithPath: scenePath)
                let doc = try SceneDocument.load(from: url)
                let base = try doc.loadBaseScene(relativeTo: url)
                loadedDocument = doc
                loadedBase = base
                loadedURL = url
            } else if explicit3DLaunch {
                let url = resolveInitialGLBURL(options.glbPath)
                let base = try GLBLoader.load(contentsOf: url)
                loadedDocument = makeDefaultSceneDocument(from: base)
                loadedBase = base
                loadedURL = nil
            } else {
                let url = resolveInitialGLBURL(Self.default3DModelPath)
                let base = try GLBLoader.load(contentsOf: url)
                loadedDocument = makeDefaultSceneDocument(
                    from: base, glbPath: Self.default3DModelPath, style: .film)
                loadedBase = base
                loadedURL = nil
            }
        } catch {
            presentFatalError("Could not load scene", error.localizedDescription)
            return
        }

        guard let device = MTLCreateSystemDefaultDevice() else {
            presentFatalError("No Metal device", "This Mac has no Metal-capable GPU.")
            return
        }
        guard let queue = device.makeCommandQueue() else {
            presentFatalError("Could not start Metal", "Could not create a command queue.")
            return
        }

        let initialTimeline = makeTimeline(for: loadedDocument, currentFrame: options.frame)
        let evaluatedDocument = loadedDocument.evaluated(atFrame: initialTimeline.steppedCurrentFrame)
        let renderScene = evaluatedDocument.makeScene(base: loadedBase)
        let metalRenderer: MetalRenderer
        do {
            metalRenderer = try MetalRenderer(
                device: device,
                scene: renderScene,
                settings: evaluatedDocument.renderSettings(atFrame: initialTimeline.steppedCurrentFrame)
            )
        } catch {
            presentFatalError("Could not start the renderer", error.localizedDescription)
            return
        }

        baseScene = loadedBase
        document = evaluatedDocument
        currentSceneURL = loadedURL
        renderer = metalRenderer
        commandQueue = queue
        camera = makeOrbitCamera(doc: evaluatedDocument, base: loadedBase)
        timeline = initialTimeline

        installMenu()
        buildWindow(device: device, renderer: metalRenderer, document: evaluatedDocument)
        installKeyMonitor()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(timelineTextEndEditing(_:)),
            name: NSControl.textDidEndEditingNotification,
            object: nil
        )
        updateTitle()
        updateLabels()
        updateTimelineView()
        renderView?.needsDisplay = true
        NSApp.activate(ignoringOtherApps: true)
        checkForUpdatesAutomatically()
        startMCPBridge()
        if launchInto2D {
            new2DAnimationAction()
        }
    }

    /// Finds a model relative to the launch folder or inside the app bundle
    /// (Contents/Resources). This lets the app open from Finder.
    private func resolveInitialGLBURL(_ path: String) -> URL {
        if path.hasPrefix("/") {
            return URL(fileURLWithPath: path)
        }
        let fileManager = FileManager.default
        let cwdCandidate = URL(fileURLWithPath: fileManager.currentDirectoryPath)
            .appendingPathComponent(path)
        if fileManager.fileExists(atPath: cwdCandidate.path) {
            return cwdCandidate
        }
        if let resourceURL = Bundle.main.resourceURL {
            let bundleCandidate = resourceURL.appendingPathComponent(path)
            if fileManager.fileExists(atPath: bundleCandidate.path) {
                return bundleCandidate
            }
        }
        return URL(fileURLWithPath: path)
    }

    func applicationWillTerminate(_ notification: Notification) {
        stopTimer()
        pendingMovieJob = nil
        movieExportCancellation?.cancel()
        if let previewDirectory = activeMoviePreviewDirectory {
            try? FileManager.default.removeItem(at: previewDirectory)
        }
        activeMoviePreviewDirectory = nil
        moviePreviewWindow?.close()
        moviePreviewWindow = nil
        twoDAnimationWindow?.stopForTermination()
        mcpBridge?.stop()
        mcpBridge = nil
        NotificationCenter.default.removeObserver(self)
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    /// Prompts when the 3D scene or 2D animation has unsaved changes.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if isDirty {
            let alert = NSAlert()
            alert.messageText = "Save changes before quitting?"
            alert.informativeText = "Your scene or project has unsaved changes."
            alert.alertStyle = .warning
            alert.addButton(withTitle: "Save")
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Don't Save")
            let response = alert.runModal()
            if response == .alertFirstButtonReturn {
                guard saveCurrentDocument(forceDialog: false) else { return .terminateCancel }
            } else if response == .alertSecondButtonReturn {
                return .terminateCancel
            }
        }
        if let editor = twoDAnimationWindow, editor.hasUnsavedChanges {
            let alert = NSAlert()
            alert.messageText = "Save changes to the 2D animation before quitting?"
            alert.informativeText = "Your 2D drawing and timeline edits have not been saved."
            alert.alertStyle = .warning
            alert.addButton(withTitle: "Save")
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Don't Save")
            let response = alert.runModal()
            if response == .alertFirstButtonReturn {
                return editor.saveForTermination() ? .terminateNow : .terminateCancel
            }
            if response == .alertSecondButtonReturn {
                return .terminateCancel
            }
        }
        return .terminateNow
    }

    // MARK: - MCP bridge

    private func startMCPBridge(attempt: Int = 0) {
        guard mcpBridge == nil else { return }
        let bridge = StudioBridgeServer { [weak self] request in
            guard let self else {
                return StudioBridgeResponse(id: request.id, error: "Toon Studio is shutting down.")
            }
            return await self.handleMCPRequest(request)
        }
        do {
            try bridge.start()
            mcpBridge = bridge
            statusMessage("Local MCP control is available")
        } catch StudioBridgeError.alreadyRunning where attempt < 20 {
            // After an in-app update, the old app may still hold the bridge
            // lock while it shuts down. Retry until it releases the lock.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.startMCPBridge(attempt: attempt + 1)
            }
        } catch {
            statusMessage("MCP bridge unavailable: \(error.localizedDescription)", isError: true)
        }
    }

    private func handleMCPRequest(_ request: StudioBridgeRequest) async -> StudioBridgeResponse {
        do {
            let arguments = try JSONSerialization.jsonObject(
                with: request.arguments,
                options: [.fragmentsAllowed]
            ) as? [String: Any] ?? [:]
            let value = try await executeMCPTool(request.tool, arguments: arguments)
            let data = try JSONSerialization.data(
                withJSONObject: value,
                options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed]
            )
            return StudioBridgeResponse(id: request.id, result: data)
        } catch {
            return StudioBridgeResponse(id: request.id, error: error.localizedDescription)
        }
    }

    private func executeMCPTool(_ tool: String, arguments: [String: Any]) async throws -> Any {
        if TwoDStudioSession.hostToolNames.contains(tool) {
            return try executeTwoDHostTool(tool, arguments: arguments)
        }
        if TwoDStudioSession.toolNames.contains(tool) {
            return try await executeTwoDMCPTool(tool, arguments: arguments)
        }
        if SceneEditTools.toolNames.contains(tool) {
            return try executeSceneEditTool(tool, arguments: arguments)
        }
        switch tool {
        case "studio_get_state":
            let twoDState: Any = twoDAnimationWindow.map {
                TwoDStudioSession(
                    document: $0.mcpDocument, documentURL: $0.mcpDocumentURL,
                    isDirty: $0.hasUnsavedChanges
                ).state()
            } ?? ["mode_2d": true, "open": false] as [String: Any]
            // AI clients call this first, so it answers with nothing open too.
            guard let document else {
                return [
                    "mode": "live", "document_open": false, "project_open": false,
                    "two_d": twoDState, "render": renderStatus(),
                ] as [String: Any]
            }
            let shots = episodeProject?.shots.enumerated().map { index, shot in
                [
                    "id": shot.id.uuidString,
                    "name": shot.name,
                    "index": index + 1,
                    "active": shot.id == activeShotID,
                ] as [String: Any]
            } ?? []
            return [
                "mode": "live",
                "document_open": true,
                "project_open": episodeProject != nil,
                "two_d": twoDState,
                "scene_name": document.name,
                "scene_path": currentSceneURL?.path as Any? ?? NSNull(),
                "project_name": episodeProject?.name as Any? ?? NSNull(),
                "active_shot_id": activeShotID?.uuidString as Any? ?? NSNull(),
                "shots": shots,
                "style": document.style.rawValue,
                "frame": timeline.currentFrame,
                "pose_frame": timeline.steppedCurrentFrame,
                "fps": document.fps,
                "start_frame": document.startFrame,
                "end_frame": document.endFrame,
                "step_size": document.stepSize,
                "objects": document.objects.map { ["id": $0.id.uuidString, "name": $0.name] },
                "characters": document.sceneCharacters.map { ["id": $0.id.uuidString, "name": $0.name] },
                "lights": document.lights.map { ["id": $0.id.uuidString, "name": $0.name] },
                "cameras": document.cameras.map { ["id": $0.id.uuidString, "name": $0.name] },
                "materials": document.materials.map(\.name),
                "render": renderStatus(),
            ] as [String: Any]

        case "studio_get_scene_document":
            guard let document else { throw StudioControlError("No scene is currently open.") }
            return try JSONSerialization.jsonObject(
                with: JSONEncoder().encode(document),
                options: [.fragmentsAllowed]
            )

        case "studio_replace_scene_document":
            guard let json = arguments["document_json"] as? String else {
                throw StudioControlError("document_json must be a JSON string.")
            }
            let replacement = try SceneDocument.decode(Data(json.utf8))
            let base = try replacement.loadBaseScene(relativeTo: currentSceneURL)
            pushUndo()
            let history = undoHistory
            applyDocument(replacement, base: base, url: currentSceneURL)
            undoHistory = history
            isDirty = true
            _ = storeActiveShotInProject()
            updateTitle()
            return ["updated": true, "scene_name": replacement.name]

        case "studio_open_scene":
            try requireDiscardConfirmation(arguments)
            let url = try requiredMCPURL("path", arguments)
            let loadedDocument: SceneDocument
            let base: Scene
            if url.pathExtension.lowercased() == "glb" {
                base = try GLBLoader.load(contentsOf: url)
                loadedDocument = SceneDocument(
                    importing: base,
                    name: base.name,
                    glbPath: url.path,
                    settings: RenderSettings(mode: .film)
                )
            } else if url.pathExtension.lowercased() == "toonscene" {
                loadedDocument = try SceneDocument.load(from: url)
                base = try loadedDocument.loadBaseScene(relativeTo: url)
            } else {
                throw StudioControlError("Open a .toonscene or .glb file.")
            }
            episodeProject = nil
            activeShotID = nil
            applyDocument(loadedDocument, base: base, url: url)
            return ["opened": url.path, "scene_name": loadedDocument.name]

        case "studio_open_project":
            try requireDiscardConfirmation(arguments)
            let url = try requiredMCPURL("path", arguments)
            let loadedProject = try EpisodeProject.load(from: url)
            guard let shot = loadedProject.shots.first else {
                throw StudioControlError("The project contains no shots.")
            }
            let base = try loadedProject.loadBaseScene(forShot: shot.id, relativeTo: url)
            episodeProject = loadedProject
            activeShotID = shot.id
            applyDocument(shot.sceneDocument, base: base, url: url)
            return ["opened": url.path, "project_name": loadedProject.name, "shot_id": shot.id.uuidString]

        case "studio_create_project":
            guard let document, let baseScene else {
                throw StudioControlError("Open a scene before creating a project.")
            }
            if episodeProject != nil,
               isDirty,
               (arguments["confirm_discard"] as? Bool) != true {
                throw StudioControlError("Creating a project will replace unsaved project changes. Pass confirm_discard=true.")
            }
            let url = try requiredMCPURL("path", arguments)
            guard url.pathExtension.lowercased() == "toonproj" else {
                throw StudioControlError("The project path must end in .toonproj.")
            }
            if FileManager.default.fileExists(atPath: url.path),
               (arguments["overwrite"] as? Bool) != true {
                throw StudioControlError("The destination already exists. Pass overwrite=true to replace it.")
            }
            let projectName = (arguments["name"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let shot = EpisodeShot(name: "Shot 01", sceneDocument: document)
            let project = EpisodeProject(
                name: projectName.flatMap { $0.isEmpty ? nil : $0 } ?? document.name,
                shots: [shot]
            )
            let packaged = try project.savePackaged(to: url, resolvingAssetsRelativeTo: currentSceneURL)
            guard let packagedShot = packaged.shots.first else {
                throw StudioControlError("Could not create the initial project shot.")
            }
            episodeProject = packaged
            activeShotID = packagedShot.id
            applyDocument(packagedShot.sceneDocument, base: baseScene, url: url)
            return ["created": url.path, "project_name": packaged.name, "shot_id": shot.id.uuidString]

        case "studio_save":
            if let path = arguments["path"] as? String {
                let url = try absoluteMCPURL(path)
                let expected = episodeProject == nil ? "toonscene" : "toonproj"
                guard url.pathExtension.lowercased() == expected else {
                    throw StudioControlError(
                        "Pass path ending in .\(expected); \(url.lastPathComponent) cannot hold this document.")
                }
                if var project = episodeProject {
                    guard let document, let activeShotID,
                          let index = project.shots.firstIndex(where: { $0.id == activeShotID }) else {
                        throw StudioControlError("The active project shot is unavailable.")
                    }
                    project.shots[index].sceneDocument = document
                    episodeProject = try project.savePackaged(
                        to: url,
                        resolvingAssetsRelativeTo: currentSceneURL
                    )
                    self.document = episodeProject?.shots[index].sceneDocument
                } else {
                    guard let document else { throw StudioControlError("No scene is currently open.") }
                    try document.save(to: url)
                }
                currentSceneURL = url
                isDirty = false
                refreshLibrary()
                updateTitle()
                return ["saved": url.path]
            }
            guard let currentSceneURL, !Self.isModelFile(currentSceneURL) else {
                throw StudioControlError("Provide path to save this unsaved scene or project.")
            }
            guard saveCurrentDocument(forceDialog: false) else {
                throw StudioControlError("The scene or project could not be saved.")
            }
            return ["saved": self.currentSceneURL?.path ?? ""]

        case "studio_list_shots":
            guard let project = episodeProject else {
                throw StudioControlError("Open an episode project first.")
            }
            return project.shots.enumerated().map { index, shot in
                [
                    "id": shot.id.uuidString,
                    "name": shot.name,
                    "index": index + 1,
                    "active": shot.id == activeShotID,
                    "start_frame": shot.sceneDocument.startFrame,
                    "end_frame": shot.sceneDocument.endFrame,
                ] as [String: Any]
            }

        case "studio_select_shot":
            let id = try requiredMCPUUID("shot_id", arguments)
            // Store first: the requested shot can be the active one.
            _ = storeActiveShotInProject()
            guard let currentProject = episodeProject,
                  let shot = currentProject.shots.first(where: { $0.id == id }) else {
                throw StudioControlError("The requested shot does not exist in the active project.")
            }
            let base = try baseSceneForShot(id, in: currentProject)
            activeShotID = id
            applyDocument(shot.sceneDocument, base: base, url: currentSceneURL)
            isDirty = true
            updateTitle()
            return ["selected_shot_id": id.uuidString, "name": shot.name]

        case "studio_manage_shot":
            try manageShotFromMCP(arguments)
            return ["shots": try await executeMCPTool("studio_list_shots", arguments: [:])]

        case "studio_set_timeline":
            try setTimelineFromMCP(arguments)
            return [
                "frame": timeline.currentFrame,
                "pose_frame": timeline.steppedCurrentFrame,
                "start_frame": timeline.startFrame,
                "end_frame": timeline.endFrame,
                "step_size": timeline.stepSize,
            ]

        case "studio_import_asset":
            try importAssetFromMCP(at: requiredMCPURL("path", arguments))
            return ["imported": (arguments["path"] as? String) ?? ""]

        case "studio_render_frame":
            return try renderFrameFromMCP(arguments)

        case "studio_start_render":
            let scope = try requiredMCPString("scope", arguments)
            let shots: [RenderQueueShot]
            if scope == "current_shot" {
                guard let document else { throw StudioControlError("No scene is currently open.") }
                if episodeProject != nil, !storeActiveShotInProject() {
                    throw StudioControlError("Could not store the active shot.")
                }
                let name = episodeProject?.shots.first(where: { $0.id == activeShotID })?.name ?? document.name
                shots = [RenderQueueShot(name: name, document: document, sourceURL: currentSceneURL)]
            } else if scope == "project" {
                guard episodeProject != nil, storeActiveShotInProject(),
                      let project = self.episodeProject else {
                    throw StudioControlError("Open or create an episode project before rendering all shots.")
                }
                shots = project.shots.map {
                    RenderQueueShot(name: $0.name, document: $0.sceneDocument, sourceURL: currentSceneURL)
                }
            } else {
                throw StudioControlError("scope must be current_shot or project.")
            }
            guard startRenderQueue(shots: shots), let outputURL = renderQueueOutputURL else {
                throw StudioControlError("Could not start the render queue.")
            }
            return [
                "state": renderQueueState,
                "output_path": outputURL.path,
                "total_frames": renderQueueTotalFrames,
            ]

        case "studio_render_status":
            return renderStatus()

        case "studio_export_movie":
            return try exportMovieFromMCP(arguments)

        case "studio_undo", "studio_redo":
            let redo = tool == "studio_redo"
            guard document != nil else { throw StudioControlError("No scene is currently open.") }
            guard stepUndoHistory(redo: redo) else {
                throw StudioControlError("Nothing to \(redo ? "redo" : "undo").")
            }
            _ = storeActiveShotInProject()
            return [
                "done": redo ? "redo" : "undo",
                "can_undo": undoHistory.canUndo, "can_redo": undoHistory.canRedo,
            ]

        case "studio_cancel_render":
            if movieExportCancellation != nil, !movieJobIsPreview {
                cancelMovieExport()
                return ["state": "cancelling"]
            }
            guard renderQueueCancellation != nil else {
                throw StudioControlError("There is no active render queue.")
            }
            cancelRenderQueue()
            return ["state": renderQueueState]

        case "studio_set_view":
            switch try requiredMCPString("action", arguments) {
            case "reset":
                resetView()
            case "toggle_shot_camera":
                toggleCameraView()
            default:
                throw StudioControlError("View action must be reset or toggle_shot_camera.")
            }
            return ["look_through_shot_camera": lookThroughCamera]

        default:
            throw StudioControlError("Unknown studio tool: \(tool)")
        }
    }

    /// 3D editing tools: the same ToonCore edits the headless server runs,
    /// applied to the open scene with undo.
    private func executeSceneEditTool(_ tool: String, arguments: [String: Any]) throws -> Any {
        switch tool {
        case "studio_guide":
            return try SceneEditTools.guide(topic: arguments["topic"] as? String)
        case "studio_list_textures":
            return SceneEditTools.listTextures(arguments)
        case "studio_list_library":
            return SceneEditTools.library(
                folders: propLibraryFolders(), query: arguments["query"] as? String)
        case "studio_movie_timeline":
            guard storeActiveShotInProject(), var project = episodeProject else {
                throw StudioControlError("Open or create an episode project first.")
            }
            let result = try SceneEditTools.movieTimeline(arguments, project: &project)
            if !SceneEditTools.isReadOnly(tool: tool, arguments: arguments) {
                // The assembly window keeps its own copy of the cut and
                // would write it back over this edit.
                movieAssemblyWindow?.close()
                movieAssemblyWindow = nil
                episodeProject = project
                markDirty()
                invalidateMoviePreview()
            }
            return result
        default:
            guard var document, let baseScene else {
                throw StudioControlError("No scene is currently open.")
            }
            let result = try SceneEditTools.execute(
                tool: tool, arguments: arguments, document: &document,
                base: baseScene, frame: timeline.steppedCurrentFrame)
            if !SceneEditTools.isReadOnly(tool: tool, arguments: arguments) {
                pushUndo()
                applyAnimationDocument(document)
                _ = storeActiveShotInProject()
            }
            return result
        }
    }

    private func executeTwoDHostTool(_ tool: String, arguments: [String: Any]) throws -> Any {
        guard let editor = twoDAnimationWindow else {
            throw StudioControlError("No 2D document is open in Toon Studio.")
        }
        if tool == "studio_2d_transport" {
            let action = (arguments["action"] as? String) ?? "status"
            guard let state = editor.performMCPTransport(
                action: action, frame: (arguments["frame"] as? NSNumber)?.intValue) else {
                throw StudioControlError("action must be status, play, stop or seek; seek needs frame.")
            }
            return state
        }
        let redo = tool == "studio_2d_redo"
        guard editor.performMCPHistory(redo: redo) else {
            throw StudioControlError("Nothing to \(redo ? "redo" : "undo").")
        }
        return ["done": redo ? "redo" : "undo"]
    }

    /// Live 2D cel tools: the same ToonCore session logic the headless
    /// executor runs, applied to the open 2D window (created on
    /// create/open/build_scene). The session runs on a copy first, so a
    /// failed tool leaves the window untouched.
    private func executeTwoDMCPTool(_ tool: String, arguments: [String: Any]) async throws -> Any {
        let createsDocument = [
            "studio_2d_create", "studio_2d_open", "studio_2d_build_scene",
            // Fulfill can open the request's scene file itself.
            "studio_2d_copilot_fulfill",
        ].contains(tool)
        // Copilot list/get are pure file reads; they work with no 2D
        // window open so an AI can check for pending requests first.
        let copilotFileTool = TwoDStudioSession.documentFreeToolNames.contains(tool)

        if tool == "studio_2d_get_state", twoDAnimationWindow == nil {
            return ["mode": "live", "mode_2d": true, "open": false]
        }
        if !createsDocument, !copilotFileTool, twoDAnimationWindow == nil {
            throw StudioControlError(
                "No 2D document is open in Toon Studio. Call studio_2d_create, studio_2d_open or studio_2d_build_scene first."
            )
        }
        // Starting a 2D production replaces the 3D scene; protect unsaved
        // 3D work the same way the New Project picker does.
        if createsDocument, twoDAnimationWindow == nil, isDirty,
           (arguments["confirm_discard"] as? Bool) != true {
            throw StudioControlError(
                "Starting a 2D production will replace unsaved 3D changes. Pass confirm_discard=true."
            )
        }

        var session: TwoDStudioSession
        if let editor = twoDAnimationWindow {
            session = TwoDStudioSession(
                document: editor.mcpDocument,
                documentURL: editor.mcpDocumentURL,
                isDirty: editor.hasUnsavedChanges
            )
        } else {
            session = TwoDStudioSession()
        }
        // Look-pipeline media tools extract/render off the main actor so
        // the window stays responsive; the session copy comes back with
        // the result and is applied below like any other MCP edit.
        var result: Any
        let sessionCopy = session
        let sourceEditor = twoDAnimationWindow
        if TwoDLookToolRunner.toolNames.contains(tool) {
            let outcome = try await Task.detached {
                var working = sessionCopy
                let media = try await TwoDLookToolRunner.run(
                    tool: tool, arguments: arguments, session: &working)
                return (media, working)
            }.value
            if let media = outcome.0 {
                session = outcome.1
                result = media
            } else {
                // Import/export without a path: the core session plans it.
                result = try session.execute(tool: tool, arguments: arguments)
            }
            // The window stayed usable while this ran. Never put a result
            // built on the old scene over newer edits.
            if session.document != sessionCopy.document,
               twoDAnimationWindow !== sourceEditor
                || twoDAnimationWindow?.mcpDocument != sessionCopy.document {
                throw StudioControlError(
                    "The 2D scene changed while \(tool) was running, so its result was not applied. Run it again.")
            }
        } else {
            result = try session.execute(tool: tool, arguments: arguments)
        }

        // Reads and exports leave the window alone (playback, selection,
        // window order and any edits made meanwhile).
        let sessionChanged = createsDocument
            || session.document != sessionCopy.document
            || session.documentURL != sessionCopy.documentURL
            || session.isDirty != sessionCopy.isDirty
        if let editor = twoDAnimationWindow {
            if sessionChanged, let document = session.document {
                editor.applyMCPDocument(
                    document, url: session.documentURL, isDirty: session.isDirty
                )
            }
        } else if sessionChanged, let document = session.document {
            let editor = TwoDAnimationWindow(
                document: document, documentURL: session.documentURL
            )
            editor.onClose = { [weak self] in
                guard let self else { return }
                self.twoDAnimationWindow = nil
                if !self.isClosing2DForReplacement, self.window?.isVisible != true {
                    DispatchQueue.main.async { NSApp.terminate(nil) }
                }
            }
            editor.onNewProject = { [weak self] in self?.startNewProjectAction() }
            editor.onShowTemplate = { [weak self] in self?.showGlassLungTemplate() }
            editor.onShowMCP = { [weak self] in self?.showMCPServerPanel() }
            editor.meshSceneImporter = { [weak self] url in
                self?.placeGeneratedMesh(at: url) ?? false
            }
            twoDAnimationWindow = editor
            clear3DSceneFor2DProduction()
            editor.applyMCPDocument(
                document, url: session.documentURL, isDirty: session.isDirty
            )
            editor.show()
        }
        if tool == "studio_2d_get_state", var state = result as? [String: Any] {
            state["mode"] = "live"
            result = state
        }
        return result
    }

    private func requireDiscardConfirmation(_ arguments: [String: Any]) throws {
        if isDirty, (arguments["confirm_discard"] as? Bool) != true {
            throw StudioControlError("Unsaved changes exist. Save them or pass confirm_discard=true.")
        }
    }

    private func requiredMCPURL(_ key: String, _ arguments: [String: Any]) throws -> URL {
        try absoluteMCPURL(requiredMCPString(key, arguments))
    }

    private func absoluteMCPURL(_ path: String) throws -> URL {
        guard path.hasPrefix("/") else { throw StudioControlError("File paths must be absolute.") }
        return URL(fileURLWithPath: path).standardizedFileURL
    }

    private func requiredMCPString(_ key: String, _ arguments: [String: Any]) throws -> String {
        guard let value = arguments[key] as? String, !value.isEmpty else {
            throw StudioControlError("Missing required string argument '\(key)'.")
        }
        return value
    }

    private func requiredMCPUUID(_ key: String, _ arguments: [String: Any]) throws -> UUID {
        guard let value = arguments[key] as? String, let id = UUID(uuidString: value) else {
            throw StudioControlError("Argument '\(key)' must be a UUID.")
        }
        return id
    }

    private func baseSceneForShot(_ id: UUID, in project: EpisodeProject) throws -> Scene {
        if let currentSceneURL {
            return try project.loadBaseScene(forShot: id, relativeTo: currentSceneURL)
        }
        guard let baseScene else { throw StudioControlError("No scene is currently open.") }
        return baseScene
    }

    private func renderStatus() -> [String: Any] {
        [
            "state": renderQueueState,
            "completed_frames": renderQueueCompletedFrames,
            "total_frames": renderQueueTotalFrames,
            "output_path": renderQueueOutputURL?.path as Any? ?? NSNull(),
            "error": renderQueueError as Any? ?? NSNull(),
        ]
    }

    private func exportMovieFromMCP(_ arguments: [String: Any]) throws -> [String: Any] {
        guard renderQueueCancellation == nil, movieExportCancellation == nil else {
            throw StudioControlError("A render, preview or movie export is already running. Read studio_render_status, or stop it with studio_cancel_render.")
        }
        guard storeActiveShotInProject(), let project = episodeProject, currentSceneURL != nil else {
            throw StudioControlError("Open or create an episode project first.")
        }
        let outputURL = try requiredMCPURL("output_path", arguments)
        guard outputURL.pathExtension.lowercased() == "mov" else {
            throw StudioControlError("output_path must end in .mov.")
        }
        let overwrite = (arguments["overwrite"] as? Bool) == true
        guard overwrite || !FileManager.default.fileExists(atPath: outputURL.path) else {
            throw StudioControlError("The movie already exists. Pass overwrite=true to replace it.")
        }
        let movieTimeline = project.movieTimeline ?? MovieTimeline(project: project)
        let total = try MovieJob.frameCount(project: project, timeline: movieTimeline)
        startMovieJob(
            timeline: movieTimeline, to: outputURL, overwrite: overwrite,
            isPreview: false, previewDirectory: nil, fromAITool: true)
        guard movieExportCancellation != nil else {
            throw StudioControlError("Could not start the movie export.")
        }
        renderQueueState = "running"
        renderQueueCompletedFrames = 0
        renderQueueTotalFrames = total
        renderQueueOutputURL = outputURL
        renderQueueError = nil
        return ["state": "running", "output_path": outputURL.path, "total_frames": total]
    }

    private func manageShotFromMCP(_ arguments: [String: Any]) throws {
        _ = storeActiveShotInProject()
        guard var project = episodeProject, let document else {
            throw StudioControlError("Open an episode project first.")
        }
        let action = try requiredMCPString("action", arguments)
        switch action {
        case "add":
            let name = (arguments["name"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let shot = project.addShot(
                name: name.flatMap { $0.isEmpty ? nil : $0 } ?? String(format: "Shot %02d", project.shots.count + 1),
                sceneDocument: document
            )
            episodeProject = project
            activeShotID = shot.id
        case "rename":
            let id = try requiredMCPUUID("shot_id", arguments)
            guard project.renameShot(id, to: try requiredMCPString("name", arguments)) else {
                throw StudioControlError("The shot could not be renamed.")
            }
            episodeProject = project
        case "duplicate":
            let id = try requiredMCPUUID("shot_id", arguments)
            guard let copy = project.duplicateShot(id) else {
                throw StudioControlError("The shot could not be duplicated.")
            }
            let base = try baseSceneForShot(copy.id, in: project)
            episodeProject = project
            activeShotID = copy.id
            // The copied shot is often not the open one, so show the copy.
            // Otherwise the next save writes the old shot over it.
            applyDocument(copy.sceneDocument, base: base, url: currentSceneURL)
        case "delete":
            guard (arguments["confirm"] as? Bool) == true else {
                throw StudioControlError("Deleting a shot requires confirm=true.")
            }
            let id = try requiredMCPUUID("shot_id", arguments)
            guard project.shots.count > 1,
                  let index = project.shots.firstIndex(where: { $0.id == id }) else {
                throw StudioControlError("The shot does not exist, or it is the project's last shot.")
            }
            let replacement = project.shots[index == 0 ? 1 : index - 1]
            let base = try baseSceneForShot(replacement.id, in: project)
            _ = project.removeShot(id)
            episodeProject = project
            activeShotID = replacement.id
            applyDocument(replacement.sceneDocument, base: base, url: currentSceneURL)
        default:
            throw StudioControlError("Unsupported shot action: \(action)")
        }
        isDirty = true
        updateTitle()
    }

    private func setTimelineFromMCP(_ arguments: [String: Any]) throws {
        guard var document else { throw StudioControlError("No scene is currently open.") }
        if let value = arguments["fps"] as? Double { document.fps = value }
        if let value = arguments["start_frame"] as? Int { document.startFrame = value }
        if let value = arguments["end_frame"] as? Int { document.endFrame = value }
        if let value = arguments["step_size"] as? Int { document.stepSize = value }
        if let value = arguments["step_offset"] as? Int { document.stepOffset = value }
        document = try SceneDocument.decode(JSONEncoder().encode(document))
        let frame = arguments["frame"] as? Int ?? timeline.currentFrame
        // Moving the playhead alone is not an edit.
        if ["fps", "start_frame", "end_frame", "step_size", "step_offset"]
            .contains(where: { arguments[$0] != nil }) {
            pushUndo()
        }
        timeline = makeTimeline(for: document, currentFrame: frame)
        applyAnimationDocument(document)
        _ = storeActiveShotInProject()
    }

    /// Places a generated .glb into the open 3D scene, or opens it as a new
    /// 3D scene when no 3D scene is open (for example from the 2D Copilot panel).
    @discardableResult
    func placeGeneratedMesh(at url: URL) -> Bool {
        let extra: Scene
        do {
            extra = try GLBLoader.load(contentsOf: url)
        } catch {
            presentError("Could not load model", error.localizedDescription)
            return false
        }
        if var doc = document, var base = baseScene {
            pushUndo()
            let name = url.deletingPathExtension().lastPathComponent
            let added = doc.addAsset(
                from: extra,
                baseScene: &base,
                name: name,
                glbPath: url.path,
                placement: camera.target
            )
            baseScene = base
            let evaluated = doc.evaluated(atFrame: timeline.steppedCurrentFrame)
            document = evaluated
            editorPanel?.baseScene = base
            editorPanel?.skeletons = base.skeletons
            editorPanel?.document = evaluated
            if let characterID = added.characterID {
                editorPanel?.select(row: .character(characterID))
            } else if let objectID = added.objectIDs.first {
                editorPanel?.select(row: .object(objectID))
            }
            _ = installRenderScene(evaluated)
            markDirty()
            _ = storeActiveShotInProject()
            updateLabels()
            updateTimelineView()
            renderView?.needsDisplay = true
            statusMessage("Added generated model '\(name)'")
            return true
        }
        // No 3D scene open: close the 2D window and open the GLB as a new 3D scene.
        if let editor = twoDAnimationWindow {
            isClosing2DForReplacement = true
            let closed = editor.closeForReplacement()
            isClosing2DForReplacement = false
            guard closed else { return false }
        }
        let doc = SceneDocument(
            importing: extra, name: extra.name, glbPath: url.path)
        episodeProject = nil
        activeShotID = nil
        applyDocument(doc, base: extra, url: nil)
        isDirty = true
        updateTitle()
        showMainWindow()
        statusMessage("Opened generated model '\(url.lastPathComponent)'")
        return true
    }

    private func importAssetFromMCP(at url: URL) throws {
        guard url.pathExtension.lowercased() == "glb",
              var document,
              var baseScene else {
            throw StudioControlError("Import requires an open scene and a .glb file.")
        }
        let assetURL = StudioWorkspace.importAsset(url)
        let extra = try GLBLoader.load(contentsOf: assetURL)
        pushUndo()
        let name = assetURL.deletingPathExtension().lastPathComponent
        let added = document.addAsset(
            from: extra,
            baseScene: &baseScene,
            name: name,
            glbPath: assetURL.path,
            placement: camera.target
        )
        self.baseScene = baseScene
        let evaluated = document.evaluated(atFrame: timeline.steppedCurrentFrame)
        self.document = evaluated
        editorPanel?.baseScene = baseScene
        editorPanel?.skeletons = baseScene.skeletons
        editorPanel?.document = evaluated
        if let characterID = added.characterID {
            editorPanel?.select(row: .character(characterID))
        } else if let objectID = added.objectIDs.first {
            editorPanel?.select(row: .object(objectID))
        }
        _ = installRenderScene(evaluated)
        markDirty()
        _ = storeActiveShotInProject()
        updateLabels()
        updateTimelineView()
        renderView?.needsDisplay = true
    }

    private func renderFrameFromMCP(_ arguments: [String: Any]) throws -> [String: Any] {
        guard let document, let baseScene else {
            throw StudioControlError("No scene is currently open.")
        }
        let frame = arguments["frame"] as? Int ?? timeline.currentFrame
        let frameTimeline = makeTimeline(for: document, currentFrame: frame)
        let evaluated = document.evaluated(atFrame: frameTimeline.steppedCurrentFrame)
        let animator = StopMotionAnimator(enabled: options.animationEnabled && evaluated.animationEnabled)
        let scene = animator.animatedScene(
            evaluated.makeScene(base: baseScene),
            time: frameTimeline.steppedCurrentTime
        )
        let outputURL: URL
        if let path = arguments["output_path"] as? String {
            outputURL = try absoluteMCPURL(path)
        } else {
            outputURL = renderOutputDirectory().appendingPathComponent(String(format: "frame_%04ld.png", frame))
        }
        if FileManager.default.fileExists(atPath: outputURL.path),
           (arguments["overwrite"] as? Bool) != true {
            throw StudioControlError("The output PNG already exists. Pass overwrite=true to replace it.")
        }
        try FrameExporter.writePNG(
            scene: scene,
            camera: evaluated.shotCamera(sceneCenter: baseScene.bounds.center),
            width: evaluated.width,
            height: evaluated.height,
            to: outputURL,
            settings: evaluated.renderSettings(atFrame: frameTimeline.steppedCurrentFrame)
        )
        return FramePreview.fields(pngAt: outputURL).merging([
            "frame": frame, "pose_frame": frameTimeline.steppedCurrentFrame, "output_path": outputURL.path,
        ]) { $1 }
    }

    // MARK: - Menu

    private func installMenu() {
        let mainMenu = NSMenu()

        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appItem.submenu = appMenu

        let about = NSMenuItem(title: "About Toon Studio", action: #selector(showAbout), keyEquivalent: "")
        about.target = self
        appMenu.addItem(about)
        appMenu.addItem(.separator())

        let checkUpdates = NSMenuItem(title: "Check for Updates…", action: #selector(checkForUpdatesAction), keyEquivalent: "u")
        checkUpdates.target = self
        appMenu.addItem(checkUpdates)

        let installFromFolder = NSMenuItem(title: "Install Update from Folder…", action: #selector(installUpdateFromFolderAction), keyEquivalent: "")
        installFromFolder.target = self
        appMenu.addItem(installFromFolder)

        let mcpServer = NSMenuItem(title: "MCP Server…", action: #selector(showMCPServerPanel), keyEquivalent: "m")
        mcpServer.keyEquivalentModifierMask = [.command, .shift]
        mcpServer.target = self
        appMenu.addItem(mcpServer)

        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Toon Studio", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let fileItem = NSMenuItem()
        mainMenu.addItem(fileItem)
        let fileMenu = NSMenu(title: "File")
        fileItem.submenu = fileMenu

        let startNewProject = NSMenuItem(
            title: "New Project…",
            action: #selector(startNewProjectAction),
            keyEquivalent: "n"
        )
        startNewProject.target = self
        fileMenu.addItem(startNewProject)

        let newAnimeProject = NSMenuItem(
            title: "New 2D Anime Project…",
            action: #selector(showGlassLungTemplate),
            keyEquivalent: "n"
        )
        newAnimeProject.keyEquivalentModifierMask = [.command, .option]
        newAnimeProject.target = self
        fileMenu.addItem(newAnimeProject)

        fileMenu.addItem(.separator())

        let open = NSMenuItem(title: "Open Scene…", action: #selector(openScene), keyEquivalent: "o")
        open.target = self
        fileMenu.addItem(open)

        let save = NSMenuItem(title: "Save", action: #selector(saveScene), keyEquivalent: "s")
        save.target = self
        fileMenu.addItem(save)

        let saveAs = NSMenuItem(title: "Save As…", action: #selector(saveSceneAs), keyEquivalent: "s")
        saveAs.keyEquivalentModifierMask = [.command, .shift]
        saveAs.target = self
        fileMenu.addItem(saveAs)

        fileMenu.addItem(.separator())

        let openProject = NSMenuItem(title: "Open Project…", action: #selector(openProject), keyEquivalent: "")
        openProject.keyEquivalent = "o"
        openProject.keyEquivalentModifierMask = [.command, .shift]
        openProject.target = self
        fileMenu.addItem(openProject)

        let newProject = NSMenuItem(
            title: "New Project from Current Scene…",
            action: #selector(createProjectFromCurrentScene),
            keyEquivalent: ""
        )
        newProject.keyEquivalent = "n"
        newProject.keyEquivalentModifierMask = [.command, .shift]
        newProject.target = self
        fileMenu.addItem(newProject)

        fileMenu.addItem(.separator())

        let revealStudio = NSMenuItem(
            title: "Reveal Studio Folder",
            action: #selector(revealStudioFolder),
            keyEquivalent: ""
        )
        revealStudio.target = self
        fileMenu.addItem(revealStudio)

        fileMenu.addItem(.separator())

        let close = NSMenuItem(title: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileMenu.addItem(close)

        let projectItem = NSMenuItem()
        mainMenu.addItem(projectItem)
        let projectMenu = NSMenu(title: "Project")
        projectItem.submenu = projectMenu

        let importShot = NSMenuItem(title: "Import Scene as Shot…", action: #selector(importSceneAsShot), keyEquivalent: "")
        importShot.target = self
        projectMenu.addItem(importShot)

        let addShot = NSMenuItem(title: "Add Current Scene as Shot", action: #selector(addCurrentShot), keyEquivalent: "")
        addShot.target = self
        projectMenu.addItem(addShot)

        let renameShot = NSMenuItem(title: "Rename Current Shot…", action: #selector(renameCurrentShot), keyEquivalent: "")
        renameShot.target = self
        projectMenu.addItem(renameShot)

        let duplicateShot = NSMenuItem(title: "Duplicate Current Shot", action: #selector(duplicateCurrentShot), keyEquivalent: "")
        duplicateShot.target = self
        projectMenu.addItem(duplicateShot)

        let deleteShot = NSMenuItem(title: "Delete Current Shot…", action: #selector(deleteCurrentShot), keyEquivalent: "")
        deleteShot.target = self
        projectMenu.addItem(deleteShot)

        projectMenu.addItem(.separator())

        let previousShot = NSMenuItem(title: "Previous Shot", action: #selector(previousShot), keyEquivalent: "")
        previousShot.target = self
        projectMenu.addItem(previousShot)

        let nextShot = NSMenuItem(title: "Next Shot", action: #selector(nextShot), keyEquivalent: "")
        nextShot.target = self
        projectMenu.addItem(nextShot)

        projectMenu.addItem(.separator())

        let movieAssembly = NSMenuItem(
            title: "Movie Assembly…",
            action: #selector(openMovieAssembly),
            keyEquivalent: ""
        )
        movieAssembly.target = self
        projectMenu.addItem(movieAssembly)

        let renderItem = NSMenuItem()
        mainMenu.addItem(renderItem)
        let renderMenu = NSMenu(title: "Render")
        renderItem.submenu = renderMenu

        let renderFrame = NSMenuItem(
            title: "Render Current Frame",
            action: #selector(renderCurrentFrame),
            keyEquivalent: "r"
        )
        renderFrame.target = self
        renderMenu.addItem(renderFrame)

        let renderCurrentRange = NSMenuItem(
            title: "Render Current Shot Range…",
            action: #selector(renderCurrentShotSequence),
            keyEquivalent: "r"
        )
        renderCurrentRange.keyEquivalentModifierMask = [.command, .shift]
        renderCurrentRange.target = self
        renderMenu.addItem(renderCurrentRange)

        let renderAllRanges = NSMenuItem(
            title: "Render All Project Shots…",
            action: #selector(renderAllProjectShots),
            keyEquivalent: "r"
        )
        renderAllRanges.keyEquivalentModifierMask = [.command, .option, .shift]
        renderAllRanges.target = self
        renderMenu.addItem(renderAllRanges)

        renderMenu.addItem(.separator())

        let showOutputFolder = NSMenuItem(
            title: "Show Output Folder",
            action: #selector(showRenderOutputFolder),
            keyEquivalent: ""
        )
        showOutputFolder.target = self
        renderMenu.addItem(showOutputFolder)

        let editItem = NSMenuItem()
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: "Edit")
        editItem.submenu = editMenu

        let undo = NSMenuItem(title: "Undo", action: #selector(undoAction), keyEquivalent: "z")
        undo.target = self
        editMenu.addItem(undo)

        let redo = NSMenuItem(title: "Redo", action: #selector(redoAction), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        redo.target = self
        editMenu.addItem(redo)

        let viewItem = NSMenuItem()
        mainMenu.addItem(viewItem)
        let viewMenu = NSMenu(title: "View")
        viewItem.submenu = viewMenu

        let cameraView = NSMenuItem(
            title: "Look Through Shot Camera",
            action: #selector(toggleCameraView),
            keyEquivalent: ""
        )
        cameraView.target = self
        cameraViewMenuItem = cameraView
        viewMenu.addItem(cameraView)

        let frameShot = NSMenuItem(
            title: "Frame Shot Camera from View",
            action: #selector(frameShotAction),
            keyEquivalent: ""
        )
        frameShot.target = self
        viewMenu.addItem(frameShot)

        viewMenu.addItem(.separator())

        let resetViewItem = NSMenuItem(title: "Reset Free View", action: #selector(resetView), keyEquivalent: "")
        resetViewItem.target = self
        viewMenu.addItem(resetViewItem)

        viewMenu.addItem(.separator())

        let audioPanelItem = NSMenuItem(
            title: "Toggle 2D Audio Panel",
            action: #selector(toggleTwoDAudioPanel),
            keyEquivalent: ""
        )
        audioPanelItem.target = self
        viewMenu.addItem(audioPanelItem)

        let animationItem = NSMenuItem()
        mainMenu.addItem(animationItem)
        let animationMenu = NSMenu(title: "Animation")
        animationItem.submenu = animationMenu

        let playPause = NSMenuItem(title: "Play / Pause", action: #selector(togglePlayback), keyEquivalent: " ")
        playPause.keyEquivalentModifierMask = []
        playPause.target = self
        animationMenu.addItem(playPause)

        let stepBackwardItem = NSMenuItem(title: "Step Backward", action: #selector(stepBackward), keyEquivalent: "")
        stepBackwardItem.target = self
        animationMenu.addItem(stepBackwardItem)

        let stepForwardItem = NSMenuItem(title: "Step Forward", action: #selector(stepForward), keyEquivalent: "")
        stepForwardItem.target = self
        animationMenu.addItem(stepForwardItem)

        let start = NSMenuItem(title: "Go to Start", action: #selector(jumpToStart), keyEquivalent: "")
        start.target = self
        animationMenu.addItem(start)

        let end = NSMenuItem(title: "Go to End", action: #selector(jumpToEnd), keyEquivalent: "")
        end.target = self
        animationMenu.addItem(end)

        animationMenu.addItem(.separator())

        let addKey = NSMenuItem(title: "Add Key", action: #selector(addKeyframeAction), keyEquivalent: "k")
        addKey.keyEquivalentModifierMask = [.command]
        addKey.target = self
        animationMenu.addItem(addKey)

        let capturePose = NSMenuItem(title: "Capture Pose", action: #selector(capturePoseAction), keyEquivalent: "p")
        capturePose.keyEquivalentModifierMask = [.command, .shift]
        capturePose.target = self
        animationMenu.addItem(capturePose)

        let removeKey = NSMenuItem(title: "Remove Key", action: #selector(removeKeyframeAction), keyEquivalent: "k")
        removeKey.keyEquivalentModifierMask = [.command, .shift]
        removeKey.target = self
        animationMenu.addItem(removeKey)

        animationMenu.addItem(.separator())

        let clear = NSMenuItem(title: "Clear Timeline", action: #selector(clearTimelineAction), keyEquivalent: "")
        clear.target = self
        animationMenu.addItem(clear)

        animationMenu.addItem(.separator())

        let constant = NSMenuItem(title: "Keys at Playhead: Constant (Hold)", action: #selector(setKeysConstantAction), keyEquivalent: "")
        constant.target = self
        animationMenu.addItem(constant)

        let linear = NSMenuItem(title: "Keys at Playhead: Linear", action: #selector(setKeysLinearAction), keyEquivalent: "")
        linear.target = self
        animationMenu.addItem(linear)

        let ease = NSMenuItem(title: "Keys at Playhead: Ease", action: #selector(setKeysEaseAction), keyEquivalent: "")
        ease.target = self
        animationMenu.addItem(ease)

        let windowItem = NSMenuItem()
        mainMenu.addItem(windowItem)
        let windowMenu = NSMenu(title: "Window")
        windowItem.submenu = windowMenu

        let shadersWindow = NSMenuItem(
            title: "Shaders…",
            action: #selector(showShadersWindow),
            keyEquivalent: ""
        )
        shadersWindow.target = self
        windowMenu.addItem(shadersWindow)
        let puppetWindowItem = NSMenuItem(
            title: "Puppet Creator…",
            action: #selector(showPuppetWindow),
            keyEquivalent: ""
        )
        puppetWindowItem.target = self
        windowMenu.addItem(puppetWindowItem)
        windowMenu.addItem(.separator())

        let minimize = NSMenuItem(
            title: "Minimize",
            action: #selector(NSWindow.performMiniaturize(_:)),
            keyEquivalent: "m"
        )
        windowMenu.addItem(minimize)

        let zoom = NSMenuItem(title: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenu.addItem(zoom)

        let helpItem = NSMenuItem()
        mainMenu.addItem(helpItem)
        let helpMenu = NSMenu(title: "Help")
        helpItem.submenu = helpMenu

        let guide = NSMenuItem(
            title: "Toon Studio Guide",
            action: #selector(showHelpGuide),
            keyEquivalent: "?"
        )
        guide.keyEquivalentModifierMask = [.command, .shift]
        guide.target = self
        helpMenu.addItem(guide)

        let template = NSMenuItem(
            title: "Glass Lung Template",
            action: #selector(showGlassLungTemplate),
            keyEquivalent: ""
        )
        template.target = self
        helpMenu.addItem(template)

        let copilot = NSMenuItem(
            title: "AI Copilot",
            action: #selector(showCopilotPanel),
            keyEquivalent: ""
        )
        copilot.target = self
        helpMenu.addItem(copilot)

        let helpMCP = NSMenuItem(
            title: "MCP Server…",
            action: #selector(showMCPServerPanel),
            keyEquivalent: ""
        )
        helpMCP.target = self
        helpMenu.addItem(helpMCP)
        NSApplication.shared.helpMenu = helpMenu

        NSApplication.shared.mainMenu = mainMenu
    }

    // MARK: - Window

    private func makeToolbarRow(_ views: [NSView]) -> NSStackView {
        StudioTheme.row(views)
    }

    private func makeToolbarSeparator() -> NSView {
        StudioTheme.toolbarSeparator()
    }

    private func labeledControl(_ title: String, _ control: NSView) -> NSStackView {
        let row = StudioTheme.row([StudioTheme.fieldLabel(title), control], spacing: StudioTheme.spacingXS)
        row.setHuggingPriority(.required, for: .horizontal)
        return row
    }

    private func buildWindow(device: MTLDevice, renderer: MetalRenderer, document: SceneDocument) {
        let toolbar = NSStackView()
        toolbar.orientation = .vertical
        toolbar.alignment = .leading
        toolbar.spacing = StudioTheme.spacingS
        toolbar.translatesAutoresizingMaskIntoConstraints = false

        func toolButton(_ title: String, symbol: String, _ action: Selector) -> NSButton {
            let button = ThemedButton(title: "", target: self, action: action)
            StudioTheme.configureIconOnly(button, symbol: symbol, toolTip: title)
            return button
        }

        let newProjectButton = ThemedButton(title: "", target: self, action: #selector(startNewProjectAction))
        StudioTheme.configureIconOnly(
            newProjectButton, symbol: "plus.square.on.square",
            toolTip: "New Project — start a new 2D or 3D production (Cmd+N)", as: .primary)

        let openButton = toolButton("Open Scene… (Cmd+O)", symbol: "folder", #selector(openScene))
        let saveButton = toolButton("Save (Cmd+S)", symbol: "square.and.arrow.down", #selector(saveScene))

        let previousShotButton = toolButton("Previous Shot", symbol: "chevron.left", #selector(previousShot))
        self.previousShotButton = previousShotButton
        let nextShotButton = toolButton("Next Shot", symbol: "chevron.right", #selector(nextShot))
        self.nextShotButton = nextShotButton
        let shotPositionLabel = NSTextField(labelWithString: "Standalone Scene")
        shotPositionLabel.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        shotPositionLabel.textColor = StudioTheme.textSecondary
        shotPositionLabel.lineBreakMode = .byTruncatingMiddle
        shotPositionLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 130).isActive = true
        self.shotPositionLabel = shotPositionLabel

        let addKeyButton = toolButton("Add Key (Cmd+K)", symbol: "plus", #selector(addKeyframeAction))
        let removeKeyButton = toolButton("Remove Key (Cmd+Shift+K)", symbol: "minus", #selector(removeKeyframeAction))
        let capturePoseButton = toolButton("Capture Pose (Cmd+Shift+P)", symbol: "figure.stand", #selector(capturePoseAction))
        let cameraButton = toolButton("Look Through Shot Camera", symbol: "camera", #selector(toggleCameraView))
        cameraButton.setButtonType(.pushOnPushOff)
        self.cameraButton = cameraButton
        let frameShotButton = toolButton("Frame Shot Camera from View", symbol: "viewfinder", #selector(frameShotAction))
        let shadersButton = toolButton("Shaders — stack shaders on the 3D frame", symbol: "camera.filters", #selector(showShadersWindow))
        let renderFrameButton = toolButton("Render Current Frame (Cmd+R)", symbol: "photo", #selector(renderCurrentFrame))
        let renderRangeButton = toolButton("Render Current Shot Range (Cmd+Shift+R)", symbol: "film", #selector(renderCurrentShotSequence))

        // Icon-only transform modes; hover names each segment.
        let modeControl = NSSegmentedControl(
            images: [
                StudioTheme.symbolImage("cursorarrow", accessibilityDescription: "Select") ?? NSImage(),
                StudioTheme.symbolImage(
                    "arrow.up.and.down.and.arrow.left.and.right",
                    accessibilityDescription: "Move") ?? NSImage(),
                StudioTheme.symbolImage("rotate.right", accessibilityDescription: "Rotate") ?? NSImage(),
            ],
            trackingMode: .selectOne,
            target: self,
            action: #selector(transformModeChanged(_:))
        )
        modeControl.selectedSegment = 0
        for (segment, name) in ["Select", "Move", "Rotate"].enumerated() {
            modeControl.setWidth(36, forSegment: segment)
            modeControl.setToolTip("\(name) mode", forSegment: segment)
        }
        modeControl.toolTip = "Transform mode for the selected object"
        StudioTheme.styleSegmented(modeControl)
        self.modeControl = modeControl

        let interpolationPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        StudioTheme.stylePopup(interpolationPopup)
        interpolationPopup.toolTip = "Keyframe interpolation"
        interpolationPopup.addItems(withTitles: KeyInterpolation.allCases.map(\.displayName))
        interpolationPopup.selectItem(at: KeyInterpolation.allCases.firstIndex(of: preferredInterpolation) ?? 0)
        interpolationPopup.target = self
        interpolationPopup.action = #selector(interpolationChanged(_:))
        interpolationPopup.widthAnchor.constraint(equalToConstant: 112).isActive = true
        self.interpolationPopup = interpolationPopup

        let titleLabel = NSTextField(labelWithString: "")
        titleLabel.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        titleLabel.textColor = StudioTheme.textSecondary
        titleLabel.lineBreakMode = .byTruncatingMiddle
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.setContentHuggingPriority(.required, for: .horizontal)
        self.titleLabel = titleLabel

        let versionLabel = NSTextField(labelWithString: "v\(ToonStudioVersion.version)")
        versionLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        versionLabel.textColor = StudioTheme.textTertiary
        versionLabel.toolTip = "\(ToonStudioVersion.name) \(ToonStudioVersion.version) (build \(ToonStudioVersion.build))"
        self.versionLabel = versionLabel

        let spacer = NSView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        spacer.setContentCompressionResistancePriority(.init(1), for: .horizontal)

        let helpButton = ThemedButton(title: "", target: self, action: #selector(showHelpGuide))
        StudioTheme.configureIconOnly(
            helpButton, symbol: "questionmark.circle",
            toolTip: "Help — how to use Toon Studio (Cmd+Shift+?)")

        let titleRow = makeToolbarRow([
            newProjectButton, openButton, saveButton, makeToolbarSeparator(),
            previousShotButton, shotPositionLabel, nextShotButton, makeToolbarSeparator(),
            cameraButton, frameShotButton, makeToolbarSeparator(), modeControl,
            spacer, titleLabel, helpButton, versionLabel,
        ])
        titleRow.distribution = .fill
        let actionRow = makeToolbarRow([
            addKeyButton, removeKeyButton, capturePoseButton, makeToolbarSeparator(),
            labeledControl("Interp", interpolationPopup), makeToolbarSeparator(),
            shadersButton, renderFrameButton, renderRangeButton,
        ])
        toolbar.addArrangedSubview(titleRow)
        toolbar.addArrangedSubview(actionRow)
        NSLayoutConstraint.activate([
            titleRow.widthAnchor.constraint(equalTo: toolbar.widthAnchor),
            actionRow.widthAnchor.constraint(equalTo: toolbar.widthAnchor),
        ])
        updateProjectToolbarState()

        // Sidebar
        let panel = SceneEditorPanel()
        panel.skeletons = baseScene?.skeletons ?? []
        panel.baseScene = baseScene
        panel.document = document
        panel.translatesAutoresizingMaskIntoConstraints = false
        panel.onChange = { [weak self] newDocument, cameraAffected in
            self?.editorDidChange(newDocument, cameraAffected: cameraAffected)
        }
        panel.onSelectionChanged = { [weak self] _ in
            self?.updateTimelineView()
        }
        panel.onCapturePose = { [weak self] characterID in
            self?.capturePose(characterID: characterID)
        }
        panel.onCaptureObjectRigPose = { [weak self] objectID in
            self?.captureObjectRigPose(objectID: objectID)
        }
        panel.onCreateRig = { [weak self] objectID in
            self?.createRig(objectID: objectID)
        }
        panel.onError = { [weak self] message in
            self?.statusMessage(message, isError: true)
        }
        panel.onAddPropLibraryItem = { [weak self] url in
            self?.addGLB(at: url)
        }
        panel.onImportGLBRequested = { [weak self] in
            self?.importGLB()
        }
        panel.onRefreshLibrary = { [weak self] in
            self?.refreshLibrary()
        }
        editorPanel = panel
        refreshLibrary()
        if let character = document.sceneCharacters.first {
            panel.select(row: .character(character.id))
        }

        // Render preview
        let view = RenderView(frame: NSRect(x: 0, y: 0, width: 1060, height: 640), device: device)
        view.translatesAutoresizingMaskIntoConstraints = false
        view.delegate = self
        view.colorPixelFormat = .bgra8Unorm
        view.depthStencilPixelFormat = .depth32Float
        view.clearColor = renderer.clearColor
        view.clearDepth = 1.0
        view.isPaused = true
        view.enableSetNeedsDisplay = true
        view.framebufferOnly = true
        view.autoResizeDrawable = true
        view.onPointerDown = { [weak self] point in
            self?.viewportMouseDown(point)
        }
        view.onPointerDrag = { [weak self] point, deltaX, deltaY in
            self?.viewportMouseDragged(point, deltaX: deltaX, deltaY: deltaY)
        }
        view.onPointerUp = { [weak self] point in
            self?.viewportMouseUp(point)
        }
        view.onZoom = { [weak self] delta in
            guard let self = self else { return }
            if self.lookThroughCamera {
                // Zoom the free view only; the shot camera keeps its lens.
                return
            }
            self.camera.zoom(by: exp(-delta * 0.02))
            self.renderView?.needsDisplay = true
        }
        renderView = view

        // Timeline strip
        let timelineContainer = NSView()
        timelineContainer.translatesAutoresizingMaskIntoConstraints = false
        timelineContainer.wantsLayer = true
        timelineContainer.layer?.backgroundColor = StudioTheme.panel.cgColor
        timelineContainer.layer?.borderColor = StudioTheme.hairline.cgColor
        timelineContainer.layer?.borderWidth = 1
        timelineContainer.heightAnchor.constraint(equalToConstant: 138).isActive = true

        func transportButton(
            _ title: String, symbol: String, _ action: Selector,
            kind: StudioTheme.ButtonKind = .icon
        ) -> ThemedButton {
            let button = ThemedButton(title: "", target: self, action: action)
            StudioTheme.configureIconOnly(button, symbol: symbol, toolTip: title, as: kind)
            return button
        }
        let jumpStart = transportButton("Jump to Start Frame", symbol: "backward.end.fill", #selector(jumpToStart))
        let back = transportButton("Step One Frame Back", symbol: "chevron.left", #selector(stepBackward))
        let play = transportButton(
            "Play (Space)", symbol: "play.fill", #selector(togglePlayback), kind: .primary)
        let forward = transportButton("Step One Frame Forward", symbol: "chevron.right", #selector(stepForward))
        let jumpEnd = transportButton("Jump to End Frame", symbol: "forward.end.fill", #selector(jumpToEnd))
        playButton = play

        let frameTitle = NSTextField(labelWithString: "Frame")
        frameTitle.font = StudioTheme.smallFont
        frameTitle.textColor = StudioTheme.textSecondary
        let frameField = NSTextField(string: "0")
        frameField.identifier = NSUserInterfaceItemIdentifier("tl.frame")
        StudioTheme.styleField(frameField)
        frameField.translatesAutoresizingMaskIntoConstraints = false
        frameField.widthAnchor.constraint(equalToConstant: 48).isActive = true
        frameField.target = self
        frameField.action = #selector(timelineFieldAction(_:))
        self.frameField = frameField

        let frameCountLabel = NSTextField(labelWithString: "of 24")
        frameCountLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        frameCountLabel.textColor = StudioTheme.textSecondary
        self.frameCountLabel = frameCountLabel

        let frameInfoLabel = NSTextField(labelWithString: "")
        frameInfoLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        frameInfoLabel.textColor = StudioTheme.textTertiary
        frameInfoLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        self.frameInfoLabel = frameInfoLabel

        let startTitle = NSTextField(labelWithString: "Start")
        startTitle.font = StudioTheme.smallFont
        startTitle.textColor = StudioTheme.textSecondary
        let startField = NSTextField(string: "0")
        startField.identifier = NSUserInterfaceItemIdentifier("tl.start")
        StudioTheme.styleField(startField)
        startField.translatesAutoresizingMaskIntoConstraints = false
        startField.widthAnchor.constraint(equalToConstant: 44).isActive = true
        startField.target = self
        startField.action = #selector(timelineFieldAction(_:))
        self.startField = startField

        let endTitle = NSTextField(labelWithString: "End")
        endTitle.font = StudioTheme.smallFont
        endTitle.textColor = StudioTheme.textSecondary
        let endField = NSTextField(string: "23")
        endField.identifier = NSUserInterfaceItemIdentifier("tl.end")
        StudioTheme.styleField(endField)
        endField.translatesAutoresizingMaskIntoConstraints = false
        endField.widthAnchor.constraint(equalToConstant: 44).isActive = true
        endField.target = self
        endField.action = #selector(timelineFieldAction(_:))
        self.endField = endField

        let stepTitle = NSTextField(labelWithString: "Step")
        stepTitle.font = StudioTheme.smallFont
        stepTitle.textColor = StudioTheme.textSecondary
        let stepPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        StudioTheme.stylePopup(stepPopup)
        stepPopup.toolTip = "Hold each pose for 1 or 2 frames"
        stepPopup.addItems(withTitles: ["On 1s", "On 2s"])
        stepPopup.target = self
        stepPopup.action = #selector(stepChanged(_:))
        stepPopup.widthAnchor.constraint(equalToConstant: 84).isActive = true
        self.stepPopup = stepPopup

        let render = transportButton(
            "Render Frame (Cmd+R)", symbol: "photo", #selector(renderCurrentFrame))
        let reset = transportButton(
            "Reset View", symbol: "arrow.counterclockwise", #selector(resetView))

        let statusText = NSTextField(labelWithString: "Click a mesh to select. Drag to orbit in Select mode; drag the selection in Move or Rotate mode.")
        statusText.font = StudioTheme.smallFont
        statusText.textColor = StudioTheme.textSecondary
        statusText.lineBreakMode = .byTruncatingTail
        statusText.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        statusText.setContentHuggingPriority(.defaultLow, for: .horizontal)
        self.statusLabel = statusText

        let controls = makeToolbarRow([
            jumpStart, back, play, forward, jumpEnd, makeToolbarSeparator(),
            frameTitle, frameField, frameCountLabel, frameInfoLabel, makeToolbarSeparator(),
            startTitle, startField, endTitle, endField, stepTitle, stepPopup, makeToolbarSeparator(),
            render, reset, statusText,
        ])

        let canvas = TimelineView()
        canvas.translatesAutoresizingMaskIntoConstraints = false
        canvas.onSeek = { [weak self] frame in
            self?.seekToFrame(frame)
        }
        canvas.setContentHuggingPriority(.defaultLow, for: .vertical)
        timelineView = canvas

        timelineContainer.addSubview(controls)
        timelineContainer.addSubview(canvas)
        NSLayoutConstraint.activate([
            controls.topAnchor.constraint(equalTo: timelineContainer.topAnchor, constant: 8),
            controls.leadingAnchor.constraint(equalTo: timelineContainer.leadingAnchor, constant: 12),
            controls.trailingAnchor.constraint(equalTo: timelineContainer.trailingAnchor, constant: -12),
            canvas.topAnchor.constraint(equalTo: controls.bottomAnchor),
            canvas.leadingAnchor.constraint(equalTo: timelineContainer.leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: timelineContainer.trailingAnchor),
            canvas.bottomAnchor.constraint(equalTo: timelineContainer.bottomAnchor),
            canvas.heightAnchor.constraint(equalToConstant: 82),
        ])

        let root = NSView(frame: NSRect(x: 0, y: 0, width: 1400, height: 880))
        root.wantsLayer = true
        root.layer?.backgroundColor = StudioTheme.background.cgColor
        let toolbarBar = StudioTheme.card(wrapping: toolbar, padding: StudioTheme.spacingM)
        root.addSubview(toolbarBar)
        root.addSubview(panel)
        root.addSubview(view)
        root.addSubview(timelineContainer)
        NSLayoutConstraint.activate([
            toolbarBar.topAnchor.constraint(equalTo: root.topAnchor, constant: StudioTheme.spacingM),
            toolbarBar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: StudioTheme.spacingM),
            toolbarBar.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -StudioTheme.spacingM),

            panel.topAnchor.constraint(equalTo: toolbarBar.bottomAnchor, constant: StudioTheme.spacingS),
            panel.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            panel.widthAnchor.constraint(equalToConstant: 340),
            panel.bottomAnchor.constraint(equalTo: timelineContainer.topAnchor),

            view.topAnchor.constraint(equalTo: toolbarBar.bottomAnchor, constant: StudioTheme.spacingS),
            view.leadingAnchor.constraint(equalTo: panel.trailingAnchor),
            view.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            view.bottomAnchor.constraint(equalTo: timelineContainer.topAnchor),

            timelineContainer.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            timelineContainer.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            timelineContainer.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1400, height: 880),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.contentView = root
        window.setContentSize(NSSize(width: 1400, height: 880))
        StudioTheme.apply(to: window)
        window.contentMinSize = NSSize(width: 1080, height: 660)
        window.center()
        window.makeKeyAndOrderFront(nil)
        _ = window.makeFirstResponder(view)
        self.window = window
        updateTitle()
    }

    private func presentFatalError(_ title: String, _ message: String) {
        FileHandle.standardError.write(Data("ToonRenderer: \(title): \(message)\n".utf8))
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .critical
        alert.addButton(withTitle: "Quit")
        alert.runModal()
        exit(1)
    }

    private func presentError(_ title: String, _ message: String) {
        statusMessage("\(title): \(message)", isError: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    private func statusMessage(_ text: String, isError: Bool = false) {
        statusLabel?.stringValue = text
        statusLabel?.textColor = isError ? .systemRed : StudioTheme.textSecondary
    }

    // MARK: - Document and evaluation

    private func makeOrbitCamera(doc: SceneDocument, base: Scene) -> OrbitCamera {
        doc.shotCamera(sceneCenter: base.bounds.center)
    }

    /// The camera used to draw the preview: the shot camera when the Camera
    /// button is on, otherwise the free orbit view.
    private func viewCamera() -> OrbitCamera {
        if lookThroughCamera, let doc = document, let base = baseScene {
            return doc.shotCamera(sceneCenter: base.bounds.center)
        }
        return camera
    }

    private func makeTimeline(for doc: SceneDocument, currentFrame: Int) -> Timeline {
        Timeline(
            fps: doc.fps,
            startFrame: doc.startFrame,
            endFrame: doc.endFrame,
            currentFrame: currentFrame,
            stepSize: doc.stepSize,
            stepOffset: doc.stepOffset
        )
    }

    /// Rebuilds the render scene, updates GPU buffers for skinned meshes and
    /// refreshes renderer settings. Returns the render scene.
    @discardableResult
    private func installRenderScene(_ doc: SceneDocument) -> Scene? {
        guard let base = baseScene, let renderer = renderer else { return nil }
        let renderScene = doc.makeScene(base: base)
        let meshCountChanged = renderer.scene.meshes.count != renderScene.meshes.count
        if !doc.sceneCharacters.isEmpty || meshCountChanged {
            do {
                try renderer.updateMeshes(renderScene.meshes)
            } catch {
                statusMessage("Could not update skinned meshes: \(error.localizedDescription)", isError: true)
            }
        }
        renderer.scene = renderScene
        renderer.settings = doc.renderSettings(atFrame: timeline.steppedCurrentFrame)
        renderView?.clearColor = renderer.clearColor
        refreshShadersWindow()
        return renderScene
    }

    private func applyDocument(_ newDocument: SceneDocument, base: Scene, url: URL?) {
        stopTimer()
        baseScene = base
        currentSceneURL = url
        timeline = makeTimeline(for: newDocument, currentFrame: 0)
        let evaluated = newDocument.evaluated(atFrame: timeline.steppedCurrentFrame)
        document = evaluated
        camera = makeOrbitCamera(doc: evaluated, base: base)
        lookThroughCamera = false
        if let cameraButton { StudioTheme.setSelected(false, on: cameraButton) }
        cameraButton?.toolTip = "Look Through Shot Camera"
            cameraButton?.setAccessibilityLabel("Look Through Shot Camera")
        cameraViewMenuItem?.state = .off
        undoHistory.clear()
        isDirty = false
        editorPanel?.skeletons = base.skeletons
        editorPanel?.baseScene = base
        editorPanel?.document = evaluated
        installRenderScene(evaluated)
        if let character = evaluated.sceneCharacters.first {
            editorPanel?.select(row: .character(character.id))
        }
        refreshLibrary()
        updateTitle()
        updateLabels()
        updateTimelineView()
        renderView?.needsDisplay = true
    }

    private func markDirty() {
        isDirty = true
        updateTitle()
    }

    private func pushUndo() {
        guard let doc = document, let base = baseScene else { return }
        undoHistory.record(EditorSnapshot(document: doc, baseScene: base))
    }

    @objc private func undoAction() {
        if let editor = twoDAnimationWindow, editor.isKeyWindow {
            editor.performUndo()
            return
        }
        guard document != nil, baseScene != nil else { return }
        statusMessage(stepUndoHistory(redo: false) ? "Undid the last edit" : "Nothing to undo")
    }

    @objc private func redoAction() {
        if let editor = twoDAnimationWindow, editor.isKeyWindow {
            editor.performRedo()
            return
        }
        guard document != nil, baseScene != nil else { return }
        statusMessage(stepUndoHistory(redo: true) ? "Redid the edit" : "Nothing to redo")
    }

    private func stepUndoHistory(redo: Bool) -> Bool {
        guard let document, let baseScene else { return false }
        let current = EditorSnapshot(document: document, baseScene: baseScene)
        guard let target = redo
            ? undoHistory.redo(current: current) : undoHistory.undo(current: current) else { return false }
        restore(target)
        return true
    }

    private func restore(_ snapshot: EditorSnapshot) {
        baseScene = snapshot.baseScene
        // The edit may have changed the frame rate, range or steps.
        timeline = makeTimeline(for: snapshot.document, currentFrame: timeline.currentFrame)
        let evaluated = snapshot.document.evaluated(atFrame: timeline.steppedCurrentFrame)
        document = evaluated
        editorPanel?.skeletons = snapshot.baseScene.skeletons
        editorPanel?.baseScene = snapshot.baseScene
        editorPanel?.document = evaluated
        installRenderScene(evaluated)
        markDirty()
        updateLabels()
        updateTimelineView()
        renderView?.needsDisplay = true
    }

    private func editorDidChange(_ newDocument: SceneDocument, cameraAffected: Bool) {
        guard let previous = document else { return }
        pushUndo()
        let poseFrame = timeline.steppedCurrentFrame
        let edited = newDocument.applyingEdits(
            from: previous,
            atFrame: poseFrame,
            interpolation: preferredInterpolation
        )
        document = edited
        installRenderScene(edited)
        if edited != newDocument {
            editorPanel?.document = edited
        }
        markDirty()
        updateLabels()
        updateTimelineView()
        renderView?.needsDisplay = true
    }

    /// Pushes a document edit that came from the timeline/key buttons.
    private func applyAnimationDocument(_ newDocument: SceneDocument) {
        let evaluated = newDocument.evaluated(atFrame: timeline.steppedCurrentFrame)
        let changed = evaluated != document
        document = evaluated
        installRenderScene(evaluated)
        if changed {
            editorPanel?.document = evaluated
        }
        markDirty()
        updateLabels()
        updateTimelineView()
        renderView?.needsDisplay = true
    }

    private func updateTitle() {
        guard let doc = document else { return }
        let fileName = URL(fileURLWithPath: doc.glbPath).lastPathComponent
        let displayName: String
        if let project = episodeProject,
           let activeShotID = activeShotID,
           let shot = project.shots.first(where: { $0.id == activeShotID }) {
            displayName = "\(project.name) — \(shot.name)"
        } else {
            displayName = doc.name
        }
        let dirtyMark = isDirty ? " •" : ""
        window?.title = "Toon Studio \(ToonStudioVersion.version) — \(displayName) [\(doc.style.rawValue)]\(dirtyMark)"
        window?.isDocumentEdited = isDirty
        titleLabel?.stringValue = "\(displayName) · \(fileName) · \(doc.objects.count) objects\(dirtyMark)"
        versionLabel?.stringValue = "v\(ToonStudioVersion.version)"
        updateProjectToolbarState()
    }

    private func updateProjectToolbarState() {
        guard let project = episodeProject,
              let activeShotID = activeShotID,
              let index = project.shots.firstIndex(where: { $0.id == activeShotID }) else {
            shotPositionLabel?.stringValue = "Standalone Scene"
            shotPositionLabel?.toolTip = "This scene is not part of an episode project"
            previousShotButton?.isEnabled = false
            nextShotButton?.isEnabled = false
            return
        }

        let shot = project.shots[index]
        shotPositionLabel?.stringValue = "\(index + 1) of \(project.shots.count): \(shot.name)"
        shotPositionLabel?.toolTip = "\(project.name) — \(shot.name)"
        previousShotButton?.isEnabled = index > 0
        nextShotButton?.isEnabled = index + 1 < project.shots.count
    }

    private func selectedTargetID() -> UUID? {
        guard let selection = editorPanel?.currentSelection else { return nil }
        switch selection {
        case .character(let id): return id
        case .object(let id): return id
        case .light(let id): return id
        case .camera(let id): return id
        }
    }

    // MARK: - File actions

    /// Asks to save when there are unsaved changes. Returns false to cancel.
    private func confirmDiscardIfNeeded() -> Bool {
        guard isDirty else { return true }
        let alert = NSAlert()
        alert.messageText = "Save changes before continuing?"
        alert.informativeText = "Your scene or project has unsaved changes."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Don't Save")
        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            return saveCurrentDocument(forceDialog: false)
        }
        if response == .alertSecondButtonReturn {
            return false
        }
        return true
    }

    @objc private func openScene() {
        guard confirmDiscardIfNeeded() else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [UTType(filenameExtension: "toonscene") ?? .json, .json]
        StudioWorkspace.prepare(panel, folder: StudioWorkspace.scenesURL)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let doc = try SceneDocument.load(from: url)
            let base = try doc.loadBaseScene(relativeTo: url)
            episodeProject = nil
            activeShotID = nil
            applyDocument(doc, base: base, url: url)
            showMainWindow()
            statusMessage("Opened \(url.lastPathComponent)")
        } catch {
            presentError("Could not open scene", error.localizedDescription)
        }
    }

    @objc private func startNewProjectAction() {
        let alert = NSAlert()
        alert.messageText = "Start a New Project"
        alert.informativeText = "Choose the type of production to start. "
            + "2D Anime opens the Glass Lung episode template/guide."
        alert.alertStyle = .informational
        alert.addButton(withTitle: "2D Anime Project…")
        alert.addButton(withTitle: "2D Production")
        alert.addButton(withTitle: "3D Production")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            showGlassLungTemplate()
        case .alertSecondButtonReturn:
            new2DAnimationAction()
        case .alertThirdButtonReturn:
            startNew3DProject()
        default:
            break
        }
    }

    private func startNew3DProject() {
        guard confirmDiscardIfNeeded() else { return }
        let url = resolveInitialGLBURL(Self.default3DModelPath)
        let base: Scene
        let doc: SceneDocument
        do {
            base = try GLBLoader.load(contentsOf: url)
            doc = makeDefaultSceneDocument(
                from: base, glbPath: Self.default3DModelPath, style: .film)
        } catch {
            presentError("Could not start 3D production", error.localizedDescription)
            return
        }
        if let editor = twoDAnimationWindow {
            isClosing2DForReplacement = true
            let closed = editor.closeForReplacement()
            isClosing2DForReplacement = false
            guard closed else { return }
        }
        let shot = EpisodeShot(name: "Shot 01", sceneDocument: doc)
        let project = EpisodeProject(name: "Untitled 3D Production", shots: [shot])
        episodeProject = project
        activeShotID = shot.id
        applyDocument(doc, base: base, url: nil)
        isDirty = true
        updateTitle()
        showMainWindow()
        statusMessage("Started a new 3D production")
    }

    private func showMainWindow() {
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func makeDefaultSceneDocument(
        from base: Scene, glbPath: String? = nil, style: RenderStyle? = nil
    ) -> SceneDocument {
        let settings = RenderSettings(
            mode: style ?? options.style, clay: ClayStyle(), toon: ToonStyle())
        var doc = SceneDocument(
            importing: base,
            name: base.name,
            glbPath: glbPath ?? options.glbPath,
            settings: settings
        )
        doc.fps = options.fps
        doc.startFrame = options.startFrame
        doc.endFrame = options.endFrame
        doc.stepSize = options.stepSize
        doc.stepOffset = options.stepOffset
        doc.animationEnabled = options.animationEnabled
        doc.dofEnabled = options.dofEnabled
        doc.fstop = options.fstop
        doc.width = options.width
        doc.height = options.height
        return doc
    }

    @objc private func new2DAnimationAction() {
        guard confirmDiscardIfNeeded() else { return }
        let editor: TwoDAnimationWindow
        if let existing = twoDAnimationWindow {
            guard existing.startNewDocument() else { return }
            editor = existing
        } else {
            editor = TwoDAnimationWindow()
            editor.onClose = { [weak self] in
                guard let self else { return }
                self.twoDAnimationWindow = nil
                if !self.isClosing2DForReplacement, self.window?.isVisible != true {
                    DispatchQueue.main.async { NSApp.terminate(nil) }
                }
            }
            editor.onNewProject = { [weak self] in self?.startNewProjectAction() }
            editor.onShowTemplate = { [weak self] in self?.showGlassLungTemplate() }
            editor.onShowMCP = { [weak self] in self?.showMCPServerPanel() }
            editor.meshSceneImporter = { [weak self] url in
                self?.placeGeneratedMesh(at: url) ?? false
            }
            twoDAnimationWindow = editor
        }
        clear3DSceneFor2DProduction()
        editor.show()
    }

    /// A 2D production replaces the current 3D scene: cancel pending 3D jobs,
    /// close 3D preview panels, clear the scene state and hide the 3D window.
    private func clear3DSceneFor2DProduction() {
        stopTimer()
        pendingMovieJob = nil
        if renderQueueCancellation != nil {
            cancelRenderQueue()
        }
        renderQueueWindow?.orderOut(nil)
        renderQueueWindow = nil
        renderQueueStatus = nil
        renderQueueProgress = nil
        renderQueueCancelButton = nil
        movieExportCancellation?.cancel()
        moviePreviewWindow?.close()
        moviePreviewWindow = nil
        movieAssemblyWindow?.close()
        movieAssemblyWindow = nil
        shadersWindow?.close()
        shadersWindow = nil
        shaderPreviewExporter = nil
        document = nil
        baseScene = nil
        currentSceneURL = nil
        episodeProject = nil
        activeShotID = nil
        timeline = Timeline()
        undoHistory.clear()
        isDirty = false
        dragTarget = nil
        editorPanel?.document = nil
        editorPanel?.baseScene = nil
        editorPanel?.skeletons = []
        window?.title = "Toon Studio \(ToonStudioVersion.version)"
        window?.isDocumentEdited = false
        window?.orderOut(nil)
    }

    @objc private func openProject() {
        guard confirmDiscardIfNeeded() else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [UTType(filenameExtension: "toonproj") ?? .json]
        StudioWorkspace.prepare(panel, folder: StudioWorkspace.projectsURL)
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let project = try EpisodeProject.load(from: url)
            guard let firstShot = project.shots.first else {
                throw EpisodeProjectError.invalidProject("project has no shots")
            }
            let base = try project.loadBaseScene(forShot: firstShot.id, relativeTo: url)
            episodeProject = project
            activeShotID = firstShot.id
            applyDocument(firstShot.sceneDocument, base: base, url: url)
            showMainWindow()
            statusMessage("Opened project '\(project.name)' — \(firstShot.name)")
        } catch {
            presentError("Could not open project", error.localizedDescription)
        }
    }

    @objc private func createProjectFromCurrentScene() {
        guard confirmDiscardIfNeeded(), let doc = document else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "toonproj") ?? .json]
        panel.nameFieldStringValue = "\(doc.name).toonproj"
        StudioWorkspace.prepare(panel, folder: StudioWorkspace.projectsURL)
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let shot = EpisodeShot(name: "Shot 01", sceneDocument: doc)
        let project = EpisodeProject(name: doc.name, shots: [shot])
        do {
            let packaged = try project.savePackaged(to: url, resolvingAssetsRelativeTo: currentSceneURL)
            episodeProject = packaged
            activeShotID = shot.id
            if let packagedDocument = packaged.shots.first(where: { $0.id == shot.id })?.sceneDocument {
                document = packagedDocument
                editorPanel?.document = packagedDocument
            }
            currentSceneURL = url
            isDirty = false
            refreshLibrary()
            updateTitle()
            statusMessage("Created project '\(packaged.name)' with packaged shot assets")
        } catch {
            presentError("Could not create project", error.localizedDescription)
        }
    }

    @objc private func saveScene() {
        if let editor = twoDAnimationWindow, editor.isKeyWindow {
            _ = editor.saveFromMenu()
            return
        }
        _ = saveCurrentDocument(forceDialog: false)
    }

    @objc private func saveSceneAs() {
        if let editor = twoDAnimationWindow, editor.isKeyWindow {
            _ = editor.saveFromMenu(forceDialog: true)
            return
        }
        _ = saveCurrentDocument(forceDialog: true)
    }

    @discardableResult
    private func saveCurrentDocument(forceDialog: Bool) -> Bool {
        if episodeProject != nil {
            return saveProject(forceDialog: forceDialog)
        }
        return saveDocument(forceDialog: forceDialog)
    }

    @discardableResult
    private func saveProject(forceDialog: Bool) -> Bool {
        guard var project = episodeProject,
              let activeShotID = activeShotID,
              let document = document,
              let shotIndex = project.shots.firstIndex(where: { $0.id == activeShotID }) else {
            return false
        }
        project.shots[shotIndex].sceneDocument = document

        var targetURL = currentSceneURL
        if forceDialog || targetURL == nil {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [UTType(filenameExtension: "toonproj") ?? .json]
            if let currentURL = currentSceneURL {
                panel.directoryURL = currentURL.deletingLastPathComponent()
                panel.nameFieldStringValue = currentURL.lastPathComponent
            } else {
                StudioWorkspace.prepare(panel, folder: StudioWorkspace.projectsURL)
                panel.nameFieldStringValue = "\(project.name).toonproj"
            }
            guard panel.runModal() == .OK, let url = panel.url else { return false }
            targetURL = url
        }
        guard let url = targetURL else { return false }

        do {
            let packaged = try project.savePackaged(to: url, resolvingAssetsRelativeTo: currentSceneURL)
            episodeProject = packaged
            if let packagedDocument = packaged.shots.first(where: { $0.id == activeShotID })?.sceneDocument {
                self.document = packagedDocument
                editorPanel?.document = packagedDocument
            }
            currentSceneURL = url
            isDirty = false
            refreshLibrary()
            updateTitle()
            statusMessage("Saved project '\(packaged.name)' to \(url.path)")
            return true
        } catch {
            presentError("Could not save project", error.localizedDescription)
            return false
        }
    }

    private func storeActiveShotInProject() -> Bool {
        guard var project = episodeProject,
              let activeShotID = activeShotID,
              let document = document,
              let index = project.shots.firstIndex(where: { $0.id == activeShotID }) else {
            return false
        }
        project.shots[index].sceneDocument = document
        episodeProject = project
        return true
    }

    private func switchToShot(_ shotID: UUID) {
        guard shotID != activeShotID,
              let project = episodeProject,
              let shot = project.shots.first(where: { $0.id == shotID }) else {
            return
        }
        _ = storeActiveShotInProject()
        guard let updatedProject = episodeProject else { return }
        let base: Scene
        if let projectURL = currentSceneURL {
            do {
                base = try updatedProject.loadBaseScene(forShot: shotID, relativeTo: projectURL)
            } catch {
                presentError("Could not open shot", error.localizedDescription)
                return
            }
        } else if let currentBase = baseScene {
            base = currentBase
        } else {
            return
        }
        activeShotID = shotID
        applyDocument(shot.sceneDocument, base: base, url: currentSceneURL)
        isDirty = true
        updateTitle()
        statusMessage("Switched to shot '\(shot.name)'")
    }

    @objc private func addCurrentShot() {
        guard storeActiveShotInProject(), var project = episodeProject, let document = document else {
            statusMessage("Open or create an episode project first.", isError: true)
            return
        }
        let shot = project.addShot(
            name: String(format: "Shot %02d", project.shots.count + 1),
            sceneDocument: document
        )
        episodeProject = project
        activeShotID = shot.id
        isDirty = true
        updateTitle()
        statusMessage("Added shot '\(shot.name)'")
    }

    @objc private func importSceneAsShot() {
        guard storeActiveShotInProject(),
              var project = episodeProject,
              let projectURL = currentSceneURL else {
            statusMessage("Save or open an episode project before importing a shot.", isError: true)
            return
        }

        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [
            UTType(filenameExtension: "toonscene") ?? .json,
            UTType(filenameExtension: "glb") ?? .data,
        ]
        StudioWorkspace.prepare(panel, folder: StudioWorkspace.scenesURL)
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let importedDocument: SceneDocument
            let importedBase: Scene
            if url.pathExtension.lowercased() == "toonscene" {
                let sourceDocument = try SceneDocument.load(from: url)
                importedBase = try sourceDocument.loadBaseScene(relativeTo: url)
                importedDocument = absoluteResourceReferences(in: sourceDocument, relativeTo: url)
            } else {
                let assetURL = StudioWorkspace.importAsset(url)
                importedBase = try GLBLoader.load(contentsOf: assetURL)
                importedDocument = SceneDocument(
                    importing: importedBase,
                    name: importedBase.name,
                    glbPath: assetURL.standardizedFileURL.path,
                    settings: RenderSettings(mode: .film)
                )
            }

            let shotName = importedDocument.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? url.deletingPathExtension().lastPathComponent
                : importedDocument.name
            let shot = project.addShot(name: shotName, sceneDocument: importedDocument)
            episodeProject = project
            activeShotID = shot.id
            applyDocument(importedDocument, base: importedBase, url: projectURL)
            isDirty = true
            updateTitle()
            statusMessage("Imported '\(shot.name)' as a new shot")
        } catch {
            presentError("Could not import shot", error.localizedDescription)
        }
    }

    private func absoluteResourceReferences(in source: SceneDocument, relativeTo url: URL) -> SceneDocument {
        var result = source
        result.glbPath = source.resolveGLBURL(relativeTo: url).standardizedFileURL.path
        if var assets = source.assets {
            for index in assets.indices {
                assets[index].glbPath = source
                    .resolveResourceURL(assets[index].glbPath, relativeTo: url)
                    .standardizedFileURL.path
            }
            result.assets = assets
        }
        return result
    }

    @objc private func renameCurrentShot() {
        guard var project = episodeProject,
              let activeShotID = activeShotID,
              let shot = project.shots.first(where: { $0.id == activeShotID }) else {
            statusMessage("Open a project and select a shot first.", isError: true)
            return
        }

        let nameField = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        nameField.stringValue = shot.name
        let alert = NSAlert()
        alert.messageText = "Rename Shot"
        alert.accessoryView = nameField
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        guard project.renameShot(activeShotID, to: nameField.stringValue) else {
            statusMessage("Shot name cannot be empty.", isError: true)
            return
        }
        episodeProject = project
        isDirty = true
        updateTitle()
        statusMessage("Renamed shot to '\(nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines))'")
    }

    @objc private func duplicateCurrentShot() {
        guard storeActiveShotInProject(), var project = episodeProject,
              let activeShotID = activeShotID,
              let copy = project.duplicateShot(activeShotID) else {
            statusMessage("Open a project and select a shot first.", isError: true)
            return
        }
        episodeProject = project
        self.activeShotID = copy.id
        isDirty = true
        updateTitle()
        statusMessage("Duplicated shot as '\(copy.name)'")
    }

    @objc private func deleteCurrentShot() {
        guard var project = episodeProject,
              let activeShotID = activeShotID,
              let index = project.shots.firstIndex(where: { $0.id == activeShotID }) else {
            statusMessage("Open a project and select a shot first.", isError: true)
            return
        }
        guard project.shots.count > 1 else {
            statusMessage("A project must keep at least one shot.", isError: true)
            return
        }

        let alert = NSAlert()
        alert.messageText = "Delete shot '\(project.shots[index].name)'?"
        alert.informativeText = "This removes the shot from the project. Its GLB files are left untouched."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Delete Shot")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let replacementIndex = index == 0 ? 1 : index - 1
        let replacement = project.shots[replacementIndex]
        let base: Scene
        if let projectURL = currentSceneURL {
            do {
                base = try project.loadBaseScene(forShot: replacement.id, relativeTo: projectURL)
            } catch {
                presentError("Could not open replacement shot", error.localizedDescription)
                return
            }
        } else if let currentBase = baseScene {
            base = currentBase
        } else {
            return
        }

        _ = project.removeShot(activeShotID)
        episodeProject = project
        self.activeShotID = replacement.id
        applyDocument(replacement.sceneDocument, base: base, url: currentSceneURL)
        isDirty = true
        updateTitle()
        statusMessage("Deleted shot; now viewing '\(replacement.name)'")
    }

    @objc private func previousShot() {
        guard let project = episodeProject, let activeShotID = activeShotID,
              let index = project.shots.firstIndex(where: { $0.id == activeShotID }),
              index > 0 else {
            statusMessage("There is no previous shot.", isError: true)
            return
        }
        switchToShot(project.shots[index - 1].id)
    }

    @objc private func nextShot() {
        guard let project = episodeProject, let activeShotID = activeShotID,
              let index = project.shots.firstIndex(where: { $0.id == activeShotID }),
              index + 1 < project.shots.count else {
            statusMessage("There is no next shot.", isError: true)
            return
        }
        switchToShot(project.shots[index + 1].id)
    }

    /// Saves to the current `.toonscene` when there is one, otherwise shows
    /// the save dialog. Returns true when the file was written.
    @discardableResult
    private func saveDocument(forceDialog: Bool) -> Bool {
        guard let doc = document else { return false }
        // A scene opened from a .glb needs its own file: saving over the
        // model would destroy it.
        var targetURL = currentSceneURL.flatMap { Self.isModelFile($0) ? nil : $0 }
        if forceDialog || targetURL == nil {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [UTType(filenameExtension: "toonscene") ?? .json]
            if let currentURL = currentSceneURL {
                panel.directoryURL = currentURL.deletingLastPathComponent()
                panel.nameFieldStringValue = Self.isModelFile(currentURL)
                    ? "\(doc.name).toonscene" : currentURL.lastPathComponent
            } else {
                StudioWorkspace.prepare(panel, folder: StudioWorkspace.scenesURL)
                panel.nameFieldStringValue = "\(doc.name).toonscene"
            }
            guard panel.runModal() == .OK, let url = panel.url else { return false }
            targetURL = url
        }
        guard let url = targetURL else { return false }
        do {
            try doc.save(to: url)
            currentSceneURL = url
            isDirty = false
            refreshLibrary()
            updateTitle()
            statusMessage("Saved \(url.path)")
            return true
        } catch {
            presentError("Could not save scene", error.localizedDescription)
            return false
        }
    }

    /// The scene with the stop-motion idle motion applied at the held pose
    /// for the current frame ("on twos" by default).
    private func animatedScene() -> Scene? {
        guard let doc = document, let base = baseScene else { return nil }
        let renderScene = doc.makeScene(base: base)
        guard doc.animationEnabled else { return renderScene }
        return animator.animatedScene(renderScene, time: timeline.steppedCurrentTime)
    }

    // MARK: - Viewport interaction

    private func viewportMouseDown(_ point: NSPoint) {
        guard let view = renderView, let doc = document, let base = baseScene else { return }
        let size = view.bounds.size
        guard size.width > 0, size.height > 0 else { return }
        let nx = Float(point.x / size.width)
        let ny = Float(1 - point.y / size.height)
        let aspect = Float(size.width / size.height)
        let scene = doc.makeScene(base: base)
        if let hit = ViewportMath.pick(
            scene: scene,
            camera: viewCamera(),
            aspect: aspect,
            normalizedX: nx,
            normalizedY: ny
        ) {
            selectHit(hit, doc: doc)
        }
        dragPushedUndo = false
        dragTarget = dragTargetForSelection()
    }

    private func selectHit(_ hit: ViewportPick, doc: SceneDocument) {
        let visibleObjects = doc.objects.filter(\.isVisible)
        if hit.instanceIndex < visibleObjects.count {
            editorPanel?.select(row: .object(visibleObjects[hit.instanceIndex].id))
            return
        }
        let visibleCharacters = doc.sceneCharacters.filter(\.isVisible)
        let characterIndex = hit.instanceIndex - visibleObjects.count
        if characterIndex >= 0, characterIndex < visibleCharacters.count {
            editorPanel?.select(row: .character(visibleCharacters[characterIndex].id))
        }
    }

    private func dragTargetForSelection() -> DragTarget {
        guard let selection = editorPanel?.currentSelection else { return .orbit }
        switch transformMode {
        case .select:
            return .orbit
        case .move:
            switch selection {
            case .object(let id): return .moveObject(id)
            case .character(let id): return .moveCharacter(id)
            default: return .orbit
            }
        case .rotate:
            switch selection {
            case .object(let id): return .rotateObject(id)
            case .character(let id):
                if let joint = editorPanel?.currentJointIndex {
                    return .rotateJoint(id, joint)
                }
                return .rotateCharacter(id)
            default: return .orbit
            }
        }
    }

    private func viewportMouseDragged(_ point: NSPoint, deltaX: Float, deltaY: Float) {
        guard let target = dragTarget else { return }
        switch target {
        case .orbit:
            guard !lookThroughCamera else { return }
            camera.orbit(deltaAzimuth: -deltaX * 0.01, deltaElevation: deltaY * 0.01)
            renderView?.needsDisplay = true
        case .moveObject, .rotateObject, .moveCharacter, .rotateCharacter, .rotateJoint:
            if !dragPushedUndo {
                pushUndo()
                dragPushedUndo = true
            }
            applyDrag(target: target, deltaX: deltaX, deltaY: deltaY)
        }
    }

    private func viewportMouseUp(_ point: NSPoint) {
        dragTarget = nil
        dragPushedUndo = false
    }

    private func applyDrag(target: DragTarget, deltaX: Float, deltaY: Float) {
        guard let view = renderView, var doc = document else { return }
        let previous = doc
        let frame = timeline.steppedCurrentFrame
        let viewHeight = Float(max(view.bounds.height, 1))
        let cam = viewCamera()
        let downY = -deltaY

        switch target {
        case .orbit:
            return
        case .moveObject(let id):
            guard let index = doc.objects.firstIndex(where: { $0.id == id }) else { return }
            let distance = cam.position().distance(to: doc.objects[index].position)
            let delta = ViewportMath.dragTranslation(
                deltaX: deltaX,
                deltaY: downY,
                camera: cam,
                viewportHeight: viewHeight,
                distance: distance
            )
            doc.objects[index].position = doc.objects[index].position + delta
            let edited = doc.applyingEdits(from: previous, atFrame: frame, interpolation: preferredInterpolation)
            document = edited
            installRenderScene(edited)
            editorPanel?.document = edited
        case .rotateObject(let id):
            guard let index = doc.objects.firstIndex(where: { $0.id == id }) else { return }
            let delta = ViewportMath.dragRotation(deltaX: deltaX, deltaY: downY)
            doc.objects[index].rotationDegrees = doc.objects[index].rotationDegrees + delta
            let edited = doc.applyingEdits(from: previous, atFrame: frame, interpolation: preferredInterpolation)
            document = edited
            installRenderScene(edited)
            editorPanel?.document = edited
        case .moveCharacter(let id):
            guard let index = doc.characterIndex(id) else { return }
            let distance = cam.position().distance(to: doc.characters![index].position)
            let delta = ViewportMath.dragTranslation(
                deltaX: deltaX,
                deltaY: downY,
                camera: cam,
                viewportHeight: viewHeight,
                distance: distance
            )
            doc.characters![index].position = doc.characters![index].position + delta
            document = doc
            installRenderScene(doc)
            editorPanel?.document = doc
        case .rotateCharacter(let id):
            guard let index = doc.characterIndex(id) else { return }
            let delta = ViewportMath.dragRotation(deltaX: deltaX, deltaY: downY)
            doc.characters![index].rotationDegrees = doc.characters![index].rotationDegrees + delta
            document = doc
            installRenderScene(doc)
            editorPanel?.document = doc
        case .rotateJoint(let id, let joint):
            guard let index = doc.characterIndex(id) else { return }
            let old = doc.characters![index].jointRotations.indices.contains(joint)
                ? doc.characters![index].jointRotations[joint]
                : .zero
            let delta = ViewportMath.dragRotation(deltaX: deltaX, deltaY: downY)
            doc.setCharacterJointRotation(characterID: id, jointIndex: joint, rotationDegrees: old + delta)
            document = doc
            installRenderScene(doc)
            editorPanel?.document = doc
        }
        markDirty()
        updateLabels()
        updateTimelineView()
        renderView?.needsDisplay = true
    }

    // MARK: - Camera and transform controls

    @objc private func toggleCameraView() {
        lookThroughCamera.toggle()
        if let cameraButton { StudioTheme.setSelected(lookThroughCamera, on: cameraButton) }
        cameraButton?.toolTip = lookThroughCamera ? "Return to Free View" : "Look Through Shot Camera"
        cameraButton?.setAccessibilityLabel(lookThroughCamera ? "Return to Free View" : "Look Through Shot Camera")
        cameraViewMenuItem?.state = lookThroughCamera ? .on : .off
        renderView?.needsDisplay = true
        statusMessage(lookThroughCamera ? "Looking through the shot camera" : "Free view")
    }

    @objc private func frameShotAction() {
        guard var doc = document else { return }
        pushUndo()
        // Frame from the current view: the free view, or the shot camera
        // itself when the Camera button is on.
        let source = lookThroughCamera ? viewCamera() : camera
        let framed = doc.frameActiveCamera(from: source)
        document = doc
        installRenderScene(doc)
        editorPanel?.document = doc
        markDirty()
        updateLabels()
        updateTimelineView()
        renderView?.needsDisplay = true
        statusMessage("Framed shot camera '\(framed.name)' from the current view")
    }

    @objc private func transformModeChanged(_ sender: Any?) {
        let segment = modeControl?.selectedSegment ?? 0
        transformMode = TransformMode(rawValue: segment) ?? .select
    }

    // MARK: - Timeline and transport

    private func seekToFrame(_ frame: Int) {
        if timeline.isPlaying {
            timeline.pause()
            stopTimer()
        }
        timeline.seek(to: frame)
        frameDidChange()
    }

    /// Evaluates the document at the current stepped pose frame and refreshes
    /// the view. The same frame always gives the same pose. Seeking never
    /// moves the free orbit camera.
    private func frameDidChange() {
        guard let doc = document else { return }
        let poseFrame = timeline.steppedCurrentFrame
        let updated = doc.evaluated(atFrame: poseFrame)
        let documentChanged = updated != doc
        if documentChanged {
            document = updated
            installRenderScene(updated)
            editorPanel?.document = updated
        } else if let renderer = renderer {
            renderer.settings = doc.renderSettings(atFrame: timeline.steppedCurrentFrame)
            refreshShadersWindow()
        }
        updateLabels()
        updateTimelineView()
        renderView?.needsDisplay = true
    }

    private func updateTimelineView() {
        guard let view = timelineView else { return }
        view.startFrame = timeline.startFrame
        view.endFrame = timeline.endFrame
        view.currentFrame = timeline.currentFrame
        view.steppedFrame = timeline.steppedCurrentFrame
        view.keyFrames = document?.allKeyframeFrames(targetID: selectedTargetID()) ?? []
    }

    private func updateLabels() {
        isUpdatingTimelineFields = true
        frameField?.stringValue = "\(timeline.currentFrame)"
        startField?.stringValue = "\(timeline.startFrame)"
        endField?.stringValue = "\(timeline.endFrame)"
        stepPopup?.selectItem(at: timeline.stepSize <= 1 ? 0 : 1)
        isUpdatingTimelineFields = false
        frameCountLabel?.stringValue = "of \(timeline.frameCount)"
        frameInfoLabel?.stringValue = String(
            format: "pose #%ld · on %lds (%.0f fps)",
            timeline.steppedCurrentFrame,
            timeline.stepSize,
            timeline.effectiveFPS
        )
        if let playButton {
            playButton.image = StudioTheme.symbolImage(
                timeline.isPlaying ? "pause.fill" : "play.fill",
                accessibilityDescription: timeline.isPlaying ? "Pause" : "Play")
            playButton.toolTip = timeline.isPlaying ? "Pause (Space)" : "Play (Space)"
            playButton.setAccessibilityLabel(timeline.isPlaying ? "Pause" : "Play")
        }
    }

    @objc private func timelineFieldAction(_ sender: Any?) {
        applyTimelineFields()
    }

    @objc private func timelineTextEndEditing(_ notification: Notification) {
        guard let field = notification.object as? NSTextField,
              let id = field.identifier?.rawValue, id.hasPrefix("tl.") else { return }
        applyTimelineFields()
    }

    private func applyTimelineFields() {
        guard !isUpdatingTimelineFields, document != nil else { return }
        func clean(_ field: NSTextField?) -> Int? {
            guard let field = field else { return nil }
            let text = field.stringValue.trimmingCharacters(in: .whitespaces)
            return Int(text)
        }
        let requestedFrame = clean(frameField)
        let requestedStart = clean(startField)
        let requestedEnd = clean(endField)

        var newStart = timeline.startFrame
        var newEnd = timeline.endFrame
        if let start = requestedStart, start >= 0 { newStart = start }
        if let end = requestedEnd, end >= 0 { newEnd = end }
        let rangeChanged = newStart != timeline.startFrame || newEnd != timeline.endFrame
        if rangeChanged {
            pushUndo()
            timeline = Timeline(
                fps: timeline.fps,
                startFrame: newStart,
                endFrame: newEnd,
                currentFrame: timeline.currentFrame,
                stepSize: timeline.stepSize,
                stepOffset: timeline.stepOffset
            )
            document?.startFrame = timeline.startFrame
            document?.endFrame = timeline.endFrame
            markDirty()
        }
        var frameChanged = false
        if let frame = requestedFrame, frame >= 0, frame != timeline.currentFrame {
            timeline.seek(to: frame)
            frameChanged = true
        }
        guard rangeChanged || frameChanged else {
            updateLabels()
            updateTimelineView()
            return
        }
        frameDidChange()
    }

    @objc private func stepChanged(_ sender: Any?) {
        guard document != nil else { return }
        let newStep = stepPopup?.indexOfSelectedItem == 0 ? 1 : 2
        guard newStep != timeline.stepSize else { return }
        pushUndo()
        timeline = Timeline(
            fps: timeline.fps,
            startFrame: timeline.startFrame,
            endFrame: timeline.endFrame,
            currentFrame: timeline.currentFrame,
            stepSize: newStep,
            stepOffset: timeline.stepOffset
        )
        document?.stepSize = newStep
        markDirty()
        frameDidChange()
    }

    @objc private func interpolationChanged(_ sender: Any?) {
        let index = interpolationPopup?.indexOfSelectedItem ?? 0
        let cases = KeyInterpolation.allCases
        preferredInterpolation = cases.indices.contains(index) ? cases[index] : .constant
        guard var doc = document, let targetID = selectedTargetID() else { return }
        let frame = timeline.steppedCurrentFrame
        let hadKey = doc.allKeyframeFrames(targetID: targetID).contains(frame)
        if hadKey {
            pushUndo()
            doc.setInterpolationForKeys(targetID: targetID, frame: frame, interpolation: preferredInterpolation)
            applyAnimationDocument(doc)
            statusMessage("Set keys at frame \(frame) to \(preferredInterpolation.displayName)")
        } else {
            statusMessage("New keys will use \(preferredInterpolation.displayName)")
        }
    }

    @objc private func addKeyframeAction() {
        guard var doc = document else { return }
        guard let targetID = selectedTargetID() else {
            statusMessage("Select an object, camera or light first to add a key.", isError: true)
            return
        }
        if case .character? = editorPanel?.currentSelection {
            statusMessage("Select a joint rotation and use Capture Pose to store a character pose.", isError: true)
            return
        }
        let frame = timeline.steppedCurrentFrame
        var added = 0
        for channel in doc.channels(forTarget: targetID) {
            guard let value = doc.animationValue(targetID: targetID, channel: channel) else { continue }
            let interpolation = doc.interpolation(targetID: targetID, channel: channel, frame: frame)
                ?? preferredInterpolation
            doc.setKeyframe(
                targetID: targetID,
                channel: channel,
                frame: frame,
                value: value,
                interpolation: interpolation
            )
            added += 1
        }
        guard added > 0 else {
            statusMessage("The selection cannot be keyframed.", isError: true)
            return
        }
        pushUndo()
        applyAnimationDocument(doc)
        statusMessage("Added \(added) keys at frame \(frame) (\(preferredInterpolation.displayName))")
    }

    @objc private func removeKeyframeAction() {
        guard var doc = document else { return }
        guard let targetID = selectedTargetID() else {
            statusMessage("Select an object, camera or light first to remove a key.", isError: true)
            return
        }
        let frame = timeline.steppedCurrentFrame
        if case .character? = editorPanel?.currentSelection {
            guard doc.hasAnyKeyframes(targetID: targetID), doc.allKeyframeFrames(targetID: targetID).contains(frame) else {
                statusMessage("No captured pose at frame \(frame) for the selection.", isError: true)
                return
            }
            pushUndo()
            doc.removeKeyframes(targetID: targetID, frame: frame)
            applyAnimationDocument(doc)
            statusMessage("Removed pose at frame \(frame)")
            return
        }
        guard doc.hasAnyKeyframes(targetID: targetID), doc.allKeyframeFrames(targetID: targetID).contains(frame) else {
            statusMessage("No key at frame \(frame) for the selection.", isError: true)
            return
        }
        pushUndo()
        doc.removeKeyframes(targetID: targetID, frame: frame)
        applyAnimationDocument(doc)
        statusMessage("Removed keys at frame \(frame)")
    }

    // MARK: - Characters and library

    @objc private func capturePoseAction() {
        guard case .character(let id)? = editorPanel?.currentSelection else {
            statusMessage("Select a character first to capture a pose.", isError: true)
            return
        }
        capturePose(characterID: id)
    }

    private func capturePose(characterID: UUID) {
        guard var doc = document, let index = doc.characterIndex(characterID) else { return }
        let frame = timeline.steppedCurrentFrame
        let existing = doc.characters![index].poseKeyframes?.first(where: { $0.frame == frame })?.interpolation
        pushUndo()
        doc.captureCharacterPose(
            characterID: characterID,
            frame: frame,
            interpolation: existing ?? preferredInterpolation
        )
        applyAnimationDocument(doc)
        statusMessage("Captured pose at frame \(frame) (\((existing ?? preferredInterpolation).displayName))")
    }

    private func createRig(objectID: UUID) {
        guard var doc = document,
              let baseScene,
              let objectIndex = doc.objects.firstIndex(where: { $0.id == objectID }) else {
            statusMessage("The selected object's source mesh is unavailable.", isError: true)
            return
        }
        let meshIndex = doc.objects[objectIndex].meshIndex
        guard baseScene.meshes.indices.contains(meshIndex) else {
            statusMessage("The selected object's source mesh is unavailable.", isError: true)
            return
        }
        guard doc.objects[objectIndex].rigging == nil else {
            statusMessage("This object already has an editable rig.", isError: true)
            return
        }
        do {
            let objectName = doc.objects[objectIndex].name
            doc.objects[objectIndex].rigging = try RigDefinition.automaticRig(
                for: baseScene.meshes[meshIndex],
                name: "\(objectName) Rig"
            )
            editorDidChange(doc, cameraAffected: false)
            editorPanel?.document = document
            editorPanel?.select(row: .object(objectID))
            statusMessage("Created an auto-weighted rig for '\(objectName)'. Refine the bones in the Scene tab.")
        } catch {
            statusMessage("Could not create rig: \(error.localizedDescription)", isError: true)
        }
    }

    private func captureObjectRigPose(objectID: UUID) {
        guard var doc = document,
              let index = doc.objects.firstIndex(where: { $0.id == objectID }),
              var rigging = doc.objects[index].rigging else {
            statusMessage("Select a rigged mesh to capture its pose.", isError: true)
            return
        }
        let frame = timeline.steppedCurrentFrame
        let existing = rigging.poseKeyframes?.first(where: { $0.frame == frame })?.interpolation
        pushUndo()
        rigging.capturePose(atFrame: frame, interpolation: existing ?? preferredInterpolation)
        doc.objects[index].rigging = rigging
        applyAnimationDocument(doc)
        statusMessage("Captured rig pose at frame \(frame) (\((existing ?? preferredInterpolation).displayName))")
    }

    private static func isModelFile(_ url: URL) -> Bool {
        ["glb", "gltf"].contains(url.pathExtension.lowercased())
    }

    private func propLibraryFolders() -> [URL] {
        let bundledLibrary = Bundle.main.resourceURL?.appendingPathComponent("library", isDirectory: true)
        var folders = PropLibrary.defaultFolders(sceneURL: currentSceneURL, resourceFolder: bundledLibrary)
        StudioWorkspace.ensureFolders()
        let assets = StudioWorkspace.assetsURL
        if !folders.contains(where: { $0.standardizedFileURL.path == assets.path }) {
            folders.append(assets)
        }
        return folders
    }

    private func refreshLibrary() {
        let items = PropLibrary.scan(folders: propLibraryFolders())
        editorPanel?.setPropLibraryItems(items)
    }

    @objc private func importGLB() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [UTType(filenameExtension: "glb") ?? .data]
        StudioWorkspace.prepare(panel, folder: StudioWorkspace.assetsURL)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        addGLB(at: url)
    }

    /// Imports a `.glb` prop or rigged character and places it at the camera
    /// target. Rigged files become characters with a joint tree.
    private func addGLB(at url: URL) {
        guard var doc = document, var base = baseScene else { return }
        let assetURL = StudioWorkspace.importAsset(url)
        let extra: Scene
        do {
            extra = try GLBLoader.load(contentsOf: assetURL)
        } catch {
            presentError("Could not load model", error.localizedDescription)
            return
        }
        pushUndo()
        let name = assetURL.deletingPathExtension().lastPathComponent
        let placement = camera.target
        let added = doc.addAsset(
            from: extra,
            baseScene: &base,
            name: name,
            glbPath: assetURL.path,
            placement: placement
        )
        baseScene = base
        let evaluated = doc.evaluated(atFrame: timeline.steppedCurrentFrame)
        document = evaluated
        editorPanel?.skeletons = base.skeletons
        editorPanel?.baseScene = base
        editorPanel?.document = evaluated
        if let characterID = added.characterID {
            editorPanel?.select(row: .character(characterID))
        } else if let objectID = added.objectIDs.first {
            editorPanel?.select(row: .object(objectID))
        }
        installRenderScene(evaluated)
        markDirty()
        updateLabels()
        updateTimelineView()
        renderView?.needsDisplay = true
        let kind = added.characterID != nil ? "character" : "prop"
        statusMessage("Added \(kind) '\(name)' at the camera target")
    }

    @objc private func clearTimelineAction() {
        guard var doc = document else { return }
        guard doc.hasTimelineContent else {
            statusMessage("The timeline is already empty.")
            return
        }
        pushUndo()
        doc.clearTimeline()
        applyAnimationDocument(doc)
        statusMessage("Cleared the timeline")
    }

    @objc private func setKeysConstantAction() {
        setKeysInterpolation(.constant)
    }

    @objc private func setKeysLinearAction() {
        setKeysInterpolation(.linear)
    }

    @objc private func setKeysEaseAction() {
        setKeysInterpolation(.ease)
    }

    private func setKeysInterpolation(_ interpolation: KeyInterpolation) {
        preferredInterpolation = interpolation
        let cases = KeyInterpolation.allCases
        if let index = cases.firstIndex(of: interpolation) {
            interpolationPopup?.selectItem(at: index)
        }
        guard var doc = document, let targetID = selectedTargetID() else { return }
        let frame = timeline.steppedCurrentFrame
        guard doc.allKeyframeFrames(targetID: targetID).contains(frame) else {
            statusMessage("No key at frame \(frame) for the selection.")
            return
        }
        pushUndo()
        doc.setInterpolationForKeys(targetID: targetID, frame: frame, interpolation: interpolation)
        applyAnimationDocument(doc)
        statusMessage("Set keys at frame \(frame) to \(interpolation.displayName)")
    }

    // MARK: - About and updates

    @objc private func showHelpGuide() {
        HelpGuideWindow.shared.show()
    }

    /// Help ▸ AI Copilot: opens the panel in the 2D window, starting a
    /// 2D production from the template when none is open yet.
    @objc private func toggleTwoDAudioPanel() {
        guard let twoDAnimationWindow else {
            NSSound.beep()
            return
        }
        twoDAnimationWindow.toggleAudioPanel()
    }

    /// Window ▸ Shaders…: edits the open 2D production, or the 3D scene.
    @objc private func showShadersWindow() {
        if let twoDAnimationWindow {
            twoDAnimationWindow.showShaders()
            return
        }
        guard document != nil else {
            NSSound.beep()
            return
        }
        let panel = shadersWindow ?? ShadersWindow()
        panel.contextProvider = { [weak self] in
            guard let self, let document = self.document else { return nil }
            return ShadersWindow.Context(
                document: document, currentFrame: self.timeline.currentFrame,
                renderPreview: { [weak self] in self?.renderShaderPreview(frame: $0, maximumWidth: $1) })
        }
        panel.applyDocument = { [weak self] newDocument, startsUndoStep in
            guard let newDocument = newDocument as? SceneDocument else { return }
            self?.applyShaderEdit(newDocument, startsUndoStep: startsUndoStep)
        }
        shadersWindow = panel
        panel.show()
    }

    private func refreshShadersWindow() {
        if shadersWindow?.isVisible == true { shadersWindow?.refresh() }
    }

    /// Applies a stack edit. Geometry is untouched, so only the renderer
    /// settings change; slider drags stay smooth on heavy scenes.
    private func applyShaderEdit(_ newDocument: SceneDocument, startsUndoStep: Bool) {
        if startsUndoStep { pushUndo() }
        document = newDocument
        editorPanel?.document = newDocument
        renderer?.settings = newDocument.renderSettings(atFrame: timeline.steppedCurrentFrame)
        refreshShadersWindow()
        markDirty()
        renderView?.needsDisplay = true
    }

    /// A frame through the shot camera, as Render Frame saves it.
    private func renderShaderPreview(frame: Int, maximumWidth: Int) -> CGImage? {
        guard let document, let base = baseScene else { return nil }
        let frameTimeline = makeTimeline(for: document, currentFrame: frame)
        let poseFrame = frameTimeline.steppedCurrentFrame
        // The current frame can hold edits that have no key yet.
        let doc = frame == timeline.currentFrame ? document : document.evaluated(atFrame: poseFrame)
        var scene = doc.makeScene(base: base)
        if doc.animationEnabled {
            scene = animator.animatedScene(scene, time: frameTimeline.steppedCurrentTime)
        }
        let size = MovieRenderLimits.outputSize(
            width: doc.width, height: doc.height, maximumDimension: maximumWidth)
        let settings = doc.renderSettings(atFrame: poseFrame)
        do {
            let exporter = try shaderPreviewExporter
                ?? FrameSequenceExporter(scene: scene, settings: settings)
            shaderPreviewExporter = exporter
            return try exporter.renderImage(
                scene: scene, camera: doc.shotCamera(sceneCenter: base.bounds.center),
                width: size.width, height: size.height,
                settings: settings, updateMeshes: true)
        } catch {
            statusMessage("Shader preview failed: \(error.localizedDescription)", isError: true)
            return nil
        }
    }

    @objc private func showPuppetWindow() {
        guard let twoDAnimationWindow else {
            NSSound.beep()
            return
        }
        twoDAnimationWindow.showPuppet()
    }

    @objc private func showCopilotPanel() {
        if let editor = twoDAnimationWindow {
            editor.bringToFront()
            editor.showCopilot()
        } else {
            showGlassLungTemplate()
            showAlert(
                title: "AI Copilot",
                message: "Open or start a 2D scene from the template, then "
                    + "click the Copilot icon at the top of the 2D window.")
        }
    }

    // MARK: - Glass Lung template (New 2D Anime Project)

    @objc private func showGlassLungTemplate() {
        let template = GlassLungTemplateWindow.shared
        template.onOpenScene = { [weak self] scene in
            self?.openTemplateScene(scene)
        }
        template.onStartFromTemplate = { [weak self] in
            self?.startFromGlassLungTemplate()
        }
        template.onOpenPracticeFile = { [weak self] file in
            self?.openTutorialPracticeFile(file)
        }
        template.show()
    }

    /// Open one of the template's shipped scenes in the 2D window.
    private func openTemplateScene(_ scene: EpisodeScene) {
        guard let sampleFile = scene.sampleFile else { return }
        guard let url = GlassLungTemplateWindow.sampleURL(for: scene) else {
            showAlert(
                title: "Scene file not found",
                message: "Could not find samples/\(sampleFile) in the app "
                    + "bundle, ~/Developer/toon-renderer/samples, or the "
                    + "current folder. Update Toon Studio (which reinstalls "
                    + "the samples) or open the .toon2d manually from the "
                    + "2D window."
            )
            return
        }
        do {
            let document = try TwoDAnimationDocument.load(from: url)
            try document.validate()
            presentTwoDDocument(document, url: url, isDirty: false)
            statusMessage("Opened \(scene.title) from the Glass Lung template")
        } catch {
            presentError("Could not open \(scene.title)", error.localizedDescription)
        }
    }

    /// Open a tutorial practice scene (samples/tutorial-*.toon2d).
    private func openTutorialPracticeFile(_ file: String) {
        var candidates: [URL] = []
        if let resources = Bundle.main.resourceURL {
            candidates.append(resources.appendingPathComponent("samples/\(file)"))
        }
        candidates.append(
            FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Developer/toon-renderer/samples/\(file)"))
        candidates.append(
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("samples/\(file)"))
        guard let url = candidates.first(where: {
            FileManager.default.fileExists(atPath: $0.path)
        }) else {
            showAlert(
                title: "Practice scene not found",
                message: "Could not find samples/\(file). Update Toon "
                    + "Studio (which reinstalls the samples).")
            return
        }
        do {
            let document = try TwoDAnimationDocument.load(from: url)
            try document.validate()
            presentTwoDDocument(document, url: url, isDirty: false)
            statusMessage("Opened tutorial practice scene \(file)")
        } catch {
            presentError("Could not open \(file)", error.localizedDescription)
        }
    }

    /// Start a fresh scene preconfigured from the template.
    private func startFromGlassLungTemplate() {
        presentTwoDDocument(
            GlassLungTemplate.newDocument(), url: nil, isDirty: false)
        statusMessage("Started a new scene from the Glass Lung template")
    }

    /// Show a 2D document in the 2D window, creating it if needed and
    /// protecting unsaved 3D/2D work the same way New Project does.
    private func presentTwoDDocument(
        _ document: TwoDAnimationDocument,
        url: URL?,
        isDirty: Bool
    ) {
        if let editor = twoDAnimationWindow {
            _ = editor.replaceDocument(document, url: url, isDirty: isDirty)
            return
        }
        guard confirmDiscardIfNeeded() else { return }
        let editor = TwoDAnimationWindow(document: document, documentURL: url)
        editor.onClose = { [weak self] in
            guard let self else { return }
            self.twoDAnimationWindow = nil
            if !self.isClosing2DForReplacement, self.window?.isVisible != true {
                DispatchQueue.main.async { NSApp.terminate(nil) }
            }
        }
        editor.onNewProject = { [weak self] in self?.startNewProjectAction() }
        editor.onShowTemplate = { [weak self] in self?.showGlassLungTemplate() }
        editor.onShowMCP = { [weak self] in self?.showMCPServerPanel() }
        editor.meshSceneImporter = { [weak self] url in
            self?.placeGeneratedMesh(at: url) ?? false
        }
        twoDAnimationWindow = editor
        clear3DSceneFor2DProduction()
        editor.show()
    }

    @objc private func showMCPServerPanel() {
        let panel = MCPPanelWindow.shared
        panel.isRunningProvider = { [weak self] in self?.mcpBridge != nil }
        panel.startAction = { [weak self] in self?.startMCPBridge() }
        panel.stopAction = { [weak self] in self?.stopMCPBridge() }
        panel.show()
    }

    private func stopMCPBridge() {
        mcpBridge?.stop()
        mcpBridge = nil
        statusMessage("MCP server stopped")
    }

    @objc private func revealStudioFolder() {
        StudioWorkspace.ensureFolders()
        NSWorkspace.shared.open(StudioWorkspace.rootURL)
        statusMessage("Studio folder: \(StudioWorkspace.rootURL.path)")
    }

    @objc private func showAbout() {
        let alert = NSAlert()
        alert.messageText = ToonStudioVersion.displayString
        alert.informativeText = "Claymation + 2D cel animation studio.\nVersion \(ToonStudioVersion.version) (build \(ToonStudioVersion.build))\nPerformance: \(TwoDPerformanceStore.summary)\nhttps://github.com/dylanwells120-png/toon-renderer"
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    private func showAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .informational
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    /// The bundled helper script, or the one in the local repo while running
    /// from `swift run`.
    private func updateHelperURL() -> URL? {
        if let url = Bundle.main.resourceURL?.appendingPathComponent("update.sh"),
           FileManager.default.fileExists(atPath: url.path) {
            return url
        }
        let fallback = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Developer/toon-renderer/scripts/app_update.sh")
        if FileManager.default.fileExists(atPath: fallback.path) {
            return fallback
        }
        return nil
    }

    private func runUpdateHelper(arguments: [String], completion: @escaping (Int32, String) -> Void) {
        guard let helper = updateHelperURL() else {
            completion(1, "ERROR: the update helper script was not found.")
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = [helper.path] + arguments
            process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
            var environment = ProcessInfo.processInfo.environment
            if Bundle.main.bundleURL.pathExtension == "app" {
                environment["TOON_APP_PATH"] = Bundle.main.bundleURL.path
            }
            process.environment = environment
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            var output = ""
            var status: Int32 = 1
            do {
                try process.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                status = process.terminationStatus
                output = String(decoding: data, as: UTF8.self)
            } catch {
                output = "ERROR: could not run the update helper: \(error.localizedDescription)"
            }
            let finalOutput = output
            DispatchQueue.main.async {
                completion(status, finalOutput)
            }
        }
    }

    /// The helper's own error message, or the end of its output without one.
    private static func updateErrorDetail(_ output: String) -> String {
        if let line = output.split(separator: "\n").last(where: { $0.hasPrefix("ERROR: ") }) {
            return String(line.dropFirst("ERROR: ".count))
        }
        return String(output.suffix(600))
    }

    private enum UpdateCheckOutcome {
        case upToDate
        case available(String)
        case failed(String)
    }

    // MARK: Update sheet

    private func showUpdateSheet(
        title: String,
        detail: String,
        busy: Bool,
        showInstall: Bool,
        closeTitle: String = "Close",
        closeEnabled: Bool = true
    ) {
        statusMessage(title)
        guard let parent = window else { return }
        if updateSheet == nil {
            let sheet = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 470, height: 210),
                styleMask: [.titled],
                backing: .buffered,
                defer: false
            )
            sheet.title = "Toon Studio Update"
            sheet.isReleasedWhenClosed = false
            let content = NSView(frame: NSRect(x: 0, y: 0, width: 470, height: 210))
            let titleLabel = NSTextField(labelWithString: title)
            titleLabel.font = NSFont.systemFont(ofSize: 15, weight: .semibold)
            titleLabel.alignment = .center
            let detailLabel = NSTextField(wrappingLabelWithString: detail)
            detailLabel.font = NSFont.systemFont(ofSize: 12)
            detailLabel.textColor = .secondaryLabelColor
            detailLabel.alignment = .center
            detailLabel.isSelectable = true
            detailLabel.maximumNumberOfLines = 4
            detailLabel.lineBreakMode = .byWordWrapping
            detailLabel.translatesAutoresizingMaskIntoConstraints = false
            detailLabel.widthAnchor.constraint(equalToConstant: 420).isActive = true
            let spinner = NSProgressIndicator()
            spinner.style = .spinning
            spinner.isIndeterminate = true
            spinner.controlSize = .small
            spinner.translatesAutoresizingMaskIntoConstraints = false
            let installButton = NSButton(
                title: "Install Update", target: self,
                action: #selector(installPendingUpdateAction))
            installButton.bezelStyle = .rounded
            installButton.keyEquivalent = "\r"
            let closeButton = NSButton(
                title: closeTitle, target: self,
                action: #selector(closeUpdateSheetAction))
            closeButton.bezelStyle = .rounded
            closeButton.keyEquivalent = "\u{1b}"
            let buttonRow = NSStackView(views: [installButton, closeButton])
            buttonRow.orientation = .horizontal
            buttonRow.alignment = .centerY
            buttonRow.spacing = 10
            let stack = NSStackView(views: [titleLabel, detailLabel, spinner, buttonRow])
            stack.orientation = .vertical
            stack.alignment = .centerX
            stack.spacing = 10
            stack.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
                stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
                stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 18),
                stack.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -16),
            ])
            sheet.contentView = content
            updateSheet = sheet
            updateSheetLabel = titleLabel
            updateSheetDetailLabel = detailLabel
            updateSpinner = spinner
            updateInstallButton = installButton
            updateCloseButton = closeButton
            parent.beginSheet(sheet, completionHandler: nil)
        }
        configureUpdateSheet(
            title: title, detail: detail, busy: busy, showInstall: showInstall,
            closeTitle: closeTitle, closeEnabled: closeEnabled)
    }

    private func configureUpdateSheet(
        title: String,
        detail: String,
        busy: Bool,
        showInstall: Bool,
        closeTitle: String,
        closeEnabled: Bool
    ) {
        updateSheetLabel?.stringValue = title
        updateSheetDetailLabel?.stringValue = detail
        updateSpinner?.isHidden = !busy
        if busy {
            updateSpinner?.startAnimation(nil)
        } else {
            updateSpinner?.stopAnimation(nil)
        }
        updateInstallButton?.isHidden = !showInstall
        updateInstallButton?.isEnabled = showInstall
        updateCloseButton?.title = closeTitle
        updateCloseButton?.isEnabled = closeEnabled
        updateCloseButton?.keyEquivalent = (closeEnabled && !busy) ? "\u{1b}" : ""
        updateSheet?.standardWindowButton(.closeButton)?.isEnabled = closeEnabled
    }

    private func hideUpdateSheet() {
        guard let sheet = updateSheet else { return }
        updateSpinner?.stopAnimation(nil)
        window?.endSheet(sheet)
        sheet.orderOut(nil)
        updateSheet = nil
        updateSheetLabel = nil
        updateSheetDetailLabel = nil
        updateSpinner = nil
        updateInstallButton = nil
        updateCloseButton = nil
    }

    @objc private func closeUpdateSheetAction() {
        guard !isInstallingUpdate else { return }
        hideUpdateSheet()
        updateAvailableVersion = nil
        statusMessage("Update window closed")
    }

    // MARK: Update check

    /// Runs the bundled helper in `--check` mode. That only reads the latest
    /// GitHub release and reports UP_TO_DATE or UPDATE_AVAILABLE <version>;
    /// it never downloads, swaps the app or relaunches.
    private func fetchUpdateCheck(
        completion: @escaping (UpdateCheckOutcome) -> Void
    ) {
        runUpdateHelper(arguments: ["--check"]) { status, output in
            let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
            if status == 0 {
                let lines = trimmed.split(separator: "\n")
                    .map { String($0).trimmingCharacters(in: .whitespaces) }
                if let line = lines.first(where: { $0.hasPrefix("UPDATE_AVAILABLE") }) {
                    let raw = String(line.dropFirst("UPDATE_AVAILABLE".count))
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    let version = raw.split(separator: " ").first.map(String.init) ?? raw
                    completion(.available(version.isEmpty ? "new version" : version))
                    return
                }
                if trimmed.contains("UP_TO_DATE") {
                    completion(.upToDate)
                    return
                }
            }
            let detail = trimmed.isEmpty
                ? "The update check exited with status \(status)."
                : Self.updateErrorDetail(trimmed)
            completion(.failed(detail))
        }
    }

    /// Checks GitHub releases quietly after launch. If a newer one exists it
    /// shows a small notice with an Install Update button. Nothing is downloaded,
    /// swapped or relaunched until the button is pressed; closing the notice
    /// does nothing. Network errors are ignored here.
    private func checkForUpdatesAutomatically() {
        guard ProcessInfo.processInfo.environment["TOON_SKIP_AUTO_UPDATE"] != "1" else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self = self else { return }
            self.fetchUpdateCheck { [weak self] outcome in
                guard let self = self else { return }
                guard case .available(let version) = outcome else { return }
                guard self.updateSheet == nil, !self.isInstallingUpdate else { return }
                self.showUpdateNotice(version: version)
            }
        }
    }

    @objc private func checkForUpdatesAction() {
        guard !isInstallingUpdate, !isCheckingForUpdates else { return }
        dismissUpdateNotice()
        updateAvailableVersion = nil
        isCheckingForUpdates = true
        showUpdateSheet(
            title: "Checking for updates…",
            detail: "Checking GitHub for a newer release.",
            busy: true, showInstall: false,
            closeTitle: "Close", closeEnabled: true)
        fetchUpdateCheck { [weak self] outcome in
            guard let self = self else { return }
            self.isCheckingForUpdates = false
            // The sheet was closed (or another update started) while the
            // check ran: do nothing.
            guard self.updateSheet != nil, !self.isInstallingUpdate else { return }
            switch outcome {
            case .upToDate:
                self.updateAvailableVersion = nil
                self.configureUpdateSheet(
                    title: "Toon Studio is up to date",
                    detail: "Version \(ToonStudioVersion.version) (build \(ToonStudioVersion.build)) is the latest release on GitHub.",
                    busy: false, showInstall: false,
                    closeTitle: "Close", closeEnabled: true)
                self.statusMessage("Already up to date")
            case .available(let version):
                self.updateAvailableVersion = version
                self.configureUpdateSheet(
                    title: "Update available",
                    detail: "Toon Studio \(version) is out. You have \(ToonStudioVersion.version). Press Install Update to download it, replace this app and relaunch.",
                    busy: false, showInstall: true,
                    closeTitle: "Later", closeEnabled: true)
                self.statusMessage("Update available (\(version))")
            case .failed(let detail):
                self.updateAvailableVersion = nil
                self.configureUpdateSheet(
                    title: "Could not check for updates",
                    detail: detail,
                    busy: false, showInstall: false,
                    closeTitle: "Close", closeEnabled: true)
                self.statusMessage("Update check failed", isError: true)
            }
        }
    }

    // MARK: Update install

    @objc private func installPendingUpdateAction() {
        guard let version = updateAvailableVersion, !isInstallingUpdate else { return }
        guard confirmDiscardIfNeeded() else { return }
        startInstallingUpdate(version: version)
    }

    private func startInstallingUpdate(version: String) {
        guard !isInstallingUpdate else { return }
        isInstallingUpdate = true
        dismissUpdateNotice()
        showUpdateSheet(
            title: "Installing update…",
            detail: "Downloading Toon Studio \(version) from GitHub and replacing the app. It reopens when ready.",
            busy: true, showInstall: false,
            closeTitle: "Close", closeEnabled: false)
        runUpdateHelper(arguments: []) { [weak self] status, output in
            guard let self = self else { return }
            self.isInstallingUpdate = false
            let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
            if status == 0 && trimmed.contains("RELAUNCHED") {
                self.updateAvailableVersion = nil
                self.hideUpdateSheet()
                self.statusMessage("Updated. Relaunching Toon Studio…")
                // The helper already opened the new app bundle.
                self.isDirty = false
                NSApp.terminate(nil)
                return
            }
            if status == 0 && trimmed.contains("ALREADY_UP_TO_DATE") {
                self.updateAvailableVersion = nil
                self.configureUpdateSheet(
                    title: "Toon Studio is up to date",
                    detail: "This is the latest release on GitHub.",
                    busy: false, showInstall: false,
                    closeTitle: "Close", closeEnabled: true)
                self.statusMessage("Already up to date")
                return
            }
            if status == 0 && trimmed.contains("UPDATED") {
                self.updateAvailableVersion = nil
                self.hideUpdateSheet()
                self.statusMessage("Updated")
                self.showAlert(title: "Updated", message: "Toon Studio was updated. Open it again from Applications or ~/Applications.")
                return
            }
            let detail = trimmed.isEmpty
                ? "The updater exited with status \(status)."
                : Self.updateErrorDetail(trimmed)
            self.updateAvailableVersion = nil
            if self.updateSheet != nil {
                self.configureUpdateSheet(
                    title: "Update failed", detail: detail,
                    busy: false, showInstall: false,
                    closeTitle: "Close", closeEnabled: true)
            } else {
                self.showAlert(title: "Update failed", message: detail)
            }
            self.statusMessage("Update failed", isError: true)
        }
    }

    // MARK: Launch update notice

    private func showUpdateNotice(version: String) {
        if updateNoticePanel != nil {
            noticeUpdateVersion = version
            return
        }
        noticeUpdateVersion = version
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 112),
            styleMask: [.titled, .closable, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        panel.title = "Update Available"
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 112))
        let title = NSTextField(labelWithString: "Toon Studio update available")
        title.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        let detail = NSTextField(wrappingLabelWithString:
            "Version \(version) is out. Install it when you are ready.")
        detail.font = NSFont.systemFont(ofSize: 11)
        detail.textColor = .secondaryLabelColor
        detail.alignment = .center
        detail.translatesAutoresizingMaskIntoConstraints = false
        detail.widthAnchor.constraint(equalToConstant: 340).isActive = true
        let install = NSButton(
            title: "Install Update", target: self,
            action: #selector(installNoticeUpdateAction))
        install.bezelStyle = .rounded
        install.keyEquivalent = "\r"
        let later = NSButton(
            title: "Later", target: self,
            action: #selector(dismissUpdateNoticeAction))
        later.bezelStyle = .rounded
        later.keyEquivalent = "\u{1b}"
        let buttons = NSStackView(views: [install, later])
        buttons.orientation = .horizontal
        buttons.alignment = .centerY
        buttons.spacing = 8
        let stack = NSStackView(views: [title, detail, buttons])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: content.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -12),
        ])
        panel.contentView = content
        if let main = window, main.isVisible {
            let frame = main.frame
            let x = max(frame.minX + 8, frame.maxX - panel.frame.width - 18)
            let y = max(frame.minY + 8, frame.maxY - panel.frame.height - 34)
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        } else {
            panel.center()
        }
        panel.orderFront(nil)
        updateNoticePanel = panel
    }

    private func dismissUpdateNotice() {
        guard let panel = updateNoticePanel else {
            noticeUpdateVersion = nil
            return
        }
        updateNoticePanel = nil
        noticeUpdateVersion = nil
        panel.delegate = nil
        panel.close()
    }

    @objc private func dismissUpdateNoticeAction() {
        dismissUpdateNotice()
    }

    @objc private func installNoticeUpdateAction() {
        guard let version = noticeUpdateVersion, !isInstallingUpdate else { return }
        guard confirmDiscardIfNeeded() else { return }
        dismissUpdateNotice()
        updateAvailableVersion = version
        startInstallingUpdate(version: version)
    }

    func windowWillClose(_ notification: Notification) {
        guard let panel = updateNoticePanel,
              let closing = notification.object as? NSWindow,
              closing === panel else { return }
        updateNoticePanel = nil
        noticeUpdateVersion = nil
    }

    @objc private func installUpdateFromFolderAction() {
        guard !isInstallingUpdate, !isCheckingForUpdates else {
            showAlert(
                title: "Update in progress",
                message: "Wait for the current update check or install to finish.")
            return
        }
        guard confirmDiscardIfNeeded() else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.treatsFilePackagesAsDirectories = false
        panel.message = "Choose a folder that holds Toon Studio.app, or choose a Toon Studio.app build."
        panel.prompt = "Install"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        isInstallingUpdate = true
        dismissUpdateNotice()
        showUpdateSheet(
            title: "Installing update…",
            detail: "Installing the chosen build and reopening Toon Studio.",
            busy: true, showInstall: false,
            closeTitle: "Close", closeEnabled: false)
        runUpdateHelper(arguments: ["--install-from", url.path]) { [weak self] status, output in
            guard let self = self else { return }
            self.isInstallingUpdate = false
            self.hideUpdateSheet()
            let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
            if status == 0 && trimmed.contains("RELAUNCHED") {
                self.statusMessage("Installed update. Relaunching Toon Studio…")
                self.isDirty = false
                NSApp.terminate(nil)
                return
            }
            if status == 0 && trimmed.contains("INSTALLED_FROM") {
                self.statusMessage("Update installed")
                self.showAlert(title: "Update installed", message: "The new app is in Applications or ~/Applications. Open Toon Studio again.")
                return
            }
            let detail = trimmed.isEmpty ? "The installer exited with status \(status)." : Self.updateErrorDetail(trimmed)
            self.statusMessage("Update failed", isError: true)
            self.showAlert(title: "Update failed", message: detail)
        }
    }

    // MARK: - Transport controls

    @objc private func togglePlayback() {
        timeline.togglePlayback()
        if timeline.isPlaying {
            startTimer()
        } else {
            stopTimer()
        }
        updateLabels()
    }

    @objc private func stepBackward() {
        timeline.step(by: -1)
        frameDidChange()
    }

    @objc private func stepForward() {
        timeline.step(by: 1)
        frameDidChange()
    }

    @objc private func jumpToStart() {
        seekToFrame(timeline.startFrame)
    }

    @objc private func jumpToEnd() {
        seekToFrame(timeline.endFrame)
    }

    @objc private func resetView() {
        guard let doc = document, let base = baseScene else { return }
        camera = makeOrbitCamera(doc: doc, base: base)
        renderView?.needsDisplay = true
    }

    /// Rendered frames, movies and render-queue output go to the workspace
    /// Renders folder, so every project keeps its output in one place.
    private func renderOutputDirectory() -> URL {
        StudioWorkspace.ensureFolders()
        return StudioWorkspace.rendersURL
    }

    @objc private func openMovieAssembly() {
        guard storeActiveShotInProject(),
              let project = episodeProject else {
            statusMessage("Open or create an episode project before assembling a movie.", isError: true)
            return
        }
        let movieTimeline = project.movieTimeline ?? MovieTimeline(project: project)
        movieAssemblyWindow = MovieAssemblyWindow(
            project: project,
            timeline: movieTimeline,
            onChange: { [weak self] updatedTimeline in
                guard let self, var currentProject = self.episodeProject else { return }
                currentProject.movieTimeline = updatedTimeline
                self.episodeProject = currentProject
                self.markDirty()
                self.invalidateMoviePreview()
            },
            onExport: { [weak self] updatedTimeline, outputURL, overwrite in
                self?.exportMovie(
                    timeline: updatedTimeline,
                    to: outputURL,
                    overwrite: overwrite
                )
            },
            onPreview: { [weak self] updatedTimeline in
                self?.previewMovie(timeline: updatedTimeline)
            }
        )
        movieAssemblyWindow?.show()
    }

    private func exportMovie(timeline: MovieTimeline, to outputURL: URL, overwrite: Bool) {
        startMovieJob(
            timeline: timeline,
            to: outputURL,
            overwrite: overwrite,
            isPreview: false,
            previewDirectory: nil
        )
    }

    private func previewMovie(timeline: MovieTimeline) {
        let previewDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("toon-movie-preview-\(UUID().uuidString)", isDirectory: true)
        let outputURL = previewDirectory.appendingPathComponent("preview.mov")
        startMovieJob(
            timeline: timeline,
            to: outputURL,
            overwrite: false,
            isPreview: true,
            previewDirectory: previewDirectory
        )
    }

    private func startMovieJob(
        timeline: MovieTimeline,
        to outputURL: URL,
        overwrite: Bool,
        isPreview: Bool,
        previewDirectory: URL?,
        fromAITool: Bool = false
    ) {
        // If a preview is still cancelling, queue this request instead of
        // rejecting it. It starts as soon as the old job finishes.
        if movieExportCancellation != nil, movieJobIsPreview, renderQueueCancellation == nil {
            pendingMovieJob = PendingMovieJob(
                timeline: timeline,
                outputURL: outputURL,
                overwrite: overwrite,
                isPreview: isPreview,
                previewDirectory: previewDirectory
            )
            invalidateMoviePreview()
            statusMessage("Cancelling the current preview to start the new \(isPreview ? "preview" : "export")…")
            return
        }
        guard movieExportCancellation == nil,
              renderQueueCancellation == nil,
              !timeline.clips.isEmpty,
              var project = episodeProject else {
            let action = isPreview ? "preview" : "export"
            statusMessage(
                "Open or create an episode project, add movie clips, and finish any current render before starting a movie \(action).",
                isError: true
            )
            return
        }
        project.movieTimeline = timeline
        episodeProject = project
        // An AI export renders what is open. Only the user decides to save it.
        if !fromAITool { markDirty() }
        guard fromAITool || saveProject(forceDialog: false),
              let savedProject = episodeProject,
              let savedProjectURL = currentSceneURL else {
            return
        }
        guard timeline.frameRate.isFinite,
              (1...120).contains(timeline.frameRate),
              timeline.clips.allSatisfy({ clip in
                  guard let shot = savedProject.shots.first(where: { $0.id == clip.shotID }) else { return false }
                  return clip.inFrame >= shot.sceneDocument.startFrame
                      && clip.outFrame <= shot.sceneDocument.endFrame
                      && clip.frameCount != nil
              }) else {
            let action = isPreview ? "preview" : "export"
            presentError("Could not \(action) movie", "The movie timeline has an invalid shot or frame range.")
            return
        }
        let totalFrames: Int
        do {
            totalFrames = try MovieRenderLimits.totalFrames(
                of: timeline.clips,
                limit: MovieRenderLimits.maximumFrames(isPreview: isPreview)
            )
        } catch MovieFrameLimitError.tooManyFrames(_) {
            if isPreview {
                presentError(
                    "Preview is too long",
                    "Movie previews are limited to 3,600 frames. Shorten the cut list to preview it, or use Export Movie for a full-length render."
                )
            } else {
                presentError("Could not export movie", "Movies are limited to 1,000,000 frames.")
            }
            return
        } catch {
            let action = isPreview ? "preview" : "export"
            presentError("Could not \(action) movie", "A shot has an invalid frame range.")
            return
        }
        invalidateMoviePreview()
        let workDirectory: URL
        if isPreview {
            guard let previewDirectory else {
                statusMessage("Could not prepare the movie preview.", isError: true)
                return
            }
            workDirectory = previewDirectory.appendingPathComponent("frames", isDirectory: true)
        } else {
            workDirectory = renderOutputDirectory().appendingPathComponent(
                "movie-work-\(UUID().uuidString)",
                isDirectory: true
            )
        }
        let token = RenderQueueCancellationToken()
        movieExportCancellation = token
        movieJobIsPreview = isPreview
        activeMoviePreviewDirectory = isPreview ? previewDirectory : nil
        let animationEnabled = options.animationEnabled
        showMovieExportProgress(totalFrames: totalFrames, outputURL: outputURL, isPreview: isPreview)

        Task.detached { [weak self] in
            var failure: String?
            do {
                try await MovieJob.run(
                    project: savedProject,
                    projectURL: savedProjectURL,
                    timeline: timeline,
                    workDirectory: workDirectory,
                    to: outputURL,
                    overwrite: overwrite,
                    maximumDimension: isPreview ? MovieRenderLimits.previewMaximumDimension : nil,
                    animationEnabled: animationEnabled,
                    isCancelled: { token.isCancelled },
                    progress: { stage, completed, total in
                        guard completed.isMultiple(of: 12) || completed == total else { return }
                        let offset: Int
                        let detail: String
                        switch stage {
                        case .rendering(let shot):
                            offset = 0
                            detail = "\(isPreview ? "Previewing" : "Rendering") \(shot) — \(completed) of \(total)"
                        case .encoding:
                            offset = total
                            detail = "Encoding \(isPreview ? "preview" : "movie") — \(completed) of \(total)"
                        }
                        DispatchQueue.main.async {
                            guard let self else { return }
                            self.updateMovieExportProgress(
                                completed: offset + completed, total: total * 2, detail: detail)
                            if fromAITool, offset == 0 { self.renderQueueCompletedFrames = completed }
                        }
                    }
                )
            } catch {
                if !token.isCancelled {
                    failure = error.localizedDescription
                }
            }
            if FileManager.default.fileExists(atPath: workDirectory.path) {
                do {
                    try FileManager.default.removeItem(at: workDirectory)
                } catch {
                    let cleanupMessage = "Could not remove temporary movie frames at \(workDirectory.path): \(error.localizedDescription)"
                    failure = [failure, cleanupMessage].compactMap { $0 }.joined(separator: "\n")
                }
            }
            if isPreview, (failure != nil || token.isCancelled), let previewDirectory,
               FileManager.default.fileExists(atPath: previewDirectory.path) {
                do {
                    try FileManager.default.removeItem(at: previewDirectory)
                } catch {
                    let cleanupMessage = "Could not remove temporary movie preview at \(previewDirectory.path): \(error.localizedDescription)"
                    failure = [failure, cleanupMessage].compactMap { $0 }.joined(separator: "\n")
                }
            }
            let wasCancelled = token.isCancelled
            DispatchQueue.main.async {
                self?.finishMovieJob(
                    outputURL: outputURL,
                    failure: failure,
                    cancelled: wasCancelled || token.isCancelled,
                    isPreview: isPreview,
                    previewDirectory: previewDirectory,
                    fromAITool: fromAITool
                )
            }
        }
    }

    private func showMovieExportProgress(totalFrames: Int, outputURL: URL, isPreview: Bool) {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 128),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        panel.title = isPreview ? "Movie Preview" : "Movie Export"
        panel.isReleasedWhenClosed = false
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 440, height: 128))
        let taskName = isPreview ? "preview" : "movie"
        let status = NSTextField(labelWithString: "Preparing \(totalFrames) frames for \(taskName)…")
        status.frame = NSRect(x: 20, y: 82, width: 400, height: 20)
        status.lineBreakMode = .byTruncatingMiddle
        let progress = NSProgressIndicator(frame: NSRect(x: 20, y: 52, width: 400, height: 16))
        progress.minValue = 0
        progress.maxValue = Double(max(totalFrames, 1) * 2)
        progress.isIndeterminate = false
        progress.style = .bar
        let destinationText = isPreview ? "Low-resolution preview · up to 960 px" : outputURL.path
        let destination = NSTextField(labelWithString: destinationText)
        destination.frame = NSRect(x: 20, y: 25, width: 310, height: 18)
        destination.font = NSFont.systemFont(ofSize: 10)
        destination.textColor = .secondaryLabelColor
        destination.lineBreakMode = .byTruncatingMiddle
        let cancel = ThemedButton(title: "Cancel", target: self, action: #selector(cancelMovieExport))
        StudioTheme.style(cancel, as: .secondary)
        cancel.frame = NSRect(x: 342, y: 18, width: 78, height: 30)
        content.addSubview(status)
        content.addSubview(progress)
        content.addSubview(destination)
        content.addSubview(cancel)
        panel.contentView = content
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        movieExportWindow = panel
        movieExportStatus = status
        movieExportProgress = progress
        movieExportCancelButton = cancel
    }

    private func updateMovieExportProgress(completed: Int, total: Int, detail: String) {
        movieExportProgress?.maxValue = Double(max(total, 1))
        movieExportProgress?.doubleValue = Double(completed)
        movieExportStatus?.stringValue = detail
    }

    @objc private func cancelMovieExport() {
        guard let movieExportCancellation else { return }
        movieExportCancellation.cancel()
        movieExportCancelButton?.isEnabled = false
        movieExportCancelButton?.title = "Cancelling…"
        movieExportStatus?.stringValue = "Cancelling after the current frame…"
    }

    private func finishMovieJob(
        outputURL: URL,
        failure: String?,
        cancelled: Bool,
        isPreview: Bool,
        previewDirectory: URL?,
        fromAITool: Bool
    ) {
        if fromAITool {
            renderQueueState = failure != nil ? "failed" : (cancelled ? "cancelled" : "completed")
            renderQueueError = failure
        }
        movieExportWindow?.close()
        movieExportWindow = nil
        movieExportStatus = nil
        movieExportProgress = nil
        movieExportCancelButton = nil
        movieExportCancellation = nil
        movieJobIsPreview = false
        activeMoviePreviewDirectory = nil
        if let failure {
            let action = isPreview ? "Movie preview" : "Movie export"
            statusMessage("\(action) failed: \(failure)", isError: true)
            // The AI reads the error itself; a dialog would block its next call.
            if !fromAITool { presentError("\(action) failed", failure) }
        } else if cancelled {
            if pendingMovieJob == nil {
                statusMessage(isPreview ? "Movie preview cancelled." : "Movie export cancelled.")
            }
        } else if isPreview, pendingMovieJob == nil, let previewDirectory {
            let preview = MoviePreviewWindow(
                url: outputURL,
                temporaryDirectory: previewDirectory,
                title: "Movie Preview — \(episodeProject?.name ?? "Untitled")",
                onClose: { [weak self] cleanupError in
                    if let cleanupError {
                        self?.statusMessage(cleanupError, isError: true)
                    }
                    self?.moviePreviewWindow = nil
                }
            )
            moviePreviewWindow = preview
            preview.show()
            statusMessage("Movie preview is ready. Edit the timeline and preview again to refresh it.")
        } else if pendingMovieJob == nil {
            statusMessage("Exported movie to \(outputURL.path)")
        }
        if let pending = pendingMovieJob {
            pendingMovieJob = nil
            startMovieJob(
                timeline: pending.timeline,
                to: pending.outputURL,
                overwrite: pending.overwrite,
                isPreview: pending.isPreview,
                previewDirectory: pending.previewDirectory
            )
        }
    }

    private func invalidateMoviePreview() {
        if movieJobIsPreview {
            movieExportCancellation?.cancel()
            movieExportStatus?.stringValue = "Cancelling preview because the timeline changed…"
            movieExportCancelButton?.isEnabled = false
        }
        moviePreviewWindow?.close()
        moviePreviewWindow = nil
    }

    @objc private func showRenderOutputFolder() {
        let outputURL = renderOutputDirectory()
        do {
            try FileManager.default.createDirectory(at: outputURL, withIntermediateDirectories: true)
        } catch {
            statusMessage("Could not create output folder: \(error.localizedDescription)", isError: true)
            return
        }
        guard NSWorkspace.shared.open(outputURL) else {
            statusMessage("Could not open output folder: \(outputURL.path)", isError: true)
            return
        }
        statusMessage("Opened output folder")
    }

    @objc private func renderCurrentFrame() {
        guard let animated = animatedScene(), let renderer = renderer,
              let doc = document, let base = baseScene else { return }
        let frame = timeline.currentFrame
        let outputURL = renderOutputDirectory()
            .appendingPathComponent(String(format: "frame_%04ld.png", frame))
        let width = doc.width
        let height = doc.height
        let style = doc.style.rawValue
        // Render Frame always uses the active shot camera, never the free view.
        let shotCamera = doc.shotCamera(sceneCenter: base.bounds.center)
        do {
            try FrameExporter.writePNG(
                scene: animated,
                camera: shotCamera,
                width: width,
                height: height,
                to: outputURL,
                settings: renderer.settings
            )
            let cameraName = doc.activeCamera?.name ?? "Default View"
            statusMessage("Saved \(outputURL.path) (\(width)×\(height), \(style), camera '\(cameraName)')")
        } catch {
            statusMessage("Render failed: \(error.localizedDescription)", isError: true)
        }
    }

    @objc private func renderCurrentShotSequence() {
        guard let document = document else { return }
        if episodeProject != nil, !storeActiveShotInProject() {
            statusMessage("Could not save the active shot into the episode project.", isError: true)
            return
        }
        let shotName = episodeProject?.shots.first(where: { $0.id == activeShotID })?.name ?? document.name
        startRenderQueue(
            shots: [RenderQueueShot(name: shotName, document: document, sourceURL: currentSceneURL)]
        )
    }

    @objc private func renderAllProjectShots() {
        guard episodeProject != nil,
              storeActiveShotInProject(),
              let project = episodeProject else {
            statusMessage("Open or create an episode project to render all shots.", isError: true)
            return
        }
        let shots = project.shots.map {
            RenderQueueShot(name: $0.name, document: $0.sceneDocument, sourceURL: currentSceneURL)
        }
        startRenderQueue(shots: shots)
    }

    @discardableResult
    private func startRenderQueue(shots: [RenderQueueShot]) -> Bool {
        guard renderQueueCancellation == nil else {
            statusMessage("A render queue is already running.", isError: true)
            return false
        }
        guard !shots.isEmpty, let totalFrames = renderQueueFrameCount(shots) else {
            statusMessage("The render range is empty or too large.", isError: true)
            return false
        }

        let outputRoot = renderOutputDirectory()
            .appendingPathComponent("renders-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: outputRoot, withIntermediateDirectories: true)
        } catch {
            presentError("Could not create render output folder", error.localizedDescription)
            return false
        }

        let token = RenderQueueCancellationToken()
        renderQueueCancellation = token
        renderQueueState = "running"
        renderQueueCompletedFrames = 0
        renderQueueTotalFrames = totalFrames
        renderQueueOutputURL = outputRoot
        renderQueueError = nil
        showRenderQueueProgress(totalFrames: totalFrames, outputRoot: outputRoot)
        let animate = options.animationEnabled

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var completedFrames = 0
            var failureMessage: String?

            for (shotIndex, shot) in shots.enumerated() {
                if token.isCancelled { break }
                do {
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
                    let shotDirectory = outputRoot.appendingPathComponent(
                        String(format: "shot_%02ld", shotIndex + 1),
                        isDirectory: true
                    )
                    let shotAnimator = StopMotionAnimator(
                        enabled: animate && shot.document.animationEnabled
                    )

                    var frame = shot.document.startFrame
                    while true {
                        if token.isCancelled { break }

                        let poseFrame = timeline.steppedFrame(forFrame: frame)
                        let evaluated = shot.document.evaluated(atFrame: poseFrame)
                        var renderScene = evaluated.makeScene(base: base)
                        if evaluated.animationEnabled && animate {
                            renderScene = shotAnimator.animatedScene(
                                renderScene,
                                time: timeline.steppedTime(forFrame: frame)
                            )
                        }
                        let outputURL = shotDirectory.appendingPathComponent(
                            String(format: "frame_%04ld.png", frame)
                        )
                        _ = try autoreleasepool {
                            try exporter.writePNG(
                                scene: renderScene,
                                camera: evaluated.shotCamera(sceneCenter: base.bounds.center),
                                width: evaluated.width,
                                height: evaluated.height,
                                to: outputURL,
                                settings: evaluated.renderSettings(atFrame: poseFrame),
                                updateMeshes: !evaluated.sceneCharacters.isEmpty
                            )
                        }

                        completedFrames += 1
                        let completed = completedFrames
                        let shotLabel = shot.name
                        let renderedFrame = frame
                        DispatchQueue.main.async {
                            self?.updateRenderQueueProgress(
                                completed: completed,
                                total: totalFrames,
                                shot: shotLabel,
                                frame: renderedFrame
                            )
                        }

                        if frame == shot.document.endFrame { break }
                        frame += 1
                    }
                } catch {
                    failureMessage = "Shot '\(shot.name)' failed: \(error.localizedDescription)"
                    break
                }
            }
            let cancelled = token.isCancelled
            let completed = completedFrames
            DispatchQueue.main.async {
                self?.finishRenderQueue(
                    outputRoot: outputRoot,
                    completedFrames: completed,
                    cancelled: cancelled,
                    failureMessage: failureMessage
                )
            }
        }
        return true
    }

    private func renderQueueFrameCount(_ shots: [RenderQueueShot]) -> Int? {
        var total = 0
        for shot in shots {
            let difference = shot.document.endFrame.subtractingReportingOverflow(shot.document.startFrame)
            guard !difference.overflow, difference.partialValue >= 0 else { return nil }
            let count = difference.partialValue.addingReportingOverflow(1)
            guard !count.overflow else { return nil }
            let newTotal = total.addingReportingOverflow(count.partialValue)
            guard !newTotal.overflow else { return nil }
            total = newTotal.partialValue
        }
        return total
    }

    private func showRenderQueueProgress(totalFrames: Int, outputRoot: URL) {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 128),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        panel.title = "Render Queue"
        panel.isReleasedWhenClosed = false

        let content = NSView(frame: NSRect(x: 0, y: 0, width: 440, height: 128))
        let status = NSTextField(labelWithString: "Preparing \(totalFrames) frames…")
        status.frame = NSRect(x: 20, y: 82, width: 400, height: 20)
        status.lineBreakMode = .byTruncatingMiddle

        let progress = NSProgressIndicator(frame: NSRect(x: 20, y: 52, width: 400, height: 16))
        progress.minValue = 0
        progress.maxValue = Double(totalFrames)
        progress.doubleValue = 0
        progress.isIndeterminate = false
        progress.style = .bar

        let destination = NSTextField(labelWithString: outputRoot.path)
        destination.frame = NSRect(x: 20, y: 25, width: 310, height: 18)
        destination.font = NSFont.systemFont(ofSize: 10)
        destination.textColor = .secondaryLabelColor
        destination.lineBreakMode = .byTruncatingMiddle

        let cancel = ThemedButton(title: "Cancel", target: self, action: #selector(cancelRenderQueue))
        StudioTheme.style(cancel, as: .secondary)
        cancel.frame = NSRect(x: 342, y: 18, width: 78, height: 30)

        content.addSubview(status)
        content.addSubview(progress)
        content.addSubview(destination)
        content.addSubview(cancel)
        panel.contentView = content
        panel.center()
        panel.makeKeyAndOrderFront(nil)

        renderQueueWindow = panel
        renderQueueStatus = status
        renderQueueProgress = progress
        renderQueueCancelButton = cancel
    }

    private func updateRenderQueueProgress(completed: Int, total: Int, shot: String, frame: Int) {
        renderQueueCompletedFrames = completed
        renderQueueTotalFrames = total
        renderQueueProgress?.doubleValue = Double(completed)
        renderQueueStatus?.stringValue = "\(shot) — frame \(frame) (\(completed) of \(total))"
    }

    @objc private func cancelRenderQueue() {
        guard let cancellation = renderQueueCancellation else { return }
        cancellation.cancel()
        renderQueueState = "cancelling"
        renderQueueCancelButton?.isEnabled = false
        renderQueueCancelButton?.title = "Cancelling…"
        renderQueueStatus?.stringValue = "Cancelling after the current frame…"
    }

    private func finishRenderQueue(
        outputRoot: URL,
        completedFrames: Int,
        cancelled: Bool,
        failureMessage: String?
    ) {
        renderQueueWindow?.close()
        renderQueueWindow = nil
        renderQueueStatus = nil
        renderQueueProgress = nil
        renderQueueCancelButton = nil
        renderQueueCancellation = nil

        if let failureMessage = failureMessage {
            renderQueueState = "failed"
            renderQueueError = failureMessage
            statusMessage(failureMessage, isError: true)
            presentError("Render queue failed", failureMessage)
        } else if cancelled {
            renderQueueState = "cancelled"
            statusMessage("Render queue cancelled after \(completedFrames) frames. Output: \(outputRoot.path)")
        } else {
            renderQueueState = "completed"
            statusMessage("Rendered \(completedFrames) frames to \(outputRoot.path)")
        }
    }

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self, self.window?.isKeyWindow == true else { return event }
            if self.window?.firstResponder is NSTextView {
                return event
            }
            if !event.modifierFlags.intersection([.command, .option]).isEmpty {
                return event
            }
            switch event.keyCode {
            case 49: // Space
                self.togglePlayback()
                return nil
            case 123: // Left arrow
                self.stepBackward()
                return nil
            case 124: // Right arrow
                self.stepForward()
                return nil
            case 15: // R
                self.renderCurrentFrame()
                return nil
            case 40: // K
                if event.modifierFlags.contains(.shift) {
                    self.removeKeyframeAction()
                } else {
                    self.addKeyframeAction()
                }
                return nil
            case 51, 117: // Delete / Forward Delete
                guard self.editorPanel?.currentSelection != nil else { return event }
                self.editorPanel?.deleteCurrentSelection()
                return nil
            default:
                return event
            }
        }
    }

    // MARK: - Playback timer

    private func startTimer() {
        stopTimer()
        lastTickTime = CACurrentMediaTime()
        let timer = Timer(
            timeInterval: 1.0 / 60.0,
            target: self,
            selector: #selector(tick(_:)),
            userInfo: nil,
            repeats: true
        )
        RunLoop.main.add(timer, forMode: .common)
        playTimer = timer
    }

    private func stopTimer() {
        playTimer?.invalidate()
        playTimer = nil
    }

    @objc private func tick(_ timer: Timer) {
        let now = CACurrentMediaTime()
        let delta = now - lastTickTime
        lastTickTime = now
        let beforeFrame = timeline.currentFrame
        let beforePose = timeline.steppedCurrentFrame
        timeline.advance(bySeconds: delta)
        if timeline.currentFrame != beforeFrame {
            if timeline.steppedCurrentFrame != beforePose {
                frameDidChange()
            } else {
                updateLabels()
                updateTimelineView()
            }
        }
    }

    // MARK: - MTKViewDelegate

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        view.needsDisplay = true
    }

    func draw(in view: MTKView) {
        guard let renderer = renderer,
              let queue = commandQueue,
              let animated = animatedScene(),
              view.drawableSize.width > 0,
              view.drawableSize.height > 0,
              let pass = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let commandBuffer = queue.makeCommandBuffer() else {
            return
        }
        let width = Int(view.drawableSize.width)
        let height = Int(view.drawableSize.height)
        renderer.filmQuality = isRefiningView ? .still : .interactive
        filmRefinement?.cancel()
        filmRefinement = nil
        if renderer.settings.mode == .film, !isRefiningView, !timeline.isPlaying {
            // Once the view rests, draw it again with more care.
            let refinement = DispatchWorkItem { [weak self] in
                self?.isRefiningView = true
                self?.renderView?.needsDisplay = true
            }
            filmRefinement = refinement
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: refinement)
        }
        isRefiningView = false
        do {
            try renderer.render(
                commandBuffer: commandBuffer,
                scene: animated,
                camera: viewCamera(),
                width: width,
                height: height,
                targetPass: pass
            )
        } catch {
            statusMessage("Render failed: \(error.localizedDescription)", isError: true)
            return
        }
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }
}
#endif
