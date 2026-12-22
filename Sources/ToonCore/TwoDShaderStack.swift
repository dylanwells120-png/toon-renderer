import Foundation

// MARK: - 2D anime shader stack (core model)
//
// A document can carry a stack of 2D look shaders for the whole frame
// (`TwoDAnimationDocument.shaders`) and each layer can carry its own
// stack (`TwoDLayer.shaders`). Entries are ordered: index 0 runs first.
// 3D scenes carry a whole-frame stack too (`SceneDocument.shaders`).
// The macOS renderer (ToonMetal) executes the stack in Metal; pure
// validation and stack editing live here so they are unit-tested on
// every platform and shared by the app and the MCP tools.

public enum TwoDShaderKind: String, Codable, CaseIterable, Sendable {
    /// Edge detection drawn as ink lines over the artwork.
    case outline
    /// Cel shading: posterizes colors into hard bands.
    case posterize
    /// Glow: blooms pixels brighter than the threshold.
    case bloom
    /// Splits the red and blue channels outward from the center.
    case chromaticAberration = "chromatic_aberration"
    /// Manga focus lines / radial speed lines converging on the center.
    case speedLines = "speed_lines"
    /// Animated film grain (cell-based noise, deterministic per frame).
    case filmGrain = "film_grain"
    /// Screentone dots in the dark areas, rotated by direction.
    case halftone
    /// Metal code stored in the entry, written in the shader editor.
    case custom

    /// The fixed effects, without `custom`.
    public static let builtIn = allCases.filter { $0 != .custom }

    public var displayName: String {
        switch self {
        case .outline: "Ink Outline"
        case .posterize: "Cel Posterize"
        case .bloom: "Bloom Glow"
        case .chromaticAberration: "Chromatic Aberration"
        case .speedLines: "Speed Lines"
        case .filmGrain: "Film Grain"
        case .halftone: "Halftone Screentone"
        case .custom: "Custom Shader"
        }
    }

    public var summary: String {
        switch self {
        case .outline:
            "Edge detection draws ink lines; in 3D it also follows object silhouettes. Threshold sets edge cutoff, density sets line thickness, color is the ink."
        case .posterize:
            "Quantizes colors into flat cel bands. Density sets the band count, threshold shifts contrast, color tints the shadows."
        case .bloom:
            "Blurs the bright areas and screen-blends them back. Threshold sets what glows, density sets the glow radius, color tints it."
        case .chromaticAberration:
            "Offsets red and blue channels away from the center. Density sets the channel split distance, direction rotates it, threshold limits it to the outer frame."
        case .speedLines:
            "Radial anime focus lines around the center. Density sets line count, threshold sets the clear center radius, direction rotates the pattern, color is the ink."
        case .filmGrain:
            "Deterministic moving grain. Density sets grain cell size, threshold sets the brightness tilt, color tints the grain, strength sets its opacity."
        case .halftone:
            "Rotated screentone dots in dark areas. Density sets dot frequency, threshold sets the darkness cutoff, direction rotates the screen, color is the ink."
        case .custom:
            "Your own shader code. What the sliders do is up to the code."
        }
    }

    /// Maps caller spellings (aliases included) to a shader kind.
    public static func named(_ raw: String) -> TwoDShaderKind? {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .replacingOccurrences(of: " ", with: "_")
            .replacingOccurrences(of: "-", with: "_")
        switch key {
        case "outline", "ink", "ink_line", "ink_lines", "edge", "edges", "edge_ink":
            return .outline
        case "posterize", "cel", "cel_shading", "celshading", "color_posterize", "posterise":
            return .posterize
        case "bloom", "glow":
            return .bloom
        case "chromatic_aberration", "chromatic", "chromaticaberration", "aberration":
            return .chromaticAberration
        case "speed_lines", "speedlines", "focus_lines", "radial_lines", "manga_lines":
            return .speedLines
        case "film_grain", "grain", "noise":
            return .filmGrain
        case "halftone", "screentone", "screen_tone", "dots":
            return .halftone
        default:
            return TwoDShaderKind(rawValue: key)
        }
    }

    /// Index passed to the Metal kernel; keep in sync with TwoDShaders.swift.
    public var metalIndex: UInt32 {
        switch self {
        case .outline: 0
        case .posterize: 1
        case .bloom: 2
        case .chromaticAberration: 3
        case .speedLines: 4
        case .filmGrain: 5
        case .halftone: 6
        case .custom: 7
        }
    }

