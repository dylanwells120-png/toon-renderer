import AppKit
import UniformTypeIdentifiers
import ToonCore

@MainActor
final class MovieAssemblyWindow: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    typealias ChangeHandler = (MovieTimeline) -> Void
    typealias ExportHandler = (MovieTimeline, URL, Bool) -> Void
    typealias PreviewHandler = (MovieTimeline) -> Void

    private let project: EpisodeProject
    private let shotsByID: [UUID: EpisodeShot]
    private var timeline: MovieTimeline
    private let onChange: ChangeHandler
    private let onExport: ExportHandler
    private let onPreview: PreviewHandler
    private let panel: NSPanel
    private let tableView = NSTableView()
    private let audioTableView = NSTableView()
    private let inFrameField = NSTextField(string: "")
    private let outFrameField = NSTextField(string: "")
    private let frameRateField = NSTextField(string: "")
    private let durationLabel = NSTextField(labelWithString: "")
    private let audioLabel = NSTextField(labelWithString: "")
    private let audioStartField = NSTextField(string: "")
    private let audioVolumeField = NSTextField(string: "")
    private let applyTrimButton: NSButton
    private let applyAudioButton: NSButton
    private let moveUpButton: NSButton
    private let moveDownButton: NSButton

    init(
        project: EpisodeProject,
        timeline: MovieTimeline,
        onChange: @escaping ChangeHandler,
        onExport: @escaping ExportHandler,
        onPreview: @escaping PreviewHandler
    ) {
        self.project = project
        shotsByID = Dictionary(uniqueKeysWithValues: project.shots.map { ($0.id, $0) })
        self.timeline = timeline
        self.onChange = onChange
        self.onExport = onExport
        self.onPreview = onPreview
        applyTrimButton = NSButton(title: "Apply Trim", target: nil, action: nil)
        applyAudioButton = NSButton(title: "Apply Audio", target: nil, action: nil)
        moveUpButton = NSButton(title: "Move Up", target: nil, action: nil)
        moveDownButton = NSButton(title: "Move Down", target: nil, action: nil)
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 700, height: 620),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        super.init()
        buildWindow()
    }

    func show() {
        panel.center()
        panel.makeKeyAndOrderFront(nil)
    }

    func close() {
        panel.close()
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        tableView === audioTableView ? timeline.audioClips.count : timeline.clips.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        if tableView === audioTableView {
            guard timeline.audioClips.indices.contains(row) else { return nil }
            let clip = timeline.audioClips[row]
            let value: String
            switch tableColumn?.identifier.rawValue {
            case "start":
                value = String(clip.timelineStartFrame)
            case "volume":
                value = String(format: "%.2f", clip.volume)
            default:
                value = URL(fileURLWithPath: clip.path).lastPathComponent
            }
            return NSTextField(labelWithString: value)
        }
        guard timeline.clips.indices.contains(row) else { return nil }
        let clip = timeline.clips[row]
        guard let shot = shotsByID[clip.shotID] else {
            return nil
        }
        let value: String
        if tableColumn?.identifier.rawValue == "range" {
            value = "\(clip.inFrame)–\(clip.outFrame) (\(clip.frameCount ?? 0) frames)"
        } else {
            value = shot.name
        }
        let cell = NSTextField(labelWithString: value)
        cell.lineBreakMode = .byTruncatingTail
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        if notification.object as? NSTableView === audioTableView {
            updateAudioSelectionFields()
        } else {
            updateSelectionFields()
        }
    }

    @objc private func applyTrim() {
        let row = tableView.selectedRow
        guard timeline.clips.indices.contains(row),
              let inFrame = Int(inFrameField.stringValue),
              let outFrame = Int(outFrameField.stringValue),
              let shot = shotsByID[timeline.clips[row].shotID],
              inFrame >= shot.sceneDocument.startFrame,
              outFrame <= shot.sceneDocument.endFrame,
              timeline.trimClip(timeline.clips[row].id, inFrame: inFrame, outFrame: outFrame) else {
            showError("Invalid trim", "Enter an inclusive frame range within the selected shot's timeline.")
            return
        }
        changed()
    }

    @objc private func moveSelectedUp() {
        moveSelectedClip(by: -1)
    }

    @objc private func moveSelectedDown() {
        moveSelectedClip(by: 1)
    }

    @objc private func addShot() {
        guard !project.shots.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = "Add Shot to Movie"
        alert.informativeText = "Choose a project shot to append to the movie timeline."
        alert.addButton(withTitle: "Add")
        alert.addButton(withTitle: "Cancel")
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 280, height: 28), pullsDown: false)
        project.shots.forEach { popup.addItem(withTitle: $0.name) }
        alert.accessoryView = popup
        guard alert.runModal() == .alertFirstButtonReturn,
              project.shots.indices.contains(popup.indexOfSelectedItem) else {
            return
        }
        timeline.addClip(for: project.shots[popup.indexOfSelectedItem])
        changed()
        tableView.selectRowIndexes(IndexSet(integer: timeline.clips.count - 1), byExtendingSelection: false)
    }

    @objc private func removeSelectedShot() {
        let row = tableView.selectedRow
        guard timeline.clips.indices.contains(row) else { return }
        timeline.clips.remove(at: row)
        changed()
        if !timeline.clips.isEmpty {
            tableView.selectRowIndexes(
                IndexSet(integer: min(row, timeline.clips.count - 1)),
                byExtendingSelection: false
            )
        }
    }

    @objc private func addAudio() {
        let openPanel = NSOpenPanel()
        openPanel.allowedContentTypes = [.audio]
        openPanel.allowsMultipleSelection = true
        openPanel.canChooseDirectories = false
        StudioWorkspace.prepare(openPanel, folder: StudioWorkspace.assetsURL)
        guard openPanel.runModal() == .OK else { return }
        for url in openPanel.urls {
            let assetURL = StudioWorkspace.importAsset(url)
            timeline.audioClips.append(MovieAudioClip(path: assetURL.standardizedFileURL.path))
        }
        changed()
        if !timeline.audioClips.isEmpty {
            audioTableView.selectRowIndexes(
                IndexSet(integer: timeline.audioClips.count - 1),
                byExtendingSelection: false
            )
        }
    }

    @objc private func clearAudio() {
        let row = audioTableView.selectedRow
        guard timeline.audioClips.indices.contains(row) else { return }
        timeline.audioClips.remove(at: row)
        changed()
        if !timeline.audioClips.isEmpty {
            audioTableView.selectRowIndexes(
                IndexSet(integer: min(row, timeline.audioClips.count - 1)),
                byExtendingSelection: false
            )
        }
    }

    @objc private func applyAudioSettings() {
        let row = audioTableView.selectedRow
        guard timeline.audioClips.indices.contains(row),
              let startFrame = Int(audioStartField.stringValue),
              let volume = Float(audioVolumeField.stringValue),
              startFrame >= 0,
              volume.isFinite,
              (0...1).contains(volume) else {
            showError("Invalid audio settings", "Use a non-negative start frame and volume from 0 to 1.")
            return
        }
        timeline.audioClips[row].timelineStartFrame = startFrame
        timeline.audioClips[row].volume = volume
        changed()
    }

    @objc private func updateFrameRate() {
        _ = commitFrameRate()
    }

    @objc private func exportMovie() {
        guard !timeline.clips.isEmpty else {
            showError("No shots", "Add at least one shot to the movie timeline.")
            return
        }
        guard commitFrameRate() else { return }
        let savePanel = NSSavePanel()
        savePanel.allowedContentTypes = [.quickTimeMovie]
        savePanel.canCreateDirectories = true
        savePanel.nameFieldStringValue = "\(project.name).mov"
        StudioWorkspace.prepare(savePanel, folder: StudioWorkspace.rendersURL)
        guard savePanel.runModal() == .OK, let outputURL = savePanel.url else { return }

        var overwrite = false
        if FileManager.default.fileExists(atPath: outputURL.path) {
            let alert = NSAlert()
            alert.messageText = "Replace existing movie?"
            alert.informativeText = "The file \(outputURL.lastPathComponent) already exists."
            alert.addButton(withTitle: "Replace")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            overwrite = true
        }
        onChange(timeline)
        onExport(timeline, outputURL, overwrite)
    }

    @objc private func previewMovie() {
        guard !timeline.clips.isEmpty else {
            showError("No shots", "Add at least one shot to the movie timeline.")
            return
        }
        guard commitFrameRate() else { return }
        onChange(timeline)
        onPreview(timeline)
    }

    private func buildWindow() {
        panel.title = "Movie Assembly — \(project.name)"
        panel.isReleasedWhenClosed = false
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 700, height: 620))
        content.wantsLayer = true
        content.layer?.backgroundColor = StudioTheme.background.cgColor
        StudioTheme.apply(to: panel)

        let title = NSTextField(labelWithString: "Arrange and trim shots, then preview or export your movie.")
        title.frame = NSRect(x: 20, y: 583, width: 460, height: 20)
        content.addSubview(title)
        let addShotButton = NSButton(title: "Add Shot…", target: self, action: #selector(addShot))
        addShotButton.frame = NSRect(x: 490, y: 578, width: 90, height: 30)
        let removeShotButton = NSButton(title: "Remove", target: self, action: #selector(removeSelectedShot))
        removeShotButton.frame = NSRect(x: 585, y: 578, width: 95, height: 30)
        StudioTheme.paint(addShotButton, as: .secondary)
        content.addSubview(addShotButton)
        StudioTheme.paint(removeShotButton, as: .secondary)
        content.addSubview(removeShotButton)

        let shotColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("shot"))
        shotColumn.title = "Shot"
        shotColumn.width = 420
        let rangeColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("range"))
        rangeColumn.title = "Frame Range"
        rangeColumn.width = 220
        tableView.addTableColumn(shotColumn)
        tableView.addTableColumn(rangeColumn)
        tableView.dataSource = self
        tableView.delegate = self
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.allowsEmptySelection = false

        let scrollView = NSScrollView(frame: NSRect(x: 20, y: 330, width: 660, height: 238))
        scrollView.hasVerticalScroller = true
        scrollView.documentView = tableView
        content.addSubview(scrollView)

        addLabel("Selected shot trim:", frame: NSRect(x: 20, y: 298, width: 140, height: 20), to: content)
        inFrameField.frame = NSRect(x: 150, y: 294, width: 64, height: 24)
        outFrameField.frame = NSRect(x: 235, y: 294, width: 64, height: 24)
        addLabel("In", frame: NSRect(x: 125, y: 298, width: 24, height: 20), to: content)
        addLabel("Out", frame: NSRect(x: 214, y: 298, width: 24, height: 20), to: content)
        content.addSubview(inFrameField)
        content.addSubview(outFrameField)

        applyTrimButton.target = self
        applyTrimButton.action = #selector(applyTrim)
        applyTrimButton.frame = NSRect(x: 310, y: 290, width: 92, height: 32)
        moveUpButton.target = self
        moveUpButton.action = #selector(moveSelectedUp)
        moveUpButton.frame = NSRect(x: 430, y: 290, width: 82, height: 32)
        moveDownButton.target = self
        moveDownButton.action = #selector(moveSelectedDown)
        moveDownButton.frame = NSRect(x: 518, y: 290, width: 92, height: 32)
        StudioTheme.paint(applyTrimButton, as: .secondary)
        content.addSubview(applyTrimButton)
        StudioTheme.paint(moveUpButton, as: .secondary)
        content.addSubview(moveUpButton)
        StudioTheme.paint(moveDownButton, as: .secondary)
        content.addSubview(moveDownButton)

        addLabel("Audio tracks:", frame: NSRect(x: 20, y: 270, width: 110, height: 20), to: content)
        let audioNameColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("audio"))
        audioNameColumn.title = "Audio File"
        audioNameColumn.width = 410
        let audioStartColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("start"))
        audioStartColumn.title = "Start Frame"
        audioStartColumn.width = 130
        let audioVolumeColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("volume"))
        audioVolumeColumn.title = "Volume"
        audioVolumeColumn.width = 100
        audioTableView.addTableColumn(audioNameColumn)
        audioTableView.addTableColumn(audioStartColumn)
        audioTableView.addTableColumn(audioVolumeColumn)
        audioTableView.dataSource = self
        audioTableView.delegate = self
        audioTableView.usesAlternatingRowBackgroundColors = true
        audioTableView.allowsEmptySelection = false
        let audioScrollView = NSScrollView(frame: NSRect(x: 20, y: 120, width: 660, height: 140))
        audioScrollView.hasVerticalScroller = true
        audioScrollView.documentView = audioTableView
        content.addSubview(audioScrollView)

        addLabel("Start frame", frame: NSRect(x: 20, y: 87, width: 82, height: 20), to: content)
        audioStartField.frame = NSRect(x: 104, y: 83, width: 64, height: 24)
        addLabel("Volume", frame: NSRect(x: 180, y: 87, width: 58, height: 20), to: content)
        audioVolumeField.frame = NSRect(x: 240, y: 83, width: 64, height: 24)
        content.addSubview(audioStartField)
        content.addSubview(audioVolumeField)
        applyAudioButton.target = self
        applyAudioButton.action = #selector(applyAudioSettings)
        applyAudioButton.frame = NSRect(x: 312, y: 79, width: 100, height: 32)
        StudioTheme.paint(applyAudioButton, as: .secondary)
        content.addSubview(applyAudioButton)
        let addAudioButton = NSButton(title: "Add Audio…", target: self, action: #selector(addAudio))
        addAudioButton.frame = NSRect(x: 430, y: 79, width: 105, height: 32)
        let removeAudioButton = NSButton(title: "Remove Audio", target: self, action: #selector(clearAudio))
        removeAudioButton.frame = NSRect(x: 540, y: 79, width: 105, height: 32)
        StudioTheme.paint(addAudioButton, as: .secondary)
        content.addSubview(addAudioButton)
        StudioTheme.paint(removeAudioButton, as: .secondary)
        content.addSubview(removeAudioButton)

        addLabel("Output fps", frame: NSRect(x: 20, y: 48, width: 76, height: 20), to: content)
        frameRateField.frame = NSRect(x: 98, y: 44, width: 64, height: 24)
        frameRateField.doubleValue = timeline.frameRate
        frameRateField.target = self
        frameRateField.action = #selector(updateFrameRate)
        frameRateField.delegate = self
        content.addSubview(frameRateField)
        durationLabel.frame = NSRect(x: 180, y: 48, width: 300, height: 20)
        durationLabel.textColor = StudioTheme.textSecondary
        content.addSubview(durationLabel)

        audioLabel.frame = NSRect(x: 490, y: 48, width: 170, height: 20)
        audioLabel.textColor = StudioTheme.textSecondary
        content.addSubview(audioLabel)

        let previewButton = NSButton(title: "Preview", target: self, action: #selector(previewMovie))
        previewButton.frame = NSRect(x: 430, y: 10, width: 105, height: 32)
        StudioTheme.paint(previewButton, as: .secondary)
        content.addSubview(previewButton)
        let exportButton = NSButton(title: "Export Movie…", target: self, action: #selector(exportMovie))
        exportButton.keyEquivalent = "\r"
        StudioTheme.paint(exportButton, as: .primary)
        exportButton.frame = NSRect(x: 545, y: 10, width: 135, height: 32)
        content.addSubview(exportButton)
        panel.contentView = content
        tableView.reloadData()
        audioTableView.reloadData()
        if !timeline.clips.isEmpty {
            tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        }
        updateSelectionFields()
        updateAudioSelectionFields()
        updateSummary()
    }

    private func moveSelectedClip(by offset: Int) {
        let row = tableView.selectedRow
        guard timeline.clips.indices.contains(row),
              timeline.moveClip(timeline.clips[row].id, by: offset) else {
            NSSound.beep()
            return
        }
        changed()
        let destination = row + offset
        tableView.selectRowIndexes(IndexSet(integer: destination), byExtendingSelection: false)
    }

    private func changed() {
        onChange(timeline)
        tableView.reloadData()
        audioTableView.reloadData()
        updateSelectionFields()
        updateAudioSelectionFields()
        updateSummary()
    }

    private func updateSelectionFields() {
        let row = tableView.selectedRow
        guard timeline.clips.indices.contains(row) else {
            inFrameField.stringValue = ""
            outFrameField.stringValue = ""
            applyTrimButton.isEnabled = false
            moveUpButton.isEnabled = false
            moveDownButton.isEnabled = false
            return
        }
        let clip = timeline.clips[row]
        inFrameField.stringValue = String(clip.inFrame)
        outFrameField.stringValue = String(clip.outFrame)
        applyTrimButton.isEnabled = true
        moveUpButton.isEnabled = row > 0
        moveDownButton.isEnabled = row < timeline.clips.count - 1
    }

    private func updateAudioSelectionFields() {
        let row = audioTableView.selectedRow
        guard timeline.audioClips.indices.contains(row) else {
            audioStartField.stringValue = ""
            audioVolumeField.stringValue = ""
            applyAudioButton.isEnabled = false
            return
        }
        let clip = timeline.audioClips[row]
        audioStartField.stringValue = String(clip.timelineStartFrame)
        audioVolumeField.stringValue = String(clip.volume)
        applyAudioButton.isEnabled = true
    }

    private func updateSummary() {
        var frameCount = 0
        for clip in timeline.clips {
            guard let count = clip.frameCount else {
                durationLabel.stringValue = "Invalid frame range"
                audioLabel.stringValue = "Audio clips: \(timeline.audioClips.count)"
                return
            }
            let total = frameCount.addingReportingOverflow(count)
            guard !total.overflow else {
                durationLabel.stringValue = "Movie is too long"
                audioLabel.stringValue = "Audio clips: \(timeline.audioClips.count)"
                return
            }
            frameCount = total.partialValue
        }
        let seconds = Double(frameCount) / timeline.frameRate
        durationLabel.stringValue = String(format: "%.2f seconds · %d frames", seconds, frameCount)
        audioLabel.stringValue = "Audio clips: \(timeline.audioClips.count)"
    }

    private func commitFrameRate() -> Bool {
        guard let value = Double(frameRateField.stringValue),
              value.isFinite,
              (1...120).contains(value) else {
            showError("Invalid frame rate", "Choose a frame rate from 1 to 120 fps.")
            frameRateField.doubleValue = timeline.frameRate
            return false
        }
        timeline.frameRate = value
        changed()
        return true
    }

    private func addLabel(_ text: String, frame: NSRect, to view: NSView) {
        let label = NSTextField(labelWithString: text)
        label.frame = frame
        view.addSubview(label)
    }

    private func showError(_ title: String, _ message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK")
        alert.beginSheetModal(for: panel)
    }
}

extension MovieAssemblyWindow: NSTextFieldDelegate {
    func controlTextDidEndEditing(_ notification: Notification) {
        guard notification.object as? NSTextField === frameRateField else { return }
        updateFrameRate()
    }
}
