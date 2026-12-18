#if os(macOS)
import AppKit
import ImageIO
import ToonCore
import ToonMetal
import UniformTypeIdentifiers

/// What the Copilot panel needs from the 2D window: the open document,
/// where it lives, and where the playhead/selection are. Applying a
/// changed document goes back through the window so undo/dirty/views
/// stay consistent.
struct CopilotContext {
    var document: TwoDAnimationDocument
    var documentURL: URL?
    var selectedLayerID: UUID?
    var currentFrame: Int
}

/// The AI Copilot panel. Honest by design: the studio has no image
/// generation API, so this panel (a) prepares perfect request packages
/// for an external AI (Muse via MCP) and imports the results as cels,
/// and (b) runs on-device assists — blend inbetween, palette cleanup,
/// director check — that need no API at all.
@MainActor
final class CopilotPanelWindow: NSObject, NSWindowDelegate {
    var contextProvider: (() -> CopilotContext?)?
    var applyDocument: ((TwoDAnimationDocument) -> Void)?

    private var window: NSWindow?
    private let descriptionView = NSTextView()
    private let actionPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let characterPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let stylePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let customLockField = NSTextField(string: "")
    private let celCountField = NSTextField(string: "4")
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private let directorView = NSTextView()

    func show() {
        if window == nil { buildWindow() }
        refreshStatus()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
    }

    // MARK: Layout

