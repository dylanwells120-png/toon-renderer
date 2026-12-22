import Foundation

// MARK: - Brush engine (core model + dab math)
//
// Real drawing tools for painterly cels, in the spirit of Blender's
// Grease Pencil / a paint app: ink, textured grease pencil, paint,
// airbrush and eraser strokes with adjustable size, density, hardness
// and spacing, per-point pressure, and deterministic texture. A brush
// stroke is stored as its path + settings (never baked pixels), and
// renderers stamp the dabs this file computes, so canvas and movie
// export draw the identical stroke. Legacy strokes (no brush) keep
// rendering as plain round-cap paths.

public enum TwoDBrushKind: String, Codable, Sendable, CaseIterable {
    // Original brushes (raw values kept so old .toon2d files load).
    case ink
    case greasePencil = "grease"
    case paint
    case airbrush
    case eraser
    // Anime drawing set (0.31.0).
    case gPen = "gpen"
    case brushPen = "brush_pen"
    case softPencil = "soft_pencil"
    case mediumPencil = "medium_pencil"
    case roughPencil = "rough_pencil"
    case flatMarker = "flat_marker"
    case screentoneDots = "screentone_dots"
    case screentoneLines = "screentone_lines"
    case softEraser = "eraser_soft"
    case hardEraser = "eraser_hard"

    public var displayName: String {
        switch self {
        case .ink: "Ink Brush"
        case .greasePencil: "Grease Pencil"
        case .paint: "Paint Brush"
        case .airbrush: "Airbrush"
        case .eraser: "Eraser"
        case .gPen: "G-Pen Ink"
        case .brushPen: "Brush Pen"
        case .softPencil: "Soft Pencil"
        case .mediumPencil: "Medium Pencil"
        case .roughPencil: "Rough Pencil"
        case .flatMarker: "Flat Marker"
        case .screentoneDots: "Screentone Dots"
        case .screentoneLines: "Screentone Lines"
        case .softEraser: "Soft Eraser"
        case .hardEraser: "Hard Eraser"
        }
    }

    /// Eraser variants remove paint with destination-out dabs.
    public var isEraser: Bool {
        switch self {
        case .eraser, .softEraser, .hardEraser: true
        default: false
        }
    }

    /// Ink/pen media that taper at stroke ends and with pressure.
    var isPen: Bool {
        switch self {
        case .gPen, .brushPen, .ink, .greasePencil: true
        default: false
        }
    }

    /// Pencil media that pick up paper grain.
    var usesPaperGrain: Bool {
        switch self {
        case .softPencil, .mediumPencil, .roughPencil, .greasePencil: true
        default: false
        }
    }

    /// Accepts "grease", "grease_pencil", "pencil", "gpen", "marker", ...
    public static func named(_ raw: String) -> TwoDBrushKind? {
        switch raw.trimmingCharacters(in: .whitespaces).lowercased()
            .replacingOccurrences(of: "-", with: "_")
            .replacingOccurrences(of: " ", with: "_") {
        case "ink", "ink_brush": .ink
        case "gpen", "g_pen", "ink_pen", "hard_ink", "hard_ink_pen", "pen": .gPen
        case "brushpen", "brush_pen": .brushPen
        case "brush": .brushPen
        case "soft_pencil", "softpencil": .softPencil
        case "medium_pencil", "mediumpencil", "pencil": .mediumPencil
        case "rough_pencil", "roughpencil", "rough", "textured_pencil": .roughPencil
        case "grease", "grease_pencil", "charcoal": .greasePencil
        case "flat_marker", "flatmarker", "marker": .flatMarker
        case "paint", "paint_brush", "oil", "gouache": .paint
        case "airbrush", "spray": .airbrush
        case "screentone", "screentone_dots", "halftone", "halftone_dots", "tone": .screentoneDots
        case "screentone_lines", "halftone_lines", "tone_lines": .screentoneLines
        case "eraser", "erase": .eraser
        case "eraser_soft", "soft_eraser", "kneaded": .softEraser
        case "eraser_hard", "hard_eraser": .hardEraser
        default: nil
        }
    }

