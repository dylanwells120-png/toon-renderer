#if os(macOS)
import AppKit
import ToonCore
import ToonMetal

/// Dedicated Shaders window: stack 2D anime shaders on the whole frame or
/// the selected 2D layer. Entries can be added, removed, reordered and
/// toggled; the selected entry has its own controls and a live preview
/// rendered through the same Metal look pipeline as export.
@MainActor
final class ShadersWindow: NSObject, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
    struct Context {
        var document: TwoDAnimationDocument
        var documentURL: URL?
        var selectedLayerID: UUID?
        var currentFrame: Int
    }

    /// Reads the open 2D document and selection from the main window.
    var contextProvider: (() -> Context?)?
    /// Applies an edited document. `undoBase` non-nil records one undo
    /// step; nil means "same gesture as the previous change".
    var applyDocument: ((TwoDAnimationDocument, TwoDAnimationDocument?) -> Void)?

    private var window: NSWindow?
    private let targetPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let kindPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let stackTable = NSTableView()
    private let stackScroll = NSScrollView()
    private let previewView = NSImageView()
    private let previewLabel = NSTextField(labelWithString: "")
    private let emptyLabel = NSTextField(labelWithString: "No shaders in this stack yet. Pick a shader above and click Add.")
    private let detailTitle = NSTextField(labelWithString: "No shader selected")
    private let detailSummary = NSTextField(wrappingLabelWithString: "")
    private let enableCheckbox = NSButton(checkboxWithTitle: "Enabled", target: nil, action: nil)
    private let colorWell = NSColorWell()
    private let detailStack = NSStackView()
    private var sliders: [(key: String, slider: NSSlider, value: NSTextField)] = []
    private var removeButton: NSButton?
    private var upButton: NSButton?
    private var downButton: NSButton?
    private var clearButton: NSButton?
    private let presetPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private var presetButton: NSButton?
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private var previewTimer: Timer?
    private var isApplyingOwnEdit = false

    /// True when the stack targets the selected layer instead of the frame.
    private var targetIsLayer = false
    private var selectedShaderID: UUID?
    private var isUpdatingControls = false
    private static let newShaderTitle = "New Shader…"
    private let texturePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    /// Shown for custom shaders only.
    private var customViews: [NSView] = []
    private let editor = ShaderEditorWindow()
    private var gestureBase: TwoDAnimationDocument?
    private var gestureTimer: Timer?
    private let imageCache = TwoDImageCache()

    var isVisible: Bool { window?.isVisible == true }

    // MARK: Lifecycle

    func show() {
        if window == nil { buildWindow() }
        if let window { Self.clampToScreen(window) }
        refresh()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        endGesture()
        previewTimer?.invalidate()
        previewTimer = nil
        // Keep the window and its controls alive: rebuilding used to
        // re-add table columns and duplicate every slider on reopen.
    }

    /// Keeps the whole window inside the screen's visible frame
    /// (menu bar / Dock excluded), shrinking it when the display is
    /// smaller than the window.
    static func clampToScreen(_ window: NSWindow) {
        let screen = window.screen ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        var frame = window.frame
        frame.size.width = min(frame.width, visible.width)
        frame.size.height = min(frame.height, visible.height)
        frame.origin.x = min(max(frame.origin.x, visible.minX),
                             visible.maxX - frame.width)
        frame.origin.y = min(max(frame.origin.y, visible.minY),
                             visible.maxY - frame.height)
        if frame != window.frame { window.setFrame(frame, display: true) }
    }

    private func context() -> Context? { contextProvider?() }

    private func targetLayerID(_ context: Context) -> UUID? {
        targetIsLayer ? context.selectedLayerID : nil
    }

    // MARK: Layout

    private func buildWindow() {
        let visible = NSScreen.main?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let size = NSSize(
            width: min(620, max(visible.width - 32, 360)),
            height: min(760, max(visible.height - 32, 420)))
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered, defer: false)
        window.title = "Shaders"
        StudioTheme.apply(to: window)
        window.minSize = NSSize(width: 400, height: 460)
        window.maxSize = NSSize(width: visible.width, height: visible.height)
        window.setFrameAutosaveName("ToonStudio.ShadersWindow")
        window.center()
        Self.clampToScreen(window)
        window.delegate = self
        window.isReleasedWhenClosed = false
        self.window = window

        let intro = NSTextField(wrappingLabelWithString:
            "Stack 2D anime shaders on the whole frame or the selected layer. "
            + "They run in Metal in the look pipeline and apply in the canvas "
            + "preview, PNG renders and movie export.")
        intro.font = StudioTheme.bodyFont
        intro.textColor = StudioTheme.textSecondary

        StudioTheme.stylePopup(targetPopup)
        targetPopup.target = self
        targetPopup.action = #selector(targetChanged)

        let targetRow = StudioTheme.row([
            StudioTheme.fieldLabel("Apply to"), targetPopup,
        ])
        targetRow.setHuggingPriority(.required, for: .horizontal)

        // Preview
        previewView.imageScaling = .scaleProportionallyUpOrDown
        previewView.wantsLayer = true
        previewView.layer?.backgroundColor = StudioTheme.background.cgColor
        previewView.layer?.cornerRadius = 6
        previewView.layer?.borderColor = StudioTheme.hairline.cgColor
        previewView.layer?.borderWidth = 1
        previewView.translatesAutoresizingMaskIntoConstraints = false
        previewView.setContentHuggingPriority(.defaultLow, for: .horizontal)
        NSLayoutConstraint.activate([
            previewView.heightAnchor.constraint(equalToConstant: 220),
            previewView.widthAnchor.constraint(greaterThanOrEqualToConstant: 240),
        ])
        previewLabel.font = StudioTheme.caption( "").font
        previewLabel.textColor = StudioTheme.textTertiary
        previewLabel.lineBreakMode = .byTruncatingTail
        let previewStack = NSStackView(views: [previewView, previewLabel])
        previewStack.orientation = .vertical
        previewStack.alignment = .leading
        previewStack.spacing = StudioTheme.spacingXS
        previewStack.distribution = .fill

        // Stack editor
        StudioTheme.stylePopup(kindPopup)
        kindPopup.removeAllItems()
        kindPopup.addItems(withTitles: TwoDShaderKind.builtIn.map(\.displayName))
        kindPopup.menu?.addItem(.separator())
        kindPopup.addItems(withTitles: TwoDShaderTemplate.kestrel.map(\.name))
        kindPopup.menu?.addItem(.separator())
        kindPopup.addItem(withTitle: Self.newShaderTitle)
        kindPopup.selectItem(at: 0)
        kindPopup.toolTip = "Shader to add to the current stack"

        let addButton = ThemedButton(title: "Add Shader", target: self, action: #selector(addShader))
        StudioTheme.style(addButton, as: .primary)
        let clearButton = ThemedButton(title: "Clear Stack", target: self, action: #selector(clearStack))
        StudioTheme.style(clearButton, as: .secondary)
        self.clearButton = clearButton
        let addRow = StudioTheme.row([kindPopup, addButton, clearButton])
        kindPopup.widthAnchor.constraint(greaterThanOrEqualToConstant: 150).isActive = true
        kindPopup.setContentHuggingPriority(.defaultLow, for: .horizontal)

        StudioTheme.stylePopup(presetPopup)
        presetPopup.removeAllItems()
        presetPopup.addItems(withTitles: TwoDShaderPreset.all.map(\.name))
        presetPopup.toolTip = "Preset stack to apply to the current target"
        let presetButton = ThemedButton(
            title: "Apply Preset", target: self, action: #selector(applyPreset))
        StudioTheme.style(presetButton, as: .secondary)
        presetButton.toolTip = "Replace this stack with the preset (undoable)"
        self.presetButton = presetButton
        let presetRow = StudioTheme.row([presetPopup, presetButton])
        presetPopup.widthAnchor.constraint(greaterThanOrEqualToConstant: 150).isActive = true
        presetPopup.setContentHuggingPriority(.defaultLow, for: .horizontal)

        stackTable.headerView = nil
        stackTable.delegate = self
        stackTable.dataSource = self
        stackTable.allowsMultipleSelection = false
        stackTable.rowHeight = 26
        let onColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("on"))
        onColumn.width = 36
        let nameColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("shader"))
        nameColumn.width = 300
        nameColumn.minWidth = 120
        nameColumn.resizingMask = .autoresizingMask
        stackTable.addTableColumn(onColumn)
        stackTable.addTableColumn(nameColumn)
        stackScroll.documentView = stackTable
        StudioTheme.styleTable(stackTable, in: stackScroll)
        stackScroll.heightAnchor.constraint(equalToConstant: 132).isActive = true

        let upButton = ThemedButton(title: "Move Up", target: self, action: #selector(moveUp))
        StudioTheme.style(upButton, as: .secondary)
        self.upButton = upButton
        let downButton = ThemedButton(title: "Move Down", target: self, action: #selector(moveDown))
        StudioTheme.style(downButton, as: .secondary)
        self.downButton = downButton
        let removeButton = ThemedButton(title: "Remove", target: self, action: #selector(removeShader))
        StudioTheme.style(removeButton, as: .secondary)
        self.removeButton = removeButton
        let reorderRow = StudioTheme.row([upButton, downButton, removeButton])
        emptyLabel.font = StudioTheme.caption("").font
        emptyLabel.textColor = StudioTheme.textTertiary

        let stackContent = NSStackView(views: [addRow, presetRow, stackScroll, reorderRow, emptyLabel])
        stackContent.orientation = .vertical
        stackContent.alignment = .leading
        stackContent.spacing = StudioTheme.spacingS
        let stackCard = StudioTheme.sectionCard(title: "Shader Stack", content: stackContent)

        // Selected shader controls
        detailTitle.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        detailTitle.textColor = StudioTheme.textPrimary
        detailSummary.font = StudioTheme.caption("").font
        detailSummary.textColor = StudioTheme.textSecondary
        detailSummary.maximumNumberOfLines = 3
        detailSummary.preferredMaxLayoutWidth = 480
        StudioTheme.styleCheckbox(enableCheckbox)
        enableCheckbox.target = self
        enableCheckbox.action = #selector(toggleEnabled)

        detailStack.orientation = .vertical
        detailStack.alignment = .leading
        detailStack.spacing = StudioTheme.spacingS
        detailStack.addArrangedSubview(detailTitle)
        detailStack.addArrangedSubview(detailSummary)
        detailStack.addArrangedSubview(enableCheckbox)
        for (key, title) in [
            ("strength", "Strength"), ("threshold", "Threshold"),
            ("density", "Density"), ("direction", "Direction"),
        ] {
            let slider = NSSlider(value: 0.5, minValue: 0, maxValue: 1, target: self, action: #selector(sliderChanged(_:)))
            slider.isContinuous = true
            StudioTheme.styleSlider(slider)
            slider.widthAnchor.constraint(greaterThanOrEqualToConstant: 140).isActive = true
            slider.setContentHuggingPriority(.defaultLow, for: .horizontal)
            slider.tag = sliders.count
            let value = NSTextField(labelWithString: "")
            value.font = StudioTheme.monoFont
            value.textColor = StudioTheme.textSecondary
            value.alignment = .right
            value.widthAnchor.constraint(equalToConstant: 54).isActive = true
            sliders.append((key, slider, value))
            detailStack.addArrangedSubview(StudioTheme.row([
                StudioTheme.fieldLabel(title), slider, value,
            ]))
        }
        TextureMenu.fill(texturePopup, leading: [("None", "")])
        StudioTheme.stylePopup(texturePopup)
        texturePopup.target = self
        texturePopup.action = #selector(textureChanged)
        texturePopup.setAccessibilityLabel("Texture")
        let textureRow = StudioTheme.row([StudioTheme.fieldLabel("Texture"), texturePopup])
        let editButton = ThemedButton(title: "Edit Shader…", target: self, action: #selector(editShader))
        StudioTheme.style(editButton, as: .secondary)
        editButton.toolTip = "Open this shader's code in the shader editor"
        detailStack.addArrangedSubview(textureRow)
        detailStack.addArrangedSubview(editButton)
        customViews = [textureRow, editButton]
        colorWell.color = .black
        colorWell.target = self
        colorWell.action = #selector(colorChanged)
        colorWell.toolTip = "Ink or tint color for this shader"
        detailStack.addArrangedSubview(StudioTheme.row([
            StudioTheme.fieldLabel("Color"), colorWell,
        ]))
        let detailCard = StudioTheme.sectionCard(title: "Shader Controls", content: detailStack)

        statusLabel.font = StudioTheme.caption("").font
        statusLabel.textColor = StudioTheme.textSecondary
        statusLabel.isHidden = true
        let root = NSStackView(views: [
            intro, targetRow, previewStack, stackCard, detailCard, statusLabel,
        ])
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = StudioTheme.spacingM
        root.translatesAutoresizingMaskIntoConstraints = false
        // Scrollable content: the controls are taller than small
        // displays, so nothing may be cut off below the screen.
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        let content = TopDownView()
        content.wantsLayer = true
        content.layer?.backgroundColor = StudioTheme.background.cgColor
        content.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(root)
        scroll.documentView = content
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            root.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            root.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            root.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16),
            content.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
        ])
        window.contentView = scroll
    }

    /// Opens scrolled to the top instead of the bottom.
    private final class TopDownView: NSView {
        override var isFlipped: Bool { true }
    }

    // MARK: Refresh

    /// Reloads the stack, controls and live preview from the open document.
    func refresh() {
        guard window != nil else { return }
        if isApplyingOwnEdit { schedulePreview(); return }
        guard let context = context() else {
            statusLabel.stringValue =
                "Open a 2D scene to edit its shader stacks."
            statusLabel.isHidden = false
            previewView.image = nil
            return
        }
        isUpdatingControls = true
        defer { isUpdatingControls = false }

        let selectedLayer = context.selectedLayerID.flatMap { id in
            context.document.layers.first { $0.id == id }
        }
        if targetIsLayer, selectedLayer == nil { targetIsLayer = false }
        targetPopup.removeAllItems()
        targetPopup.addItem(withTitle: "Whole Frame")
        if let selectedLayer {
            targetPopup.addItem(withTitle: "Selected Layer: \(selectedLayer.name)")
        }
        targetPopup.selectItem(at: targetIsLayer ? 1 : 0)

        let layerID = targetLayerID(context)
        let stack = context.document.shaderStack(forLayer: layerID)
        if let selectedShaderID, !stack.contains(where: { $0.id == selectedShaderID }) {
            self.selectedShaderID = stack.first?.id
        }
        if selectedShaderID == nil { selectedShaderID = stack.first?.id }
        stackTable.reloadData()
        if let selectedShaderID,
           let index = stack.firstIndex(where: { $0.id == selectedShaderID }) {
            stackTable.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        } else {
            stackTable.deselectAll(nil)
        }
        emptyLabel.isHidden = !stack.isEmpty

        let custom = stack.first { $0.id == selectedShaderID && $0.kind == .custom }
        for view in customViews { view.isHidden = custom == nil }
        if let custom { TextureMenu.select(custom.texture ?? "", in: texturePopup) }
        editor.refresh()

        let empty = stack.isEmpty
        enableCheckbox.isEnabled = !empty
        colorWell.isEnabled = !empty
        for entry in sliders { entry.slider.isEnabled = !empty }
        removeButton?.isEnabled = !empty
        clearButton?.isEnabled = !empty
        let selectedIndex = selectedShaderID.flatMap { id in
            stack.firstIndex(where: { $0.id == id })
        }
        upButton?.isEnabled = selectedIndex.map { $0 > 0 } ?? false
        downButton?.isEnabled = selectedIndex.map { $0 < stack.count - 1 } ?? false

        if let id = selectedShaderID,
           let entry = stack.first(where: { $0.id == id }) {
            detailTitle.stringValue = "\(selectedIndex.map { $0 + 1 } ?? 1). \(entry.displayName)"
            detailSummary.stringValue = entry.summary
            enableCheckbox.state = entry.isEnabled ? .on : .off
            for entrySlider in sliders {
                let slider = entrySlider.slider
                switch entrySlider.key {
                case "strength":
                    slider.minValue = 0; slider.maxValue = 1
                    slider.doubleValue = Double(entry.parameters.strength)
                    entrySlider.value.stringValue = String(
                        format: "%.2f", entry.parameters.strength)
                case "threshold":
                    slider.minValue = 0; slider.maxValue = 1
                    slider.doubleValue = Double(entry.parameters.threshold)
                    entrySlider.value.stringValue = String(
                        format: "%.2f", entry.parameters.threshold)
                case "density":
                    slider.minValue = 0; slider.maxValue = 1
                    slider.doubleValue = Double(entry.parameters.density)
                    entrySlider.value.stringValue = String(
                        format: "%.2f", entry.parameters.density)
                case "direction":
                    slider.minValue = -180; slider.maxValue = 180
                    slider.doubleValue = Double(entry.parameters.direction)
                    entrySlider.value.stringValue = String(
                        format: "%.0f°", entry.parameters.direction)
                default:
                    break
                }
            }
            colorWell.color = NSColor(
                srgbRed: CGFloat(entry.parameters.color.x),
                green: CGFloat(entry.parameters.color.y),
                blue: CGFloat(entry.parameters.color.z),
                alpha: 1)
        } else {
            detailTitle.stringValue = "No shader selected"
            detailSummary.stringValue = empty
                ? "Add a shader to this stack to see its controls."
                : "Select a shader in the stack to edit its controls."
            enableCheckbox.state = .off
        }

        let targetName = layerID.flatMap { id in
            context.document.layers.first { $0.id == id }?.name
        }.map { "Layer: \($0)" } ?? "Whole Frame"
        previewLabel.stringValue = "Live preview — frame \(context.currentFrame), \(targetName)"
        if let error = TwoDShaderPipeline.lastError, context.document.hasEnabledShaders {
            statusLabel.stringValue = error
            statusLabel.isHidden = false
        } else {
            statusLabel.isHidden = true
        }
        schedulePreview()
    }

    /// Coalesces preview renders: slider drags and document refreshes
    /// used to re-render synchronously on every tick.
    private func schedulePreview() {
        previewTimer?.invalidate()
        previewTimer = Timer.scheduledTimer(
            withTimeInterval: 0.08, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.renderPreview() }
        }
    }

    private func renderPreview() {
        guard let context = context() else { return }
        let width = max(64, min(context.document.width, 440))
        let scale = Double(width) / Double(max(context.document.width, 1))
        let height = max(36, Int((Double(context.document.height) * scale).rounded()))
        let directory = context.documentURL?.deletingLastPathComponent()
        let image = TwoDLookMedia.renderFrame(
            document: context.document, frame: context.currentFrame,
            width: width, height: height, documentDirectory: directory,
            cache: imageCache, performance: TwoDPerformanceStore.settings)
        if let image {
            previewView.image = NSImage(
                cgImage: image,
                size: NSSize(width: image.width, height: image.height))
        } else {
            previewView.image = nil
            statusLabel.stringValue = TwoDShaderPipeline.lastError
                ?? "Preview could not render this frame."
            statusLabel.isHidden = false
        }
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int {
        guard let context = context() else { return 0 }
        return context.document.shaderStack(forLayer: targetLayerID(context)).count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let context = context() else { return nil }
        let layerID = targetLayerID(context)
        let stack = context.document.shaderStack(forLayer: layerID)
        guard stack.indices.contains(row), let column = tableColumn else { return nil }
        let entry = stack[row]
        if column.identifier.rawValue == "on" {
            let checkbox = NSButton(checkboxWithTitle: "", target: self, action: #selector(cellToggled(_:)))
            checkbox.tag = row
            checkbox.state = entry.isEnabled ? .on : .off
            StudioTheme.styleCheckbox(checkbox)
            checkbox.toolTip = entry.isEnabled ? "Disable this shader" : "Enable this shader"
            return checkbox
        }
        let label = NSTextField(labelWithString: "\(row + 1). \(entry.displayName)")
        label.font = StudioTheme.bodyFont
        label.textColor = entry.isEnabled ? StudioTheme.textPrimary : StudioTheme.textTertiary
        label.lineBreakMode = .byTruncatingTail
        return label
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isUpdatingControls else { return }
        guard let context = context() else { return }
        let stack = context.document.shaderStack(forLayer: targetLayerID(context))
        let row = stackTable.selectedRow
        selectedShaderID = stack.indices.contains(row) ? stack[row].id : nil
        endGesture()
        refresh()
    }

    // MARK: Actions

    @objc private func targetChanged() {
        targetIsLayer = targetPopup.indexOfSelectedItem == 1
        selectedShaderID = nil
        endGesture()
        refresh()
    }

    @objc private func addShader() {
        guard let context = context() else { return }
        let title = kindPopup.titleOfSelectedItem ?? ""
        let isNew = title == Self.newShaderTitle
        let template = isNew ? TwoDShaderTemplate.starter
            : TwoDShaderTemplate.kestrel.first { $0.name == title }
        guard let entry = template?.makeEntry()
            ?? TwoDShaderKind.builtIn.first(where: { $0.displayName == title }).map({ TwoDShaderEntry(kind: $0) })
        else { return }
        var document = context.document
        let layerID = targetLayerID(context)
        guard let id = document.addShader(entry, forLayer: layerID) else {
            statusLabel.stringValue =
                "Could not add shader — the stack is full (\(TwoDAnimationDocument.maximumShaderCount) max) or the layer is gone."
            statusLabel.isHidden = false
            return
        }
        selectedShaderID = id
        commit(document, context: context, coalesce: false)
        refresh()
        if isNew { editShader() }
    }

    @objc private func textureChanged() {
        guard let context = context(), let id = selectedShaderID,
              let choice = TextureMenu.selection(in: texturePopup) else { return }
        var document = context.document
        guard document.updateShader(id: id, forLayer: targetLayerID(context), {
            $0.setTexture(choice)
        }) else { return }
        commit(document, context: context, coalesce: false)
        refresh()
    }

    @objc private func editShader() {
        guard let context = context(), let id = selectedShaderID else { return }
        let layerID = targetLayerID(context)
        editor.contextProvider = { [weak self] in self?.context() }
        editor.applyChange = { [weak self] coalesce, change in
            guard let self, let context = self.context() else { return }
            var document = context.document
            guard document.updateShader(id: id, forLayer: layerID, change) else { return }
            self.commit(document, context: context, coalesce: coalesce)
            self.refresh()
        }
        editor.show(shaderID: id, layerID: layerID)
    }

    @objc private func applyPreset() {
        guard let context = context() else { return }
        let presets = TwoDShaderPreset.all
        let index = min(max(presetPopup.indexOfSelectedItem, 0), presets.count - 1)
        var document = context.document
        let layerID = targetLayerID(context)
        guard document.applyShaderPreset(presets[index], forLayer: layerID) else {
            statusLabel.stringValue = "Could not apply preset — the target layer is gone."
            statusLabel.isHidden = false
            return
        }
        selectedShaderID = document.shaderStack(forLayer: layerID).first?.id
        commit(document, context: context, coalesce: false)
        refresh()
    }

    @objc private func clearStack() {
        guard let context = context() else { return }
        var document = context.document
        let layerID = targetLayerID(context)
        guard document.setShaderStack([], forLayer: layerID) else { return }
        selectedShaderID = nil
        commit(document, context: context, coalesce: false)
        refresh()
    }

    @objc private func removeShader() {
        guard let context = context(), let id = selectedShaderID else { return }
        var document = context.document
        let layerID = targetLayerID(context)
        let stack = document.shaderStack(forLayer: layerID)
        let index = stack.firstIndex { $0.id == id }
        guard document.removeShader(id: id, forLayer: layerID) else { return }
        let remaining = document.shaderStack(forLayer: layerID)
        if let index {
            selectedShaderID = remaining.indices.contains(min(index, remaining.count - 1))
                ? remaining[min(index, remaining.count - 1)].id : nil
        }
        commit(document, context: context, coalesce: false)
        refresh()
    }

    @objc private func moveUp() { moveSelected(by: -1) }
    @objc private func moveDown() { moveSelected(by: 1) }

    private func moveSelected(by delta: Int) {
        guard let context = context(), let id = selectedShaderID else { return }
        var document = context.document
        let layerID = targetLayerID(context)
        let stack = document.shaderStack(forLayer: layerID)
        guard let index = stack.firstIndex(where: { $0.id == id }) else { return }
        let target = min(max(index + delta, 0), stack.count - 1)
        guard target != index,
              document.moveShader(id: id, toIndex: target, forLayer: layerID) else { return }
        commit(document, context: context, coalesce: false)
        refresh()
    }

    @objc private func cellToggled(_ sender: NSButton) {
        guard let context = context() else { return }
        var document = context.document
        let layerID = targetLayerID(context)
        let stack = document.shaderStack(forLayer: layerID)
        guard stack.indices.contains(sender.tag) else { return }
        let id = stack[sender.tag].id
        guard document.updateShader(id: id, forLayer: layerID, { $0.isEnabled = sender.state == .on })
        else { return }
        commit(document, context: context, coalesce: false)
        refresh()
    }

    @objc private func toggleEnabled() {
        guard let context = context(), let id = selectedShaderID else { return }
        var document = context.document
        let layerID = targetLayerID(context)
        guard document.updateShader(id: id, forLayer: layerID, {
            $0.isEnabled = enableCheckbox.state == .on
        }) else { return }
        commit(document, context: context, coalesce: false)
        refresh()
    }

    @objc private func sliderChanged(_ sender: NSSlider) {
        guard let context = context(), let id = selectedShaderID,
              sliders.indices.contains(sender.tag) else { return }
        let key = sliders[sender.tag].key
        let value = Float(sender.doubleValue)
        let valueLabel = sliders[sender.tag].value
        switch key {
        case "strength": valueLabel.stringValue = String(format: "%.2f", value)
        case "threshold": valueLabel.stringValue = String(format: "%.2f", value)
        case "density": valueLabel.stringValue = String(format: "%.2f", value)
        case "direction": valueLabel.stringValue = String(format: "%.0f°", value)
        default: break
        }
        var document = context.document
        let layerID = targetLayerID(context)
        guard document.updateShader(id: id, forLayer: layerID, { entry in
            switch key {
            case "strength": entry.parameters.strength = value
            case "threshold": entry.parameters.threshold = value
            case "density": entry.parameters.density = value
            case "direction": entry.parameters.direction = value
            default: break
            }
        }) else { return }
        commit(document, context: context, coalesce: true)
        schedulePreview()
    }

    @objc private func colorChanged() {
        guard let context = context(), let id = selectedShaderID else { return }
        let color = colorWell.color.usingColorSpace(.sRGB) ?? .black
        let vec = Vec4(
            Float(color.redComponent), Float(color.greenComponent),
            Float(color.blueComponent), 1)
        var document = context.document
        let layerID = targetLayerID(context)
        guard document.updateShader(id: id, forLayer: layerID, {
            $0.parameters.color = vec
        }) else { return }
        commit(document, context: context, coalesce: true)
        schedulePreview()
    }

    // MARK: Commit + undo coalescing

    private func commit(
        _ newDocument: TwoDAnimationDocument, context: Context, coalesce: Bool
    ) {
        guard newDocument != context.document else { return }
        isApplyingOwnEdit = true
        defer { isApplyingOwnEdit = false }
        if coalesce {
            if gestureBase == nil {
                gestureBase = context.document
                applyDocument?(newDocument, context.document)
            } else {
                applyDocument?(newDocument, nil)
            }
            gestureTimer?.invalidate()
            gestureTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.endGesture() }
            }
        } else {
            endGesture()
            applyDocument?(newDocument, context.document)
        }
    }

    private func endGesture() {
        gestureTimer?.invalidate()
        gestureTimer = nil
        gestureBase = nil
    }
}
#endif
