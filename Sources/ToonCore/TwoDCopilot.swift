import Foundation

// MARK: - AI Copilot (request packages + on-device assists)
//
// Toon Studio has no bundled image-generation API or key, and the
// copilot never pretends otherwise. It does two honest things:
//
// 1. Request packages: the Copilot panel turns "I need key cels for
//    this beat" into a perfect generation brief (character locks,
//    palette, format, no-text rule, neighbouring-key references) plus
//    a machine-readable request.json, written to
//    `copilot-requests/<timestamp>/` in the project folder. An external
//    AI (e.g. Muse, via the studio_2d_copilot_* MCP tools) fulfills
//    the request by dropping images into the package's results/ folder
//    and calling fulfill, which imports them as cels on twos.
// 2. On-device assists that need no API: a blend inbetween between two
//    raster cels, a palette cleanup pass, and a director check that
//    reads the scene's timing and suggests fixes in plain language.
//
// All logic here is platform-independent and unit-tested on Linux; the
// AppKit panel and MCP session are thin shells over it.

public enum CopilotAction: String, Codable, Sendable, CaseIterable {
    case keyCels = "key-cels"
    case inbetweens
    case background
    case cleanup

    public var displayName: String {
        switch self {
        case .keyCels: return "Key cels"
        case .inbetweens: return "Inbetweens between selected keys"
        case .background: return "Background"
        case .cleanup: return "Cleanup pass"
        }
    }

    /// What the external AI is being asked to produce, for the brief.
    public var briefInstruction: String {
        switch self {
        case .keyCels:
            return "Generate the key cels (the important storytelling poses) "
                + "for the scene described below, in story order."
        case .inbetweens:
            return "Generate inbetween cels that fill the motion between the "
                + "two reference key cels in the references/ folder, evenly "
                + "spaced in pose and timing from the first key to the second."
        case .background:
            return "Generate background plate(s) for the scene described "
                + "below — environment only, no characters, leaving clear "
                + "space where the action plays."
        case .cleanup:
            return "Clean up the reference cel(s) in the references/ folder: "
                + "same composition, pose and framing, with clean confident "
                + "linework and flat 2-tone cel shading in the palette below."
        }
    }
}

public enum CopilotCharacter: String, Codable, Sendable, CaseIterable {
    case kai
    case mara
    case kaiAndMara = "kai-and-mara"
    case custom
    case none

    public var displayName: String {
        switch self {
        case .kai: return "Kai"
        case .mara: return "Mara"
        case .kaiAndMara: return "Kai and Mara"
        case .custom: return "Custom lock…"
        case .none: return "No character lock"
        }
    }

    /// The locked design text that goes into every brief. Kai/Mara locks
    /// come from the episode manifest so they can never drift.
    public func lockText(custom: String? = nil) -> String? {
        let locks = GlassLungTemplate.characterLocks
        switch self {
        case .kai:
            return [locks.first, locks.last].compactMap { $0 }.joined(separator: "\n")
        case .mara:
            return locks.count > 1 ? locks[1] : nil
        case .kaiAndMara:
            return locks.joined(separator: "\n")
        case .custom:
            let text = custom?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (text?.isEmpty == false) ? text : nil
        case .none:
            return nil
        }
    }
}

public enum CopilotStyle: String, Codable, Sendable, CaseIterable {
    case glassLung = "glass-lung"
    case cleanCel = "clean-cel"
    case monochromeStoryboard = "monochrome-storyboard"

    public var displayName: String {
        switch self {
        case .glassLung: return "Glass Lung painterly cel"
        case .cleanCel: return "Clean flat cel"
        case .monochromeStoryboard: return "Monochrome storyboard"
        }
    }

    public var briefText: String {
        switch self {
        case .glassLung:
            return "Painterly 1990s cel anime, 2-tone hard cel shading, "
                + "use the selected project palette with cinematic lighting, "
                + "film grain and halation, matching the Glass Lung template scenes."
        case .cleanCel:
            return "Clean flat cel animation: confident ink outlines, flat "
                + "color fills with one hard shade tone, no grain."
        case .monochromeStoryboard:
            return "Monochrome pencil storyboard panel: grey values only, "
                + "clear silhouettes and staging, no color."
        }
    }
}

public enum CopilotRequestStatus: String, Codable, Sendable {
    case pending
    case fulfilled
}

