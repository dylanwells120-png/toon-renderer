#if os(macOS)
import AppKit
import ToonCore
import ToonMetal
import UniformTypeIdentifiers

/// The Glass Lung episode template/guide, opened when starting a new 2D
/// anime project (New Project picker, File ▸ New 2D Anime Project…, the
/// Template button in the 2D window, Help ▸ Glass Lung Template).
///
/// Content is `GlassLungTemplate` in ToonCore; this window renders it
/// themed like the Help guide and reports two actions back to the app
/// delegate: open one of the shipped cel scenes, or start a fresh
/// preconfigured document from the template.
@MainActor
final class GlassLungTemplateWindow: NSObject, NSWindowDelegate {
    static let shared = GlassLungTemplateWindow()

    /// Open a shipped scene (cel art or timing reference) in the 2D window.
    var onOpenScene: ((EpisodeScene) -> Void)?
    /// Create a fresh preconfigured 2D document from the template.
    var onStartFromTemplate: (() -> Void)?
    /// Open a tutorial practice scene (samples/tutorial-*.toon2d).
    var onOpenPracticeFile: ((String) -> Void)?

    private var window: NSWindow?
    private var sceneButtons: [NSButton] = []
    private var progressLabel: NSTextField?
    private var assembleButton: NSButton?