    /// Per-dab alpha at full density/pressure. Dabs overlap along the
    /// stroke, so paint and airbrush build up gradually like real media.
    var dabAlphaFactor: Float {
        switch self {
        case .ink: 0.6
        case .greasePencil: 0.55
        case .paint: 0.5
        case .airbrush: 0.16
        case .eraser: 0.85
        case .gPen: 1
        case .brushPen: 0.9
        case .softPencil: 0.45
        case .mediumPencil: 0.7
        case .roughPencil: 0.6
        case .flatMarker: 1
        case .screentoneDots, .screentoneLines: 1
        case .softEraser, .hardEraser: 1
        }
    }

    /// How strongly pressure shrinks the dab (1 = full response).
    var pressureSizeResponse: Float {
        switch self {
        case .ink: 0.8
        case .greasePencil: 0.65
        case .paint: 0.45
        case .airbrush: 0.3
        case .eraser: 0.6
        case .gPen: 0.9
        case .brushPen: 0.85
        case .softPencil: 0.55
        case .mediumPencil: 0.6
        case .roughPencil: 0.5
        case .flatMarker: 0
        case .screentoneDots, .screentoneLines: 0
        case .softEraser: 0.2
        case .hardEraser: 0.15
        }
    }

    /// Textured kinds stamp several jittered sub-dabs per step.
    var subDabsPerStep: Int {
        switch self {
        case .greasePencil: 4
        case .paint: 3
        case .gPen, .ink, .airbrush, .eraser: 1
        case .brushPen: 3
        case .softPencil: 3
        case .mediumPencil: 2
        case .roughPencil: 5
        case .flatMarker: 1
        case .screentoneDots, .screentoneLines: 1
        case .softEraser, .hardEraser: 1
        }
    }

    /// Brushes that ignore pressure and lay solid, untapered dabs.
    var isSolid: Bool {
        switch self {
        case .flatMarker, .hardEraser, .screentoneDots, .screentoneLines: true
        default: false
        }
    }

    public var defaultSettings: TwoDBrushSettings {
        switch self {
        case .ink:
            TwoDBrushSettings(kind: self, size: 6, density: 1, hardness: 0.9, spacing: 0.12, taper: 0.65)
        case .greasePencil:
            TwoDBrushSettings(kind: self, size: 14, density: 0.85, hardness: 0.55, spacing: 0.18, taper: 0.5, texture: 0.55)
        case .paint:
            TwoDBrushSettings(kind: self, size: 48, density: 0.9, hardness: 0.65, spacing: 0.14, taper: 0.2, texture: 0.35)
        case .airbrush:
            TwoDBrushSettings(kind: self, size: 90, density: 0.7, hardness: 0.1, spacing: 0.1, taper: 0, texture: 0)
        case .eraser:
            TwoDBrushSettings(kind: self, size: 36, density: 1, hardness: 0.8, spacing: 0.12, taper: 0.2)
        case .gPen:
            TwoDBrushSettings(kind: self, size: 7, density: 1, hardness: 1, spacing: 0.07, taper: 0.85, texture: 0)
        case .brushPen:
            TwoDBrushSettings(kind: self, size: 20, density: 0.95, hardness: 0.75, spacing: 0.09, taper: 0.9, texture: 0.15)
        case .softPencil:
            TwoDBrushSettings(kind: self, size: 9, density: 0.6, hardness: 0.25, spacing: 0.1, taper: 0.55, texture: 0.55)
        case .mediumPencil:
            TwoDBrushSettings(kind: self, size: 11, density: 0.8, hardness: 0.45, spacing: 0.12, taper: 0.45, texture: 0.4)
        case .roughPencil:
            TwoDBrushSettings(kind: self, size: 15, density: 0.75, hardness: 0.3, spacing: 0.18, taper: 0.4, texture: 0.85)
        case .flatMarker:
            TwoDBrushSettings(kind: self, size: 28, density: 1, hardness: 1, spacing: 0.06, taper: 0, texture: 0)
        case .screentoneDots:
            TwoDBrushSettings(kind: self, size: 26, density: 1, hardness: 1, spacing: 0.3, taper: 0, texture: 0)
        case .screentoneLines:
            TwoDBrushSettings(kind: self, size: 26, density: 1, hardness: 1, spacing: 0.32, taper: 0, texture: 0)
        case .softEraser:
            TwoDBrushSettings(kind: self, size: 52, density: 1, hardness: 0.12, spacing: 0.1, taper: 0, texture: 0)
        case .hardEraser:
            TwoDBrushSettings(kind: self, size: 28, density: 1, hardness: 1, spacing: 0.08, taper: 0, texture: 0)
        }
    }
}