    public var defaultParameters: TwoDShaderParameters {
        let ink = Vec4(0.075, 0.062, 0.094, 1)
        switch self {
        case .outline:
            return TwoDShaderParameters(
                strength: 0.85, threshold: 0.22, color: ink,
                direction: 0, density: 0.35)
        case .posterize:
            return TwoDShaderParameters(
                strength: 0.8, threshold: 0.5, color: Vec4(0.16, 0.12, 0.22, 1),
                direction: 0, density: 0.35)
        case .bloom:
            return TwoDShaderParameters(
                strength: 0.6, threshold: 0.62, color: Vec4(1, 0.9, 0.72, 1),
                direction: 0, density: 0.45)
        case .chromaticAberration:
            return TwoDShaderParameters(
                strength: 0.45, threshold: 0.15, color: Vec4(1, 1, 1, 1),
                direction: 0, density: 0.4)
        case .speedLines:
            return TwoDShaderParameters(
                strength: 0.75, threshold: 0.45, color: ink,
                direction: 0, density: 0.5)
        case .filmGrain:
            return TwoDShaderParameters(
                strength: 0.4, threshold: 0.5, color: Vec4(1, 1, 1, 1),
                direction: 0, density: 0.3)
        case .halftone:
            return TwoDShaderParameters(
                strength: 0.85, threshold: 0.32, color: ink,
                direction: 45, density: 0.5)
        case .custom:
            return TwoDShaderTemplate.starter.parameters
        }
    }
}

/// Parameters shared by the 2D shaders. Each kind uses the fields that
/// make sense for its look; unused fields stay valid and harmless.
public struct TwoDShaderParameters: Codable, Equatable, Sendable {
    /// 0...1 blend amount of the effect.
    public var strength: Float
    /// 0...1 edge / brightness / darkness cutoff.
    public var threshold: Float
    /// Ink or tint color (components 0...1).
    public var color: Vec4
    /// Pattern rotation in degrees (-180...180).
    public var direction: Float
    /// 0...1 density: band count, line count, dot frequency, glow radius or grain size.
    public var density: Float

    public init(
        strength: Float = 0.75,
        threshold: Float = 0.35,
        color: Vec4 = Vec4(0.075, 0.062, 0.094, 1),
        direction: Float = 0,
        density: Float = 0.5
    ) {
        self.strength = strength
        self.threshold = threshold
        self.color = color
        self.direction = direction
        self.density = density
    }

    private enum CodingKeys: String, CodingKey {
        case strength, threshold, color, direction, density
    }

    // Lenient decoding so older/partial JSON keeps working with the kind defaults.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        strength = Self.clampUnit(
            try container.decodeIfPresent(Float.self, forKey: .strength) ?? 0.75, fallback: 0.75)
        threshold = Self.clampUnit(
            try container.decodeIfPresent(Float.self, forKey: .threshold) ?? 0.35, fallback: 0.35)
        let rawColor = try container.decodeIfPresent(Vec4.self, forKey: .color)
            ?? Vec4(0.075, 0.062, 0.094, 1)
        color = Vec4(
            Self.clampUnit(rawColor.x, fallback: 0), Self.clampUnit(rawColor.y, fallback: 0),
            Self.clampUnit(rawColor.z, fallback: 0), Self.clampUnit(rawColor.w, fallback: 1))
        direction = Self.clampDirection(
            try container.decodeIfPresent(Float.self, forKey: .direction) ?? 0)
        density = Self.clampUnit(
            try container.decodeIfPresent(Float.self, forKey: .density) ?? 0.5, fallback: 0.5)
    }

    static func clampUnit(_ value: Float, fallback: Float) -> Float {
        value.isFinite ? min(max(value, 0), 1) : fallback
    }

    static func clampDirection(_ value: Float) -> Float {
        value.isFinite ? min(max(value, -180), 180) : 0
    }

    /// Copy with every field forced into its valid range (NaN/inf fall
    /// back to neutral values). Used when loading partial/legacy JSON and
    /// by UI controls so a stray value can never poison a stack.
    public var clamped: TwoDShaderParameters {
        TwoDShaderParameters(
            strength: Self.clampUnit(strength, fallback: 0.75),
            threshold: Self.clampUnit(threshold, fallback: 0.35),
            color: Vec4(
                Self.clampUnit(color.x, fallback: 0), Self.clampUnit(color.y, fallback: 0),
                Self.clampUnit(color.z, fallback: 0), Self.clampUnit(color.w, fallback: 1)),
            direction: Self.clampDirection(direction),
            density: Self.clampUnit(density, fallback: 0.5))
    }

    public var isValid: Bool {
        strength.isFinite && (0...1).contains(strength)
            && threshold.isFinite && (0...1).contains(threshold)
            && density.isFinite && (0...1).contains(density)
            && direction.isFinite && (-180...180).contains(direction)
            && [color.x, color.y, color.z, color.w].allSatisfy {
                $0.isFinite && (0...1).contains($0)
            }
    }
}

