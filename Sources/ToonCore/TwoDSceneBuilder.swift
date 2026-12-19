import Foundation

// MARK: - AI scene building (shapes -> cel strokes)
//
// An AI (or any program) describes a 2D scene as structured shapes instead
// of hand-plotting stroke points. Coordinates are stage pixels with the
// origin at the TOP-LEFT, x right, y down — the same space the canvas
// draws in (default stage 1920x1080). Colors are "#RRGGBB" / "#RRGGBBAA"
// hex strings or [r, g, b] / [r, g, b, a] arrays with components 0...1.
//
// A shape `fill` becomes a true filled polygon region (TwoDFill) drawn
// under the outline, optionally with a two-tone `shade` copy offset by
// `shade_offset`. `strokes()` still returns legacy scanline fill strokes
// for callers that only handle strokes; the builder/session use
// `artwork()` so documents carry real paint regions.

public enum TwoDSceneBuilderError: Error, Equatable, LocalizedError {
    case invalid(String)

    public var errorDescription: String? {
        switch self {
        case .invalid(let reason): "Invalid 2D scene: \(reason)"
        }
    }
}

/// A color as written by an AI caller: hex string or 0...1 component array.
public enum TwoDColorValue: Codable, Equatable, Sendable {
    case hex(String)
    case components([Float])

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let string = try? container.decode(String.self) {
            self = .hex(string)
        } else if let components = try? container.decode([Float].self) {
            self = .components(components)
        } else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Color must be a \"#RRGGBB\" hex string or [r, g, b] / [r, g, b, a] array."
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .hex(let string): try container.encode(string)
        case .components(let components): try container.encode(components)
        }
    }

    public func vec4(palette: TwoDPalette = .glassLung) throws -> Vec4 {
        switch self {
        case .components(let components):
            guard components.count == 3 || components.count == 4,
                  components.allSatisfy({ $0.isFinite && (0...1).contains($0) }) else {
                throw TwoDSceneBuilderError.invalid(
                    "color array must be [r, g, b] or [r, g, b, a] with components 0...1"
                )
            }
            return Vec4(
                components[0], components[1], components[2],
                components.count == 4 ? components[3] : 1
            )
        case .hex(let string):
            if let color = palette.color(named: string) {
                return color.vec4
            }
            var text = string.trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("#") { text.removeFirst() }
            // Short CSS forms #RGB / #RGBA expand to #RRGGBB / #RRGGBBAA.
            if text.count == 3 || text.count == 4, text.allSatisfy(\.isHexDigit) {
                text = String(text.flatMap { [$0, $0] })
            }
            guard text.count == 6 || text.count == 8,
                  let value = UInt64(text, radix: 16) else {
                throw TwoDSceneBuilderError.invalid(
                    "color \"\(string)\" is not #RRGGBB, #RRGGBBAA, #RGB hex or a palette name"
                )
            }
            if text.count == 6 {
                return Vec4(
                    Float((value >> 16) & 0xFF) / 255,
                    Float((value >> 8) & 0xFF) / 255,
                    Float(value & 0xFF) / 255,
                    1
                )
            }
            return Vec4(
                Float((value >> 24) & 0xFF) / 255,
                Float((value >> 16) & 0xFF) / 255,
                Float((value >> 8) & 0xFF) / 255,
                Float(value & 0xFF) / 255
            )
        }
    }
}

/// Brush settings as written by an AI caller, e.g.
/// `"brush": {"kind": "grease", "size": 18, "density": 0.8}`.
/// Kinds: ink, gpen, brush_pen, soft_pencil, medium_pencil, rough_pencil,
/// grease, flat_marker, paint, airbrush, screentone_dots, screentone_lines,
/// eraser, eraser_soft, eraser_hard.
public struct TwoDBrushSpec: Codable, Equatable, Sendable {
    public var kind: String?
    public var size: Float?
    public var density: Float?
    public var hardness: Float?
    public var spacing: Float?
    public var seed: UInt32?
    public var opacity: Float?
    public var taper: Float?
    public var texture: Float?

    public init(kind: String? = nil, size: Float? = nil, density: Float? = nil,
                hardness: Float? = nil, spacing: Float? = nil, seed: UInt32? = nil,
                opacity: Float? = nil, taper: Float? = nil, texture: Float? = nil) {
        self.kind = kind; self.size = size; self.density = density
        self.hardness = hardness; self.spacing = spacing; self.seed = seed
        self.opacity = opacity; self.taper = taper; self.texture = texture
    }

    public func settings(defaultSize: Float) throws -> TwoDBrushSettings {
        let brushKind: TwoDBrushKind
        if let kind {
            guard let parsed = TwoDBrushKind.named(kind) else {
                throw TwoDSceneBuilderError.invalid(
                    "brush kind \"\(kind)\" is not a known brush "
                    + "(gpen, brush_pen, soft_pencil, medium_pencil, rough_pencil, "
                    + "flat_marker, screentone_dots, screentone_lines, ink, grease, "
                    + "paint, airbrush, eraser, eraser_soft, eraser_hard)")
            }
            brushKind = parsed
        } else { brushKind = .ink }
        var settings = brushKind.defaultSettings
        settings.size = size ?? defaultSize
        if let density { settings.density = density }
        if let hardness { settings.hardness = hardness }
        if let spacing { settings.spacing = spacing }
        if let seed { settings.seed = seed }
        if let opacity { settings.opacity = opacity }
        if let taper { settings.taper = taper }
        if let texture { settings.texture = texture }
        guard settings.isValid else {
            throw TwoDSceneBuilderError.invalid(
                "brush size must be 0...2000 and density/hardness/opacity/taper/texture 0...1, spacing 0...2")
        }
        return settings
    }
}

/// One color stop in a shape gradient, e.g. `{"offset": 0, "color": "#203040"}`.
public struct TwoDGradientStopSpec: Codable, Equatable, Sendable {
    public var offset: Float
    public var color: TwoDColorValue
}

/// Gradient paint for a shape fill. `type` is "linear" (from → to)
/// or "radial" (center + radius). `stops` need at least two offsets
/// from 0 to 1.
public struct TwoDGradientSpec: Codable, Equatable, Sendable {
    public var type: String?
    public var from: [Float]?
    public var to: [Float]?
    public var center: [Float]?
    public var radius: Float?
    public var stops: [TwoDGradientStopSpec]

    public init(
        type: String? = "linear",
        from: [Float]? = nil,
        to: [Float]? = nil,
        center: [Float]? = nil,
        radius: Float? = nil,
        stops: [TwoDGradientStopSpec]
    ) {
        self.type = type
        self.from = from
        self.to = to
        self.center = center
        self.radius = radius
        self.stops = stops
    }

