import Foundation

// MARK: Calligraphic (pressure-tapered) plain strokes
//
// Plain ink strokes with no brush settings normally draw at one constant
// width. When an AI or artist supplies per-point `pressures`, the width
// tapers with pressure: the stroke becomes a filled ribbon polygon with
// round caps. Brush strokes keep their own dab stamping.

extension TwoDStroke {
    /// True when this is a plain stroke with per-point pressures that
    /// actually change the width somewhere along the path.
    public var hasPressureWidth: Bool {
        brush == nil && points.count >= 2 && pressures.count == points.count
            && pressures.contains { $0 < 0.995 }
    }

    /// Width multiplier for one point's pressure: 0.12 at 0, 1.0 at 1.
    public static func widthFactor(pressure: Float) -> Float {
        let clamped = min(max(pressure, 0), 1)
        return 0.12 + 0.88 * clamped
    }

    /// Closed ribbon polygon for a pressure-tapered stroke, including
    /// round caps. Returns nil when the stroke is not variable-width.
    public func variableWidthPolygon(capSegments: Int = 8) -> [TwoDPoint]? {
        guard hasPressureWidth, points.count >= 2 else { return nil }
        let segments = max(capSegments, 2)
        let count = points.count
        var tangents: [TwoDPoint] = []
        tangents.reserveCapacity(count)
        for index in 0..<count {
            let previous = points[max(index - 1, 0)]
            let next = points[min(index + 1, count - 1)]
            var dx = next.x - previous.x
            var dy = next.y - previous.y
            var length = hypot(dx, dy)
            if length < 1e-6, index > 0 {
                dx = points[index].x - points[index - 1].x
                dy = points[index].y - points[index - 1].y
                length = hypot(dx, dy)
            }
            if length > 1e-6 {
                dx /= length
                dy /= length
            } else {
                dx = 1
                dy = 0
            }
            tangents.append(TwoDPoint(dx, dy))
        }

        var left: [TwoDPoint] = []
        var right: [TwoDPoint] = []
        left.reserveCapacity(count)
        right.reserveCapacity(count)
        for index in 0..<count {
            let tangent = tangents[index]
            let nx = -tangent.y
            let ny = tangent.x
            let half = width * 0.5 * Self.widthFactor(pressure: pressures[index])
            let point = points[index]
            left.append(TwoDPoint(point.x + nx * half, point.y + ny * half))
            right.append(TwoDPoint(point.x - nx * half, point.y - ny * half))
        }

        let closedLoop = points.first == points.last
        var polygon: [TwoDPoint] = left
        if !closedLoop {
            let point = points[count - 1]
            let tangent = tangents[count - 1]
            let nx = -tangent.y
            let ny = tangent.x
            let half = width * 0.5 * Self.widthFactor(pressure: pressures[count - 1])
            for step in 1..<segments {
                let angle = Float.pi * Float(step) / Float(segments)
                let vx = nx * cos(angle) + tangent.x * sin(angle)
                let vy = ny * cos(angle) + tangent.y * sin(angle)
                polygon.append(TwoDPoint(point.x + vx * half, point.y + vy * half))
            }
        }
        polygon.append(contentsOf: right.reversed())
        if !closedLoop {
            let point = points[0]
            let tangent = tangents[0]
            let nx = -tangent.y
            let ny = tangent.x
            let half = width * 0.5 * Self.widthFactor(pressure: pressures[0])
            for step in 1..<segments {
                let angle = Float.pi * (1 - Float(step) / Float(segments))
                let vx = nx * cos(angle) - tangent.x * sin(angle)
                let vy = ny * cos(angle) - tangent.y * sin(angle)
                polygon.append(TwoDPoint(point.x + vx * half, point.y + vy * half))
            }
        }
        return polygon.count >= 3 ? polygon : nil
    }
}
