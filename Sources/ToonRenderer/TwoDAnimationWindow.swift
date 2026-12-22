#if os(macOS)
import AppKit
import AVFoundation
import UniformTypeIdentifiers
import ToonCore
import ToonMetal

@MainActor
final class TwoDAnimationWindow: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    private var document: TwoDAnimationDocument
    private var documentURL: URL?
    private var selectedLayerID: UUID?
    private var currentFrame: Int
    private var isDirty = false
    private var isUpdatingControls = false
    private var isPlaying = false
    private var playTimer: Timer?
    var onClose: (() -> Void)?
    var onNewProject: (() -> Void)?
    /// Opens the Glass Lung template/guide (owned by the app delegate,
    /// which also handles opening template scenes / starting from it).
    var onShowTemplate: (() -> Void)?
    /// Opens the app's MCP Server panel (status, config, start/stop).
    var onShowMCP: (() -> Void)?
    /// Places a generated .glb into the 3D scene (or opens it as a new 3D scene).
    var meshSceneImporter: ((URL) -> Bool)?
    private let copilotPanel = CopilotPanelWindow()
    private var shadersWindow: ShadersWindow?
    private let shaderPreviewCache = TwoDImageCache()
    private var puppetWindow: PuppetWindow?
    private static let documentType = UTType(filenameExtension: "toon2d") ?? .json

    var hasUnsavedChanges: Bool { isDirty }

    // MARK: MCP access

    /// The document the live MCP bridge edits (see TwoDStudioSession).
    var mcpDocument: TwoDAnimationDocument { document }
    var mcpDocumentURL: URL? { documentURL }

    /// Applies a document produced by an MCP 2D tool, recording undo when
    /// the artwork changed and refreshing the stage.
    func applyMCPDocument(
        _ newDocument: TwoDAnimationDocument,
        url: URL?,
        isDirty dirty: Bool
    ) {
        if newDocument != document {
            recordUndo(document)
        }
        stopPlayback()
        document = newDocument
        documentURL = url
        invalidateCachedFrames()
        isDirty = dirty
        clampSelectionAndFrame()
        updateViews()
        window.orderFront(nil)
    }

    private let window: NSWindow
    private let layerTable = NSTableView()
    private let layerScroll = NSScrollView()
    private let canvasView = TwoDCanvasView()
    private let exposureSheet = TwoDExposureSheetView()
    private let playButton = ThemedButton(title: "", target: nil, action: nil)
    private var paletteButtons: [NSButton] = []
    private let palettePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private var paletteContainer: NSStackView?
    private var lookButton: NSButton?
    private let frameField = NSTextField(string: "0")
    private let onionCheckbox = NSButton(checkboxWithTitle: "Onion Skin", target: nil, action: nil)
    private let timingChartCheckbox = NSButton(checkboxWithTitle: "Timing Chart", target: nil, action: nil)
    private let guidesCheckbox = NSButton(checkboxWithTitle: "Guides", target: nil, action: nil)
    private let brushWidthField = NSTextField(string: "4")
    private let colorWell = NSColorWell()
    private let colorWheel = ColorWheelView()
    private let switchPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let easingPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let fxKindPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let fxAmountSlider = NSSlider(value: 60, minValue: 0, maxValue: 100, target: nil, action: nil)
    private let fxSpeedSlider = NSSlider(value: 100, minValue: 10, maxValue: 400, target: nil, action: nil)
    private let fxAmountLabel = NSTextField(labelWithString: "60%")
    private let fxSpeedLabel = NSTextField(labelWithString: "1.0×")
    private let fxCycleField = NSTextField(string: "192")
    private let perfThreadsPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let perfCachePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let perfSummaryLabel = NSTextField(labelWithString: "")
    private var documentRevision = 0
    private var frameCache = TwoDFrameCache(
        capacityBytes: TwoDPerformanceStore.settings.cacheBytes / 2)
    private let sharedImageCache = TwoDImageCache()
    private var sculptUndoSnapshot: TwoDAnimationDocument?
    private var switchChildIDs: [UUID] = []
    private var drawingTool: TwoDDrawingTool = .greasePencil
    private var toolSettings: [TwoDBrushKind: TwoDBrushSettings] = Dictionary(
        uniqueKeysWithValues: TwoDBrushKind.allCases.map { ($0, $0.defaultSettings) })
    private var toolButtons: [TwoDDrawingTool: NSButton] = [:]
    private let sizeSlider = NSSlider(value: 14, minValue: 1, maxValue: 240, target: nil, action: nil)
    private let densitySlider = NSSlider(value: 85, minValue: 1, maxValue: 100, target: nil, action: nil)
    private let hardnessSlider = NSSlider(value: 55, minValue: 0, maxValue: 100, target: nil, action: nil)
    private let stabilizerSlider = NSSlider(value: 35, minValue: 0, maxValue: 100, target: nil, action: nil)
    private let opacitySlider = NSSlider(value: 100, minValue: 0, maxValue: 100, target: nil, action: nil)
    private let taperSlider = NSSlider(value: 65, minValue: 0, maxValue: 100, target: nil, action: nil)
    private let textureSlider = NSSlider(value: 0, minValue: 0, maxValue: 100, target: nil, action: nil)
    private let paperCheckbox = NSButton(checkboxWithTitle: "Paper Grain", target: nil, action: nil)
    private let paperSlider = NSSlider(value: 35, minValue: 0, maxValue: 100, target: nil, action: nil)
    private let paperValueLabel = NSTextField(labelWithString: "35%")
    private let sizeValueLabel = NSTextField(labelWithString: "14")
    private let densityValueLabel = NSTextField(labelWithString: "85%")
    private let hardnessValueLabel = NSTextField(labelWithString: "55%")
    private let stabilizerValueLabel = NSTextField(labelWithString: "35%")
    private let opacityValueLabel = NSTextField(labelWithString: "100%")
    private let taperValueLabel = NSTextField(labelWithString: "65%")
    private let textureValueLabel = NSTextField(labelWithString: "0%")
    private var brushSwatchButtons: [TwoDBrushKind: NSButton] = [:]
    private let holdLabel = NSTextField(labelWithString: "Hold: –")
    private let lagField = NSTextField(string: "3")
    private let fpsField = NSTextField(string: "24")
    private let startFrameField = NSTextField(string: "0")
    private let endFrameField = NSTextField(string: "47")
    // Audio panel (0.23.0)
    private let audioStrip = TwoDAudioStripView()
    private var audioPanelContainer: NSView?
    private var audioPanelToggleButton: NSButton?
    private var timelineHeightConstraint: NSLayoutConstraint?
    private var timelineHeightWhenAudioShown: CGFloat?
    private var isAudioPanelVisible = TwoDAudioPanelPreferences.isVisible()
    private let audioPlayback = TwoDAudioPlaybackEngine()
    private let audioRecorder = TwoDAudioRecorder()
    private var selectedAudioTrackID: UUID?
    private var selectedAudioClipID: UUID?
    private var audioEditSnapshot: TwoDAnimationDocument?
    private var waveformRequests: Set<String> = []
    private var lastScrubTime = Date.distantPast
    private var countInTimer: Timer?
    private var recordingStartFrame = 0
    private let audioStatusLabel = NSTextField(labelWithString: "")
    private let audioClipLabel = NSTextField(labelWithString: "No clip selected")
    private let audioTrackLabel = NSTextField(labelWithString: "Track: —")
    private let clipVolumeSlider = NSSlider(value: 100, minValue: 0, maxValue: 200, target: nil, action: nil)
    private let clipPanSlider = NSSlider(value: 0, minValue: -100, maxValue: 100, target: nil, action: nil)
    private let clipFadeInSlider = NSSlider(value: 0, minValue: 0, maxValue: 96, target: nil, action: nil)
    private let clipFadeOutSlider = NSSlider(value: 0, minValue: 0, maxValue: 96, target: nil, action: nil)
    private let trackVolumeSlider = NSSlider(value: 100, minValue: 0, maxValue: 200, target: nil, action: nil)
    private let trackPanSlider = NSSlider(value: 0, minValue: -100, maxValue: 100, target: nil, action: nil)
    private let masterVolumeSlider = NSSlider(value: 100, minValue: 0, maxValue: 200, target: nil, action: nil)
    private let clipVolumeLabel = NSTextField(labelWithString: "100%")
    private let clipPanLabel = NSTextField(labelWithString: "C")
    private let clipFadeInLabel = NSTextField(labelWithString: "0f")
    private let clipFadeOutLabel = NSTextField(labelWithString: "0f")
    private let trackVolumeLabel = NSTextField(labelWithString: "100%")
    private let trackPanLabel = NSTextField(labelWithString: "C")
    private let masterVolumeLabel = NSTextField(labelWithString: "100%")
    private let clipLoopCheckbox = NSButton(checkboxWithTitle: "Loop", target: nil, action: nil)
    private let clipMuteCheckbox = NSButton(checkboxWithTitle: "Mute clip", target: nil, action: nil)
    private let normalizeCheckbox = NSButton(checkboxWithTitle: "Normalize exports (-1 dB)", target: nil, action: nil)
    private let countInCheckbox = NSButton(checkboxWithTitle: "Count-in", target: nil, action: nil)
    private let cuePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let audioLevelMeter = TwoDAudioLevelMeterView()
    private var recordButton: NSButton = ThemedButton(title: "Record", target: nil, action: nil)
    // Audio effects rack (0.25.0)
    private let fxTargetPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let fxPresetPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let fxAddPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let fxChainPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let fxBypassCheckbox = NSButton(checkboxWithTitle: "Bypass", target: nil, action: nil)
    private var fxParamSliders: [NSSlider] = (0..<7).map { _ in
        NSSlider(value: 500, minValue: 0, maxValue: 1000, target: nil, action: nil)
    }
    private var fxParamLabels: [NSTextField] = (0..<7).map { _ in
        NSTextField(labelWithString: "")
    }
    private var fxParamValueLabels: [NSTextField] = (0..<7).map { _ in
        NSTextField(labelWithString: "")
    }
    private var fxParamRows: [NSStackView] = []
    private var selectedEffectID: UUID?
    private let fxStatusLabel = NSTextField(labelWithString: "")
    private let loudnessPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let duckCheckbox = NSButton(checkboxWithTitle: "Auto-duck under dialogue", target: nil, action: nil)
    private let duckAmountSlider = NSSlider(value: 8, minValue: 0, maxValue: 24, target: nil, action: nil)
    private let duckAmountLabel = NSTextField(labelWithString: "8 dB")
    private let clipRateSlider = NSSlider(value: 100, minValue: 25, maxValue: 400, target: nil, action: nil)
    private let clipRateLabel = NSTextField(labelWithString: "1.00×")
    private let clipPitchSlider = NSSlider(value: 0, minValue: -12, maxValue: 12, target: nil, action: nil)
    private let clipPitchLabel = NSTextField(labelWithString: "0 st")
    private let spectrogramCheckbox = NSButton(checkboxWithTitle: "Spectral view", target: nil, action: nil)
    private let takePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let loopRecordCheckbox = NSButton(checkboxWithTitle: "Loop record (punch region)", target: nil, action: nil)
    private var punchTimer: Timer?
    private var loopRecordingActive = false
    private var recordingClipID: UUID?
    private var recordingStartedAt = Date.distantPast
    // Lip-sync preview state
    private var lipSyncSamples: [Float] = []
    private var lipSyncSampleRate: Double = 48_000
    private var lipSyncStartFrame = 0
    private var lipSyncEndFrame = 0
    private var lipSyncChildIDs: [UUID] = []
    private var lipSyncPreviewLabel: NSTextField?
    private var lipSyncSensitivitySlider: NSSlider?
    private var undoStack: [TwoDAnimationDocument] = []
    private var redoStack: [TwoDAnimationDocument] = []
    private let undoLimit = 100
    private let transformFields: [String: NSTextField] = [
        "x": NSTextField(string: "0"),
        "y": NSTextField(string: "0"),
        "rotation": NSTextField(string: "0"),
        "scaleX": NSTextField(string: "1"),
        "scaleY": NSTextField(string: "1"),
        "pivotX": NSTextField(string: "0"),
        "pivotY": NSTextField(string: "0"),
    ]

    init(document: TwoDAnimationDocument = .celAnimationTemplate(), documentURL: URL? = nil) {
        self.document = document
        self.documentURL = documentURL
        selectedLayerID = Self.defaultLayerID(in: document)
        currentFrame = document.startFrame
        let visibleFrame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let initialWidth = min(1320, max(1100, visibleFrame.width - 40))
        let initialHeight = min(940, max(560, visibleFrame.height - 56))
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: initialWidth, height: initialHeight),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        super.init()
        window.isReleasedWhenClosed = false
        window.delegate = self
        buildWindow()
        updateViews()
    }

    func show() {
        window.center()
        if let visible = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame {
            var frame = window.frame
            frame.origin.x = max(visible.minX, min(frame.origin.x, visible.maxX - frame.width))
            frame.origin.y = max(visible.minY, min(frame.origin.y, visible.maxY - frame.height))
            window.setFrame(frame, display: false)
        }
        window.makeKeyAndOrderFront(nil)
    }

    /// Bring the existing window forward without re-centering it.
    func bringToFront() {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Replace the open document (template scene / start-from-template),
    /// asking about unsaved changes first. Returns false on cancel.
    @discardableResult
    func replaceDocument(
        _ newDocument: TwoDAnimationDocument,
        url: URL?,
        isDirty dirty: Bool
    ) -> Bool {
        guard confirmDiscardIfNeeded() else { return false }
        stopPlayback()
        document = newDocument
        documentURL = url
        selectedLayerID = Self.defaultLayerID(in: document)
        currentFrame = document.startFrame
        isDirty = dirty
        undoStack.removeAll()
        redoStack.removeAll()
        updateViews()
        bringToFront()
        return true
    }

    @discardableResult
    func startNewDocument() -> Bool {
        guard confirmDiscardIfNeeded() else { return false }
        stopPlayback()
        document = TwoDAnimationDocument.celAnimationTemplate()
        documentURL = nil
        invalidateCachedFrames()
        selectedLayerID = Self.defaultLayerID(in: document)
        currentFrame = document.startFrame
        isDirty = false
        undoStack.removeAll()
        redoStack.removeAll()
        updateViews()
        return true
    }

    /// Asks about unsaved 2D changes and closes the window for a replacement
    /// production. Returns false when the user cancels.
    func closeForReplacement() -> Bool {
        guard confirmDiscardIfNeeded() else { return false }
        stopPlayback()
        isDirty = false
        window.close()
        return true
    }

    @objc private func newProjectAction() {
        onNewProject?()
    }

    private static func defaultLayerID(in document: TwoDAnimationDocument) -> UUID? {
        document.layers.last(where: { $0.kind == .drawing })?.id ?? document.layers.first?.id
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        document.flattenedLayers.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard document.flattenedLayers.indices.contains(row) else { return nil }
        let entry = document.flattenedLayers[row]
        let label = NSTextField(labelWithString: "\(String(repeating: "  ", count: entry.depth))\(entry.layer.isVisible ? "●" : "○") \(entry.layer.name)")
        label.lineBreakMode = .byTruncatingTail
        label.textColor = entry.layer.isVisible ? .labelColor : .secondaryLabelColor
        return label
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isUpdatingControls else { return }
        let row = layerTable.selectedRow
        selectedLayerID = document.flattenedLayers.indices.contains(row)
            ? document.flattenedLayers[row].layer.id
            : nil
        updateViews()
    }

    @objc private func openDocument() {
        guard confirmDiscardIfNeeded() else { return }
        stopPlayback()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [Self.documentType]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        StudioWorkspace.prepare(panel, folder: StudioWorkspace.scenesURL)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            document = try TwoDAnimationDocument.load(from: url)
            documentURL = url
            invalidateCachedFrames()
            selectedLayerID = Self.defaultLayerID(in: document)
            currentFrame = document.startFrame
            isDirty = false
            undoStack.removeAll()
            redoStack.removeAll()
            updateViews()
        } catch {
            showError("Could Not Open 2D Animation", error.localizedDescription)
        }
    }

    @objc private func saveDocumentAction() {
        _ = saveDocument()
    }

    @discardableResult
    private func saveDocument(forceDialog: Bool = false) -> Bool {
        let previousDocumentURL = documentURL
        if forceDialog || documentURL == nil {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [Self.documentType]
            panel.nameFieldStringValue = "\(document.name).toon2d"
            if let currentURL = documentURL {
                panel.directoryURL = currentURL.deletingLastPathComponent()
            } else {
                StudioWorkspace.prepare(panel, folder: StudioWorkspace.scenesURL)
            }
            guard panel.runModal() == .OK, let url = panel.url else { return false }
            documentURL = url.pathExtension.lowercased() == "toon2d"
                ? url
                : url.appendingPathExtension("toon2d")
        }
        guard let documentURL else { return false }
        do {
            // Rebase imported assets so the saved scene is portable:
            // imports made before the first save stored paths relative
            // to the workspace Scenes folder (or absolute), and saving
            // elsewhere must copy/rewrite them, not strand them.
            let previousURL = previousDocumentURL
                ?? StudioWorkspace.scenesURL
                    .appendingPathComponent("untitled.toon2d")
            try document.saveRebasingAssets(
                to: documentURL, previousDocumentURL: previousURL)
            isDirty = false
            updateTitle()
            return true
        } catch {
            showError("Could Not Save 2D Animation", error.localizedDescription)
            return false
        }
    }

    func saveForTermination() -> Bool {
        stopPlayback()
        return saveDocument()
    }

    func stopForTermination() {
        stopPlayback()
    }

    var isKeyWindow: Bool { window.isKeyWindow }

    @discardableResult
    func saveFromMenu(forceDialog: Bool = false) -> Bool {
        stopPlayback()
        return saveDocument(forceDialog: forceDialog)
    }

    /// Undo, redo and transport for the MCP bridge. Returns false when
    /// there is nothing to undo or redo.
    func performMCPHistory(redo: Bool) -> Bool {
        guard !(redo ? redoStack : undoStack).isEmpty else { return false }
        stopPlayback()
        if redo { performRedo() } else { performUndo() }
        return true
    }

    func performMCPTransport(action: String, frame: Int?) -> [String: Any]? {
        switch action {
        case "status": break
        case "play": if !isPlaying { togglePlayback() }
        case "stop": stopPlayback()
        case "seek":
            guard let frame else { return nil }
            stopPlayback()
            seek(to: frame)
        default: return nil
        }
        return [
            "playing": isPlaying, "frame": currentFrame,
            "start_frame": document.startFrame, "end_frame": document.endFrame,
        ]
    }

    func performUndo() {
        guard let previous = undoStack.popLast() else {
            NSSound.beep()
            return
        }
        redoStack.append(document)
        document = previous
        invalidateCachedFrames()
        clampSelectionAndFrame()
        isDirty = true
        updateViews()
    }

    func performRedo() {
        guard let next = redoStack.popLast() else {
            NSSound.beep()
            return
        }
        undoStack.append(document)
        document = next
        invalidateCachedFrames()
        clampSelectionAndFrame()
        isDirty = true
        updateViews()
    }

    private func recordUndo(_ previous: TwoDAnimationDocument) {
        undoStack.append(previous)
        if undoStack.count > undoLimit {
            undoStack.removeFirst(undoStack.count - undoLimit)
        }
        redoStack.removeAll()
    }

    private func clampSelectionAndFrame() {
        if let selectedLayerID, !document.layers.contains(where: { $0.id == selectedLayerID }) {
            self.selectedLayerID = Self.defaultLayerID(in: document)
        }
        currentFrame = min(max(currentFrame, document.startFrame), document.endFrame)
    }

    @objc private func addDrawingLayer() {
        addLayer(kind: .drawing, parentID: nil)
    }

    @objc private func addCutoutLayer() {
        addLayer(kind: .cutout, parentID: nil)
    }

    @objc private func addFXLayer() {
        let kind = TwoDFXKind.allCases[
            min(max(fxKindPopup.indexOfSelectedItem, 0), TwoDFXKind.allCases.count - 1)]
        let number = document.layers.filter { $0.kind == .fx }.count + 1
        var name = "\(kind.displayName) FX"
        if document.layers.contains(where: { $0.name == name }) {
            name = "\(kind.displayName) FX \(number)"
        }
        let previous = document
        guard let id = document.addFXLayer(
            name: name,
            settings: TwoDFXSettings(
                kind: kind,
                amount: Float(fxAmountSlider.doubleValue) / 100,
                speed: Float(fxSpeedSlider.doubleValue) / 100,
                color: vec4(from: colorWell.color))
        ) else {
            showError("Could Not Add FX Layer", "The effect settings are invalid.")
            return
        }
        recordUndo(previous)
        selectedLayerID = id
        markChanged()
    }

    @objc private func fxSettingsChanged() {
        fxAmountLabel.stringValue = "\(Int(fxAmountSlider.doubleValue.rounded()))%"
        fxSpeedLabel.stringValue = String(
            format: "%.1f×", fxSpeedSlider.doubleValue / 100)
        guard let selectedLayerID,
              let layer = document.layers.first(where: { $0.id == selectedLayerID }),
              layer.kind == .fx, var settings = layer.fx else { return }
        settings.kind = TwoDFXKind.allCases[
            min(max(fxKindPopup.indexOfSelectedItem, 0), TwoDFXKind.allCases.count - 1)]
        settings.amount = Float(fxAmountSlider.doubleValue) / 100
        settings.speed = Float(fxSpeedSlider.doubleValue) / 100
        settings.color = vec4(from: colorWell.color)
        if let cycle = Int(fxCycleField.stringValue), cycle >= 1 {
            settings.cycleFrames = cycle
        }
        if document.setFXSettings(settings, forLayer: selectedLayerID) {
            isDirty = true
            canvasView.document = document
            updateTitle()
        }
    }

    @objc private func keyFXAmount() {
        guard let selectedLayerID,
              let layer = document.layers.first(where: { $0.id == selectedLayerID }),
              layer.kind == .fx else {
            showError("No FX Layer Selected", "Select an FX layer, set Amount, then key it at the playhead.")
            return
        }
        let previous = document
        guard document.setFXAmountKey(
            amount: Float(fxAmountSlider.doubleValue) / 100,
            forLayer: selectedLayerID, atFrame: currentFrame
        ) else {
            showError("Could Not Key FX Amount", "The frame is outside the document range.")
            return
        }
        recordUndo(previous)
        markChanged()
    }

    /// Keys Shadow Wipe edge position (Amount slider = position 0...1).
    @objc private func keyFXPosition() {
        guard let selectedLayerID,
              let layer = document.layers.first(where: { $0.id == selectedLayerID }),
              layer.kind == .fx else {
            showError("No FX Layer Selected", "Select a Shadow Wipe layer, set Amount as the edge position, then key it at the playhead.")
            return
        }
        let previous = document
        guard document.setFXPositionKey(
            position: Float(fxAmountSlider.doubleValue) / 100,
            forLayer: selectedLayerID, atFrame: currentFrame
        ) else {
            showError("Could Not Key FX Position", "The frame is outside the document range.")
            return
        }
        recordUndo(previous)
        markChanged()
    }

    /// Flattens smudge patches on the selected cel into one patch.
    @objc private func mergePaint() {
        guard let selectedLayerID else { return }
        let previous = document
        let merged = document.mergePatches(
            onLayer: selectedLayerID, atFrame: currentFrame)
        guard merged > 1 else {
            showError("Nothing to Merge", "This cel has fewer than two smudge patches. Patches also auto-merge as you smudge.")
            return
        }
        recordUndo(previous)
        markChanged()
    }

    @objc private func performanceChanged() {
        var settings = TwoDPerformanceStore.settings
        let threadChoices = [0, 2, 4, 6, 8, 12, 16]
        settings.threads = threadChoices[
            min(max(perfThreadsPopup.indexOfSelectedItem, 0), threadChoices.count - 1)]
        let cacheChoices = [1024, 2048, 4096, 8192]
        settings.cacheMegabytes = cacheChoices[
            min(max(perfCachePopup.indexOfSelectedItem, 0), cacheChoices.count - 1)]
        TwoDPerformanceStore.settings = settings
        frameCache = TwoDFrameCache(capacityBytes: settings.cacheBytes / 2)
        perfSummaryLabel.stringValue = TwoDPerformanceStore.summary
        canvasView.performance = settings
    }

    @objc private func addChildLayer() {
        guard let selectedLayerID else {
            showError("No Parent Layer", "Select a layer before adding a child layer.")
            return
        }
        let parentKind = document.layers.first(where: { $0.id == selectedLayerID })?.kind
        addLayer(kind: parentKind == .switchGroup ? .drawing : .cutout, parentID: selectedLayerID)
    }

    private func addLayer(kind: TwoDLayerKind, parentID: UUID?) {
        let number = document.layers.filter { $0.kind == kind }.count + 1
        let name: String
        switch kind {
        case .drawing: name = "Drawing \(number)"
        case .cutout: name = "Cutout \(number)"
        case .switchGroup: name = "Switch \(number)"
        case .fx: name = "FX \(number)"
        }
        let previous = document
        guard let id = document.addLayer(name: name, kind: kind, parentID: parentID) else {
            showError("Could Not Add Layer", "The requested parent layer is not in this document.")
            return
        }
        recordUndo(previous)
        selectedLayerID = id
        markChanged()
    }

    /// Adds a Moho-style switch layer with three mouth-ready child drawings
    /// (closed → half → open). Only one child shows at a time.
    @objc private func addSwitchLayer() {
        var number = document.layers.filter { $0.kind == .switchGroup }.count + 1
        while document.layers.contains(where: { $0.name == "Switch \(number)" }) {
            number += 1
        }
        let childNames = ["Closed", "Half", "Open"].map { "Switch \(number) \($0)" }
        let previous = document
        guard let switchID = document.addSwitchLayer(
            name: "Switch \(number)", alternativeNames: childNames
        ) else {
            showError("Could Not Add Switch", "The switch layer could not be created.")
            return
        }
        recordUndo(previous)
        selectedLayerID = document.switchChildren(of: switchID).first?.id ?? switchID
        markChanged()
    }

    /// The selected switch layer, or the switch layer that owns the selected
    /// child layer (or one of its descendants).
    private func switchGroup(forSelectedLayer id: UUID?) -> TwoDLayer? {
        guard let id else { return nil }
        var current = document.layers.first(where: { $0.id == id })
        if current?.kind == .switchGroup { return current }
        while let layer = current, let parentID = layer.parentID {
            guard let parent = document.layers.first(where: { $0.id == parentID }) else { return nil }
            if parent.kind == .switchGroup { return parent }
            current = parent
        }
        return nil
    }

    private func updateSwitchControls() {
        let group = switchGroup(forSelectedLayer: selectedLayerID)
        let children = group.map { document.switchChildren(of: $0.id) } ?? []
        switchChildIDs = children.map(\.id)
        let titles = children.isEmpty ? ["—"] : children.map(\.name)
        if switchPopup.itemTitles != titles {
            switchPopup.removeAllItems()
            switchPopup.addItems(withTitles: titles)
        }
        switchPopup.isEnabled = !children.isEmpty
        if let group,
           let current = document.switchChildID(forSwitch: group.id, atFrame: currentFrame),
           let index = children.firstIndex(where: { $0.id == current }) {
            switchPopup.selectItem(at: index)
        } else {
            switchPopup.selectItem(at: 0)
        }
        switchPopup.toolTip = group.map {
            "Choose the child drawing '\($0.name)' shows at this frame"
        } ?? "Select a switch layer or one of its children"
    }

    @objc private func switchPopupChanged() {
        guard let group = switchGroup(forSelectedLayer: selectedLayerID) else { return }
        let index = switchPopup.indexOfSelectedItem
        guard switchChildIDs.indices.contains(index) else { return }
        setSwitchChild(
            switchLayerID: group.id, atFrame: currentFrame, childLayerID: switchChildIDs[index]
        )
    }

    @objc private func keySwitchAction() {
        switchPopupChanged()
    }

    private func setSwitchChild(switchLayerID: UUID, atFrame frame: Int, childLayerID: UUID) {
        let previous = document
        guard document.setSwitchKey(
            frame: frame, childLayerID: childLayerID, forSwitch: switchLayerID
        ) else {
            showError("Could Not Set Switch", "Select a switch layer and one of its child layers.")
            return
        }
        guard document != previous else {
            updateSwitchControls()
            return
        }
        recordUndo(previous)
        markChanged()
    }

    private func removeSwitchKey(switchLayerID: UUID, atFrame frame: Int) {
        let previous = document
        guard document.removeSwitchKey(forSwitch: switchLayerID, atFrame: frame) else { return }
        recordUndo(previous)
        markChanged()
    }

    /// Lip sync from a dialogue clip (or a chosen voice file):
    /// loudness + spectral bands classify closed/half/open/wide/
    /// round mouths, previewed with key counts and a sensitivity
    /// slider before applying. Keys land on twos; one undo entry.
    @objc private func runLipSync() {
        guard let group = switchGroup(forSelectedLayer: selectedLayerID) else {
            showError("No Switch Layer", "Add a switch layer or select one of its children before running lip sync. Order children closed → half → open → wide → round.")
            return
        }
        let children = document.switchChildren(of: group.id)
        guard !children.isEmpty else {
            showError("No Switch Children", "The switch layer has no child drawings.")
            return
        }
        // Prefer the selected dialogue clip, else a dialogue clip at
        // the playhead, else ask for a file.
        let dialogueClip = selectedAudioClip.flatMap { clip in
            document.audioTimeline.clip(id: clip.id)?.track.kind == .dialogue
                ? clip : nil
        } ?? document.audioTimeline.tracks
            .first { $0.kind == .dialogue }?.clips
            .first { $0.contains(frame: currentFrame) }
        let directory = documentURL?.deletingLastPathComponent()
            ?? StudioWorkspace.scenesURL
        do {
            if let dialogueClip,
               let url = TwoDAudioMedia.resolveURL(
                   path: dialogueClip.path, documentDirectory: directory),
               FileManager.default.fileExists(atPath: url.path) {
                let audio = try Self.readMonoSamples(from: url)
                // Align analysis to the placed clip (trim included).
                let trimSamples = Int(
                    Double(dialogueClip.trimInFrames) / document.fps
                        * audio.sampleRate)
                lipSyncSamples = Array(audio.samples.dropFirst(
                    min(trimSamples, audio.samples.count)))
                lipSyncSampleRate = audio.sampleRate
                lipSyncStartFrame = dialogueClip.startFrame
                lipSyncEndFrame = min(
                    dialogueClip.endFrame - 1, document.endFrame)
            } else {
                let panel = NSOpenPanel()
                panel.allowedContentTypes = [.audio]
                panel.allowsMultipleSelection = false
                panel.message = "Choose a voice clip. Mouths key on twos "
                    + "from the scene start (or place the voice on the "
                    + "Dialogue track first to sync to its position)."
                StudioWorkspace.prepare(panel, folder: StudioWorkspace.assetsURL)
                guard panel.runModal() == .OK, let url = panel.url else { return }
                let audioURL = StudioWorkspace.importAsset(url)
                let audio = try Self.readMonoSamples(from: audioURL)
                lipSyncSamples = audio.samples
                lipSyncSampleRate = audio.sampleRate
                lipSyncStartFrame = document.startFrame
                lipSyncEndFrame = document.endFrame
            }
        } catch {
            showError("Could Not Read Audio", error.localizedDescription)
            return
        }
        lipSyncChildIDs = children.map(\.id)

        let alert = NSAlert()
        alert.messageText = "Lip Sync Preview — \(group.name)"
        alert.informativeText = "Children in order: "
            + children.map(\.name).joined(separator: " → ")
            + ".\nSensitivity trades quiet speech against mouth flapping. "
            + "Nothing changes until you Apply; Cmd+Z undoes the pass."
        let sensitivity = NSSlider(
            value: 50, minValue: 0, maxValue: 100, target: self,
            action: #selector(lipSyncSensitivityChanged))
        sensitivity.frame = NSRect(x: 70, y: 34, width: 220, height: 24)
        let sensitivityLabel = NSTextField(labelWithString: "Sensitivity")
        sensitivityLabel.frame = NSRect(x: 0, y: 38, width: 66, height: 16)
        let previewLabel = NSTextField(labelWithString: "")
        previewLabel.frame = NSRect(x: 0, y: 0, width: 320, height: 30)
        previewLabel.lineBreakMode = .byWordWrapping
        previewLabel.maximumNumberOfLines = 2
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 64))
        accessory.addSubview(sensitivityLabel)
        accessory.addSubview(sensitivity)
        accessory.addSubview(previewLabel)
        alert.accessoryView = accessory
        lipSyncSensitivitySlider = sensitivity
        lipSyncPreviewLabel = previewLabel
        lipSyncSensitivityChanged()
        alert.addButton(withTitle: "Apply Keys")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let preview = currentLipSyncPreview()
        let previous = document
        // Merge: replace keys inside the analyzed range, keep the rest.
        let kept = (document.layers.first { $0.id == group.id }?
            .switchKeyframes ?? []).filter {
                $0.frame < lipSyncStartFrame || $0.frame > lipSyncEndFrame
            }
        guard document.replaceSwitchKeys(
            kept + preview.keys, forSwitch: group.id) else {
            document = previous
            showError("Could Not Apply Lip Sync", "The switch keys could not be placed on this switch layer.")
            return
        }
        recordUndo(previous)
        markChanged()
        let done = NSAlert()
        done.messageText = "Lip Sync Applied"
        done.informativeText = "\(preview.summary) on '\(group.name)'. "
            + "Cmd+Z undoes the whole pass."
        done.beginSheetModal(for: window, completionHandler: nil)
    }

    private func currentLipSyncPreview() -> TwoDLipSyncPreview {
        TwoDSwitchLipSync.preview(
            samples: lipSyncSamples, sampleRate: lipSyncSampleRate,
            fps: document.fps,
            startFrame: lipSyncStartFrame, endFrame: lipSyncEndFrame,
            childLayerIDs: lipSyncChildIDs,
            holdFrames: 2,
            sensitivity: Float(
                (lipSyncSensitivitySlider?.doubleValue ?? 50) / 100))
    }

    @objc private func lipSyncSensitivityChanged() {
        lipSyncPreviewLabel?.stringValue =
            "Preview: " + currentLipSyncPreview().summary
    }

    private static func readMonoSamples(from url: URL) throws -> (samples: [Float], sampleRate: Double) {
        try TwoDAudioMedia.readMonoSamples(from: url)
    }

    /// The selected layer when it accepts drawing edits. Shows an error for
    /// switch groups and mirror layers.
    private func editableLayerForDrawing() -> UUID? {
        guard let selectedLayerID,
              let layer = document.layers.first(where: { $0.id == selectedLayerID }) else { return nil }
        if layer.kind == .switchGroup {
            showError("Switch Layer Not Drawable", "Select a child drawing of the switch layer, not the switch layer itself.")
            return nil
        }
        if layer.kind == .fx {
            showError("FX Layer Not Drawable", "FX layers render procedurally. Adjust them in the Effects card, or select a drawing layer.")
            return nil
        }
        if layer.follow != nil {
            showError("Layer Not Drawable", "Mirror layers follow their source layer. Draw on the source layer.")
            return nil
        }
        return selectedLayerID
    }

    /// Drawing on a switch child (or a descendant of one) that is not chosen
    /// at this frame keys its switch layer to that alternative, so the new
    /// stroke is visible.
    private func autoKeySelectedSwitchChild() {
        guard let selectedLayerID else { return }
        var childID = selectedLayerID
        var parentID = document.layers.first(where: { $0.id == selectedLayerID })?.parentID
        while let currentParent = parentID,
              let parent = document.layers.first(where: { $0.id == currentParent }) {
            if parent.kind == .switchGroup {
                if document.switchChildID(forSwitch: parent.id, atFrame: currentFrame) != childID {
                    _ = document.setSwitchKey(
                        frame: currentFrame, childLayerID: childID, forSwitch: parent.id
                    )
                }
                return
            }
            childID = parent.id
            parentID = parent.parentID
        }
    }

    @objc private func addCel() {
        guard let selectedLayerID else {
            showError("No Layer Selected", "Add or select a layer before creating a cel.")
            return
        }
        addNewCel(forLayer: selectedLayerID, atFrame: currentFrame)
    }

    private func addNewCel(forLayer layerID: UUID, atFrame frame: Int) {
        guard let layerIndex = document.layers.firstIndex(where: { $0.id == layerID }) else { return }
        guard !document.layers[layerIndex].cels.contains(where: { $0.frame == frame }) else {
            showError("Cel Already Exists", "This layer already has a cel at frame \(frame).")
            return
        }
        let previous = document
        guard document.setCel(TwoDCel(frame: frame), forLayer: layerID) else {
            showError("Could Not Add Cel", "The selected frame is outside this document's frame range.")
            return
        }
        recordUndo(previous)
        selectedLayerID = layerID
        currentFrame = min(max(frame, document.startFrame), document.endFrame)
        markChanged()
    }

    @objc private func duplicateCel() {
        guard let selectedLayerID else {
            showError("No Layer Selected", "Select a drawing layer before duplicating a cel.")
            return
        }
        guard let layer = document.layers.first(where: { $0.id == selectedLayerID }),
              let exposed = layer.exposedCel(atFrame: currentFrame) else {
            showError("No Cel to Duplicate", "Draw a cel or move after an existing drawing first.")
            return
        }
        guard exposed.frame != currentFrame else {
            showError("Cel Starts Here", "Move to a later frame to place a duplicate drawing.")
            return
        }
        duplicateCelTo(forLayer: selectedLayerID, fromFrame: exposed.frame, toFrame: currentFrame)
    }

    private func duplicateExposedCel(forLayer layerID: UUID, toFrame targetFrame: Int) {
        guard let layer = document.layers.first(where: { $0.id == layerID }) else { return }
        guard !layer.cels.contains(where: { $0.frame == targetFrame }) else {
            showError("Cel Already Exists", "This layer already has a cel at frame \(targetFrame).")
            return
        }
        guard let exposed = layer.exposedCel(atFrame: targetFrame) else {
            showError("No Cel to Duplicate", "Draw a cel or move after an existing drawing first.")
            return
        }
        duplicateCelTo(forLayer: layerID, fromFrame: exposed.frame, toFrame: targetFrame)
    }

    private func duplicateCelTo(forLayer layerID: UUID, fromFrame sourceFrame: Int, toFrame targetFrame: Int) {
        let previous = document
        guard document.duplicateCel(forLayer: layerID, fromFrame: sourceFrame, toFrame: targetFrame) else {
            showError("Could Not Duplicate Cel", "The frame is outside this document's range.")
            return
        }
        recordUndo(previous)
        markChanged()
    }

    @objc private func deleteCel() {
        guard let selectedLayerID else {
            showError("No Layer Selected", "Select a drawing layer before deleting a cel.")
            return
        }
        guard let layer = document.layers.first(where: { $0.id == selectedLayerID }),
              let exposed = layer.exposedCel(atFrame: currentFrame) else {
            showError("No Cel to Delete", "There is no drawing at or before frame \(currentFrame).")
            return
        }
        removeCel(forLayer: selectedLayerID, atFrame: exposed.frame)
    }

    private func removeCel(forLayer layerID: UUID, atFrame frame: Int) {
        let previous = document
        guard document.removeCel(forLayer: layerID, atFrame: frame) else {
            showError("No Cel to Delete", "There is no drawing at frame \(frame).")
            return
        }
        recordUndo(previous)
        markChanged()
    }

    @objc private func decreaseHold() {
        adjustHold(by: -1)
    }

    @objc private func increaseHold() {
        adjustHold(by: 1)
    }

    private func adjustHold(by delta: Int) {
        guard let selectedLayerID else {
            showError("No Layer Selected", "Select a drawing layer before changing a hold.")
            return
        }
        guard let layer = document.layers.first(where: { $0.id == selectedLayerID }),
              let exposed = layer.exposedCel(atFrame: currentFrame) else {
            showError("No Cel to Hold", "There is no drawing at or before frame \(currentFrame).")
            return
        }
        adjustHold(forLayer: selectedLayerID, celFrame: exposed.frame, by: delta)
    }

    private func adjustHold(forLayer layerID: UUID, celFrame frame: Int, by delta: Int) {
        let previous = document
        guard document.adjustExposure(ofLayer: layerID, atFrame: frame, delta: delta) else {
            showError(
                "Could Not Change Hold",
                delta > 0
                    ? "The following drawing cannot move later. Increase the End frame first."
                    : "The current drawing must stay on screen for at least one frame."
            )
            return
        }
        recordUndo(previous)
        markChanged()
    }

    /// Imports production sheets / generated frames as raster cels on the
    /// selected layer. Multiple images become consecutive drawings held on
    /// twos starting at the current frame.
    @objc private func importRasterImages() {
        guard let selectedLayerID else {
            showError("No Layer Selected", "Select a layer before importing images.")
            return
        }
        stopPlayback()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .tiff, .heic]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = "Choose sheet or frame images to import as cels (held on twos)."
        StudioWorkspace.prepare(panel, folder: StudioWorkspace.assetsURL)
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        let assetURLs = panel.urls.map { StudioWorkspace.importAsset($0) }
        let paths = assetURLs.map { storedPath(for: $0) }
        let previous = document
        let imported: Bool
        if paths.count == 1, let url = assetURLs.first,
           let image = NSImage(contentsOf: url), image.size.width > 0, image.size.height > 0 {
            let scale = min(
                CGFloat(document.width) / image.size.width,
                CGFloat(document.height) / image.size.height
            )
            let size = TwoDPoint(
                Float(image.size.width * scale), Float(image.size.height * scale)
            )
            let origin = TwoDPoint(
                (Float(document.width) - size.x) / 2,
                (Float(document.height) - size.y) / 2
            )
            imported = document.importRasterImage(
                TwoDRasterImage(filePath: paths[0], position: origin, size: size),
                toLayer: selectedLayerID,
                atFrame: currentFrame
            )
        } else {
            imported = document.importRasterSequence(
                filePaths: paths,
                toLayer: selectedLayerID,
                startingAtFrame: currentFrame,
                holdFrames: 2
            )
        }
        guard imported else {
            showError("Could Not Import Images", "The images could not be placed on this layer at frame \(currentFrame).")
            return
        }
        recordUndo(previous)
        markChanged()
    }

    /// Stores paths inside the studio folder relative to the scene folder
    /// (for example `../Assets/cel.png`), so moving the studio folder keeps
    /// the saved scene linked to its assets.
    private func storedPath(for url: URL) -> String {
        let base = documentURL?.deletingLastPathComponent().standardizedFileURL
            ?? StudioWorkspace.scenesURL.standardizedFileURL
        let target = url.standardizedFileURL
        let root = StudioWorkspace.rootURL.standardizedFileURL.path
        let inWorkspace = target.path.hasPrefix(root + "/")
        let inBase = target.path.hasPrefix(base.path + "/")
        guard inWorkspace || inBase else { return target.path }
        let baseParts = base.pathComponents
        let targetParts = target.pathComponents
        var shared = 0
        while shared < baseParts.count, shared < targetParts.count,
              baseParts[shared] == targetParts[shared] {
            shared += 1
        }
        let ups = Array(repeating: "..", count: baseParts.count - shared)
        return (ups + Array(targetParts[shared...])).joined(separator: "/")
    }

    /// Adds a mirror layer following the selected layer, delayed by the Lag
    /// field — same drawing and expression, only the timing lags. When the
    /// selected layer already is a mirror, updates its delay instead.
    @objc private func addMirrorLag() {
        guard let selectedLayerID,
              let layer = document.layers.first(where: { $0.id == selectedLayerID }) else {
            showError("No Layer Selected", "Select the layer the mirror should follow.")
            return
        }
        guard let delay = Int(lagField.stringValue), (0...10_000).contains(delay) else {
            showError("Invalid Lag", "Enter a whole number of frames, 0 or more.")
            return
        }
        let previous = document
        if layer.follow != nil {
            guard document.setLagDelay(delay, forLayer: selectedLayerID) else {
                showError("Could Not Set Lag", "The mirror delay could not be updated.")
                return
            }
        } else {
            guard let mirrorID = document.addLagFollowLayer(
                name: "Mirror (lag \(delay))",
                following: selectedLayerID,
                delayFrames: delay,
                opacity: 0.85
            ) else {
                showError("Could Not Add Mirror", "The mirror layer could not be created.")
                return
            }
            self.selectedLayerID = mirrorID
        }
        recordUndo(previous)
        markChanged()
    }

    // MARK: Look pipeline actions

    /// Runs a media tool (video/sheet import, movie export) through the
    /// same runner the MCP executors use, off the main actor, then
    /// applies the resulting document with undo.
    private func runMediaTool(_ tool: String, arguments: [String: Any]) {
        stopPlayback()
        let session = TwoDStudioSession(
            document: document, documentURL: documentURL, isDirty: isDirty)
        Task { @MainActor in
            do {
                let outcome = try await Task.detached {
                    var working = session
                    let result = try await TwoDLookToolRunner.run(
                        tool: tool, arguments: arguments, session: &working)
                    return (result, working)
                }.value
                // Exports return the document they started from. Applying it
                // would throw away edits made while the export ran.
                if let updated = outcome.1.document, updated != session.document {
                    guard document == session.document else {
                        showError(
                            "Scene Changed During Import",
                            "You edited the scene while the import was running, so the result was not applied. Run the import again.")
                        return
                    }
                    applyMCPDocument(
                        updated, url: outcome.1.documentURL,
                        isDirty: outcome.1.isDirty)
                }
                if tool == "studio_2d_export_movie",
                   let result = outcome.0 as? [String: Any],
                   let path = result["movie_path"] as? String {
                    let alert = NSAlert()
                    alert.messageText = "Movie Exported"
                    alert.informativeText =
                        "\(path)\nPNG frames are in the matching -frames folder." + ((result["audio"] as? String).map { " Audio: \($0)." } ?? "")
                    alert.beginSheetModal(for: window, completionHandler: nil)
                }
            } catch {
                showError("Look Pipeline Failed", error.localizedDescription)
            }
        }
    }

    @objc private func importVideo() {
        guard let selectedLayerID,
              let layer = document.layers.first(where: { $0.id == selectedLayerID })
        else {
            showError("No Layer Selected", "Select a layer before importing a video.")
            return
        }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie, .mpeg4Movie, .quickTimeMovie]
        panel.allowsMultipleSelection = false
        panel.message = "Choose a clip to import as cels on twos (12 drawings/sec)."
        StudioWorkspace.prepare(panel, folder: StudioWorkspace.assetsURL)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let assetURL = StudioWorkspace.importAsset(url)
        runMediaTool("studio_2d_import_video", arguments: [
            "path": assetURL.path, "layer": layer.name, "frame": currentFrame,
        ])
    }

    @objc private func importSheet() {
        guard let selectedLayerID,
              let layer = document.layers.first(where: { $0.id == selectedLayerID })
        else {
            showError("No Layer Selected", "Select a layer before importing a sheet.")
            return
        }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .tiff, .heic]
        panel.allowsMultipleSelection = false
        panel.message = "Choose a 12-panel production sheet to slice into cels on twos."
        StudioWorkspace.prepare(panel, folder: StudioWorkspace.assetsURL)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let assetURL = StudioWorkspace.importAsset(url)
        runMediaTool("studio_2d_import_sheet", arguments: [
            "path": assetURL.path, "layer": layer.name, "frame": currentFrame,
        ])
    }

    /// Add an audio file as a clip on the Music track at the
    /// playhead (the Audio panel does the rest: move/trim/mix).
    @objc private func importAudio() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio, .mp3, .wav, .aiff, .mpeg4Audio]
        panel.allowsMultipleSelection = false
        panel.message = "Choose audio. It lands as a clip on the Music "
            + "track at the playhead (frame \(currentFrame)); drag it "
            + "in the Audio panel to place it."
        StudioWorkspace.prepare(panel, folder: StudioWorkspace.assetsURL)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let music = document.audioTimeline.tracks.first { $0.kind == .music }
            ?? document.audioTimeline.tracks.first
        guard let music else { return }
        addAudioClip(from: url, trackID: music.id, atFrame: currentFrame)
    }

    @objc private func toggleGlassLungLook() {
        let previous = document
        document.look = document.look == .glassLung ? .none : .glassLung
        if let lookButton { StudioTheme.setSelected(document.look == .glassLung, on: lookButton) }
        recordUndo(previous)
        markChanged()
    }

    @objc private func exportMovie() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.nameFieldStringValue = "\(document.name).mp4"
        StudioWorkspace.prepare(panel, folder: StudioWorkspace.rendersURL)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        runMediaTool("studio_2d_export_movie", arguments: [
            "path": url.path, "overwrite": true,
            "asset_directory": (documentURL?.deletingLastPathComponent()
                ?? StudioWorkspace.scenesURL).path,
        ])
    }

    @objc private func exportCelpack() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "\(document.name).celpack"
        StudioWorkspace.prepare(panel, folder: StudioWorkspace.rendersURL)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try document.saveCelpack(to: url)
        } catch {
            showError("Could Not Export Celpack", error.localizedDescription)
        }
    }

    @objc private func exportLayerPasses() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Export Passes Here"
        panel.message = "Transparent PNG pass per layer at frame \(currentFrame)."
        StudioWorkspace.prepare(panel, folder: StudioWorkspace.rendersURL)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        runMediaTool("studio_2d_render_passes", arguments: [
            "frame": currentFrame, "output_directory": url.path,
        ])
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc private func exportContactSheet() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "\(document.name)-contact-sheet.png"
        StudioWorkspace.prepare(panel, folder: StudioWorkspace.rendersURL)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        runMediaTool("studio_2d_render_preview", arguments: [
            "every": 2, "scale": 0.5, "output_path": url.path,
        ])
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// Adds an image to the production reference library; matching
    /// references auto-include in Copilot request packages.
    @objc private func importReference() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .tiff, .heic]
        panel.allowsMultipleSelection = false
        panel.message = "Choose a turnaround / expression / pose / costume / environment sheet."
        StudioWorkspace.prepare(panel, folder: StudioWorkspace.assetsURL)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let alert = NSAlert()
        alert.messageText = "Production Reference"
        alert.informativeText = "Tags decide auto-include (e.g. kai, mara, environment, always). Lock note travels into generation briefs."
        let tagsField = NSTextField(string: "kai")
        tagsField.placeholderString = "tags, comma separated"
        let noteField = NSTextField(string: "")
        noteField.placeholderString = "lock note (must match exactly…)"
        let stack = NSStackView(views: [tagsField, noteField])
        stack.orientation = .vertical
        stack.frame = NSRect(x: 0, y: 0, width: 320, height: 56)
        alert.accessoryView = stack
        alert.addButton(withTitle: "Add Reference")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let assetURL = StudioWorkspace.importAsset(url)
        let previous = document
        if document.references.isEmpty {
            document.references = ProductionReference.glassLungDefaults
        }
        document.references.append(ProductionReference(
            name: url.deletingPathExtension().lastPathComponent,
            kind: .turnaround,
            tags: tagsField.stringValue.split(separator: ",").map(String.init),
            lockNote: noteField.stringValue,
            filePath: assetURL.path))
        recordUndo(previous)
        markChanged()
    }

    @objc private func removeLayer() {
        guard let selectedLayerID else { return }
        let previous = document
        guard document.removeLeafLayer(selectedLayerID) else {
            showError("Layer Has Children", "Delete or reparent child layers before removing this layer.")
            return
        }
        recordUndo(previous)
        self.selectedLayerID = Self.defaultLayerID(in: document)
        markChanged()
    }

    @objc private func toggleLayerVisibility() {
        guard let selectedLayerID,
              let index = document.layers.firstIndex(where: { $0.id == selectedLayerID }) else { return }
        let previous = document
        document.layers[index].isVisible.toggle()
        recordUndo(previous)
        markChanged()
    }

    @objc private func setTransformKey() {
        guard let selectedLayerID,
              let x = Float(transformFields["x"]?.stringValue ?? ""),
              let y = Float(transformFields["y"]?.stringValue ?? ""),
              let rotation = Float(transformFields["rotation"]?.stringValue ?? ""),
              let scaleX = Float(transformFields["scaleX"]?.stringValue ?? ""),
              let scaleY = Float(transformFields["scaleY"]?.stringValue ?? ""),
              let pivotX = Float(transformFields["pivotX"]?.stringValue ?? ""),
              let pivotY = Float(transformFields["pivotY"]?.stringValue ?? "") else {
            showError("Invalid Transform", "Enter numeric position, rotation and scale values.")
            return
        }
        let transform = TwoDTransform(
            position: TwoDPoint(x, y),
            rotationDegrees: rotation,
            scale: TwoDPoint(scaleX, scaleY),
            pivot: TwoDPoint(pivotX, pivotY)
        )
        let previous = document
        guard document.setTransformKey(
            transform,
            forLayer: selectedLayerID,
            atFrame: currentFrame,
            interpolation: KeyInterpolation.allCases[
                min(max(easingPopup.indexOfSelectedItem, 0),
                    KeyInterpolation.allCases.count - 1)]
        ) else {
            showError("Invalid Transform", "Transform keys require finite values and non-zero scales.")
            return
        }
        recordUndo(previous)
        markChanged()
    }

    @objc private func deleteTransformKey() {
        guard let selectedLayerID else { return }
        let previous = document
        guard document.removeTransformKey(
            forLayer: selectedLayerID, atFrame: currentFrame) else {
            showError("No Transform Key Here", "Move the playhead onto a transform key to delete it.")
            return
        }
        recordUndo(previous)
        markChanged()
    }

    @objc private func applyTiming() {
        let previous = document
        guard let fps = Double(fpsField.stringValue),
              let start = Int(startFrameField.stringValue),
              let end = Int(endFrameField.stringValue),
              document.setTiming(fps: fps, startFrame: start, endFrame: end) else {
            showError(
                "Invalid Timing",
                "Use a frame rate above 0 and up to 120. The frame range must keep every drawing and transform key inside it."
            )
            updateTimingFields()
            return
        }
        recordUndo(previous)
        currentFrame = min(max(currentFrame, document.startFrame), document.endFrame)
        markChanged()
    }

    private func updateTimingFields() {
        let fpsText = document.fps.rounded() == document.fps
            ? String(Int(document.fps))
            : String(format: "%.3f", document.fps)
        fpsField.stringValue = fpsText
        startFrameField.stringValue = String(document.startFrame)
        endFrameField.stringValue = String(document.endFrame)
    }

    @objc private func frameFieldChanged() {
        guard let frame = Int(frameField.stringValue) else {
            showError("Invalid Frame", "Enter a whole frame number.")
            updateFrameControls()
            return
        }
        seek(to: frame)
    }

    @objc private func previousFrame() {
        seek(to: currentFrame - 1)
    }

    @objc private func nextFrame() {
        seek(to: currentFrame + 1)
    }

    @objc private func stopPlaybackAction() {
        stopPlayback()
    }

    @objc private func toggleAudioPanelAction() {
        toggleAudioPanel()
    }

    /// Show or hide the audio panel. Clips, tracks and settings stay in
    /// the document; the freed vertical space goes to the timeline/canvas.
    func toggleAudioPanel() {
        setAudioPanelVisible(!isAudioPanelVisible)
    }

    private func setAudioPanelVisible(_ visible: Bool, persist: Bool = true) {
        guard let audioContainer = audioPanelContainer else { return }
        if !visible, !audioContainer.isHidden,
           let constraint = timelineHeightConstraint {
            window.contentView?.layoutSubtreeIfNeeded()
            let spacing = (audioContainer.superview as? NSStackView)?.spacing
                ?? StudioTheme.spacingM
            let audioHeight = audioContainer.frame.height + spacing
            if audioHeight > 0 {
                timelineHeightWhenAudioShown = constraint.constant
                constraint.constant = max(160, constraint.constant - audioHeight)
            }
        } else if visible, audioContainer.isHidden,
                  let constraint = timelineHeightConstraint,
                  let saved = timelineHeightWhenAudioShown {
            constraint.constant = saved
            timelineHeightWhenAudioShown = nil
        }
        audioContainer.isHidden = !visible
        isAudioPanelVisible = visible
        updateAudioPanelToggleAppearance()
        if persist { TwoDAudioPanelPreferences.setVisible(visible) }
    }

    private func updateAudioPanelToggleAppearance() {
        guard let button = audioPanelToggleButton else { return }
        let title = isAudioPanelVisible ? "Hide Audio Panel" : "Show Audio Panel"
        button.image = StudioTheme.symbolImage(
            isAudioPanelVisible ? "waveform" : "waveform.slash",
            accessibilityDescription: title)
        button.toolTip = title
        button.setAccessibilityLabel(title)
        StudioTheme.setSelected(isAudioPanelVisible, on: button)
    }

    @objc private func togglePlayback() {
        if isPlaying {
            stopPlayback()
        } else {
            isPlaying = true
            playButton.image = StudioTheme.symbolImage("pause.fill", accessibilityDescription: "Pause")
            playButton.toolTip = "Pause"
            playButton.setAccessibilityLabel("Pause")
            // Mix plays frame-accurately from the playhead; the
            // picture timer and audio start together.
            audioPlayback.play(
                document: document,
                documentDirectory: documentURL?.deletingLastPathComponent()
                    ?? StudioWorkspace.scenesURL,
                fromFrame: currentFrame)
            playTimer = Timer.scheduledTimer(withTimeInterval: 1 / document.fps, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    if self.currentFrame >= self.document.endFrame {
                        self.seek(to: self.document.startFrame)
                        // Loop the mix with the picture.
                        self.audioPlayback.play(
                            document: self.document,
                            documentDirectory: self.documentURL?
                                .deletingLastPathComponent()
                                ?? StudioWorkspace.scenesURL,
                            fromFrame: self.document.startFrame)
                    } else {
                        self.seek(to: self.currentFrame + 1)
                    }
                }
            }
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard confirmDiscardIfNeeded() else { return false }
        stopPlayback()
        return true
    }

    func windowWillClose(_ notification: Notification) {
        stopPlayback()
        onClose?()
    }

    private func confirmDiscardIfNeeded() -> Bool {
        guard isDirty else { return true }
        let alert = NSAlert()
        alert.messageText = "Discard Unsaved 2D Animation Changes?"
        alert.informativeText = "Your latest drawing and timeline edits have not been saved."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Discard")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func stopPlayback() {
        audioPlayback.stop()
        canvasView.playbackImage = nil
        playTimer?.invalidate()
        playTimer = nil
        isPlaying = false
        playButton.image = StudioTheme.symbolImage("play.fill", accessibilityDescription: "Play")
        playButton.toolTip = "Play (exposure sheet timing)"
        playButton.setAccessibilityLabel("Play")
    }

    private func seek(to frame: Int, scrubAudio: Bool = false) {
        currentFrame = min(max(frame, document.startFrame), document.endFrame)
        updateFrameControls()
        canvasView.currentFrame = currentFrame
        exposureSheet.currentFrame = currentFrame
        audioStrip.currentFrame = currentFrame
        if scrubAudio, !isPlaying,
           Date().timeIntervalSince(lastScrubTime) > 0.12 {
            lastScrubTime = Date()
            audioPlayback.playScrub(
                document: document,
                documentDirectory: documentURL?.deletingLastPathComponent()
                    ?? StudioWorkspace.scenesURL,
                frame: currentFrame)
        }
        updateTransformFields()
        // Playback/scrub frame cache (0.14.0): draw the pre-rendered
        // frame when we have it, and render neighbors in the background
        // across all cores.
        if isPlaying, let cached = frameCache.frame(
            key: "\(documentRevision):\(currentFrame)") {
            canvasView.playbackImage = NSImage(
                cgImage: cached, size: NSSize(width: cached.width, height: cached.height))
        } else if !isPlaying {
            canvasView.playbackImage = nil
        }
        preRenderNeighbors()
    }

    private func preRenderNeighbors() {
        let settings = TwoDPerformanceStore.settings
        let count = max(settings.preRenderFrames, 1)
        let revision = documentRevision
        let snapshot = document
        let directory = documentURL?.deletingLastPathComponent()
        let cache = sharedImageCache
        let start = currentFrame + 1
        let frames = (0..<count).map {
            snapshot.startFrame
                + (start + $0 - snapshot.startFrame)
                % max(snapshot.endFrame - snapshot.startFrame + 1, 1)
        }
        frameCache.preRender(keys: frames.map { "\(revision):\($0)" }) { key in
            guard let frame = Int(key.split(separator: ":").last ?? "") else { return nil }
            return TwoDLookMedia.renderFrame(
                document: snapshot, frame: frame, width: 1280, height: 720,
                documentDirectory: directory, cache: cache,
                performance: settings)
        }
    }

    private func invalidateCachedFrames() {
        documentRevision += 1
        frameCache.invalidateAll()
        canvasView.documentRevision = documentRevision
    }

    private func markChanged() {
        invalidateCachedFrames()
        isDirty = true
        clampSelectionAndFrame()
        updateViews()
    }

    private func updateViews() {
        isUpdatingControls = true
        layerTable.reloadData()
        if let selectedLayerID,
           let row = document.flattenedLayers.firstIndex(where: { $0.layer.id == selectedLayerID }) {
            layerTable.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        } else {
            selectedLayerID = nil
            layerTable.deselectAll(nil)
        }
        isUpdatingControls = false
        canvasView.document = document
        canvasView.documentBaseURL = documentURL?.deletingLastPathComponent()
        canvasView.selectedLayerID = selectedLayerID
        canvasView.currentFrame = currentFrame
        canvasView.onionSkinEnabled = onionCheckbox.state == .on
        canvasView.stagingGuides = guidesCheckbox.state == .on ? .all : []
        exposureSheet.document = document
        exposureSheet.selectedLayerID = selectedLayerID
        exposureSheet.currentFrame = currentFrame
        exposureSheet.showTimingChart = timingChartCheckbox.state == .on
        refreshPaletteControls()
        syncPaperControls()
        updateAudioControls()
        updateFrameControls()
        updateTimingFields()
        updateTransformFields()
        updateTitle()
        if shadersWindow?.isVisible == true {
            shadersWindow?.refresh()
        }
        if puppetWindow?.isVisible == true {
            puppetWindow?.refresh()
        }
    }

    private func updateFrameControls() {
        frameField.stringValue = String(currentFrame)
        updateSwitchControls()
        updateHoldLabel()
    }

    private func updateHoldLabel() {
        guard let selectedLayerID,
              let length = document.exposureLength(forLayer: selectedLayerID, atFrame: currentFrame) else {
            holdLabel.stringValue = "Hold: –"
            holdLabel.toolTip = "No drawing is exposed at this frame for the selected layer."
            return
        }
        holdLabel.stringValue = "Hold: \(length) frame\(length == 1 ? "" : "s")"
        holdLabel.toolTip = "The exposed drawing stays on screen for \(length) frame\(length == 1 ? "" : "s")."
    }

    private func updateTransformFields() {
        guard let layer = document.layers.first(where: { $0.id == selectedLayerID }) else {
            transformFields.values.forEach { $0.stringValue = "" }
            return
        }
        let transform = layer.transform(atFrame: currentFrame)
        transformFields["x"]?.stringValue = String(format: "%.1f", transform.position.x)
        transformFields["y"]?.stringValue = String(format: "%.1f", transform.position.y)
        transformFields["rotation"]?.stringValue = String(format: "%.1f", transform.rotationDegrees)
        transformFields["scaleX"]?.stringValue = String(format: "%.2f", transform.scale.x)
        transformFields["scaleY"]?.stringValue = String(format: "%.2f", transform.scale.y)
        transformFields["pivotX"]?.stringValue = String(format: "%.1f", transform.pivot.x)
        transformFields["pivotY"]?.stringValue = String(format: "%.1f", transform.pivot.y)
        if let key = layer.transformKeyframes.first(where: { $0.frame == currentFrame }),
           let index = KeyInterpolation.allCases.firstIndex(of: key.interpolation) {
            easingPopup.selectItem(at: index)
        }
        if layer.kind == .fx, let fx = layer.fx {
            if let index = TwoDFXKind.allCases.firstIndex(of: fx.kind) {
                fxKindPopup.selectItem(at: index)
            }
            fxAmountSlider.doubleValue = Double(fx.amount(atFrame: currentFrame)) * 100
            fxSpeedSlider.doubleValue = Double(fx.speed) * 100
            fxAmountLabel.stringValue = "\(Int((fx.amount(atFrame: currentFrame) * 100).rounded()))%"
            fxSpeedLabel.stringValue = String(format: "%.1f×", fx.speed)
            fxCycleField.stringValue = String(fx.cycleFrames)
        }
    }

    private func updateTitle() {
        let dirtyMarker = isDirty ? " •" : ""
        window.title = "\(document.name)\(dirtyMarker) — Toon Studio 2D"
    }

    private func showError(_ title: String, _ message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.beginSheetModal(for: window)
    }

    // MARK: Audio panel actions (0.23.0)

    private var selectedAudioTrack: TwoDAudioTrack? {
        if let selectedAudioTrackID,
           let track = document.audioTimeline.track(id: selectedAudioTrackID) {
            return track
        }
        return document.audioTimeline.tracks.first
    }

    private var selectedAudioClip: TwoDAudioClip? {
        guard let selectedAudioClipID else { return nil }
        return document.audioTimeline.clip(id: selectedAudioClipID)?.clip
    }

    /// Apply an audio edit with one undo entry. Returns true when the
    /// edit changed the document.
    @discardableResult
    private func applyAudioEdit(_ edit: (inout TwoDAnimationDocument) -> Bool) -> Bool {
        let previous = document
        guard edit(&document), document != previous else {
            document = previous
            return false
        }
        document.syncLegacyAudioPath()
        recordUndo(previous)
        markChanged()
        return true
    }

    private func addAudioClip(
        from url: URL, trackID: UUID, atFrame frame: Int
    ) {
        let assetURL = StudioWorkspace.importAsset(url)
        let duration = TwoDAudioMedia.durationFrames(
            url: assetURL, fps: document.fps)
            ?? (document.endFrame - document.startFrame + 1)
        let clip = TwoDAudioClip(
            path: storedPath(for: assetURL),
            startFrame: frame,
            sourceDurationFrames: duration,
            durationFrames: duration)
        applyAudioEdit { doc in
            doc.audioTimeline.addClip(clip, toTrack: trackID)
        }
        selectedAudioClipID = clip.id
        selectedAudioTrackID = trackID
        updateAudioControls()
        loadWaveforms()
    }

    @objc private func addAudioClipAction() {
        guard let track = selectedAudioTrack else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio, .mp3, .wav, .aiff, .mpeg4Audio]
        panel.allowsMultipleSelection = false
        panel.message = "Choose audio for the \(track.name) track. "
            + "It lands at the playhead (frame \(currentFrame))."
        StudioWorkspace.prepare(panel, folder: StudioWorkspace.assetsURL)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        addAudioClip(from: url, trackID: track.id, atFrame: currentFrame)
    }

    @objc private func addAudioTrackAction() {
        let alert = NSAlert()
        alert.messageText = "Add Audio Track"
        alert.informativeText = "Name the track (e.g. Kai Dialogue, "
            + "Rain Bed). Kind sets its color and role."
        let nameField = NSTextField(string: "Custom Track")
        nameField.frame = NSRect(x: 0, y: 34, width: 260, height: 24)
        let kindPopup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 260, height: 26))
        kindPopup.addItems(withTitles: TwoDAudioTrackKind.allCases.map(\.displayName))
        kindPopup.selectItem(at: TwoDAudioTrackKind.allCases.count - 1)
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 64))
        accessory.addSubview(nameField)
        accessory.addSubview(kindPopup)
        alert.accessoryView = accessory
        alert.addButton(withTitle: "Add Track")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let kind = TwoDAudioTrackKind.allCases[
            min(max(kindPopup.indexOfSelectedItem, 0),
                TwoDAudioTrackKind.allCases.count - 1)]
        var newID: UUID?
        applyAudioEdit { doc in
            newID = doc.audioTimeline.addTrack(
                name: nameField.stringValue, kind: kind)
            return newID != nil
        }
        if let newID {
            selectedAudioTrackID = newID
            updateAudioControls()
        } else {
            showError("Could Not Add Track",
                      "Track names must be non-empty and unique.")
        }
    }

    @objc private func renameAudioTrackAction() {
        guard let track = selectedAudioTrack else { return }
        let alert = NSAlert()
        alert.messageText = "Rename Track"
        let nameField = NSTextField(string: track.name)
        nameField.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        alert.accessoryView = nameField
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        applyAudioEdit { doc in
            doc.audioTimeline.renameTrack(
                id: track.id, to: nameField.stringValue)
        }
    }

    @objc private func deleteAudioTrackAction() {
        guard let track = selectedAudioTrack else { return }
        let alert = NSAlert()
        alert.messageText = "Delete track “\(track.name)”?"
        alert.informativeText = track.clips.isEmpty
            ? "The empty track will be removed."
            : "Its \(track.clips.count) clip(s) will be removed too. "
                + "Cmd+Z undoes this."
        alert.addButton(withTitle: "Delete Track")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        applyAudioEdit { doc in
            doc.audioTimeline.removeTrack(id: track.id)
        }
        selectedAudioTrackID = document.audioTimeline.tracks.first?.id
        selectedAudioClipID = nil
        updateAudioControls()
    }

    @objc private func moveAudioTrackUpAction() {
        guard let track = selectedAudioTrack else { return }
        applyAudioEdit { doc in
            doc.audioTimeline.moveTrack(id: track.id, by: -1)
        }
    }

    @objc private func moveAudioTrackDownAction() {
        guard let track = selectedAudioTrack else { return }
        applyAudioEdit { doc in
            doc.audioTimeline.moveTrack(id: track.id, by: 1)
        }
    }

    @objc private func splitAudioClipAction() {
        guard let clip = selectedAudioClip else {
            showError("No Clip Selected",
                      "Click a clip in the Audio panel, move the "
                          + "playhead inside it, then split (K).")
            return
        }
        var newID: UUID?
        applyAudioEdit { doc in
            newID = doc.audioTimeline.splitClip(
                id: clip.id, atFrame: currentFrame)
            return newID != nil
        }
        if let newID {
            selectedAudioClipID = newID
            updateAudioControls()
        } else {
            showError("Could Not Split",
                      "The playhead must be inside the selected clip.")
        }
    }

    @objc private func deleteAudioClipAction() {
        guard let clip = selectedAudioClip else { return }
        applyAudioEdit { doc in
            doc.audioTimeline.removeClip(id: clip.id)
        }
        selectedAudioClipID = nil
        updateAudioControls()
    }

    @objc private func addAudioMarkerAction() {
        let alert = NSAlert()
        alert.messageText = "Add Marker at Frame \(currentFrame)"
        alert.informativeText = "Name the cue (line start, SFX hit, "
            + "music swell…). Shift+←/→ jump between cues."
        let nameField = NSTextField(string: "Cue \(currentFrame)")
        nameField.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        alert.accessoryView = nameField
        alert.addButton(withTitle: "Add Marker")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        applyAudioEdit { doc in
            doc.audioTimeline.addMarker(
                name: nameField.stringValue, frame: currentFrame) != nil
        }
    }

    @objc private func previousCueAction() {
        if let marker = document.audioTimeline.previousMarker(
            before: currentFrame) {
            seek(to: marker.frame, scrubAudio: true)
        }
    }

    @objc private func nextCueAction() {
        if let marker = document.audioTimeline.nextMarker(
            after: currentFrame) {
            seek(to: marker.frame, scrubAudio: true)
        }
    }

    @objc private func cuePopupChanged() {
        let markers = document.audioTimeline.sortedMarkers
        let index = cuePopup.indexOfSelectedItem - 1
        guard markers.indices.contains(index) else { return }
        seek(to: markers[index].frame, scrubAudio: true)
    }

    @objc private func audioInspectorChanged(_ sender: NSSlider) {
        guard !isUpdatingControls else { return }
        if audioEditSnapshot == nil { audioEditSnapshot = document }
        // Live edit without undo spam; one undo entry on mouse-up.
        if sender === clipVolumeSlider || sender === clipPanSlider
            || sender === clipFadeInSlider || sender === clipFadeOutSlider {
            guard var clip = selectedAudioClip else { return }
            clip.volume = Float(clipVolumeSlider.doubleValue) / 100
            clip.pan = Float(clipPanSlider.doubleValue) / 100
            clip.fadeInFrames = min(
                Int(clipFadeInSlider.doubleValue.rounded()),
                clip.durationFrames)
            clip.fadeOutFrames = min(
                Int(clipFadeOutSlider.doubleValue.rounded()),
                clip.durationFrames)
            _ = document.audioTimeline.updateClip(clip)
        } else if sender === trackVolumeSlider || sender === trackPanSlider {
            guard let track = selectedAudioTrack,
                  let index = document.audioTimeline.tracks.firstIndex(
                    where: { $0.id == track.id }) else { return }
            document.audioTimeline.tracks[index].volume =
                Float(trackVolumeSlider.doubleValue) / 100
            document.audioTimeline.tracks[index].pan =
                Float(trackPanSlider.doubleValue) / 100
        } else if sender === masterVolumeSlider {
            document.audioTimeline.masterVolume =
                Float(masterVolumeSlider.doubleValue) / 100
        }
        document.syncLegacyAudioPath()
        isDirty = true
        audioStrip.document = document
        updateAudioLabels()
        if NSApp.currentEvent?.type == .leftMouseUp {
            finishAudioSliderEdit()
        }
    }

    private func finishAudioSliderEdit() {
        guard let snapshot = audioEditSnapshot else { return }
        audioEditSnapshot = nil
        if snapshot != document {
            recordUndo(snapshot)
            markChanged()
        }
    }

    @objc private func audioToggleChanged(_ sender: NSButton) {
        guard !isUpdatingControls else { return }
        if sender === clipLoopCheckbox || sender === clipMuteCheckbox {
            guard var clip = selectedAudioClip else { return }
            clip.loop = clipLoopCheckbox.state == .on
            clip.isMuted = clipMuteCheckbox.state == .on
            applyAudioEdit { doc in
                doc.audioTimeline.updateClip(clip)
            }
        } else if sender === normalizeCheckbox {
            let value = normalizeCheckbox.state == .on
            applyAudioEdit { doc in
                doc.audioTimeline.normalizeOnExport = value
                return true
            }
        }
    }

    // MARK: Recording

    @objc private func toggleRecordingAction() {
        if audioRecorder.isRecording {
            loopRecordingActive = false
            finishRecording()
            recordingClipID = nil
            return
        }
        loopRecordingActive = document.audioTimeline.loopRecord
            && document.audioTimeline.punchInFrame != nil
            && document.audioTimeline.punchOutFrame != nil
        recordingClipID = nil
        if countInTimer != nil { return }
        TwoDAudioRecorder.requestMicrophoneAccess { [weak self] granted in
            guard let self else { return }
            guard granted else {
                self.showError(
                    "Microphone Permission Needed",
                    "Toon Studio needs microphone access to record "
                        + "voiceover. Allow it in System Settings → "
                        + "Privacy & Security → Microphone, then try again.")
                return
            }
            if self.countInCheckbox.state == .on {
                self.startCountIn()
            } else {
                self.beginRecording()
            }
        }
    }

    private func startCountIn() {
        var count = 3
        audioStatusLabel.stringValue = "Count-in: \(count)…"
        NSSound(named: "Ping")?.play()
        countInTimer = Timer.scheduledTimer(
            withTimeInterval: 0.65, repeats: true
        ) { [weak self] timer in
            Task { @MainActor in
                guard let self else { timer.invalidate(); return }
                count -= 1
                if count > 0 {
                    self.audioStatusLabel.stringValue = "Count-in: \(count)…"
                    NSSound(named: "Ping")?.play()
                } else {
                    timer.invalidate()
                    self.countInTimer = nil
                    self.beginRecording()
                }
            }
        }
    }

    private func beginRecording() {
        stopPlayback()
        let stamp = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        let fileName = "voiceover-\(stamp).wav"
        let destination: URL
        if let documentURL {
            // Scene assets folder: portable with the .toon2d.
            let assets = documentURL.deletingLastPathComponent()
                .appendingPathComponent(
                    TwoDAnimationDocument.assetsFolderName(
                        forDocumentURL: documentURL),
                    isDirectory: true)
            destination = assets.appendingPathComponent(fileName)
        } else {
            StudioWorkspace.ensureFolders()
            destination = StudioWorkspace.assetsURL
                .appendingPathComponent(fileName)
        }
        recordingStartFrame = document.audioTimeline.punchInFrame
            ?? currentFrame
        recordingStartedAt = Date()
        audioRecorder.onLevel = { [weak self] level in
            guard let self else { return }
            self.audioLevelMeter.level = level
            self.audioStrip.recordingLevel = level
        }
        do {
            try audioRecorder.start(to: destination)
            audioStrip.isRecording = true
            startPunchTimerIfNeeded()
            recordButton.title = "Stop"
            recordButton.toolTip = "Stop recording and drop the take "
                + "onto the Dialogue track"
            audioStatusLabel.stringValue =
                "Recording onto Dialogue at frame \(currentFrame)…"
        } catch {
            showError("Could Not Record", error.localizedDescription)
        }
    }

    private func startPunchTimerIfNeeded() {
        punchTimer?.invalidate()
        guard let punchIn = document.audioTimeline.punchInFrame,
              let punchOut = document.audioTimeline.punchOutFrame,
              punchOut > punchIn else { return }
        let seconds = Double(punchOut - punchIn) / document.fps
        punchTimer = Timer.scheduledTimer(
            withTimeInterval: 0.05, repeats: true
        ) { [weak self] timer in
            Task { @MainActor in
                guard let self else { timer.invalidate(); return }
                guard self.audioRecorder.isRecording else {
                    timer.invalidate()
                    return
                }
                if Date().timeIntervalSince(self.recordingStartedAt)
                    >= seconds {
                    timer.invalidate()
                    self.punchTimer = nil
                    self.finishRecording()
                    if self.loopRecordingActive {
                        // Next loop pass: another take on the same clip.
                        self.beginRecording()
                    }
                }
            }
        }
    }

    private func finishRecording() {
        punchTimer?.invalidate()
        punchTimer = nil
        guard let take = audioRecorder.stop() else {
            audioStrip.isRecording = false
            recordButton.title = "Record"
            audioLevelMeter.level = 0
            loopRecordingActive = false
            updateAudioControls()
            return
        }
        audioStrip.isRecording = false
        recordButton.title = "Record"
        audioLevelMeter.level = 0
        audioStrip.recordingLevel = 0
        guard let dialogue = document.audioTimeline.tracks.first(
            where: { $0.kind == .dialogue })
            ?? document.audioTimeline.tracks.first else { return }
        let duration = TwoDAudioMedia.durationFrames(
            url: take.url, fps: document.fps)
            ?? max(Int((take.durationSeconds * document.fps).rounded()), 1)
        let takePath = storedPath(for: take.url)
        // Loop/punch passes append takes to the same clip.
        if let recordingClipID,
           var existing = document.audioTimeline.clip(
            id: recordingClipID)?.clip {
            let takeNumber = existing.takes.count + 1
            let newTake = TwoDAudioTake(
                name: "Take \(takeNumber)", path: takePath,
                durationFrames: duration)
            existing.takes.append(newTake)
            existing.path = takePath
            existing.activeTakeID = newTake.id
            existing.sourceDurationFrames = duration
            applyAudioEdit { doc in
                doc.audioTimeline.updateClip(existing)
            }
            selectedAudioTrackID = dialogue.id
            selectedAudioClipID = existing.id
            audioStatusLabel.stringValue = loopRecordingActive
                ? "Take \(takeNumber) done — looping…"
                : "Take \(takeNumber) recorded. Comp the best parts "
                    + "in Audio Effects."
            updateAudioControls()
            loadWaveforms()
            return
        }
        let firstTake = TwoDAudioTake(
            name: "Take 1", path: takePath, durationFrames: duration)
        var clip = TwoDAudioClip(
            name: take.url.lastPathComponent,
            path: takePath,
            startFrame: recordingStartFrame,
            sourceDurationFrames: duration,
            durationFrames: duration)
        clip.takes = [firstTake]
        clip.activeTakeID = firstTake.id
        applyAudioEdit { doc in
            doc.audioTimeline.addClip(clip, toTrack: dialogue.id)
        }
        recordingClipID = clip.id
        selectedAudioTrackID = dialogue.id
        selectedAudioClipID = clip.id
        updateAudioControls()
        loadWaveforms()
    }

    // MARK: Audio effects rack (0.25.0)

    private enum FxTarget { case clip, track, master }
    private var fxTarget: FxTarget {
        switch fxTargetPopup.indexOfSelectedItem {
        case 0: .clip
        case 2: .master
        default: .track
        }
    }

    private func currentFxChain() -> [TwoDAudioEffect] {
        switch fxTarget {
        case .clip: selectedAudioClip?.effects ?? []
        case .track: selectedAudioTrack?.effects ?? []
        case .master: document.audioTimeline.masterEffects
        }
    }

    @discardableResult
    private func setFxChain(_ chain: [TwoDAudioEffect]) -> Bool {
        let target = fxTarget
        let clipID = selectedAudioClipID
        let trackID = selectedAudioTrackID
        return applyAudioEdit { doc in
            switch target {
            case .clip:
                guard let clipID,
                      var clip = doc.audioTimeline.clip(id: clipID)?.clip
                else { return false }
                clip.effects = chain
                return doc.audioTimeline.updateClip(clip)
            case .track:
                guard let trackID,
                      let index = doc.audioTimeline.tracks.firstIndex(
                        where: { $0.id == trackID }) else { return false }
                doc.audioTimeline.tracks[index].effects = chain
                return true
            case .master:
                doc.audioTimeline.masterEffects = chain
                return true
            }
        }
    }

    private var selectedEffect: TwoDAudioEffect? {
        let chain = currentFxChain()
        if let selectedEffectID,
           let effect = chain.first(where: { $0.id == selectedEffectID }) {
            return effect
        }
        return chain.first
    }

    @objc private func fxTargetChanged() {
        selectedEffectID = currentFxChain().first?.id
        updateFxControls()
    }

    @objc private func fxPresetChanged() {
        let index = fxPresetPopup.indexOfSelectedItem
        guard TwoDAudioPresets.all.indices.contains(index) else { return }
        fxStatusLabel.stringValue = TwoDAudioPresets.all[index].detail
    }

    @objc private func applyFxPresetAction() {
        let index = fxPresetPopup.indexOfSelectedItem
        guard TwoDAudioPresets.all.indices.contains(index) else { return }
        let preset = TwoDAudioPresets.all[index]
        let chain = TwoDAudioPresets.instantiate(preset)
        if setFxChain(chain) {
            selectedEffectID = chain.first?.id
            fxStatusLabel.stringValue = "Applied \(preset.name) to the "
                + "\(fxTargetPopup.titleOfSelectedItem ?? "track") chain. "
                + preset.detail
        }
        updateAudioControls()
    }

    @objc private func clearFxChainAction() {
        if setFxChain([]) { selectedEffectID = nil }
        updateAudioControls()
    }

    @objc private func addFxAction() {
        let index = fxAddPopup.indexOfSelectedItem
        guard TwoDAudioEffectKind.allCases.indices.contains(index) else { return }
        var chain = currentFxChain()
        let effect = TwoDAudioEffect(
            kind: TwoDAudioEffectKind.allCases[index])
        chain.append(effect)
        if setFxChain(chain) { selectedEffectID = effect.id }
        updateAudioControls()
    }

    @objc private func removeFxAction() {
        guard let effect = selectedEffect else { return }
        var chain = currentFxChain()
        chain.removeAll { $0.id == effect.id }
        if setFxChain(chain) { selectedEffectID = chain.first?.id }
        updateAudioControls()
    }

    @objc private func moveFxUpAction() { moveSelectedFx(by: -1) }
    @objc private func moveFxDownAction() { moveSelectedFx(by: 1) }

    private func moveSelectedFx(by delta: Int) {
        guard let effect = selectedEffect else { return }
        var chain = currentFxChain()
        guard let index = chain.firstIndex(where: { $0.id == effect.id })
        else { return }
        let target = index + delta
        guard chain.indices.contains(target) else { return }
        chain.swapAt(index, target)
        _ = setFxChain(chain)
        updateAudioControls()
    }

    @objc private func fxChainChanged() {
        let chain = currentFxChain()
        let index = fxChainPopup.indexOfSelectedItem
        if chain.indices.contains(index) {
            selectedEffectID = chain[index].id
        }
        updateFxControls()
    }

    @objc private func fxBypassChanged() {
        guard var effect = selectedEffect else { return }
        effect.isBypassed = fxBypassCheckbox.state == .on
        var chain = currentFxChain()
        if let index = chain.firstIndex(where: { $0.id == effect.id }) {
            chain[index] = effect
            _ = setFxChain(chain)
        }
        updateAudioControls()
    }

    @objc private func fxParamChanged(_ sender: NSSlider) {
        guard var effect = selectedEffect else { return }
        let specs = TwoDAudioEffectSpec.parameters(for: effect.kind)
        guard specs.indices.contains(sender.tag) else { return }
        if audioEditSnapshot == nil { audioEditSnapshot = document }
        let spec = specs[sender.tag]
        let value = spec.minimum
            + Float(sender.doubleValue / 1000) * (spec.maximum - spec.minimum)
        effect.setParam(spec.key, value)
        var chain = currentFxChain()
        if let index = chain.firstIndex(where: { $0.id == effect.id }) {
            chain[index] = effect
            // Direct mutation during the drag; one undo on release.
            switch fxTarget {
            case .clip:
                if let clipID = selectedAudioClipID,
                   var clip = document.audioTimeline.clip(id: clipID)?.clip {
                    clip.effects = chain
                    _ = document.audioTimeline.updateClip(clip)
                }
            case .track:
                if let trackID = selectedAudioTrackID,
                   let trackIndex = document.audioTimeline.tracks
                    .firstIndex(where: { $0.id == trackID }) {
                    document.audioTimeline.tracks[trackIndex].effects = chain
                }
            case .master:
                document.audioTimeline.masterEffects = chain
            }
        }
        fxParamValueLabels[sender.tag].stringValue = formatFxParam(
            effect.param(spec.key), unit: spec.unit)
        if NSApp.currentEvent?.type == .leftMouseUp {
            finishAudioSliderEdit()
            updateAudioControls()
        }
    }

    private func formatFxParam(_ value: Float, unit: String) -> String {
        let number = abs(value) >= 100
            ? String(format: "%.0f", value)
            : String(format: "%.2f", value)
        return unit.isEmpty ? number : "\(number) \(unit)"
    }

    @objc private func captureNoisePrintAction() {
        guard let clip = selectedAudioClip else {
            showError("No Clip Selected",
                      "Select a dialogue clip, park the playhead on a "
                        + "quiet moment (room tone), then capture.")
            return
        }
        let directory = documentURL?.deletingLastPathComponent()
            ?? StudioWorkspace.scenesURL
        guard let url = TwoDAudioMedia.resolveURL(
            path: clip.path, documentDirectory: directory),
              let audio = try? TwoDAudioMedia.readMonoSamples(from: url)
        else {
            showError("Could Not Read Clip", clip.path)
            return
        }
        // One second of audio starting at the playhead position
        // inside the clip.
        let offsetFrames = max(currentFrame - clip.startFrame, 0)
        let startSample = Int(
            (Double(clip.trimInFrames + offsetFrames) / document.fps
                * audio.sampleRate).rounded())
        let count = Int(audio.sampleRate)
        let slice = Array(audio.samples.dropFirst(
            min(startSample, audio.samples.count)).prefix(count))
        guard slice.count >= TwoDAudioDSP.noiseFFTSize else {
            showError("Not Enough Audio",
                      "Move the playhead to a quiet stretch with at "
                        + "least a second of room tone after it.")
            return
        }
        let print = TwoDAudioDSP.captureNoisePrint(monoSamples: slice)
        fxTargetPopup.selectItem(at: 0) // clip chain
        var chain = selectedAudioClip?.effects ?? []
        if let index = chain.firstIndex(where: { $0.kind == .noiseReduction }) {
            chain[index].noisePrint = print
            selectedEffectID = chain[index].id
        } else {
            var effect = TwoDAudioEffect(kind: .noiseReduction)
            effect.noisePrint = print
            chain.append(effect)
            selectedEffectID = effect.id
        }
        _ = setFxChain(chain)
        fxStatusLabel.stringValue = "Noise print captured from frame "
            + "\(currentFrame); Noise Reduction is on the clip chain. "
            + "Adjust Strength to taste."
        updateAudioControls()
    }

    @objc private func loudnessTargetChanged() {
        let index = loudnessPopup.indexOfSelectedItem
        guard TwoDAudioLoudnessTarget.allCases.indices.contains(index)
        else { return }
        let target = TwoDAudioLoudnessTarget.allCases[index]
        applyAudioEdit { doc in
            doc.audioTimeline.loudnessTarget = target
            return true
        }
        updateAudioControls()
    }

    @objc private func duckChanged() {
        guard let track = selectedAudioTrack else { return }
        if audioEditSnapshot == nil { audioEditSnapshot = document }
        if let index = document.audioTimeline.tracks.firstIndex(
            where: { $0.id == track.id }) {
            document.audioTimeline.tracks[index].ducking.isEnabled =
                duckCheckbox.state == .on
            document.audioTimeline.tracks[index].ducking.amountDB =
                Float(duckAmountSlider.doubleValue)
        }
        duckAmountLabel.stringValue =
            "\(Int(duckAmountSlider.doubleValue.rounded())) dB"
        if NSApp.currentEvent?.type == .leftMouseUp
            || duckCheckbox.state != .on {
            finishAudioSliderEdit()
            updateAudioControls()
        }
    }

    @objc private func clipRatePitchChanged(_ sender: NSSlider) {
        guard var clip = selectedAudioClip else { return }
        if audioEditSnapshot == nil { audioEditSnapshot = document }
        clip.playbackRate = Float(clipRateSlider.doubleValue / 100)
        clip.pitchSemitones = Float(clipPitchSlider.doubleValue)
        _ = document.audioTimeline.updateClip(clip)
        clipRateLabel.stringValue = String(
            format: "%.2f×", clip.playbackRate)
        clipPitchLabel.stringValue = String(
            format: "%+.0f st", clip.pitchSemitones)
        if NSApp.currentEvent?.type == .leftMouseUp {
            finishAudioSliderEdit()
            updateAudioControls()
        }
    }

    @objc private func addAutomationKeyAction() {
        addAutomationKey(parameter: .volume)
    }

    @objc private func addPanAutomationKeyAction() {
        addAutomationKey(parameter: .pan)
    }

    private func addAutomationKey(
        parameter: TwoDAudioAutomationParameter
    ) {
        let frame = currentFrame
        switch fxTarget {
        case .clip:
            guard var clip = selectedAudioClip else {
                showError("No Clip Selected",
                          "Select a clip (or switch the chain target "
                            + "to Track) to add automation keys.")
                return
            }
            let value = parameter == .volume
                ? clip.automatedVolume(atTimelineFrame: frame)
                : clip.automatedPan(atTimelineFrame: frame)
            clip.automation.setAutomationPoint(
                parameter, frame: frame, value: value, easing: .easeInOut)
            applyAudioEdit { doc in doc.audioTimeline.updateClip(clip) }
        case .track, .master:
            guard let track = selectedAudioTrack else { return }
            let value = parameter == .volume
                ? track.automatedVolume(atTimelineFrame: frame)
                : track.automatedPan(atTimelineFrame: frame)
            applyAudioEdit { doc in
                guard let index = doc.audioTimeline.tracks.firstIndex(
                    where: { $0.id == track.id }) else { return false }
                doc.audioTimeline.tracks[index].automation
                    .setAutomationPoint(parameter, frame: frame,
                                        value: value, easing: .easeInOut)
                return true
            }
        }
        fxStatusLabel.stringValue = "\(parameter.displayName) key at "
            + "frame \(frame). Move the playhead, change the slider, "
            + "add another key — the curve draws over the strip. "
            + "Edit values by re-keying the same frame."
        updateAudioControls()
    }

    @objc private func spectrogramToggled() {
        guard spectrogramCheckbox.state == .on,
              let clip = selectedAudioClip else {
            audioStrip.spectrogram = nil
            return
        }
        let directory = documentURL?.deletingLastPathComponent()
            ?? StudioWorkspace.scenesURL
        guard let url = TwoDAudioMedia.resolveURL(
            path: clip.path, documentDirectory: directory) else { return }
        let clipID = clip.id
        Task { @MainActor in
            let columns = await Task.detached { () -> [[Float]] in
                guard let audio = try? TwoDAudioMedia.readMonoSamples(
                    from: url) else { return [] }
                return TwoDAudioDSP.spectrogram(
                    monoSamples: audio.samples,
                    sampleRate: audio.sampleRate)
            }.value
            if spectrogramCheckbox.state == .on {
                audioStrip.spectrogram = (clipID, columns)
            }
        }
    }

    // MARK: Takes / comping / punch

    @objc private func useTakeAction() {
        guard var clip = selectedAudioClip,
              clip.takes.indices.contains(takePopup.indexOfSelectedItem)
        else { return }
        let take = clip.takes[takePopup.indexOfSelectedItem]
        clip.path = take.path
        clip.activeTakeID = take.id
        if take.durationFrames > 0 {
            clip.sourceDurationFrames = take.durationFrames
        }
        applyAudioEdit { doc in doc.audioTimeline.updateClip(clip) }
        waveformRequests = waveformRequests.filter {
            !$0.hasPrefix(clip.id.uuidString)
        }
        updateAudioControls()
    }

    @objc private func compFromPlayheadAction() {
        guard var clip = selectedAudioClip,
              clip.takes.indices.contains(takePopup.indexOfSelectedItem)
        else {
            showError("No Take Selected",
                      "Record takes (loop/punch recording) first, "
                        + "then comp the best parts.")
            return
        }
        let take = clip.takes[takePopup.indexOfSelectedItem]
        let offset = min(max(currentFrame - clip.startFrame, 0),
                         clip.durationFrames - 1)
        clip.compSegments.removeAll {
            $0.endOffsetFrames > offset
        }
        clip.compSegments.append(TwoDAudioCompSegment(
            startOffsetFrames: offset,
            durationFrames: clip.durationFrames - offset,
            takeID: take.id))
        applyAudioEdit { doc in doc.audioTimeline.updateClip(clip) }
        fxStatusLabel.stringValue = "Comp: \(take.name) from frame "
            + "\(currentFrame) to the clip end."
        updateAudioControls()
    }

    @objc private func setPunchInAction() {
        applyAudioEdit { doc in
            doc.audioTimeline.punchInFrame = currentFrame
            if let out = doc.audioTimeline.punchOutFrame,
               out <= currentFrame {
                doc.audioTimeline.punchOutFrame = currentFrame + 48
            }
            return true
        }
        updateAudioControls()
    }

    @objc private func setPunchOutAction() {
        applyAudioEdit { doc in
            doc.audioTimeline.punchOutFrame = currentFrame
            if let punchIn = doc.audioTimeline.punchInFrame,
               punchIn >= currentFrame {
                doc.audioTimeline.punchInFrame = max(currentFrame - 48, 0)
            }
            return true
        }
        updateAudioControls()
    }

    @objc private func loopRecordToggled() {
        let value = loopRecordCheckbox.state == .on
        applyAudioEdit { doc in
            doc.audioTimeline.loopRecord = value
            return true
        }
        updateAudioControls()
    }

    private func updateFxControls() {
        let wasUpdating = isUpdatingControls
        isUpdatingControls = true
        let chain = currentFxChain()
        fxChainPopup.removeAllItems()
        if chain.isEmpty {
            fxChainPopup.addItem(withTitle: "(no effects)")
        } else {
            for effect in chain {
                fxChainPopup.addItem(withTitle:
                    (effect.isBypassed ? "○ " : "● ") + effect.name)
            }
            if let effect = selectedEffect,
               let index = chain.firstIndex(where: { $0.id == effect.id }) {
                fxChainPopup.selectItem(at: index)
                selectedEffectID = effect.id
            }
        }
        let effect = selectedEffect
        fxBypassCheckbox.state = effect?.isBypassed == true ? .on : .off
        fxBypassCheckbox.isEnabled = effect != nil
        let specs = effect.map {
            TwoDAudioEffectSpec.parameters(for: $0.kind)
        } ?? []
        for index in fxParamRows.indices {
            if specs.indices.contains(index), let effect {
                fxParamRows[index].isHidden = false
                let spec = specs[index]
                fxParamLabels[index].stringValue = spec.label
                let value = effect.param(spec.key)
                fxParamSliders[index].doubleValue = Double(
                    (value - spec.minimum)
                        / max(spec.maximum - spec.minimum, 0.0001)) * 1000
                fxParamValueLabels[index].stringValue = formatFxParam(
                    value, unit: spec.unit)
                fxParamSliders[index].toolTip =
                    "\(effect.name) — \(spec.label)"
            } else {
                fxParamRows[index].isHidden = true
            }
        }
        if fxStatusLabel.stringValue.isEmpty {
            fxStatusLabel.stringValue = chain.isEmpty
                ? "No effects on this chain yet. Apply a preset or Add an effect."
                : "\(chain.count) effect(s) in chain; signal flows in list order. Preview and export use identical DSP."
        }
        loudnessPopup.selectItem(at:
            TwoDAudioLoudnessTarget.allCases.firstIndex(
                of: document.audioTimeline.loudnessTarget) ?? 0)
        if let track = selectedAudioTrack {
            duckCheckbox.state = track.ducking.isEnabled ? .on : .off
            duckAmountSlider.doubleValue = Double(track.ducking.amountDB)
            duckAmountLabel.stringValue =
                "\(Int(track.ducking.amountDB.rounded())) dB"
        }
        if let clip = selectedAudioClip {
            clipRateSlider.doubleValue = Double(clip.playbackRate) * 100
            clipRateLabel.stringValue = String(
                format: "%.2f×", clip.playbackRate)
            clipPitchSlider.doubleValue = Double(clip.pitchSemitones)
            clipPitchLabel.stringValue = String(
                format: "%+.0f st", clip.pitchSemitones)
            takePopup.removeAllItems()
            if clip.takes.isEmpty {
                takePopup.addItem(withTitle: "(no takes)")
            } else {
                for take in clip.takes {
                    takePopup.addItem(withTitle:
                        (take.id == clip.activeTakeID ? "● " : "")
                            + take.name)
                }
                if let active = clip.activeTakeID,
                   let index = clip.takes.firstIndex(
                    where: { $0.id == active }) {
                    takePopup.selectItem(at: index)
                }
            }
        } else {
            takePopup.removeAllItems()
            takePopup.addItem(withTitle: "(no clip)")
        }
        clipRateSlider.isEnabled = selectedAudioClip != nil
        clipPitchSlider.isEnabled = selectedAudioClip != nil
        loopRecordCheckbox.state =
            document.audioTimeline.loopRecord ? .on : .off
        isUpdatingControls = wasUpdating
    }

    // MARK: WAV mixdown export

    @objc private func exportWAVMixdown() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.wav]
        panel.nameFieldStringValue = "\(document.name)-mix.wav"
        panel.message = "Export the scene audio mix as a 48 kHz "
            + "stereo WAV (master volume and normalize applied)."
        StudioWorkspace.prepare(panel, folder: StudioWorkspace.rendersURL)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let snapshot = document
        let directory = documentURL?.deletingLastPathComponent()
            ?? StudioWorkspace.scenesURL
        Task { @MainActor in
            do {
                let result = try await Task.detached {
                    try TwoDAudioMedia.exportWAVMixdown(
                        document: snapshot, documentDirectory: directory,
                        to: url, overwrite: true)
                }.value
                let alert = NSAlert()
                alert.messageText = "WAV Mixdown Exported"
                alert.informativeText = "\(url.path)\n"
                    + result.status.message
                    + String(
                        format: "\nPeak %.2f (%.1f dBFS)",
                        result.peak, TwoDAudioMix.decibels(linear: result.peak))
                    + (result.loudness.map {
                        "\nLoudness: \($0.summary)"
                    } ?? "")
                    + (result.clippedSamples > 0
                        ? "\n\(result.clippedSamples) samples clipped — "
                            + "lower volumes or enable Normalize."
                        : "")
                alert.beginSheetModal(for: window, completionHandler: nil)
            } catch {
                showError("WAV Export Failed", error.localizedDescription)
            }
        }
    }

    // MARK: Audio panel refresh

    private func updateAudioLabels() {
        if let clip = selectedAudioClip {
            clipVolumeLabel.stringValue =
                "\(Int((clip.volume * 100).rounded()))%"
            clipPanLabel.stringValue = clip.pan == 0
                ? "C" : (clip.pan < 0
                    ? "L\(Int((-clip.pan * 100).rounded()))"
                    : "R\(Int((clip.pan * 100).rounded()))")
            clipFadeInLabel.stringValue = "\(clip.fadeInFrames)f"
            clipFadeOutLabel.stringValue = "\(clip.fadeOutFrames)f"
            audioClipLabel.stringValue = "\(clip.name) · "
                + "f\(clip.startFrame)–\(clip.endFrame - 1)"
        } else {
            audioClipLabel.stringValue = "No clip selected"
        }
        if let track = selectedAudioTrack {
            trackVolumeLabel.stringValue =
                "\(Int((track.volume * 100).rounded()))%"
            trackPanLabel.stringValue = track.pan == 0
                ? "C" : (track.pan < 0
                    ? "L\(Int((-track.pan * 100).rounded()))"
                    : "R\(Int((track.pan * 100).rounded()))")
            audioTrackLabel.stringValue = "Track: \(track.name)"
        }
        masterVolumeLabel.stringValue =
            "\(Int((document.audioTimeline.masterVolume * 100).rounded()))%"
    }

    private func updateAudioControls() {
        // Clamp selection to what exists.
        if let selectedAudioTrackID,
           document.audioTimeline.track(id: selectedAudioTrackID) == nil {
            self.selectedAudioTrackID = nil
        }
        if let selectedAudioClipID,
           document.audioTimeline.clip(id: selectedAudioClipID) == nil {
            self.selectedAudioClipID = nil
        }
        if selectedAudioTrackID == nil {
            selectedAudioTrackID = document.audioTimeline.tracks.first(
                where: { $0.kind == .dialogue })?.id
                ?? document.audioTimeline.tracks.first?.id
        }
        audioStrip.document = document
        audioStrip.currentFrame = currentFrame
        audioStrip.selectedTrackID = selectedAudioTrackID
        audioStrip.selectedClipID = selectedAudioClipID

        let wasUpdating = isUpdatingControls
        isUpdatingControls = true
        if let clip = selectedAudioClip {
            clipVolumeSlider.doubleValue = Double(clip.volume) * 100
            clipPanSlider.doubleValue = Double(clip.pan) * 100
            clipFadeInSlider.doubleValue = Double(clip.fadeInFrames)
            clipFadeOutSlider.doubleValue = Double(clip.fadeOutFrames)
            clipLoopCheckbox.state = clip.loop ? .on : .off
            clipMuteCheckbox.state = clip.isMuted ? .on : .off
        }
        for control in [clipVolumeSlider, clipPanSlider,
                        clipFadeInSlider, clipFadeOutSlider] {
            control.isEnabled = selectedAudioClip != nil
        }
        clipLoopCheckbox.isEnabled = selectedAudioClip != nil
        clipMuteCheckbox.isEnabled = selectedAudioClip != nil
        if let track = selectedAudioTrack {
            trackVolumeSlider.doubleValue = Double(track.volume) * 100
            trackPanSlider.doubleValue = Double(track.pan) * 100
        }
        masterVolumeSlider.doubleValue =
            Double(document.audioTimeline.masterVolume) * 100
        normalizeCheckbox.state =
            document.audioTimeline.normalizeOnExport ? .on : .off
        // Cue list.
        cuePopup.removeAllItems()
        cuePopup.addItem(withTitle: "Cues (\(document.audioTimeline.markers.count))")
        for marker in document.audioTimeline.sortedMarkers {
            cuePopup.addItem(withTitle: "f\(marker.frame) · \(marker.name)")
        }
        isUpdatingControls = wasUpdating
        updateFxControls()
        updateAudioLabels()
        if !audioRecorder.isRecording, countInTimer == nil {
            let status = TwoDMovieAudioStatus.resolve(
                document: document,
                documentDirectory: documentURL?.deletingLastPathComponent()
                    ?? StudioWorkspace.scenesURL)
            audioStatusLabel.stringValue = status.message
                + (document.audioTimeline.normalizeOnExport
                    ? " · normalize on" : "")
        }
        loadWaveforms()
    }

    /// Load waveform peaks for clips we have not seen (background,
    /// cached in the media layer by file identity).
    private func loadWaveforms() {
        let directory = documentURL?.deletingLastPathComponent()
            ?? StudioWorkspace.scenesURL
        for track in document.audioTimeline.tracks {
            for clip in track.clips {
                let key = "\(clip.id.uuidString)|\(clip.path)"
                guard !waveformRequests.contains(key),
                      let url = TwoDAudioMedia.resolveURL(
                        path: clip.path, documentDirectory: directory),
                      FileManager.default.fileExists(atPath: url.path)
                else { continue }
                waveformRequests.insert(key)
                let clipID = clip.id
                Task { @MainActor in
                    let peaks = await Task.detached {
                        TwoDAudioMedia.waveformPeaks(url: url, bucketCount: 512)
                    }.value
                    audioStrip.peaks[clipID] = peaks
                }
            }
        }
    }

    private func buildWindow() {
        window.minSize = NSSize(width: 1100, height: 600)
        StudioTheme.apply(to: window)
        let sidebarMinWidth: CGFloat = 272
        let sidebarMaxWidth: CGFloat = 300
        let canvasMinWidth: CGFloat = 360
        let topAreaMinHeight: CGFloat = 220
        let timelineMinHeight: CGFloat = 160
        let panelMargin: CGFloat = 12
        let sidebarDividerWidth: CGFloat = 8
        let timelineDividerHeight: CGFloat = 10
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 1280, height: 850))
        content.wantsLayer = true
        content.layer?.backgroundColor = StudioTheme.background.cgColor
        window.contentView = content

        holdLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        holdLabel.textColor = StudioTheme.textSecondary

        styleField(lagField)
        lagField.widthAnchor.constraint(equalToConstant: 34).isActive = true
        lagField.toolTip = "Mirror delay in frames (3 = the Glass Lung reflection lag)"

        frameField.target = self
        frameField.action = #selector(frameFieldChanged)
        styleField(frameField)
        frameField.widthAnchor.constraint(equalToConstant: 46).isActive = true
        frameField.stringValue = String(currentFrame)

        styleField(brushWidthField)
        brushWidthField.widthAnchor.constraint(equalToConstant: 38).isActive = true
        brushWidthField.target = self
        brushWidthField.action = #selector(brushSettingsChanged)

        for field in [fpsField, startFrameField, endFrameField] {
            styleField(field)
            field.widthAnchor.constraint(equalToConstant: 38).isActive = true
            field.target = self
            field.action = #selector(applyTiming)
        }
        updateTimingFields()

        onionCheckbox.state = .on
        StudioTheme.styleCheckbox(onionCheckbox)
        onionCheckbox.toolTip = "Show neighbouring cels ghosted on the canvas"
        onionCheckbox.target = self
        onionCheckbox.action = #selector(onionSkinChanged)

        StudioTheme.styleCheckbox(timingChartCheckbox)
        timingChartCheckbox.toolTip = "Show timing-chart spacing numbers between key cels on the selected layer"
        timingChartCheckbox.target = self
        timingChartCheckbox.action = #selector(timingChartChanged)

        StudioTheme.styleCheckbox(guidesCheckbox)
        guidesCheckbox.toolTip = "Show staging guides: rule of thirds, centre cross, action-safe (90%) and title-safe (80%) areas"
        guidesCheckbox.target = self
        guidesCheckbox.action = #selector(stagingGuidesChanged)

        StudioTheme.stylePopup(switchPopup)
        switchPopup.target = self
        switchPopup.action = #selector(switchPopupChanged)
        switchPopup.widthAnchor.constraint(equalToConstant: 240).isActive = true
        switchPopup.addItem(withTitle: "—")

        colorWell.color = Self.nsColor(from: colorWheel.rgba)
        colorWell.colorWellStyle = .minimal
        colorWell.controlSize = .small
        colorWell.widthAnchor.constraint(equalToConstant: 28).isActive = true
        colorWell.heightAnchor.constraint(equalToConstant: 18).isActive = true
        colorWell.target = self
        colorWell.action = #selector(brushSettingsChanged)

        for field in transformFields.values {
            styleField(field)
            field.widthAnchor.constraint(equalToConstant: 64).isActive = true
        }

        playButton.target = self
        playButton.action = #selector(togglePlayback)
        StudioTheme.configureIconOnly(
            playButton, symbol: "play.fill",
            toolTip: "Play (exposure sheet timing)", as: .primary)
        let audioToggle = makeButton(
            "Hide Audio Panel", symbol: "waveform",
            #selector(toggleAudioPanelAction))
        audioToggle.setButtonType(.toggle)
        audioPanelToggleButton = audioToggle
        updateAudioPanelToggleAppearance()

        let toolbar = NSStackView()
        toolbar.orientation = .vertical
        toolbar.alignment = .leading
        toolbar.spacing = StudioTheme.spacingS
        let toolbarSpacer = NSView()
        toolbarSpacer.setContentHuggingPriority(.init(1), for: .horizontal)
        toolbarSpacer.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        let newProjectButton = makeButton("New Project", symbol: "plus.square.on.square", #selector(newProjectAction))
        StudioTheme.refresh(newProjectButton, as: .primary, selected: false, hovering: false)
        if let themed = newProjectButton as? ThemedButton { themed.kind = .primary }
        let lookButton = makeButton("Glass Lung Look", symbol: "wand.and.stars", #selector(toggleGlassLungLook))
        lookButton.setButtonType(.toggle)
        if let themed = lookButton as? ThemedButton { themed.kind = .tool }
        lookButton.toolTip = "Glass Lung Look — toggle the film look (grain, weave, halation, grade)"
        lookButton.setAccessibilityLabel("Glass Lung Look")
        self.lookButton = lookButton
        StudioTheme.setSelected(document.look == .glassLung, on: lookButton)
        let fileRow = makeToolbarRow([
            newProjectButton,
            makeButton("Open…", symbol: "folder", #selector(openDocument)),
            makeButton("Save (Cmd+S)", symbol: "square.and.arrow.down", #selector(saveDocumentAction)),
            makeSeparator(),
            makeButton("Add Drawing Layer", symbol: "square.3.layers.3d", #selector(addDrawingLayer)),
            makeButton("Add Cutout Layer", symbol: "scissors", #selector(addCutoutLayer)),
            makeButton("Add Switch Layer", symbol: "arrow.left.arrow.right", #selector(addSwitchLayer)),
            makeButton("Add FX Layer — rain, steam, flicker, glow, shadow wipe", symbol: "sparkles", #selector(addFXLayer)),
            makeButton("Add Child Layer", symbol: "arrow.turn.down.right", #selector(addChildLayer)),
            makeButton("Delete Layer", symbol: "trash", #selector(removeLayer)),
            makeButton("Show/Hide Layer", symbol: "eye", #selector(toggleLayerVisibility)),
            makeSeparator(),
            makeMenuButton(
                "Import", symbol: "tray.and.arrow.down",
                items: [
                    ("Image…", #selector(importRasterImages)),
                    ("Video…", #selector(importVideo)),
                    ("Sheet…", #selector(importSheet)),
                    ("Audio…", #selector(importAudio)),
                    ("Production Reference…", #selector(importReference)),
                ],
                toolTip: "Import an image, video clip, or production sheet as cels, or add an audio clip to the Music track"
            ),
            makeMenuButton(
                "Export", symbol: "tray.and.arrow.up",
                items: [
                    ("Celpack…", #selector(exportCelpack)),
                    ("Movie…", #selector(exportMovie)),
                    ("WAV Mixdown…", #selector(exportWAVMixdown)),
                    ("Layer Passes (transparent PNGs)…", #selector(exportLayerPasses)),
                    ("Contact Sheet Preview…", #selector(exportContactSheet)),
                ],
                toolTip: "Export a celpack, movie (audio mixed in), WAV mixdown, transparent layer passes, or a contact-sheet preview"
            ),
            toolbarSpacer,
            makeButton(
                "AI Copilot — request cels from an AI, blend/cleanup assists, director check",
                symbol: "sparkles.rectangle.stack", #selector(showCopilot)),
            makeButton(
                "MCP Server — connect an AI assistant to this studio",
                symbol: "network", #selector(showMCP)),
            makeTemplateButton(),
            makeHelpButton(),
        ])
        fileRow.distribution = .fill
        toolbar.addArrangedSubview(fileRow)
        toolbar.addArrangedSubview(makeToolbarRow([
            makeButton("New Cel", symbol: "plus.rectangle", #selector(addCel)),
            makeButton("Duplicate Cel", symbol: "doc.on.doc", #selector(duplicateCel)),
            makeButton("Delete Cel", symbol: "minus.rectangle", #selector(deleteCel)),
            makeSeparator(),
            makeButton("Decrease Hold", symbol: "minus", #selector(decreaseHold)),
            makeButton("Increase Hold", symbol: "plus", #selector(increaseHold)),
            holdLabel,
            makeSeparator(),
            labeledControl("Lag", lagField),
            makeButton("Add Mirror Lag", symbol: "rectangle.on.rectangle", #selector(addMirrorLag)),
            makeSeparator(),
            lookButton,
            audioToggle,
            makeButton("Shaders — stack 2D anime shaders on the frame or selected layer", symbol: "camera.filters", #selector(showShaders)),
            makeButton("Puppet Creator — rig, pose, IK, walk cycles and face rig", symbol: "figure.stand", #selector(showPuppet)),
        ]))
        let toolbarBarHeight = toolbar.fittingSize.height + StudioTheme.spacingM * 2
        let toolbarBar = StudioTheme.card(wrapping: toolbar, padding: StudioTheme.spacingM)
        fileRow.widthAnchor.constraint(equalTo: toolbar.widthAnchor).isActive = true
        toolbarBar.heightAnchor.constraint(equalToConstant: toolbarBarHeight).isActive = true

        // Sidebar: titled section cards in a scroll view, so the panel
        // stays tidy at any window height.
        let sidebar = NSStackView()
        sidebar.orientation = .vertical
        sidebar.alignment = .leading
        sidebar.spacing = StudioTheme.spacingM
        sidebar.translatesAutoresizingMaskIntoConstraints = false

        layerTable.headerView = nil
        layerTable.delegate = self
        layerTable.dataSource = self
        let layerColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("layer"))
        layerColumn.width = 224
        layerTable.addTableColumn(layerColumn)
        layerTable.frame = NSRect(x: 0, y: 0, width: 240, height: 168)
        layerScroll.documentView = layerTable
        StudioTheme.styleTable(layerTable, in: layerScroll)
        layerScroll.translatesAutoresizingMaskIntoConstraints = false
        layerScroll.widthAnchor.constraint(equalToConstant: 240).isActive = true
        layerScroll.heightAnchor.constraint(equalToConstant: 168).isActive = true
        sidebar.addArrangedSubview(StudioTheme.sectionCard(title: "Layers", content: layerScroll))

        let transformGrid = NSGridView(views: [
            [fieldLabel("X"), transformFields["x"]!, fieldLabel("Y"), transformFields["y"]!],
            [fieldLabel("Rot"), transformFields["rotation"]!, fieldLabel("SX"), transformFields["scaleX"]!],
            [fieldLabel("SY"), transformFields["scaleY"]!, fieldLabel("PX"), transformFields["pivotX"]!],
            [fieldLabel("PY"), transformFields["pivotY"]!, NSView(), NSView()],
        ])
        transformGrid.rowSpacing = StudioTheme.spacingXS
        transformGrid.columnSpacing = StudioTheme.spacingXS
        transformGrid.translatesAutoresizingMaskIntoConstraints = false
        for column in 0..<transformGrid.numberOfColumns {
            transformGrid.column(at: column).xPlacement = column % 2 == 0 ? .trailing : .fill
        }
        StudioTheme.stylePopup(easingPopup)
        easingPopup.removeAllItems()
        easingPopup.addItems(withTitles: KeyInterpolation.allCases.map(\.displayName))
        easingPopup.selectItem(at: KeyInterpolation.allCases.firstIndex(of: .easeInOut) ?? 0)
        easingPopup.toolTip = "Easing from the key you set to the next key"
        easingPopup.setAccessibilityLabel("Transform key easing")
        easingPopup.widthAnchor.constraint(equalToConstant: 150).isActive = true
        let transformStack = NSStackView(views: [
            transformGrid,
            labeledControl("Easing", easingPopup),
            makeToolbarRow([
                makeButton("Set Transform Key", symbol: "diamond", #selector(setTransformKey), iconOnly: false),
                makeButton("Delete Key", symbol: "diamond.fill", #selector(deleteTransformKey), iconOnly: false),
            ]),
            StudioTheme.caption("Motion path shows on canvas with 2+ keys"),
        ])
        transformStack.orientation = .vertical
        transformStack.alignment = .leading
        transformStack.spacing = StudioTheme.spacingS
        let switchButtons = makeToolbarRow([
            makeButton("Key Switch", symbol: "key.fill", #selector(keySwitchAction), iconOnly: false),
            makeButton("Lip Sync…", symbol: "waveform", #selector(runLipSync), iconOnly: false),
        ])
        let switchStack = NSStackView(views: [switchPopup, switchButtons])
        switchStack.orientation = .vertical
        switchStack.alignment = .leading
        switchStack.spacing = StudioTheme.spacingS
        sidebar.addArrangedSubview(StudioTheme.sectionCard(title: "Switch Layer", content: switchStack))
        sidebar.addArrangedSubview(StudioTheme.sectionCard(title: "Layer Transform", content: transformStack))

        let toolGrid = NSGridView(views: [
            [makeToolButton(.fill, "Fill F"), makeToolButton(.eyedropper, "Picker I")],
            [makeToolButton(.sculpt, "Sculpt S"), makeToolButton(.smudge, "Smudge M")],
        ])
        toolGrid.rowSpacing = StudioTheme.spacingXS
        toolGrid.columnSpacing = StudioTheme.spacingXS
        StudioTheme.styleCheckbox(paperCheckbox)
        paperCheckbox.state = .off
        paperCheckbox.target = self
        paperCheckbox.action = #selector(paperSettingsChanged)
        paperCheckbox.toolTip = "Draw a subtle paper grain over the stage (saved in the project and exported)"
        for slider in [sizeSlider, densitySlider, hardnessSlider, stabilizerSlider,
                       opacitySlider, taperSlider, textureSlider, paperSlider] {
            slider.target = self
            slider.action = #selector(brushSlidersChanged)
            StudioTheme.styleSlider(slider)
        }
        paperSlider.target = self
        paperSlider.action = #selector(paperSettingsChanged)
        paperSlider.widthAnchor.constraint(equalToConstant: 88).isActive = true
        for label in [opacityValueLabel, taperValueLabel, textureValueLabel, paperValueLabel] {
            label.font = StudioTheme.monoFont
            label.textColor = StudioTheme.textPrimary
            label.alignment = .right
            label.widthAnchor.constraint(equalToConstant: 40).isActive = true
        }
        let brushSwatches = makeBrushSwatchGrid()
        let paperRow = makeToolbarRow([paperCheckbox, paperSlider, paperValueLabel])
        let toolHint = StudioTheme.caption("[ ] size · ⌥+Eraser deletes · Shift+S smooth · ⌥+S pinch")
        let toolsStack = NSStackView(views: [
            brushSwatches,
            toolGrid,
            sliderRow("Size", sizeSlider, sizeValueLabel),
            sliderRow("Opacity", opacitySlider, opacityValueLabel),
            sliderRow("Density", densitySlider, densityValueLabel),
            sliderRow("Hardness", hardnessSlider, hardnessValueLabel),
            sliderRow("Taper", taperSlider, taperValueLabel),
            sliderRow("Texture", textureSlider, textureValueLabel),
            sliderRow("Stabilizer", stabilizerSlider, stabilizerValueLabel),
            paperRow,
            toolHint,
        ])
        toolsStack.orientation = .vertical
        toolsStack.alignment = .leading
        toolsStack.spacing = StudioTheme.spacingS
        sidebar.addArrangedSubview(StudioTheme.sectionCard(title: "Drawing Tools", content: toolsStack))
        colorWheel.onColorChanged = { [weak self] color in
            guard let self else { return }
            self.colorWell.color = Self.nsColor(from: color)
            self.canvasView.brushColor = color
        }
        sidebar.addArrangedSubview(StudioTheme.sectionCard(title: "Color", content: colorWheel))
        sidebar.addArrangedSubview(StudioTheme.sectionCard(title: "Project Palette", content: makePaletteCard()))
        StudioTheme.stylePopup(fxKindPopup)
        fxKindPopup.removeAllItems()
        fxKindPopup.addItems(withTitles: TwoDFXKind.allCases.map(\.displayName))
        fxKindPopup.target = self
        fxKindPopup.action = #selector(fxSettingsChanged)
        fxKindPopup.toolTip = "Effect preset for the selected FX layer (color comes from the color well)"
        fxKindPopup.widthAnchor.constraint(equalToConstant: 150).isActive = true
        for slider in [fxAmountSlider, fxSpeedSlider] {
            slider.target = self
            slider.action = #selector(fxSettingsChanged)
            StudioTheme.styleSlider(slider)
        }
        let fxStack = NSStackView(views: [
            labeledControl("Effect", fxKindPopup),
            sliderRow("Amount", fxAmountSlider, fxAmountLabel),
            sliderRow("Speed", fxSpeedSlider, fxSpeedLabel),
            makeToolbarRow([
                makeButton("Add FX Layer", symbol: "sparkles", #selector(addFXLayer), iconOnly: false),
                makeButton("Key Amount", symbol: "diamond", #selector(keyFXAmount), iconOnly: false),
            ]),
            labeledControl("Wipe Cycle (frames)", fxCycleField),
            makeToolbarRow([
                makeButton("Key Wipe Position", symbol: "diamond.fill", #selector(keyFXPosition), iconOnly: false),
                makeButton("Merge Paint", symbol: "square.stack.3d.down.right", #selector(mergePaint), iconOnly: false),
            ]),
            StudioTheme.caption("Glow blooms bright areas below it. Shadow Wipe: cycle frames, or Key Wipe Position (Amount = edge). Select an FX layer to edit it live"),
        ])
        fxStack.orientation = .vertical
        fxStack.alignment = .leading
        fxStack.spacing = StudioTheme.spacingS
        sidebar.addArrangedSubview(StudioTheme.sectionCard(title: "Effects", content: fxStack))
        fxCycleField.target = self
        fxCycleField.action = #selector(fxSettingsChanged)
        fxCycleField.toolTip = "Shadow Wipe sweep length in frames (ignored once position keys exist)"
        // Performance card (0.14.0): threads + cache for this Mac.
        let perfSettings = TwoDPerformanceStore.settings
        StudioTheme.stylePopup(perfThreadsPopup)
        perfThreadsPopup.addItems(withTitles: [
            "Auto (all cores)", "2", "4", "6", "8", "12", "16"])
        perfThreadsPopup.selectItem(at: [0, 2, 4, 6, 8, 12, 16]
            .firstIndex(of: perfSettings.threads) ?? 0)
        perfThreadsPopup.target = self
        perfThreadsPopup.action = #selector(performanceChanged)
        perfThreadsPopup.toolTip = "Worker threads for export and pixel work"
        StudioTheme.stylePopup(perfCachePopup)
        perfCachePopup.addItems(withTitles: ["1 GB", "2 GB", "4 GB", "8 GB"])
        perfCachePopup.selectItem(at: [1024, 2048, 4096, 8192]
            .firstIndex(of: perfSettings.cacheMegabytes) ?? 2)
        perfCachePopup.target = self
        perfCachePopup.action = #selector(performanceChanged)
        perfCachePopup.toolTip = "Decoded cel + frame cache budget"
        perfSummaryLabel.stringValue = TwoDPerformanceStore.summary
        perfSummaryLabel.font = NSFont.systemFont(ofSize: 11)
        perfSummaryLabel.textColor = StudioTheme.textSecondary
        perfSummaryLabel.lineBreakMode = .byWordWrapping
        perfSummaryLabel.maximumNumberOfLines = 3
        let perfStack = NSStackView(views: [
            labeledControl("Threads", perfThreadsPopup),
            labeledControl("Cache", perfCachePopup),
            perfSummaryLabel,
            StudioTheme.caption("Export, bucket, smudge, cleanup and halation run across cores; neighbors pre-render for scrubbing"),
        ])
        perfStack.orientation = .vertical
        perfStack.alignment = .leading
        perfStack.spacing = StudioTheme.spacingS
        sidebar.addArrangedSubview(
            StudioTheme.sectionCard(title: "Performance", content: perfStack))

        // Audio card (0.23.0): clip inspector, track + master mix,
        // recording and cues. The strip itself sits under the
        // exposure sheet; this card is the fine control.
        for slider in [clipVolumeSlider, clipPanSlider, clipFadeInSlider,
                       clipFadeOutSlider, trackVolumeSlider,
                       trackPanSlider, masterVolumeSlider] {
            slider.target = self
            slider.action = #selector(audioInspectorChanged(_:))
            slider.isContinuous = true
            StudioTheme.styleSlider(slider)
        }
        clipVolumeSlider.toolTip = "Selected clip volume (100% = unity, up to 200%)"
        clipPanSlider.toolTip = "Selected clip pan (left ↔ right)"
        clipFadeInSlider.toolTip = "Selected clip fade-in, in frames"
        clipFadeOutSlider.toolTip = "Selected clip fade-out, in frames"
        trackVolumeSlider.toolTip = "Selected track volume"
        trackPanSlider.toolTip = "Selected track pan"
        masterVolumeSlider.toolTip = "Master volume for playback and exports"
        for checkbox in [clipLoopCheckbox, clipMuteCheckbox,
                         normalizeCheckbox, countInCheckbox] {
            StudioTheme.styleCheckbox(checkbox)
        }
        clipLoopCheckbox.target = self
        clipLoopCheckbox.action = #selector(audioToggleChanged(_:))
        clipLoopCheckbox.toolTip = "Repeat the trimmed clip segment (rain/hum beds)"
        clipMuteCheckbox.target = self
        clipMuteCheckbox.action = #selector(audioToggleChanged(_:))
        normalizeCheckbox.target = self
        normalizeCheckbox.action = #selector(audioToggleChanged(_:))
        normalizeCheckbox.toolTip = "Peak-normalize movie/WAV/episode exports to -1 dB"
        countInCheckbox.state = .on
        countInCheckbox.toolTip = "Three beeps before recording starts"
        audioClipLabel.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        audioClipLabel.textColor = StudioTheme.textPrimary
        audioClipLabel.lineBreakMode = .byTruncatingTail
        audioTrackLabel.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        audioTrackLabel.textColor = StudioTheme.textPrimary
        StudioTheme.stylePopup(cuePopup)
        cuePopup.target = self
        cuePopup.action = #selector(cuePopupChanged)
        cuePopup.toolTip = "Jump to a marker/cue"
        cuePopup.widthAnchor.constraint(equalToConstant: 150).isActive = true
        recordButton = makeButton(
            "Record voiceover onto Dialogue at the playhead (R in Audio panel)",
            symbol: "record.circle", #selector(toggleRecordingAction),
            iconOnly: false)
        let audioStack = NSStackView(views: [
            audioClipLabel,
            sliderRow("Volume", clipVolumeSlider, clipVolumeLabel),
            sliderRow("Pan", clipPanSlider, clipPanLabel),
            sliderRow("Fade In", clipFadeInSlider, clipFadeInLabel),
            sliderRow("Fade Out", clipFadeOutSlider, clipFadeOutLabel),
            makeToolbarRow([clipLoopCheckbox, clipMuteCheckbox]),
            makeToolbarRow([
                makeButton("Split at Playhead (K)", symbol: "scissors",
                           #selector(splitAudioClipAction), iconOnly: false),
                makeButton("Delete Clip", symbol: "trash",
                           #selector(deleteAudioClipAction), iconOnly: false),
            ]),
            audioTrackLabel,
            sliderRow("Track Vol", trackVolumeSlider, trackVolumeLabel),
            sliderRow("Track Pan", trackPanSlider, trackPanLabel),
            makeToolbarRow([
                makeButton("Add Track", symbol: "plus",
                           #selector(addAudioTrackAction), iconOnly: false),
                makeButton("Rename", symbol: "pencil",
                           #selector(renameAudioTrackAction), iconOnly: false),
            ]),
            makeToolbarRow([
                makeButton("Track Up", symbol: "chevron.up",
                           #selector(moveAudioTrackUpAction), iconOnly: false),
                makeButton("Track Down", symbol: "chevron.down",
                           #selector(moveAudioTrackDownAction), iconOnly: false),
                makeButton("Delete Track", symbol: "trash",
                           #selector(deleteAudioTrackAction), iconOnly: false),
            ]),
            sliderRow("Master", masterVolumeSlider, masterVolumeLabel),
            normalizeCheckbox,
            makeToolbarRow([recordButton, countInCheckbox]),
            makeToolbarRow([
                makeButton("Add Marker (M)", symbol: "flag",
                           #selector(addAudioMarkerAction), iconOnly: false),
                makeButton("Previous Cue (Shift+←)", symbol: "backward.end",
                           #selector(previousCueAction)),
                makeButton("Next Cue (Shift+→)", symbol: "forward.end",
                           #selector(nextCueAction)),
            ]),
            labeledControl("Cues", cuePopup),
            StudioTheme.caption("Drag clips to move · edge-drag trims · M/S in track headers · scrub hears the mix"),
        ])
        audioStack.orientation = .vertical
        audioStack.alignment = .leading
        audioStack.spacing = StudioTheme.spacingS
        sidebar.addArrangedSubview(
            StudioTheme.sectionCard(title: "Audio", content: audioStack))

        // Audio Effects card (0.25.0): insert rack for clip/track/
        // master, presets, automation, ducking, pitch/time,
        // mastering, takes/comping and punch recording.
        for popup in [fxTargetPopup, fxPresetPopup, fxAddPopup,
                      fxChainPopup, loudnessPopup, takePopup] {
            StudioTheme.stylePopup(popup)
            popup.widthAnchor.constraint(equalToConstant: 170).isActive = true
        }
        fxTargetPopup.addItems(withTitles: ["Clip", "Track", "Master"])
        fxTargetPopup.selectItem(at: 1)
        fxTargetPopup.target = self
        fxTargetPopup.action = #selector(fxTargetChanged)
        fxTargetPopup.toolTip = "Which insert chain to edit: selected clip, selected track, or master bus"
        fxPresetPopup.addItems(withTitles: TwoDAudioPresets.all.map(\.name))
        fxPresetPopup.target = self
        fxPresetPopup.action = #selector(fxPresetChanged)
        fxPresetPopup.toolTip = "Effect preset chains (Dialogue Clean, Radio Guard, Concrete Hall…)"
        fxAddPopup.addItems(withTitles:
            TwoDAudioEffectKind.allCases.map(\.displayName))
        fxAddPopup.toolTip = "Effect to add to the chain"
        fxChainPopup.target = self
        fxChainPopup.action = #selector(fxChainChanged)
        fxChainPopup.toolTip = "Effects in the chain, in order (signal flows top to bottom)"
        StudioTheme.styleCheckbox(fxBypassCheckbox)
        fxBypassCheckbox.target = self
        fxBypassCheckbox.action = #selector(fxBypassChanged)
        fxBypassCheckbox.toolTip = "Bypass the selected effect (A/B compare)"
        for (index, slider) in fxParamSliders.enumerated() {
            slider.target = self
            slider.action = #selector(fxParamChanged(_:))
            slider.isContinuous = true
            slider.tag = index
            StudioTheme.styleSlider(slider)
            fxParamLabels[index].font = NSFont.systemFont(ofSize: 10)
            fxParamLabels[index].textColor = StudioTheme.textSecondary
            fxParamValueLabels[index].font = NSFont.systemFont(ofSize: 10)
            fxParamValueLabels[index].textColor = StudioTheme.textPrimary
            let row = NSStackView(views: [
                fxParamLabels[index], slider, fxParamValueLabels[index]])
            row.orientation = .horizontal
            row.spacing = StudioTheme.spacingS
            fxParamLabels[index].widthAnchor
                .constraint(equalToConstant: 86).isActive = true
            fxParamValueLabels[index].widthAnchor
                .constraint(equalToConstant: 52).isActive = true
            fxParamRows.append(row)
        }
        fxStatusLabel.font = NSFont.systemFont(ofSize: 10)
        fxStatusLabel.textColor = StudioTheme.textSecondary
        fxStatusLabel.lineBreakMode = .byWordWrapping
        fxStatusLabel.maximumNumberOfLines = 3
        loudnessPopup.addItems(withTitles:
            TwoDAudioLoudnessTarget.allCases.map(\.displayName))
        loudnessPopup.target = self
        loudnessPopup.action = #selector(loudnessTargetChanged)
        loudnessPopup.toolTip = "LUFS mastering target for movie/WAV export (true-peak ceiling included)"
        StudioTheme.styleCheckbox(duckCheckbox)
        duckCheckbox.target = self
        duckCheckbox.action = #selector(duckChanged)
        duckCheckbox.toolTip = "Dip this track automatically under dialogue (music/ambience beds)"
        duckAmountSlider.target = self
        duckAmountSlider.action = #selector(duckChanged)
        duckAmountSlider.isContinuous = true
        StudioTheme.styleSlider(duckAmountSlider)
        duckAmountSlider.toolTip = "How far the track dips under dialogue"
        for slider in [clipRateSlider, clipPitchSlider] {
            slider.target = self
            slider.action = #selector(clipRatePitchChanged(_:))
            slider.isContinuous = true
            StudioTheme.styleSlider(slider)
        }
        clipRateSlider.toolTip = "Time-stretch: clip speed without pitch change"
        clipPitchSlider.toolTip = "Pitch shift in semitones without changing duration"
        StudioTheme.styleCheckbox(spectrogramCheckbox)
        spectrogramCheckbox.target = self
        spectrogramCheckbox.action = #selector(spectrogramToggled)
        spectrogramCheckbox.toolTip = "Show the selected clip as a spectrogram instead of a waveform"
        takePopup.toolTip = "Recorded takes for the selected clip"
        StudioTheme.styleCheckbox(loopRecordCheckbox)
        loopRecordCheckbox.target = self
        loopRecordCheckbox.action = #selector(loopRecordToggled)
        loopRecordCheckbox.toolTip = "Loop-record takes inside the punch region; comp the best parts"
        var fxViews: [NSView] = [
            labeledControl("Chain", fxTargetPopup),
            labeledControl("Preset", fxPresetPopup),
            makeToolbarRow([
                makeButton("Apply Preset", symbol: "wand.and.stars",
                           #selector(applyFxPresetAction), iconOnly: false),
                makeButton("Clear Chain", symbol: "xmark.circle",
                           #selector(clearFxChainAction), iconOnly: false),
            ]),
            labeledControl("Add Effect", fxAddPopup),
            makeToolbarRow([
                makeButton("Add", symbol: "plus",
                           #selector(addFxAction), iconOnly: false),
                makeButton("Remove", symbol: "minus",
                           #selector(removeFxAction), iconOnly: false),
                makeButton("Up", symbol: "chevron.up",
                           #selector(moveFxUpAction)),
                makeButton("Down", symbol: "chevron.down",
                           #selector(moveFxDownAction)),
            ]),
            labeledControl("In Chain", fxChainPopup),
            fxBypassCheckbox,
        ]
        fxViews.append(contentsOf: fxParamRows)
        fxViews.append(contentsOf: [
            makeButton("Capture Noise Print at Playhead",
                       symbol: "waveform.badge.magnifyingglass",
                       #selector(captureNoisePrintAction), iconOnly: false),
            fxStatusLabel,
            labeledControl("Mastering", loudnessPopup),
            duckCheckbox,
            sliderRow("Duck Amt", duckAmountSlider, duckAmountLabel),
            sliderRow("Clip Speed", clipRateSlider, clipRateLabel),
            sliderRow("Clip Pitch", clipPitchSlider, clipPitchLabel),
            makeToolbarRow([
                makeButton("Volume Key", symbol: "diamond",
                           #selector(addAutomationKeyAction), iconOnly: false),
                makeButton("Pan Key", symbol: "diamond.fill",
                           #selector(addPanAutomationKeyAction), iconOnly: false),
            ]),
            StudioTheme.caption("Automation keys land at the playhead on the Clip/Track chain target; curves draw over the audio strip (amber volume, cyan pan)"),
            spectrogramCheckbox,
            labeledControl("Takes", takePopup),
            makeToolbarRow([
                makeButton("Use Take", symbol: "checkmark.circle",
                           #selector(useTakeAction), iconOnly: false),
                makeButton("Comp From Playhead", symbol: "scissors",
                           #selector(compFromPlayheadAction), iconOnly: false),
            ]),
            makeToolbarRow([
                makeButton("Punch In", symbol: "arrow.right.to.line",
                           #selector(setPunchInAction), iconOnly: false),
                makeButton("Punch Out", symbol: "arrow.left.to.line",
                           #selector(setPunchOutAction), iconOnly: false),
            ]),
            loopRecordCheckbox,
            StudioTheme.caption("AU plugins are not hosted yet (offline-render parity); the built-in rack covers EQ/dynamics/reverb/delay/denoise/mastering"),
        ])
        let audioFxStack = NSStackView(views: fxViews)
        audioFxStack.orientation = .vertical
        audioFxStack.alignment = .leading
        audioFxStack.spacing = StudioTheme.spacingS
        sidebar.addArrangedSubview(
            StudioTheme.sectionCard(title: "Audio Effects", content: audioFxStack))

        let sidebarScroll = NSScrollView()
        sidebarScroll.hasVerticalScroller = true
        sidebarScroll.autohidesScrollers = true
        sidebarScroll.drawsBackground = false
        sidebarScroll.borderType = .noBorder
        sidebarScroll.translatesAutoresizingMaskIntoConstraints = false
        sidebarScroll.documentView = sidebar
        NSLayoutConstraint.activate([
            sidebar.leadingAnchor.constraint(equalTo: sidebarScroll.contentView.leadingAnchor),
            sidebar.topAnchor.constraint(equalTo: sidebarScroll.contentView.topAnchor),
            sidebar.widthAnchor.constraint(equalTo: sidebarScroll.contentView.widthAnchor),
            sidebarScroll.widthAnchor.constraint(greaterThanOrEqualToConstant: sidebarMinWidth),
            sidebarScroll.widthAnchor.constraint(lessThanOrEqualToConstant: sidebarMaxWidth),
        ])

        canvasView.translatesAutoresizingMaskIntoConstraints = false
        canvasView.widthAnchor.constraint(greaterThanOrEqualToConstant: canvasMinWidth).isActive = true
        canvasView.heightAnchor.constraint(greaterThanOrEqualToConstant: topAreaMinHeight).isActive = true
        canvasView.setContentHuggingPriority(.defaultLow, for: .horizontal)
        canvasView.onionSkinEnabled = true
        canvasView.onStrokeFinished = { [weak self] stroke in
            guard let self, let layerID = self.editableLayerForDrawing() else { return }
            let previous = self.document
            guard self.document.appendStroke(stroke, toLayer: layerID, atFrame: self.currentFrame) else {
                self.showError("Could Not Draw", "The selected layer or frame is not editable.")
                return
            }
            self.autoKeySelectedSwitchChild()
            self.recordUndo(previous)
            self.markChanged()
        }
        canvasView.onFill = { [weak self] point in
            self?.bucketFill(at: point)
        }
        canvasView.onSculptBegan = { [weak self] in
            guard let self, self.editableLayerForDrawing() != nil else { return }
            self.sculptUndoSnapshot = self.document
        }
        canvasView.onSculpt = { [weak self] center, delta, mode in
            guard let self, let layerID = self.selectedLayerID else { return }
            // Live drag without undo spam; one undo entry on mouse-up.
            _ = self.document.sculpt(
                onLayer: layerID, atFrame: self.currentFrame,
                center: center, delta: delta,
                radius: Float(self.sizeSlider.doubleValue),
                strength: Float(self.densitySlider.doubleValue) / 100,
                mode: mode)
            self.canvasView.document = self.document
        }
        canvasView.onSculptEnded = { [weak self] in
            guard let self, let snapshot = self.sculptUndoSnapshot else { return }
            self.sculptUndoSnapshot = nil
            if snapshot != self.document {
                self.autoKeySelectedSwitchChild()
                self.recordUndo(snapshot)
                self.markChanged()
            }
        }
        canvasView.onSmudge = { [weak self] path in
            self?.smudge(path: path)
        }
        canvasView.onEyedropper = { [weak self] point in
            guard let self, let layerID = self.selectedLayerID else { return }
            let color = self.document.colorAt(
                point, onLayer: layerID, atFrame: self.currentFrame)
            self.colorWell.color = NSColor(
                srgbRed: CGFloat(color.x), green: CGFloat(color.y),
                blue: CGFloat(color.z), alpha: 1)
            self.brushSettingsChanged()
        }
        canvasView.onEraseStroke = { [weak self] stroke in
            guard let self, let layerID = self.editableLayerForDrawing() else { return }
            let previous = self.document
            guard let removed = self.document.eraseItems(
                intersecting: stroke, onLayer: layerID,
                atFrame: self.currentFrame), removed > 0 else { return }
            self.autoKeySelectedSwitchChild()
            self.recordUndo(previous)
            self.markChanged()
        }
        canvasView.onToolKey = { [weak self] tool in self?.selectTool(tool) }
        canvasView.onSizeKey = { [weak self] factor in
            guard let self else { return }
            self.sizeSlider.doubleValue = min(
                max(self.sizeSlider.doubleValue * factor, 1), 240)
            self.brushSlidersChanged()
        }
        selectTool(.greasePencil)

        let sheetHint = StudioTheme.caption("Sheet: double-click = new cel · drag bar = hold · right-click = options (switch row: show child)")
        let previousButton = makeButton("Previous Frame", symbol: "chevron.left", #selector(previousFrame))
        let nextButton = makeButton("Next Frame", symbol: "chevron.right", #selector(nextFrame))
        let stopButton = makeButton("Stop", symbol: "stop.fill", #selector(stopPlaybackAction))
        let transport = makeToolbarRow([
            previousButton,
            playButton,
            stopButton,
            nextButton,
            labeledControl("Frame", frameField),
            makeSeparator(),
            onionCheckbox,
            timingChartCheckbox,
            guidesCheckbox,
            labeledControl("Brush", brushWidthField),
            colorWell,
            makeSeparator(),
            labeledControl("FPS", fpsField),
            labeledControl("Start", startFrameField),
            labeledControl("End", endFrameField),
            makeButton("Apply Timing", symbol: "checkmark.circle", #selector(applyTiming)),
            sheetHint,
        ])
        let transportBar = StudioTheme.card(wrapping: transport, padding: StudioTheme.spacingM)

        exposureSheet.translatesAutoresizingMaskIntoConstraints = false
        exposureSheet.onSelect = { [weak self] frame, layerID in
            guard let self else { return }
            if let layerID {
                self.selectedLayerID = layerID
            }
            self.updateViews()
            self.seek(to: frame, scrubAudio: true)
        }
        exposureSheet.onAddCel = { [weak self] layerID, frame in
            self?.addNewCel(forLayer: layerID, atFrame: frame)
        }
        exposureSheet.onDuplicateCel = { [weak self] layerID, frame in
            self?.duplicateExposedCel(forLayer: layerID, toFrame: frame)
        }
        exposureSheet.onDeleteCel = { [weak self] layerID, frame in
            self?.removeCel(forLayer: layerID, atFrame: frame)
        }
        exposureSheet.onAdjustHold = { [weak self] layerID, celFrame, delta in
            self?.adjustHold(forLayer: layerID, celFrame: celFrame, by: delta)
        }
        exposureSheet.onSetSwitchChild = { [weak self] layerID, frame, childID in
            self?.setSwitchChild(switchLayerID: layerID, atFrame: frame, childLayerID: childID)
        }
        exposureSheet.onRemoveSwitchKey = { [weak self] layerID, frame in
            self?.removeSwitchKey(switchLayerID: layerID, atFrame: frame)
        }
        exposureSheet.onSetCelRole = { [weak self] layerID, celFrame, role in
            self?.setCelRole(role, forLayer: layerID, atFrame: celFrame)
        }
        let exposureContainer = NSView()
        exposureContainer.translatesAutoresizingMaskIntoConstraints = false
        exposureContainer.wantsLayer = true
        exposureContainer.layer?.backgroundColor = StudioTheme.panel.cgColor
        exposureContainer.layer?.borderColor = StudioTheme.hairline.cgColor
        exposureContainer.layer?.borderWidth = 1
        exposureContainer.layer?.cornerRadius = StudioTheme.cornerRadius
        exposureContainer.layer?.masksToBounds = true
        exposureContainer.addSubview(exposureSheet)
        NSLayoutConstraint.activate([
            exposureSheet.leadingAnchor.constraint(equalTo: exposureContainer.leadingAnchor),
            exposureSheet.trailingAnchor.constraint(equalTo: exposureContainer.trailingAnchor),
            exposureSheet.topAnchor.constraint(equalTo: exposureContainer.topAnchor),
            exposureSheet.bottomAnchor.constraint(equalTo: exposureContainer.bottomAnchor),
        ])
        // Audio strip panel (0.23.0) under the exposure sheet.
        audioStrip.translatesAutoresizingMaskIntoConstraints = false
        audioStrip.toolTip = "Audio timeline: drag clips to move (vertical = track), edge-drag to trim, click empty space to seek + scrub-hear. Keys: M marker, K split, Delete clip, Shift+arrows cues, R record."
        audioStrip.onSelectTrack = { [weak self] trackID in
            guard let self else { return }
            selectedAudioTrackID = trackID
            updateAudioControls()
        }
        audioStrip.onSelectClip = { [weak self] clipID in
            guard let self else { return }
            selectedAudioClipID = clipID
            if let clipID,
               let found = document.audioTimeline.clip(id: clipID) {
                selectedAudioTrackID = found.track.id
            }
            updateAudioControls()
        }
        audioStrip.onSeek = { [weak self] frame in
            self?.seek(to: frame, scrubAudio: true)
        }
        audioStrip.onEditBegan = { [weak self] in
            guard let self else { return }
            if audioEditSnapshot == nil { audioEditSnapshot = document }
        }
        audioStrip.onEditEnded = { [weak self] in
            self?.finishAudioSliderEdit()
        }
        audioStrip.onMoveClip = { [weak self] clipID, frame, trackID in
            guard let self, let snapshot = audioEditSnapshot else { return }
            var edited = snapshot
            if edited.audioTimeline.moveClip(
                id: clipID, toStartFrame: frame, toTrack: trackID) {
                edited.syncLegacyAudioPath()
                document = edited
                selectedAudioTrackID = trackID
                isDirty = true
                audioStrip.document = document
                audioStrip.selectedTrackID = trackID
                audioStrip.selectedClipID = clipID
            }
        }
        audioStrip.onTrimClip = { [weak self] clipID, edge, delta in
            guard let self, let snapshot = audioEditSnapshot else { return }
            var edited = snapshot
            if edited.audioTimeline.trimClip(
                id: clipID, edge: edge, byFrames: delta) {
                edited.syncLegacyAudioPath()
                document = edited
                isDirty = true
                audioStrip.document = document
                audioStrip.selectedClipID = clipID
            }
        }
        audioStrip.onToggleMute = { [weak self] trackID in
            self?.applyAudioEdit { doc in
                guard let index = doc.audioTimeline.tracks.firstIndex(
                    where: { $0.id == trackID }) else { return false }
                doc.audioTimeline.tracks[index].isMuted.toggle()
                return true
            }
        }
        audioStrip.onToggleSolo = { [weak self] trackID in
            self?.applyAudioEdit { doc in
                guard let index = doc.audioTimeline.tracks.firstIndex(
                    where: { $0.id == trackID }) else { return false }
                doc.audioTimeline.tracks[index].isSolo.toggle()
                return true
            }
        }
        audioStrip.onTrackVolume = { [weak self] trackID, volume in
            guard let self else { return }
            if let index = document.audioTimeline.tracks.firstIndex(
                where: { $0.id == trackID }) {
                document.audioTimeline.tracks[index].volume = volume
                isDirty = true
                audioStrip.document = document
                updateAudioLabels()
            }
        }
        audioStrip.onAddMarkerKey = { [weak self] in
            self?.addAudioMarkerAction()
        }
        audioStrip.onSplitKey = { [weak self] in
            self?.splitAudioClipAction()
        }
        audioStrip.onDeleteClipKey = { [weak self] in
            self?.deleteAudioClipAction()
        }
        audioStrip.onPreviousCueKey = { [weak self] in
            self?.previousCueAction()
        }
        audioStrip.onNextCueKey = { [weak self] in
            self?.nextCueAction()
        }
        audioStrip.onRecordKey = { [weak self] in
            self?.toggleRecordingAction()
        }
        audioStatusLabel.font = NSFont.systemFont(ofSize: 11)
        audioStatusLabel.textColor = StudioTheme.textSecondary
        audioStatusLabel.lineBreakMode = .byTruncatingTail
        audioLevelMeter.translatesAutoresizingMaskIntoConstraints = false
        audioLevelMeter.widthAnchor.constraint(equalToConstant: 90).isActive = true
        audioLevelMeter.heightAnchor.constraint(equalToConstant: 10).isActive = true
        audioLevelMeter.toolTip = "Microphone level while recording"
        let audioHeader = makeToolbarRow([
            makeButton("Hide Audio Panel", symbol: "chevron.down",
                       #selector(toggleAudioPanelAction)),
            makeButton("Add Clip to Selected Track at Playhead",
                       symbol: "plus.rectangle.on.rectangle",
                       #selector(addAudioClipAction)),
            makeButton("Record Voiceover onto Dialogue (R)",
                       symbol: "record.circle",
                       #selector(toggleRecordingAction)),
            makeButton("Add Marker at Playhead (M)", symbol: "flag",
                       #selector(addAudioMarkerAction)),
            makeButton("Previous Cue (Shift+←)", symbol: "backward.end",
                       #selector(previousCueAction)),
            makeButton("Next Cue (Shift+→)", symbol: "forward.end",
                       #selector(nextCueAction)),
            makeButton("Split Selected Clip at Playhead (K)",
                       symbol: "scissors", #selector(splitAudioClipAction)),
            audioLevelMeter,
            audioStatusLabel,
        ])
        let audioContainer = NSView()
        audioPanelContainer = audioContainer
        audioContainer.translatesAutoresizingMaskIntoConstraints = false
        audioContainer.wantsLayer = true
        audioContainer.layer?.backgroundColor = StudioTheme.panel.cgColor
        audioContainer.layer?.borderColor = StudioTheme.hairline.cgColor
        audioContainer.layer?.borderWidth = 1
        audioContainer.layer?.cornerRadius = StudioTheme.cornerRadius
        audioContainer.layer?.masksToBounds = true
        let audioStackView = NSStackView(views: [audioHeader, audioStrip])
        audioStackView.orientation = .vertical
        audioStackView.alignment = .leading
        audioStackView.spacing = StudioTheme.spacingXS
        audioStackView.translatesAutoresizingMaskIntoConstraints = false
        audioContainer.addSubview(audioStackView)
        NSLayoutConstraint.activate([
            audioStackView.leadingAnchor.constraint(
                equalTo: audioContainer.leadingAnchor, constant: 8),
            audioStackView.trailingAnchor.constraint(
                equalTo: audioContainer.trailingAnchor, constant: -8),
            audioStackView.topAnchor.constraint(
                equalTo: audioContainer.topAnchor, constant: 6),
            audioStackView.bottomAnchor.constraint(
                equalTo: audioContainer.bottomAnchor, constant: -6),
            audioHeader.widthAnchor.constraint(
                equalTo: audioStackView.widthAnchor),
            audioStrip.widthAnchor.constraint(
                equalTo: audioStackView.widthAnchor),
        ])
        audioStrip.setContentHuggingPriority(.defaultLow, for: .vertical)
        audioContainer.heightAnchor.constraint(
            greaterThanOrEqualToConstant: 128).isActive = true

        let bottomPanel = NSStackView()
        bottomPanel.orientation = .vertical
        bottomPanel.alignment = .leading
        bottomPanel.spacing = StudioTheme.spacingM
        bottomPanel.detachesHiddenViews = true
        bottomPanel.translatesAutoresizingMaskIntoConstraints = false
        bottomPanel.addArrangedSubview(transportBar)
        bottomPanel.addArrangedSubview(exposureContainer)
        bottomPanel.addArrangedSubview(audioContainer)
        transportBar.widthAnchor.constraint(equalTo: bottomPanel.widthAnchor).isActive = true
        exposureContainer.widthAnchor.constraint(equalTo: bottomPanel.widthAnchor).isActive = true
        audioContainer.widthAnchor.constraint(equalTo: bottomPanel.widthAnchor).isActive = true
        transportBar.setContentHuggingPriority(.required, for: .vertical)
        exposureContainer.setContentHuggingPriority(.defaultLow, for: .vertical)
        exposureContainer.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        exposureContainer.heightAnchor.constraint(greaterThanOrEqualToConstant: 90).isActive = true

        let sidebarDivider = PanelDividerView(vertical: true)
        let timelineDivider = PanelDividerView(vertical: false)
        let sidebarWidth = sidebarScroll.widthAnchor.constraint(equalToConstant: 280)
        let timelineHeight = bottomPanel.heightAnchor.constraint(equalToConstant: 340)
        timelineHeight.priority = .defaultHigh
        timelineHeightConstraint = timelineHeight
        let minTimelineTopChrome = toolbarBarHeight + panelMargin + StudioTheme.spacingM
            + topAreaMinHeight + timelineDividerHeight + panelMargin
        var sidebarDragStart: CGFloat = sidebarWidth.constant
        var timelineDragStart: CGFloat = timelineHeight.constant
        sidebarDivider.onBegin = { sidebarDragStart = sidebarScroll.frame.width }
        sidebarDivider.onDrag = { [weak content] delta in
            guard let content else { return }
            let available = content.bounds.width - panelMargin * 2 - sidebarDividerWidth - canvasMinWidth
            let maxWidth = min(sidebarMaxWidth, max(sidebarMinWidth, available))
            sidebarWidth.constant = min(max(sidebarDragStart + delta, sidebarMinWidth), maxWidth)
        }
        timelineDivider.onBegin = { timelineDragStart = bottomPanel.frame.height }
        timelineDivider.onDrag = { [weak content] delta in
            guard let content else { return }
            let maxHeight = max(timelineMinHeight, content.bounds.height - minTimelineTopChrome)
            timelineHeight.constant = min(max(timelineDragStart + delta, timelineMinHeight), maxHeight)
        }
        content.addSubview(toolbarBar)
        content.addSubview(sidebarScroll)
        content.addSubview(sidebarDivider)
        content.addSubview(canvasView)
        content.addSubview(timelineDivider)
        content.addSubview(bottomPanel)
        NSLayoutConstraint.activate([
            toolbarBar.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: panelMargin),
            toolbarBar.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -panelMargin),
            toolbarBar.topAnchor.constraint(equalTo: content.topAnchor, constant: panelMargin),
            sidebarScroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: panelMargin),
            sidebarScroll.topAnchor.constraint(equalTo: toolbarBar.bottomAnchor, constant: StudioTheme.spacingM),
            sidebarScroll.bottomAnchor.constraint(equalTo: timelineDivider.topAnchor),
            sidebarScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: topAreaMinHeight),
            sidebarWidth,
            sidebarDivider.leadingAnchor.constraint(equalTo: sidebarScroll.trailingAnchor),
            sidebarDivider.widthAnchor.constraint(equalToConstant: sidebarDividerWidth),
            sidebarDivider.topAnchor.constraint(equalTo: sidebarScroll.topAnchor),
            sidebarDivider.bottomAnchor.constraint(equalTo: sidebarScroll.bottomAnchor),
            canvasView.leadingAnchor.constraint(equalTo: sidebarDivider.trailingAnchor),
            canvasView.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -panelMargin),
            canvasView.topAnchor.constraint(equalTo: sidebarScroll.topAnchor),
            canvasView.bottomAnchor.constraint(equalTo: sidebarScroll.bottomAnchor),
            timelineDivider.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: panelMargin),
            timelineDivider.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -panelMargin),
            timelineDivider.heightAnchor.constraint(equalToConstant: timelineDividerHeight),
            timelineDivider.bottomAnchor.constraint(equalTo: bottomPanel.topAnchor),
            bottomPanel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: panelMargin),
            bottomPanel.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -panelMargin),
            bottomPanel.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -panelMargin),
            timelineHeight,
        ])
        window.contentView?.layoutSubtreeIfNeeded()
        if !isAudioPanelVisible {
            setAudioPanelVisible(false, persist: false)
        }
        updateAudioPanelToggleAppearance()
        updateTitle()
    }

    /// Bucket: flood-fill inside ink outlines on the rendered cel
    /// (gap-closing), falling back to recolor/background behavior when
    /// the cel has no enclosed region at the click.
    private func bucketFill(at point: TwoDPoint) {
        guard let layerID = editableLayerForDrawing() else { return }
        let color = canvasView.brushColor
        // Full stage resolution (0.14.0), tile-parallel flood.
        let scale: Float = 1
        if let buffer = TwoDLookMedia.renderCelBuffer(
            document: document, layerID: layerID, frame: currentFrame,
            scale: scale,
            documentDirectory: documentURL?.deletingLastPathComponent()) {
            let seedX = Int(point.x * scale), seedY = Int(point.y * scale)
            if let region = TwoDFloodFill.region(
                in: buffer, seedX: seedX, seedY: seedY,
                tolerance: 40, gapClose: 4,
                threads: TwoDPerformanceStore.settings.resolvedThreads()),
               let maskFill = TwoDMaskFill.fromMask(
                region, width: buffer.width, height: buffer.height,
                originX: 0, originY: 0, scale: 1 / scale, color: color),
               maskFill.pixelCount < buffer.width * buffer.height * 9 / 10 {
                let previous = document
                guard document.addMaskFill(
                    maskFill, onLayer: layerID, atFrame: currentFrame, seed: point) else { return }
                autoKeySelectedSwitchChild()
                recordUndo(previous)
                markChanged()
                return
            }
        }
        // Fallback: recolor an existing fill / paint the background.
        let previous = document
        guard document.bucketFill(
            at: point, color: color,
            onLayer: layerID, atFrame: currentFrame) != nil else { return }
        autoKeySelectedSwitchChild()
        recordUndo(previous)
        markChanged()
    }

    /// Smudge: render the cel, smear it along the drag path, store the
    /// cropped result as a patch over the original paint.
    private func smudge(path: [TwoDPoint]) {
        guard let layerID = editableLayerForDrawing(), path.count >= 2 else { return }
        guard let patch = TwoDLookMedia.smudgePatch(
            document: document, layerID: layerID, frame: currentFrame, path: path,
            radius: Float(sizeSlider.doubleValue),
            strength: Float(densitySlider.doubleValue) / 100,
            documentDirectory: documentURL?.deletingLastPathComponent())
        else { return }
        let previous = document
        guard document.addPatch(patch, onLayer: layerID, atFrame: currentFrame)
        else { return }
        autoKeySelectedSwitchChild()
        recordUndo(previous)
        markChanged()
    }

    @objc private func onionSkinChanged() {
        canvasView.onionSkinEnabled = onionCheckbox.state == .on
    }

    @objc private func timingChartChanged() {
        exposureSheet.showTimingChart = timingChartCheckbox.state == .on
    }

    @objc private func stagingGuidesChanged() {
        canvasView.stagingGuides = guidesCheckbox.state == .on ? .all : []
    }

    /// Sets or clears a dope-sheet pose mark (Key X / Breakdown B /
    /// Inbetween () on the cel at `frame`, with undo.
    private func setCelRole(_ role: TwoDCelRole?, forLayer layerID: UUID, atFrame frame: Int) {
        guard document.layers.contains(where: {
            $0.id == layerID && $0.cels.contains(where: { $0.frame == frame })
        }) else { return }
        guard document.celRole(forLayer: layerID, atFrame: frame) != role else { return }
        let previous = document
        guard document.setCelRole(role, forLayer: layerID, atFrame: frame) else { return }
        recordUndo(previous)
        markChanged()
    }

    @objc private func brushSettingsChanged() {
        let color = vec4(from: colorWell.color)
        if colorWheel.rgba != color {
            colorWheel.setColor(color)
        }
        canvasView.brushColor = color
        guard let width = Float(brushWidthField.stringValue), width.isFinite, width > 0 else {
            showError("Invalid Brush Size", "Enter a positive finite brush size.")
            brushWidthField.stringValue = String(Int(sizeSlider.doubleValue))
            return
        }
        sizeSlider.doubleValue = Double(min(max(width, 1), 240))
        brushSlidersChanged()
    }

    /// Brush picker swatches: one preview tile per brush kind, with its
    /// name. Clicking a tile selects that brush and its saved settings.
    private func makeBrushSwatchGrid() -> NSGridView {
        let kinds = TwoDBrushKind.allCases
        var rows: [[NSView]] = []
        for start in stride(from: 0, to: kinds.count, by: 2) {
            var row: [NSView] = []
            for kind in kinds[start..<min(start + 2, kinds.count)] {
                let button = ThemedButton(
                    title: kind.displayName, target: self,
                    action: #selector(brushSwatchPressed(_:)))
                button.setButtonType(.toggle)
                button.image = makeBrushPreviewImage(kind: kind)
                button.imagePosition = .imageAbove
                button.imageScaling = .scaleNone
                button.font = NSFont.systemFont(ofSize: 10, weight: .medium)
                button.tag = kinds.firstIndex(of: kind) ?? 0
                button.toolTip = kind.displayName
                button.hoverText = kind.displayName
                button.widthAnchor.constraint(equalToConstant: 112).isActive = true
                button.heightAnchor.constraint(equalToConstant: 54).isActive = true
                // Not style(): it adds the 28 pt control height, which cuts
                // off the name.
                StudioTheme.paint(button, as: .tool)
                brushSwatchButtons[kind] = button
                row.append(button)
            }
            if row.count == 1 { row.append(NSView()) }
            rows.append(row)
        }
        let grid = NSGridView(views: rows)
        grid.rowSpacing = StudioTheme.spacingXS
        grid.columnSpacing = StudioTheme.spacingXS
        return grid
    }

    /// Draws a small sample stroke with the brush's own defaults so the
    /// picker shows its real taper, grain, bleed, dots or eraser effect.
    private func makeBrushPreviewImage(kind: TwoDBrushKind) -> NSImage {
        let size = NSSize(width: 104, height: 24)
        return NSImage(size: size, flipped: true) { rect in
            NSColor(calibratedWhite: 0.95, alpha: 1).setFill()
            rect.fill()
            let height = Float(size.height)
            let points = [
                TwoDPoint(8, height * 0.62), TwoDPoint(30, height * 0.36),
                TwoDPoint(58, height * 0.68), TwoDPoint(96, height * 0.45),
            ]
            var settings = kind.defaultSettings
            settings.size = min(max(settings.size * 0.45, 3), 13)
            settings.seed = 17
            settings.density = max(settings.density, 0.85)
            settings.opacity = 1
            let stroke = TwoDStroke(
                points: points, color: Vec4(0.07, 0.07, 0.1, 1), brush: settings)
            if kind.isEraser {
                NSColor(calibratedWhite: 0.45, alpha: 1).setFill()
                NSRect(x: 6, y: size.height * 0.28,
                       width: size.width - 12, height: size.height * 0.44).fill()
            }
            let ink = kind.isEraser
                ? NSColor(calibratedWhite: 0.95, alpha: 1)
                : NSColor(srgbRed: 0.07, green: 0.07, blue: 0.1, alpha: 1)
            for dab in stroke.brushDabs() {
                let radius = max(CGFloat(dab.radius), 0.4)
                let rings: [(CGFloat, CGFloat)] = dab.hardness > 0.85
                    ? [(1, 1)]
                    : [(1, (1 - CGFloat(dab.hardness)) * 0.45),
                       (0.7, 0.75), (0.42, 1)]
                for (ringScale, ringAlpha) in rings {
                    let r = radius * ringScale
                    let alpha = min(CGFloat(dab.alpha) * 2.2, 1) * ringAlpha
                    ink.withAlphaComponent(alpha).setFill()
                    NSBezierPath(ovalIn: NSRect(
                        x: CGFloat(dab.center.x) - r, y: CGFloat(dab.center.y) - r,
                        width: r * 2, height: r * 2)).fill()
                }
            }
            return true
        }
    }

    @objc private func brushSwatchPressed(_ sender: NSButton) {
        let kinds = TwoDBrushKind.allCases
        guard kinds.indices.contains(sender.tag) else { return }
        selectTool(TwoDDrawingTool.tool(for: kinds[sender.tag]))
    }

    private func syncPaperControls() {
        let paper = document.paper
        paperCheckbox.state = paper.isEnabled ? .on : .off
        let percent = paper.isEnabled ? paper.amount * 100 : 35
        paperSlider.doubleValue = Double(percent)
        paperValueLabel.stringValue = "\(Int(percent.rounded()))%"
    }

    @objc private func paperSettingsChanged() {
        paperValueLabel.stringValue = "\(Int(paperSlider.doubleValue.rounded()))%"
        let previous = document
        let amount = paperCheckbox.state == .on
            ? Float(paperSlider.doubleValue) / 100 : 0
        if document.paper.amount != amount {
            if document.paper.seed == 0 { document.paper.seed = 41 }
            if document.paper.scale <= 0 { document.paper.scale = 1 }
            document.paper.amount = amount
        }
        if previous != document {
            recordUndo(previous)
            markChanged()
        }
    }

    private func makeToolButton(_ tool: TwoDDrawingTool, _ title: String) -> NSButton {
        let button = ThemedButton(title: title, target: self, action: #selector(toolButtonPressed(_:)))
        button.setButtonType(.toggle)
        let symbol: String
        switch tool {
        case .ink, .gPen: symbol = "paintbrush.pointed"
        case .brushPen: symbol = "paintbrush"
        case .softPencil, .mediumPencil, .roughPencil, .greasePencil: symbol = "pencil"
        case .flatMarker: symbol = "highlighter"
        case .paint: symbol = "paintbrush.fill"
        case .airbrush: symbol = "wind"
        case .screentoneDots, .screentoneLines: symbol = "circle.grid.3x3.fill"
        case .eraser, .softEraser, .hardEraser: symbol = "eraser"
        case .fill: symbol = "drop.fill"
        case .eyedropper: symbol = "eyedropper"
        case .sculpt: symbol = "hand.draw"
        case .smudge: symbol = "hand.point.up.left"
        }
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        button.imagePosition = .imageLeading
        button.tag = tool.rawValue
        button.toolTip = tool.displayName
        button.hoverText = tool.displayName
        StudioTheme.style(button, as: .tool)
        button.widthAnchor.constraint(equalToConstant: 118).isActive = true
        toolButtons[tool] = button
        return button
    }

    private func sliderRow(_ title: String, _ slider: NSSlider, _ value: NSTextField) -> NSStackView {
        slider.widthAnchor.constraint(equalToConstant: 104).isActive = true
        value.font = StudioTheme.monoFont
        value.textColor = StudioTheme.textPrimary
        value.alignment = .right
        value.widthAnchor.constraint(equalToConstant: 40).isActive = true
        let label = fieldLabel(title)
        label.widthAnchor.constraint(equalToConstant: 62).isActive = true
        return makeToolbarRow([label, slider, value])
    }

    private func makePaletteCard() -> NSStackView {
        StudioTheme.stylePopup(palettePopup)
        palettePopup.target = self
        palettePopup.action = #selector(paletteTemplateChanged)
        palettePopup.toolTip = "Choose a built-in template or edit the project palette"
        palettePopup.widthAnchor.constraint(equalToConstant: 176).isActive = true
        let editButton = makeButton(
            "Edit…", symbol: "pencil", #selector(editPaletteAction), iconOnly: false)
        let controls = NSStackView(views: [palettePopup, editButton])
        controls.orientation = .horizontal
        controls.alignment = .centerY
        controls.spacing = StudioTheme.spacingS
        let content = NSStackView(views: [controls, makePaletteGrid()])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = StudioTheme.spacingS
        paletteContainer = content
        return content
    }

    private func makePaletteGrid() -> NSGridView {
        paletteButtons.removeAll()
        let colors = document.palette.colors
        var rows: [[NSView]] = []
        for chunkStart in stride(from: 0, to: colors.count, by: 6) {
            var row: [NSView] = []
            for index in chunkStart..<min(chunkStart + 6, colors.count) {
                let swatch = colors[index]
                let button = ThemedButton(title: "", target: self, action: #selector(paletteSwatchPressed(_:)))
                button.isBordered = false
                button.tag = index
                button.toolTip = "\(swatch.name) · \(swatch.hex)"
                button.hoverText = swatch.name
                button.setAccessibilityLabel("\(swatch.name), \(swatch.hex)")
                button.wantsLayer = true
                let c = swatch.vec4
                button.layer?.backgroundColor = NSColor(
                    srgbRed: CGFloat(c.x), green: CGFloat(c.y),
                    blue: CGFloat(c.z), alpha: 1).cgColor
                button.layer?.cornerRadius = 6
                button.layer?.borderColor = StudioTheme.hairline.cgColor
                button.layer?.borderWidth = 1
                button.widthAnchor.constraint(equalToConstant: 36).isActive = true
                button.heightAnchor.constraint(equalToConstant: 24).isActive = true
                paletteButtons.append(button)
                row.append(button)
            }
            while row.count < 6 { row.append(NSView()) }
            rows.append(row)
        }
        let grid = NSGridView(views: rows)
        grid.rowSpacing = StudioTheme.spacingXS
        grid.columnSpacing = StudioTheme.spacingXS
        return grid
    }

    private func refreshPaletteControls() {
        let templates = TwoDPalette.templates
        palettePopup.removeAllItems()
        palettePopup.addItems(withTitles: templates.map(\.name))
        let templateIndex = templates.firstIndex(of: document.palette)
        if let templateIndex {
            palettePopup.selectItem(at: templateIndex)
        } else {
            palettePopup.addItem(withTitle: "Project: \(document.palette.name)")
            palettePopup.selectItem(at: templates.count)
        }
        guard let paletteContainer,
              let oldGrid = paletteContainer.arrangedSubviews.last else { return }
        paletteContainer.removeArrangedSubview(oldGrid)
        oldGrid.removeFromSuperview()
        paletteContainer.addArrangedSubview(makePaletteGrid())
    }

    @objc private func paletteTemplateChanged() {
        let index = palettePopup.indexOfSelectedItem
        guard TwoDPalette.templates.indices.contains(index) else { return }
        let palette = TwoDPalette.templates[index]
        guard palette != document.palette else { return }
        let previous = document
        document.palette = palette
        recordUndo(previous)
        markChanged()
    }

    @objc private func editPaletteAction() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(document.palette.colors),
              let json = String(data: data, encoding: .utf8) else { return }
        let alert = NSAlert()
        alert.messageText = "Edit Project Palette"
        alert.informativeText = "Edit the name and swatches as JSON [{name, hex}, …]. Palette changes affect new artwork only; existing art is not recolored."
        let nameField = NSTextField(string: document.palette.name)
        nameField.frame = NSRect(x: 0, y: 218, width: 400, height: 24)
        StudioTheme.styleField(nameField)
        let colorsView = NSTextView(frame: NSRect(x: 0, y: 0, width: 390, height: 210))
        colorsView.font = StudioTheme.monoFont
        colorsView.string = json
        colorsView.isRichText = false
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 210))
        scroll.documentView = colorsView
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 246))
        accessory.addSubview(nameField)
        accessory.addSubview(scroll)
        alert.accessoryView = accessory
        alert.addButton(withTitle: "Apply Palette")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            let colors = try JSONDecoder().decode(
                [TwoDPaletteColor].self, from: Data(colorsView.string.utf8))
            let palette = TwoDPalette(name: nameField.stringValue, colors: colors)
            guard palette.isValid else {
                throw TwoDSceneBuilderError.invalid(
                    "palette needs a name and 1...128 colors with unique names and #RRGGBB/#RRGGBBAA hex values")
            }
            let previous = document
            document.palette = palette
            recordUndo(previous)
            markChanged()
        } catch {
            showError("Invalid Palette", error.localizedDescription)
        }
    }

    @objc private func paletteSwatchPressed(_ sender: NSButton) {
        guard document.palette.colors.indices.contains(sender.tag) else { return }
        for button in paletteButtons {
            let selected = button === sender
            button.layer?.borderColor = (selected ? StudioTheme.accent : StudioTheme.hairline).cgColor
            button.layer?.borderWidth = selected ? 2 : 1
        }
        let c = document.palette.colors[sender.tag].vec4
        colorWell.color = NSColor(
            srgbRed: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1)
        brushSettingsChanged()
    }

    @objc private func toolButtonPressed(_ sender: NSButton) {
        guard let tool = TwoDDrawingTool(rawValue: sender.tag) else { return }
        selectTool(tool)
    }

    private func selectTool(_ tool: TwoDDrawingTool) {
        drawingTool = tool
        canvasView.tool = tool
        for (candidate, button) in toolButtons {
            StudioTheme.setSelected(candidate == tool, on: button)
        }
        if tool == .sculpt || tool == .smudge {
            // Size = sculpt/smudge radius, Density = strength.
            if sizeSlider.doubleValue < 20 { sizeSlider.doubleValue = 80 }
        }
        if let kind = tool.brushKind, let settings = toolSettings[kind] {
            sizeSlider.doubleValue = Double(settings.size)
            densitySlider.doubleValue = Double(settings.density) * 100
            hardnessSlider.doubleValue = Double(settings.hardness) * 100
            opacitySlider.doubleValue = Double(settings.opacity) * 100
            taperSlider.doubleValue = Double(settings.taper) * 100
            textureSlider.doubleValue = Double(settings.texture) * 100
        }
        for (kind, button) in brushSwatchButtons {
            StudioTheme.setSelected(kind == tool.brushKind, on: button)
        }
        brushSlidersChanged()
    }

    @objc private func brushSlidersChanged() {
        sizeValueLabel.stringValue = String(Int(sizeSlider.doubleValue.rounded()))
        densityValueLabel.stringValue = "\(Int(densitySlider.doubleValue.rounded()))%"
        hardnessValueLabel.stringValue = "\(Int(hardnessSlider.doubleValue.rounded()))%"
        stabilizerValueLabel.stringValue = "\(Int(stabilizerSlider.doubleValue.rounded()))%"
        opacityValueLabel.stringValue = "\(Int(opacitySlider.doubleValue.rounded()))%"
        taperValueLabel.stringValue = "\(Int(taperSlider.doubleValue.rounded()))%"
        textureValueLabel.stringValue = "\(Int(textureSlider.doubleValue.rounded()))%"
        brushWidthField.stringValue = String(Int(sizeSlider.doubleValue.rounded()))
        canvasView.stabilizer = Float(stabilizerSlider.doubleValue) / 100
        canvasView.brushColor = vec4(from: colorWell.color)
        if let kind = drawingTool.brushKind {
            var settings = toolSettings[kind] ?? kind.defaultSettings
            settings.size = Float(sizeSlider.doubleValue)
            settings.density = Float(densitySlider.doubleValue) / 100
            settings.hardness = Float(hardnessSlider.doubleValue) / 100
            settings.opacity = Float(opacitySlider.doubleValue) / 100
            settings.taper = Float(taperSlider.doubleValue) / 100
            settings.texture = Float(textureSlider.doubleValue) / 100
            toolSettings[kind] = settings
            canvasView.brushSettings = settings
        } else {
            canvasView.brushSettings.size = Float(sizeSlider.doubleValue)
            canvasView.sculptRadius = Float(sizeSlider.doubleValue)
        }
        canvasView.needsDisplay = true
    }

    private func vec4(from color: NSColor) -> Vec4 {
        guard let color = color.usingColorSpace(.sRGB) else { return Vec4(0, 0, 0, 1) }
        return Vec4(Float(color.redComponent), Float(color.greenComponent), Float(color.blueComponent), Float(color.alphaComponent))
    }

    private static func nsColor(from color: Vec4) -> NSColor {
        NSColor(
            srgbRed: CGFloat(color.x), green: CGFloat(color.y),
            blue: CGFloat(color.z), alpha: CGFloat(color.w))
    }

    private func styleField(_ field: NSTextField) {
        StudioTheme.styleField(field)
    }

    /// Toolbar/transport button: icon-only, `title` is the hover tooltip
    /// and accessibility label. Pass `iconOnly: false` for sidebar buttons
    /// that keep their text label.
    private func makeButton(
        _ title: String, symbol: String?, _ action: Selector, iconOnly: Bool = true
    ) -> NSButton {
        if iconOnly, let symbol {
            let button = ThemedButton(title: "", target: self, action: action)
            StudioTheme.configureIconOnly(button, symbol: symbol, toolTip: title)
            return button
        }
        let button = ThemedButton(title: title, target: self, action: action)
        if let symbol {
            button.image = StudioTheme.symbolImage(symbol, accessibilityDescription: title)
            button.imagePosition = .imageLeading
        }
        button.toolTip = title
        button.setAccessibilityLabel(title)
        StudioTheme.style(button, as: .secondary)
        return button
    }

    private func makeHelpButton() -> NSButton {
        makeButton(
            "Help — how to use Toon Studio (Cmd+Shift+?)",
            symbol: "questionmark.circle", #selector(showHelpGuide))
    }

    @objc private func showHelpGuide() {
        HelpGuideWindow.shared.show()
    }

    private func makeTemplateButton() -> NSButton {
        makeButton(
            "Glass Lung Template — episode guide, scene list, start a new anime scene",
            symbol: "sparkles", #selector(showTemplate))
    }

    @objc private func showTemplate() {
        if let onShowTemplate {
            onShowTemplate()
        } else {
            GlassLungTemplateWindow.shared.show()
        }
    }

    @objc private func showMCP() {
        if let onShowMCP {
            onShowMCP()
        } else {
            MCPPanelWindow.shared.show()
        }
    }

    @objc func showShaders() {
        let panel = shadersWindow ?? ShadersWindow()
        panel.contextProvider = { [weak self] in
            guard let self else { return nil }
            let layer = document.layers.first { $0.id == self.selectedLayerID }
            return ShadersWindow.Context(
                document: document, currentFrame: currentFrame,
                selectedLayer: layer.map { ($0.id, $0.name) },
                renderPreview: { [weak self] in self?.renderShaderPreview(frame: $0, maximumWidth: $1) })
        }
        panel.applyDocument = { [weak self] newDocument, startsUndoStep in
            guard let self, let newDocument = newDocument as? TwoDAnimationDocument else { return }
            self.applyShaderEdit(newDocument, undoBase: startsUndoStep ? self.document : nil)
        }
        shadersWindow = panel
        panel.show()
    }

    private func renderShaderPreview(frame: Int, maximumWidth: Int) -> CGImage? {
        let width = max(64, min(document.width, maximumWidth))
        let scale = Double(width) / Double(max(document.width, 1))
        let height = max(36, Int((Double(document.height) * scale).rounded()))
        return TwoDLookMedia.renderFrame(
            document: document, frame: frame,
            width: width, height: height,
            documentDirectory: documentURL?.deletingLastPathComponent(),
            cache: shaderPreviewCache, performance: TwoDPerformanceStore.settings)
    }

    /// Applies a Stack edit from the Shaders window with undo. A non-nil
    /// `undoBase` records one undo step; nil continues the current slider
    /// gesture (already recorded when the drag began).
    func applyShaderEdit(
        _ newDocument: TwoDAnimationDocument, undoBase: TwoDAnimationDocument?
    ) {
        guard newDocument != document else { return }
        if let undoBase { recordUndo(undoBase) }
        document = newDocument
        markChanged()
    }

    @objc func showPuppet() {
        let panel = puppetWindow ?? PuppetWindow()
        panel.contextProvider = { [weak self] in
            guard let self else { return nil }
            return PuppetWindow.Context(
                document: document, documentURL: documentURL,
                selectedLayerID: selectedLayerID, currentFrame: currentFrame)
        }
        panel.applyDocument = { [weak self] newDocument, undoBase in
            self?.applyShaderEdit(newDocument, undoBase: undoBase)
        }
        puppetWindow = panel
        panel.show()
    }

    @objc func showCopilot() {
        copilotPanel.importMeshIntoScene = { [weak self] url in
            self?.meshSceneImporter?(url) ?? false
        }
        copilotPanel.contextProvider = { [weak self] in
            guard let self else { return nil }
            return CopilotContext(
                document: document, documentURL: documentURL,
                selectedLayerID: selectedLayerID, currentFrame: currentFrame)
        }
        copilotPanel.applyDocument = { [weak self] newDocument in
            guard let self, newDocument != document else { return }
            recordUndo(document)
            document = newDocument
            markChanged()
        }
        copilotPanel.show()
    }

    /// Icon-only dropdown: the symbol plus the popup chevron; `title`
    /// names the menu and the hover tooltip says what it does.
    private func makeMenuButton(
        _ title: String,
        symbol: String,
        items: [(String, Selector)],
        toolTip: String
    ) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: true)
        button.controlSize = .regular
        button.font = StudioTheme.smallFont
        button.heightAnchor.constraint(equalToConstant: StudioTheme.toolbarHeight).isActive = true
        button.widthAnchor.constraint(equalToConstant: 48).isActive = true
        let menu = NSMenu(title: title)
        // Pull-down popups display their first item: icon only, no text.
        let header = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        header.image = StudioTheme.symbolImage(symbol, accessibilityDescription: title)
        menu.addItem(header)
        menu.addItem(.separator())
        for (itemTitle, action) in items {
            let item = NSMenuItem(title: itemTitle, action: action, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        button.menu = menu
        button.toolTip = "\(title)… — \(toolTip)"
        button.setAccessibilityLabel(title)
        return button
    }

    private func makeSeparator() -> NSView {
        StudioTheme.toolbarSeparator()
    }

    private func fieldLabel(_ title: String) -> NSTextField {
        StudioTheme.fieldLabel(title)
    }

    private func makeToolbarRow(_ views: [NSView]) -> NSStackView {
        StudioTheme.row(views)
    }

    private func labeledControl(_ title: String, _ control: NSView) -> NSStackView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = StudioTheme.spacingXS
        row.setHuggingPriority(.required, for: .horizontal)
        row.addArrangedSubview(fieldLabel(title))
        row.addArrangedSubview(control)
        return row
    }
}

enum TwoDDrawingTool: Int, CaseIterable {
    case ink, gPen, brushPen, softPencil, mediumPencil, roughPencil, greasePencil
    case flatMarker, paint, airbrush, screentoneDots, screentoneLines
    case eraser, softEraser, hardEraser, fill, eyedropper, sculpt, smudge

    var brushKind: TwoDBrushKind? {
        switch self {
        case .ink: .ink
        case .gPen: .gPen
        case .brushPen: .brushPen
        case .softPencil: .softPencil
        case .mediumPencil: .mediumPencil
        case .roughPencil: .roughPencil
        case .greasePencil: .greasePencil
        case .flatMarker: .flatMarker
        case .paint: .paint
        case .airbrush: .airbrush
        case .screentoneDots: .screentoneDots
        case .screentoneLines: .screentoneLines
        case .eraser: .eraser
        case .softEraser: .softEraser
        case .hardEraser: .hardEraser
        case .fill, .eyedropper, .sculpt, .smudge: nil
        }
    }

    static func tool(for kind: TwoDBrushKind) -> TwoDDrawingTool {
        switch kind {
        case .ink: .ink
        case .gPen: .gPen
        case .brushPen: .brushPen
        case .softPencil: .softPencil
        case .mediumPencil: .mediumPencil
        case .roughPencil: .roughPencil
        case .greasePencil: .greasePencil
        case .flatMarker: .flatMarker
        case .paint: .paint
        case .airbrush: .airbrush
        case .screentoneDots: .screentoneDots
        case .screentoneLines: .screentoneLines
        case .eraser: .eraser
        case .softEraser: .softEraser
        case .hardEraser: .hardEraser
        }
    }

    var displayName: String {
        switch self {
        case .fill: "Paint Bucket (F) — recolor a fill, or paint the background"
        case .eyedropper: "Eyedropper (I)"
        case .sculpt: "Sculpt (S) — drag to push line points; Shift smooths, Option pinches"
        case .smudge: "Smudge (M) — drag to smear wet paint; density is strength"
        default: brushKind?.displayName ?? ""
        }
    }
}

@MainActor
private final class TwoDCanvasView: NSView {
    var document = TwoDAnimationDocument() { didSet { needsDisplay = true; shaderPreviewCache = nil } }
    var selectedLayerID: UUID? { didSet { needsDisplay = true } }
    var currentFrame = 0 { didSet { needsDisplay = true } }
    var onionSkinEnabled = true { didSet { needsDisplay = true } }
    var stagingGuides: StagingGuideOptions = [] { didSet { needsDisplay = true } }
    var brushColor = Vec4(0, 0, 0, 1)
    var tool: TwoDDrawingTool = .greasePencil
    var brushSettings = TwoDBrushKind.greasePencil.defaultSettings
    var stabilizer: Float = 0.35
    var onStrokeFinished: ((TwoDStroke) -> Void)?
    var onFill: ((TwoDPoint) -> Void)?
    var onEyedropper: ((TwoDPoint) -> Void)?
    var onEraseStroke: ((TwoDStroke) -> Void)?
    /// Sculpt drag: (center, delta, mode). Radius = brush size.
    var onSculpt: ((TwoDPoint, TwoDPoint, TwoDSculptMode) -> Void)?
    var onSculptBegan: (() -> Void)?
    var onSculptEnded: (() -> Void)?
    /// Smudge drag finished: full path in cel-local stage points.
    var onSmudge: (([TwoDPoint]) -> Void)?
    var sculptRadius: Float = 60
    var onToolKey: ((TwoDDrawingTool) -> Void)?
    var onSizeKey: ((Double) -> Void)?
    /// Folder relative raster paths resolve against (the .toon2d folder).
    var documentBaseURL: URL? { didSet { imageCache.removeAll(); glowCache.removeAll(); shaderPreviewCache = nil; needsDisplay = true } }
    /// Thread-safe LRU cel cache (warped variants included), ~4GB.
    private let imageCache = TwoDImageCache()
    var performance = TwoDPerformanceStore.settings
    var documentRevision = 0 { didSet { glowCache.removeAll(); shaderPreviewCache = nil } }
    /// Pre-rendered playback frame; drawn instead of vector layers
    /// while playing when available.
    var playbackImage: NSImage? { didSet { needsDisplay = true } }
    private var glowCache: [String: NSImage] = [:]
    /// Live preview of the frame with shaders applied (Metal look pipeline).
    private var shaderPreviewCache: (key: String, image: NSImage)?
    private var activePoints: [TwoDPoint] = []
    private var lastSculptPoint: TwoDPoint?
    private var smudgePoints: [TwoDPoint] = []
    private var activePressures: [Float] = []
    private var hoverPoint: NSPoint?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        StudioTheme.background.setFill()
        bounds.fill()
        let rect = artboardRect
        let background = document.look.graded(document.backgroundColor)
        NSColor(srgbRed: CGFloat(background.x),
                green: CGFloat(background.y),
                blue: CGFloat(background.z),
                alpha: 1).setFill()
        rect.fill()
        StudioTheme.textTertiary.setStroke()
        NSBezierPath(rect: rect).stroke()

        guard rect.width > 0, rect.height > 0 else { return }
        if let playbackImage, activePoints.isEmpty {
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect: rect).addClip()
            let transform = NSAffineTransform()
            transform.translateX(by: 0, yBy: rect.maxY)
            transform.scaleX(by: 1, yBy: -1)
            transform.concat()
            playbackImage.draw(
                in: NSRect(x: rect.minX, y: 0, width: rect.width, height: rect.height),
                from: .zero, operation: .sourceOver, fraction: 1)
            NSGraphicsContext.restoreGraphicsState()
            StudioTheme.textTertiary.setStroke()
            NSBezierPath(rect: rect).stroke()
            return
        }
        // Shader stacks run in Metal in the look pipeline: draw the
        // rendered preview instead of vector layers so the canvas shows
        // exactly what export will produce.
        if document.hasEnabledShaders, let shaderPreview = shaderPreviewImage(in: rect) {
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect: rect).addClip()
            NSGraphicsContext.saveGraphicsState()
            let transform = NSAffineTransform()
            transform.translateX(by: 0, yBy: rect.maxY)
            transform.scaleX(by: 1, yBy: -1)
            transform.concat()
            shaderPreview.draw(
                in: NSRect(x: rect.minX, y: 0, width: rect.width, height: rect.height),
                from: .zero, operation: .sourceOver, fraction: 1)
            NSGraphicsContext.restoreGraphicsState()
            drawMotionPath()
            if let selectedLayerID, !activePoints.isEmpty,
               let layer = document.layers.first(where: { $0.id == selectedLayerID }) {
                NSGraphicsContext.current?.cgContext.beginTransparencyLayer(auxiliaryInfo: nil)
                drawStroke(
                    activeStroke(), layer: layer, frame: currentFrame,
                    tint: nil, opacity: effectiveOpacity(for: layer.id))
                NSGraphicsContext.current?.cgContext.endTransparencyLayer()
            }
            NSGraphicsContext.restoreGraphicsState()
            StudioTheme.textTertiary.setStroke()
            NSBezierPath(rect: rect).stroke()
            drawStagingGuides(in: rect)
            drawBrushCursor()
            return
        }
        // Camera push-ins clip to the artboard like a real frame.
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: rect).addClip()
        if onionSkinEnabled, let selectedLayerID,
           let selected = document.layers.first(where: { $0.id == selectedLayerID }),
           selected.follow == nil {
            let cels = selected.cels.sorted { $0.frame < $1.frame }
            let drawingFrame = selected.exposedCel(atFrame: currentFrame)?.frame ?? currentFrame
            let previous = Array(cels.filter { $0.frame < drawingFrame }.suffix(2))
            for (index, cel) in previous.enumerated() {
                let alpha: Float = index == previous.count - 1 ? 0.34 : 0.18
                drawCel(cel, layer: selected, frame: cel.frame, tint: Vec4(0.2, 0.8, 1, alpha))
            }
            if let next = cels.first(where: { $0.frame > drawingFrame }) {
                drawCel(next, layer: selected, frame: next.frame, tint: Vec4(1, 0.3, 0.5, 0.3))
            }
        }

        let maskSourceIDs = Set(document.layers.compactMap(\.maskSourceLayerID))
        for entry in document.flattenedLayers {
            if maskSourceIDs.contains(entry.layer.id) { continue }
            guard isEffectivelyVisible(entry.layer.id),
                  let layer = document.layers.first(where: { $0.id == entry.layer.id })
            else { continue }
            if layer.kind == .fx, let fx = layer.fx {
                if fx.kind == .glow {
                    drawGlow(fx, layer: layer, in: rect)
                } else {
                    drawFX(fx, layer: layer)
                }
                continue
            }
            guard let cel = document.resolvedCel(forLayer: layer.id, atFrame: currentFrame)
            else { continue }
            if let maskID = layer.maskSourceLayerID,
               let maskLayer = document.layers.first(where: { $0.id == maskID }),
               let maskCel = document.resolvedCel(forLayer: maskID, atFrame: currentFrame) {
                // Mask-from-alpha, same rule as export/preview.
                let cg = NSGraphicsContext.current?.cgContext
                cg?.beginTransparencyLayer(auxiliaryInfo: nil)
                drawCel(cel, layer: layer, frame: currentFrame, tint: nil)
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current?.compositingOperation =
                    layer.maskInvert ? .destinationOut : .destinationIn
                drawCel(maskCel, layer: maskLayer, frame: currentFrame, tint: nil)
                NSGraphicsContext.restoreGraphicsState()
                cg?.endTransparencyLayer()
            } else {
                drawCel(cel, layer: layer, frame: currentFrame, tint: nil)
            }
        }
        drawMotionPath()

        if let selectedLayerID, !activePoints.isEmpty,
           let layer = document.layers.first(where: { $0.id == selectedLayerID }) {
            NSGraphicsContext.current?.cgContext.beginTransparencyLayer(auxiliaryInfo: nil)
            drawStroke(
                activeStroke(),
                layer: layer,
                frame: currentFrame,
                tint: nil,
                opacity: effectiveOpacity(for: layer.id)
            )
            NSGraphicsContext.current?.cgContext.endTransparencyLayer()
        }
        drawFilmLook(in: rect)
        drawPaperTexture(in: rect)
        drawStagingGuides(in: rect)
        drawBrushCursor()
        NSGraphicsContext.restoreGraphicsState()
    }

    /// Renders the current frame with the document's shader stacks applied
    /// (Metal look pipeline) at a capped preview width, cached per revision.
    private func shaderPreviewImage(in rect: NSRect) -> NSImage? {
        let width = max(64, min(document.width, 960))
        let scale = Double(width) / Double(max(document.width, 1))
        let height = max(36, Int((Double(document.height) * scale).rounded()))
        let key = "\(documentRevision):\(currentFrame):\(width)x\(height)"
        if let cache = shaderPreviewCache, cache.key == key { return cache.image }
        guard let cg = TwoDLookMedia.renderFrame(
            document: document, frame: currentFrame, width: width, height: height,
            documentDirectory: documentBaseURL, cache: imageCache,
            performance: performance)
        else { return nil }
        let image = NSImage(cgImage: cg, size: NSSize(width: width, height: height))
        shaderPreviewCache = (key, image)
        return image
    }

    /// Optional paper grain over the artboard: deterministic speckles
    /// from the shared core grain math, so canvas matches export.
    private func drawPaperTexture(in rect: NSRect) {
        let paper = document.paper
        guard paper.isEnabled, paper.isValid else { return }
        let columns = 150
        let rows = max(Int(150 * rect.height / max(rect.width, 1)), 1)
        let cellW = rect.width / CGFloat(columns)
        let cellH = rect.height / CGFloat(rows)
        let step = max(paper.scale, 0.1) * 4
        for row in 0..<rows {
            for column in 0..<columns {
                let grain = TwoDBrushEngine.paperGrain(
                    x: Float(column) * step, y: Float(row) * step, seed: paper.seed)
                let delta = (grain - 0.5) * 2
                let alpha = CGFloat(min(abs(delta) * 1.25, 1)) * CGFloat(paper.amount) * 0.55
                (delta > 0 ? NSColor.white : NSColor.black)
                    .withAlphaComponent(alpha).setFill()
                NSRect(x: rect.minX + CGFloat(column) * cellW,
                       y: rect.minY + CGFloat(row) * cellH,
                       width: cellW, height: cellH).fill()
            }
        }
    }

    /// Rule-of-thirds, centre cross and action/title-safe guides drawn
    /// in stage space over the finished frame (not part of the export).
    private func drawStagingGuides(in rect: NSRect) {
        let lines = StagingGuides.lines(
            width: document.width, height: document.height, options: stagingGuides)
        guard !lines.isEmpty else { return }
        let sx = rect.width / CGFloat(max(document.width, 1))
        let sy = rect.height / CGFloat(max(document.height, 1))
        func point(_ p: TwoDPoint) -> NSPoint {
            NSPoint(x: rect.minX + CGFloat(p.x) * sx, y: rect.minY + CGFloat(p.y) * sy)
        }
        for line in lines {
            let color: NSColor
            let width: CGFloat
            switch line.kind {
            case .third:
                color = NSColor.systemOrange.withAlphaComponent(0.45); width = 1
            case .center:
                color = NSColor.white.withAlphaComponent(0.28); width = 1
            case .actionSafe:
                color = NSColor.systemTeal.withAlphaComponent(0.55); width = 1
            case .titleSafe:
                color = NSColor.systemTeal.withAlphaComponent(0.30); width = 1
            case .horizon:
                color = NSColor.white.withAlphaComponent(0.2); width = 1
            }
            let path = NSBezierPath()
            path.move(to: point(line.start))
            path.line(to: point(line.end))
            path.lineWidth = width
            if line.isDashed {
                path.setLineDash([4, 4], count: 2, phase: 0)
            }
            color.setStroke()
            path.stroke()
        }
    }

    /// Canvas approximation of the film finish: grade wash, vignette,
    /// deterministic grain speckles. Halation glow is export-only
    /// (blurred screen blend in TwoDLookMedia); weave is in the mapping.
    private func drawFilmLook(in rect: NSRect) {
        let look = document.look
        guard look.isEnabled else { return }
        if look.gradeAmount > 0 {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current?.compositingOperation = .softLight
            NSColor(srgbRed: 0.18, green: 0.35, blue: 0.37,
                    alpha: CGFloat(look.gradeAmount) * 0.55).setFill()
            rect.fill()
            NSColor(srgbRed: 0.85, green: 0.60, blue: 0.24,
                    alpha: CGFloat(look.gradeAmount) * 0.22).setFill()
            rect.fill()
            NSGraphicsContext.restoreGraphicsState()
        }
        if look.halationAmount > 0 {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current?.compositingOperation = .screen
            NSColor(srgbRed: 0.5, green: 0.83, blue: 0.85,
                    alpha: CGFloat(look.halationAmount) * 0.07).setFill()
            rect.fill()
            NSGraphicsContext.restoreGraphicsState()
        }
        if look.vignetteAmount > 0 {
            let gradient = NSGradient(colors: [
                NSColor.black.withAlphaComponent(0),
                NSColor.black.withAlphaComponent(CGFloat(look.vignetteAmount) * 0.85),
            ])
            gradient?.draw(
                fromCenter: NSPoint(x: rect.midX, y: rect.midY), radius: 0,
                toCenter: NSPoint(x: rect.midX, y: rect.midY),
                radius: max(rect.width, rect.height) * 0.72,
                options: [])
        }
        if look.grainAmount > 0 {
            // Deterministic speckles: same frame, same grain as export.
            let columns = 160
            let rows = 90
            let cellW = rect.width / CGFloat(columns)
            let cellH = rect.height / CGFloat(rows)
            for row in 0..<rows {
                for column in 0..<columns {
                    let value = look.grainValue(frame: currentFrame, x: column, y: row)
                    let alpha = CGFloat(abs(value)) * CGFloat(look.grainAmount) * 0.16
                    (value > 0 ? NSColor.white : NSColor.black)
                        .withAlphaComponent(alpha).setFill()
                    NSRect(x: rect.minX + CGFloat(column) * cellW,
                           y: rect.minY + CGFloat(row) * cellH,
                           width: cellW, height: cellH).fill()
                }
            }
        }
    }

    private func activeStroke() -> TwoDStroke {
        var settings = brushSettings
        settings.seed = activeSeed
        return TwoDStroke(
            points: TwoDBrushEngine.stabilized(activePoints, amount: stabilizer),
            color: brushColor,
            pressures: activePressures,
            brush: settings)
    }

    private var activeSeed: UInt32 = 1

    private func pressure(from event: NSEvent) -> Float {
        // Tablet pens report real pressure; a mouse is full pressure.
        if event.subtype == .tabletPoint {
            return min(max(Float(event.pressure), 0.02), 1)
        }
        return 1
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        guard let point = localStagePoint(from: event), selectedLayerID != nil else { return }
        switch tool {
        case .fill:
            onFill?(point)
        case .eyedropper:
            onEyedropper?(point)
        case .sculpt:
            lastSculptPoint = point
            onSculptBegan?()
        case .smudge:
            smudgePoints = [point]
        default:
            activeSeed = UInt32.random(in: 1...UInt32.max)
            activePoints = [point]
            activePressures = [pressure(from: event)]
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        hoverPoint = convert(event.locationInWindow, from: nil)
        if tool == .sculpt, let last = lastSculptPoint,
           let point = localStagePoint(from: event) {
            let mode: TwoDSculptMode = event.modifierFlags.contains(.shift)
                ? .smooth
                : (event.modifierFlags.contains(.option) ? .pinch : .push)
            onSculpt?(point, TwoDPoint(point.x - last.x, point.y - last.y), mode)
            lastSculptPoint = point
            needsDisplay = true
            return
        }
        if tool == .smudge, !smudgePoints.isEmpty,
           let point = localStagePoint(from: event) {
            smudgePoints.append(point)
            needsDisplay = true
            return
        }
        guard !activePoints.isEmpty, let point = localStagePoint(from: event) else {
            needsDisplay = true
            return
        }
        if let last = activePoints.last,
           hypot(point.x - last.x, point.y - last.y) < 1.5 {
            return
        }
        activePoints.append(point)
        activePressures.append(pressure(from: event))
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        if tool == .sculpt, lastSculptPoint != nil {
            lastSculptPoint = nil
            onSculptEnded?()
            needsDisplay = true
            return
        }
        if tool == .smudge, !smudgePoints.isEmpty {
            if let point = localStagePoint(from: event) {
                smudgePoints.append(point)
            }
            onSmudge?(smudgePoints)
            smudgePoints = []
            needsDisplay = true
            return
        }
        guard !activePoints.isEmpty else { return }
        if let point = localStagePoint(from: event),
           let last = activePoints.last,
           hypot(point.x - last.x, point.y - last.y) >= 1.5 {
            activePoints.append(point)
            activePressures.append(pressure(from: event))
        }
        let stroke = activeStroke()
        // Option+Eraser deletes whole strokes/fills it scrubs over;
        // plain eraser variants lay destination-out dabs in this cel's layer.
        if tool.brushKind?.isEraser == true, event.modifierFlags.contains(.option) {
            onEraseStroke?(stroke)
        } else {
            onStrokeFinished?(stroke)
        }
        activePoints = []
        activePressures = []
        needsDisplay = true
    }

    override func mouseMoved(with event: NSEvent) {
        hoverPoint = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        hoverPoint = nil
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow],
            owner: self, userInfo: nil))
    }

    override func keyDown(with event: NSEvent) {
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "b": onToolKey?(.ink)
        case "k": onToolKey?(.gPen)
        case "l": onToolKey?(.brushPen)
        case "g": onToolKey?(.greasePencil)
        case "p": onToolKey?(.paint)
        case "a": onToolKey?(.airbrush)
        case "1": onToolKey?(.softPencil)
        case "2": onToolKey?(.mediumPencil)
        case "3": onToolKey?(.roughPencil)
        case "4": onToolKey?(.flatMarker)
        case "5": onToolKey?(.screentoneDots)
        case "6": onToolKey?(.screentoneLines)
        case "e": onToolKey?(.eraser)
        case "f": onToolKey?(.fill)
        case "i": onToolKey?(.eyedropper)
        case "s": onToolKey?(.sculpt)
        case "m": onToolKey?(.smudge)
        case "[": onSizeKey?(0.8)
        case "]": onSizeKey?(1.25)
        default: super.keyDown(with: event)
        }
    }

    private func drawBrushCursor() {
        guard let hoverPoint, artboardRect.contains(hoverPoint) else { return }
        let scale = artboardRect.width / CGFloat(document.width)
        let radius = tool.brushKind == nil
            ? 7
            : max(CGFloat(brushSettings.size) / 2 * scale, 2)
        NSColor.white.withAlphaComponent(0.85).setStroke()
        let circle = NSBezierPath(ovalIn: NSRect(
            x: hoverPoint.x - radius, y: hoverPoint.y - radius,
            width: radius * 2, height: radius * 2))
        circle.lineWidth = 1
        circle.stroke()
        NSColor.black.withAlphaComponent(0.6).setStroke()
        let inner = NSBezierPath(ovalIn: NSRect(
            x: hoverPoint.x - radius - 1, y: hoverPoint.y - radius - 1,
            width: (radius + 1) * 2, height: (radius + 1) * 2))
        inner.lineWidth = 0.5
        inner.stroke()
    }

    private var artboardRect: NSRect {
        let margin: CGFloat = 24
        let availableWidth = max(bounds.width - margin * 2, 1)
        let availableHeight = max(bounds.height - margin * 2, 1)
        let scale = min(availableWidth / CGFloat(document.width), availableHeight / CGFloat(document.height))
        let size = NSSize(width: CGFloat(document.width) * scale, height: CGFloat(document.height) * scale)
        return NSRect(
            x: (bounds.width - size.width) / 2,
            y: (bounds.height - size.height) / 2,
            width: size.width,
            height: size.height
        )
    }

    private func localStagePoint(from event: NSEvent) -> TwoDPoint? {
        let location = convert(event.locationInWindow, from: nil)
        let rect = artboardRect
        guard rect.contains(location) else { return nil }
        let weave = document.look.weaveOffset(frame: currentFrame)
        let cameraPoint = TwoDPoint(
            Float((location.x - rect.minX) / rect.width) * Float(document.width) - weave.x,
            Float((location.y - rect.minY) / rect.height) * Float(document.height) - weave.y
        )
        guard let selectedLayerID,
              let layer = document.layers.first(where: { $0.id == selectedLayerID })
        else { return cameraPoint }
        // Undo camera/parallax so drawing lands where the cursor is.
        let worldPoint = document.worldPoint(
            fromCameraPoint: cameraPoint,
            parallaxFactor: layer.parallaxFactor, atFrame: currentFrame)
        return document.localPoint(worldPoint, fromLayer: selectedLayerID, atFrame: currentFrame)
    }

    private func isEffectivelyVisible(_ id: UUID) -> Bool {
        document.isLayerVisible(id, atFrame: currentFrame)
    }

    private func effectiveOpacity(for id: UUID) -> Float {
        guard let layer = document.layers.first(where: { $0.id == id }) else { return 0 }
        guard let parentID = layer.parentID else { return layer.opacity }
        return layer.opacity * effectiveOpacity(for: parentID)
    }

    /// Stage/world point -> canvas point through camera, parallax, weave.
    private func viewPoint(world: TwoDPoint, layer: TwoDLayer, frame: Int) -> NSPoint {
        let rect = artboardRect
        let camera = document.cameraPoint(
            world, parallaxFactor: layer.parallaxFactor, atFrame: frame)
        let weave = document.look.weaveOffset(frame: frame)
        return NSPoint(
            x: rect.minX + CGFloat(camera.x + weave.x) / CGFloat(document.width) * rect.width,
            y: rect.minY + CGFloat(camera.y + weave.y) / CGFloat(document.height) * rect.height
        )
    }

    private func drawCel(_ cel: TwoDCel, layer: TwoDLayer, frame: Int, tint: Vec4?) {
        // Each cel composites in its own transparency layer so eraser
        // dabs (destination-out) erase this cel's paint, not the
        // background or layers below.
        NSGraphicsContext.current?.cgContext.beginTransparencyLayer(auxiliaryInfo: nil)
        defer { NSGraphicsContext.current?.cgContext.endTransparencyLayer() }
        let opacity = effectiveOpacity(for: layer.id)
        if tint == nil {
            for image in cel.images {
                drawRasterImage(image, layer: layer, frame: frame, opacity: opacity)
            }
        }
        // True paint fills, then the cel shadow inside the shape: the part
        // not covered by a copy shifted toward the light (-shadeOffset).
        for paint in cel.paintGroups {
            for fill in paint.fills {
                drawFill(
                    fill.points,
                    color: tint ?? document.look.graded(fill.color),
                    gradient: tint == nil ? fill.gradient : nil,
                    clipPoints: fill.clipPoints,
                    layer: layer, frame: frame, opacity: opacity)
                if let shade = fill.shadeColor {
                    let lit = fill.points.map {
                        TwoDPoint($0.x - fill.shadeOffset.x, $0.y - fill.shadeOffset.y)
                    }
                    NSGraphicsContext.saveGraphicsState()
                    let rim = mappedPath(fill.points, layer: layer, frame: frame)
                    rim.close()
                    let litPath = mappedPath(lit, layer: layer, frame: frame)
                    litPath.close()
                    rim.append(litPath)
                    rim.windingRule = .evenOdd
                    rim.addClip()
                    drawFill(
                        fill.points,
                        color: tint ?? document.look.graded(shade),
                        clipPoints: fill.clipPoints,
                        layer: layer, frame: frame, opacity: opacity)
                    NSGraphicsContext.restoreGraphicsState()
                }
            }
            if tint == nil {
                for maskFill in paint.maskFills {
                    guard let shade = maskFill.shadeColor else {
                        drawMaskFill(maskFill, offset: .zero,
                                     color: document.look.graded(maskFill.color),
                                     layer: layer, frame: frame, opacity: opacity)
                        continue
                    }
                    drawMaskFill(maskFill, offset: .zero,
                                 color: document.look.graded(shade),
                                 layer: layer, frame: frame, opacity: opacity)
                    NSGraphicsContext.saveGraphicsState()
                    let region = NSBezierPath()
                    for rect in maskFill.rects(offset: .zero) {
                        region.append(mappedPath([
                            TwoDPoint(rect.x, rect.y),
                            TwoDPoint(rect.x + rect.width, rect.y),
                            TwoDPoint(rect.x + rect.width, rect.y + rect.height),
                            TwoDPoint(rect.x, rect.y + rect.height),
                        ], layer: layer, frame: frame))
                    }
                    region.addClip()
                    drawMaskFill(maskFill,
                                 offset: TwoDPoint(-maskFill.shadeOffset.x, -maskFill.shadeOffset.y),
                                 color: document.look.graded(maskFill.color),
                                 layer: layer, frame: frame, opacity: opacity)
                    NSGraphicsContext.restoreGraphicsState()
                }
                for patch in paint.patches {
                    drawPatch(patch, layer: layer, frame: frame, opacity: opacity)
                }
            }
            for stroke in paint.strokes {
                drawStroke(stroke, layer: layer, frame: frame, tint: tint, opacity: opacity)
            }
        }
    }

    private func drawMaskFill(
        _ fill: TwoDMaskFill, offset: TwoDPoint, color: Vec4,
        layer: TwoDLayer, frame: Int, opacity: Float
    ) {
        NSColor(srgbRed: CGFloat(color.x), green: CGFloat(color.y),
                blue: CGFloat(color.z),
                alpha: CGFloat(color.w * opacity)).setFill()
        for rect in fill.rects(offset: offset) {
            guard let a = document.worldPoint(
                    TwoDPoint(rect.x, rect.y), onLayer: layer.id, atFrame: frame),
                  let b = document.worldPoint(
                    TwoDPoint(rect.x + rect.width, rect.y + rect.height),
                    onLayer: layer.id, atFrame: frame) else { continue }
            let va = viewPoint(world: a, layer: layer, frame: frame)
            let vb = viewPoint(world: b, layer: layer, frame: frame)
            NSRect(x: min(va.x, vb.x), y: min(va.y, vb.y),
                   width: abs(vb.x - va.x), height: abs(vb.y - va.y)).fill()
        }
    }

    private func drawPatch(
        _ patch: TwoDRasterPatch, layer: TwoDLayer, frame: Int, opacity: Float
    ) {
        guard let cg = TwoDLookMedia.cgImage(from: patch.buffer) else { return }
        let image = NSImage(cgImage: cg, size: NSSize(
            width: patch.width, height: patch.height))
        guard let origin = document.worldPoint(
                TwoDPoint(patch.x, patch.y), onLayer: layer.id, atFrame: frame),
              let corner = document.worldPoint(
                TwoDPoint(patch.x + Float(patch.width) * patch.scale,
                          patch.y + Float(patch.height) * patch.scale),
                onLayer: layer.id, atFrame: frame) else { return }
        let vo = viewPoint(world: origin, layer: layer, frame: frame)
        let vc = viewPoint(world: corner, layer: layer, frame: frame)
        let mapped = NSRect(
            x: min(vo.x, vc.x), y: min(vo.y, vc.y),
            width: abs(vc.x - vo.x), height: abs(vc.y - vo.y))
        NSGraphicsContext.saveGraphicsState()
        let transform = NSAffineTransform()
        transform.translateX(by: 0, yBy: mapped.maxY)
        transform.scaleX(by: 1, yBy: -1)
        transform.concat()
        image.draw(
            in: NSRect(x: mapped.minX, y: 0, width: mapped.width, height: mapped.height),
            from: .zero, operation: .sourceOver, fraction: CGFloat(opacity))
        NSGraphicsContext.restoreGraphicsState()
    }

    /// True halation preview: render everything below the Glow layer,
    /// bloom its bright areas with the same core math as export
    /// (half-res for preview speed), screen-blend over the canvas.
    private func drawGlow(_ fx: TwoDFXSettings, layer: TwoDLayer, in rect: NSRect) {
        let key = "\(documentRevision):\(currentFrame):\(layer.id.uuidString)"
        let glowImage: NSImage
        if let cached = glowCache[key] {
            glowImage = cached
        } else {
            var below = document
            var belowIDs: [UUID] = []
            for entry in document.flattenedLayers {
                if entry.layer.id == layer.id { break }
                belowIDs.append(entry.layer.id)
            }
            below.layers = document.layers.filter { belowIDs.contains($0.id) }
            var look = document.look
            look.grainAmount = 0
            look.halationAmount = 0
            look.vignetteAmount = 0
            look.gateWeavePixels = 0
            below.look = look
            let width = max(document.width / 2, 1)
            let height = max(document.height / 2, 1)
            guard let scene = TwoDLookMedia.renderFrame(
                    document: below, frame: currentFrame,
                    width: width, height: height,
                    documentDirectory: documentBaseURL,
                    cache: imageCache, performance: performance),
                  let buffer = TwoDLookMedia.rgbaBuffer(from: scene),
                  let glow = TwoDHalation.glowLayer(
                    from: buffer,
                    amount: fx.amount(atFrame: currentFrame)
                        * effectiveOpacity(for: layer.id)
                        * (0.9 + 0.1 * sin(Float(currentFrame) * fx.speed * 0.11)),
                    tint: fx.color, radius: max(3, width / 128),
                    threads: performance.resolvedThreads()),
                  let cg = TwoDLookMedia.cgImageUpright(from: glow)
            else { return }
            glowImage = NSImage(cgImage: cg, size: NSSize(width: width, height: height))
            if glowCache.count > 64 { glowCache.removeAll() }
            glowCache[key] = glowImage
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current?.compositingOperation = .screen
        let transform = NSAffineTransform()
        transform.translateX(by: 0, yBy: rect.maxY)
        transform.scaleX(by: 1, yBy: -1)
        transform.concat()
        glowImage.draw(
            in: NSRect(x: rect.minX, y: 0, width: rect.width, height: rect.height),
            from: .zero, operation: .screen, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
    }

    private func drawFX(_ fx: TwoDFXSettings, layer: TwoDLayer) {
        let opacity = effectiveOpacity(for: layer.id)
        for primitive in TwoDFXGenerator.primitives(
            settings: fx, frame: currentFrame,
            stageWidth: document.width, stageHeight: document.height) {
            NSGraphicsContext.saveGraphicsState()
            if primitive.screenBlend {
                NSGraphicsContext.current?.compositingOperation = .screen
            }
            let color = document.look.graded(primitive.color)
            let alpha = CGFloat(primitive.alpha * color.w * opacity)
            let nsColor = NSColor(
                srgbRed: CGFloat(color.x), green: CGFloat(color.y),
                blue: CGFloat(color.z), alpha: alpha)
            nsColor.setFill()
            nsColor.setStroke()
            func mapped(_ point: TwoDPoint) -> NSPoint {
                let world = document.worldPoint(point, onLayer: layer.id, atFrame: currentFrame)
                    ?? point
                return viewPoint(world: world, layer: layer, frame: currentFrame)
            }
            switch primitive.shape {
            case .line(let from, let to, let width):
                let path = NSBezierPath()
                path.lineWidth = max(
                    CGFloat(width) * artboardRect.width / CGFloat(document.width), 0.5)
                path.lineCapStyle = .round
                path.move(to: mapped(from))
                path.line(to: mapped(to))
                path.stroke()
            case .ellipse(let center, let radiusX, let radiusY):
                let a = mapped(TwoDPoint(center.x - radiusX, center.y - radiusY))
                let b = mapped(TwoDPoint(center.x + radiusX, center.y + radiusY))
                NSBezierPath(ovalIn: NSRect(
                    x: min(a.x, b.x), y: min(a.y, b.y),
                    width: abs(b.x - a.x), height: abs(b.y - a.y))).fill()
            case .rect(let x, let y, let width, let height):
                let a = mapped(TwoDPoint(x, y))
                let b = mapped(TwoDPoint(x + width, y + height))
                NSRect(x: min(a.x, b.x), y: min(a.y, b.y),
                       width: abs(b.x - a.x), height: abs(b.y - a.y)).fill()
            case .polygon(let points):
                guard points.count >= 3 else { break }
                let path = NSBezierPath()
                path.move(to: mapped(points[0]))
                for point in points.dropFirst() { path.line(to: mapped(point)) }
                path.close()
                path.fill()
            }
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    /// Motion-path preview for the selected layer's transform keys:
    /// amber path, keyframe diamonds, playhead dot.
    private func drawMotionPath() {
        guard let selectedLayerID,
              let layer = document.layers.first(where: { $0.id == selectedLayerID }),
              layer.transformKeyframes.count >= 2 else { return }
        let points = layer.motionPathPoints(document: document)
        guard points.count >= 2 else { return }
        StudioTheme.accent.withAlphaComponent(0.85).setStroke()
        let path = NSBezierPath()
        path.lineWidth = 1.5
        path.setLineDash([5, 4], count: 2, phase: 0)
        for (index, point) in points.enumerated() {
            let mapped = viewPoint(world: point, layer: layer, frame: currentFrame)
            if index == 0 { path.move(to: mapped) } else { path.line(to: mapped) }
        }
        path.stroke()
        for key in layer.transformKeyframes {
            let world = document.worldPoint(
                key.transform.pivot, onLayer: layer.id, atFrame: key.frame)
                ?? key.transform.pivot
            let center = viewPoint(world: world, layer: layer, frame: currentFrame)
            let diamond = NSBezierPath()
            diamond.move(to: NSPoint(x: center.x, y: center.y - 6))
            diamond.line(to: NSPoint(x: center.x + 6, y: center.y))
            diamond.line(to: NSPoint(x: center.x, y: center.y + 6))
            diamond.line(to: NSPoint(x: center.x - 6, y: center.y))
            diamond.close()
            StudioTheme.accent.setFill()
            diamond.fill()
        }
        let transform = layer.transform(atFrame: currentFrame)
        let world = document.worldPoint(
            transform.pivot, onLayer: layer.id, atFrame: currentFrame) ?? transform.pivot
        let center = viewPoint(world: world, layer: layer, frame: currentFrame)
        NSColor.white.setFill()
        NSBezierPath(ovalIn: NSRect(
            x: center.x - 4, y: center.y - 4, width: 8, height: 8)).fill()
    }

    /// Builds a view-space path for stage points on one layer at one frame.
    private func mappedPath(
        _ points: [TwoDPoint], layer: TwoDLayer, frame: Int
    ) -> NSBezierPath {
        let path = NSBezierPath()
        var started = false
        for point in points {
            guard let world = document.worldPoint(point, onLayer: layer.id, atFrame: frame)
            else { continue }
            let mapped = viewPoint(world: world, layer: layer, frame: frame)
            if started {
                path.line(to: mapped)
            } else {
                path.move(to: mapped)
                started = true
            }
        }
        return path
    }

    private func drawFill(
        _ points: [TwoDPoint], color: Vec4,
        gradient: TwoDFillGradient? = nil,
        clipPoints: [TwoDPoint]? = nil,
        layer: TwoDLayer, frame: Int, opacity: Float
    ) {
        guard points.count >= 3 else { return }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        if let clipPoints, clipPoints.count >= 3 {
            let clipPath = mappedPath(clipPoints, layer: layer, frame: frame)
            clipPath.close()
            clipPath.addClip()
        }
        let path = mappedPath(points, layer: layer, frame: frame)
        path.close()
        if let gradient, let cg = NSGraphicsContext.current?.cgContext {
            let stops = gradient.stops.map {
                (offset: CGFloat($0.offset), color: document.look.graded($0.color))
            }
            let colors = stops.map {
                CGColor(
                    red: CGFloat($0.color.x), green: CGFloat($0.color.y),
                    blue: CGFloat($0.color.z),
                    alpha: CGFloat($0.color.w * color.w * opacity))
            }
            guard let cgGradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: colors as CFArray,
                locations: stops.map(\.offset)
            ) else { return }
            path.addClip()
            guard let startWorld = document.worldPoint(
                gradient.start, onLayer: layer.id, atFrame: frame) else { return }
            let start = viewPoint(world: startWorld, layer: layer, frame: frame)
            switch gradient.kind {
            case .linear:
                guard let endWorld = document.worldPoint(
                    gradient.end, onLayer: layer.id, atFrame: frame) else { return }
                let end = viewPoint(world: endWorld, layer: layer, frame: frame)
                cg.drawLinearGradient(
                    cgGradient, start: start, end: end,
                    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            case .radial:
                let rimStage = TwoDPoint(
                    gradient.start.x + gradient.radius, gradient.start.y)
                guard let rimWorld = document.worldPoint(
                    rimStage, onLayer: layer.id, atFrame: frame) else { return }
                let rim = viewPoint(world: rimWorld, layer: layer, frame: frame)
                let radius = max(hypot(rim.x - start.x, rim.y - start.y), 0.5)
                cg.drawRadialGradient(
                    cgGradient, startCenter: start, startRadius: 0,
                    endCenter: start, endRadius: radius,
                    options: [.drawsAfterEndLocation])
            }
            return
        }
        NSColor(srgbRed: CGFloat(color.x), green: CGFloat(color.y),
                blue: CGFloat(color.z), alpha: CGFloat(color.w * opacity)).setFill()
        path.fill()
    }

    private func drawRasterImage(
        _ raster: TwoDRasterImage, layer: TwoDLayer, frame: Int, opacity: Float
    ) {
        // Sculpt-warped variant from the shared LRU cache; relative
        // paths resolve against the document folder, falling back to
        // the studio workspace Scenes folder (0.14.0).
        let base = documentBaseURL?.standardizedFileURL
            ?? StudioWorkspace.scenesURL
        guard let cg = imageCache.warpedImage(
            raster, documentDirectory: base) else { return }
        let image = NSImage(cgImage: cg, size: NSSize(
            width: CGFloat(raster.size.x), height: CGFloat(raster.size.y)))
        guard let origin = document.worldPoint(raster.position, onLayer: layer.id, atFrame: frame),
              let corner = document.worldPoint(
                TwoDPoint(raster.position.x + raster.size.x, raster.position.y + raster.size.y),
                onLayer: layer.id, atFrame: frame
              ) else { return }
        let originView = viewPoint(world: origin, layer: layer, frame: frame)
        let cornerView = viewPoint(world: corner, layer: layer, frame: frame)
        let mapped = NSRect(
            x: min(originView.x, cornerView.x),
            y: min(originView.y, cornerView.y),
            width: abs(cornerView.x - originView.x),
            height: abs(cornerView.y - originView.y)
        )
        guard mapped.width > 0, mapped.height > 0 else { return }
        // This view is flipped; flip back locally so the image is upright.
        NSGraphicsContext.saveGraphicsState()
        let transform = NSAffineTransform()
        transform.translateX(by: 0, yBy: mapped.maxY)
        transform.scaleX(by: 1, yBy: -1)
        transform.concat()
        image.draw(
            in: NSRect(x: mapped.minX, y: 0, width: mapped.width, height: mapped.height),
            from: .zero,
            operation: .sourceOver,
            fraction: CGFloat(opacity * raster.opacity)
        )
        NSGraphicsContext.restoreGraphicsState()
    }

    private func drawStroke(
        _ stroke: TwoDStroke,
        layer: TwoDLayer,
        frame: Int,
        tint: Vec4?,
        opacity: Float
    ) {
        guard !stroke.points.isEmpty else { return }
        let rect = artboardRect
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        if let clipPoints = stroke.clipPoints, clipPoints.count >= 3 {
            let clipPath = mappedPath(clipPoints, layer: layer, frame: frame)
            clipPath.close()
            clipPath.addClip()
        }
        if stroke.brush != nil {
            drawBrushStroke(stroke, layer: layer, frame: frame, tint: tint, opacity: opacity)
            return
        }
        let color = tint ?? document.look.graded(stroke.color)
        if let ribbon = stroke.variableWidthPolygon() {
            let ribbonPath = mappedPath(ribbon, layer: layer, frame: frame)
            ribbonPath.close()
            NSColor(
                srgbRed: CGFloat(color.x),
                green: CGFloat(color.y),
                blue: CGFloat(color.z),
                alpha: CGFloat(color.w * opacity)
            ).setFill()
            ribbonPath.fill()
            return
        }
        NSColor(
            srgbRed: CGFloat(color.x),
            green: CGFloat(color.y),
            blue: CGFloat(color.z),
            alpha: CGFloat(color.w * opacity)
        ).setStroke()
        NSColor(
            srgbRed: CGFloat(color.x),
            green: CGFloat(color.y),
            blue: CGFloat(color.z),
            alpha: CGFloat(color.w * opacity)
        ).setFill()
        let path = NSBezierPath()
        let camera = document.camera(atFrame: frame)
        let zoomScale = 1 + (camera.zoom - 1) * layer.parallaxFactor
        path.lineWidth = max(
            CGFloat(stroke.width * zoomScale) * rect.width / CGFloat(document.width), 0.5)
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        var firstPoint: NSPoint?
        var started = false
        for point in stroke.points {
            guard let world = document.worldPoint(point, onLayer: layer.id, atFrame: frame) else { continue }
            let mapped = viewPoint(world: world, layer: layer, frame: frame)
            if !started {
                firstPoint = mapped
                path.move(to: mapped)
                started = true
            } else {
                path.line(to: mapped)
            }
        }
        if stroke.points.count == 1, let point = firstPoint {
            let radius = max(path.lineWidth / 2, 0.5)
            NSBezierPath(ovalIn: NSRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)).fill()
        } else {
            path.stroke()
        }
    }

    /// Stamps brush dabs: radial-falloff discs (concentric rings by
    /// hardness), textured sub-dabs already in the dab list, eraser as
    /// destination-out inside the cel's transparency layer.
    private func drawBrushStroke(
        _ stroke: TwoDStroke, layer: TwoDLayer, frame: Int,
        tint: Vec4?, opacity: Float
    ) {
        let rect = artboardRect
        let camera = document.camera(atFrame: frame)
        let zoomScale = 1 + (camera.zoom - 1) * layer.parallaxFactor
        let scale = rect.width / CGFloat(document.width) * CGFloat(zoomScale)
        let color = tint ?? document.look.graded(stroke.color)
        let erasing = stroke.isEraser && tint == nil
        NSGraphicsContext.saveGraphicsState()
        if erasing {
            NSGraphicsContext.current?.compositingOperation = .destinationOut
        }
        for dab in stroke.brushDabs() {
            guard let world = document.worldPoint(dab.center, onLayer: layer.id, atFrame: frame)
            else { continue }
            let center = viewPoint(world: world, layer: layer, frame: frame)
            let radius = max(CGFloat(dab.radius) * scale, 0.4)
            let alpha = CGFloat(dab.alpha * color.w * opacity)
            // Soft edge: outer rings carry less alpha as hardness drops.
            let rings: [(CGFloat, CGFloat)] = dab.hardness > 0.85
                ? [(1, 1)]
                : [(1, (1 - CGFloat(dab.hardness)) * 0.45),
                   (0.7, 0.75), (0.42, 1)]
            for (ringScale, ringAlpha) in rings {
                let r = radius * ringScale
                NSColor(
                    srgbRed: CGFloat(color.x), green: CGFloat(color.y),
                    blue: CGFloat(color.z), alpha: alpha * ringAlpha
                ).setFill()
                NSBezierPath(ovalIn: NSRect(
                    x: center.x - r, y: center.y - r,
                    width: r * 2, height: r * 2)).fill()
            }
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}

@MainActor
private final class TwoDExposureSheetView: NSView {
    var onSelect: ((Int, UUID?) -> Void)?
    var onAddCel: ((UUID, Int) -> Void)?
    var onDuplicateCel: ((UUID, Int) -> Void)?
    var onDeleteCel: ((UUID, Int) -> Void)?
    var onAdjustHold: ((UUID, Int, Int) -> Void)?
    var onSetSwitchChild: ((UUID, Int, UUID) -> Void)?
    var onRemoveSwitchKey: ((UUID, Int) -> Void)?
    var onSetCelRole: ((UUID, Int, TwoDCelRole?) -> Void)?

    var document = TwoDAnimationDocument() {
        didSet {
            guard document != oldValue else { return }
            rowsView.document = document
            needsDisplay = true
            needsLayout = true
        }
    }
    var showTimingChart = false {
        didSet {
            guard oldValue != showTimingChart else { return }
            rowsView.showTimingChart = showTimingChart
        }
    }
    var selectedLayerID: UUID? {
        didSet {
            rowsView.selectedLayerID = selectedLayerID
            if oldValue != selectedLayerID {
                pendingReveal = true
                needsLayout = true
            }
        }
    }
    var currentFrame = 0 {
        didSet {
            rowsView.currentFrame = currentFrame
            needsDisplay = true
        }
    }

    private let headerHeight: CGFloat = 26
    private let labelWidth: CGFloat = 124
    private let scrollView = NSScrollView()
    private let rowsView = TwoDExposureRowsView()
    private var pendingReveal = false

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true
        scrollView.backgroundColor = StudioTheme.panel
        rowsView.document = document
        rowsView.selectedLayerID = selectedLayerID
        rowsView.currentFrame = currentFrame
        rowsView.onSelect = { [weak self] frame, layerID in
            self?.onSelect?(frame, layerID)
        }
        rowsView.onAddCel = { [weak self] layerID, frame in
            self?.onAddCel?(layerID, frame)
        }
        rowsView.onDuplicateCel = { [weak self] layerID, frame in
            self?.onDuplicateCel?(layerID, frame)
        }
        rowsView.onDeleteCel = { [weak self] layerID, frame in
            self?.onDeleteCel?(layerID, frame)
        }
        rowsView.onAdjustHold = { [weak self] layerID, celFrame, delta in
            self?.onAdjustHold?(layerID, celFrame, delta)
        }
        rowsView.onSetSwitchChild = { [weak self] layerID, frame, childID in
            self?.onSetSwitchChild?(layerID, frame, childID)
        }
        rowsView.onRemoveSwitchKey = { [weak self] layerID, frame in
            self?.onRemoveSwitchKey?(layerID, frame)
        }
        rowsView.onSetCelRole = { [weak self] layerID, celFrame, role in
            self?.onSetCelRole?(layerID, celFrame, role)
        }
        scrollView.documentView = rowsView
        addSubview(scrollView)
        toolTip = "Click to select. Double-click a frame to add a cel. Drag a cel bar to change its hold. Right-click for add, duplicate, delete, hold or switch options."
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        let scrollHeight = max(bounds.height - headerHeight, 0)
        scrollView.frame = NSRect(x: 0, y: headerHeight, width: bounds.width, height: scrollHeight)
        let rowCount = max(document.flattenedLayers.count, 1)
        let contentHeight = max(CGFloat(rowCount) * rowsView.rowHeight, scrollView.contentSize.height)
        rowsView.frame = NSRect(x: 0, y: 0, width: scrollView.contentSize.width, height: contentHeight)
        if pendingReveal {
            pendingReveal = false
            revealSelectedRow()
        }
    }

    private func revealSelectedRow() {
        guard let selectedLayerID,
              let index = document.flattenedLayers.firstIndex(where: { $0.layer.id == selectedLayerID }) else { return }
        let rect = NSRect(
            x: 0,
            y: CGFloat(index) * rowsView.rowHeight,
            width: rowsView.bounds.width,
            height: rowsView.rowHeight
        )
        rowsView.scrollToVisible(rect)
    }

    private var metricsWidth: CGFloat {
        rowsView.bounds.width > 0 ? rowsView.bounds.width : bounds.width
    }

    override func draw(_ dirtyRect: NSRect) {
        StudioTheme.raised.setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: headerHeight).fill()
        StudioTheme.hairline.setFill()
        NSRect(x: 0, y: headerHeight - 1, width: bounds.width, height: 1).fill()
        StudioTheme.hairline.setFill()
        NSRect(x: labelWidth, y: 0, width: 1, height: bounds.height).fill()

        ("Exposure Sheet" as NSString).draw(
            at: NSPoint(x: 8, y: 7),
            withAttributes: [
                .font: NSFont.systemFont(ofSize: 10, weight: .semibold),
                .foregroundColor: StudioTheme.textSecondary,
            ]
        )

        let slot = rowsView.slotWidth(in: metricsWidth)
        let tickStep = max(1, Int(ceil(44 / max(slot, 0.001))))
        var frame = document.startFrame
        while frame <= document.endFrame {
            let x = rowsView.slotMinX(for: frame, in: metricsWidth)
            StudioTheme.textTertiary.setStroke()
            let tick = NSBezierPath()
            tick.move(to: NSPoint(x: x + 0.5, y: headerHeight - 6))
            tick.line(to: NSPoint(x: x + 0.5, y: headerHeight))
            tick.stroke()
            ("\(frame)" as NSString).draw(
                at: NSPoint(x: x + 2, y: 5),
                withAttributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .regular),
                    .foregroundColor: StudioTheme.textSecondary,
                ]
            )
            if document.endFrame - frame < tickStep { break }
            frame += tickStep
        }
        let clampedFrame = min(max(currentFrame, document.startFrame), document.endFrame)
        let playheadX = rowsView.slotCenterX(for: clampedFrame, in: metricsWidth)
        StudioTheme.accent.setStroke()
        let playhead = NSBezierPath()
        playhead.move(to: NSPoint(x: playheadX, y: 0))
        playhead.line(to: NSPoint(x: playheadX, y: headerHeight))
        playhead.lineWidth = 1.5
        playhead.stroke()
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard point.y <= headerHeight else { return }
        let width = metricsWidth
        let minX = rowsView.frameAreaMinX(in: width)
        if point.x >= minX {
            let slot = max(rowsView.slotWidth(in: width), 0.001)
            let raw = document.startFrame + Int((point.x - minX) / slot)
            let frame = min(max(raw, document.startFrame), document.endFrame)
            onSelect?(frame, selectedLayerID)
        } else {
            onSelect?(currentFrame, selectedLayerID)
        }
    }
}

@MainActor
private final class TwoDExposureRowsView: NSView {
    var document = TwoDAnimationDocument() {
        didSet {
            dragState = nil
            pendingDrag = nil
            needsDisplay = true
        }
    }
    var selectedLayerID: UUID? { didSet { needsDisplay = true } }
    var currentFrame = 0 { didSet { needsDisplay = true } }
    var onSelect: ((Int, UUID?) -> Void)?
    var onAddCel: ((UUID, Int) -> Void)?
    var onDuplicateCel: ((UUID, Int) -> Void)?
    var onDeleteCel: ((UUID, Int) -> Void)?
    var onAdjustHold: ((UUID, Int, Int) -> Void)?
    var onSetSwitchChild: ((UUID, Int, UUID) -> Void)?
    var onRemoveSwitchKey: ((UUID, Int) -> Void)?
    var onSetCelRole: ((UUID, Int, TwoDCelRole?) -> Void)?
    var showTimingChart = false { didSet { needsDisplay = true } }

    let labelWidth: CGFloat = 124
    let rowHeight: CGFloat = 22
    private let frameInset: CGFloat = 10

    private struct DragState {
        var layerID: UUID
        var celFrame: Int
        var startX: CGFloat
        var delta: Int
    }
    private var dragState: DragState?
    private var pendingDrag: DragState?
    private var contextLayerID: UUID?
    private var contextExposedFrame: Int?
    private var contextFrame = 0

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    private var entries: [(layer: TwoDLayer, depth: Int)] { document.flattenedLayers }
    private var frameCount: Int { max(document.endFrame - document.startFrame + 1, 1) }

    func frameAreaMinX(in width: CGFloat) -> CGFloat { labelWidth + frameInset }
    func frameAreaWidth(in width: CGFloat) -> CGFloat { max(width - frameAreaMinX(in: width) - frameInset, 1) }
    func slotWidth(in width: CGFloat) -> CGFloat { frameAreaWidth(in: width) / CGFloat(frameCount) }
    func slotMinX(for frame: Int, in width: CGFloat) -> CGFloat {
        frameAreaMinX(in: width) + CGFloat(frame - document.startFrame) * slotWidth(in: width)
    }
    func slotCenterX(for frame: Int, in width: CGFloat) -> CGFloat {
        slotMinX(for: frame, in: width) + slotWidth(in: width) / 2
    }

    override func draw(_ dirtyRect: NSRect) {
        StudioTheme.panel.setFill()
        bounds.fill()

        let layers = entries
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        let width = bounds.width
        let slot = slotWidth(in: width)
        let minX = frameAreaMinX(in: width)
        let maxX = minX + frameAreaWidth(in: width)

        for row in 0..<layers.count {
            let y = CGFloat(row) * rowHeight
            guard dirtyRect.intersects(NSRect(x: 0, y: y, width: width, height: rowHeight)) else { continue }
            let entry = layers[row]
            let layer = entry.layer
            if layer.id == selectedLayerID {
                StudioTheme.accentSoft.setFill()
                NSRect(x: 0, y: y, width: width, height: rowHeight).fill()
            }
            StudioTheme.hairline.setFill()
            NSRect(x: 0, y: y + rowHeight - 1, width: width, height: 1).fill()

            let indent = CGFloat(min(entry.depth, 3)) * 6
            let label = "\(layer.isVisible ? "●" : "○") \(layer.name)" as NSString
            label.draw(
                in: NSRect(x: 6 + indent, y: y + 4, width: labelWidth - 12 - indent, height: rowHeight - 6),
                withAttributes: [
                    .font: NSFont.systemFont(ofSize: 10, weight: layer.id == selectedLayerID ? .semibold : .regular),
                    .foregroundColor: layer.isVisible ? NSColor.labelColor : NSColor.secondaryLabelColor,
                    .paragraphStyle: paragraph,
                ]
            )

            let midY = y + rowHeight / 2
            if layer.kind == .switchGroup {
                let keys = layer.switchKeyframes.sorted { $0.frame < $1.frame }
                for (index, key) in keys.enumerated()
                    where (document.startFrame...document.endFrame).contains(key.frame) {
                    let startX = slotMinX(for: key.frame, in: width)
                    let nextFrame = index + 1 < keys.count
                        ? keys[index + 1].frame : document.endFrame + 1
                    let endX = min(slotMinX(for: nextFrame, in: width), maxX)
                    let alpha: CGFloat = layer.id == selectedLayerID ? 0.85 : 0.45
                    NSColor.systemPurple.withAlphaComponent(alpha).setFill()
                    NSRect(x: startX + 1, y: midY - 2,
                           width: max(endX - startX - 2, 2), height: 4).fill()
                    let cx = slotCenterX(for: key.frame, in: width)
                    let diamond = NSBezierPath()
                    diamond.move(to: NSPoint(x: cx, y: midY - 4))
                    diamond.line(to: NSPoint(x: cx + 4, y: midY))
                    diamond.line(to: NSPoint(x: cx, y: midY + 4))
                    diamond.line(to: NSPoint(x: cx - 4, y: midY))
                    diamond.close()
                    NSColor.systemPurple.setFill()
                    diamond.fill()
                }
            }
            let sortedCels = layer.cels.sorted { $0.frame < $1.frame }
            for cel in sortedCels where (document.startFrame...document.endFrame).contains(cel.frame) {
                let startX = slotMinX(for: cel.frame, in: width)
                let endFrame: Int
                if let nextFrame = sortedCels.first(where: { $0.frame > cel.frame })?.frame {
                    endFrame = nextFrame
                } else {
                    endFrame = document.endFrame + 1
                }
                let endX = min(slotMinX(for: endFrame, in: width), maxX)
                let barWidth = max(endX - startX - 2, 2)
                let alpha: CGFloat = layer.id == selectedLayerID ? 0.85 : 0.4
                StudioTheme.accent.withAlphaComponent(alpha).setFill()
                NSRect(x: startX + 1, y: midY - 2, width: barWidth, height: 4).fill()
                StudioTheme.accent.setFill()
                let dotSize = min(6, max(slot * 0.6, 3))
                NSBezierPath(
                    ovalIn: NSRect(
                        x: slotCenterX(for: cel.frame, in: width) - dotSize / 2,
                        y: midY - dotSize / 2,
                        width: dotSize,
                        height: dotSize
                    )
                ).fill()
                if let role = cel.role {
                    let attributes: [NSAttributedString.Key: Any] = [
                        .font: NSFont.monospacedSystemFont(ofSize: 9, weight: .bold),
                        .foregroundColor: role == .key ? NSColor.labelColor
                            : (role == .breakdown ? NSColor.systemTeal : NSColor.secondaryLabelColor),
                    ]
                    (role.symbol as NSString).draw(
                        at: NSPoint(x: startX + 3, y: y + 2),
                        withAttributes: attributes)
                }
            }

            // Timing chart overlay: spacing numbers between key cels
            // (or all cels when no keys are marked) on this layer.
            if showTimingChart, sortedCels.count >= 2 {
                let keyFrames = sortedCels.filter { $0.role == .key }.map(\.frame)
                let frames = keyFrames.count >= 2 ? keyFrames : sortedCels.map(\.frame)
                for pair in zip(frames, frames.dropFirst()) {
                    let start = pair.0, end = pair.1
                    guard end - start >= 2 else { continue }
                    let group = sortedCels.map(\.frame).filter { $0 >= start && $0 <= end }
                    guard let spacing = TwoDTimingChart.spacingText(frames: group),
                          slot * CGFloat(end - start) > 26 else { continue }
                    let midX = (slotCenterX(for: start, in: width) + slotCenterX(for: end, in: width)) / 2
                    let attributes: [NSAttributedString.Key: Any] = [
                        .font: NSFont.monospacedDigitSystemFont(ofSize: 8, weight: .regular),
                        .foregroundColor: StudioTheme.textSecondary,
                    ]
                    let pattern = TwoDTimingChart.patternName(
                        forGaps: TwoDTimingChart.gaps(frames: group))
                    let label = (pattern == "Slow in" || pattern == "Slow out")
                        ? "\(spacing) \(pattern!)" : spacing
                    let text = label as NSString
                    let size = text.size(withAttributes: attributes)
                    text.draw(
                        at: NSPoint(x: midX - size.width / 2, y: y + rowHeight - 11),
                        withAttributes: attributes)
                }
            }

            if let drag = dragState, drag.layerID == layer.id, drag.delta != 0,
               let celIndex = sortedCels.firstIndex(where: { $0.frame == drag.celFrame }) {
                let cel = sortedCels[celIndex]
                let startX = slotMinX(for: cel.frame, in: width)
                let baseEndFrame: Int
                if celIndex + 1 < sortedCels.count {
                    baseEndFrame = sortedCels[celIndex + 1].frame + drag.delta
                } else {
                    baseEndFrame = document.endFrame + drag.delta + 1
                }
                let endX = min(slotMinX(for: max(baseEndFrame, cel.frame + 1), in: width), maxX)
                StudioTheme.accent.withAlphaComponent(0.75).setFill()
                NSRect(x: startX + 1, y: midY - 3, width: max(endX - startX - 2, 2), height: 6).fill()
                NSColor.white.withAlphaComponent(0.9).setFill()
                NSRect(x: max(endX - 2, startX + 1), y: y + 3, width: 2, height: rowHeight - 6).fill()
            }

            for key in layer.transformKeyframes where (document.startFrame...document.endFrame).contains(key.frame) {
                let cx = slotCenterX(for: key.frame, in: width)
                NSColor.systemTeal.setFill()
                NSBezierPath(rect: NSRect(x: cx - 2, y: y + rowHeight - 8, width: 4, height: 4)).fill()
            }
        }

        if layers.isEmpty {
            ("No layers yet" as NSString).draw(
                at: NSPoint(x: labelWidth + frameInset, y: 8),
                withAttributes: [
                    .font: NSFont.systemFont(ofSize: 10, weight: .regular),
                    .foregroundColor: StudioTheme.textTertiary,
                ]
            )
        }

        let clampedFrame = min(max(currentFrame, document.startFrame), document.endFrame)
        let playheadX = slotCenterX(for: clampedFrame, in: width)
        StudioTheme.accent.withAlphaComponent(0.10).setFill()
        NSRect(x: playheadX - slot / 2, y: 0, width: max(slot, 1), height: bounds.height).fill()
        StudioTheme.accent.setStroke()
        let playhead = NSBezierPath()
        playhead.move(to: NSPoint(x: playheadX, y: 0))
        playhead.line(to: NSPoint(x: playheadX, y: bounds.height))
        playhead.lineWidth = 1.5
        playhead.stroke()
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        let layers = entries
        let row = Int(floor(point.y / rowHeight))
        guard row >= 0, row < layers.count else { return }
        let layerID = layers[row].layer.id
        let width = bounds.width
        let minX = frameAreaMinX(in: width)
        guard point.x >= minX else {
            onSelect?(currentFrame, layerID)
            return
        }
        let slot = max(slotWidth(in: width), 0.001)
        let raw = document.startFrame + Int(floor((point.x - minX) / slot))
        let frame = min(max(raw, document.startFrame), document.endFrame)
        onSelect?(frame, layerID)
        guard let layer = document.layers.first(where: { $0.id == layerID }) else { return }
        if layer.kind == .switchGroup { return }
        if event.clickCount >= 2 {
            if layer.cel(exactlyAtFrame: frame) == nil {
                onAddCel?(layerID, frame)
            }
            return
        }
        guard let exposed = layer.exposedCel(atFrame: frame) else { return }
        dragState = nil
        pendingDrag = DragState(layerID: layerID, celFrame: exposed.frame, startX: point.x, delta: 0)
    }

    override func mouseDragged(with event: NSEvent) {
        guard var pending = pendingDrag else { return }
        let point = convert(event.locationInWindow, from: nil)
        let slot = max(slotWidth(in: bounds.width), 0.001)
        let proposed = Int(((point.x - pending.startX) / slot).rounded())
        pending.delta = clampedHoldDelta(layerID: pending.layerID, celFrame: pending.celFrame, proposed: proposed)
        dragState = pending
        pendingDrag = pending
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            dragState = nil
            pendingDrag = nil
            needsDisplay = true
        }
        guard let drag = pendingDrag ?? dragState, drag.delta != 0 else { return }
        onAdjustHold?(drag.layerID, drag.celFrame, drag.delta)
    }

    private func clampedHoldDelta(layerID: UUID, celFrame: Int, proposed: Int) -> Int {
        guard let layerIndex = document.layers.firstIndex(where: { $0.id == layerID }) else { return 0 }
        let cels = document.layers[layerIndex].cels.sorted { $0.frame < $1.frame }
        guard let celIndex = cels.firstIndex(where: { $0.frame == celFrame }) else { return 0 }
        if celIndex + 1 == cels.count {
            let maxContentFrame = document.layers.reduce(document.startFrame) { current, layer in
                let celMax = layer.cels.map(\.frame).max() ?? current
                let keyMax = layer.transformKeyframes.map(\.frame).max() ?? current
                let switchMax = layer.switchKeyframes.map(\.frame).max() ?? current
                return max(current, celMax, keyMax, switchMax)
            }
            let minDelta = max(-(document.endFrame - celFrame), maxContentFrame - document.endFrame)
            let maxDelta = max(0, min(
                1_000_000 - (document.endFrame - document.startFrame),
                TwoDAnimationDocument.maximumFrame - document.endFrame
            ))
            return min(max(proposed, minDelta), maxDelta)
        }
        let nextFrame = cels[celIndex + 1].frame
        let exposure = nextFrame - celFrame
        let lastFrame = cels.last?.frame ?? celFrame
        let minDelta = -(exposure - 1)
        let maxDelta = max(0, document.endFrame - lastFrame)
        return min(max(proposed, minDelta), maxDelta)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        let layers = entries
        let row = Int(floor(point.y / rowHeight))
        guard row >= 0, row < layers.count else { return nil }
        let width = bounds.width
        let minX = frameAreaMinX(in: width)
        guard point.x >= minX else { return nil }
        let slot = max(slotWidth(in: width), 0.001)
        let raw = document.startFrame + Int(floor((point.x - minX) / slot))
        let frame = min(max(raw, document.startFrame), document.endFrame)
        let layer = layers[row].layer
        let exact = layer.cel(exactlyAtFrame: frame) != nil
        let exposed = layer.exposedCel(atFrame: frame)
        contextLayerID = layer.id
        contextFrame = frame
        contextExposedFrame = exposed?.frame

        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, enabled: Bool) {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
            entry.target = self
            entry.isEnabled = enabled
            menu.addItem(entry)
        }
        if layer.kind == .switchGroup {
            let children = document.switchChildren(of: layer.id)
            if !children.isEmpty {
                let selectedChild = document.switchChildID(forSwitch: layer.id, atFrame: frame)
                for child in children {
                    let item = NSMenuItem(
                        title: "Show \(child.name)",
                        action: #selector(contextShowSwitchChild(_:)),
                        keyEquivalent: ""
                    )
                    item.target = self
                    item.representedObject = child.id.uuidString
                    item.state = child.id == selectedChild ? .on : .off
                    menu.addItem(item)
                }
                menu.addItem(.separator())
                let hasKey = layer.switchKeyframes.contains { $0.frame == frame }
                add("Remove Switch Key at Frame \(frame)",
                    #selector(contextRemoveSwitchKey), enabled: hasKey)
                return menu
            }
        }
        add("New Cel at Frame \(frame)", #selector(contextNewCel), enabled: !exact)
        add("Duplicate Exposed Cel to Frame \(frame)", #selector(contextDuplicateCel), enabled: !exact && exposed != nil)
        add("Delete Cel at Frame \(frame)", #selector(contextDeleteCel), enabled: exact)
        menu.addItem(.separator())
        add("Hold +1 Frame", #selector(contextIncreaseHold), enabled: exposed != nil)
        add("Hold −1 Frame", #selector(contextDecreaseHold), enabled: exposed != nil)
        menu.addItem(.separator())
        func addMark(_ title: String, _ action: Selector, _ role: TwoDCelRole?) {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
            entry.target = self
            entry.isEnabled = exposed != nil
            entry.state = exposed?.role == role ? .on : .off
            menu.addItem(entry)
        }
        addMark(TwoDCelRole.key.menuTitle, #selector(contextMarkKey), .key)
        addMark(TwoDCelRole.breakdown.menuTitle, #selector(contextMarkBreakdown), .breakdown)
        addMark(TwoDCelRole.inbetween.menuTitle, #selector(contextMarkInbetween), .inbetween)
        addMark("Clear Pose Mark", #selector(contextClearPoseMark), nil)
        return menu
    }

    @objc private func contextMarkKey() { contextSetRole(.key) }
    @objc private func contextMarkBreakdown() { contextSetRole(.breakdown) }
    @objc private func contextMarkInbetween() { contextSetRole(.inbetween) }
    @objc private func contextClearPoseMark() { contextSetRole(nil) }

    private func contextSetRole(_ role: TwoDCelRole?) {
        guard let layerID = contextLayerID, let celFrame = contextExposedFrame else { return }
        onSelect?(contextFrame, layerID)
        onSetCelRole?(layerID, celFrame, role)
    }

    @objc private func contextNewCel() {
        guard let layerID = contextLayerID else { return }
        onSelect?(contextFrame, layerID)
        onAddCel?(layerID, contextFrame)
    }

    @objc private func contextDuplicateCel() {
        guard let layerID = contextLayerID else { return }
        onSelect?(contextFrame, layerID)
        onDuplicateCel?(layerID, contextFrame)
    }

    @objc private func contextDeleteCel() {
        guard let layerID = contextLayerID else { return }
        onSelect?(contextFrame, layerID)
        onDeleteCel?(layerID, contextFrame)
    }

    @objc private func contextShowSwitchChild(_ sender: NSMenuItem) {
        guard let layerID = contextLayerID,
              let raw = sender.representedObject as? String,
              let childID = UUID(uuidString: raw) else { return }
        onSelect?(contextFrame, layerID)
        onSetSwitchChild?(layerID, contextFrame, childID)
    }

    @objc private func contextRemoveSwitchKey() {
        guard let layerID = contextLayerID else { return }
        onSelect?(contextFrame, layerID)
        onRemoveSwitchKey?(layerID, contextFrame)
    }

    @objc private func contextIncreaseHold() {
        contextAdjustHold(by: 1)
    }

    @objc private func contextDecreaseHold() {
        contextAdjustHold(by: -1)
    }

    private func contextAdjustHold(by delta: Int) {
        guard let layerID = contextLayerID, let celFrame = contextExposedFrame else { return }
        onSelect?(contextFrame, layerID)
        onAdjustHold?(layerID, celFrame, delta)
    }

    override func keyDown(with event: NSEvent) {
        if (event.keyCode == 51 || event.keyCode == 117),
           let layerID = selectedLayerID,
           let layer = document.layers.first(where: { $0.id == layerID }),
           let exposed = layer.exposedCel(atFrame: currentFrame) {
            onDeleteCel?(layerID, exposed.frame)
            return
        }
        super.keyDown(with: event)
    }
}

@MainActor
private final class PanelDividerView: NSView {
    let isVertical: Bool
    var onBegin: (() -> Void)?
    var onDrag: ((CGFloat) -> Void)?
    private var startPoint = NSPoint.zero
    private var hovered = false { didSet { needsDisplay = true } }
    private var trackingArea: NSTrackingArea?

    init(vertical: Bool) {
        self.isVertical = vertical
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) { nil }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: isVertical ? .resizeLeftRight : .resizeUpDown)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }

    override func mouseDown(with event: NSEvent) {
        startPoint = event.locationInWindow
        onBegin?()
    }

    override func mouseDragged(with event: NSEvent) {
        let point = event.locationInWindow
        onDrag?(isVertical ? point.x - startPoint.x : point.y - startPoint.y)
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect: NSRect
        if isVertical {
            rect = NSRect(x: bounds.midX - 0.5, y: 4, width: 1, height: max(bounds.height - 8, 0))
        } else {
            rect = NSRect(x: 4, y: bounds.midY - 0.5, width: max(bounds.width - 8, 0), height: 1)
        }
        (hovered ? StudioTheme.accent : StudioTheme.hairline).setFill()
        rect.fill()
    }
}
#endif