/// Settings stamped into a stroke when it is drawn. `size` is the dab
/// diameter in stage pixels; `density` is how much medium each dab lays
/// down (0...1); `opacity` is the overall stroke transparency (0...1);
/// `hardness` is edge falloff (1 = hard round dab, 0 = soft airbrush
/// puff); `spacing` is the step between dabs as a fraction of size;
/// `taper` is end/pressure taper strength (0...1); `texture` is paper
/// grain/bleed strength (0...1); `seed` makes texture deterministic.
public struct TwoDBrushSettings: Codable, Equatable, Sendable {
    public var kind: TwoDBrushKind
    public var size: Float
    public var density: Float
    public var hardness: Float
    public var spacing: Float
    public var seed: UInt32
    public var opacity: Float
    public var taper: Float
    public var texture: Float

    public init(
        kind: TwoDBrushKind,
        size: Float,
        density: Float = 1,
        hardness: Float = 0.8,
        spacing: Float = 0.12,
        seed: UInt32 = 1,
        opacity: Float = 1,
        taper: Float = 0.65,
        texture: Float = 0
    ) {
        self.kind = kind
        self.size = size
        self.density = density
        self.hardness = hardness
        self.spacing = spacing
        self.seed = seed
        self.opacity = opacity
        self.taper = taper
        self.texture = texture
    }

    private enum CodingKeys: String, CodingKey {
        case kind, size, density, hardness, spacing, seed, opacity, taper, texture
    }

    // Old brush strokes have no opacity/taper/texture keys: use defaults.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        kind = try container.decode(TwoDBrushKind.self, forKey: .kind)
        size = try container.decode(Float.self, forKey: .size)
        density = try container.decodeIfPresent(Float.self, forKey: .density) ?? 1
        hardness = try container.decodeIfPresent(Float.self, forKey: .hardness) ?? 0.8
        spacing = try container.decodeIfPresent(Float.self, forKey: .spacing) ?? 0.12
        seed = try container.decodeIfPresent(UInt32.self, forKey: .seed) ?? 1
        let defaults = kind.defaultSettings
        opacity = try container.decodeIfPresent(Float.self, forKey: .opacity) ?? 1
        taper = try container.decodeIfPresent(Float.self, forKey: .taper) ?? defaults.taper
        texture = try container.decodeIfPresent(Float.self, forKey: .texture) ?? defaults.texture
    }

    public var isValid: Bool {
        size.isFinite && size > 0 && size <= 2000
            && density.isFinite && (0...1).contains(density)
            && hardness.isFinite && (0...1).contains(hardness)
            && spacing.isFinite && spacing > 0 && spacing <= 2
            && opacity.isFinite && (0...1).contains(opacity)
            && taper.isFinite && (0...1).contains(taper)
            && texture.isFinite && (0...1).contains(texture)
    }

    public var clamped: TwoDBrushSettings {
        var copy = self
        copy.size = min(max(size.isFinite ? size : 4, 0.5), 2000)
        copy.density = min(max(density.isFinite ? density : 1, 0), 1)
        copy.hardness = min(max(hardness.isFinite ? hardness : 0.8, 0), 1)
        copy.spacing = min(max(spacing.isFinite ? spacing : 0.12, 0.02), 2)
        copy.opacity = min(max(opacity.isFinite ? opacity : 1, 0), 1)
        copy.taper = min(max(taper.isFinite ? taper : 0.65, 0), 1)
        copy.texture = min(max(texture.isFinite ? texture : 0, 0), 1)
        return copy
    }
}

/// Optional paper grain laid over the stage so strokes sit on the page.
/// Disabled by default (`amount == 0`), stored in the document so the
/// canvas and exports show the same paper. `scale` sizes the grain in
/// stage pixels (1 = default tooth).
public struct TwoDPaperTexture: Codable, Equatable, Sendable {
    public var amount: Float
    public var seed: UInt32
    public var scale: Float

    public init(amount: Float = 0, seed: UInt32 = 41, scale: Float = 1) {
        self.amount = amount
        self.seed = seed
        self.scale = scale
    }

    public static let none = TwoDPaperTexture()

    public var isEnabled: Bool { amount > 0 }

    public var isValid: Bool {
        amount.isFinite && (0...1).contains(amount)
            && scale.isFinite && scale > 0 && scale <= 8
    }
}