/// One copilot request: everything an external AI needs to generate the
/// right cels, and everything the studio needs to import the results
/// back onto the right layer at the right frame.
public struct CopilotRequest: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    /// ISO-8601 creation time; also names the package folder.
    public var createdAt: String
    public var sceneName: String
    /// The .toon2d the results belong in, when known (absolute path).
    public var documentPath: String?
    public var description: String
    public var action: CopilotAction
    public var character: CopilotCharacter
    public var customLock: String?
    public var style: CopilotStyle
    public var celCount: Int
    /// Frames each imported cel holds (2 = on twos at 24 fps).
    public var holdFrames: Int
    public var targetLayerName: String?
    public var targetFrame: Int
    /// Reference image file names inside the package's references/.
    public var referenceFiles: [String]
    public var status: CopilotRequestStatus
    /// Result image file names once fulfilled.
    public var resultFiles: [String]
    /// Production references auto-included by tag match (turnarounds,
    /// expressions, costume/environment locks). Empty in old packages.
    public var productionReferences: [ProductionReference]
    /// Palette snapshot used for this request; nil in older packages means Glass Lung.
    public var palette: TwoDPalette?

    public init(
        id: UUID = UUID(),
        createdAt: String = CopilotRequest.timestamp(),
        sceneName: String,
        documentPath: String? = nil,
        description: String,
        action: CopilotAction = .keyCels,
        character: CopilotCharacter = .kai,
        customLock: String? = nil,
        style: CopilotStyle = .glassLung,
        celCount: Int = 4,
        holdFrames: Int = 2,
        targetLayerName: String? = nil,
        targetFrame: Int = 0,
        referenceFiles: [String] = [],
        status: CopilotRequestStatus = .pending,
        resultFiles: [String] = [],
        productionReferences: [ProductionReference] = [],
        palette: TwoDPalette? = nil
    ) {
        self.id = id
        self.createdAt = createdAt
        self.sceneName = sceneName
        self.documentPath = documentPath
        self.description = description
        self.action = action
        self.character = character
        self.customLock = customLock
        self.style = style
        self.celCount = max(1, celCount)
        self.holdFrames = max(1, holdFrames)
        self.targetLayerName = targetLayerName
        self.targetFrame = targetFrame
        self.referenceFiles = referenceFiles
        self.status = status
        self.resultFiles = resultFiles
        self.productionReferences = productionReferences
        self.palette = palette
    }

    private enum CodingKeys: String, CodingKey {
        case id, createdAt, sceneName, documentPath, description, action
        case character, customLock, style, celCount, holdFrames
        case targetLayerName, targetFrame, referenceFiles, status
        case resultFiles, productionReferences, palette
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        createdAt = try c.decode(String.self, forKey: .createdAt)
        sceneName = try c.decode(String.self, forKey: .sceneName)
        documentPath = try c.decodeIfPresent(String.self, forKey: .documentPath)
        description = try c.decode(String.self, forKey: .description)
        action = try c.decode(CopilotAction.self, forKey: .action)
        character = try c.decode(CopilotCharacter.self, forKey: .character)
        customLock = try c.decodeIfPresent(String.self, forKey: .customLock)
        style = try c.decode(CopilotStyle.self, forKey: .style)
        celCount = try c.decode(Int.self, forKey: .celCount)
        holdFrames = try c.decode(Int.self, forKey: .holdFrames)
        targetLayerName = try c.decodeIfPresent(String.self, forKey: .targetLayerName)
        targetFrame = try c.decode(Int.self, forKey: .targetFrame)
        referenceFiles = try c.decodeIfPresent([String].self, forKey: .referenceFiles) ?? []
        status = try c.decodeIfPresent(CopilotRequestStatus.self, forKey: .status) ?? .pending
        resultFiles = try c.decodeIfPresent([String].self, forKey: .resultFiles) ?? []
        productionReferences = try c.decodeIfPresent(
            [ProductionReference].self, forKey: .productionReferences) ?? []
        palette = try c.decodeIfPresent(TwoDPalette.self, forKey: .palette)
    }

    public static func timestamp(_ date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd'T'HH-mm-ss'Z'"
        return formatter.string(from: date)
    }

    /// Folder name inside copilot-requests/: timestamp + short id, so
    /// two requests in the same second never collide.
    public var folderName: String {
        "\(createdAt)-\(id.uuidString.prefix(8).lowercased())"
    }

    public var lockText: String? { character.lockText(custom: customLock) }
    public var resolvedPalette: TwoDPalette { palette ?? .glassLung }

    /// The generation brief (brief.md in the package). Written so any
    /// image AI — or a human artist — produces cels that drop straight
    /// into the scene: locks, palette, format, no-text rule, references.
    public func briefMarkdown() -> String {
        var lines: [String] = []
        lines.append("# Copilot request — \(action.displayName)")
        lines.append("")
        lines.append("Scene: \(sceneName)")
        lines.append("Requested: \(createdAt) · \(celCount) cel(s) · "
            + "import on twos (hold \(holdFrames) frames each at 24 fps) "
            + "onto layer \"\(targetLayerName ?? "Cels")\" from frame \(targetFrame)")
        lines.append("")
        lines.append("## Task")
        lines.append(action.briefInstruction)
        lines.append("")
        lines.append("## Scene description")
        lines.append(description.isEmpty ? "(no description given)" : description)
        lines.append("")
        if let lockText {
            lines.append("## Character lock (must match exactly)")
            lines.append(lockText)
            lines.append("")
        }
        lines.append("## Style")
        lines.append(style.briefText)
        lines.append("")
        lines.append("## Palette (\(resolvedPalette.name))")
        lines.append(resolvedPalette.colors
            .map { "- \($0.name) \($0.hex)" }.joined(separator: "\n"))
        lines.append("")
        lines.append("## Format rules")
        lines.append("- Each cel is ONE single full-frame 16:9 image "
            + "(2048×1152 or 1920×1080), edge to edge.")
        lines.append("- No text, no captions, no panel borders, no "
            + "storyboard frames, no watermarks — unless the description "
            + "explicitly asks for in-world signage.")
        lines.append("- Keep character design, costume and palette "
            + "identical across every cel in the set.")
        lines.append("- Name results in story order: cel_001, cel_002, … "
            + "and put them in this package's results/ folder.")
        if !productionReferences.isEmpty {
            lines.append("")
            lines.append("## Production references (locks — must match)")
            for ref in productionReferences {
                lines.append(ref.briefLine)
            }
        }
        if !referenceFiles.isEmpty {
            lines.append("")
            lines.append("## References (in references/)")
            for file in referenceFiles {
                lines.append("- \(file)")
            }
            if action == .inbetweens {
                lines.append("")
                lines.append("The first reference is the key cel before "
                    + "the gap and the last is the key cel after it. "
                    + "Inbetweens must connect them: same setting, same "
                    + "camera, poses evenly spaced between the two keys.")
            }
        }
        lines.append("")
        lines.append("## Returning results")
        lines.append("Drop the finished images into results/, then either "
            + "click Import Results in the studio's Copilot panel, or call "
            + "the MCP tool studio_2d_copilot_fulfill with this package's "
            + "folder as request_path. Results import as cels on twos at "
            + "frame \(targetFrame) on layer \"\(targetLayerName ?? "Cels")\".")
        lines.append("")
        return lines.joined(separator: "\n")
    }
}

