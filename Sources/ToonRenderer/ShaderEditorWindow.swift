#if os(macOS)
import AppKit
import ToonCore
import ToonMetal
import UniformTypeIdentifiers

/// The shader editor: Metal code on the left, a live preview, the sliders and
/// a guide on the right. Code that compiles goes straight into the scene; a
/// mistake is explained while the last working version keeps running.
@MainActor
final class ShaderEditorWindow: NSObject, NSWindowDelegate, NSTextViewDelegate, NSTextFieldDelegate {
    var contextProvider: (() -> ShadersWindow.Context?)?
    /// Changes the shader in the scene. The flag joins quick edits into one undo step.
    var applyChange: ((Bool, (inout TwoDShaderEntry) -> Void) -> Void)?

    private var window: NSWindow?
    private var shaderID: UUID?
    private var layerID: UUID?
    private let nameField = NSTextField()
    private let examplesPopup = NSPopUpButton(frame: .zero, pullsDown: true)
    private let textView = NSTextView()
    private let problemLabel = NSTextField(wrappingLabelWithString: "")
    private let previewView = NSImageView()
    private let playCheckbox = NSButton(checkboxWithTitle: "Play preview", target: nil, action: nil)
    private let texturePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let colorWell = NSColorWell()
    private var sliders: [(key: WritableKeyPath<TwoDShaderParameters, Float>, slider: NSSlider)] = []
    private let imageCache = TwoDImageCache()

    /// Code that does not compile yet, kept while the app is open.
    private var drafts: [UUID: String] = [:]
    /// The code last read from or written to the scene.
    private var sceneSource = ""
    private var compileTimer: Timer?
    private var previewTimer: Timer?
    private var playTimer: Timer?
    private var playFrame = 0
    private var checkNumber = 0

    // MARK: Showing

    func show(shaderID: UUID, layerID: UUID?) {
        if window == nil { buildWindow() }
        if shaderID != self.shaderID { flush() }
        self.shaderID = shaderID
        self.layerID = layerID
        guard let entry = entry() else { return }
        sceneSource = entry.source
        setCode(drafts[shaderID] ?? entry.source)
        refresh()
        check()
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(textView)
        updatePlaying()
    }

    /// Reads the shader again after the scene changed.
    func refresh() {
        guard let window, window.isVisible || shaderID != nil else { return }
        guard let entry = entry() else {
            shaderID = nil
            window.orderOut(nil)
            updatePlaying()
            return
        }
        window.title = "Shader Editor: \(entry.displayName)"
        if nameField.currentEditor() == nil { nameField.stringValue = entry.name }
        for item in sliders { item.slider.floatValue = entry.parameters[keyPath: item.key] }
        colorWell.color = NSColor(
            srgbRed: CGFloat(entry.parameters.color.x), green: CGFloat(entry.parameters.color.y),
            blue: CGFloat(entry.parameters.color.z), alpha: 1)
        TextureMenu.select(entry.texture ?? "", in: texturePopup)
        // Undo, or an AI tool, changed the code.
        if entry.source != sceneSource {
            sceneSource = entry.source
            drafts[entry.id] = nil
            setCode(entry.source)
            check()
        }
        schedulePreview()
    }

    private func entry() -> TwoDShaderEntry? {
        guard let shaderID else { return nil }
        return contextProvider?()?.document.shaderStack(forLayer: layerID)
            .first { $0.id == shaderID && $0.kind == .custom }
    }

    func windowWillClose(_ notification: Notification) {
        flush()
        playTimer?.invalidate()
        playTimer = nil
    }

    // MARK: Layout

    private func buildWindow() {
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: min(1080, visible.width - 40), height: min(720, visible.height - 40)),
            styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        StudioTheme.apply(to: window)
        window.minSize = NSSize(width: 760, height: 480)
        window.center()
        window.setFrameAutosaveName("ToonStudio.ShaderEditorWindow")
        ShadersWindow.clampToScreen(window)
        window.delegate = self
        window.isReleasedWhenClosed = false
        self.window = window

        nameField.placeholderString = "Shader name"
        StudioTheme.styleField(nameField)
        nameField.delegate = self
        nameField.setAccessibilityLabel("Shader name")
        nameField.widthAnchor.constraint(greaterThanOrEqualToConstant: 150).isActive = true

        // The first item of a pull-down menu is its title.
        examplesPopup.addItem(withTitle: "Start From")
        for template in TwoDShaderTemplate.all {
            examplesPopup.addItem(withTitle: template.id == TwoDShaderTemplate.starter.id ? "Simple Example" : template.name)
            examplesPopup.lastItem?.representedObject = template.id
            examplesPopup.lastItem?.toolTip = template.summary
        }
        StudioTheme.stylePopup(examplesPopup)
        examplesPopup.target = self
        examplesPopup.action = #selector(useExample)
        examplesPopup.toolTip = "Replace the code with an example you can change"