    public func gradient(palette: TwoDPalette = .glassLung) throws -> TwoDFillGradient {
        let kindName = (type ?? "linear").lowercased()
        let kind: TwoDGradientKind
        switch kindName {
        case "linear": kind = .linear
        case "radial": kind = .radial
        default:
            throw TwoDSceneBuilderError.invalid(
                "fill_gradient type must be \"linear\" or \"radial\"")
        }
        guard stops.count >= 2 else {
            throw TwoDSceneBuilderError.invalid(
                "fill_gradient needs at least two stops")
        }
        var resolvedStops: [TwoDGradientStop] = []
        for stop in stops {
            guard stop.offset.isFinite, (0...1).contains(stop.offset) else {
                throw TwoDSceneBuilderError.invalid(
                    "fill_gradient stop offsets must be 0...1")
            }
            resolvedStops.append(TwoDGradientStop(
                offset: stop.offset, color: try stop.color.vec4(palette: palette)))
        }
        let result: TwoDFillGradient
        switch kind {
        case .linear:
            guard let from, from.count == 2, from.allSatisfy(\.isFinite),
                  let to, to.count == 2, to.allSatisfy(\.isFinite) else {
                throw TwoDSceneBuilderError.invalid(
                    "linear fill_gradient needs from and to [x, y] points")
            }
            result = TwoDFillGradient(
                kind: .linear,
                start: TwoDPoint(from[0], from[1]),
                end: TwoDPoint(to[0], to[1]),
                stops: resolvedStops)
        case .radial:
            guard let center, center.count == 2, center.allSatisfy(\.isFinite),
                  let radius, radius.isFinite, radius > 0 else {
                throw TwoDSceneBuilderError.invalid(
                    "radial fill_gradient needs center [x, y] and positive radius")
            }
            let origin = TwoDPoint(center[0], center[1])
            result = TwoDFillGradient(
                kind: .radial,
                start: origin,
                end: TwoDPoint(origin.x + radius, origin.y),
                stops: resolvedStops)
        }
        guard result.isValid else {
            throw TwoDSceneBuilderError.invalid(
                "fill_gradient is invalid (check stop order and geometry)")
        }
        return result
    }
}

/// One drawable shape. Which fields apply depends on `type`:
/// - stroke: `points` as [x, y] or [x, y, pressure] pairs, painted
///   with `brush` settings (ink/grease/paint/airbrush/eraser)
/// - line: `from`, `to`
/// - polyline / polygon: `points` (polygon is always closed)
/// - rectangle: `x`, `y`, `width`, `height`
/// - ellipse: `center`, `radius_x`, `radius_y` (or `x`,`y`,`width`,`height`)
/// - circle: `center`, `radius`
/// Points are [x, y] stage-pixel pairs. `color` is the outline; omit it
/// (with a `fill`) for fill-only. `line_width` defaults to 4.
/// `fill_gradient` paints a linear/radial gradient inside area shapes,
/// `clip_polygon` clips the shape's fills and strokes to that polygon,
/// `smooth` bends polygon/polyline/stroke points into a smooth curve, and
/// `pressures` on a plain outline or polyline tapers its width.
public struct TwoDShapeSpec: Codable, Equatable, Sendable {
    public var type: String
    public var points: [[Float]]?
    public var from: [Float]?
    public var to: [Float]?
    public var x: Float?
    public var y: Float?
    public var width: Float?
    public var height: Float?
    public var center: [Float]?
    public var radius: Float?
    public var radiusX: Float?
    public var radiusY: Float?
    public var segments: Int?
    public var closed: Bool?
    public var color: TwoDColorValue?
    public var fill: TwoDColorValue?
    /// Two-tone shade color for the fill (hard cel shadow).
    public var shade: TwoDColorValue?
    public var shadeOffset: [Float]?
    public var lineWidth: Float?
    public var fillSpacing: Float?
    /// Brush for stroke shapes and shape outlines.
    public var brush: TwoDBrushSpec?
    /// Per-point pressures for stroke shapes (or use [x, y, pressure]).
    public var pressures: [Float]?
    /// Gradient paint for area fills (linear or radial).
    public var fillGradient: TwoDGradientSpec?
    /// Polygon that clips this shape's fill and outline in stage pixels.
    public var clipPolygon: [[Float]]?
    /// Smooth the control points with a Catmull-Rom curve.
    public var smooth: Bool?

    public init(
        type: String,
        points: [[Float]]? = nil,
        from: [Float]? = nil,
        to: [Float]? = nil,
        x: Float? = nil,
        y: Float? = nil,
        width: Float? = nil,
        height: Float? = nil,
        center: [Float]? = nil,
        radius: Float? = nil,
        radiusX: Float? = nil,
        radiusY: Float? = nil,
        segments: Int? = nil,
        closed: Bool? = nil,
        color: TwoDColorValue? = nil,
        fill: TwoDColorValue? = nil,
        shade: TwoDColorValue? = nil,
        shadeOffset: [Float]? = nil,
        lineWidth: Float? = nil,
        fillSpacing: Float? = nil,
        brush: TwoDBrushSpec? = nil,
        pressures: [Float]? = nil,
        fillGradient: TwoDGradientSpec? = nil,
        clipPolygon: [[Float]]? = nil,
        smooth: Bool? = nil
    ) {
        self.type = type
        self.points = points
        self.from = from
        self.to = to
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.center = center
        self.radius = radius
        self.radiusX = radiusX
        self.radiusY = radiusY
        self.segments = segments
        self.closed = closed
        self.color = color
        self.fill = fill
        self.shade = shade
        self.shadeOffset = shadeOffset
        self.lineWidth = lineWidth
        self.fillSpacing = fillSpacing
        self.brush = brush
        self.pressures = pressures
        self.fillGradient = fillGradient
        self.clipPolygon = clipPolygon
        self.smooth = smooth
    }

    private enum CodingKeys: String, CodingKey {
        case type, points, from, to, x, y, width, height, center, radius
        case radiusX = "radius_x"
        case radiusY = "radius_y"
        case segments, closed, color, fill, shade
        case shadeOffset = "shade_offset"
        case lineWidth = "line_width"
        case strokeWidth = "stroke_width"
        case fillSpacing = "fill_spacing"
        case brush, pressures, smooth
        case fillGradient = "fill_gradient"
        case clipPolygon = "clip_polygon"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        type = try container.decode(String.self, forKey: .type)
        points = try container.decodeIfPresent([[Float]].self, forKey: .points)
        from = try container.decodeIfPresent([Float].self, forKey: .from)
        to = try container.decodeIfPresent([Float].self, forKey: .to)
        x = try container.decodeIfPresent(Float.self, forKey: .x)
        y = try container.decodeIfPresent(Float.self, forKey: .y)
        width = try container.decodeIfPresent(Float.self, forKey: .width)
        height = try container.decodeIfPresent(Float.self, forKey: .height)
        center = try container.decodeIfPresent([Float].self, forKey: .center)
        radius = try container.decodeIfPresent(Float.self, forKey: .radius)
        radiusX = try container.decodeIfPresent(Float.self, forKey: .radiusX)
        radiusY = try container.decodeIfPresent(Float.self, forKey: .radiusY)
        segments = try container.decodeIfPresent(Int.self, forKey: .segments)
        closed = try container.decodeIfPresent(Bool.self, forKey: .closed)
        color = try container.decodeIfPresent(TwoDColorValue.self, forKey: .color)
        fill = try container.decodeIfPresent(TwoDColorValue.self, forKey: .fill)
        shade = try container.decodeIfPresent(TwoDColorValue.self, forKey: .shade)
        shadeOffset = try container.decodeIfPresent([Float].self, forKey: .shadeOffset)
        lineWidth = try container.decodeIfPresent(Float.self, forKey: .lineWidth)
            ?? container.decodeIfPresent(Float.self, forKey: .strokeWidth)
        fillSpacing = try container.decodeIfPresent(Float.self, forKey: .fillSpacing)
        brush = try container.decodeIfPresent(TwoDBrushSpec.self, forKey: .brush)
        pressures = try container.decodeIfPresent([Float].self, forKey: .pressures)
        fillGradient = try container.decodeIfPresent(TwoDGradientSpec.self, forKey: .fillGradient)
        clipPolygon = try container.decodeIfPresent([[Float]].self, forKey: .clipPolygon)
        smooth = try container.decodeIfPresent(Bool.self, forKey: .smooth)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(type, forKey: .type)
        try container.encodeIfPresent(points, forKey: .points)
        try container.encodeIfPresent(from, forKey: .from)
        try container.encodeIfPresent(to, forKey: .to)
        try container.encodeIfPresent(x, forKey: .x)
        try container.encodeIfPresent(y, forKey: .y)
        try container.encodeIfPresent(width, forKey: .width)
        try container.encodeIfPresent(height, forKey: .height)
        try container.encodeIfPresent(center, forKey: .center)
        try container.encodeIfPresent(radius, forKey: .radius)
        try container.encodeIfPresent(radiusX, forKey: .radiusX)
        try container.encodeIfPresent(radiusY, forKey: .radiusY)
        try container.encodeIfPresent(segments, forKey: .segments)
        try container.encodeIfPresent(closed, forKey: .closed)
        try container.encodeIfPresent(color, forKey: .color)
        try container.encodeIfPresent(fill, forKey: .fill)
        try container.encodeIfPresent(shade, forKey: .shade)
        try container.encodeIfPresent(shadeOffset, forKey: .shadeOffset)
        try container.encodeIfPresent(lineWidth, forKey: .lineWidth)
        try container.encodeIfPresent(fillSpacing, forKey: .fillSpacing)
        try container.encodeIfPresent(brush, forKey: .brush)
        try container.encodeIfPresent(pressures, forKey: .pressures)
        try container.encodeIfPresent(fillGradient, forKey: .fillGradient)
        try container.encodeIfPresent(clipPolygon, forKey: .clipPolygon)
        try container.encodeIfPresent(smooth, forKey: .smooth)
    }