/// One stamped dab of a brush stroke, in stage coordinates. Renderers
/// draw a radial-falloff disc of `radius` at `center` with `alpha`
/// (times stroke color alpha and layer opacity); eraser dabs composite
/// destination-out within their cel's layer.
public struct TwoDBrushDab: Equatable, Sendable {
    public var center: TwoDPoint
    public var radius: Float
    public var alpha: Float
    public var hardness: Float

    public init(center: TwoDPoint, radius: Float, alpha: Float, hardness: Float) {
        self.center = center
        self.radius = radius
        self.alpha = alpha
        self.hardness = hardness
    }
}

public enum TwoDBrushEngine {
    public static let maximumDabs = 40_000

    /// Deterministic 0...1 hash for texture jitter (splitmix64).
    static func hash01(seed: UInt32, index: Int, salt: Int) -> Float {
        var z = UInt64(seed) &* 0x9E3779B97F4A7C15
        z &+= UInt64(bitPattern: Int64(index)) &* 0xBF58476D1CE4E5B9
        z &+= UInt64(bitPattern: Int64(salt)) &* 0x94D049BB133111EB
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        z ^= z >> 31
        return Float(z >> 40) / Float(1 << 24)
    }

    /// Deterministic paper-grain value 0...1 at a stage point. The same
    /// point always gives the same grain so overlapping pencil strokes
    /// share the paper tooth instead of each having its own noise.
    public static func paperGrain(x: Float, y: Float, seed: UInt32) -> Float {
        let cell: Float = 3
        let cx = Int((x / cell).rounded(.down))
        let cy = Int((y / cell).rounded(.down))
        let flat = (cx &* 73_856_093) ^ (cy &* 19_349_663)
        return hash01(seed: seed, index: flat, salt: cy &+ 97)
    }

    /// Stroke stabilizer: exponential smoothing toward the raw path.
    /// `amount` 0 = raw points, 1 = heavy lag (smooth ink lines).
    /// First and last points are preserved exactly.
    public static func stabilized(_ points: [TwoDPoint], amount: Float) -> [TwoDPoint] {
        guard points.count > 2, amount > 0 else { return points }
        let follow = 1 - min(max(amount, 0), 1) * 0.88
        var result: [TwoDPoint] = [points[0]]
        var current = points[0]
        for point in points.dropFirst() {
            current = TwoDPoint(
                current.x + (point.x - current.x) * follow,
                current.y + (point.y - current.y) * follow
            )
            result.append(current)
        }
        result[result.count - 1] = points[points.count - 1]
        return result
    }

    /// Resamples a path into evenly spaced samples with interpolated
    /// pressure. Missing pressures default to 1.
    static func samples(
        points: [TwoDPoint], pressures: [Float], step: Float
    ) -> [(point: TwoDPoint, pressure: Float, distance: Float)] {
        guard let first = points.first else { return [] }
        func pressure(at index: Int) -> Float {
            guard pressures.indices.contains(index) else { return 1 }
            let value = pressures[index]
            return value.isFinite ? min(max(value, 0), 1) : 1
        }
        guard points.count > 1 else {
            return [(first, pressure(at: 0), 0)]
        }
        var result: [(TwoDPoint, Float, Float)] = [(first, pressure(at: 0), 0)]
        var travelled: Float = 0
        var nextAt = step
        for index in 1..<points.count {
            let a = points[index - 1]
            let b = points[index]
            let segment = hypot(b.x - a.x, b.y - a.y)
            guard segment > 0 else { continue }
            while nextAt <= travelled + segment {
                let t = (nextAt - travelled) / segment
                result.append((
                    TwoDPoint(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t),
                    pressure(at: index - 1)
                        + (pressure(at: index) - pressure(at: index - 1)) * t,
                    nextAt
                ))
                nextAt += step
                if result.count >= maximumDabs { return result }
            }
            travelled += segment
        }
        if let last = points.last, result.last?.0 != last {
            result.append((last, pressure(at: points.count - 1), travelled))
        }
        return result
    }

    public static func pathLength(_ points: [TwoDPoint]) -> Float {
        zip(points, points.dropFirst()).reduce(Float(0)) {
            $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y)
        }
    }
}