        let open = ThemedButton(title: "Open…", target: self, action: #selector(openFile))
        let save = ThemedButton(title: "Save As…", target: self, action: #selector(saveFile))
        StudioTheme.style(open, as: .secondary)
        StudioTheme.style(save, as: .secondary)
        open.toolTip = "Load shader code from a file"
        save.toolTip = "Save this shader's code to use in another scene"
        let bar = StudioTheme.row([nameField, examplesPopup, open, save])

        let codeScroll = NSScrollView()
        codeScroll.hasVerticalScroller = true
        codeScroll.borderType = .noBorder
        textView.isRichText = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.usesFindBar = true
        textView.font = Self.codeFont
        textView.backgroundColor = StudioTheme.background
        textView.textColor = StudioTheme.textPrimary
        textView.insertionPointColor = StudioTheme.textPrimary
        textView.textContainerInset = NSSize(width: 6, height: 8)
        textView.autoresizingMask = [.width]
        textView.isVerticallyResizable = true
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        textView.delegate = self
        textView.setAccessibilityLabel("Shader code")
        codeScroll.documentView = textView
        codeScroll.setContentHuggingPriority(.defaultLow, for: .vertical)

        problemLabel.font = StudioTheme.bodyFont
        problemLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let code = NSStackView(views: [bar, codeScroll, problemLabel])
        code.orientation = .vertical
        code.alignment = .leading
        code.spacing = StudioTheme.spacingS
        codeScroll.widthAnchor.constraint(equalTo: code.widthAnchor).isActive = true

        previewView.imageScaling = .scaleProportionallyUpOrDown
        previewView.wantsLayer = true
        previewView.layer?.backgroundColor = StudioTheme.background.cgColor
        previewView.layer?.cornerRadius = 6
        previewView.setAccessibilityLabel("Preview of the shader on the current frame")
        previewView.heightAnchor.constraint(equalToConstant: 190).isActive = true
        previewView.widthAnchor.constraint(equalToConstant: 330).isActive = true
        StudioTheme.styleCheckbox(playCheckbox)
        playCheckbox.target = self
        playCheckbox.action = #selector(playChanged)
        playCheckbox.toolTip = "Run through the scene's frames to see the shader move"

        let side = NSStackView(views: [previewView, playCheckbox])
        side.orientation = .vertical
        side.alignment = .leading
        side.spacing = StudioTheme.spacingS
        let rows: [(String, WritableKeyPath<TwoDShaderParameters, Float>, Double, Double)] = [
            ("Strength", \.strength, 0, 1), ("Threshold", \.threshold, 0, 1),
            ("Density", \.density, 0, 1), ("Direction", \.direction, -180, 180),
        ]
        for (title, key, low, high) in rows {
            let slider = NSSlider(value: low, minValue: low, maxValue: high, target: self, action: #selector(sliderChanged(_:)))
            StudioTheme.styleSlider(slider)
            slider.tag = sliders.count
            slider.setAccessibilityLabel(title)
            slider.widthAnchor.constraint(equalToConstant: 230).isActive = true
            sliders.append((key, slider))
            side.addArrangedSubview(labelled(title, slider))
        }
        colorWell.target = self
        colorWell.action = #selector(colorChanged)
        colorWell.setAccessibilityLabel("Color")
        side.addArrangedSubview(labelled("Color", colorWell))
        TextureMenu.fill(texturePopup, leading: [("None", "")])
        StudioTheme.stylePopup(texturePopup)
        texturePopup.target = self
        texturePopup.action = #selector(textureChanged)
        texturePopup.setAccessibilityLabel("Texture")
        side.addArrangedSubview(labelled("Texture", texturePopup))

        let guide = NSTextView(frame: NSRect(x: 0, y: 0, width: 330, height: 100))
        guide.isEditable = false
        guide.string = TwoDShaderTemplate.reference
        guide.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        guide.textColor = StudioTheme.textSecondary
        guide.backgroundColor = StudioTheme.background
        guide.textContainerInset = NSSize(width: 4, height: 6)
        guide.autoresizingMask = [.width]
        guide.isVerticallyResizable = true
        guide.setAccessibilityLabel("What a shader can use")
        let guideScroll = NSScrollView(frame: guide.frame)
        guideScroll.hasVerticalScroller = true
        guideScroll.scrollerStyle = .overlay
        guideScroll.documentView = guide
        guideScroll.setContentHuggingPriority(.defaultLow, for: .vertical)
        guideScroll.widthAnchor.constraint(equalToConstant: 330).isActive = true
        guideScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 60).isActive = true
        side.addArrangedSubview(guideScroll)

        let content = NSView()
        content.wantsLayer = true
        content.layer?.backgroundColor = StudioTheme.background.cgColor
        for view in [code, side] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            code.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
            code.topAnchor.constraint(equalTo: content.topAnchor, constant: 14),
            code.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -14),
            side.leadingAnchor.constraint(equalTo: code.trailingAnchor, constant: 14),
            side.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
            side.topAnchor.constraint(equalTo: content.topAnchor, constant: 14),
            side.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -14),
            side.widthAnchor.constraint(equalToConstant: 330),
        ])
        window.contentView = content
    }

    private func labelled(_ title: String, _ control: NSView) -> NSStackView {
        let label = StudioTheme.fieldLabel(title)
        label.widthAnchor.constraint(equalToConstant: 76).isActive = true
        return StudioTheme.row([label, control])
    }

    // MARK: Code

    private static let codeFont = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)

    private static let colors: [(NSRegularExpression, NSColor)] = [
        (#"\b\d+(\.\d+)?f?\b"#, NSColor.systemOrange),
        (#"\b(float|float2|float3|float4|float2x2|float3x3|int|int2|uint|bool|const|constant|if|else|for|while|return|break|continue|struct|inline|true|false|void)\b"#, NSColor.systemPink),
        (#"\b(shade|ShaderInput|Canvas|WaveResult|in|canvas)\b"#, NSColor.systemTeal),
        (#"//[^\n]*|/\*[\s\S]*?\*/"#, NSColor.systemGray),
    ].map { (try! NSRegularExpression(pattern: $0.0), $0.1) }

    private func setCode(_ code: String) {
        textView.string = code
        textView.undoManager?.removeAllActions(withTarget: textView)
        colorCode()
    }

    /// `problemLine` gets a red background.
    private func colorCode(problemLine: Int? = nil) {
        guard let storage = textView.textStorage else { return }
        let text = storage.string as NSString
        let all = NSRange(location: 0, length: text.length)
        storage.beginEditing()
        storage.setAttributes([.font: Self.codeFont, .foregroundColor: StudioTheme.textPrimary], range: all)
        for (pattern, color) in Self.colors {
            for match in pattern.matches(in: storage.string, range: all) {
                storage.addAttribute(.foregroundColor, value: color, range: match.range)
            }
        }
        if let problemLine {
            var line = 1, start = 0
            while line < problemLine, start < text.length {
                start = NSMaxRange(text.lineRange(for: NSRange(location: start, length: 0)))
                line += 1
            }
            if line == problemLine, start < text.length {
                storage.addAttribute(
                    .backgroundColor, value: NSColor.systemRed.withAlphaComponent(0.3),
                    range: text.lineRange(for: NSRange(location: start, length: 0)))
            }
        }
        storage.endEditing()
    }

    func textDidChange(_ notification: Notification) {
        if let shaderID { drafts[shaderID] = textView.string }
        colorCode()
        compileTimer?.invalidate()
        compileTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
    }

    /// Return keeps the indent of the line above; Tab types four spaces.
    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.insertTab(_:)) {
            textView.insertText("    ", replacementRange: textView.selectedRange())
            return true
        }
        if selector == #selector(NSResponder.insertNewline(_:)) {
            let text = textView.string as NSString
            let caret = textView.selectedRange().location
            let start = text.lineRange(for: NSRange(location: caret, length: 0)).location
            let before = text.substring(with: NSRange(location: start, length: caret - start))
            var indent = String(before.prefix { $0 == " " })
            if before.trimmingCharacters(in: .whitespaces).hasSuffix("{") { indent += "    " }
            textView.insertText("\n" + indent, replacementRange: textView.selectedRange())
            return true
        }
        return false
    }

    /// Compiles away from the main thread, then puts working code in the scene.
    private func check() {
        compileTimer?.invalidate()
        compileTimer = nil
        guard let shaderID else { return }
        checkNumber += 1
        let number = checkNumber, code = textView.string
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let problem = TwoDShaderPipeline.problem(in: code)
            DispatchQueue.main.async {
                guard let self, number == self.checkNumber, shaderID == self.shaderID else { return }
                self.finish(code, problem)
            }
        }
    }

    private func finish(_ code: String, _ problem: TwoDShaderProblem?) {
        if let problem {
            problemLabel.textColor = .systemRed
            let place = problem.line.map { "Line \($0): " } ?? ""
            problemLabel.stringValue = "\(place)\(problem.message)\nThe last working version stays in the scene."
            colorCode(problemLine: problem.line)
            return
        }
        problemLabel.textColor = StudioTheme.textSecondary
        problemLabel.stringValue = "The shader works and is in the scene."
        if let shaderID { drafts[shaderID] = nil }
        guard code != sceneSource else { return }
        sceneSource = code
        applyChange?(true) { $0.source = code }
    }

    /// Finishes a check that is still waiting, before leaving this shader.
    private func flush() {
        guard compileTimer != nil else { return }
        compileTimer?.invalidate()
        compileTimer = nil
        checkNumber += 1
        let code = textView.string
        finish(code, TwoDShaderPipeline.problem(in: code))
    }

    private func replaceCode(_ code: String) {
        let all = NSRange(location: 0, length: (textView.string as NSString).length)
        // Through the text view, so Undo brings the old code back.
        guard textView.shouldChangeText(in: all, replacementString: code) else { return }
        textView.replaceCharacters(in: all, with: code)
        textView.didChangeText()
        check()
    }

    // MARK: Actions

    @objc private func useExample() {
        guard let id = examplesPopup.selectedItem?.representedObject as? String,
              let template = TwoDShaderTemplate.named(id) else { return }
        applyChange?(false) {
            $0.name = template.name
            $0.parameters = template.parameters
            $0.texture = template.texture
        }
        replaceCode(template.source)
    }

    @objc private func openFile() {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "metal"), .plainText, .sourceCode].compactMap { $0 }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            guard let code = try? String(contentsOf: url, encoding: .utf8) else {
                self.problemLabel.textColor = .systemRed
                self.problemLabel.stringValue = "\(url.lastPathComponent) is not a text file."
                return
            }
            let name = url.deletingPathExtension().lastPathComponent
            self.applyChange?(false) { $0.name = String(name.prefix(200)) }
            self.replaceCode(code)
        }
    }

    @objc private func saveFile() {
        guard let window, let entry = entry() else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "metal") ?? .plainText]
        panel.nameFieldStringValue = entry.displayName.replacingOccurrences(of: "/", with: "-")
        let code = textView.string
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            do { try code.write(to: url, atomically: true, encoding: .utf8) } catch {
                self?.problemLabel.textColor = .systemRed
                self?.problemLabel.stringValue = "Could not save: \(error.localizedDescription)"
            }
        }
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        let name = String(nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
        guard let entry = entry(), entry.name != name else { return }
        applyChange?(false) { $0.name = name }
    }

    @objc private func sliderChanged(_ sender: NSSlider) {
        let key = sliders[sender.tag].key, value = sender.floatValue
        applyChange?(true) { $0.parameters[keyPath: key] = value }
    }

    @objc private func colorChanged() {
        let color = colorWell.color.usingColorSpace(.sRGB) ?? .white
        applyChange?(true) {
            $0.parameters.color = Vec4(
                Float(color.redComponent), Float(color.greenComponent), Float(color.blueComponent), 1)
        }
    }

    @objc private func textureChanged() {
        guard let id = TextureMenu.selection(in: texturePopup) else { return }
        applyChange?(false) { $0.setTexture(id) }
    }

    // MARK: Preview

    @objc private func playChanged() {
        playFrame = contextProvider?()?.currentFrame ?? 0
        updatePlaying()
        schedulePreview()
    }

    private func updatePlaying() {
        playTimer?.invalidate()
        playTimer = nil
        guard playCheckbox.state == .on, window?.isVisible == true else { return }
        playTimer = Timer.scheduledTimer(withTimeInterval: 1 / 12, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let document = self.contextProvider?()?.document else { return }
                let step = max(1, Int((document.fps / 12).rounded()))
                self.playFrame += step
                if self.playFrame > document.endFrame { self.playFrame = document.startFrame }
                self.renderPreview()
            }
        }
    }

    private func schedulePreview() {
        guard playTimer == nil else { return }
        previewTimer?.invalidate()
        previewTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.renderPreview() }
        }
    }

    private func renderPreview() {
        guard let context = contextProvider?() else { return }
        let document = context.document
        let width = max(64, min(document.width, 440))
        let height = max(36, Int((Double(document.height) * Double(width) / Double(max(document.width, 1))).rounded()))
        let image = TwoDLookMedia.renderFrame(
            document: document, frame: playTimer == nil ? context.currentFrame : playFrame,
            width: width, height: height,
            documentDirectory: context.documentURL?.deletingLastPathComponent(),
            cache: imageCache, performance: TwoDPerformanceStore.settings)
        previewView.image = image.map {
            NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height))
        }
    }
}
#endif