    /// The outline polygon for area shapes (rectangle/ellipse/circle/polygon),
    /// used for both the outline stroke and scanline fill.
    func outlinePoints() throws -> [TwoDPoint] {
        switch type.lowercased() {
        case "line":
            return [try point(from, field: "from"), try point(to, field: "to")]
        case "polyline", "polygon":
            guard let points, points.count >= 2 else {
                throw TwoDSceneBuilderError.invalid("\(type) needs at least 2 points")
            }
            let raw = try points.map { try point($0, field: "points") }
            if smooth == true, raw.count >= 3 {
                return Self.smoothCurve(raw, closed: type.lowercased() == "polygon")
            }
            return raw
        case "rectangle", "rect":
            guard let x, let y, let width, let height,
                  x.isFinite, y.isFinite, width > 0, height > 0 else {
                throw TwoDSceneBuilderError.invalid(
                    "rectangle needs finite x, y and positive width, height"
                )
            }
            return [
                TwoDPoint(x, y), TwoDPoint(x + width, y),
                TwoDPoint(x + width, y + height), TwoDPoint(x, y + height),
            ]
        case "ellipse", "circle":
            let centerPoint: TwoDPoint
            let rx: Float
            let ry: Float
            if let center {
                centerPoint = try point(center, field: "center")
                rx = radiusX ?? radius ?? 0
                ry = radiusY ?? radius ?? 0
            } else if let x, let y, let width, let height {
                centerPoint = TwoDPoint(x + width / 2, y + height / 2)
                rx = width / 2
                ry = height / 2
            } else {
                throw TwoDSceneBuilderError.invalid(
                    "\(type) needs center + radius/radius_x/radius_y, or x, y, width, height"
                )
            }
            guard rx > 0, ry > 0, rx.isFinite, ry.isFinite else {
                throw TwoDSceneBuilderError.invalid("\(type) radii must be positive")
            }
            let count = min(max(segments ?? 48, 8), 720)
            return (0..<count).map { index in
                let angle = Float(index) / Float(count) * 2 * .pi
                return TwoDPoint(
                    centerPoint.x + rx * cos(angle),
                    centerPoint.y + ry * sin(angle)
                )
            }
        default:
            throw TwoDSceneBuilderError.invalid(
                "unknown shape type \"\(type)\" (use stroke, line, polyline, polygon, rectangle, ellipse, circle)"
            )
        }
    }

    /// Catmull-Rom curve through the control points. Closed curves sample
    /// every segment; open curves sample n-1 segments plus the last point.
    static func smoothCurve(_ pts: [TwoDPoint], closed: Bool, steps: Int = 8) -> [TwoDPoint] {
        guard pts.count >= 3, steps >= 2 else { return pts }
        let count = pts.count
        let segments = closed ? count : count - 1
        var result: [TwoDPoint] = []
        result.reserveCapacity(segments * steps + (closed ? 0 : 1))
        for segment in 0..<segments {
            let p0 = closed ? pts[(segment - 1 + count) % count] : pts[max(segment - 1, 0)]
            let p1 = pts[segment % count]
            let p2 = pts[(segment + 1) % count]
            let p3 = closed ? pts[(segment + 2) % count] : pts[min(segment + 2, count - 1)]
            for step in 0..<steps {
                let t = Float(step) / Float(steps)
                let t2 = t * t
                let t3 = t2 * t
                let x = 0.5 * ((2 * p1.x)
                    + (-p0.x + p2.x) * t
                    + (2 * p0.x - 5 * p1.x + 4 * p2.x - p3.x) * t2
                    + (-p0.x + 3 * p1.x - 3 * p2.x + p3.x) * t3)
                let y = 0.5 * ((2 * p1.y)
                    + (-p0.y + p2.y) * t
                    + (2 * p0.y - 5 * p1.y + 4 * p2.y - p3.y) * t2
                    + (-p0.y + 3 * p1.y - 3 * p2.y + p3.y) * t3)
                result.append(TwoDPoint(x, y))
            }
        }
        if !closed { result.append(pts[count - 1]) }
        return result
    }

    /// Interpolates per-control-point pressures to match `smoothCurve`.
    static func expandPressures(_ pressures: [Float], closed: Bool, steps: Int = 8) -> [Float] {
        guard pressures.count >= 2, steps >= 2 else { return pressures }
        let count = pressures.count
        let segments = closed ? count : count - 1
        var result: [Float] = []
        result.reserveCapacity(segments * steps + (closed ? 0 : 1))
        for segment in 0..<segments {
            let p1 = pressures[segment % count]
            let p2 = pressures[(segment + 1) % count]
            for step in 0..<steps {
                let t = Float(step) / Float(steps)
                result.append(p1 + (p2 - p1) * t)
            }
        }
        if !closed { result.append(pressures[count - 1]) }
        return result
    }

    /// Validated stage-space clipping polygon, if any.
    func resolvedClip() throws -> [TwoDPoint]? {
        guard let clipPolygon else { return nil }
        guard clipPolygon.count >= 3 else {
            throw TwoDSceneBuilderError.invalid(
                "clip_polygon needs at least 3 [x, y] points")
        }
        return try clipPolygon.map { try point($0, field: "clip_polygon") }
    }

    var isAreaShape: Bool {
        ["polygon", "rectangle", "rect", "ellipse", "circle"].contains(type.lowercased())
    }

    var isClosed: Bool {
        isAreaShape || closed == true
    }