// MARK: Request packages on disk

public enum CopilotPackage {
    public static let requestsFolderName = "copilot-requests"
    public static let requestFileName = "request.json"
    public static let briefFileName = "brief.md"
    public static let referencesFolderName = "references"
    public static let resultsFolderName = "results"
    public static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "webp", "tif", "tiff", "heic",
    ]

    /// Writes a request package under
    /// `<projectFolder>/copilot-requests/<timestamp-id>/` containing
    /// request.json, brief.md, references/ (copied reference images)
    /// and an empty results/ for the external AI. Returns the package
    /// folder. Reference data is passed in so core stays file-format
    /// agnostic; names are sanitized to plain file names.
    @discardableResult
    public static func write(
        _ request: CopilotRequest,
        inProjectFolder projectFolder: URL,
        references: [(fileName: String, data: Data)] = []
    ) throws -> URL {
        var request = request
        let folder = projectFolder
            .appendingPathComponent(requestsFolderName, isDirectory: true)
            .appendingPathComponent(request.folderName, isDirectory: true)
        let referencesFolder = folder
            .appendingPathComponent(referencesFolderName, isDirectory: true)
        let resultsFolder = folder
            .appendingPathComponent(resultsFolderName, isDirectory: true)
        let fm = FileManager.default
        try fm.createDirectory(at: referencesFolder, withIntermediateDirectories: true)
        try fm.createDirectory(at: resultsFolder, withIntermediateDirectories: true)

        var written: [String] = []
        for reference in references {
            let name = (reference.fileName as NSString).lastPathComponent
            guard !name.isEmpty else { continue }
            try reference.data.write(
                to: referencesFolder.appendingPathComponent(name), options: .atomic)
            written.append(name)
        }
        if !written.isEmpty { request.referenceFiles = written }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(request).write(
            to: folder.appendingPathComponent(requestFileName), options: .atomic)
        try Data(request.briefMarkdown().utf8).write(
            to: folder.appendingPathComponent(briefFileName), options: .atomic)
        return folder
    }

    /// Loads a request from a package folder (or directly from a
    /// request.json path).
    public static func load(at path: URL) throws -> CopilotRequest {
        let file = path.lastPathComponent == requestFileName
            ? path : path.appendingPathComponent(requestFileName)
        return try JSONDecoder().decode(
            CopilotRequest.self, from: Data(contentsOf: file))
    }

    /// Rewrites request.json in a package (e.g. after fulfilling).
    public static func save(_ request: CopilotRequest, inPackage folder: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(request).write(
            to: folder.appendingPathComponent(requestFileName), options: .atomic)
    }

    public struct Summary: Equatable, Sendable {
        public var folder: URL
        public var request: CopilotRequest
        /// Images waiting in results/ right now.
        public var resultCount: Int
    }

    /// Every request package under `<projectFolder>/copilot-requests/`,
    /// oldest first. Unreadable packages are skipped, not fatal.
    public static func list(inProjectFolder projectFolder: URL) -> [Summary] {
        let root = projectFolder.appendingPathComponent(
            requestsFolderName, isDirectory: true)
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.isDirectoryKey]
        ) else { return [] }
        return entries
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { folder in
                guard let request = try? load(at: folder) else { return nil }
                return Summary(
                    folder: folder, request: request,
                    resultCount: resultImages(inPackage: folder).count)
            }
    }

    /// Result images in a package's results/ folder (or, when given a
    /// plain folder of images, its top level), in natural story order
    /// (cel_2 before cel_10). References are never included.
    public static func resultImages(inPackage folder: URL) -> [URL] {
        let results = folder.appendingPathComponent(
            resultsFolderName, isDirectory: true)
        let fm = FileManager.default
        let searchFolder = fm.fileExists(atPath: results.path) ? results : folder
        guard let entries = try? fm.contentsOfDirectory(
            at: searchFolder, includingPropertiesForKeys: nil
        ) else { return [] }
        return entries
            .filter { imageExtensions.contains($0.pathExtension.lowercased()) }
            .sorted {
                $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent)
                    == .orderedAscending
            }
    }
}

