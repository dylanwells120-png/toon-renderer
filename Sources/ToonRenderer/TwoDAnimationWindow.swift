#if os(macOS)
import AppKit
import UniformTypeIdentifiers
import ToonCore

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
    private static let documentType = UTType(filenameExtension: "toon2d") ?? .json

    var hasUnsavedChanges: Bool { isDirty }

    private let window: NSWindow
    private let layerTable = NSTableView()
    private let layerScroll = NSScrollView()
    private let canvasView = TwoDCanvasView()
    private let exposureSheet = TwoDExposureSheetView()
    private let playButton = NSButton(title: "Play", target: nil, action: nil)
    private let frameField = NSTextField(string: "0")
    private let onionCheckbox = NSButton(checkboxWithTitle: "Onion Skin", target: nil, action: nil)
    private let brushWidthField = NSTextField(string: "4")
    private let colorWell = NSColorWell()
    private let transformFields: [String: NSTextField] = [
        "x": NSTextField(string: "0"),
        "y": NSTextField(string: "0"),
        "rotation": NSTextField(string: "0"),
        "scaleX": NSTextField(string: "1"),
        "scaleY": NSTextField(string: "1"),
        "pivotX": NSTextField(string: "0"),
        "pivotY": NSTextField(string: "0"),
    ]

    init(document: TwoDAnimationDocument = TwoDAnimationDocument(), documentURL: URL? = nil) {
        self.document = document
        self.documentURL = documentURL
        currentFrame = document.startFrame
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 850),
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
        window.makeKeyAndOrderFront(nil)
    }

    func startNewDocument() {
        guard confirmDiscardIfNeeded() else { return }
        stopPlayback()
        document = TwoDAnimationDocument()
        documentURL = nil
        selectedLayerID = nil
        currentFrame = document.startFrame
        isDirty = false
        updateViews()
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
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            document = try TwoDAnimationDocument.load(from: url)
            documentURL = url
            selectedLayerID = document.layers.first?.id
            currentFrame = document.startFrame
            isDirty = false
            updateViews()
        } catch {
            showError("Could Not Open 2D Animation", error.localizedDescription)
        }
    }

    @objc private func saveDocumentAction() {
        _ = saveDocument()
    }

    @discardableResult
    private func saveDocument() -> Bool {
        if documentURL == nil {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [Self.documentType]
            panel.nameFieldStringValue = "\(document.name).toon2d"
            guard panel.runModal() == .OK, let url = panel.url else { return false }
            documentURL = url.pathExtension.lowercased() == "toon2d"
                ? url
                : url.appendingPathExtension("toon2d")
        }
        guard let documentURL else { return false }
        do {
            try document.save(to: documentURL)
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

    @objc private func addDrawingLayer() {
        addLayer(kind: .drawing, parentID: nil)
    }

    @objc private func addCutoutLayer() {
        addLayer(kind: .cutout, parentID: nil)
    }

    @objc private func addChildLayer() {
        guard let selectedLayerID else {
            showError("No Parent Layer", "Select a layer before adding a child cutout.")
            return
        }
        addLayer(kind: .cutout, parentID: selectedLayerID)
    }

    private func addLayer(kind: TwoDLayerKind, parentID: UUID?) {
        let number = document.layers.filter { $0.kind == kind }.count + 1
        let name = kind == .drawing ? "Drawing \(number)" : "Cutout \(number)"
        guard let id = document.addLayer(name: name, kind: kind, parentID: parentID) else {
            showError("Could Not Add Layer", "The requested parent layer is not in this document.")
            return
        }
        selectedLayerID = id
        markChanged()
    }

    @objc private func addCel() {
        guard let selectedLayerID else {
            showError("No Layer Selected", "Add or select a layer before creating a cel.")
            return
        }
        guard let layerIndex = document.layers.firstIndex(where: { $0.id == selectedLayerID }) else { return }
        guard !document.layers[layerIndex].cels.contains(where: { $0.frame == currentFrame }) else {
            showError("Cel Already Exists", "This layer already has a cel at frame \(currentFrame).")
            return
        }
        guard document.setCel(TwoDCel(frame: currentFrame), forLayer: selectedLayerID) else {
            showError("Could Not Add Cel", "The selected frame is outside this document's frame range.")
            return
        }
        markChanged()
    }

    @objc private func removeLayer() {
        guard let selectedLayerID else { return }
        guard document.removeLeafLayer(selectedLayerID) else {
            showError("Layer Has Children", "Delete or reparent child layers before removing this layer.")
            return
        }
        self.selectedLayerID = document.layers.first?.id
        markChanged()
    }

    @objc private func toggleLayerVisibility() {
        guard let selectedLayerID,
              let index = document.layers.firstIndex(where: { $0.id == selectedLayerID }) else { return }
        document.layers[index].isVisible.toggle()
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
        guard document.setTransformKey(
            transform,
            forLayer: selectedLayerID,
            atFrame: currentFrame,
            interpolation: .linear
        ) else {
            showError("Invalid Transform", "Transform keys require finite values and non-zero scales.")
            return
        }
        markChanged()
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

    @objc private func togglePlayback() {
        if isPlaying {
            stopPlayback()
        } else {
            isPlaying = true
            playButton.title = "Pause"
            playTimer = Timer.scheduledTimer(withTimeInterval: 1 / document.fps, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.seek(to: self.currentFrame >= self.document.endFrame
                        ? self.document.startFrame
                        : self.currentFrame + 1)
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
        playTimer?.invalidate()
        playTimer = nil
        isPlaying = false
        playButton.title = "Play"
    }

    private func seek(to frame: Int) {
        currentFrame = min(max(frame, document.startFrame), document.endFrame)
        updateFrameControls()
        canvasView.currentFrame = currentFrame
        exposureSheet.currentFrame = currentFrame
        updateTransformFields()
    }

    private func markChanged() {
        isDirty = true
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
        canvasView.selectedLayerID = selectedLayerID
        canvasView.currentFrame = currentFrame
        canvasView.onionSkinEnabled = onionCheckbox.state == .on
        exposureSheet.document = document
        exposureSheet.selectedLayerID = selectedLayerID
        exposureSheet.currentFrame = currentFrame
        updateFrameControls()
        updateTransformFields()
        updateTitle()
    }

    private func updateFrameControls() {
        frameField.stringValue = String(currentFrame)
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

    private func buildWindow() {
        window.minSize = NSSize(width: 940, height: 660)
        let content = NSView()
        content.translatesAutoresizingMaskIntoConstraints = false
        window.contentView = content

        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 8
        root.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            root.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            root.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
            root.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
        ])

        let toolbar = NSStackView()
        toolbar.orientation = .vertical
        toolbar.alignment = .leading
        toolbar.spacing = 6
        toolbar.widthAnchor.constraint(equalTo: content.widthAnchor, constant: -24).isActive = true
        toolbar.addArrangedSubview(makeToolbarRow([
            makeButton("Open…", #selector(openDocument)),
            makeButton("Save", #selector(saveDocumentAction)),
            makeButton("+ Drawing", #selector(addDrawingLayer)),
            makeButton("+ Cutout", #selector(addCutoutLayer)),
            makeButton("+ Child", #selector(addChildLayer)),
            makeButton("+ Cel", #selector(addCel)),
            makeButton("Delete Layer", #selector(removeLayer)),
            makeButton("Show/Hide", #selector(toggleLayerVisibility)),
        ]))

        let playbackRow = makeToolbarRow([
            makeButton("‹", #selector(previousFrame)),
            playButton,
            makeButton("›", #selector(nextFrame)),
            labeledControl("Frame", frameField),
            onionCheckbox,
            labeledControl("Brush", brushWidthField),
            colorWell,
        ])
        toolbar.addArrangedSubview(playbackRow)
        toolbar.addArrangedSubview(makeToolbarRow([
            labeledControl("X", transformFields["x"]!),
            labeledControl("Y", transformFields["y"]!),
            labeledControl("Rot", transformFields["rotation"]!),
            labeledControl("SX", transformFields["scaleX"]!),
            labeledControl("SY", transformFields["scaleY"]!),
            labeledControl("PX", transformFields["pivotX"]!),
            labeledControl("PY", transformFields["pivotY"]!),
            makeButton("Set Transform Key", #selector(setTransformKey)),
        ]))
        frameField.target = self
        frameField.action = #selector(frameFieldChanged)
        frameField.alignment = .center
        frameField.widthAnchor.constraint(equalToConstant: 54).isActive = true
        brushWidthField.alignment = .center
        brushWidthField.widthAnchor.constraint(equalToConstant: 44).isActive = true
        brushWidthField.target = self
        brushWidthField.action = #selector(brushSettingsChanged)
        onionCheckbox.state = .on
        onionCheckbox.target = self
        onionCheckbox.action = #selector(onionSkinChanged)
        colorWell.color = .black
        colorWell.colorWellStyle = .minimal
        colorWell.widthAnchor.constraint(equalToConstant: 32).isActive = true
        colorWell.target = self
        colorWell.action = #selector(brushSettingsChanged)
        for field in transformFields.values {
            field.alignment = .center
            field.widthAnchor.constraint(equalToConstant: 48).isActive = true
        }
        playButton.target = self
        playButton.action = #selector(togglePlayback)
        playButton.bezelStyle = .rounded
        frameField.stringValue = String(currentFrame)

        root.addArrangedSubview(toolbar)

        let workspace = NSStackView()
        workspace.orientation = .horizontal
        workspace.alignment = .top
        workspace.spacing = 8
        workspace.translatesAutoresizingMaskIntoConstraints = false
        layerTable.headerView = nil
        layerTable.rowHeight = 24
        layerTable.delegate = self
        layerTable.dataSource = self
        let layerColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("layer"))
        layerColumn.width = 220
        layerTable.addTableColumn(layerColumn)
        layerTable.frame = NSRect(x: 0, y: 0, width: 230, height: 500)
        layerScroll.documentView = layerTable
        layerScroll.hasVerticalScroller = true
        layerScroll.borderType = .bezelBorder
        layerScroll.translatesAutoresizingMaskIntoConstraints = false
        layerScroll.widthAnchor.constraint(equalToConstant: 230).isActive = true
        workspace.addArrangedSubview(layerScroll)

        canvasView.translatesAutoresizingMaskIntoConstraints = false
        canvasView.widthAnchor.constraint(greaterThanOrEqualToConstant: 400).isActive = true
        canvasView.heightAnchor.constraint(greaterThanOrEqualToConstant: 500).isActive = true
        canvasView.setContentHuggingPriority(.defaultLow, for: .horizontal)
        canvasView.onionSkinEnabled = true
        canvasView.onStrokeFinished = { [weak self] stroke in
            guard let self, let layerID = self.selectedLayerID else { return }
            guard self.document.appendStroke(stroke, toLayer: layerID, atFrame: self.currentFrame) else {
                self.showError("Could Not Draw", "The selected layer or frame is not editable.")
                return
            }
            self.markChanged()
        }
        workspace.addArrangedSubview(canvasView)
        workspace.heightAnchor.constraint(greaterThanOrEqualToConstant: 500).isActive = true
        workspace.widthAnchor.constraint(equalTo: content.widthAnchor, constant: -24).isActive = true
        root.addArrangedSubview(workspace)

        let exposureScroll = NSScrollView()
        exposureScroll.hasHorizontalScroller = true
        exposureScroll.hasVerticalScroller = false
        exposureScroll.borderType = .bezelBorder
        exposureSheet.translatesAutoresizingMaskIntoConstraints = false
        exposureSheet.heightAnchor.constraint(equalToConstant: 88).isActive = true
        exposureSheet.frame = NSRect(x: 0, y: 0, width: 1000, height: 88)
        exposureSheet.onSeek = { [weak self] frame in self?.seek(to: frame) }
        exposureScroll.documentView = exposureSheet
        exposureScroll.widthAnchor.constraint(equalTo: content.widthAnchor, constant: -24).isActive = true
        root.addArrangedSubview(exposureScroll)

        root.setContentHuggingPriority(.defaultLow, for: .vertical)
        root.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        updateTitle()
    }

    @objc private func onionSkinChanged() {
        canvasView.onionSkinEnabled = onionCheckbox.state == .on
    }

    @objc private func brushSettingsChanged() {
        canvasView.brushColor = vec4(from: colorWell.color)
        guard let width = Float(brushWidthField.stringValue), width.isFinite, width > 0 else {
            showError("Invalid Brush Width", "Enter a positive finite brush width.")
            brushWidthField.stringValue = String(canvasView.brushWidth)
            return
        }
        canvasView.brushWidth = max(0.5, width)
    }

    private func vec4(from color: NSColor) -> Vec4 {
        guard let color = color.usingColorSpace(.sRGB) else { return Vec4(0, 0, 0, 1) }
        return Vec4(Float(color.redComponent), Float(color.greenComponent), Float(color.blueComponent), Float(color.alphaComponent))
    }

    private func makeButton(_ title: String, _ action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.bezelStyle = .rounded
        return button
    }

    private func makeToolbarRow(_ views: [NSView]) -> NSStackView {
        let row = NSStackView(views: views)
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 6
        return row
    }

    private func labeledControl(_ title: String, _ control: NSView) -> NSStackView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 3
        row.addArrangedSubview(NSTextField(labelWithString: title))
        row.addArrangedSubview(control)
        return row
    }
}

@MainActor
private final class TwoDCanvasView: NSView {
    var document = TwoDAnimationDocument() { didSet { needsDisplay = true } }
    var selectedLayerID: UUID? { didSet { needsDisplay = true } }
    var currentFrame = 0 { didSet { needsDisplay = true } }
    var onionSkinEnabled = true { didSet { needsDisplay = true } }
    var brushColor = Vec4(0, 0, 0, 1)
    var brushWidth: Float = 4
    var onStrokeFinished: ((TwoDStroke) -> Void)?
    private var activePoints: [TwoDPoint] = []

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(calibratedWhite: 0.13, alpha: 1).setFill()
        bounds.fill()
        let rect = artboardRect
        NSColor(srgbRed: CGFloat(document.backgroundColor.x),
                green: CGFloat(document.backgroundColor.y),
                blue: CGFloat(document.backgroundColor.z),
                alpha: CGFloat(document.backgroundColor.w)).setFill()
        rect.fill()
        NSColor(calibratedWhite: 0.55, alpha: 1).setStroke()
        NSBezierPath(rect: rect).stroke()

        guard rect.width > 0, rect.height > 0 else { return }
        if onionSkinEnabled, let selectedLayerID,
           let selected = document.layers.first(where: { $0.id == selectedLayerID }) {
            let cels = selected.cels.sorted { $0.frame < $1.frame }
            if let previous = cels.last(where: { $0.frame < currentFrame }) {
                drawCel(previous, layer: selected, frame: previous.frame, tint: Vec4(0.2, 0.8, 1, 0.32))
            }
            if let next = cels.first(where: { $0.frame > currentFrame }) {
                drawCel(next, layer: selected, frame: next.frame, tint: Vec4(1, 0.3, 0.5, 0.3))
            }
        }

        for entry in document.flattenedLayers {
            guard isEffectivelyVisible(entry.layer.id),
                  let layer = document.layers.first(where: { $0.id == entry.layer.id }),
                  let cel = layer.exposedCel(atFrame: currentFrame) else { continue }
            drawCel(cel, layer: layer, frame: currentFrame, tint: nil)
        }

        if let selectedLayerID, !activePoints.isEmpty,
           let layer = document.layers.first(where: { $0.id == selectedLayerID }) {
            drawStroke(
                TwoDStroke(points: activePoints, color: brushColor, width: brushWidth),
                layer: layer,
                frame: currentFrame,
                tint: nil,
                opacity: effectiveOpacity(for: layer.id)
            )
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard let point = localStagePoint(from: event), selectedLayerID != nil else { return }
        activePoints = [point]
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard !activePoints.isEmpty, let point = localStagePoint(from: event) else { return }
        activePoints.append(point)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard !activePoints.isEmpty else { return }
        if let point = localStagePoint(from: event) {
            activePoints.append(point)
        }
        onStrokeFinished?(TwoDStroke(points: activePoints, color: brushColor, width: brushWidth))
        activePoints = []
        needsDisplay = true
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
        let worldPoint = TwoDPoint(
            Float((location.x - rect.minX) / rect.width) * Float(document.width),
            Float((location.y - rect.minY) / rect.height) * Float(document.height)
        )
        guard let selectedLayerID else { return worldPoint }
        return document.localPoint(worldPoint, fromLayer: selectedLayerID, atFrame: currentFrame)
    }

    private func isEffectivelyVisible(_ id: UUID) -> Bool {
        guard let layer = document.layers.first(where: { $0.id == id }), layer.isVisible else { return false }
        guard let parentID = layer.parentID else { return true }
        return isEffectivelyVisible(parentID)
    }

    private func effectiveOpacity(for id: UUID) -> Float {
        guard let layer = document.layers.first(where: { $0.id == id }) else { return 0 }
        guard let parentID = layer.parentID else { return layer.opacity }
        return layer.opacity * effectiveOpacity(for: parentID)
    }

    private func drawCel(_ cel: TwoDCel, layer: TwoDLayer, frame: Int, tint: Vec4?) {
        let opacity = effectiveOpacity(for: layer.id)
        for stroke in cel.strokes {
            drawStroke(stroke, layer: layer, frame: frame, tint: tint, opacity: opacity)
        }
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
        let color = tint ?? Vec4(stroke.color.x, stroke.color.y, stroke.color.z, stroke.color.w)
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
        path.lineWidth = max(CGFloat(stroke.width) * rect.width / CGFloat(document.width), 0.5)
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        var firstPoint: NSPoint?
        for (index, point) in stroke.points.enumerated() {
            guard let world = document.worldPoint(point, onLayer: layer.id, atFrame: frame) else { continue }
            let mapped = NSPoint(
                x: rect.minX + CGFloat(world.x) / CGFloat(document.width) * rect.width,
                y: rect.minY + CGFloat(world.y) / CGFloat(document.height) * rect.height
            )
            if index == 0 {
                firstPoint = mapped
                path.move(to: mapped)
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
}

@MainActor
private final class TwoDExposureSheetView: NSView {
    var document = TwoDAnimationDocument() { didSet { needsDisplay = true } }
    var selectedLayerID: UUID? { didSet { needsDisplay = true } }
    var currentFrame = 0 { didSet { needsDisplay = true } }
    var onSeek: ((Int) -> Void)?

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(calibratedWhite: 0.16, alpha: 1).setFill()
        bounds.fill()
        let ruler = NSRect(x: 12, y: 26, width: max(bounds.width - 24, 1), height: 1)
        NSColor(calibratedWhite: 0.38, alpha: 1).setFill()
        ruler.fill()
        let label = "Exposure Sheet — \(document.startFrame) to \(document.endFrame)" as NSString
        label.draw(at: NSPoint(x: 12, y: 7), withAttributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.secondaryLabelColor,
        ])
        guard let layer = document.layers.first(where: { $0.id == selectedLayerID }) else { return }
        let frameCount = document.endFrame - document.startFrame
        let span = max(frameCount, 1)
        let inset: CGFloat = 16
        let usableWidth = max(bounds.width - inset * 2, 1)
        let tickCount = max(Int(usableWidth / 80), 1)
        let tickStep = max(1, (frameCount + tickCount - 1) / tickCount)
        var frame = document.startFrame
        while frame <= document.endFrame {
            let x = inset + CGFloat(frame - document.startFrame) / CGFloat(span) * usableWidth
            if frame == document.startFrame || frame == document.endFrame
                || (frame - document.startFrame) % tickStep == 0 {
                NSColor(calibratedWhite: 0.36, alpha: 1).setStroke()
                let tick = NSBezierPath()
                tick.move(to: NSPoint(x: x, y: 27))
                tick.line(to: NSPoint(x: x, y: 39))
                tick.stroke()
                ("\(frame)" as NSString).draw(at: NSPoint(x: x + 2, y: 30), withAttributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .regular),
                    .foregroundColor: NSColor.secondaryLabelColor,
                ])
            }
            if document.endFrame - frame < tickStep { break }
            frame += tickStep
        }
        for cel in layer.cels {
            let x = inset + CGFloat(cel.frame - document.startFrame) / CGFloat(span) * usableWidth
            NSColor.systemOrange.setFill()
            NSBezierPath(ovalIn: NSRect(x: x - 4, y: 52, width: 8, height: 8)).fill()
        }
        for key in layer.transformKeyframes {
            let x = inset + CGFloat(key.frame - document.startFrame) / CGFloat(span) * usableWidth
            NSColor.systemTeal.setFill()
            NSBezierPath(rect: NSRect(x: x - 3, y: 64, width: 6, height: 6)).fill()
        }
        let currentX = inset + CGFloat(currentFrame - document.startFrame) / CGFloat(span) * usableWidth
        NSColor.systemYellow.setStroke()
        let playhead = NSBezierPath()
        playhead.move(to: NSPoint(x: currentX, y: 22))
        playhead.line(to: NSPoint(x: currentX, y: bounds.height - 4))
        playhead.lineWidth = 2
        playhead.stroke()
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let inset: CGFloat = 16
        let usableWidth = max(bounds.width - inset * 2, 1)
        let t = min(max((point.x - inset) / usableWidth, 0), 1)
        let requestedFrame = Int(
            (Double(document.startFrame) + Double(t) * Double(max(document.endFrame - document.startFrame, 0))).rounded()
        )
        onSeek?(requestedFrame)
    }
}
#endif