    /// Converts the shape to cel strokes: fill scanlines first (if any),
    /// then the outline (unless fill-only).
    public func strokes(palette: TwoDPalette = .glassLung) throws -> [TwoDStroke] {
        if type.lowercased() == "stroke" { return try artwork(palette: palette).strokes }
        let outline = try outlinePoints()
        let width = lineWidth ?? 4
        guard width.isFinite, width > 0, width <= 1000 else {
            throw TwoDSceneBuilderError.invalid("line_width must be between 0 and 1000")
        }
        var result: [TwoDStroke] = []
        let gradient = try fillGradient?.gradient(palette: palette)
        if fill != nil || gradient != nil {
            guard isAreaShape else {
                throw TwoDSceneBuilderError.invalid(
                    "fill and fill_gradient only apply to polygon, rectangle, ellipse and circle shapes"
                )
            }
            let fillColor: Vec4
            if let fill {
                fillColor = try fill.vec4(palette: palette)
            } else {
                fillColor = gradient?.stops.first?.color ?? Vec4(0, 0, 0, 1)
            }
            result += Self.fillStrokes(
                polygon: outline,
                color: fillColor,
                spacing: fillSpacing ?? 8
            )
        }
        if color != nil || (fill == nil && gradient == nil) {
            var points = outline
            if isClosed, let first = points.first, points.last != first {
                points.append(first)
            }
            result.append(TwoDStroke(
                points: points,
                color: try (color ?? .hex("#000000")).vec4(palette: palette),
                width: width,
                clipPoints: try resolvedClip()
            ))
        }
        guard result.allSatisfy(\.isValid) else {
            throw TwoDSceneBuilderError.invalid("shape produced an invalid stroke")
        }
        return result
    }

    /// True paint artwork: fill becomes a filled polygon region (with
    /// optional two-tone shade), outline stays a stroke. This is what
    /// the scene builder and MCP draw store in the document.
    public func artwork(
        palette: TwoDPalette = .glassLung
    ) throws -> (fills: [TwoDFill], strokes: [TwoDStroke]) {
        if type.lowercased() == "stroke" {
            guard fill == nil, shade == nil, fillGradient == nil else {
                throw TwoDSceneBuilderError.invalid("stroke shapes take brush, not fill/shade")
            }
            guard let points, !points.isEmpty else {
                throw TwoDSceneBuilderError.invalid(
                    "stroke needs points as [x, y] or [x, y, pressure] arrays")
            }
            var path: [TwoDPoint] = []
            var pointPressures: [Float] = []
            for pair in points {
                guard pair.count == 2 || pair.count == 3,
                      pair.allSatisfy(\.isFinite) else {
                    throw TwoDSceneBuilderError.invalid(
                        "stroke points must be [x, y] or [x, y, pressure] finite numbers")
                }
                path.append(TwoDPoint(pair[0], pair[1]))
                if pair.count == 3 { pointPressures.append(pair[2]) }
            }
            if let pressures {
                guard pressures.count == path.count else {
                    throw TwoDSceneBuilderError.invalid(
                        "pressures must match the stroke point count")
                }
                pointPressures = pressures
            } else if !pointPressures.isEmpty, pointPressures.count != path.count {
                throw TwoDSceneBuilderError.invalid(
                    "give every stroke point a pressure, or none")
            }
            let settings = try (brush ?? TwoDBrushSpec())
                .settings(defaultSize: lineWidth ?? 6)
            if smooth == true, path.count >= 3 {
                let hadPressures = !pointPressures.isEmpty
                path = Self.smoothCurve(path, closed: false)
                if hadPressures {
                    pointPressures = Self.expandPressures(pointPressures, closed: false)
                }
            }
            let stroke = TwoDStroke(
                points: path,
                color: try (color ?? .hex("#000000")).vec4(palette: palette),
                pressures: pointPressures,
                brush: settings,
                clipPoints: try resolvedClip())
            guard stroke.isValid else {
                throw TwoDSceneBuilderError.invalid(
                    "stroke produced an invalid stroke (pressures must be 0...1)")
            }
            return ([], [stroke])
        }
        let outline = try outlinePoints()
        let width = lineWidth ?? 4
        guard width.isFinite, width > 0, width <= 1000 else {
            throw TwoDSceneBuilderError.invalid("line_width must be between 0 and 1000")
        }
        let clip = try resolvedClip()
        let gradient = try fillGradient?.gradient(palette: palette)
        var fills: [TwoDFill] = []
        if fill != nil || gradient != nil {
            guard isAreaShape else {
                throw TwoDSceneBuilderError.invalid(
                    "fill and fill_gradient only apply to polygon, rectangle, ellipse and circle shapes"
                )
            }
            let fillColor: Vec4
            if let fill {
                fillColor = try fill.vec4(palette: palette)
            } else {
                fillColor = gradient?.stops.first?.color ?? Vec4(0, 0, 0, 1)
            }
            var offset = TwoDPoint(14, 18)
            if let shadeOffset {
                offset = try point(shadeOffset, field: "shade_offset")
            }
            let region = TwoDFill(
                points: outline,
                color: fillColor,
                shadeColor: try shade?.vec4(palette: palette),
                shadeOffset: offset,
                gradient: gradient,
                clipPoints: clip
            )
            guard region.isValid else {
                throw TwoDSceneBuilderError.invalid("shape produced an invalid fill")
            }
            fills.append(region)
        } else if shade != nil {
            throw TwoDSceneBuilderError.invalid("shade requires a fill")
        }
        var strokes: [TwoDStroke] = []
        if color != nil || (fill == nil && gradient == nil) {
            var points = outline
            var strokePressures: [Float] = []
            if let pressures {
                let lower = type.lowercased()
                if smooth == true, lower == "polyline" || lower == "polygon",
                   let controlPoints = self.points,
                   pressures.count == controlPoints.count {
                    strokePressures = Self.expandPressures(
                        pressures, closed: lower == "polygon")
                } else {
                    strokePressures = pressures
                }
            }
            if isClosed, let first = points.first, points.last != first {
                points.append(first)
                if let firstPressure = strokePressures.first {
                    strokePressures.append(firstPressure)
                }
            }
            if !strokePressures.isEmpty, strokePressures.count != points.count {
                throw TwoDSceneBuilderError.invalid(
                    "pressures must match the shape point count")
            }
            strokes.append(TwoDStroke(
                points: points,
                color: try (color ?? .hex("#000000")).vec4(palette: palette),
                width: width,
                pressures: strokePressures,
                brush: try brush?.settings(defaultSize: width),
                clipPoints: clip
            ))
        }
        guard strokes.allSatisfy(\.isValid) else {
            throw TwoDSceneBuilderError.invalid("shape produced an invalid stroke")
        }
        return (fills, strokes)
    }

    private func point(_ pair: [Float]?, field: String) throws -> TwoDPoint {
        guard let pair, pair.count == 2, pair.allSatisfy(\.isFinite) else {
            throw TwoDSceneBuilderError.invalid(
                "\(type) field \"\(field)\" must be an [x, y] pair of finite numbers"
            )
        }
        return TwoDPoint(pair[0], pair[1])
    }

    /// Horizontal scanline fill inside a polygon (even-odd rule).
    static func fillStrokes(
        polygon: [TwoDPoint],
        color: Vec4,
        spacing requestedSpacing: Float
    ) -> [TwoDStroke] {
        guard polygon.count >= 3,
              let minY = polygon.map(\.y).min(),
              let maxY = polygon.map(\.y).max(), maxY > minY else { return [] }
        var spacing = max(requestedSpacing.isFinite ? requestedSpacing : 8, 2)
        // Cap the stroke count so a full-stage fill stays a sane document.
        if (maxY - minY) / spacing > 600 {
            spacing = (maxY - minY) / 600
        }
        var strokes: [TwoDStroke] = []
        var y = minY + spacing / 2
        while y < maxY {
            var crossings: [Float] = []
            for index in polygon.indices {
                let a = polygon[index]
                let b = polygon[(index + 1) % polygon.count]
                guard (a.y <= y && b.y > y) || (b.y <= y && a.y > y) else { continue }
                let t = (y - a.y) / (b.y - a.y)
                crossings.append(a.x + t * (b.x - a.x))
            }
            crossings.sort()
            var index = 0
            while index + 1 < crossings.count {
                let start = crossings[index]
                let end = crossings[index + 1]
                if end > start {
                    strokes.append(TwoDStroke(
                        points: [TwoDPoint(start, y), TwoDPoint(end, y)],
                        color: color,
                        width: spacing
                    ))
                }
                index += 2
            }
            y += spacing
        }
        return strokes
    }
}