/// One entry in a shader stack. `id` lets the UI and MCP tools address an
/// entry across reorders.
public struct TwoDShaderEntry: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var kind: TwoDShaderKind
    public var isEnabled: Bool
    public var parameters: TwoDShaderParameters
    /// Name, Metal code and library texture of a custom shader.
    public var name: String
    public var source: String
    public var texture: String?

    public init(
        id: UUID = UUID(),
        kind: TwoDShaderKind,
        isEnabled: Bool = true,
        parameters: TwoDShaderParameters? = nil,
        name: String = "",
        source: String? = nil,
        texture: String? = nil
    ) {
        self.name = name
        self.source = source ?? (kind == .custom ? TwoDShaderTemplate.starter.source : "")
        self.texture = texture
        self.id = id
        self.kind = kind
        self.isEnabled = isEnabled
        self.parameters = parameters ?? kind.defaultParameters
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, isEnabled, enabled, parameters, name, source, texture
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        kind = try container.decode(TwoDShaderKind.self, forKey: .kind)
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled)
            ?? container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        source = try container.decodeIfPresent(String.self, forKey: .source) ?? ""
        texture = try container.decodeIfPresent(String.self, forKey: .texture)
        if let patch = try container.decodeIfPresent(
            ParametersPatch.self, forKey: .parameters) {
            var merged = kind.defaultParameters
            if let value = patch.strength { merged.strength = value }
            if let value = patch.threshold { merged.threshold = value }
            if let value = patch.color { merged.color = value }
            if let value = patch.direction { merged.direction = value }
            if let value = patch.density { merged.density = value }
            parameters = merged.clamped
        } else {
            parameters = kind.defaultParameters
        }
    }

    private struct ParametersPatch: Decodable {
        var strength: Float?
        var threshold: Float?
        var color: Vec4?
        var direction: Float?
        var density: Float?
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(kind, forKey: .kind)
        try container.encode(isEnabled, forKey: .isEnabled)
        try container.encode(parameters, forKey: .parameters)
        if !name.isEmpty { try container.encode(name, forKey: .name) }
        if !source.isEmpty { try container.encode(source, forKey: .source) }
        try container.encodeIfPresent(texture, forKey: .texture)
    }

    public var isValid: Bool {
        parameters.isValid && name.count <= 200
            && (kind != .custom || Self.sourceProblem(source) == nil)
    }
}

/// One-tap shader stack presets for the Shaders window. Applying a
/// preset replaces the target stack (undoable in the app).
public struct TwoDShaderPreset: Sendable, Identifiable {
    public var id: String
    public var name: String
    public var summary: String
    public var kinds: [TwoDShaderKind]

    public func makeStack() -> [TwoDShaderEntry] {
        kinds.map { TwoDShaderEntry(kind: $0) }
    }

    public static let all: [TwoDShaderPreset] = [
        TwoDShaderPreset(
            id: "anime-ink", name: "Anime Ink",
            summary: "Ink outline over flat cel bands.",
            kinds: [.posterize, .outline]),
        TwoDShaderPreset(
            id: "manga-tone", name: "Manga Tone",
            summary: "Ink lines with halftone screentone shading.",
            kinds: [.outline, .halftone]),
        TwoDShaderPreset(
            id: "dream-bloom", name: "Dream Bloom",
            summary: "Soft glow with a gentle channel split.",
            kinds: [.bloom, .chromaticAberration]),
        TwoDShaderPreset(
            id: "action-lines", name: "Action Lines",
            summary: "Radial speed lines with ink edges.",
            kinds: [.outline, .speedLines]),
        TwoDShaderPreset(
            id: "film-finish", name: "Film Finish",
            summary: "Cel bands, slight aberration and moving grain.",
            kinds: [.posterize, .chromaticAberration, .filmGrain]),
    ]

    public static func named(_ raw: String) -> TwoDShaderPreset? {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .replacingOccurrences(of: " ", with: "-")
            .replacingOccurrences(of: "_", with: "-")
        return all.first { $0.id == key || $0.name.lowercased() == raw.lowercased() }
    }
}

/// A document that carries shader stacks: a whole-frame stack and, for 2D
/// documents, one stack per layer. The Shaders window and the MCP tools
/// edit every production type through this one interface.
public protocol ShaderStackHost {
    /// 3D scenes give shaders their depth and camera.
    var is3D: Bool { get }
    var fps: Double { get }
    var startFrame: Int { get }
    var endFrame: Int { get }
    /// The stack for the whole frame (layerID nil) or a specific layer.
    func shaderStack(forLayer layerID: UUID?) -> [TwoDShaderEntry]
    /// Replaces a stack after validating it. False when the stack is
    /// invalid or the layer does not exist.
    @discardableResult
    mutating func setShaderStack(
        _ stack: [TwoDShaderEntry], forLayer layerID: UUID?) -> Bool
    /// True when any stack has an enabled shader.
    var hasEnabledShaders: Bool { get }
}