// MARK: On-device assist: blend inbetween + palette cleanup

extension TwoDRGBABuffer {
    /// Alpha-blend of two same-size buffers at `t` (0 = first cel,
    /// 1 = second). This is a crossfade, honestly labelled a "blend
    /// inbetween" in the UI: great for dissolves and soft moves, not a
    /// drawn inbetween. Nil when sizes differ or buffers are invalid.
    public func blended(with other: TwoDRGBABuffer, t: Double) -> TwoDRGBABuffer? {
        guard isValid, other.isValid,
              width == other.width, height == other.height else { return nil }
        let clamped = min(1, max(0, t))
        var out = [UInt8](repeating: 0, count: pixels.count)
        for i in pixels.indices {
            let a = Double(pixels[i])
            let b = Double(other.pixels[i])
            out[i] = UInt8((a + (b - a) * clamped).rounded())
        }
        return TwoDRGBABuffer(width: width, height: height, pixels: out)
    }

    /// Cleanup pass: gentle contrast, dark-line deepening, then a pull
    /// toward the nearest palette color (`strength` 0...1; 1 = fully
    /// quantized). Alpha is preserved; fully transparent pixels are
    /// untouched. Non-destructive — callers write the result as a new
    /// cel/layer and keep the original.
    public func paletteCleaned(
        palette: [TwoDPaletteColor] = GlassLungPalette.colors,
        strength: Double = 0.85,
        contrast: Double = 1.08,
        lineDarken: Double = 0.82
    ) -> TwoDRGBABuffer? {
        guard isValid, !palette.isEmpty else { return nil }
        let swatches: [(r: Double, g: Double, b: Double)] = palette.map {
            let v = $0.vec4
            return (Double(v.x) * 255, Double(v.y) * 255, Double(v.z) * 255)
        }
        let pull = min(1, max(0, strength))
        var out = pixels
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let alpha = pixels[i + 3]
            guard alpha > 0 else { continue }
            var r = Double(pixels[i]), g = Double(pixels[i + 1]), b = Double(pixels[i + 2])
            // Contrast around mid-grey.
            r = (r - 128) * contrast + 128
            g = (g - 128) * contrast + 128
            b = (b - 128) * contrast + 128
            // Deepen ink lines (dark pixels get darker, colors survive).
            let luminance = 0.299 * r + 0.587 * g + 0.114 * b
            if luminance < 90 {
                r *= lineDarken; g *= lineDarken; b *= lineDarken
            }
            // Nearest palette color (weighted so hue shifts cost more).
            var best = swatches[0]
            var bestDistance = Double.greatestFiniteMagnitude
            for swatch in swatches {
                let dr = (r - swatch.r) * 0.30
                let dg = (g - swatch.g) * 0.59
                let db = (b - swatch.b) * 0.11
                let distance = dr * dr + dg * dg + db * db
                if distance < bestDistance {
                    bestDistance = distance
                    best = swatch
                }
            }
            r += (best.r - r) * pull
            g += (best.g - g) * pull
            b += (best.b - b) * pull
            out[i] = UInt8(min(255, max(0, r.rounded())))
            out[i + 1] = UInt8(min(255, max(0, g.rounded())))
            out[i + 2] = UInt8(min(255, max(0, b.rounded())))
        }
        return TwoDRGBABuffer(width: width, height: height, pixels: out)
    }
}