// MARK: - Structured scene description

public struct TwoDRasterSpec: Codable, Equatable, Sendable {
    public var path: String
    public var x: Float?
    public var y: Float?
    public var width: Float?
    public var height: Float?
    public var opacity: Float?

    public init(
        path: String, x: Float? = nil, y: Float? = nil,
        width: Float? = nil, height: Float? = nil, opacity: Float? = nil
    ) {
        self.path = path
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.opacity = opacity
    }
}

public struct TwoDCelSpec: Codable, Equatable, Sendable {
    public var frame: Int
    /// Frames this drawing holds. The document end grows to cover it; a
    /// later cel on the same layer must start at or after frame + hold.
    public var hold: Int?
    public var shapes: [TwoDShapeSpec]
    public var images: [TwoDRasterSpec]

    public init(
        frame: Int,
        hold: Int? = nil,
        shapes: [TwoDShapeSpec] = [],
        images: [TwoDRasterSpec] = []
    ) {
        self.frame = frame
        self.hold = hold
        self.shapes = shapes
        self.images = images
    }

    private enum CodingKeys: String, CodingKey { case frame, hold, shapes, images }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        frame = try container.decode(Int.self, forKey: .frame)
        hold = try container.decodeIfPresent(Int.self, forKey: .hold)
        shapes = try container.decodeIfPresent([TwoDShapeSpec].self, forKey: .shapes) ?? []
        images = try container.decodeIfPresent([TwoDRasterSpec].self, forKey: .images) ?? []
    }
}

public struct TwoDLagSpec: Codable, Equatable, Sendable {
    /// Name of the source layer (must appear in the scene's layer list).
    public var source: String
    public var delayFrames: Int

    public init(source: String, delayFrames: Int = 3) {
        self.source = source
        self.delayFrames = delayFrames
    }

    private enum CodingKeys: String, CodingKey {
        case source
        case delayFrames = "delay_frames"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        source = try container.decode(String.self, forKey: .source)
        delayFrames = try container.decodeIfPresent(Int.self, forKey: .delayFrames) ?? 3
    }
}

/// One switch key as written by an AI caller: show the child layer named
/// `child` from `frame`.
public struct TwoDSwitchKeySpec: Codable, Equatable, Sendable {
    public var frame: Int
    public var child: String

    public init(frame: Int, child: String) {
        self.frame = frame
        self.child = child
    }
}

public struct TwoDLayerSpec: Codable, Equatable, Sendable {
    public var name: String
    public var kind: TwoDLayerKind
    /// Name of the parent layer, for cutout hierarchies or switch children.
    public var parent: String?
    public var opacity: Float?
    public var visible: Bool?
    /// When set, this layer is a mirror of the named source layer delayed
    /// by `delay_frames` — same drawing/expression, only timing lags.
    /// Lag layers draw no cels of their own.
    public var follow: TwoDLagSpec?
    /// Multiplane depth 0...2 (1 = with camera, 0.5 = background).
    public var parallax: Float?
    public var cels: [TwoDCelSpec]
    /// Switch-selection keys for a `switch` layer (children are alternatives).
    public var switchKeys: [TwoDSwitchKeySpec]?
    /// Effect settings for an `fx` layer, e.g.
    /// `"fx": {"kind": "rain", "amount": 0.8, "speed": 1.2}`.
    public var fx: TwoDFXSpec?

    public init(
        name: String,
        kind: TwoDLayerKind = .drawing,
        parent: String? = nil,
        opacity: Float? = nil,
        visible: Bool? = nil,
        follow: TwoDLagSpec? = nil,
        parallax: Float? = nil,
        cels: [TwoDCelSpec] = [],
        switchKeys: [TwoDSwitchKeySpec]? = nil,
        fx: TwoDFXSpec? = nil
    ) {
        self.name = name
        self.kind = kind
        self.parent = parent
        self.opacity = opacity
        self.visible = visible
        self.follow = follow
        self.parallax = parallax
        self.cels = cels
        self.switchKeys = switchKeys
        self.fx = fx
    }

    private enum CodingKeys: String, CodingKey {
        case name, kind, parent, opacity, visible, follow, parallax, cels, fx
        case switchKeys = "switch_keys"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        kind = try container.decodeIfPresent(TwoDLayerKind.self, forKey: .kind) ?? .drawing
        parent = try container.decodeIfPresent(String.self, forKey: .parent)
        opacity = try container.decodeIfPresent(Float.self, forKey: .opacity)
        visible = try container.decodeIfPresent(Bool.self, forKey: .visible)
        follow = try container.decodeIfPresent(TwoDLagSpec.self, forKey: .follow)
        parallax = try container.decodeIfPresent(Float.self, forKey: .parallax)
        cels = try container.decodeIfPresent([TwoDCelSpec].self, forKey: .cels) ?? []
        switchKeys = try container.decodeIfPresent([TwoDSwitchKeySpec].self, forKey: .switchKeys)
        fx = try container.decodeIfPresent(TwoDFXSpec.self, forKey: .fx)
    }
}

/// Effect layer settings as written by an AI caller.
public struct TwoDFXSpec: Codable, Equatable, Sendable {
    public var kind: String
    public var amount: Float?
    public var speed: Float?
    public var color: TwoDColorValue?
    public var amountKeys: [TwoDFXAmountKeySpec]?
    public var cycleFrames: Int?
    public var positionKeys: [TwoDFXAmountKeySpec]?

    public init(kind: String, amount: Float? = nil, speed: Float? = nil,
                color: TwoDColorValue? = nil,
                amountKeys: [TwoDFXAmountKeySpec]? = nil,
                cycleFrames: Int? = nil,
                positionKeys: [TwoDFXAmountKeySpec]? = nil) {
        self.kind = kind; self.amount = amount; self.speed = speed
        self.color = color; self.amountKeys = amountKeys
        self.cycleFrames = cycleFrames; self.positionKeys = positionKeys
    }

    private enum CodingKeys: String, CodingKey {
        case kind, amount, speed, color
        case amountKeys = "amount_keys"
        case cycleFrames = "cycle_frames"
        case positionKeys = "position_keys"
    }

    /// Shadow Wipe position keys are written as `{frame, position}` (the
    /// form studio_2d_add_fx and the tool docs use), so accept `position`
    /// as well as `amount` when decoding a scene.
    private struct PositionKeySpec: Decodable {
        var frame: Int
        var position: Float?
        var amount: Float?
        var interpolation: String?
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        kind = try container.decode(String.self, forKey: .kind)
        amount = try container.decodeIfPresent(Float.self, forKey: .amount)
        speed = try container.decodeIfPresent(Float.self, forKey: .speed)
        color = try container.decodeIfPresent(TwoDColorValue.self, forKey: .color)
        amountKeys = try container.decodeIfPresent(
            [TwoDFXAmountKeySpec].self, forKey: .amountKeys)
        cycleFrames = try container.decodeIfPresent(Int.self, forKey: .cycleFrames)
        if let specs = try container.decodeIfPresent(
            [PositionKeySpec].self, forKey: .positionKeys) {
            var keys: [TwoDFXAmountKeySpec] = []
            for (index, spec) in specs.enumerated() {
                guard let value = spec.position ?? spec.amount else {
                    throw DecodingError.dataCorrupted(DecodingError.Context(
                        codingPath: container.codingPath + [CodingKeys.positionKeys],
                        debugDescription: "position_keys[\(index)] entries need frame and position"))
                }
                keys.append(TwoDFXAmountKeySpec(
                    frame: spec.frame, amount: value,
                    interpolation: spec.interpolation))
            }
            positionKeys = keys
        } else {
            positionKeys = nil
        }
    }

