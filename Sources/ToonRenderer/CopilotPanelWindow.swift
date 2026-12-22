#if os(macOS)
import AppKit
import ImageIO
import Security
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

/// The AI Copilot panel. It generates cels directly with Google Gemini
/// (Nano Banana) or OpenAI (GPT Image) using a key from the panel
/// (stored in the macOS Keychain) or the environment, writes the images
/// into the project's request package, and imports them on twos right
/// away. Request-package export and manual import stay as fallbacks, and
/// on-device assists (blend, palette cleanup, director check) need no AI.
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
    private let providerPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let apiKeyField = NSSecureTextField(string: "")
    private let modelField = NSTextField(string: "")
    private var generateButton: NSButton?
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private let directorView = NSTextView()
    private let keychainService = "ToonStudio.Copilot"
    private var displayedProvider: CopilotImageProvider = .gemini
    private var isGenerating = false

    // AI Horde (free image generation)
    private let hordePromptView = NSTextView()
    private let hordeEndpointField = NSTextField(string: "")
    private let hordeModelField = NSTextField(string: "")
    private let hordeWidthField = NSTextField(string: "512")
    private let hordeHeightField = NSTextField(string: "512")
    private let hordeStepsField = NSTextField(string: "4")
    private let hordeKeyField = NSSecureTextField(string: "")
    private var hordeGenerateButton: NSButton?
    private var hordeCancelButton: NSButton?
    private let hordeStatusLabel = NSTextField(wrappingLabelWithString: "")
    private let hordeImageView = NSImageView()
    private let hordeLogView = NSTextView()
    private var hordeTask: Task<Void, Never>?
    private var isHordeGenerating = false
    private var hordeKeyWasRegistered = false
    private var lastHordeProgressSummary = ""

    // makemeshes (3D model generation)
    /// Called to place a generated GLB into the 3D scene. Returns true
    /// when the model was imported or opened in the 3D window.
    var importMeshIntoScene: ((URL) -> Bool)?
    private let meshPromptView = NSTextView()
    private let meshFacesPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let meshTexturePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let meshKeyField = NSSecureTextField(string: "")
    private var meshGenerateButton: NSButton?
    private var meshCancelButton: NSButton?
    private var meshOpenButton: NSButton?
    private var meshPlaceButton: NSButton?
    private let meshStatusLabel = NSTextField(wrappingLabelWithString: "")
    private let meshImageView = NSImageView()
    private let meshLogView = NSTextView()
    private var meshTask: Task<Void, Never>?
    private var isMeshGenerating = false
    private var lastMeshJob: MakeMeshesJob?
    private var lastMeshJobSummary = ""
    private var savedMeshGLBURL: URL?
    private var savedMeshPreviewURL: URL?

    func show() {
        if window == nil { buildWindow() }
        refreshStatus()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        hordeTask?.cancel()
        meshTask?.cancel()
        persistCurrentSettings()
        saveHordeSettings()
        saveMeshSettings()
        window = nil
    }

    // MARK: Layout

    private func buildWindow() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 980),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered, defer: false)
        window.title = "AI Copilot"
        StudioTheme.apply(to: window)
        window.minSize = NSSize(width: 500, height: 700)
        window.delegate = self
        window.isReleasedWhenClosed = false
        self.window = window

        let intro = NSTextField(wrappingLabelWithString:
            "Generate an image with AI Horde. A saved key on this Mac "
            + "defaults to 1024×576, 4 steps; a blank key uses the free "
            + "512×512 anonymous mode, and a refused larger request retries "
            + "at 512×512. Type a prompt (or \"generate image: …\") and "
            + "click Generate Image. The PNG saves under the scene "
            + "folder's generated/ folder and is added on a Generated "
            + "layer. The cel generator below can also draw with Gemini "
            + "or OpenAI if you add a key. The assists run on this Mac.")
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
            (providerPopup, CopilotImageProvider.allCases.map(\.displayName)),
        ] {
            popup.addItems(withTitles: titles)
            StudioTheme.stylePopup(popup)
        }
        providerPopup.target = self
        providerPopup.action = #selector(providerChanged)
        customLockField.placeholderString = "Custom lock (only for Custom lock…)"
        StudioTheme.styleField(customLockField)
        customLockField.alignment = .left
        StudioTheme.styleField(celCountField)
        celCountField.widthAnchor.constraint(equalToConstant: 52).isActive = true
        apiKeyField.placeholderString = "Paste API key (saved in Keychain)"
        StudioTheme.styleField(apiKeyField)
        apiKeyField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        modelField.placeholderString = "Default: \(displayedProvider.defaultModel)"
        StudioTheme.styleField(modelField)
        modelField.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let savedProvider = UserDefaults.standard.string(forKey: "copilot.provider")
            .flatMap(CopilotImageProvider.init(rawValue:)) ?? .gemini
        displayedProvider = savedProvider
        if let index = CopilotImageProvider.allCases.firstIndex(of: savedProvider) {
            providerPopup.selectItem(at: index)
        }
        apiKeyField.stringValue = readAPIKey(for: savedProvider) ?? ""
        modelField.stringValue = UserDefaults.standard.string(
            forKey: "copilot.model.\(savedProvider.rawValue)") ?? ""
        modelField.placeholderString = "Default: \(savedProvider.defaultModel)"

        // AI Horde section: free anonymous image generation with
        // configurable endpoint/model/size/steps and optional key.
        hordePromptView.font = StudioTheme.bodyFont
        hordePromptView.textColor = StudioTheme.textPrimary
        hordePromptView.backgroundColor = StudioTheme.raised
        hordePromptView.isRichText = false
        hordePromptView.textContainerInset = NSSize(width: 8, height: 8)
        let hordePromptScroll = NSScrollView()
        hordePromptScroll.documentView = hordePromptView
        hordePromptScroll.hasVerticalScroller = true
        hordePromptScroll.borderType = .noBorder
        hordePromptScroll.heightAnchor.constraint(equalToConstant: 64).isActive = true

        for field in [hordeEndpointField, hordeModelField, hordeKeyField] {
            StudioTheme.styleField(field)
            field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        }
        hordeEndpointField.placeholderString = AIHordeSettings.defaultEndpoint
        hordeModelField.placeholderString = AIHordeSettings.defaultModel
        hordeKeyField.placeholderString = "AI Horde key (local only; blank = free anonymous)"
        for field in [hordeWidthField, hordeHeightField, hordeStepsField] {
            StudioTheme.styleField(field)
            field.alignment = .right
            field.widthAnchor.constraint(equalToConstant: 64).isActive = true
        }
        let localHordeSettings = AIHordeSettings.loadLocal()
        var hordeSettings = localHordeSettings
            ?? AIHordeSettings.load(localURL: AIHordeSettings.defaultLocalSettingsURL)
        if localHordeSettings == nil, !hordeSettings.hasRegisteredKey,
           let legacy = readKeychainValue(account: "copilot.aiHordeKey")?
            .trimmingCharacters(in: .whitespacesAndNewlines), !legacy.isEmpty {
            hordeSettings.apiKey = legacy
            try? hordeSettings.saveLocal()
        }
        let environmentHordeKey = ProcessInfo.processInfo.environment["AIHORDE_API_KEY"]?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let hasEnvironmentHordeKey = !environmentHordeKey.isEmpty
            && environmentHordeKey != AIHordeSettings.anonymousAPIKey
        if !hordeSettings.hasRegisteredKey && hasEnvironmentHordeKey
            && hordeSettings.width == AIHordeSettings.fallbackWidth
            && hordeSettings.height == AIHordeSettings.fallbackHeight {
            hordeSettings.width = AIHordeSettings.registeredDefaultWidth
            hordeSettings.height = AIHordeSettings.registeredDefaultHeight
        }
        hordeEndpointField.stringValue = hordeSettings.endpoint
        hordeModelField.stringValue = hordeSettings.model
        hordeWidthField.stringValue = "\(hordeSettings.width)"
        hordeHeightField.stringValue = "\(hordeSettings.height)"
        hordeStepsField.stringValue = "\(hordeSettings.steps)"
        hordeKeyField.stringValue = hordeSettings.apiKey
        hordeKeyWasRegistered = hordeSettings.hasRegisteredKey || hasEnvironmentHordeKey

        let hordeSizeRow = NSStackView(views: [
            StudioTheme.fieldLabel("Width"), hordeWidthField,
            StudioTheme.fieldLabel("Height"), hordeHeightField,
            StudioTheme.fieldLabel("Steps"), hordeStepsField,
        ])
        hordeSizeRow.orientation = .horizontal
        hordeSizeRow.alignment = .centerY
        hordeSizeRow.spacing = StudioTheme.spacingS

        let hordeGenerate = makeButton("Generate Image", symbol: "photo.badge.plus",
                                       #selector(generateHordeImage), primary: true)
        hordeGenerateButton = hordeGenerate
        let hordeCancel = makeButton("Cancel", symbol: "xmark.circle",
                                     #selector(cancelHordeImage))
        hordeCancel.isEnabled = false
        hordeCancelButton = hordeCancel

        hordeStatusLabel.font = StudioTheme.smallFont
        hordeStatusLabel.textColor = StudioTheme.accent
        hordeStatusLabel.stringValue = hordeSettings.hasRegisteredKey
            ? "Ready. Saved AI Horde key loaded from this Mac \(hordeSettings.width)×\(hordeSettings.height)."
            : (hasEnvironmentHordeKey
                ? "Ready. Using AIHORDE_API_KEY from the environment (not saved), \(hordeSettings.width)×\(hordeSettings.height) default."
                : "Ready. No saved key: free anonymous mode (512×512 default).")

        hordeImageView.imageScaling = .scaleProportionallyUpOrDown
        hordeImageView.imageAlignment = .alignCenter
        hordeImageView.wantsLayer = true
        hordeImageView.layer?.backgroundColor = StudioTheme.panel.cgColor
        hordeImageView.layer?.cornerRadius = 6
        hordeImageView.layer?.masksToBounds = true
        hordeImageView.heightAnchor.constraint(equalToConstant: 220).isActive = true

        hordeLogView.font = StudioTheme.smallFont
        hordeLogView.textColor = StudioTheme.textSecondary
        hordeLogView.backgroundColor = StudioTheme.panel
        hordeLogView.isEditable = false
        hordeLogView.isSelectable = true
        hordeLogView.textContainerInset = NSSize(width: 8, height: 8)
        let hordeLogScroll = NSScrollView()
        hordeLogScroll.documentView = hordeLogView
        hordeLogScroll.hasVerticalScroller = true
        hordeLogScroll.borderType = .noBorder
        hordeLogScroll.heightAnchor.constraint(equalToConstant: 110).isActive = true

        let hordeIntro = NSTextField(wrappingLabelWithString:
            "Flux.1-Schnell fp8 (Compact), 4 steps. Key and settings save locally "
            + "in Application Support/Toon Studio/aihorde.json — never in the repo. "
            + "With a key: 1024×576 default. Blank key or refused request: 512×512 fallback.")
        hordeIntro.font = StudioTheme.bodyFont
        hordeIntro.textColor = StudioTheme.textSecondary

        let hordeStack = NSStackView(views: [
            hordeIntro,
            StudioTheme.fieldLabel("Prompt — or \"generate image: …\""),
            hordePromptScroll,
            labeled("Endpoint", hordeEndpointField),
            labeled("Model", hordeModelField),
            labeled("API key (local only)", hordeKeyField),
            hordeSizeRow,
            buttonRow([hordeGenerate, hordeCancel]),
            hordeStatusLabel,
            hordeImageView,
            StudioTheme.fieldLabel("Copilot output"),
            hordeLogScroll,
        ])
        hordeStack.orientation = .vertical
        hordeStack.alignment = .leading
        hordeStack.spacing = StudioTheme.spacingS
        for view in hordeStack.arrangedSubviews {
            view.widthAnchor.constraint(equalTo: hordeStack.widthAnchor).isActive = true
        }

        // makemeshes section: 3D model generation with a prompt, detail
        // controls (100k faces / 2048 textures defaults), and a preview.
        meshPromptView.font = StudioTheme.bodyFont
        meshPromptView.textColor = StudioTheme.textPrimary
        meshPromptView.backgroundColor = StudioTheme.raised
        meshPromptView.isRichText = false
        meshPromptView.textContainerInset = NSSize(width: 8, height: 8)
        let meshPromptScroll = NSScrollView()
        meshPromptScroll.documentView = meshPromptView
        meshPromptScroll.hasVerticalScroller = true
        meshPromptScroll.borderType = .noBorder
        meshPromptScroll.heightAnchor.constraint(equalToConstant: 64).isActive = true

        for (popup, titles) in [
            (meshFacesPopup, ["100k faces (Detailed)", "20k faces (Low-poly)"]),
            (meshTexturePopup, ["2048 textures (Sharper)", "1024 textures (Standard)"]),
        ] {
            popup.addItems(withTitles: titles)
            StudioTheme.stylePopup(popup)
        }
        meshKeyField.placeholderString = "makemeshes API key (saved in macOS Keychain)"
        StudioTheme.styleField(meshKeyField)
        meshKeyField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let localMeshSettings = MakeMeshesSettings.loadLocal()
        let meshSettings = localMeshSettings ?? MakeMeshesSettings()
        meshFacesPopup.selectItem(at: meshSettings.clampedFaces == MakeMeshesSettings.lowPolyFaces ? 1 : 0)
        meshTexturePopup.selectItem(at: meshSettings.clampedTextureSize == MakeMeshesSettings.standardTextureSize ? 1 : 0)
        if let key = readKeychainValue(account: MakeMeshesSettings.keychainAccount), !key.isEmpty {
            meshKeyField.stringValue = key
        } else if let localKey = localMeshSettings?.trimmedAPIKey, !localKey.isEmpty {
            // One-time migration of a local-only seed key into the Keychain.
            saveKeychainValue(
                localKey, account: MakeMeshesSettings.keychainAccount,
                label: "Toon Studio Copilot (makemeshes)")
            meshKeyField.stringValue = localKey
            try? meshSettings.saveLocalWithoutKey()
        } else {
            let environmentKey = ProcessInfo.processInfo.environment["MAKEMESHES_API_KEY"]?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            meshKeyField.stringValue = environmentKey
        }

        let meshDetailRow = NSStackView(views: [
            StudioTheme.fieldLabel("Faces"), meshFacesPopup,
            StudioTheme.fieldLabel("Textures"), meshTexturePopup,
        ])
        meshDetailRow.orientation = .horizontal
        meshDetailRow.alignment = .centerY
        meshDetailRow.spacing = StudioTheme.spacingS

        let meshGenerate = makeButton("Generate Model", symbol: "cube.transparent",
                                      #selector(generateMeshModel), primary: true)
        meshGenerateButton = meshGenerate
        let meshCancel = makeButton("Cancel", symbol: "xmark.circle",
                                    #selector(cancelMeshModel))
        meshCancel.isEnabled = false
        meshCancelButton = meshCancel
        let meshOpen = makeButton("Open GLB", symbol: "arrow.up.forward.app",
                                  #selector(openGeneratedMesh))
        meshOpen.isEnabled = false
        meshOpenButton = meshOpen
        let meshPlace = makeButton("Place in 3D Scene", symbol: "cube.transparent",
                                   #selector(placeGeneratedMeshInScene))
        meshPlace.isEnabled = false
        meshPlaceButton = meshPlace

        meshStatusLabel.font = StudioTheme.smallFont
        meshStatusLabel.textColor = StudioTheme.accent
        meshStatusLabel.stringValue = "Ready. Prompt a 3D model; jobs can take a few minutes in the queue."

        meshImageView.imageScaling = .scaleProportionallyUpOrDown
        meshImageView.imageAlignment = .alignCenter
        meshImageView.wantsLayer = true
        meshImageView.layer?.backgroundColor = StudioTheme.panel.cgColor
        meshImageView.layer?.cornerRadius = 6
        meshImageView.layer?.masksToBounds = true
        meshImageView.heightAnchor.constraint(equalToConstant: 180).isActive = true

        meshLogView.font = StudioTheme.smallFont
        meshLogView.textColor = StudioTheme.textSecondary
        meshLogView.backgroundColor = StudioTheme.panel
        meshLogView.isEditable = false
        meshLogView.isSelectable = true
        meshLogView.textContainerInset = NSSize(width: 8, height: 8)
        let meshLogScroll = NSScrollView()
        meshLogScroll.documentView = meshLogView
        meshLogScroll.hasVerticalScroller = true
        meshLogScroll.borderType = .noBorder
        meshLogScroll.heightAnchor.constraint(equalToConstant: 90).isActive = true

        let meshIntro = NSTextField(wrappingLabelWithString:
            "makemeshes mesh generation. Defaults: 100k faces and 2048 textures. "
            + "The GLB and preview PNG save under <scene folder>/generated/. "
            + "The API key is kept in the macOS Keychain; settings save locally in "
            + "Application Support/Toon Studio/makemeshes.json.")
        meshIntro.font = StudioTheme.bodyFont
        meshIntro.textColor = StudioTheme.textSecondary

        let meshStack = NSStackView(views: [
            meshIntro,
            StudioTheme.fieldLabel("Prompt — or \"generate model: …\""),
            meshPromptScroll,
            labeled("API key (Keychain)", meshKeyField),
            meshDetailRow,
            buttonRow([meshGenerate, meshCancel, meshOpen, meshPlace]),
            meshStatusLabel,
            meshImageView,
            StudioTheme.fieldLabel("Model output"),
            meshLogScroll,
        ])
        meshStack.orientation = .vertical
        meshStack.alignment = .leading
        meshStack.spacing = StudioTheme.spacingS
        for view in meshStack.arrangedSubviews {
            view.widthAnchor.constraint(equalTo: meshStack.widthAnchor).isActive = true
        }

        let generate = makeButton("Generate & Import", symbol: "sparkles",
                                  #selector(generateCels), primary: true)
        generateButton = generate
        let requestStack = NSStackView(views: [
            intro,
            StudioTheme.fieldLabel("Scene description — what happens, beat by beat"),
            descriptionScroll,
            labeled("Action", actionPopup),
            labeled("Character lock", characterPopup),
            customLockField,
            labeled("Style", stylePopup),
            labeled("Cels to generate", celCountField),
            labeled("Image AI", providerPopup),
            labeled("API key", apiKeyField),
            labeled("Model (optional)", modelField),
            buttonRow([
                generate,
                makeButton("Export Request", symbol: "wand.and.stars",
                           #selector(prepareRequest)),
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
            StudioTheme.sectionCard(title: "Generate image (AI Horde — free)", content: hordeStack),
            StudioTheme.sectionCard(title: "Generate 3D model (makemeshes)", content: meshStack),
            StudioTheme.sectionCard(title: "Generate cels with AI", content: requestStack),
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

    // MARK: Settings + Keychain

    private func selectedProvider() -> CopilotImageProvider {
        let index = providerPopup.indexOfSelectedItem
        guard index >= 0, index < CopilotImageProvider.allCases.count else { return .gemini }
        return CopilotImageProvider.allCases[index]
    }

    private func readKeychainValue(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func saveKeychainValue(_ value: String, account: String, label: String) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrLabel as String] = label
        SecItemAdd(add as CFDictionary, nil)
    }

    private func deleteKeychainValue(account: String) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
    }

    private func readAPIKey(for provider: CopilotImageProvider) -> String? {
        readKeychainValue(account: provider.keychainAccount)
    }

    private func saveAPIKey(_ key: String, for provider: CopilotImageProvider) {
        saveKeychainValue(
            key, account: provider.keychainAccount,
            label: "Toon Studio Copilot (\(provider.rawValue))")
    }

    private func persistKeyAndModel(for provider: CopilotImageProvider) {
        let key = apiKeyField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty { saveAPIKey(key, for: provider) }
        let model = modelField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        UserDefaults.standard.set(model, forKey: "copilot.model.\(provider.rawValue)")
    }

    private func persistCurrentSettings() {
        guard window != nil else { return }
        UserDefaults.standard.set(displayedProvider.rawValue, forKey: "copilot.provider")
        persistKeyAndModel(for: displayedProvider)
    }

    @objc private func providerChanged() {
        persistKeyAndModel(for: displayedProvider)
        displayedProvider = selectedProvider()
        UserDefaults.standard.set(displayedProvider.rawValue, forKey: "copilot.provider")
        apiKeyField.stringValue = readAPIKey(for: displayedProvider) ?? ""
        modelField.stringValue = UserDefaults.standard.string(
            forKey: "copilot.model.\(displayedProvider.rawValue)") ?? ""
        modelField.placeholderString = "Default: \(displayedProvider.defaultModel)"
        if CopilotImageConfig.apiKey(for: displayedProvider) != nil {
            setStatus("Using \(displayedProvider.displayName) with "
                + "\(displayedProvider.apiKeyEnvName) from the environment.")
        } else {
            setStatus("Now using \(displayedProvider.displayName). Paste an API key to "
                + "generate cels in the studio.")
        }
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
        let provider = selectedProvider()
        let hasKey = !apiKeyField.stringValue.trimmingCharacters(
            in: .whitespacesAndNewlines).isEmpty
            || CopilotImageConfig.apiKey(for: provider) != nil
        if !hasKey {
            setStatus("Scene \"\(context.document.name)\" · frame \(context.currentFrame). "
                + "Add a \(provider.displayName) API key above to generate cels in the studio.")
            return
        }
        setStatus("Scene \"\(context.document.name)\" · frame \(context.currentFrame). "
            + "Describe the beat and click Generate & Import.")
    }

    // MARK: Request loop

    /// Builds the request and reference data from the panel fields.
    private func buildRequest(
        context: CopilotContext
    ) -> (request: CopilotRequest, references: [(fileName: String, data: Data)]) {
        let actionIndex = max(0, actionPopup.indexOfSelectedItem)
        let characterIndex = max(0, characterPopup.indexOfSelectedItem)
        let styleIndex = max(0, stylePopup.indexOfSelectedItem)
        let action = CopilotAction.allCases[min(actionIndex, CopilotAction.allCases.count - 1)]
        let character = CopilotCharacter.allCases[
            min(characterIndex, CopilotCharacter.allCases.count - 1)]
        let style = CopilotStyle.allCases[min(styleIndex, CopilotStyle.allCases.count - 1)]
        let layerName = context.selectedLayerID.flatMap { id in
            context.document.layers.first { $0.id == id && $0.kind != .switchGroup }?.name
        }
        // Production references auto-include by tag match
        // (character + action + description words).
        let descriptionText = descriptionView.string
        let terms = [character.rawValue, action.rawValue]
            + descriptionText.lowercased()
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
        let library = context.document.references.isEmpty
            ? ProductionReference.glassLungDefaults : context.document.references
        let matchedRefs = library.matching(terms: terms)
        var references = referenceImages(for: action, context: context)
        for ref in matchedRefs {
            guard let path = ref.filePath,
                  let url = resolve(path, context: context),
                  let data = try? Data(contentsOf: url) else { continue }
            references.append((url.lastPathComponent, data))
        }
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
            referenceFiles: references.map(\.fileName),
            productionReferences: matchedRefs,
            palette: context.document.palette)
        return (request, references)
    }

    /// Project folder for copilot-requests/: beside the saved scene, or a
    /// chosen folder when the scene has not been saved yet.
    private func requestProjectFolder(context: CopilotContext) -> URL? {
        if let url = context.documentURL {
            return url.deletingLastPathComponent()
        }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Choose Project Folder"
        panel.message = "Where should copilot-requests/ live? "
            + "(Save the scene first to skip this next time.)"
        StudioWorkspace.prepare(panel, folder: StudioWorkspace.scenesURL)
        guard panel.runModal() == .OK, let chosen = panel.url else { return nil }
        return chosen
    }

    @objc private func prepareRequest() {
        guard let context = contextProvider?() else {
            setStatus("Open a 2D scene first."); return
        }
        let built = buildRequest(context: context)
        guard let projectFolder = requestProjectFolder(context: context) else { return }
        do {
            let folder = try CopilotPackage.write(
                built.request, inProjectFolder: projectFolder, references: built.references)
            setStatus("Request package exported: \(folder.path)\n"
                + "Use Export Request with any external tool, or click "
                + "Generate & Import to draw the cels inside the studio.")
            NSWorkspace.shared.activateFileViewerSelecting([folder])
        } catch {
            setStatus("Could not write request: \(error.localizedDescription)")
        }
    }

    /// Direct Copilot generation: calls the selected image model, writes
    /// every cel into the request package's results/ folder, then imports
    /// them onto the exposure sheet on twos — no external step to wait for.
    @objc private func generateCels() {
        guard !isGenerating else { return }
        guard let context = contextProvider?() else {
            setStatus("Open a 2D scene first."); return
        }
        let provider = selectedProvider()
        let typedKey = apiKeyField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let environmentKey = CopilotImageConfig.apiKey(for: provider) ?? ""
        let apiKey = typedKey.isEmpty ? environmentKey : typedKey
        guard !apiKey.isEmpty else {
            setStatus("Add a \(provider.displayName) API key above, or set "
                + "\(provider.apiKeyEnvName) in your environment. Get a key at "
                + "\(provider.keyURL).")
            window?.makeFirstResponder(apiKeyField)
            return
        }
        if !typedKey.isEmpty { saveAPIKey(typedKey, for: provider) }
        persistCurrentSettings()

        let built = buildRequest(context: context)
        let request = built.request
        let references = built.references
        let layerName = request.targetLayerName ?? "Cels"
        let targetLayer = context.document.layers.first {
            $0.id == context.selectedLayerID && $0.kind != .switchGroup
        } ?? context.document.layers.first {
            $0.name == layerName && $0.kind != .switchGroup
        } ?? context.document.defaultImportLayer
        guard let targetLayer else {
            setStatus("No drawing layer to import onto. Add a drawing layer first.")
            return
        }
        let layerID = targetLayer.id
        let frame = request.targetFrame
        let hold = request.holdFrames
        let config = CopilotImageConfig(
            provider: provider, apiKey: apiKey, model: modelField.stringValue)
        let apiReferences = references.map {
            CopilotReferenceImage(fileName: $0.fileName, data: $0.data)
        }
        guard let projectFolder = requestProjectFolder(context: context) else { return }
        let folder: URL
        do {
            folder = try CopilotPackage.write(
                request, inProjectFolder: projectFolder, references: references)
        } catch {
            setStatus("Could not prepare request: \(error.localizedDescription)")
            return
        }

        isGenerating = true
        generateButton?.isEnabled = false
        setStatus("Generating cel 1 of \(request.celCount) with "
            + "\(provider.displayName)…")
        Task { @MainActor in
            defer {
                self.isGenerating = false
                self.generateButton?.isEnabled = true
            }
            do {
                let resultsFolder = folder.appendingPathComponent(
                    CopilotPackage.resultsFolderName, isDirectory: true)
                let client = CopilotImageClient()
                var outputURLs: [URL] = []
                for index in 1...request.celCount {
                    self.setStatus("Generating cel \(index) of \(request.celCount) "
                        + "with \(provider.displayName)… this can take up to a "
                        + "minute per cel.")
                    let image = try await client.generateCel(
                        for: request, config: config, references: apiReferences,
                        celIndex: index, total: request.celCount)
                    let name = String(format: "cel_%03d", index)
                        + ".\(image.fileExtension)"
                    let url = resultsFolder.appendingPathComponent(name)
                    try image.data.write(to: url, options: .atomic)
                    outputURLs.append(url)
                }
                self.setStatus("Importing \(outputURLs.count) generated cel(s)…")
                guard let latestContext = self.contextProvider?() else {
                    self.setStatus("Generated \(outputURLs.count) cel(s) into "
                        + "\(folder.path), but no scene is open to import into.")
                    return
                }
                var document = latestContext.document
                let resolvedLayerID = document.layers.first { $0.id == layerID }?.id
                    ?? document.layers.first {
                        $0.name == layerName && $0.kind != .switchGroup
                    }?.id
                guard let resolvedLayerID else {
                    self.setStatus("Generated \(outputURLs.count) cel(s) into "
                        + "\(folder.path), but layer \"\(layerName)\" is gone.")
                    return
                }
                let stored = outputURLs.map {
                    self.storedPath(for: $0, context: latestContext)
                }
                guard document.importRasterSequence(
                    filePaths: stored, toLayer: resolvedLayerID,
                    startingAtFrame: frame, holdFrames: hold
                ) else {
                    self.setStatus("Generated the cels, but import failed at frame "
                        + "\(frame). Use Import Results on \(folder.lastPathComponent).")
                    return
                }
                self.applyDocument?(document)
                var updated = request
                updated.status = .fulfilled
                updated.resultFiles = outputURLs.map(\.lastPathComponent)
                try? CopilotPackage.save(updated, inPackage: folder)
                self.setStatus("Generated and imported \(outputURLs.count) cel(s) "
                    + "onto \"\(layerName)\" at frame \(frame), on twos. "
                    + "Press Play, then retime on the exposure sheet.")
            } catch {
                self.setStatus("Generation failed: \(error.localizedDescription)")
            }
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

    // MARK: AI Horde image generation

    private func setHordeStatus(_ text: String) {
        hordeStatusLabel.stringValue = text
    }

    private func appendHordeLog(_ line: String) {
        let existing = hordeLogView.string
        hordeLogView.string = existing.isEmpty ? line : existing + "\n" + line
        hordeLogView.scrollToEndOfDocument(nil)
    }

    private func hordeSettingsFromFields() -> AIHordeSettings {
        var settings = AIHordeSettings.load(localURL: AIHordeSettings.defaultLocalSettingsURL)
        let endpoint = hordeEndpointField.stringValue
            .trimmingCharacters(in: .whitespacesAndNewlines)
        settings.endpoint = endpoint.isEmpty ? AIHordeSettings.defaultEndpoint : endpoint
        let model = hordeModelField.stringValue
            .trimmingCharacters(in: .whitespacesAndNewlines)
        settings.model = model.isEmpty ? AIHordeSettings.defaultModel : model
        settings.width = Int(hordeWidthField.stringValue
            .trimmingCharacters(in: .whitespacesAndNewlines)) ?? settings.width
        settings.height = Int(hordeHeightField.stringValue
            .trimmingCharacters(in: .whitespacesAndNewlines)) ?? settings.height
        settings.steps = Int(hordeStepsField.stringValue
            .trimmingCharacters(in: .whitespacesAndNewlines)) ?? settings.steps
        let typedKey = hordeKeyField.stringValue
            .trimmingCharacters(in: .whitespacesAndNewlines)
        settings.apiKey = typedKey
        // Switching between a registered key and a blank key swaps the
        // untouched defaults: 1024×576 with a key, 512×512 anonymous.
        let environmentKey = ProcessInfo.processInfo.environment["AIHORDE_API_KEY"]?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let environmentRegistered = !environmentKey.isEmpty
            && environmentKey != AIHordeSettings.anonymousAPIKey
        let registered = (!typedKey.isEmpty && typedKey != AIHordeSettings.anonymousAPIKey)
            || (typedKey.isEmpty && environmentRegistered)
        let usesRegisteredDefaults = settings.width == AIHordeSettings.registeredDefaultWidth
            && settings.height == AIHordeSettings.registeredDefaultHeight
        let usesAnonymousDefaults = settings.width == AIHordeSettings.fallbackWidth
            && settings.height == AIHordeSettings.fallbackHeight
        if !registered && hordeKeyWasRegistered && usesRegisteredDefaults {
            settings.width = AIHordeSettings.fallbackWidth
            settings.height = AIHordeSettings.fallbackHeight
        } else if registered && !hordeKeyWasRegistered && usesAnonymousDefaults {
            settings.width = AIHordeSettings.registeredDefaultWidth
            settings.height = AIHordeSettings.registeredDefaultHeight
        }
        return settings
    }

    private func saveHordeSettings() {
        var settings = hordeSettingsFromFields()
        settings.width = settings.snappedWidth
        settings.height = settings.snappedHeight
        settings.steps = settings.clampedSteps
        try? settings.saveLocal()
        let environmentRegistered = {
            let key = ProcessInfo.processInfo.environment["AIHORDE_API_KEY"]?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return !key.isEmpty && key != AIHordeSettings.anonymousAPIKey
        }()
        hordeKeyWasRegistered = settings.hasRegisteredKey
            || (settings.apiKey.isEmpty && environmentRegistered)
    }

    @objc private func cancelHordeImage() {
        guard isHordeGenerating else { return }
        setHordeStatus("Cancelling…")
        appendHordeLog("Cancel requested.")
        hordeTask?.cancel()
    }

    @objc private func generateHordeImage() {
        guard !isHordeGenerating else { return }
        let rawPrompt = hordePromptView.string
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = "generate image:"
        let prompt: String
        if rawPrompt.lowercased().hasPrefix(prefix) {
            prompt = String(rawPrompt.dropFirst(prefix.count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            prompt = rawPrompt
        }
        guard !prompt.isEmpty else {
            setHordeStatus("Type a prompt for the image first.")
            window?.makeFirstResponder(hordePromptView)
            return
        }

        var settings = hordeSettingsFromFields()
        let typedKey = hordeKeyField.stringValue
            .trimmingCharacters(in: .whitespacesAndNewlines)
        settings.apiKey = typedKey
        settings.width = settings.snappedWidth
        settings.height = settings.snappedHeight
        settings.steps = settings.clampedSteps
        guard let endpointURL = URL(string: settings.resolvedEndpoint),
              let scheme = endpointURL.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            setHordeStatus("Endpoint must be a valid http:// or https:// URL.")
            return
        }
        // The local settings file is the single store for the key and
        // options (owner-only permissions, never in the git repo). A
        // blank key clears it and returns to free anonymous mode.
        do {
            try settings.saveLocal()
        } catch {
            setHordeStatus("Could not save local AI Horde settings: \(error.localizedDescription)")
            appendHordeLog("Error: could not save "
                + "\(AIHordeSettings.defaultLocalSettingsURL.path): \(error.localizedDescription)")
            return
        }
        deleteKeychainValue(account: "copilot.aiHordeKey")
        var requestSettings = settings
        let environmentKey = ProcessInfo.processInfo.environment["AIHORDE_API_KEY"]?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let environmentKeyRegistered = !environmentKey.isEmpty
            && environmentKey != AIHordeSettings.anonymousAPIKey
        hordeKeyWasRegistered = settings.hasRegisteredKey
            || (typedKey.isEmpty && environmentKeyRegistered)
        if typedKey.isEmpty, !environmentKey.isEmpty {
            requestSettings.apiKey = environmentKey
        }
        // Persist the snapped/clamped values shown in the fields.
        hordeWidthField.stringValue = "\(settings.width)"
        hordeHeightField.stringValue = "\(settings.height)"
        hordeStepsField.stringValue = "\(settings.steps)"

        let context = contextProvider?()
        let sceneFolder = context?.documentURL?.deletingLastPathComponent()
            ?? StudioWorkspace.scenesURL
        let started = Date()
        isHordeGenerating = true
        lastHordeProgressSummary = ""
        hordeGenerateButton?.isEnabled = false
        hordeCancelButton?.isEnabled = true
        setHordeStatus("Submitting to AI Horde…")
        appendHordeLog("> generate image: \(prompt)")
        appendHordeLog("Submitting to \(requestSettings.resolvedEndpoint) · "
            + "\(requestSettings.resolvedModel) · \(requestSettings.width)x\(requestSettings.height) · "
            + "\(requestSettings.steps) steps")

        hordeTask = Task { @MainActor in
            defer {
                self.isHordeGenerating = false
                self.hordeGenerateButton?.isEnabled = true
                self.hordeCancelButton?.isEnabled = false
                self.hordeTask = nil
            }
            do {
                let client = AIHordeClient()
                let result = try await client.generateImage(
                    prompt: prompt, settings: requestSettings
                ) { progress in
                    Task { @MainActor in
                        guard self.isHordeGenerating else { return }
                        let summary = progress.summary
                        guard summary != self.lastHordeProgressSummary else { return }
                        self.lastHordeProgressSummary = summary
                        self.setHordeStatus(summary)
                        self.appendHordeLog(summary)
                    }
                }
                guard let png = AIHordeImageConverter.pngData(
                    from: result.data, mimeType: result.mimeType
                ) else {
                    throw AIHordeError.invalidImageData
                }
                let savedURL = try AIHordeOutput.savePNG(
                    png, prompt: prompt, sceneFolder: sceneFolder)
                self.hordeImageView.image = NSImage(data: png)
                let elapsed = Date().timeIntervalSince(started)
                if result.usedFallback {
                    self.appendHordeLog(
                        "Larger request was refused; used \(result.width)×\(result.height) fallback.")
                    if let reason = result.fallbackReason {
                        self.appendHordeLog("Refusal: \(reason)")
                    }
                }
                let fallbackNote = result.usedFallback
                    ? " · fallback \(result.width)×\(result.height)" : ""
                self.setHordeStatus("Done in \(String(format: "%.1f", elapsed))s · "
                    + "saved \(savedURL.lastPathComponent)\(fallbackNote)")
                self.appendHordeLog("Saved PNG: \(savedURL.path)")
                var details: [String] = []
                if let seed = result.seed { details.append("seed \(seed)") }
                if let model = result.model { details.append("model \(model)") }
                if let worker = result.workerName { details.append("worker \(worker)") }
                if result.censored { details.append("censored by worker") }
                if !details.isEmpty {
                    self.appendHordeLog("Done in \(String(format: "%.1f", elapsed))s · "
                        + details.joined(separator: " · "))
                }

                // Add to the open 2D scene on a Generated layer at the
                // current frame, centered and fit inside the stage.
                if let latest = self.contextProvider?() {
                    var document = latest.document
                    let layerName = "Generated"
                    let targetLayerName: String
                    let layerID: UUID?
                    if let existing = document.layers.first(where: {
                        $0.name == layerName
                            && ($0.kind == .drawing || $0.kind == .cutout)
                    }) {
                        layerID = existing.id
                        targetLayerName = existing.name
                    } else {
                        var candidate = layerName
                        var suffix = 2
                        while document.layers.contains(where: { $0.name == candidate }) {
                            candidate = "\(layerName) \(suffix)"
                            suffix += 1
                        }
                        layerID = document.addLayer(name: candidate, kind: .drawing)
                        targetLayerName = candidate
                    }
                    if let layerID {
                        let stageWidth = Float(document.width)
                        let stageHeight = Float(document.height)
                        let imageWidth = Float(result.width)
                        let imageHeight = Float(result.height)
                        let scale = min(
                            1,
                            stageWidth / max(imageWidth, 1),
                            stageHeight / max(imageHeight, 1))
                        let displayWidth = imageWidth * scale
                        let displayHeight = imageHeight * scale
                        let position = TwoDPoint(
                            (stageWidth - displayWidth) / 2,
                            (stageHeight - displayHeight) / 2)
                        let stored = self.storedPath(for: savedURL, context: latest)
                        if document.importRasterImage(
                            TwoDRasterImage(
                                filePath: stored, position: position,
                                size: TwoDPoint(displayWidth, displayHeight)),
                            toLayer: layerID,
                            atFrame: latest.currentFrame
                        ) {
                            self.applyDocument?(document)
                            self.appendHordeLog(
                                "Added to scene on layer \"\(targetLayerName)\" at frame "
                                + "\(latest.currentFrame).")
                        } else {
                            self.appendHordeLog(
                                "Saved to disk, but could not add it to the scene.")
                        }
                    } else {
                        self.appendHordeLog(
                            "Saved to disk, but could not make a Generated layer.")
                    }
                } else {
                    self.appendHordeLog(
                        "Saved to disk. Open a 2D scene to add images to the timeline.")
                }
            } catch is CancellationError {
                self.setHordeStatus("Cancelled.")
                self.appendHordeLog("Cancelled.")
            } catch {
                self.setHordeStatus("AI Horde error: \(error.localizedDescription)")
                self.appendHordeLog("Error: \(error.localizedDescription)")
            }
        }
    }

    // MARK: makemeshes 3D model generation

    private func setMeshStatus(_ text: String) {
        meshStatusLabel.stringValue = text
    }

    private func appendMeshLog(_ line: String) {
        let existing = meshLogView.string
        meshLogView.string = existing.isEmpty ? line : existing + "\n" + line
        meshLogView.scrollToEndOfDocument(nil)
    }

    private func meshSettingsFromFields() -> MakeMeshesSettings {
        var settings = MakeMeshesSettings.loadLocal() ?? MakeMeshesSettings()
        settings.faces = meshFacesPopup.indexOfSelectedItem == 1
            ? MakeMeshesSettings.lowPolyFaces : MakeMeshesSettings.defaultFaces
        settings.textureSize = meshTexturePopup.indexOfSelectedItem == 1
            ? MakeMeshesSettings.standardTextureSize
            : MakeMeshesSettings.defaultTextureSize
        settings.apiKey = ""
        return settings
    }

    private func saveMeshSettings() {
        guard window != nil else { return }
        let typedKey = meshKeyField.stringValue
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !typedKey.isEmpty {
            if readKeychainValue(account: MakeMeshesSettings.keychainAccount) != typedKey {
                saveKeychainValue(
                    typedKey, account: MakeMeshesSettings.keychainAccount,
                    label: "Toon Studio Copilot (makemeshes)")
            }
        } else {
            deleteKeychainValue(account: MakeMeshesSettings.keychainAccount)
        }
        // Only non-secret settings go to the local file; the key lives
        // in the macOS Keychain.
        let settings = meshSettingsFromFields()
        try? settings.saveLocalWithoutKey()
    }

    @objc private func cancelMeshModel() {
        guard isMeshGenerating else { return }
        setMeshStatus("Cancelling…")
        appendMeshLog("Cancel requested.")
        meshTask?.cancel()
    }

    @objc private func openGeneratedMesh() {
        guard let url = savedMeshGLBURL else {
            setMeshStatus("No generated model yet.")
            return
        }
        NSWorkspace.shared.open(url)
    }

    @objc private func placeGeneratedMeshInScene() {
        guard let url = savedMeshGLBURL else {
            setMeshStatus("No generated model yet.")
            return
        }
        if let handler = importMeshIntoScene, handler(url) {
            setMeshStatus("Placed \(url.lastPathComponent) in the 3D scene.")
            appendMeshLog("Placed \(url.lastPathComponent) in the 3D scene.")
        } else {
            // No 3D scene handler available: reveal the saved file.
            NSWorkspace.shared.activateFileViewerSelecting([url])
            setMeshStatus("Revealed \(url.lastPathComponent) in Finder.")
        }
    }

    @objc private func generateMeshModel() {
        guard !isMeshGenerating else { return }
        let rawPrompt = meshPromptView.string
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = "generate model:"
        let prompt: String
        if rawPrompt.lowercased().hasPrefix(prefix) {
            prompt = String(rawPrompt.dropFirst(prefix.count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            prompt = rawPrompt
        }
        guard !prompt.isEmpty else {
            setMeshStatus("Type a prompt for the model first.")
            window?.makeFirstResponder(meshPromptView)
            return
        }
        let typedKey = meshKeyField.stringValue
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typedKey.isEmpty else {
            setMeshStatus("Add a makemeshes API key above (saved in macOS Keychain) or set MAKEMESHES_API_KEY.")
            window?.makeFirstResponder(meshKeyField)
            return
        }
        if readKeychainValue(account: MakeMeshesSettings.keychainAccount) != typedKey {
            saveKeychainValue(
                typedKey, account: MakeMeshesSettings.keychainAccount,
                label: "Toon Studio Copilot (makemeshes)")
        }
        var settings = meshSettingsFromFields()
        try? settings.saveLocalWithoutKey()
        settings.apiKey = typedKey

        let context = contextProvider?()
        let sceneFolder = context?.documentURL?.deletingLastPathComponent()
            ?? StudioWorkspace.scenesURL
        let started = Date()
        let elapsedFormatter: (TimeInterval) -> String = { seconds in
            let total = Int(seconds)
            return String(format: "%d:%02d", total / 60, total % 60)
        }
        isMeshGenerating = true
        lastMeshJob = nil
        lastMeshJobSummary = ""
        savedMeshGLBURL = nil
        savedMeshPreviewURL = nil
        meshGenerateButton?.isEnabled = false
        meshCancelButton?.isEnabled = true
        meshOpenButton?.isEnabled = false
        meshPlaceButton?.isEnabled = false
        setMeshStatus("Submitting to makemeshes…")
        appendMeshLog("> generate model: \(prompt)")
        appendMeshLog("Submitting to \(settings.resolvedEndpoint) · "
            + "\(settings.clampedFaces) faces · \(settings.clampedTextureSize) textures")

        meshTask = Task { @MainActor in
            defer {
                self.isMeshGenerating = false
                self.meshGenerateButton?.isEnabled = true
                self.meshCancelButton?.isEnabled = false
                self.meshTask = nil
            }
            // Tick the elapsed time every second while the queue runs.
            let ticker = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    guard let self, self.isMeshGenerating else { break }
                    let elapsed = Date().timeIntervalSince(started)
                    let base = self.lastMeshJob?.summary ?? "Waiting for makemeshes…"
                    self.setMeshStatus("\(base) · elapsed \(elapsedFormatter(elapsed))")
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                }
            }
            defer { ticker.cancel() }
            do {
                let client = MakeMeshesClient()
                let result = try await client.generateModel(
                    prompt: prompt, settings: settings
                ) { job in
                    Task { @MainActor in
                        guard self.isMeshGenerating else { return }
                        self.lastMeshJob = job
                        let summary = job.summary
                        guard summary != self.lastMeshJobSummary else { return }
                        self.lastMeshJobSummary = summary
                        let elapsed = Date().timeIntervalSince(started)
                        self.setMeshStatus("\(summary) · elapsed \(elapsedFormatter(elapsed))")
                        self.appendMeshLog(summary)
                    }
                }
                let saved = try MakeMeshesOutput.save(
                    glbData: result.glbData,
                    previewData: result.previewData,
                    prompt: prompt,
                    sceneFolder: sceneFolder)
                self.savedMeshGLBURL = saved.glb
                self.savedMeshPreviewURL = saved.preview
                if let previewData = result.previewData {
                    self.meshImageView.image = NSImage(data: previewData)
                }
                self.meshOpenButton?.isEnabled = true
                self.meshPlaceButton?.isEnabled = true
                let elapsed = Date().timeIntervalSince(started)
                self.setMeshStatus("Done in \(String(format: "%.1f", elapsed))s · "
                    + "saved \(saved.glb.lastPathComponent)")
                self.appendMeshLog("Saved GLB: \(saved.glb.path)")
                if let preview = saved.preview {
                    self.appendMeshLog("Saved preview: \(preview.path)")
                }
                if let credits = result.creditsLeft {
                    self.appendMeshLog("Credits left: \(credits)")
                }
                // For 3D scenes, add the model right away. In a 2D
                // project, keep it saved and offer the place/open buttons.
                if let handler = self.importMeshIntoScene, handler(saved.glb) {
                    self.appendMeshLog(
                        "Imported \(saved.glb.lastPathComponent) into the 3D scene.")
                } else {
                    self.appendMeshLog(
                        "Saved to disk. Click Place in 3D Scene or Open GLB to use it.")
                }
            } catch is CancellationError {
                self.setMeshStatus("Cancelled.")
                self.appendMeshLog("Cancelled.")
            } catch {
                self.setMeshStatus("makemeshes error: \(error.localizedDescription)")
                self.appendMeshLog("Error: \(error.localizedDescription)")
            }
        }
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
              let cleaned = buffer.paletteCleanedParallel(
                palette: context.document.palette.colors,
                threads: TwoDPerformanceStore.settings.resolvedThreads()),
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
        var suggestions = DirectorCheck.analyze(context.document)
        // Image-aware continuity: render sampled drawings small and
        // compare palette/luminance/silhouette/framing/background.
        let frames = TwoDPreviewPlan.frames(
            document: context.document, frame: nil,
            startFrame: nil, endFrame: nil, every: 2)
        let cache = TwoDImageCache()
        var options = TwoDLookMedia.RenderOptions()
        options.applyLook = false
        var stats: [TwoDFrameStats] = []
        for frame in frames.prefix(48) {
            if let image = TwoDLookMedia.renderFrame(
                document: context.document, frame: frame,
                width: 320, height: 180,
                documentDirectory: context.documentURL?.deletingLastPathComponent(),
                cache: cache, performance: cache.performance, options: options),
               let buffer = TwoDLookMedia.rgbaBuffer(from: image),
               let stat = TwoDFrameStats.measure(frame: frame, buffer: buffer) {
                stats.append(stat)
            }
        }
        suggestions += TwoDContinuityCheck.suggestions(
            TwoDContinuityCheck.analyze(stats))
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
        // Shot checklist from The Fundamentals of Animation: automatic
        // checks read the scene, manual questions stay as prompts.
        let checklist = ShotChecklist.review(context.document)
        text.append(NSAttributedString(
            string: "\nSHOT CHECKLIST — The Fundamentals of Animation\n",
            attributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
                .foregroundColor: StudioTheme.textSecondary,
            ]))
        for item in checklist {
            let marker = item.status.marker + " "
            text.append(NSAttributedString(
                string: marker + item.title + "\n",
                attributes: [
                    .font: NSFont.systemFont(ofSize: 12,
                                         weight: item.status == .todo ? .semibold : .regular),
                    .foregroundColor: item.status == .todo
                        ? StudioTheme.accent : StudioTheme.textPrimary,
                ]))
            if !item.detail.isEmpty {
                text.append(NSAttributedString(
                    string: "   " + item.detail + "\n",
                    attributes: [
                        .font: StudioTheme.bodyFont,
                        .foregroundColor: StudioTheme.textSecondary,
                    ]))
            }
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
        // Never reuse a name: cels keep pointing at earlier output files.
        let url = folder.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else { return url }
        return folder.appendingPathComponent(
            "\(url.deletingPathExtension().lastPathComponent)_\(UUID().uuidString.prefix(8)).\(url.pathExtension)")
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