extension TwoDStroke {
    /// The dabs renderers stamp for this stroke. Empty for legacy
    /// strokes (no brush settings), which render as plain paths.
    public func brushDabs() -> [TwoDBrushDab] {
        guard let brush, !points.isEmpty else { return [] }
        let settings = brush.clamped
        let kind = settings.kind
        if kind == .screentoneDots || kind == .screentoneLines {
            return TwoDBrushEngine.screentoneDabs(
                points: points, pressures: pressures, settings: settings)
        }
        let step = max(settings.size * settings.spacing, 0.75)
        let samples = TwoDBrushEngine.samples(
            points: points, pressures: pressures, step: step)
        let total = TwoDBrushEngine.pathLength(points)
        // Pens taper at the ends when no pressure was recorded, so
        // mouse-drawn lines still come to a point like a real pen.
        let tapers = pressures.isEmpty && kind.isPen
            && settings.taper > 0.01 && total > settings.size
        let opacity = settings.opacity
        var dabs: [TwoDBrushDab] = []
        dabs.reserveCapacity(min(samples.count * kind.subDabsPerStep,
                                 TwoDBrushEngine.maximumDabs))
        for (index, sample) in samples.enumerated() {
            let pressure = kind.isSolid ? 1 : sample.pressure
            let response = kind.pressureSizeResponse
                * (0.35 + 0.65 * settings.taper)
            var radius = settings.size / 2 * (1 - response * (1 - pressure))
            if tapers {
                let fromEnd = min(sample.distance, total - sample.distance)
                let taperLength = max(settings.size * (0.8 + 2.4 * settings.taper), 0.001)
                let t = min(max(fromEnd / taperLength, 0), 1)
                let eased = t * t * (3 - 2 * t)
                let minScale = 0.12 + 0.22 * (1 - settings.taper)
                radius *= minScale + (1 - minScale) * eased
            }
            let pressureAlpha = kind.isSolid ? 1 : (0.35 + 0.65 * pressure)
            let alpha = min(
                settings.density * opacity * kind.dabAlphaFactor * pressureAlpha,
                1
            )
            if kind == .brushPen {
                // Brush pen: solid core with a faint jittered bleed halo.
                dabs.append(TwoDBrushDab(
                    center: sample.point, radius: max(radius, 0.4),
                    alpha: alpha, hardness: settings.hardness))
                let bleedStrength = 0.12 + 0.25 * settings.texture
                for sub in 0..<kind.subDabsPerStep {
                    let angle = TwoDBrushEngine.hash01(
                        seed: settings.seed, index: index * 8 + sub, salt: 1) * 2 * .pi
                    let spread = TwoDBrushEngine.hash01(
                        seed: settings.seed, index: index * 8 + sub, salt: 2)
                    let offset = radius * (0.7 + 0.4 * spread)
                    dabs.append(TwoDBrushDab(
                        center: TwoDPoint(
                            sample.point.x + cos(angle) * offset,
                            sample.point.y + sin(angle) * offset),
                        radius: max(radius * 0.45, 0.4),
                        alpha: alpha * bleedStrength,
                        hardness: min(settings.hardness, 0.35)))
                    if dabs.count >= TwoDBrushEngine.maximumDabs { return dabs }
                }
                continue
            }
            let subCount = kind.subDabsPerStep
            for sub in 0..<subCount {
                if subCount == 1 {
                    dabs.append(TwoDBrushDab(
                        center: sample.point, radius: max(radius, 0.4),
                        alpha: alpha, hardness: settings.hardness))
                } else {
                    // Textured media: jittered, varied sub-dabs leave
                    // tooth/grain gaps instead of a flat ribbon.
                    let angle = TwoDBrushEngine.hash01(
                        seed: settings.seed, index: index * 8 + sub, salt: 1) * 2 * .pi
                    let spread = TwoDBrushEngine.hash01(
                        seed: settings.seed, index: index * 8 + sub, salt: 2)
                    let texture = min(max(settings.texture, 0.1), 1)
                    let offset = radius * (0.35 + 0.55 * texture) * spread
                    let scale = 0.3 + 0.5 * TwoDBrushEngine.hash01(
                        seed: settings.seed, index: index * 8 + sub, salt: 3)
                    let strength = 0.4 + 0.6 * TwoDBrushEngine.hash01(
                        seed: settings.seed, index: index * 8 + sub, salt: 4)
                    let center = TwoDPoint(
                        sample.point.x + cos(angle) * offset,
                        sample.point.y + sin(angle) * offset)
                    var grain: Float = 1
                    if kind.usesPaperGrain {
                        let tooth = TwoDBrushEngine.paperGrain(
                            x: center.x, y: center.y, seed: settings.seed)
                        let texture: Float = settings.texture
                        let base: Float = 1 - texture * 0.65
                        let modulation: Float = texture * 0.65 * tooth
                        grain = base + modulation
                    }
                    let dabAlpha: Float = min(alpha * strength * grain, 1)
                    dabs.append(TwoDBrushDab(
                        center: center,
                        radius: max(radius * scale, 0.4),
                        alpha: dabAlpha,
                        hardness: settings.hardness))
                }
                if dabs.count >= TwoDBrushEngine.maximumDabs { return dabs }
            }
        }
        return dabs
    }