    public func settings(palette: TwoDPalette = .glassLung) throws -> TwoDFXSettings {
        guard let fxKind = TwoDFXKind.named(kind) else {
            throw TwoDSceneBuilderError.invalid(
                "fx kind \"\(kind)\" is not rain, steam, flicker, glow or shadow_wipe")
        }
        var keys: [TwoDFXAmountKeyframe] = []
        for key in amountKeys ?? [] {
            guard let interpolation = KeyInterpolation.named(
                key.interpolation ?? "ease_in_out") else {
                throw TwoDSceneBuilderError.invalid(
                    "fx amount key interpolation must be hold, linear, ease_in, ease_out or ease_in_out")
            }
            keys.append(TwoDFXAmountKeyframe(
                frame: key.frame, amount: key.amount,
                interpolation: interpolation))
        }
        var positionKeysResolved: [TwoDFXAmountKeyframe] = []
        for key in positionKeys ?? [] {
            guard let interpolation = KeyInterpolation.named(
                key.interpolation ?? "ease_in_out") else {
                throw TwoDSceneBuilderError.invalid(
                    "fx position key interpolation must be hold, linear, ease_in, ease_out or ease_in_out")
            }
            positionKeysResolved.append(TwoDFXAmountKeyframe(
                frame: key.frame, amount: key.amount,
                interpolation: interpolation))
        }
        let settings = TwoDFXSettings(
            kind: fxKind, amount: amount ?? 0.6, speed: speed ?? 1,
            color: try color?.vec4(palette: palette), amountKeyframes: keys,
            cycleFrames: cycleFrames ?? 192,
            positionKeyframes: positionKeysResolved)
        guard settings.isValid else {
            throw TwoDSceneBuilderError.invalid(
                "fx amount must be 0...1 and speed 0.05...8")
        }
        return settings
    }
}

public struct TwoDFXAmountKeySpec: Codable, Equatable, Sendable {
    public var frame: Int
    public var amount: Float
    public var interpolation: String?

    public init(frame: Int, amount: Float, interpolation: String? = nil) {
        self.frame = frame; self.amount = amount
        self.interpolation = interpolation
    }
}

public struct TwoDCameraKeySpec: Codable, Equatable, Sendable {
    public var frame: Int
    public var center: [Float]?
    public var zoom: Float?
    public var rotation: Float?
    public var interpolation: String?

    public init(frame: Int, center: [Float]? = nil, zoom: Float? = nil,
                rotation: Float? = nil, interpolation: String? = nil) {
        self.frame = frame; self.center = center; self.zoom = zoom
        self.rotation = rotation; self.interpolation = interpolation
    }

    func keyframe(stageWidth: Int, stageHeight: Int) throws -> TwoDCameraKeyframe {
        let centerPoint: TwoDPoint
        if let center {
            guard center.count == 2, center.allSatisfy(\.isFinite) else {
                throw TwoDSceneBuilderError.invalid("camera center must be [x, y]")
            }
            centerPoint = TwoDPoint(center[0], center[1])
        } else {
            centerPoint = TwoDPoint(Float(stageWidth) / 2, Float(stageHeight) / 2)
        }
        guard let mode = KeyInterpolation.named(interpolation ?? "ease") else {
            throw TwoDSceneBuilderError.invalid(
                "camera interpolation must be hold, linear, ease_in, ease_out or ease_in_out")
        }
        let key = TwoDCameraKeyframe(
            frame: frame, center: centerPoint, zoom: zoom ?? 1,
            rotationDegrees: rotation ?? 0, interpolation: mode)
        guard key.isValid else {
            throw TwoDSceneBuilderError.invalid("camera key at frame \(frame) is invalid (zoom 0.05...20)")
        }
        return key
    }
}

/// Film look as written by an AI caller: "glass-lung", "none", or an
/// object with any of grain, gate_weave, halation, vignette, grade,
/// saturation, contrast, seed.
public enum TwoDLookSpec: Codable, Equatable, Sendable {
    case preset(String)
    case settings([String: Double])

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let string = try? container.decode(String.self) {
            self = .preset(string)
        } else if let settings = try? container.decode([String: Double].self) {
            self = .settings(settings)
        } else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "look must be \"glass-lung\", \"none\", or a settings object.")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .preset(let name): try container.encode(name)
        case .settings(let settings): try container.encode(settings)
        }
    }

    public func look() throws -> TwoDFilmLook {
        switch self {
        case .preset(let name):
            switch name.lowercased().replacingOccurrences(of: "_", with: "-") {
            case "glass-lung", "glasslung": return .glassLung
            case "none", "clean", "off": return .none
            default:
                throw TwoDSceneBuilderError.invalid(
                    "unknown look preset \"\(name)\" (use glass-lung or none, or a settings object)")
            }
        case .settings(let values):
            return try TwoDFilmLook.none.applying(settings: values)
        }
    }
}

public extension TwoDFilmLook {
    /// Returns this look with only the given settings changed. A partial
    /// update keeps the fields it does not name (for example gate weave
    /// and grain seed).
    func applying(settings values: [String: Double]) throws -> TwoDFilmLook {
        var look = self
        for (key, value) in values {
            guard value.isFinite else {
                throw TwoDSceneBuilderError.invalid("look \(key) must be finite")
            }
            switch key {
            case "grain", "grain_amount": look.grainAmount = Float(value)
            case "seed", "grain_seed": look.grainSeed = UInt64(max(value, 0))
            case "gate_weave", "gate_weave_pixels": look.gateWeavePixels = Float(value)
            case "halation", "halation_amount": look.halationAmount = Float(value)
            case "vignette", "vignette_amount": look.vignetteAmount = Float(value)
            case "grade", "grade_amount": look.gradeAmount = Float(value)
            case "saturation": look.saturation = Float(value)
            case "contrast": look.contrast = Float(value)
            default:
                throw TwoDSceneBuilderError.invalid(
                    "unknown look setting \"\(key)\" (grain, gate_weave, halation, vignette, grade, saturation, contrast, seed)")
            }
        }
        guard look.isValid else {
            throw TwoDSceneBuilderError.invalid(
                "look settings out of range (grain/halation/vignette/grade 0...1, gate_weave 0...16, saturation/contrast 0...3)")
        }
        return look
    }
}

/// A complete 2D scene an AI can describe in one JSON object and have the
/// studio build into a `.toon2d` document. Layers draw back-to-front in
/// list order. Frame numbers are timeline frames (24 fps default; drawings
/// on twos hold 2 frames).
public struct TwoDSceneSpec: Codable, Equatable, Sendable {
    public var name: String
    public var width: Int?
    public var height: Int?
    public var fps: Double?
    public var startFrame: Int?
    public var endFrame: Int?
    public var backgroundColor: TwoDColorValue?
    public var palette: TwoDPalette?
    public var camera: [TwoDCameraKeySpec]?
    public var look: TwoDLookSpec?
    public var layers: [TwoDLayerSpec]