extension TwoDAnimationDocument {
    /// Inserts a raster cel between two adjacent cels on a layer,
    /// splitting the first cel's hold (the blend-inbetween landing
    /// spot). When the neighbours are only 1 frame apart there is no
    /// room to split, so the second cel and everything after it shift
    /// later by `shiftFrames` instead. Returns the inserted frame.
    @discardableResult
    public mutating func insertRasterCelBetween(
        filePath: String,
        layerID: UUID,
        firstFrame: Int,
        secondFrame: Int,
        shiftFrames: Int = 2
    ) -> Int? {
        guard secondFrame > firstFrame,
              let layerIndex = layers.firstIndex(where: { $0.id == layerID }),
              layers[layerIndex].kind != .switchGroup,
              layers[layerIndex].cels.contains(where: { $0.frame == firstFrame }),
              layers[layerIndex].cels.contains(where: { $0.frame == secondFrame })
        else { return nil }
        let gap = secondFrame - firstFrame
        let insertFrame: Int
        if gap >= 2 {
            insertFrame = firstFrame + gap / 2
        } else {
            // No room: push the second cel and all later cels later.
            let shift = max(1, shiftFrames)
            for index in layers[layerIndex].cels.indices
            where layers[layerIndex].cels[index].frame >= secondFrame {
                layers[layerIndex].cels[index].frame += shift
            }
            endFrame += shift
            insertFrame = secondFrame
        }
        let image = TwoDRasterImage(
            filePath: filePath, size: TwoDPoint(Float(width), Float(height)))
        guard importRasterImage(image, toLayer: layerID, atFrame: insertFrame)
        else { return nil }
        return insertFrame
    }
}

// MARK: On-device assist: director check

/// Reads a scene the way a director would and lists plain-language
/// suggestions. Rules only — no AI, no network — so it works offline
/// and every suggestion can be explained.
public enum DirectorCheck {
    public struct Suggestion: Equatable, Sendable, Identifiable {
        public enum Severity: String, Sendable {
            case tip, warning
        }
        public var id: String
        public var severity: Severity
        public var title: String
        public var detail: String
        public init(id: String, severity: Severity, title: String, detail: String) {
            self.id = id
            self.severity = severity
            self.title = title
            self.detail = detail
        }
    }