    public var isEraser: Bool { brush?.kind.isEraser ?? false }
}

extension TwoDBrushEngine {
    /// Screentone brush: fills the stroke band with a regular halftone
    /// dot grid or parallel hatch lines made of small round dabs (so the
    /// canvas, look renderer and movie export share one dab list).
    static func screentoneDabs(
        points: [TwoDPoint], pressures: [Float], settings: TwoDBrushSettings
    ) -> [TwoDBrushDab] {
        let isDots = settings.kind == .screentoneDots
        let pitch = max(settings.size * max(settings.spacing, 0.12), 1.5)
        let step = max(pitch * (isDots ? 0.5 : 0.45), 0.75)
        let samples = samples(points: points, pressures: pressures, step: step)
        guard !samples.isEmpty else { return [] }
        let opacity = settings.opacity
        let baseAlpha = min(settings.density * opacity * settings.kind.dabAlphaFactor, 1)
        var dabs: [TwoDBrushDab] = []
        for (index, sample) in samples.enumerated() {
            let pressure = 0.4 + 0.6 * sample.pressure
            let prev = samples[max(index - 1, 0)].point
            let next = samples[min(index + 1, samples.count - 1)].point
            var dx = next.x - prev.x
            var dy = next.y - prev.y
            let length = hypot(dx, dy)
            if length > 1e-5 { dx /= length; dy /= length } else { dx = 1; dy = 0 }
            let nx = -dy, ny = dx
            let half = settings.size / 2 * (0.35 + 0.65 * sample.pressure)
            let lanes = max(Int(half / pitch), 0)
            let stagger: Float = isDots && index % 2 == 1 ? pitch * 0.5 : 0
            let dotRadius = isDots ? pitch * 0.34 * pressure
                : max(pitch * 0.27, 0.6)
            for lane in -lanes...lanes {
                let offset = Float(lane) * pitch + stagger
                if abs(offset) > half + pitch * 0.25 { continue }
                let center = TwoDPoint(
                    sample.point.x + nx * offset,
                    sample.point.y + ny * offset)
                dabs.append(TwoDBrushDab(
                    center: center, radius: max(dotRadius, 0.5),
                    alpha: baseAlpha, hardness: 1))
                if dabs.count >= TwoDBrushEngine.maximumDabs { return dabs }
            }
        }
        return dabs
    }
}

// MARK: - Geometry helpers (erase / bucket / eyedropper)