    /// Course progress, persisted between launches.
    private static let progressKey = "GlassLungTemplateCourseProgress"
    private var progress: GlassLungTemplate.CourseProgress {
        get {
            guard let data = UserDefaults.standard.data(forKey: Self.progressKey),
                  let decoded = try? JSONDecoder().decode(
                    GlassLungTemplate.CourseProgress.self, from: data)
            else { return .init() }
            return decoded
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                UserDefaults.standard.set(data, forKey: Self.progressKey)
            }
        }
    }

    func show() {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 820, height: 900),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Glass Lung Template — New 2D Anime Project"
        StudioTheme.apply(to: window)
        window.minSize = NSSize(width: 560, height: 480)
        window.delegate = self
        window.isReleasedWhenClosed = false

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = true
        scroll.backgroundColor = StudioTheme.background
        scroll.translatesAutoresizingMaskIntoConstraints = false

        let content = buildContent()
        scroll.documentView = content
        window.contentView = scroll
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: window.contentView!.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: window.contentView!.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: window.contentView!.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: window.contentView!.bottomAnchor),
            // Content tracks the scroll width so text wraps on resize.
            content.widthAnchor.constraint(equalTo: scroll.widthAnchor),
        ])

        self.window = window
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
        sceneButtons = []
    }

    // MARK: Actions

    @objc private func startFromTemplateAction() {
        onStartFromTemplate?()
    }

    @objc private func lessonCheckboxAction(_ sender: NSButton) {
        guard GlassLungTemplate.lessons.indices.contains(sender.tag) else { return }
        var updated = progress
        updated.setComplete(
            sender.state == .on,
            lesson: GlassLungTemplate.lessons[sender.tag])
        progress = updated
        progressLabel?.stringValue =
            "Beginner course: \(updated.summary) — tick lessons off below as you do them."
    }

    @objc private func openExampleAction(_ sender: NSButton) {
        if sender.tag >= 1000 {
            let lessonIndex = sender.tag / 1000 - 1
            let extraIndex = sender.tag % 1000
            guard GlassLungTemplate.lessons.indices.contains(lessonIndex) else { return }
            let files = GlassLungTemplate.lessons[lessonIndex].allExampleFiles
            guard files.indices.contains(extraIndex) else { return }
            onOpenPracticeFile?(files[extraIndex])
            return
        }
        guard GlassLungTemplate.lessons.indices.contains(sender.tag) else { return }
        let lesson = GlassLungTemplate.lessons[sender.tag]
        if let file = lesson.exampleFile {
            onOpenPracticeFile?(file)
            return
        }
        guard let sceneID = lesson.exampleSceneID,
              let scene = GlassLungTemplate.scenes.first(where: { $0.id == sceneID })
        else { return }
        onOpenScene?(scene)
    }

    /// Scroll to a lesson from the coverage checklist. Lessons are in
    /// the workflow stack in order; approximate by scrolling the
    /// document view proportionally is fragile, so instead flash the
    /// lesson heading via its checkbox tooltip target: simplest
    /// reliable behaviour is to scroll the heading into view.
    private var lessonHeadings: [Int: NSView] = [:]
    @objc private func coverageLessonAction(_ sender: NSButton) {
        guard let heading = lessonHeadings[sender.tag],
              let scroll = window?.contentView as? NSScrollView
        else { return }
        heading.scrollToVisible(heading.bounds)
        _ = scroll
    }

    /// Assemble Episode: render every openable scene in story order to
    /// one MP4 (1280x720), off the main actor, with a completion alert.
    @objc private func assembleEpisodeAction() {
        // Options first: cut crossfade, master volume, normalize.
        // Each scene's audio tracks mix in at its cut.
        let options = NSAlert()
        options.messageText = "Assemble Episode"
        options.informativeText = "Render \(GlassLungTemplate.assemblyScenes.count) "
            + "scenes in story order into one MP4. Each scene's audio "
            + "tracks (dialogue/music/SFX/ambience) mix in at its cut."
        let crossfadeCheckbox = NSButton(
            checkboxWithTitle: "Crossfade audio at cuts (12 frames)",
            target: nil, action: nil)
        crossfadeCheckbox.state = .on
        crossfadeCheckbox.frame = NSRect(x: 0, y: 64, width: 320, height: 20)
        let normalizeCheckbox = NSButton(
            checkboxWithTitle: "Normalize loudness (-1 dB peak)",
            target: nil, action: nil)
        normalizeCheckbox.state = .on
        normalizeCheckbox.frame = NSRect(x: 0, y: 40, width: 320, height: 20)
        let masterLabel = NSTextField(labelWithString: "Master volume")
        masterLabel.frame = NSRect(x: 0, y: 8, width: 100, height: 20)
        let masterSlider = NSSlider(
            value: 100, minValue: 0, maxValue: 200, target: nil, action: nil)
        masterSlider.frame = NSRect(x: 104, y: 4, width: 180, height: 24)
        let loudnessLabel = NSTextField(labelWithString: "Mastering")
        loudnessLabel.frame = NSRect(x: 0, y: 92, width: 100, height: 20)
        let loudnessPopup = NSPopUpButton(
            frame: NSRect(x: 104, y: 88, width: 216, height: 24))
        loudnessPopup.addItems(withTitles:
            TwoDAudioLoudnessTarget.allCases.map(\.displayName))
        loudnessPopup.selectItem(at: 1) // YouTube -14 LUFS default
        loudnessPopup.toolTip = "LUFS mastering target for the episode mix (true-peak ceiling included). Off = peak normalize only."
        crossfadeCheckbox.frame = NSRect(x: 0, y: 64, width: 320, height: 20)
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 118))
        accessory.addSubview(crossfadeCheckbox)
        accessory.addSubview(normalizeCheckbox)
        accessory.addSubview(masterLabel)
        accessory.addSubview(masterSlider)
        accessory.addSubview(loudnessLabel)
        accessory.addSubview(loudnessPopup)
        options.accessoryView = accessory
        options.addButton(withTitle: "Choose Destination…")
        options.addButton(withTitle: "Cancel")
        guard options.runModal() == .alertFirstButtonReturn else { return }
        let crossfadeFrames = crossfadeCheckbox.state == .on ? 12 : 0
        let normalize = normalizeCheckbox.state == .on
        let masterVolume = Float(masterSlider.doubleValue) / 100
        let loudnessTarget = TwoDAudioLoudnessTarget.allCases[
            min(max(loudnessPopup.indexOfSelectedItem, 0),
                TwoDAudioLoudnessTarget.allCases.count - 1)]

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.nameFieldStringValue = "glass-lung-ep01-assembly.mp4"
        panel.message = "Assemble \(GlassLungTemplate.assemblyScenes.count) scenes in story order into one episode movie, with per-scene audio mixed at the cuts."
        StudioWorkspace.prepare(panel, folder: StudioWorkspace.rendersURL)
        guard panel.runModal() == .OK, let outputURL = panel.url else { return }

        var renders: [TwoDLookMedia.EpisodeSceneRender] = []
        var missing: [String] = []
        for scene in GlassLungTemplate.assemblyScenes {
            guard let url = Self.sampleURL(for: scene),
                  let document = try? TwoDAnimationDocument.load(from: url)
            else {
                missing.append(scene.title)
                continue
            }
            renders.append(.init(
                document: document,
                documentDirectory: url.deletingLastPathComponent()))
        }
        guard !renders.isEmpty else {
            showAlert(
                title: "No scenes found",
                message: "Could not find the template scenes in samples/. "
                    + "Update Toon Studio to reinstall them.")
            return
        }
        assembleButton?.isEnabled = false
        assembleButton?.title = "Assembling…"
        let sceneCount = renders.count
        Task { @MainActor in
            do {
                let result = try await Task.detached {
                    try TwoDLookMedia.exportEpisode(
                        scenes: renders, movieURL: outputURL,
                        crossfadeFrames: crossfadeFrames,
                        masterVolume: masterVolume,
                        normalize: normalize,
                        loudnessTarget: loudnessTarget,
                        overwrite: true)
                }.value
                assembleButton?.isEnabled = true
                assembleButton?.title = "Assemble Episode…"
                showAlert(
                    title: "Episode Assembled",
                    message: "\(outputURL.path)\n\(sceneCount) scenes in story order.\n"
                        + "Audio: \(result.audio.message)."
                        + (missing.isEmpty ? "" : "\nSkipped (not found): \(missing.joined(separator: ", "))"))
            } catch {
                assembleButton?.isEnabled = true
                assembleButton?.title = "Assemble Episode…"
                showAlert(title: "Assembly Failed", message: error.localizedDescription)
            }
        }
    }

    private func showAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        if let window {
            alert.beginSheetModal(for: window, completionHandler: nil)
        } else {
            alert.runModal()
        }
    }

    @objc private func openSceneAction(_ sender: NSButton) {
        let index = sender.tag
        guard GlassLungTemplate.scenes.indices.contains(index) else { return }
        onOpenScene?(GlassLungTemplate.scenes[index])
    }

    /// Where a shipped sample scene lives, in lookup order: inside the
    /// installed app bundle (install_app.sh copies samples/ into
    /// Resources), the update repo checkout, then the working directory
    /// (swift run from the repo). Nil when none exists — caller shows a
    /// graceful message instead of failing silently.
    static func sampleURL(for scene: EpisodeScene) -> URL? {
        guard let sampleFile = scene.sampleFile else { return nil }
        var candidates: [URL] = []
        if let resources = Bundle.main.resourceURL {
            candidates.append(
                resources.appendingPathComponent("samples/\(sampleFile)"))
        }
        candidates.append(
            FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Developer/toon-renderer/samples/\(sampleFile)"))
        candidates.append(
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("samples/\(sampleFile)"))
        return candidates.first {
            FileManager.default.fileExists(atPath: $0.path)
        }
    }

    // MARK: Content

    private func buildContent() -> NSView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = StudioTheme.spacingL
        stack.edgeInsets = NSEdgeInsets(top: 24, left: 28, bottom: 28, right: 28)
        stack.translatesAutoresizingMaskIntoConstraints = false

        // Header: title, logline, format, progress, primary action.
        let title = NSTextField(labelWithString: GlassLungTemplate.title)
        title.font = NSFont.systemFont(ofSize: 24, weight: .bold)
        title.textColor = StudioTheme.textPrimary
        title.lineBreakMode = .byWordWrapping
        title.maximumNumberOfLines = 0

        let startButton = ThemedButton(
            title: "Start from Template",
            target: self, action: #selector(startFromTemplateAction))
        startButton.image = NSImage(
            systemSymbolName: "sparkles",
            accessibilityDescription: "Start a new scene from the Glass Lung template")
        startButton.imagePosition = .imageLeading
        StudioTheme.style(startButton, as: .primary)
        startButton.toolTip =
            "New 1920×1080 / 24 fps scene: Background, Cels and Paint / fixes "
            + "layers, Glass Lung Look on"

        let assemble = ThemedButton(
            title: "Assemble Episode…",
            target: self, action: #selector(assembleEpisodeAction))
        assemble.image = NSImage(
            systemSymbolName: "film.stack",
            accessibilityDescription: "Render every scene in story order to one episode movie")
        assemble.imagePosition = .imageLeading
        StudioTheme.style(assemble, as: .secondary)
        assemble.toolTip =
            "Render all \(GlassLungTemplate.assemblyScenes.count) openable scenes "
            + "in story order (~\(Int(GlassLungTemplate.assemblyDurationSeconds))s) "
            + "to one MP4, mixing each scene's audio tracks at the cuts (crossfade/master/normalize options)."
        assembleButton = assemble

        let progress = captionLabel(
            "Beginner course: \(self.progress.summary) — tick lessons off below as you do them.")
        progressLabel = progress

        let header = NSStackView(views: [
            title,
            bodyLabel(GlassLungTemplate.logline),
            captionLabel(GlassLungTemplate.formatSummary),
            captionLabel(GlassLungTemplate.progressSummary),
            progress,
            StudioTheme.row([startButton, assemble], spacing: StudioTheme.spacingS),
        ])
        header.orientation = .vertical
        header.alignment = .leading
        header.spacing = StudioTheme.spacingS
        stack.addArrangedSubview(header)

        stack.addArrangedSubview(section(
            title: "Episode scenes",
            content: sceneList()))
        stack.addArrangedSubview(section(
            title: "Beginner course: make an anime start to finish",
            content: workflowList()))
        stack.addArrangedSubview(section(
            title: "Feature coverage — every studio feature, taught",
            content: coverageList()))
        stack.addArrangedSubview(section(
            title: "Character locks",
            content: bulletList(GlassLungTemplate.characterLocks)))
        stack.addArrangedSubview(section(
            title: "Glass Lung palette",
            content: paletteGrid()))

        // Every arranged row spans the content width (minus insets) so
        // wrapping labels and cards resize with the window.
        for row in stack.arrangedSubviews {
            row.widthAnchor.constraint(
                equalTo: stack.widthAnchor, constant: -56).isActive = true
        }
        return stack
    }

    private func section(title: String, content: NSView) -> NSView {
        StudioTheme.sectionCard(title: title, content: content)
    }

    private func sceneList() -> NSView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = StudioTheme.spacingXS
        stack.translatesAutoresizingMaskIntoConstraints = false
        sceneButtons = []

        for (index, scene) in GlassLungTemplate.scenes.enumerated() {
            let name = NSTextField(labelWithString: scene.title)
            name.font = StudioTheme.bodyFont
            name.textColor = StudioTheme.textPrimary
            name.lineBreakMode = .byTruncatingTail
            name.setContentHuggingPriority(.defaultLow, for: .horizontal)

            let chip = statusChip(GlassLungTemplate.statusLabel(for: scene),
                                  status: scene.status)

            let spacer = NSView()
            spacer.setContentHuggingPriority(.init(1), for: .horizontal)
            spacer.setContentCompressionResistancePriority(.init(1), for: .horizontal)

            var views: [NSView] = [name, chip, spacer]
            if scene.sampleFile != nil {
                let open = ThemedButton(
                    title: "Open Scene",
                    target: self, action: #selector(openSceneAction(_:)))
                open.tag = index
                open.image = NSImage(
                    systemSymbolName: "play.rectangle",
                    accessibilityDescription: "Open \(scene.title) in the 2D window")
                open.imagePosition = .imageLeading
                StudioTheme.style(open, as: .secondary)
                open.toolTip = "Open \(scene.sampleFile ?? "") in the 2D window"
                sceneButtons.append(open)
                views.append(open)
            }
            let row = StudioTheme.row(views, spacing: StudioTheme.spacingS)
            stack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        return stack
    }

    private func statusChip(_ text: String, status: EpisodeSceneStatus) -> NSTextField {
        let chip = NSTextField(labelWithString: text)
        chip.font = NSFont.systemFont(ofSize: 10, weight: .semibold)
        chip.alignment = .center
        chip.wantsLayer = true
        chip.layer?.cornerRadius = 6
        chip.layer?.borderWidth = 1
        switch status {
        case .done, .cels:
            chip.textColor = StudioTheme.onAccent
            chip.layer?.backgroundColor = StudioTheme.accent.cgColor
            chip.layer?.borderColor = NSColor.clear.cgColor
        case .drawn:
            chip.textColor = StudioTheme.accent
            chip.layer?.backgroundColor = StudioTheme.accentSoft.cgColor
            chip.layer?.borderColor = StudioTheme.accent.withAlphaComponent(0.65).cgColor
        case .blocked, .notStarted:
            chip.textColor = StudioTheme.textTertiary
            chip.layer?.backgroundColor = StudioTheme.raised.cgColor
            chip.layer?.borderColor = StudioTheme.hairline.cgColor
        }
        chip.setContentHuggingPriority(.required, for: .horizontal)
        chip.setContentCompressionResistancePriority(.required, for: .horizontal)
        return chip
    }

    private func workflowList() -> NSView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = StudioTheme.spacingM
        stack.translatesAutoresizingMaskIntoConstraints = false

        for (index, lesson) in GlassLungTemplate.lessons.enumerated() {
            let checkbox = NSButton(
                checkboxWithTitle: "", target: self,
                action: #selector(lessonCheckboxAction(_:)))
            checkbox.tag = index
            checkbox.state = progress.isComplete(lesson) ? .on : .off
            checkbox.toolTip = "Mark lesson \(lesson.id) done"
            StudioTheme.styleCheckbox(checkbox)

            let heading = NSTextField(
                labelWithString: "Lesson \(lesson.id). \(lesson.title)  ·  \(lesson.module)")
            heading.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
            heading.textColor = StudioTheme.textPrimary
            let goal = captionLabel(lesson.goal)
            goal.textColor = StudioTheme.accent

            var views: [NSView] = [
                StudioTheme.row([checkbox, heading], spacing: StudioTheme.spacingS),
                goal,
                bodyLabel(lesson.detail),
            ]
            for action in lesson.actions {
                views.append(bodyLabel("•  \(action)"))
            }
            let feature = captionLabel("In the studio: \(lesson.feature)")
            feature.textColor = StudioTheme.accent
            views.append(feature)
            if !lesson.features.isEmpty {
                views.append(captionLabel(
                    "Covers: " + lesson.features.map(\.title).joined(separator: " · ")))
            }
            for item in lesson.tryIt {
                views.append(bodyLabel("Try it: \(item)"))
            }
            if let file = lesson.exampleFile {
                let open = ThemedButton(
                    title: "Open practice: \(file)",
                    target: self, action: #selector(openExampleAction(_:)))
                open.tag = index
                open.image = NSImage(
                    systemSymbolName: "play.rectangle",
                    accessibilityDescription: "Open the \(file) practice scene")
                open.imagePosition = .imageLeading
                StudioTheme.style(open, as: .secondary)
                open.toolTip = "Open samples/\(file) in the 2D window"
                views.append(open)
                for (offset, extra) in lesson.additionalExampleFiles.enumerated() {
                    let extraButton = ThemedButton(
                        title: "Open practice: \(extra)",
                        target: self, action: #selector(openExampleAction(_:)))
                    extraButton.tag = (index + 1) * 1000 + offset + 1
                    extraButton.image = NSImage(
                        systemSymbolName: "play.rectangle",
                        accessibilityDescription: "Open the \(extra) practice scene")
                    extraButton.imagePosition = .imageLeading
                    StudioTheme.style(extraButton, as: .secondary)
                    extraButton.toolTip = "Open samples/\(extra) in the 2D window"
                    views.append(extraButton)
                }
            } else if let sceneID = lesson.exampleSceneID,
               let scene = GlassLungTemplate.scenes.first(where: { $0.id == sceneID }),
               scene.sampleFile != nil {
                let open = ThemedButton(
                    title: "Open example: \(scene.title)",
                    target: self, action: #selector(openExampleAction(_:)))
                open.tag = index
                open.image = NSImage(
                    systemSymbolName: "play.rectangle",
                    accessibilityDescription: "Open the \(scene.title) example scene")
                open.imagePosition = .imageLeading
                StudioTheme.style(open, as: .secondary)
                open.toolTip = "Open \(scene.sampleFile ?? "") in the 2D window"
                views.append(open)
            }
            lessonHeadings[lesson.id] = heading
            let lessonStack = NSStackView(views: views)
            lessonStack.orientation = .vertical
            lessonStack.alignment = .leading
            lessonStack.spacing = StudioTheme.spacingXS
            stack.addArrangedSubview(lessonStack)
            lessonStack.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        return stack
    }

    /// Every registered studio feature with the lesson(s) teaching
    /// it; tapping a lesson button scrolls to that lesson. Backed by
    /// StudioFeatureRegistry — a test keeps coverage at 100%.
    private func coverageList() -> NSView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = StudioTheme.spacingXS
        stack.translatesAutoresizingMaskIntoConstraints = false
        let summary = captionLabel(
            "\(StudioFeatureRegistry.coverageSummary) "
            + "(\(StudioFeatureRegistry.coveragePercent)%) across "
            + "\(GlassLungTemplate.lessons.count) lessons.")
        summary.textColor = StudioTheme.accent
        stack.addArrangedSubview(summary)
        for category in StudioFeatureRegistry.categories {
            let header = NSTextField(labelWithString: category)
            header.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
            header.textColor = StudioTheme.textPrimary
            stack.addArrangedSubview(header)
            for feature in StudioFeatureRegistry.all where feature.category == category {
                var views: [NSView] = [bodyLabel(
                    feature.isExcluded
                        ? "—  \(feature.title) (not in tutorial)"
                        : "✓  \(feature.title)")]
                for lessonID in feature.lessonIDs {
                    let button = ThemedButton(
                        title: "Lesson \(lessonID)",
                        target: self, action: #selector(coverageLessonAction(_:)))
                    button.tag = lessonID
                    StudioTheme.style(button, as: .secondary)
                    button.toolTip = "Scroll to Lesson \(lessonID)"
                    views.append(button)
                }
                let row = StudioTheme.row(views, spacing: StudioTheme.spacingS)
                stack.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            }
        }
        return stack
    }

    private func bulletList(_ lines: [String]) -> NSView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = StudioTheme.spacingS
        stack.translatesAutoresizingMaskIntoConstraints = false
        for line in lines {
            let label = bodyLabel("•  \(line)")
            stack.addArrangedSubview(label)
            label.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        return stack
    }

    private func paletteGrid() -> NSView {
        // Four swatches per row: color chip + palette name (usable
        // anywhere a color is accepted, e.g. MCP / fill names).
        var rows: [[NSView]] = []
        var row: [NSView] = []
        for color in GlassLungTemplate.palette {
            let swatch = NSView()
            swatch.wantsLayer = true
            swatch.layer?.backgroundColor = NSColor(
                srgbRed: CGFloat(color.vec4.x),
                green: CGFloat(color.vec4.y),
                blue: CGFloat(color.vec4.z),
                alpha: 1).cgColor
            swatch.layer?.cornerRadius = 4
            swatch.layer?.borderColor = StudioTheme.hairline.cgColor
            swatch.layer?.borderWidth = 1
            swatch.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                swatch.widthAnchor.constraint(equalToConstant: 22),
                swatch.heightAnchor.constraint(equalToConstant: 22),
            ])
            let name = NSTextField(labelWithString: color.name)
            name.font = StudioTheme.smallFont
            name.textColor = StudioTheme.textSecondary
            row.append(StudioTheme.row([swatch, name], spacing: StudioTheme.spacingXS))
            if row.count == 4 {
                rows.append(row)
                row = []
            }
        }
        if !row.isEmpty {
            while row.count < 4 { row.append(NSView()) }
            rows.append(row)
        }
        let grid = NSGridView(views: rows)
        grid.rowSpacing = StudioTheme.spacingS
        grid.columnSpacing = StudioTheme.spacingL
        grid.translatesAutoresizingMaskIntoConstraints = false
        return grid
    }

    private func bodyLabel(_ text: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = NSFont.systemFont(ofSize: 13)
        label.textColor = StudioTheme.textPrimary
        label.lineBreakMode = .byWordWrapping
        label.maximumNumberOfLines = 0
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }

    private func captionLabel(_ text: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = StudioTheme.smallFont
        label.textColor = StudioTheme.textSecondary
        label.lineBreakMode = .byWordWrapping
        label.maximumNumberOfLines = 0
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }
}
#endif