    private func buildWindow() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 760),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered, defer: false)
        window.title = "AI Copilot"
        StudioTheme.apply(to: window)
        window.minSize = NSSize(width: 460, height: 560)
        window.delegate = self
        window.isReleasedWhenClosed = false
        self.window = window

        let intro = NSTextField(wrappingLabelWithString:
            "Describe the cels you need. Prepare Request writes a brief "
            + "with character locks, palette and format rules into "
            + "copilot-requests/ in your project folder — hand it to "
            + "Muse (or any image AI), then Import Results brings the "
            + "finished cels back onto the exposure sheet. The assists "
            + "below run on this Mac, no AI needed.")
        intro.font = StudioTheme.bodyFont
        intro.textColor = StudioTheme.textSecondary

        descriptionView.font = StudioTheme.bodyFont
        descriptionView.textColor = StudioTheme.textPrimary
        descriptionView.backgroundColor = StudioTheme.raised
        descriptionView.isRichText = false
        descriptionView.textContainerInset = NSSize(width: 8, height: 8)
        let descriptionScroll = NSScrollView()
        descriptionScroll.documentView = descriptionView
        descriptionScroll.hasVerticalScroller = true
        descriptionScroll.borderType = .noBorder
        descriptionScroll.heightAnchor.constraint(equalToConstant: 84).isActive = true

        for (popup, titles) in [
            (actionPopup, CopilotAction.allCases.map(\.displayName)),
            (characterPopup, CopilotCharacter.allCases.map(\.displayName)),
            (stylePopup, CopilotStyle.allCases.map(\.displayName)),
        ] {
            popup.addItems(withTitles: titles)
            StudioTheme.stylePopup(popup)
        }
        customLockField.placeholderString = "Custom lock (only for Custom lock…)"
        StudioTheme.styleField(customLockField)
        customLockField.alignment = .left
        StudioTheme.styleField(celCountField)
        celCountField.widthAnchor.constraint(equalToConstant: 52).isActive = true

        let requestStack = NSStackView(views: [
            intro,
            StudioTheme.fieldLabel("Scene description — what happens, beat by beat"),
            descriptionScroll,
            labeled("Action", actionPopup),
            labeled("Character lock", characterPopup),
            customLockField,
            labeled("Style", stylePopup),
            labeled("Cels to generate", celCountField),
            buttonRow([
                makeButton("Prepare Request", symbol: "wand.and.stars",
                           #selector(prepareRequest), primary: true),
                makeButton("Import Results…", symbol: "tray.and.arrow.down",
                           #selector(importResults)),
            ]),
        ])
        requestStack.orientation = .vertical
        requestStack.alignment = .leading
        requestStack.spacing = StudioTheme.spacingS
        for view in requestStack.arrangedSubviews {
            view.widthAnchor.constraint(
                equalTo: requestStack.widthAnchor).isActive = true
        }

        let assistsStack = NSStackView(views: [
            NSTextField(wrappingLabelWithString:
                "Blend Inbetween crossfades the two raster cels around the "
                + "playhead (a dissolve, not a drawn inbetween). Palette "
                + "Cleanup pulls the current cel toward the Glass Lung "
                + "palette on a new layer. Director Check reads your "
                + "timing, camera and look and suggests fixes."),
            buttonRow([
                makeButton("Blend Inbetween", symbol: "circle.lefthalf.filled",
                           #selector(blendInbetween)),
                makeButton("Palette Cleanup", symbol: "paintpalette",
                           #selector(paletteCleanup)),
                makeButton("Director Check", symbol: "clapperboard",
                           #selector(directorCheck), primary: true),
            ]),
        ])
        assistsStack.orientation = .vertical
        assistsStack.alignment = .leading
        assistsStack.spacing = StudioTheme.spacingS
        (assistsStack.arrangedSubviews[0] as? NSTextField)?.font = StudioTheme.bodyFont
        (assistsStack.arrangedSubviews[0] as? NSTextField)?.textColor =
            StudioTheme.textSecondary
        for view in assistsStack.arrangedSubviews {
            view.widthAnchor.constraint(
                equalTo: assistsStack.widthAnchor).isActive = true
        }

        directorView.font = StudioTheme.bodyFont
        directorView.textColor = StudioTheme.textPrimary
        directorView.backgroundColor = StudioTheme.panel
        directorView.isEditable = false
        directorView.textContainerInset = NSSize(width: 10, height: 10)
        let directorScroll = NSScrollView()
        directorScroll.documentView = directorView
        directorScroll.hasVerticalScroller = true
        directorScroll.borderType = .noBorder
        directorScroll.heightAnchor.constraint(equalToConstant: 180).isActive = true

        statusLabel.font = StudioTheme.smallFont
        statusLabel.textColor = StudioTheme.accent

        let content = NSStackView(views: [
            StudioTheme.sectionCard(title: "Ask an AI for cels", content: requestStack),
            StudioTheme.sectionCard(title: "On-device assists", content: assistsStack),
            StudioTheme.sectionCard(title: "Director check", content: directorScroll),
            statusLabel,
        ])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = StudioTheme.spacingM
        content.translatesAutoresizingMaskIntoConstraints = false
        for view in content.arrangedSubviews {
            view.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        }

        let scroll = NSScrollView()
        scroll.documentView = content
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        let root = NSView()
        root.wantsLayer = true
        root.layer?.backgroundColor = StudioTheme.background.cgColor
        root.addSubview(scroll)
        window.contentView = root
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            scroll.topAnchor.constraint(equalTo: root.topAnchor, constant: 12),
            scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12),
            content.widthAnchor.constraint(equalTo: scroll.widthAnchor),
        ])
        window.center()
    }

    private func labeled(_ title: String, _ control: NSView) -> NSStackView {
        let label = StudioTheme.fieldLabel(title)
        label.widthAnchor.constraint(equalToConstant: 130).isActive = true
        let row = NSStackView(views: [label, control])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = StudioTheme.spacingS
        return row
    }

    private func buttonRow(_ buttons: [NSButton]) -> NSStackView {
        let row = NSStackView(views: buttons)
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = StudioTheme.spacingS
        return row
    }

    private func makeButton(
        _ title: String, symbol: String, _ action: Selector, primary: Bool = false
    ) -> NSButton {
        let button = ThemedButton(title: title, target: self, action: action)
        button.image = StudioTheme.symbolImage(symbol, accessibilityDescription: title)
        button.imagePosition = .imageLeading
        button.toolTip = title
        button.setAccessibilityLabel(title)
        StudioTheme.style(button, as: primary ? .primary : .secondary)
        return button
    }

    private func setStatus(_ text: String) {
        statusLabel.stringValue = text
    }

    private func refreshStatus() {
        guard let context = contextProvider?() else {
            setStatus("Open a 2D scene first, then ask the copilot.")
            return
        }
        if let url = context.documentURL {
            let pending = CopilotPackage.list(
                inProjectFolder: url.deletingLastPathComponent())
                .filter { $0.request.status == .pending }
            let waiting = pending.filter { $0.resultCount > 0 }
            if !waiting.isEmpty {
                setStatus("\(waiting.count) request(s) have results waiting — "
                    + "Import Results brings them in.")
                return
            }
            if !pending.isEmpty {
                setStatus("\(pending.count) request(s) pending in copilot-requests/.")
                return
            }
        }
        setStatus("Scene \"\(context.document.name)\" · frame \(context.currentFrame). "
            + "Describe the beat and Prepare Request.")
    }

    // MARK: Request loop

    @objc private func prepareRequest() {
        guard let context = contextProvider?() else {
            setStatus("Open a 2D scene first."); return
        }
        let action = CopilotAction.allCases[actionPopup.indexOfSelectedItem]
        let character = CopilotCharacter.allCases[characterPopup.indexOfSelectedItem]
        let style = CopilotStyle.allCases[stylePopup.indexOfSelectedItem]
        let layerName = context.selectedLayerID.flatMap { id in
            context.document.layers.first { $0.id == id }?.name
        }
        let references = referenceImages(for: action, context: context)
        let request = CopilotRequest(
            sceneName: context.document.name,
            documentPath: context.documentURL?.path,
            description: descriptionView.string
                .trimmingCharacters(in: .whitespacesAndNewlines),
            action: action,
            character: character,
            customLock: customLockField.stringValue,
            style: style,
            celCount: max(1, Int(celCountField.stringValue) ?? 4),
            holdFrames: 2,
            targetLayerName: layerName ?? "Cels",
            targetFrame: context.currentFrame,
            referenceFiles: references.map(\.fileName))

        let projectFolder: URL
        if let url = context.documentURL {
            projectFolder = url.deletingLastPathComponent()
        } else {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.prompt = "Choose Project Folder"
            panel.message = "Where should copilot-requests/ live? "
                + "(Save the scene first to skip this next time.)"
            StudioWorkspace.prepare(panel, folder: StudioWorkspace.scenesURL)
            guard panel.runModal() == .OK, let chosen = panel.url else { return }
            projectFolder = chosen
        }
        do {
            let folder = try CopilotPackage.write(
                request, inProjectFolder: projectFolder, references: references)
            setStatus("Request ready: \(folder.path)\n"
                + "Give brief.md to Muse (or let Muse find it via "
                + "studio_2d_copilot_list_requests), then Import Results.")
            NSWorkspace.shared.activateFileViewerSelecting([folder])
        } catch {
            setStatus("Could not write request: \(error.localizedDescription)")
        }
    }

    /// Reference cels copied into the package: neighbouring keys for
    /// inbetweens, the current cel for cleanup/style reference.
    private func referenceImages(
        for action: CopilotAction, context: CopilotContext
    ) -> [(fileName: String, data: Data)] {
        guard let layerID = context.selectedLayerID,
              let layer = context.document.layers.first(where: { $0.id == layerID })
        else { return [] }
        let sorted = layer.cels.sorted { $0.frame < $1.frame }
        var chosen: [(String, TwoDCel)] = []
        switch action {
        case .inbetweens:
            if let before = sorted.last(where: { $0.frame <= context.currentFrame }) {
                chosen.append(("key_before_frame_\(before.frame)", before))
            }
            if let after = sorted.first(where: { $0.frame > context.currentFrame }) {
                chosen.append(("key_after_frame_\(after.frame)", after))
            }
        case .cleanup, .keyCels, .background:
            if let current = layer.exposedCel(atFrame: context.currentFrame) {
                chosen.append(("reference_frame_\(current.frame)", current))
            }
        }
        return chosen.compactMap { name, cel in
            guard let raster = cel.images.first,
                  let url = resolve(raster.filePath, context: context),
                  let data = try? Data(contentsOf: url) else { return nil }
            let ext = url.pathExtension.isEmpty ? "png" : url.pathExtension
            return ("\(name).\(ext)", data)
        }
    }

    @objc private func importResults() {
        guard let context = contextProvider?() else {
            setStatus("Open a 2D scene first."); return
        }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Import Results"
        panel.message = "Pick the request package folder (or a folder of result images)."
        if let url = context.documentURL {
            panel.directoryURL = url.deletingLastPathComponent()
                .appendingPathComponent(CopilotPackage.requestsFolderName)
        } else {
            StudioWorkspace.prepare(panel, folder: StudioWorkspace.scenesURL)
        }
        guard panel.runModal() == .OK, let folder = panel.url else { return }

        let request = try? CopilotPackage.load(at: folder)
        let images = CopilotPackage.resultImages(inPackage: folder)
        guard !images.isEmpty else {
            setStatus("No result images in \(folder.lastPathComponent)/results yet — "
                + "the AI drops cel_001, cel_002, … there first.")
            return
        }
        var document = context.document
        let layerName = request?.targetLayerName
        let layerID = layerName.flatMap { name in
            document.layers.first { $0.name == name }?.id
        } ?? context.selectedLayerID
            ?? document.layers.last(where: { $0.kind != .switchGroup })?.id
        guard let layerID else { setStatus("No layer to import onto."); return }
        let frame = request?.targetFrame ?? context.currentFrame
        let hold = request?.holdFrames ?? 2
        let stored = images.map { storedPath(for: $0, context: context) }
        guard document.importRasterSequence(
            filePaths: stored, toLayer: layerID,
            startingAtFrame: frame, holdFrames: hold
        ) else {
            setStatus("Import failed at frame \(frame) — check the layer is a drawing layer.")
            return
        }
        applyDocument?(document)
        if var request {
            request.status = .fulfilled
            request.resultFiles = images.map(\.lastPathComponent)
            try? CopilotPackage.save(request, inPackage: folder)
        }
        setStatus("Imported \(images.count) cel(s) on twos at frame \(frame). "
            + "Press Play, then retime on the exposure sheet.")
    }

    // MARK: On-device assists

    @objc private func blendInbetween() {
        guard let context = contextProvider?(),
              let layerID = context.selectedLayerID,
              let layer = context.document.layers.first(where: { $0.id == layerID })
        else { setStatus("Select a cel layer first."); return }
        let sorted = layer.cels.sorted { $0.frame < $1.frame }
        guard let before = sorted.last(where: { $0.frame <= context.currentFrame }),
              let after = sorted.first(where: { $0.frame > context.currentFrame }),
              let beforeRaster = before.images.first,
              let afterRaster = after.images.first,
              let beforeURL = resolve(beforeRaster.filePath, context: context),
              let afterURL = resolve(afterRaster.filePath, context: context),
              let beforeBuffer = Self.loadBuffer(beforeURL),
              let afterBuffer = Self.loadBuffer(afterURL, matching: beforeBuffer)
        else {
            setStatus("Blend needs a raster cel at/before the playhead and "
                + "another after it on the selected layer.")
            return
        }
        guard let blended = beforeBuffer.blendedParallel(with: afterBuffer, t: 0.5, threads: TwoDPerformanceStore.settings.resolvedThreads()),
              let output = outputURL(
                name: "blend_\(before.frame)_\(after.frame).png", context: context),
              Self.writePNG(blended, to: output)
        else { setStatus("Blend failed writing the inbetween image."); return }

        var document = context.document
        guard let inserted = document.insertRasterCelBetween(
            filePath: storedPath(for: output, context: context),
            layerID: layerID, firstFrame: before.frame, secondFrame: after.frame)
        else { setStatus("Could not insert the blend cel."); return }
        applyDocument?(document)
        setStatus("Blend inbetween inserted at frame \(inserted) "
            + "(crossfade of frames \(before.frame) and \(after.frame)). "
            + "Draw over it on Paint / fixes to make it a real inbetween.")
    }

    @objc private func paletteCleanup() {
        guard let context = contextProvider?(),
              let layerID = context.selectedLayerID,
              let layer = context.document.layers.first(where: { $0.id == layerID }),
              let cel = layer.exposedCel(atFrame: context.currentFrame),
              let raster = cel.images.first,
              let url = resolve(raster.filePath, context: context),
              let buffer = Self.loadBuffer(url),
              let cleaned = buffer.paletteCleanedParallel(threads: TwoDPerformanceStore.settings.resolvedThreads()),
              let output = outputURL(
                name: "cleanup_\(cel.frame).png", context: context),
              Self.writePNG(cleaned, to: output)
        else {
            setStatus("Cleanup needs a raster cel at the playhead on the selected layer.")
            return
        }
        var document = context.document
        var name = "Cleanup"
        var suffix = 2
        while document.layers.contains(where: { $0.name == name }) {
            name = "Cleanup \(suffix)"; suffix += 1
        }
        let cleanupLayer = TwoDLayer(name: name, kind: .drawing)
        document.layers.append(cleanupLayer)
        guard document.importRasterImage(
            TwoDRasterImage(
                filePath: storedPath(for: output, context: context),
                position: raster.position, size: raster.size),
            toLayer: cleanupLayer.id, atFrame: cel.frame)
        else { setStatus("Could not place the cleaned cel."); return }
        applyDocument?(document)
        setStatus("Cleaned cel on new layer \"\(name)\" — original untouched. "
            + "Hide/delete the layer to compare.")
    }

    @objc private func directorCheck() {
        guard let context = contextProvider?() else {
            setStatus("Open a 2D scene first."); return
        }
        let suggestions = DirectorCheck.analyze(context.document)
        let text = NSMutableAttributedString()
        for suggestion in suggestions {
            let marker = suggestion.severity == .warning ? "⚠ " : "• "
            text.append(NSAttributedString(
                string: marker + suggestion.title + "\n",
                attributes: [
                    .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
                    .foregroundColor: suggestion.severity == .warning
                        ? StudioTheme.accent : StudioTheme.textPrimary,
                ]))
            text.append(NSAttributedString(
                string: suggestion.detail + "\n\n",
                attributes: [
                    .font: StudioTheme.bodyFont,
                    .foregroundColor: StudioTheme.textSecondary,
                ]))
        }
        directorView.textStorage?.setAttributedString(text)
        directorView.scrollToBeginningOfDocument(nil)
        setStatus("Director check: \(suggestions.count) note(s) for "
            + "\"\(context.document.name)\".")
    }

    // MARK: Paths + pixels

    private func resolve(_ filePath: String, context: CopilotContext) -> URL? {
        if filePath.hasPrefix("/") { return URL(fileURLWithPath: filePath) }
        return context.documentURL?.deletingLastPathComponent()
            .appendingPathComponent(filePath)
    }

    private func storedPath(for url: URL, context: CopilotContext) -> String {
        guard let documentURL = context.documentURL else { return url.path }
        let folder = documentURL.deletingLastPathComponent().path
        if url.path.hasPrefix(folder + "/") {
            return String(url.path.dropFirst(folder.count + 1))
        }
        return url.path
    }

    private func outputURL(name: String, context: CopilotContext) -> URL? {
        let base = context.documentURL?.deletingLastPathComponent()
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let folder = base.appendingPathComponent("copilot-output", isDirectory: true)
        do {
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true)
        } catch { return nil }
        return folder.appendingPathComponent(name)
    }

    /// Decodes an image file into an RGBA buffer, optionally resampled
    /// to match another buffer's size (blend partners may differ).
    private static func loadBuffer(
        _ url: URL, matching other: TwoDRGBABuffer? = nil
    ) -> TwoDRGBABuffer? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }
        let width = other?.width ?? image.width
        let height = other?.height ?? image.height
        guard width > 0, height > 0 else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(
            data: &pixels, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return TwoDRGBABuffer(width: width, height: height, pixels: pixels)
    }

    private static func writePNG(_ buffer: TwoDRGBABuffer, to url: URL) -> Bool {
        var pixels = buffer.pixels
        guard let context = CGContext(
            data: &pixels, width: buffer.width, height: buffer.height,
            bitsPerComponent: 8, bytesPerRow: buffer.width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let image = context.makeImage(),
              let data = NSBitmapImageRep(cgImage: image)
                .representation(using: .png, properties: [:])
        else { return false }
        do { try data.write(to: url, options: .atomic); return true }
        catch { return false }
    }
}
#endif
