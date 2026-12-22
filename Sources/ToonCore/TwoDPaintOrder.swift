import Foundation

/// One step of painting a cel: fills first, then bucket fills, smudge
/// patches and finally lines.
public struct TwoDPaintGroup: Equatable, Sendable {
    public var fills: [TwoDFill] = []
    public var maskFills: [TwoDMaskFill] = []
    public var patches: [TwoDRasterPatch] = []
    public var strokes: [TwoDStroke] = []
}

extension TwoDCel {
    /// The cel's paint in drawing order. Every renderer walks these steps,
    /// so a shape covers the outlines of the shapes behind it. Cels from
    /// older files have a single step: all fills, then all lines.
    public var paintGroups: [TwoDPaintGroup] {
        guard topPaintGroup != nil else {
            return [TwoDPaintGroup(
                fills: fills, maskFills: maskFills, patches: patches, strokes: strokes)]
        }
        var steps: [Int: TwoDPaintGroup] = [:]
        for fill in fills {
            steps[fill.paintGroup ?? 0, default: TwoDPaintGroup()].fills.append(fill)
        }
        for fill in maskFills {
            steps[fill.paintGroup ?? 0, default: TwoDPaintGroup()].maskFills.append(fill)
        }
        for patch in patches {
            steps[patch.paintGroup ?? 0, default: TwoDPaintGroup()].patches.append(patch)
        }
        for stroke in strokes {
            steps[stroke.paintGroup ?? 0, default: TwoDPaintGroup()].strokes.append(stroke)
        }
        return steps.sorted { $0.key < $1.key }.map(\.value)
    }

    /// The step painted last, or nil while the cel only has the first one.
    public var topPaintGroup: Int? {
        let top = (fills.lazy.compactMap(\.paintGroup).max() ?? 0,
                   maskFills.lazy.compactMap(\.paintGroup).max() ?? 0,
                   patches.lazy.compactMap(\.paintGroup).max() ?? 0,
                   strokes.lazy.compactMap(\.paintGroup).max() ?? 0)
        let highest = max(top.0, top.1, top.2, top.3)
        return highest > 0 ? highest : nil
    }

    /// The step of the paint visible at a point (nil = the first step).
    public func paintGroup(at point: TwoDPoint) -> Int? {
        var group = 0
        for fill in fills where (fill.paintGroup ?? 0) > group
            && TwoDGeometry.pointInPolygon(point, fill.points)
            && (fill.clipPoints.map { TwoDGeometry.pointInPolygon(point, $0) } ?? true) {
            group = fill.paintGroup ?? 0
        }
        for fill in maskFills where (fill.paintGroup ?? 0) > group
            && fill.contains(point) {
            group = fill.paintGroup ?? 0
        }
        for patch in patches where (patch.paintGroup ?? 0) > group {
            let x = Int(((point.x - patch.x) / patch.scale).rounded(.down))
            let y = Int(((point.y - patch.y) / patch.scale).rounded(.down))
            guard (0..<patch.width).contains(x), (0..<patch.height).contains(y),
                  patch.pixels[patch.pixels.startIndex + (y * patch.width + x) * 4 + 3] > 127
            else { continue }
            group = patch.paintGroup ?? 0
        }
        return group > 0 ? group : nil
    }

    /// Adds shapes in order, each one on top of what is already there.
    public mutating func appendArtwork(
        fills newFills: [TwoDFill], strokes newStrokes: [TwoDStroke],
        underLines: Bool = false
    ) {
        var group = topPaintGroup ?? 0
        if !newFills.isEmpty, !underLines {
            let covered = strokes.contains { ($0.paintGroup ?? 0) == group }
                || maskFills.contains { ($0.paintGroup ?? 0) == group }
                || patches.contains { ($0.paintGroup ?? 0) == group }
            if covered { group += 1 }
        }
        let step = group > 0 ? group : nil
        fills += newFills.map { var fill = $0; fill.paintGroup = step; return fill }
        strokes += newStrokes.map { var stroke = $0; stroke.paintGroup = step; return stroke }
    }
}

extension TwoDMaskFill {
    public func contains(_ point: TwoDPoint) -> Bool {
        let row = Int(((point.y - y) / scale).rounded(.down))
        let column = Int(((point.x - x) / scale).rounded(.down))
        return stride(from: 0, to: runs.count - 2, by: 3).contains {
            runs[$0] == row && column >= runs[$0 + 1]
                && column < runs[$0 + 1] + runs[$0 + 2]
        }
    }
}
