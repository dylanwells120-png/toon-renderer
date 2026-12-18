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
    case ink
    case greasePencil = "grease"
    case paint
    case airbrush
    case eraser

    public var displayName: String {
        switch self {
        case .ink: "Ink Brush"
        case .greasePencil: "Grease Pencil"
        case .paint: "Paint Brush"
        case .airbrush: "Airbrush"
        case .eraser: "Eraser"
        }
    }

    /// Accepts "grease", "grease_pencil", "grease-pencil", "pencil", ...
    public static func named(_ raw: String) -> TwoDBrushKind? {
        switch raw.trimmingCharacters(in: .whitespaces).lowercased()
            .replacingOccurrences(of: "-", with: "_") {
        case "ink", "brush", "ink_brush": .ink
        case "grease", "grease_pencil", "pencil", "charcoal": .greasePencil
        case "paint", "paint_brush", "oil", "gouache": .paint
        case "airbrush", "spray": .airbrush
        case "eraser", "erase": .eraser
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
        }
    }

    /// Textured kinds stamp several jittered sub-dabs per step.
    var subDabsPerStep: Int {
        switch self {
        case .greasePencil: 4
        case .paint: 3
        case .ink, .airbrush, .eraser: 1
        }
    }

    public var defaultSettings: TwoDBrushSettings {
        switch self {
        case .ink:
            TwoDBrushSettings(kind: self, size: 6, density: 1, hardness: 0.9, spacing: 0.12)
        case .greasePencil:
            TwoDBrushSettings(kind: self, size: 14, density: 0.85, hardness: 0.55, spacing: 0.18)
        case .paint:
            TwoDBrushSettings(kind: self, size: 48, density: 0.9, hardness: 0.65, spacing: 0.14)
        case .airbrush:
            TwoDBrushSettings(kind: self, size: 90, density: 0.7, hardness: 0.1, spacing: 0.1)
        case .eraser:
            TwoDBrushSettings(kind: self, size: 36, density: 1, hardness: 0.8, spacing: 0.12)
        }
    }
}

/// Settings stamped into a stroke when it is drawn. `size` is the dab
/// diameter in stage pixels; `density` is how much medium each dab lays
/// down (0...1); `hardness` is edge falloff (1 = hard round dab,
/// 0 = soft airbrush puff); `spacing` is the step between dabs as a
/// fraction of size; `seed` makes grease/paint texture deterministic.
public struct TwoDBrushSettings: Codable, Equatable, Sendable {
    public var kind: TwoDBrushKind
    public var size: Float
    public var density: Float
    public var hardness: Float
    public var spacing: Float
    public var seed: UInt32

    public init(
        kind: TwoDBrushKind,
        size: Float,
        density: Float = 1,
        hardness: Float = 0.8,
        spacing: Float = 0.12,
        seed: UInt32 = 1
    ) {
        self.kind = kind
        self.size = size
        self.density = density
        self.hardness = hardness
        self.spacing = spacing
        self.seed = seed
    }

    public var isValid: Bool {
        size.isFinite && size > 0 && size <= 2000
            && density.isFinite && (0...1).contains(density)
            && hardness.isFinite && (0...1).contains(hardness)
            && spacing.isFinite && spacing > 0 && spacing <= 2
    }

    public var clamped: TwoDBrushSettings {
        var copy = self
        copy.size = min(max(size.isFinite ? size : 4, 0.5), 2000)
        copy.density = min(max(density.isFinite ? density : 1, 0), 1)
        copy.hardness = min(max(hardness.isFinite ? hardness : 0.8, 0), 1)
        copy.spacing = min(max(spacing.isFinite ? spacing : 0.12, 0.02), 2)
        return copy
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
        let step = max(settings.size * settings.spacing, 0.75)
        let samples = TwoDBrushEngine.samples(
            points: points, pressures: pressures, step: step)
        let total = TwoDBrushEngine.pathLength(points)
        // Ink/grease taper at the ends when no pressure was recorded,
        // so mouse-drawn lines still come to a point like a real pen.
        let tapers = pressures.isEmpty
            && (settings.kind == .ink || settings.kind == .greasePencil)
            && total > settings.size
        var dabs: [TwoDBrushDab] = []
        dabs.reserveCapacity(min(samples.count * settings.kind.subDabsPerStep,
                                 TwoDBrushEngine.maximumDabs))
        for (index, sample) in samples.enumerated() {
            let pressure = sample.pressure
            var radius = settings.size / 2
                * (1 - settings.kind.pressureSizeResponse * (1 - pressure))
            if tapers {
                let fromEnd = min(sample.distance, total - sample.distance)
                let t = min(max(fromEnd / (settings.size * 1.6), 0), 1)
                radius *= 0.3 + 0.7 * (t * t * (3 - 2 * t))
            }
            let alpha = min(
                settings.density * settings.kind.dabAlphaFactor
                    * (0.4 + 0.6 * pressure),
                1
            )
            let subCount = settings.kind.subDabsPerStep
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
                    let offset = radius * 0.55 * spread
                    let scale = 0.35 + 0.45 * TwoDBrushEngine.hash01(
                        seed: settings.seed, index: index * 8 + sub, salt: 3)
                    let strength = 0.45 + 0.55 * TwoDBrushEngine.hash01(
                        seed: settings.seed, index: index * 8 + sub, salt: 4)
                    dabs.append(TwoDBrushDab(
                        center: TwoDPoint(
                            sample.point.x + cos(angle) * offset,
                            sample.point.y + sin(angle) * offset),
                        radius: max(radius * scale, 0.4),
                        alpha: alpha * strength,
                        hardness: settings.hardness))
                }
                if dabs.count >= TwoDBrushEngine.maximumDabs { return dabs }
            }
        }
        return dabs
    }

    public var isEraser: Bool { brush?.kind == .eraser }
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
        for stroke in strokes.reversed() where !stroke.isEraser {
            let reach = max(stroke.width / 2, tolerance)
            if TwoDGeometry.distanceToPath(point, stroke.points) <= reach {
                return stroke.color
            }
        }
        for fill in fills.reversed()
        where TwoDGeometry.pointInPolygon(point, fill.points) {
            return fill.color
        }
        return nil
    }
}