    public init(
        name: String,
        width: Int? = nil,
        height: Int? = nil,
        fps: Double? = nil,
        startFrame: Int? = nil,
        endFrame: Int? = nil,
        backgroundColor: TwoDColorValue? = nil,
        palette: TwoDPalette? = nil,
        camera: [TwoDCameraKeySpec]? = nil,
        look: TwoDLookSpec? = nil,
        layers: [TwoDLayerSpec]
    ) {
        self.name = name
        self.width = width
        self.height = height
        self.fps = fps
        self.startFrame = startFrame
        self.endFrame = endFrame
        self.backgroundColor = backgroundColor
        self.palette = palette
        self.camera = camera
        self.look = look
        self.layers = layers
    }

    private enum CodingKeys: String, CodingKey {
        case name, width, height, fps, layers, camera, look, palette
        case startFrame = "start_frame"
        case endFrame = "end_frame"
        case backgroundColor = "background_color"
    }
}

public enum TwoDSceneBuilder {
    /// Builds a validated document from a structured scene description.
    /// Layer names must be unique (parent/follow references use names).
    /// The document end frame grows to cover every cel's frame + hold.
    public static func build(_ spec: TwoDSceneSpec) throws -> TwoDAnimationDocument {
        let names = spec.layers.map(\.name)
        guard !spec.layers.isEmpty else {
            throw TwoDSceneBuilderError.invalid("scene needs at least one layer")
        }
        guard names.allSatisfy({ !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else {
            throw TwoDSceneBuilderError.invalid("layer names cannot be empty")
        }
        guard Set(names).count == names.count else {
            throw TwoDSceneBuilderError.invalid(
                "layer names must be unique (parent/follow references use names)"
            )
        }
        let startFrame = spec.startFrame ?? 0
        var endFrame = spec.endFrame ?? (startFrame + 47)
        for layer in spec.layers {
            let sorted = layer.cels.sorted { $0.frame < $1.frame }
            for (index, cel) in sorted.enumerated() {
                guard cel.frame >= startFrame else {
                    throw TwoDSceneBuilderError.invalid(
                        "layer \"\(layer.name)\" cel frame \(cel.frame) is before start_frame \(startFrame)"
                    )
                }
                if let hold = cel.hold {
                    guard hold >= 1 else {
                        throw TwoDSceneBuilderError.invalid(
                            "layer \"\(layer.name)\" cel at frame \(cel.frame) hold must be at least 1"
                        )
                    }
                    if index + 1 < sorted.count, sorted[index + 1].frame < cel.frame + hold {
                        throw TwoDSceneBuilderError.invalid(
                            "layer \"\(layer.name)\" cel at frame \(cel.frame) holds \(hold) frames but the next cel starts at \(sorted[index + 1].frame)"
                        )
                    }
                    endFrame = max(endFrame, cel.frame + hold - 1)
                } else {
                    endFrame = max(endFrame, cel.frame)
                }
            }
            if layer.follow != nil, !layer.cels.isEmpty {
                throw TwoDSceneBuilderError.invalid(
                    "mirror layer \"\(layer.name)\" follows another layer and cannot have its own cels"
                )
            }
            if layer.kind == .fx, !layer.cels.isEmpty {
                throw TwoDSceneBuilderError.invalid(
                    "fx layer \"\(layer.name)\" cannot have cels; it renders procedurally")
            }
            if layer.kind == .switchGroup, !layer.cels.isEmpty {
                throw TwoDSceneBuilderError.invalid(
                    "switch layer \"\(layer.name)\" cannot have its own cels; give the cels to its child layers"
                )
            }
            if let switchKeys = layer.switchKeys, !switchKeys.isEmpty {
                guard layer.kind == .switchGroup else {
                    throw TwoDSceneBuilderError.invalid(
                        "layer \"\(layer.name)\" has switch_keys but is not a switch layer (kind \"switch\")"
                    )
                }
                for key in switchKeys {
                    guard key.frame >= startFrame else {
                        throw TwoDSceneBuilderError.invalid(
                            "layer \"\(layer.name)\" switch key frame \(key.frame) is before start_frame \(startFrame)"
                        )
                    }
                    endFrame = max(endFrame, key.frame)
                }
            }
        }

        for key in spec.camera ?? [] {
            guard key.frame >= startFrame else {
                throw TwoDSceneBuilderError.invalid(
                    "camera key frame \(key.frame) is before start_frame \(startFrame)")
            }
            endFrame = max(endFrame, key.frame)
        }
        let palette = spec.palette ?? .glassLung
        guard palette.isValid else {
            throw TwoDSceneBuilderError.invalid("scene palette must have a name and 1...128 unique valid colors")
        }
        var document = TwoDAnimationDocument(
            name: spec.name,
            width: spec.width ?? 1920,
            height: spec.height ?? 1080,
            fps: spec.fps ?? 24,
            startFrame: startFrame,
            endFrame: endFrame,
            backgroundColor: try spec.backgroundColor?.vec4(palette: palette) ?? Vec4(1, 1, 1, 1),
            look: try spec.look?.look() ?? .none,
            palette: palette
        )
        if let camera = spec.camera {
            let keys = try camera.map {
                try $0.keyframe(stageWidth: document.width, stageHeight: document.height)
            }
            guard document.setCameraKeyframes(keys) else {
                throw TwoDSceneBuilderError.invalid(
                    "camera keys must be unique-framed and inside the scene range")
            }
        }

        // Create layers first so parent/follow name references resolve
        // regardless of list order, then fill in cels.
        var idsByName: [String: UUID] = [:]
        for layerSpec in spec.layers {
            var fxSettings: TwoDFXSettings?
            if layerSpec.kind == .fx {
                fxSettings = try (layerSpec.fx
                    ?? TwoDFXSpec(kind: "rain")).settings(palette: palette)
            } else if layerSpec.fx != nil {
                throw TwoDSceneBuilderError.invalid(
                    "layer \"\(layerSpec.name)\" has fx settings but kind is not \"fx\"")
            }
            let layer = TwoDLayer(
                name: layerSpec.name,
                kind: layerSpec.kind,
                isVisible: layerSpec.visible ?? true,
                opacity: layerSpec.opacity ?? 1,
                parallaxFactor: layerSpec.parallax ?? 1,
                fx: fxSettings
            )
            idsByName[layerSpec.name] = layer.id
            document.layers.append(layer)
        }
        for (index, layerSpec) in spec.layers.enumerated() {
            if let parent = layerSpec.parent {
                guard let parentID = idsByName[parent], parent != layerSpec.name else {
                    throw TwoDSceneBuilderError.invalid(
                        "layer \"\(layerSpec.name)\" parent \"\(parent)\" is not another layer in the scene"
                    )
                }
                document.layers[index].parentID = parentID
            }
            if let follow = layerSpec.follow {
                guard let sourceID = idsByName[follow.source], follow.source != layerSpec.name else {
                    throw TwoDSceneBuilderError.invalid(
                        "mirror layer \"\(layerSpec.name)\" source \"\(follow.source)\" is not another layer in the scene"
                    )
                }
                let lag = TwoDLagFollow(
                    sourceLayerID: sourceID, delayFrames: follow.delayFrames
                )
                guard lag.isValid else {
                    throw TwoDSceneBuilderError.invalid(
                        "mirror layer \"\(layerSpec.name)\" delay_frames must be 0...10000"
                    )
                }
                document.layers[index].follow = lag
            }
            for celSpec in layerSpec.cels.sorted(by: { $0.frame < $1.frame }) {
                var strokes: [TwoDStroke] = []
                var fills: [TwoDFill] = []
                for shape in celSpec.shapes {
                    do {
                        let artwork = try shape.artwork(palette: palette)
                        fills += artwork.fills
                        strokes += artwork.strokes
                    } catch let error as TwoDSceneBuilderError {
                        throw TwoDSceneBuilderError.invalid(
                            "layer \"\(layerSpec.name)\" frame \(celSpec.frame): \(error.errorDescription ?? "bad shape")"
                        )
                    }
                }
                let images = celSpec.images.map { image in
                    TwoDRasterImage(
                        filePath: image.path,
                        position: TwoDPoint(image.x ?? 0, image.y ?? 0),
                        size: TwoDPoint(
                            image.width ?? Float(document.width),
                            image.height ?? Float(document.height)
                        ),
                        opacity: image.opacity ?? 1
                    )
                }
                let cel = TwoDCel(frame: celSpec.frame, strokes: strokes, images: images, fills: fills)
                guard document.setCel(cel, forLayer: document.layers[index].id) else {
                    throw TwoDSceneBuilderError.invalid(
                        "layer \"\(layerSpec.name)\" cel at frame \(celSpec.frame) could not be placed (check frames and image paths)"
                    )
                }
            }
        }
        // Switch keys resolve children after every parent link is set.
        for (index, layerSpec) in spec.layers.enumerated() {
            guard let switchKeys = layerSpec.switchKeys, !switchKeys.isEmpty else { continue }
            let switchID = document.layers[index].id
            var built: [TwoDSwitchKeyframe] = []
            for key in switchKeys {
                guard let childID = idsByName[key.child], key.child != layerSpec.name else {
                    throw TwoDSceneBuilderError.invalid(
                        "switch layer \"\(layerSpec.name)\" key at frame \(key.frame) child \"\(key.child)\" is not another layer in the scene"
                    )
                }
                guard document.layers.contains(where: { $0.id == childID && $0.parentID == switchID }) else {
                    throw TwoDSceneBuilderError.invalid(
                        "switch layer \"\(layerSpec.name)\" key child \"\(key.child)\" must have parent \"\(layerSpec.name)\""
                    )
                }
                built.append(TwoDSwitchKeyframe(frame: key.frame, childLayerID: childID))
            }
            guard Set(built.map(\.frame)).count == built.count else {
                throw TwoDSceneBuilderError.invalid(
                    "switch layer \"\(layerSpec.name)\" has two switch keys on the same frame"
                )
            }
            document.layers[index].switchKeyframes = built.sorted { $0.frame < $1.frame }
        }
        do {
            try document.validate()
        } catch {
            throw TwoDSceneBuilderError.invalid(error.localizedDescription)
        }
        return document
    }
}

// MARK: - Document helpers for AI/MCP editing

extension TwoDAnimationDocument {
    /// Resolves a layer by UUID string or exact name. Throws with the list
    /// of available layers so an AI caller can self-correct.
    public func layerID(namedOrID reference: String) throws -> UUID {
        if let id = UUID(uuidString: reference),
           layers.contains(where: { $0.id == id }) {
            return id
        }
        let matches = layers.filter { $0.name == reference }
        if matches.count == 1, let match = matches.first { return match.id }
        let available = layers.map(\.name).joined(separator: ", ")
        if matches.count > 1 {
            throw TwoDSceneBuilderError.invalid(
                "layer name \"\(reference)\" is ambiguous; use a layer id from studio_2d_get_state"
            )
        }
        throw TwoDSceneBuilderError.invalid(
            "no layer \"\(reference)\"; available layers: \(available.isEmpty ? "(none)" : available)"
        )
    }

    public enum DrawMode: String, Sendable {
        /// Add strokes to the cel at the frame, keeping what is there.
        case append
        /// Replace the cel's strokes, keeping its raster images.
        case replaceStrokes = "replace_strokes"
        /// Replace the whole cel (strokes and images).
        case replaceCel = "replace_cel"
    }

    /// Draws shapes onto a layer at a frame, growing the document end to
    /// cover frame + hold. Returns the number of strokes added.
    @discardableResult
    public mutating func drawShapes(
        _ shapes: [TwoDShapeSpec],
        onLayer id: UUID,
        atFrame frame: Int,
        hold: Int = 2,
        mode: DrawMode = .append,
        palette: TwoDPalette? = nil
    ) throws -> Int {
        guard !shapes.isEmpty else {
            throw TwoDSceneBuilderError.invalid("draw needs at least one shape")
        }
        guard frame >= startFrame else {
            throw TwoDSceneBuilderError.invalid(
                "frame \(frame) is before start_frame \(startFrame)"
            )
        }
        guard hold >= 1 else {
            throw TwoDSceneBuilderError.invalid("hold must be at least 1 frame")
        }
        guard let layerIndex = layers.firstIndex(where: { $0.id == id }) else {
            throw TwoDSceneBuilderError.invalid("layer id not in document")
        }
        guard layers[layerIndex].follow == nil else {
            throw TwoDSceneBuilderError.invalid(
                "layer \"\(layers[layerIndex].name)\" is a mirror/lag layer and cannot be drawn on; draw on its source layer"
            )
        }
        guard layers[layerIndex].kind != .switchGroup else {
            throw TwoDSceneBuilderError.invalid(
                "layer \"\(layers[layerIndex].name)\" is a switch layer and cannot be drawn on; draw on one of its child layers"
            )
        }
        guard layers[layerIndex].kind != .fx else {
            throw TwoDSceneBuilderError.invalid(
                "layer \"\(layers[layerIndex].name)\" is an FX layer and cannot be drawn on"
            )
        }
        guard frame <= TwoDAnimationDocument.maximumFrame,
              hold - 1 <= TwoDAnimationDocument.maximumFrame - frame else {
            throw TwoDSceneBuilderError.invalid("frame + hold runs past the maximum timeline")
        }
        var strokes: [TwoDStroke] = []
        var fills: [TwoDFill] = []
        for shape in shapes {
            let artwork = try shape.artwork(palette: palette ?? self.palette)
            fills += artwork.fills
            strokes += artwork.strokes
        }

        var copy = self
        copy.endFrame = max(copy.endFrame, frame + hold - 1)
        guard copy.endFrame <= Self.maximumFrame,
              copy.endFrame - copy.startFrame <= 1_000_000 else {
            throw TwoDSceneBuilderError.invalid("frame + hold runs past the maximum timeline")
        }
        let existing = copy.layers[layerIndex].cel(exactlyAtFrame: frame)
        let cel: TwoDCel
        switch mode {
        case .append:
            cel = TwoDCel(
                id: existing?.id ?? UUID(),
                frame: frame,
                strokes: (existing?.strokes ?? []) + strokes,
                images: existing?.images ?? [],
                fills: (existing?.fills ?? []) + fills,
                maskFills: existing?.maskFills ?? [],
                patches: existing?.patches ?? [],
                role: existing?.role
            )
        case .replaceStrokes:
            cel = TwoDCel(
                id: existing?.id ?? UUID(),
                frame: frame,
                strokes: strokes,
                images: existing?.images ?? [],
                fills: fills,
                maskFills: existing?.maskFills ?? [],
                patches: existing?.patches ?? [],
                role: existing?.role
            )
        case .replaceCel:
            cel = TwoDCel(frame: frame, strokes: strokes, fills: fills, role: existing?.role)
        }
        guard copy.setCel(cel, forLayer: id) else {
            throw TwoDSceneBuilderError.invalid("could not place cel at frame \(frame)")
        }
        try copy.validate()
        self = copy
        return strokes.count + fills.count
    }
}