public extension ShaderStackHost {
    static var maximumShaderCount: Int { TwoDShaderEntry.maximumStackCount }

    /// Replaces a stack with a preset's entries.
    @discardableResult
    mutating func applyShaderPreset(
        _ preset: TwoDShaderPreset, forLayer layerID: UUID?
    ) -> Bool {
        setShaderStack(preset.makeStack(), forLayer: layerID)
    }

    /// Appends a shader to the frame stack or a layer stack.
    @discardableResult
    mutating func addShader(
        _ kind: TwoDShaderKind,
        parameters: TwoDShaderParameters? = nil,
        isEnabled: Bool = true,
        forLayer layerID: UUID? = nil
    ) -> UUID? {
        addShader(
            TwoDShaderEntry(
                kind: kind, isEnabled: isEnabled,
                parameters: parameters ?? kind.defaultParameters),
            forLayer: layerID)
    }

    /// Appends a ready-made entry, such as one from a template.
    @discardableResult
    mutating func addShader(_ entry: TwoDShaderEntry, forLayer layerID: UUID? = nil) -> UUID? {
        setShaderStack(shaderStack(forLayer: layerID) + [entry], forLayer: layerID) ? entry.id : nil
    }

    /// Edits one shader entry in place. The transform runs on a copy and
    /// the edit is rejected (returning false) if it makes the entry invalid.
    @discardableResult
    mutating func updateShader(
        id: UUID,
        forLayer layerID: UUID?,
        _ transform: (inout TwoDShaderEntry) -> Void
    ) -> Bool {
        var stack = shaderStack(forLayer: layerID)
        guard let index = stack.firstIndex(where: { $0.id == id }) else { return false }
        transform(&stack[index])
        guard stack[index].isValid else { return false }
        return setShaderStack(stack, forLayer: layerID)
    }

    @discardableResult
    mutating func removeShader(id: UUID, forLayer layerID: UUID?) -> Bool {
        var stack = shaderStack(forLayer: layerID)
        guard let index = stack.firstIndex(where: { $0.id == id }) else { return false }
        stack.remove(at: index)
        return setShaderStack(stack, forLayer: layerID)
    }

    /// Moves an entry to a new stack position (clamped to the stack bounds).
    @discardableResult
    mutating func moveShader(
        id: UUID, toIndex target: Int, forLayer layerID: UUID?
    ) -> Bool {
        var stack = shaderStack(forLayer: layerID)
        guard let index = stack.firstIndex(where: { $0.id == id }) else { return false }
        let entry = stack.remove(at: index)
        let clamped = min(max(target, 0), stack.count)
        stack.insert(entry, at: clamped)
        return setShaderStack(stack, forLayer: layerID)
    }
}

public extension TwoDShaderEntry {
    static let maximumStackCount = 32

    /// Shared stack rule: bounded count, entries in range, unique ids.
    static func isValidStack(_ stack: [TwoDShaderEntry]) -> Bool {
        stack.count <= maximumStackCount
            && stack.allSatisfy(\.isValid)
            && Set(stack.map(\.id)).count == stack.count
    }
}

extension TwoDAnimationDocument: ShaderStackHost {
    public var is3D: Bool { false }

    public func shaderStack(forLayer layerID: UUID?) -> [TwoDShaderEntry] {
        guard let layerID else { return shaders }
        return layers.first(where: { $0.id == layerID })?.shaders ?? []
    }

    public var hasEnabledShaders: Bool {
        shaders.contains(where: \.isEnabled)
            || layers.contains { $0.shaders.contains(where: \.isEnabled) }
    }

    @discardableResult
    public mutating func setShaderStack(
        _ stack: [TwoDShaderEntry], forLayer layerID: UUID?
    ) -> Bool {
        guard TwoDShaderEntry.isValidStack(stack) else { return false }
        if let layerID {
            guard let index = layers.firstIndex(where: { $0.id == layerID }) else {
                return false
            }
            layers[index].shaders = stack
        } else {
            shaders = stack
        }
        return true
    }
}

/// 3D scenes have one whole-frame stack and no layers.
extension SceneDocument: ShaderStackHost {
    public var is3D: Bool { true }

    public func shaderStack(forLayer layerID: UUID?) -> [TwoDShaderEntry] {
        layerID == nil ? shaders ?? [] : []
    }

    public var hasEnabledShaders: Bool {
        (shaders ?? []).contains(where: \.isEnabled)
    }

    @discardableResult
    public mutating func setShaderStack(
        _ stack: [TwoDShaderEntry], forLayer layerID: UUID?
    ) -> Bool {
        guard layerID == nil, TwoDShaderEntry.isValidStack(stack) else { return false }
        shaders = stack.isEmpty ? nil : stack
        return true
    }
}