    public static func analyze(_ document: TwoDAnimationDocument) -> [Suggestion] {
        var suggestions: [Suggestion] = []
        let duration = Double(max(0, document.endFrame - document.startFrame + 1))
            / max(1, document.fps)
        let drawingLayers = document.layers.filter { layer in
            layer.kind != .switchGroup && layer.kind != .fx && layer.follow == nil
        }
        let celHasArtwork: (TwoDCel) -> Bool = { cel in
            !cel.images.isEmpty || !cel.strokes.isEmpty || !cel.fills.isEmpty
                || !cel.maskFills.isEmpty || !cel.patches.isEmpty
        }
        let allCels = drawingLayers.flatMap { layer in
            layer.cels.map { (layer: layer, cel: $0) }
        }
        let artworkCels = allCels.filter { celHasArtwork($0.cel) }

        if artworkCels.isEmpty {
            suggestions.append(.init(
                id: "empty-scene", severity: .warning,
                title: "This scene has no artwork yet",
                detail: "Draw key cels, import a sequence, or use the "
                    + "Copilot panel to prepare a key-cel request."))
            return suggestions
        }

        // Holds: very long holds freeze the scene; 1-frame holds at
        // 24 fps strobe unless they are deliberate impact frames.
        var longHolds: [(layer: String, frame: Int, hold: Int)] = []
        var oneFrameHolds = 0
        for layer in drawingLayers {
            for cel in layer.cels where celHasArtwork(cel) {
                guard let hold = document.exposureLength(
                    forLayer: layer.id, atFrame: cel.frame) else { continue }
                if hold > 48 {
                    longHolds.append((layer.name, cel.frame, hold))
                } else if hold == 1, document.fps >= 24 {
                    oneFrameHolds += 1
                }
            }
        }
        if let longest = longHolds.max(by: { $0.hold < $1.hold }) {
            suggestions.append(.init(
                id: "long-hold", severity: .warning,
                title: "A drawing holds for \(longest.hold) frames "
                    + "(\(String(format: "%.1f", Double(longest.hold) / document.fps))s)",
                detail: "Layer \"\(longest.layer)\" at frame \(longest.frame) "
                    + "stays on screen a long time. Long holds work on a "
                    + "reaction or discovery — if this is not one, add an "
                    + "inbetween or shorten the hold on the exposure sheet."))
        }
        if oneFrameHolds >= 4 {
            suggestions.append(.init(
                id: "strobe-holds", severity: .tip,
                title: "\(oneFrameHolds) drawings hold for a single frame",
                detail: "At 24 fps, 1-frame holds strobe. Anime is usually "
                    + "on twos (2-frame holds) with longer holds on keys — "
                    + "check these are deliberate impact frames."))
        }

        if document.cameraKeyframes.isEmpty, duration >= 4 {
            suggestions.append(.init(
                id: "no-camera", severity: .tip,
                title: "No camera move in a \(String(format: "%.0f", duration))s scene",
                detail: "A slow push-in (zoom 1 → 1.12) adds drama to "
                    + "discoveries and reactions. Add camera keyframes, "
                    + "or keep it locked-off if the stillness is the point."))
        }

        if document.look == .none {
            suggestions.append(.init(
                id: "look-off", severity: .tip,
                title: "Film look is off",
                detail: "Raw cels look flat and digital. Turn on the Glass "
                    + "Lung Look (wand icon, top toolbar) for grain, "
                    + "halation and the teal/amber grade before exporting."))
        }

        let emptyLayers = drawingLayers.filter { layer in
            layer.cels.allSatisfy { !celHasArtwork($0) }
        }
        if !emptyLayers.isEmpty {
            suggestions.append(.init(
                id: "empty-layers", severity: .tip,
                title: "Empty layer(s): \(emptyLayers.map(\.name).joined(separator: ", "))",
                detail: "These layers have no artwork. That is fine for a "
                    + "Paint / fixes layer you have not used yet — delete "
                    + "any others so the scene stays tidy."))
        }

        // Audio timeline: missing, muted-all, clipping risk, and
        // dialogue with no markers to sync against.
        let audio = document.audioTimeline
        if !audio.hasClips, duration >= 6 {
            suggestions.append(.init(
                id: "no-audio", severity: .tip,
                title: "No audio clips yet",
                detail: "The Audio panel (below the exposure sheet) "
                    + "adds dialogue, music, SFX and ambience clips, "
                    + "or records voiceover at the playhead. Even room "
                    + "tone sells a held reaction."))
        }
        if audio.hasClips, audio.audibleClipCount == 0 {
            suggestions.append(.init(
                id: "audio-muted-all", severity: .warning,
                title: "Every audio clip is muted",
                detail: "The scene has \(audio.clipCount) audio "
                    + "clip(s) but none will sound — a track or clip "
                    + "mute, or a solo on an empty track, is silencing "
                    + "the mix. Exports will be silent."))
        }
        if audio.hasClips {
            let peak = TwoDAudioMix.maxPeakGainEstimate(
                timeline: audio,
                startFrame: document.startFrame,
                endFrame: document.endFrame)
            if peak > 1.0 {
                suggestions.append(.init(
                    id: "audio-clipping", severity: .warning,
                    title: "Audio may clip (peak gain "
                        + String(format: "%.2f", peak) + "×)",
                    detail: "Overlapping clips sum past full scale. "
                        + "Pull track/clip volumes down, lower the "
                        + "master, or turn on Normalize in the Audio "
                        + "panel before exporting."))
            }
            let dialogueClips = audio.tracks
                .filter { $0.kind == .dialogue }
                .reduce(0) { $0 + $1.clips.count }
            if dialogueClips > 0, audio.markers.isEmpty, duration >= 6 {
                suggestions.append(.init(
                    id: "audio-no-markers", severity: .tip,
                    title: "Dialogue without cue markers",
                    detail: "Add markers (M key in the Audio panel) "
                        + "at line starts and hits — Prev/Next cue "
                        + "jumps make lip-sync and timing passes fast."))
            }
        }

        if artworkCels.count <= 4, duration >= 4 {
            suggestions.append(.init(
                id: "few-cels", severity: .tip,
                title: "Only \(artworkCels.count) drawings for "
                    + "\(String(format: "%.0f", duration)) seconds",
                detail: "This reads as a slideshow. Add inbetweens between "
                    + "keys (Copilot can prepare the request, or use Blend "
                    + "Inbetween for a soft dissolve) or shorten the scene."))
        }

        // Dope-sheet pose marks (The Fundamentals of Animation): when a
        // scene uses marks, check that far-apart keys have a breakdown
        // and that linking drawings sit between marked keys.
        if document.hasPoseMarks {
            for layer in drawingLayers {
                let cels = layer.cels.sorted { $0.frame < $1.frame }
                let marked = cels.compactMap { cel in cel.role.map { (frame: cel.frame, role: $0) } }
                let keys = marked.filter { $0.role == .key }
                let links = marked.filter { $0.role == .breakdown || $0.role == .inbetween }
                if !links.isEmpty, keys.isEmpty {
                    suggestions.append(.init(
                        id: "no-key-marks-\(layer.id.uuidString.prefix(8))",
                        severity: .tip,
                        title: "\"\(layer.name)\" has inbetweens but no key poses",
                        detail: "Mark the main storytelling drawings as Key (X) so the "
                            + "Director Check can time them against the inbetweens."))
                }
                for pair in zip(keys, keys.dropFirst()) {
                    let start = pair.0.frame, end = pair.1.frame
                    guard end - start >= 4 else { continue }
                    let hasBreakdown = links.contains { $0.frame > start && $0.frame < end }
                    if !hasBreakdown {
                        suggestions.append(.init(
                            id: "key-gap-no-breakdown-\(layer.id.uuidString.prefix(8))-\(start)",
                            severity: .tip,
                            title: "Keys at frames \(start) and \(end) have no breakdown on \"\(layer.name)\"",
                            detail: "Breakdowns show how the character moves between keys. "
                                + "Draw or mark a Breakdown (B) or Inbetween (() between these "
                                + "keys, or hold the key if the pause is intentional."))
                    }
                }
            }
        }

        if suggestions.isEmpty {
            suggestions.append(.init(
                id: "all-good", severity: .tip,
                title: "Director check: this scene looks healthy",
                detail: "Timing, camera, look and layers all pass. Watch it "
                    + "once at full speed before exporting."))
        }
        return suggestions
    }
}
