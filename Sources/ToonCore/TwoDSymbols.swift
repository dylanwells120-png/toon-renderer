import Foundation

// Reusable drawn parts ("symbols") for AI drawing through MCP.
//
// A symbol is a named list of shape objects (the same JSON studio_2d_draw
// takes) drawn in the symbol's own coordinates, with (0, 0) as its pivot.
// studio_2d_draw places it with {"type":"symbol","name":…,"at":[x,y],
// "rotation":deg,"scale":s or [sx,sy],"flip_x":bool}, so a hand, head or
// prop is drawn once and stays the same in every pose. Placement expands
// into ordinary shapes before drawing, so renderers never see symbols.

/// A named, reusable list of shapes in local coordinates (pivot at 0,0).
public struct TwoDSymbol: Codable, Equatable, Sendable {
    public var name: String
    /// The shapes as a JSON array string, exactly as studio_2d_draw takes them.
    public var shapesJSON: String

    public init(name: String, shapesJSON: String) {
        self.name = name
        self.shapesJSON = shapesJSON
    }

    public func shapes() throws -> [Any] {
        guard let data = shapesJSON.data(using: .utf8),
              let array = try JSONSerialization.jsonObject(with: data) as? [Any]
        else { throw TwoDSceneBuilderError.invalid("symbol \(name) has unreadable shapes") }
        return array
    }
}

/// A 2D affine placement: scale (with flips), then rotate, then move.
public struct TwoDSymbolPlacement: Equatable, Sendable {
    public var at: (x: Double, y: Double)
    public var rotationDegrees: Double
    public var scale: (x: Double, y: Double)

    public static func == (a: Self, b: Self) -> Bool {
        a.at == b.at && a.rotationDegrees == b.rotationDegrees && a.scale == b.scale
    }

    public init(at: (x: Double, y: Double) = (0, 0), rotationDegrees: Double = 0,
                scale: (x: Double, y: Double) = (1, 1)) {
        self.at = at
        self.rotationDegrees = rotationDegrees
        self.scale = scale
    }

    public func apply(_ x: Double, _ y: Double) -> (Double, Double) {
        let sx = x * scale.x, sy = y * scale.y
        let r = rotationDegrees * .pi / 180
        return (at.x + sx * cos(r) - sy * sin(r), at.y + sx * sin(r) + sy * cos(r))
    }

    /// Uniform size factor for radii, line widths and brush sizes.
    public var sizeFactor: Double { sqrt(abs(scale.x * scale.y)) }
    var isAxisUniform: Bool {
        rotationDegrees.truncatingRemainder(dividingBy: 360) == 0 && abs(scale.x) == abs(scale.y)
    }
}

public enum TwoDSymbolExpander {
    static let maxDepth = 8

    /// Replaces every {"type":"symbol"} entry (recursively, symbols may
    /// contain symbols) with its transformed shapes.
    public static func expand(
        _ shapes: Any, symbols: [TwoDSymbol], depth: Int = 0
    ) throws -> [Any] {
        guard let list = shapes as? [Any] else {
            throw TwoDSceneBuilderError.invalid("shapes must be an array of shape objects")
        }
        guard depth <= maxDepth else {
            throw TwoDSceneBuilderError.invalid("symbols nest more than \(maxDepth) deep (a symbol may contain itself)")
        }
        var result: [Any] = []
        for item in list {
            guard let shape = item as? [String: Any],
                  (shape["type"] as? String)?.lowercased() == "symbol" else {
                result.append(item)
                continue
            }
            guard let name = shape["name"] as? String else {
                throw TwoDSceneBuilderError.invalid("a symbol shape needs name")
            }
            guard let symbol = symbols.first(where: { $0.name == name }) else {
                let known = symbols.map(\.name).joined(separator: ", ")
                throw TwoDSceneBuilderError.invalid(
                    "no symbol named \(name). Define it with studio_2d_define_symbol" +
                    (known.isEmpty ? "." : ". Defined: \(known)."))
            }
            let placement = try placement(from: shape)
            let inner = try expand(try symbol.shapes(), symbols: symbols, depth: depth + 1)
            for child in inner {
                guard let dict = child as? [String: Any] else { continue }
                result.append(transform(dict, by: placement))
            }
        }
        return result
    }

    static func placement(from shape: [String: Any]) throws -> TwoDSymbolPlacement {
        var placement = TwoDSymbolPlacement()
        if let at = shape["at"] {
            guard let point = pair(at) else {
                throw TwoDSceneBuilderError.invalid("symbol at must be [x, y]")
            }
            placement.at = point
        }
        placement.rotationDegrees = number(shape["rotation"]) ?? 0
        if let uniform = number(shape["scale"]) {
            placement.scale = (uniform, uniform)
        } else if let both = shape["scale"].flatMap(pair) {
            placement.scale = both
        }
        if (shape["flip_x"] as? Bool) == true { placement.scale.x = -placement.scale.x }
        if (shape["flip_y"] as? Bool) == true { placement.scale.y = -placement.scale.y }
        return placement
    }