public enum TwoDGeometry {
    public static func distance(
        from point: TwoDPoint, toSegment a: TwoDPoint, _ b: TwoDPoint
    ) -> Float {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return hypot(point.x - a.x, point.y - a.y) }
        let t = min(max(((point.x - a.x) * dx + (point.y - a.y) * dy) / lengthSquared, 0), 1)
        return hypot(point.x - (a.x + dx * t), point.y - (a.y + dy * t))
    }

    public static func distanceToPath(_ point: TwoDPoint, _ path: [TwoDPoint]) -> Float {
        guard let first = path.first else { return .infinity }
        guard path.count > 1 else { return hypot(point.x - first.x, point.y - first.y) }
        return zip(path, path.dropFirst()).map {
            distance(from: point, toSegment: $0.0, $0.1)
        }.min() ?? .infinity
    }

    /// Distance between two segments (0 when they cross).
    public static func distance(
        segment a: TwoDPoint, _ b: TwoDPoint,
        toSegment c: TwoDPoint, _ d: TwoDPoint
    ) -> Float {
        func cross(_ o: TwoDPoint, _ p: TwoDPoint, _ q: TwoDPoint) -> Float {
            (p.x - o.x) * (q.y - o.y) - (p.y - o.y) * (q.x - o.x)
        }
        let d1 = cross(c, d, a), d2 = cross(c, d, b)
        let d3 = cross(a, b, c), d4 = cross(a, b, d)
        if ((d1 > 0) != (d2 > 0)) && ((d3 > 0) != (d4 > 0)) { return 0 }
        return min(
            distance(from: a, toSegment: c, d),
            distance(from: b, toSegment: c, d),
            distance(from: c, toSegment: a, b),
            distance(from: d, toSegment: a, b))
    }

    /// Closest approach between two paths.
    public static func distanceBetweenPaths(
        _ first: [TwoDPoint], _ second: [TwoDPoint]
    ) -> Float {
        guard let a = first.first, let b = second.first else { return .infinity }
        if first.count == 1 { return distanceToPath(a, second) }
        if second.count == 1 { return distanceToPath(b, first) }
        var best = Float.infinity
        for i in 1..<first.count {
            for j in 1..<second.count {
                best = min(best, distance(
                    segment: first[i - 1], first[i],
                    toSegment: second[j - 1], second[j]))
                if best == 0 { return 0 }
            }
        }
        return best
    }

    public static func pointInPolygon(_ point: TwoDPoint, _ polygon: [TwoDPoint]) -> Bool {
        guard polygon.count >= 3 else { return false }
        var inside = false
        var previous = polygon[polygon.count - 1]
        for current in polygon {
            if (current.y > point.y) != (previous.y > point.y) {
                let crossingX = current.x
                    + (point.y - current.y) / (previous.y - current.y)
                    * (previous.x - current.x)
                if point.x < crossingX { inside.toggle() }
            }
            previous = current
        }
        return inside
    }
}

extension TwoDCel {
    /// Whole-stroke erase: removes strokes (and fills) the eraser path
    /// touches. Returns how many items were removed. The eraser stroke
    /// itself is not stored; this is the "delete what I scrub over"
    /// mode, complementing destination-out eraser strokes.
    @discardableResult
    public mutating func eraseItems(intersecting eraser: TwoDStroke) -> Int {
        let reach = (eraser.brush?.size ?? eraser.width) / 2
        let before = strokes.count + fills.count
        strokes.removeAll { stroke in
            !stroke.isEraser
                && TwoDGeometry.distanceBetweenPaths(stroke.points, eraser.points)
                    <= reach + stroke.width / 2
        }
        fills.removeAll { fill in
            fill.points.contains {
                TwoDGeometry.distanceToPath($0, eraser.points) <= reach
            } || eraser.points.contains {
                TwoDGeometry.pointInPolygon($0, fill.points)
            } || (!fill.points.isEmpty && TwoDGeometry.distanceBetweenPaths(
                fill.points + [fill.points[0]], eraser.points) <= reach)
        }
        return before - (strokes.count + fills.count)
    }

    /// Paint bucket: recolors the topmost fill region containing the
    /// point; on empty cel area, lays a stage-sized fill behind
    /// everything (paint the background). Returns what happened.
    public enum BucketResult: Equatable, Sendable {
        case recoloredFill
        case paintedBackground
    }

    @discardableResult
    public mutating func bucketFill(
        at point: TwoDPoint, color: Vec4,
        stageWidth: Int, stageHeight: Int
    ) -> BucketResult {
        if let index = fills.lastIndex(where: {
            TwoDGeometry.pointInPolygon(point, $0.points)
        }) {
            fills[index].color = color
            return .recoloredFill
        }
        fills.insert(TwoDFill(points: [
            TwoDPoint(0, 0),
            TwoDPoint(Float(stageWidth), 0),
            TwoDPoint(Float(stageWidth), Float(stageHeight)),
            TwoDPoint(0, Float(stageHeight)),
        ], color: color), at: 0)
        return .paintedBackground
    }

    /// Eyedropper: topmost stroke color near the point, else the
    /// topmost fill containing it, else nil (caller uses background).
    public func colorAt(_ point: TwoDPoint, tolerance: Float = 6) -> Vec4? {
        let fill = fills.last { TwoDGeometry.pointInPolygon(point, $0.points) }
        for stroke in strokes.reversed() where !stroke.isEraser {
            let reach = max(stroke.width / 2, tolerance)
            if TwoDGeometry.distanceToPath(point, stroke.points) <= reach {
                // A shape drawn later hides this line.
                if let fill, (fill.paintGroup ?? 0) > (stroke.paintGroup ?? 0) {
                    return fill.color
                }
                return stroke.color
            }
        }
        return fill?.color
    }
}