    /// Transforms one shape dictionary. Rectangles always become polygons
    /// and circles/ellipses become smooth polygons when rotated or
    /// unevenly scaled, so the result is exact under any placement.
    static func transform(_ input: [String: Any], by p: TwoDSymbolPlacement) -> [String: Any] {
        var shape = input
        let type = (shape["type"] as? String)?.lowercased() ?? ""
        func point(_ value: Any?) -> [Double]? {
            guard let xy = value.flatMap(pair) else { return nil }
            let moved = p.apply(xy.x, xy.y)
            return [moved.0, moved.1]
        }
        func points(_ value: Any?) -> [[Double]]? {
            guard let list = value as? [Any] else { return nil }
            return list.compactMap { entry -> [Double]? in
                guard let numbers = entry as? [Any], numbers.count >= 2,
                      let x = number(numbers[0]), let y = number(numbers[1]) else { return nil }
                let moved = p.apply(x, y)
                return [moved.0, moved.1] + numbers.dropFirst(2).compactMap { number($0) }
            }
        }

        switch type {
        case "rectangle", "rect":
            if let x = number(shape["x"]), let y = number(shape["y"]),
               let w = number(shape["width"]), let h = number(shape["height"]) {
                shape["type"] = "polygon"
                // Local corners; the shared points step below moves them.
                shape["points"] = [[x, y], [x + w, y], [x + w, y + h], [x, y + h]]
                for key in ["x", "y", "width", "height"] { shape[key] = nil }
            }
        case "circle", "ellipse":
            let rx = number(shape["radius_x"]) ?? number(shape["radius"]) ?? 0
            let ry = number(shape["radius_y"]) ?? number(shape["radius"]) ?? 0
            if let c = shape["center"].flatMap(pair) {
                if p.isAxisUniform {
                    shape["center"] = point(shape["center"])
                    let k = abs(p.scale.x)
                    if shape["radius"] != nil { shape["radius"] = rx * k }
                    if shape["radius_x"] != nil { shape["radius_x"] = rx * k }
                    if shape["radius_y"] != nil { shape["radius_y"] = ry * k }
                } else {
                    let n = max(24, number(shape["segments"]).map(Int.init) ?? 40)
                    var ring: [[Double]] = []
                    for i in 0..<n {
                        let a = 2 * Double.pi * Double(i) / Double(n)
                        // Local ring; the shared points step below moves it.
                        ring.append([c.x + rx * cos(a), c.y + ry * sin(a)])
                    }
                    shape["type"] = "polygon"
                    shape["points"] = ring
                    shape["smooth"] = true
                    for key in ["center", "radius", "radius_x", "radius_y", "segments"] {
                        shape[key] = nil
                    }
                }
            }
        default:
            break
        }
        if shape["points"] != nil, let moved = points(shape["points"]) { shape["points"] = moved }
        if let moved = point(shape["from"]) { shape["from"] = moved }
        if let moved = point(shape["to"]) { shape["to"] = moved }
        if let clip = points(shape["clip_polygon"]) { shape["clip_polygon"] = clip }
        let k = p.sizeFactor
        if let width = number(shape["line_width"]) { shape["line_width"] = width * k }
        // The light stays put in the world: the shade offset scales with
        // the part but does not turn with it.
        if let offset = shape["shade_offset"].flatMap(pair) {
            shape["shade_offset"] = [offset.x * k, offset.y * k]
        }
        if var brush = shape["brush"] as? [String: Any] {
            if let size = number(brush["size"]) { brush["size"] = size * k }
            shape["brush"] = brush
        }
        if var gradient = shape["fill_gradient"] as? [String: Any] {
            if let moved = point(gradient["from"]) { gradient["from"] = moved }
            if let moved = point(gradient["to"]) { gradient["to"] = moved }
            if let moved = point(gradient["center"]) { gradient["center"] = moved }
            if let radius = number(gradient["radius"]) { gradient["radius"] = radius * k }
            shape["fill_gradient"] = gradient
        }
        return shape
    }

    static func number(_ value: Any?) -> Double? {
        if let n = value as? NSNumber, !(value is Bool) { return n.doubleValue }
        if let d = value as? Double { return d }
        if let i = value as? Int { return Double(i) }
        return nil
    }

    static func pair(_ value: Any) -> (x: Double, y: Double)? {
        guard let list = value as? [Any], list.count >= 2,
              let x = number(list[0]), let y = number(list[1]) else { return nil }
        return (x, y)
    }
}
