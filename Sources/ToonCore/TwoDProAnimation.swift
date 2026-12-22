import Foundation

// MARK: - Pro animation batch (core model + math)
//
// Stroke sculpting, gap-closing flood fill, smudge, easing curves,
// motion paths and procedural FX layers. Everything here is
// platform-independent and unit-tested on Linux; the canvas and the
// movie exporter render the same primitives/masks so what Dylan sees
// is what exports.

// MARK: Easing

extension KeyInterpolation {
    /// Eased amount for normalized time `t` (0...1) between two keys.
    public func amount(at t: Float) -> Float {
        let t = min(max(t, 0), 1)
        switch self {
        case .constant: return 0
        case .linear: return t
        case .easeIn: return t * t
        case .easeOut: return 1 - (1 - t) * (1 - t)
        case .ease, .easeInOut: return t * t * (3 - 2 * t)
        }
    }

    /// Accepts "ease-in", "ease_out", "hold", "smooth", ...
    public static func named(_ raw: String) -> KeyInterpolation? {
        switch raw.trimmingCharacters(in: .whitespaces).lowercased()
            .replacingOccurrences(of: "-", with: "_")
            .replacingOccurrences(of: " ", with: "_") {
        case "constant", "hold", "step": .constant
        case "linear": .linear
        case "ease", "smooth", "ease_in_out", "easeinout": .easeInOut
        case "ease_in", "easein", "in": .easeIn
        case "ease_out", "easeout", "out": .easeOut
        default: nil
        }
    }
}

// MARK: Mask fills + raster patches (bucket / smudge results)

/// A flood-filled region stored as run-length rows, so the bucket can
/// fill inside ink outlines without baking a whole-stage image.
/// Coordinates are cel-local stage pixels; `scale` is stage pixels per
/// mask pixel (2 = half resolution). `runs` is a flat list of
/// (row, startX, length) triples in mask pixels, relative to (x, y).
public struct TwoDMaskFill: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var x: Float
    public var y: Float
    public var scale: Float
    public var color: Vec4
    public var shadeColor: Vec4?
    public var shadeOffset: TwoDPoint
    public var runs: [Int]
    /// Paint step inside the cel (see `TwoDCel.paintGroups`). Nil = the
    /// first step, which is how every older file was drawn.
    public var paintGroup: Int?

    public init(
        id: UUID = UUID(), x: Float, y: Float, scale: Float = 1,
        color: Vec4, shadeColor: Vec4? = nil,
        shadeOffset: TwoDPoint = TwoDPoint(14, 18), runs: [Int]
    ) {
        self.id = id
        self.x = x
        self.y = y
        self.scale = scale
        self.color = color
        self.shadeColor = shadeColor
        self.shadeOffset = shadeOffset
        self.runs = runs
    }

    public var isValid: Bool {
        x.isFinite && y.isFinite && scale.isFinite && scale > 0 && scale <= 64
            && runs.count % 3 == 0 && !runs.isEmpty && runs.count <= 3_000_000
            && TwoDFill.isValidColor(color)
            && (shadeColor.map(TwoDFill.isValidColor) ?? true)
    }

    /// Mask pixel count covered by the runs.
    public var pixelCount: Int {
        stride(from: 2, to: runs.count, by: 3).reduce(0) { $0 + max(runs[$1], 0) }
    }

    /// Builds a mask fill from a boolean mask (row-major, w×h).
    public static func fromMask(
        _ mask: [Bool], width: Int, height: Int,
        originX: Float, originY: Float, scale: Float,
        color: Vec4, shadeColor: Vec4? = nil
    ) -> TwoDMaskFill? {
        guard width > 0, height > 0, mask.count == width * height else { return nil }
        var runs: [Int] = []
        var minRow = height, maxRow = -1, minX = width
        for row in 0..<height {
            var column = 0
            while column < width {
                if mask[row * width + column] {
                    let start = column
                    while column < width, mask[row * width + column] { column += 1 }
                    runs.append(contentsOf: [row, start, column - start])
                    minRow = min(minRow, row)
                    maxRow = max(maxRow, row)
                    minX = min(minX, start)
                } else {
                    column += 1
                }
            }
        }
        guard maxRow >= 0 else { return nil }
        // Rebase runs to the bounding box so stored coords stay small.
        var rebased: [Int] = []
        rebased.reserveCapacity(runs.count)
        for index in stride(from: 0, to: runs.count, by: 3) {
            rebased.append(contentsOf: [runs[index] - minRow, runs[index + 1] - minX, runs[index + 2]])
        }
        return TwoDMaskFill(
            x: originX + Float(minX) * scale,
            y: originY + Float(minRow) * scale,
            scale: scale, color: color, shadeColor: shadeColor, runs: rebased)
    }

    /// Stage-space rects (x, y, width, height) for renderers. Adjacent
    /// rows with identical spans merge into taller rects.
    public func rects(offset: TwoDPoint = .zero) -> [(x: Float, y: Float, width: Float, height: Float)] {
        var result: [(Float, Float, Float, Float)] = []
        // Rects that ended on the row above, by span. Only those can grow:
        // the bottom of a circle has the same spans as its top.
        var above: [SIMD2<Int>: Int] = [:]
        var current: [SIMD2<Int>: Int] = [:]
        var currentRow = Int.min
        for index in stride(from: 0, to: runs.count, by: 3) {
            let row = runs[index], start = runs[index + 1], length = runs[index + 2]
            guard length > 0 else { continue }
            if row != currentRow {
                above = currentRow != .min && row == currentRow + 1 ? current : [:]
                current = [:]
                currentRow = row
            }
            let span = SIMD2(start, length)
            if let existing = above[span] {
                result[existing].3 += scale
                current[span] = existing
            } else {
                current[span] = result.count
                result.append((
                    x + Float(start) * scale + offset.x,
                    y + Float(row) * scale + offset.y,
                    Float(length) * scale, scale))
            }
        }
        return result
    }
}

/// A baked RGBA patch on a cel — the smudge tool's result. Stored
/// inline (base64 via Codable Data) so it travels with the .toon2d;
/// cropped to the smudged area, half resolution by default.
public struct TwoDRasterPatch: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var x: Float
    public var y: Float
    public var scale: Float
    public var width: Int
    public var height: Int
    public var pixels: Data
    /// Paint step inside the cel (see `TwoDCel.paintGroups`). Nil = the
    /// first step, which is how every older file was drawn.
    public var paintGroup: Int?

    public init(
        id: UUID = UUID(), x: Float, y: Float, scale: Float = 2,
        width: Int, height: Int, pixels: Data
    ) {
        self.id = id
        self.x = x
        self.y = y
        self.scale = scale
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    public var isValid: Bool {
        x.isFinite && y.isFinite && scale.isFinite && scale > 0 && scale <= 64
            && width > 0 && height > 0 && width <= 8192 && height <= 8192
            && pixels.count == width * height * 4
    }

    public var buffer: TwoDRGBABuffer {
        TwoDRGBABuffer(width: width, height: height, pixels: [UInt8](pixels))
    }
}

// MARK: Sculpt

public enum TwoDSculptMode: String, Codable, Sendable, CaseIterable {
    case push
    case smooth
    case pinch

    public var displayName: String {
        switch self {
        case .push: "Sculpt Push (S)"
        case .smooth: "Sculpt Smooth (Shift+S)"
        case .pinch: "Sculpt Pinch (Option+S)"
        }
    }

    public static func named(_ raw: String) -> TwoDSculptMode? {
        switch raw.lowercased() {
        case "push", "grab", "move": .push
        case "smooth": .smooth
        case "pinch", "taper": .pinch
        default: nil
        }
    }
}

public enum TwoDSculpt {
    /// Smooth falloff: 1 at the brush center, 0 at the radius edge.
    public static func falloff(distance: Float, radius: Float) -> Float {
        guard radius > 0, distance < radius else { return 0 }
        let t = 1 - distance / radius
        return t * t * (3 - 2 * t)
    }

    /// Applies one sculpt dab to stroke points in place. Push moves
    /// points by `delta` weighted by falloff; pinch pulls them toward
    /// `center`; smooth averages each point with its neighbours.
    /// Returns how many points moved.
    @discardableResult
    public static func apply(
        to strokes: inout [TwoDStroke],
        center: TwoDPoint, delta: TwoDPoint,
        radius: Float, strength: Float = 1,
        mode: TwoDSculptMode = .push
    ) -> Int {
        guard radius > 0, strength > 0 else { return 0 }
        let strength = min(strength, 1)
        var moved = 0
        for strokeIndex in strokes.indices where !strokes[strokeIndex].isEraser {
            let original = strokes[strokeIndex].points
            for pointIndex in original.indices {
                let point = original[pointIndex]
                let distance = hypot(point.x - center.x, point.y - center.y)
                let weight = falloff(distance: distance, radius: radius) * strength
                guard weight > 0.001 else { continue }
                var next = point
                switch mode {
                case .push:
                    next = TwoDPoint(point.x + delta.x * weight,
                                     point.y + delta.y * weight)
                case .pinch:
                    next = TwoDPoint(point.x + (center.x - point.x) * weight * 0.5,
                                     point.y + (center.y - point.y) * weight * 0.5)
                case .smooth:
                    let prev = original[max(pointIndex - 1, 0)]
                    let following = original[min(pointIndex + 1, original.count - 1)]
                    let average = TwoDPoint(
                        (prev.x + point.x * 2 + following.x) / 4,
                        (prev.y + point.y * 2 + following.y) / 4)
                    next = TwoDPoint(point.x + (average.x - point.x) * weight,
                                     point.y + (average.y - point.y) * weight)
                }
                if next != point {
                    strokes[strokeIndex].points[pointIndex] = next
                    moved += 1
                }
            }
        }
        return moved
    }
}

// MARK: Gap-closing flood fill

public enum TwoDFloodFill {
    /// Connected region around the seed matching the seed color within
    /// `tolerance` (per channel), with ink-gap closing: barrier pixels
    /// are dilated by `gapClose` px before flooding so small gaps in
    /// the outline don't leak, then the region expands back under the
    /// lines by the same amount. Returns nil for a bad seed/buffer.
    public static func region(
        in buffer: TwoDRGBABuffer, seedX: Int, seedY: Int,
        tolerance: Int = 32, gapClose: Int = 3,
        threads: Int = TwoDPerformanceSettings.standard.resolvedThreads()
    ) -> [Bool]? {
        guard buffer.isValid,
              let seed = buffer.pixel(x: seedX, y: seedY) else { return nil }
        let width = buffer.width, height = buffer.height
        let tol = max(tolerance, 0)
        // Tile-parallel matching at full stage resolution (0.14.0),
        // writing rows directly into the mask (no row copies).
        let matchingBuffer = UnsafeMutableBufferPointer<Bool>.allocate(
            capacity: width * height)
        defer { matchingBuffer.deallocate() }
        let pixels = buffer.pixels
        _ = TwoDParallel.map(count: height, threads: threads) { y -> Bool in
            for x in 0..<width {
                let i = (y * width + x) * 4
                matchingBuffer.initializeElement(
                    at: y * width + x,
                    to: abs(Int(pixels[i]) - Int(seed.0)) <= tol
                        && abs(Int(pixels[i + 1]) - Int(seed.1)) <= tol
                        && abs(Int(pixels[i + 2]) - Int(seed.2)) <= tol
                        && abs(Int(pixels[i + 3]) - Int(seed.3)) <= tol)
            }
            return true
        }
        let matching = Array(UnsafeBufferPointer(matchingBuffer))
        let gap = min(max(gapClose, 0), 32)
        // Dilate the barrier (non-matching) to seal gaps, but never
        // seal over the seed itself.
        var blocked = matching.map { !$0 }
        if gap > 0 {
            blocked = dilate(blocked, width: width, height: height, radius: gap)
            blocked[seedY * width + seedX] = false
        }
        var region = flood(blocked: blocked, width: width, height: height,
                           seedX: seedX, seedY: seedY)
        if gap > 0 {
            // Expand back under the ink so no unfilled halo remains.
            region = dilate(region, width: width, height: height, radius: gap)
            // ...but don't spill far outside the original matching area:
            // keep expansion within gap px of matching pixels.
            let nearMatching = dilate(matching, width: width, height: height, radius: gap)
            for index in region.indices where region[index] && !nearMatching[index] {
                region[index] = false
            }
        }
        fillPockets(in: &region, matching: matching, width: width, height: height,
                    limit: max(gap * gap * 16, 16))
        growUnderEdges(&region, matching: matching, buffer: buffer, seed: seed)
        return region
    }

    /// Gap closing skips sharp corners. Adds the small leftover pieces
    /// that touch the region and are closed in by the outline.
    private static func fillPockets(
        in region: inout [Bool], matching: [Bool],
        width: Int, height: Int, limit: Int
    ) {
        var visited = region
        for start in matching.indices where matching[start] && !visited[start] {
            var piece = [start]
            visited[start] = true
            var next = 0
            var touchesRegion = false
            while next < piece.count {
                let index = piece[next]
                next += 1
                let x = index % width, y = index / width
                for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)]
                where (0..<width).contains(nx) && (0..<height).contains(ny) {
                    let neighbor = ny * width + nx
                    if region[neighbor] {
                        touchesRegion = true
                    } else if matching[neighbor], !visited[neighbor] {
                        visited[neighbor] = true
                        piece.append(neighbor)
                    }
                }
            }
            if touchesRegion, piece.count <= limit {
                for index in piece { region[index] = true }
            }
        }
    }

    /// Outline edges are soft, so their half-covered pixels do not match
    /// the clicked color and would show as a light line. Extends the
    /// region under them, only while the outline keeps getting stronger,
    /// so paint never comes out on the far side of a thin line.
    private static func growUnderEdges(
        _ region: inout [Bool], matching: [Bool], buffer: TwoDRGBABuffer,
        seed: (UInt8, UInt8, UInt8, UInt8)
    ) {
        let width = buffer.width, height = buffer.height
        let pixels = buffer.pixels
        func difference(_ index: Int) -> Int {
            let i = index * 4
            return abs(Int(pixels[i]) - Int(seed.0)) + abs(Int(pixels[i + 1]) - Int(seed.1))
                + abs(Int(pixels[i + 2]) - Int(seed.2)) + abs(Int(pixels[i + 3]) - Int(seed.3))
        }
        var edge = region.indices.filter { region[$0] }
        for _ in 0..<3 {
            var added: [Int] = []
            for index in edge {
                let x = index % width, y = index / width
                for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)]
                where (0..<width).contains(nx) && (0..<height).contains(ny) {
                    let neighbor = ny * width + nx
                    if !region[neighbor], !matching[neighbor],
                       difference(neighbor) > difference(index) {
                        region[neighbor] = true
                        added.append(neighbor)
                    }
                }
            }
            if added.isEmpty { break }
            edge = added
        }
    }

    static func flood(
        blocked: [Bool], width: Int, height: Int, seedX: Int, seedY: Int
    ) -> [Bool] {
        var region = [Bool](repeating: false, count: width * height)
        guard (0..<width).contains(seedX), (0..<height).contains(seedY),
              !blocked[seedY * width + seedX] else { return region }
        var stack = [(seedX, seedY)]
        region[seedY * width + seedX] = true
        while let (x, y) = stack.popLast() {
            for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)] {
                guard (0..<width).contains(nx), (0..<height).contains(ny) else { continue }
                let index = ny * width + nx
                if !region[index], !blocked[index] {
                    region[index] = true
                    stack.append((nx, ny))
                }
            }
        }
        return region
    }

    /// Chebyshev dilation by `radius` (square kernel), two
    /// tile-parallel passes (rows, then columns).
    static func dilate(
        _ mask: [Bool], width: Int, height: Int, radius: Int,
        threads: Int = TwoDPerformanceSettings.standard.resolvedThreads()
    ) -> [Bool] {
        guard radius > 0 else { return mask }
        let horizontalBuffer = UnsafeMutableBufferPointer<Bool>.allocate(
            capacity: width * height)
        defer { horizontalBuffer.deallocate() }
        _ = TwoDParallel.map(count: height, threads: threads) { y -> Bool in
            var count = 0
            for x in 0..<width {
                if x == 0 {
                    for k in 0...min(radius, width - 1) where mask[y * width + k] { count += 1 }
                } else {
                    if x + radius < width, mask[y * width + x + radius] { count += 1 }
                    if x - radius - 1 >= 0, mask[y * width + x - radius - 1] { count -= 1 }
                }
                horizontalBuffer.initializeElement(
                    at: y * width + x, to: count > 0)
            }
            return true
        }
        let horizontal = Array(UnsafeBufferPointer(horizontalBuffer))
        // Vertical pass writes columns directly into the result
        // (each column owned by one worker; no transpose copy).
        let resultBuffer = UnsafeMutableBufferPointer<Bool>.allocate(
            capacity: width * height)
        defer { resultBuffer.deallocate() }
        _ = TwoDParallel.map(count: width, threads: threads) { x -> Bool in
            var count = 0
            for y in 0..<height {
                if y == 0 {
                    for k in 0...min(radius, height - 1) where horizontal[k * width + x] { count += 1 }
                } else {
                    if y + radius < height, horizontal[(y + radius) * width + x] { count += 1 }
                    if y - radius - 1 >= 0, horizontal[(y - radius - 1) * width + x] { count -= 1 }
                }
                resultBuffer.initializeElement(at: y * width + x, to: count > 0)
            }
            return true
        }
        return Array(UnsafeBufferPointer(resultBuffer))
    }
}

// MARK: Smudge

public enum TwoDSmudge {
    /// Smears paint along `path` (buffer pixels): the brush picks up
    /// the color under it and deposits it as it moves, like dragging a
    /// finger through wet paint. `radius` in buffer pixels, `strength`
    /// 0...1 from the density slider. Returns pixels touched.
    @discardableResult
    public static func apply(
        to buffer: inout TwoDRGBABuffer,
        path: [TwoDPoint], radius: Float, strength: Float
    ) -> Int {
        guard buffer.isValid, path.count >= 1, radius > 0, strength > 0 else { return 0 }
        let strength = min(strength, 1)
        // Resample the path so dabs overlap.
        var samples: [TwoDPoint] = []
        if path.count == 1 {
            samples = path
        } else {
            let step = max(radius * 0.35, 1)
            for index in 1..<path.count {
                let a = path[index - 1], b = path[index]
                let length = hypot(b.x - a.x, b.y - a.y)
                let steps = max(Int(length / step), 1)
                for s in 0..<steps {
                    let t = Float(s) / Float(steps)
                    samples.append(TwoDPoint(a.x + (b.x - a.x) * t,
                                             a.y + (b.y - a.y) * t))
                }
            }
            if let last = path.last { samples.append(last) }
        }
        var touched = Set<Int>()
        // Carried paint starts as whatever is under the first dab.
        var carry: (Float, Float, Float, Float)?
        let r = Int(radius.rounded())
        for sample in samples {
            let cx = Int(sample.x.rounded()), cy = Int(sample.y.rounded())
            // Pick up: average the disc, blend into the carry.
            var sum = (Float(0), Float(0), Float(0), Float(0))
            var count: Float = 0
            for y in (cy - r)...(cy + r) {
                for x in (cx - r)...(cx + r) {
                    guard hypot(Float(x - cx), Float(y - cy)) <= radius,
                          let p = buffer.pixel(x: x, y: y) else { continue }
                    sum.0 += Float(p.0); sum.1 += Float(p.1)
                    sum.2 += Float(p.2); sum.3 += Float(p.3)
                    count += 1
                }
            }
            guard count > 0 else { continue }
            let picked = (sum.0 / count, sum.1 / count, sum.2 / count, sum.3 / count)
            if let existing = carry {
                let mix = 0.35 * strength
                carry = (existing.0 + (picked.0 - existing.0) * mix,
                         existing.1 + (picked.1 - existing.1) * mix,
                         existing.2 + (picked.2 - existing.2) * mix,
                         existing.3 + (picked.3 - existing.3) * mix)
            } else {
                carry = picked
            }
            guard let paint = carry else { continue }
            // Deposit: pull disc pixels toward the carried paint.
            for y in (cy - r)...(cy + r) {
                for x in (cx - r)...(cx + r) {
                    let distance = hypot(Float(x - cx), Float(y - cy))
                    guard distance <= radius,
                          (0..<buffer.width).contains(x),
                          (0..<buffer.height).contains(y) else { continue }
                    let weight = TwoDSculpt.falloff(distance: distance, radius: radius)
                        * strength * 0.85
                    guard weight > 0.01 else { continue }
                    let i = (y * buffer.width + x) * 4
                    buffer.pixels[i] = UInt8(min(max(
                        Float(buffer.pixels[i]) + (paint.0 - Float(buffer.pixels[i])) * weight, 0), 255))
                    buffer.pixels[i + 1] = UInt8(min(max(
                        Float(buffer.pixels[i + 1]) + (paint.1 - Float(buffer.pixels[i + 1])) * weight, 0), 255))
                    buffer.pixels[i + 2] = UInt8(min(max(
                        Float(buffer.pixels[i + 2]) + (paint.2 - Float(buffer.pixels[i + 2])) * weight, 0), 255))
                    buffer.pixels[i + 3] = UInt8(min(max(
                        Float(buffer.pixels[i + 3]) + (paint.3 - Float(buffer.pixels[i + 3])) * weight, 0), 255))
                    touched.insert(y * buffer.width + x)
                }
            }
        }
        return touched.count
    }
}

// MARK: FX layers

public enum TwoDFXKind: String, Codable, Sendable, CaseIterable {
    case rain
    case steam
    case flicker
    case glow
    case shadowWipe = "shadow_wipe"

    public var displayName: String {
        switch self {
        case .rain: "Rain"
        case .steam: "Steam / Fog"
        case .flicker: "Flicker"
        case .glow: "Glow"
        case .shadowWipe: "Shadow Wipe"
        }
    }

    public static func named(_ raw: String) -> TwoDFXKind? {
        switch raw.lowercased().replacingOccurrences(of: "-", with: "_")
            .replacingOccurrences(of: " ", with: "_") {
        case "rain": .rain
        case "steam", "fog", "smoke": .steam
        case "flicker": .flicker
        case "glow", "halation": .glow
        case "shadow_wipe", "shadow", "wipe": .shadowWipe
        default: nil
        }
    }

    public var defaultColor: Vec4 {
        switch self {
        case .rain: Vec4(0.62, 0.78, 0.85, 1)
        case .steam: Vec4(0.85, 0.88, 0.88, 1)
        case .flicker: Vec4(1, 0.95, 0.85, 1)
        case .glow: Vec4(0.85, 0.62, 0.28, 1)
        case .shadowWipe: Vec4(0.02, 0.03, 0.04, 1)
        }
    }
}

public struct TwoDFXAmountKeyframe: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var frame: Int
    public var amount: Float
    public var interpolation: KeyInterpolation

    public init(
        id: UUID = UUID(), frame: Int, amount: Float,
        interpolation: KeyInterpolation = .easeInOut
    ) {
        self.id = id
        self.frame = frame
        self.amount = amount
        self.interpolation = interpolation
    }
}

/// Procedural effect settings stored on an FX layer. Deterministic:
/// the same frame always renders the same rain/steam/flicker, in the
/// canvas and in the export.
public struct TwoDFXSettings: Codable, Equatable, Sendable {
    public var kind: TwoDFXKind
    /// Density/strength 0...1 (keyframable via amountKeyframes).
    public var amount: Float
    /// Animation speed multiplier.
    public var speed: Float
    public var color: Vec4
    public var seed: UInt32
    public var amountKeyframes: [TwoDFXAmountKeyframe]
    /// Shadow Wipe sweep length in frames when it cycles on its own
    /// (0.14.0: was a fixed 192). Ignored when position keys exist.
    public var cycleFrames: Int
    /// Shadow Wipe edge position keys (0 = shadow covers the stage
    /// from the left, 1 = swept fully past). When present they drive
    /// the sweep directly — no cycle.
    public var positionKeyframes: [TwoDFXAmountKeyframe]

    public init(
        kind: TwoDFXKind, amount: Float = 0.6, speed: Float = 1,
        color: Vec4? = nil, seed: UInt32 = 7,
        amountKeyframes: [TwoDFXAmountKeyframe] = [],
        cycleFrames: Int = 192,
        positionKeyframes: [TwoDFXAmountKeyframe] = []
    ) {
        self.kind = kind
        self.amount = amount
        self.speed = speed
        self.color = color ?? kind.defaultColor
        self.seed = seed
        self.amountKeyframes = amountKeyframes
        self.cycleFrames = cycleFrames
        self.positionKeyframes = positionKeyframes
    }

    private enum CodingKeys: String, CodingKey {
        case kind, amount, speed, color, seed, amountKeyframes
        case cycleFrames, positionKeyframes
    }

    // Custom decoding so pre-0.14.0 files (no cycle/position keys) load.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        kind = try container.decode(TwoDFXKind.self, forKey: .kind)
        amount = try container.decode(Float.self, forKey: .amount)
        speed = try container.decode(Float.self, forKey: .speed)
        color = try container.decode(Vec4.self, forKey: .color)
        seed = try container.decode(UInt32.self, forKey: .seed)
        amountKeyframes = try container.decodeIfPresent(
            [TwoDFXAmountKeyframe].self, forKey: .amountKeyframes) ?? []
        cycleFrames = try container.decodeIfPresent(Int.self, forKey: .cycleFrames) ?? 192
        positionKeyframes = try container.decodeIfPresent(
            [TwoDFXAmountKeyframe].self, forKey: .positionKeyframes) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(kind, forKey: .kind)
        try container.encode(amount, forKey: .amount)
        try container.encode(speed, forKey: .speed)
        try container.encode(color, forKey: .color)
        try container.encode(seed, forKey: .seed)
        try container.encode(amountKeyframes, forKey: .amountKeyframes)
        try container.encode(cycleFrames, forKey: .cycleFrames)
        if !positionKeyframes.isEmpty {
            try container.encode(positionKeyframes, forKey: .positionKeyframes)
        }
    }

    public var isValid: Bool {
        amount.isFinite && (0...1).contains(amount)
            && speed.isFinite && speed > 0 && speed <= 20
            && TwoDFill.isValidColor(color)
            && (1...100_000).contains(cycleFrames)
            && amountKeyframes.allSatisfy {
                $0.amount.isFinite && (0...1).contains($0.amount)
            }
            && Set(amountKeyframes.map(\.frame)).count == amountKeyframes.count
            && positionKeyframes.allSatisfy {
                $0.amount.isFinite && (0...1).contains($0.amount)
            }
            && Set(positionKeyframes.map(\.frame)).count == positionKeyframes.count
    }

    public func amount(atFrame frame: Int) -> Float {
        Self.value(keys: amountKeyframes, fallback: amount, atFrame: frame)
    }

    /// Keyframed Shadow Wipe position, or nil when it should cycle.
    public func position(atFrame frame: Int) -> Float? {
        guard !positionKeyframes.isEmpty else { return nil }
        return Self.value(keys: positionKeyframes, fallback: 0, atFrame: frame)
    }

    private static func value(
        keys unsorted: [TwoDFXAmountKeyframe], fallback: Float, atFrame frame: Int
    ) -> Float {
        let keys = unsorted.sorted { $0.frame < $1.frame }
        guard let first = keys.first, let last = keys.last else { return fallback }
        if frame <= first.frame { return first.amount }
        if frame >= last.frame { return last.amount }
        for index in 0..<(keys.count - 1) {
            let start = keys[index], end = keys[index + 1]
            guard frame >= start.frame, frame <= end.frame else { continue }
            if frame == end.frame || end.frame == start.frame { return end.amount }
            let t = Float(frame - start.frame) / Float(end.frame - start.frame)
            return start.amount
                + (end.amount - start.amount) * start.interpolation.amount(at: t)
        }
        return last.amount
    }
}

/// One drawable FX shape in stage coordinates. Renderers draw these in
/// order; `blend` hints screen-blend for glow/flicker.
public struct TwoDFXPrimitive: Equatable, Sendable {
    public enum Shape: Equatable, Sendable {
        case line(from: TwoDPoint, to: TwoDPoint, width: Float)
        case ellipse(center: TwoDPoint, radiusX: Float, radiusY: Float)
        case rect(x: Float, y: Float, width: Float, height: Float)
        case polygon([TwoDPoint])
    }

    public var shape: Shape
    public var color: Vec4
    public var alpha: Float
    public var screenBlend: Bool

    public init(shape: Shape, color: Vec4, alpha: Float, screenBlend: Bool = false) {
        self.shape = shape
        self.color = color
        self.alpha = alpha
        self.screenBlend = screenBlend
    }
}

public enum TwoDFXGenerator {
    public static let maximumPrimitives = 900

    public static func primitives(
        settings: TwoDFXSettings, frame: Int,
        stageWidth: Int, stageHeight: Int
    ) -> [TwoDFXPrimitive] {
        let amount = settings.amount(atFrame: frame)
        guard amount > 0.001, stageWidth > 0, stageHeight > 0 else { return [] }
        let w = Float(stageWidth), h = Float(stageHeight)
        let time = Float(frame) * settings.speed
        func hash(_ index: Int, _ salt: Int) -> Float {
            TwoDBrushEngine.hash01(seed: settings.seed, index: index, salt: salt)
        }
        switch settings.kind {
        case .rain:
            let count = min(Int(420 * amount), maximumPrimitives)
            return (0..<count).map { index in
                let speed = 26 + hash(index, 3) * 30
                let x = hash(index, 1) * (w + 200) - 100
                    + time * 4 * settings.speed
                let wrappedX = x.truncatingRemainder(dividingBy: w + 200)
                let startX = (wrappedX < 0 ? wrappedX + w + 200 : wrappedX) - 100
                let y = (hash(index, 2) * (h + 160) + time * speed)
                    .truncatingRemainder(dividingBy: h + 160) - 80
                let length = 26 + hash(index, 4) * 44
                return TwoDFXPrimitive(
                    shape: .line(
                        from: TwoDPoint(startX, y),
                        to: TwoDPoint(startX - length * 0.18, y + length),
                        width: 1.6 + hash(index, 5) * 1.8),
                    color: settings.color,
                    alpha: (0.16 + hash(index, 6) * 0.4) * amount)
            }
        case .steam:
            let count = min(Int(90 * amount) + 6, maximumPrimitives)
            return (0..<count).map { index in
                let cycle: Float = 240
                let phase = (hash(index, 1) * cycle + time * (0.7 + hash(index, 2)))
                    .truncatingRemainder(dividingBy: cycle) / cycle
                let x = hash(index, 3) * w
                    + sin(phase * 6.28 + hash(index, 4) * 6.28) * 46
                let y = h - phase * h * 0.92
                let radius = (36 + hash(index, 5) * 90) * (0.5 + phase)
                let fade = sin(phase * .pi)
                return TwoDFXPrimitive(
                    shape: .ellipse(
                        center: TwoDPoint(x, y),
                        radiusX: radius, radiusY: radius * 0.55),
                    color: settings.color,
                    alpha: 0.10 * fade * amount)
            }
        case .flicker:
            // Deterministic stepped flicker, like a dying fluorescent.
            let step = Int(time / 2)
            let value = hash(step, 11)
            let dip = value < 0.22 ? (0.25 + value) : 1
            let alpha = (1 - dip) * 0.55 * amount
            guard alpha > 0.004 else { return [] }
            return [TwoDFXPrimitive(
                shape: .rect(x: 0, y: 0, width: w, height: h),
                color: Vec4(0, 0, 0, 1), alpha: alpha)]
        case .glow:
            // True halation (0.14.0): no fake ellipses. Renderers
            // snapshot everything below this layer, threshold the
            // bright areas, blur and screen-blend them back — see
            // TwoDHalation. Primitives stay empty so nothing doubles.
            return []
        case .shadowWipe:
            // A shadow edge sweeping across the stage. Position keys
            // drive it directly when present; otherwise it cycles over
            // `cycleFrames` (speed-scaled), amount = shadow opacity.
            let cycle = Float(max(settings.cycleFrames, 1))
            let phase = settings.position(atFrame: frame)
                ?? (time.truncatingRemainder(dividingBy: cycle)) / cycle
            // Phase 0 puts the shadow fully off the left edge and phase 1
            // sweeps it fully past the right edge (the shadow spans
            // 0.9w + slant to the left of the edge), so a keyed wipe
            // from 0 to 1 clears the stage completely.
            let slant = h * 0.22
            let edge = -w * 0.35 + phase * (w * 2.25 + slant)
            return [TwoDFXPrimitive(
                shape: .polygon([
                    TwoDPoint(edge - w * 0.9, 0),
                    TwoDPoint(edge, 0),
                    TwoDPoint(edge - slant, h),
                    TwoDPoint(edge - slant - w * 0.9, h),
                ]),
                color: settings.color,
                alpha: 0.72 * amount)]
        }
    }
}

// MARK: Motion path

extension TwoDLayer {
    /// Sampled pivot positions across the transform keys, for the
    /// canvas motion-path preview. Empty with fewer than two keys.
    public func motionPathPoints(
        document: TwoDAnimationDocument, samplesPerSegment: Int = 16
    ) -> [TwoDPoint] {
        let keys = transformKeyframes.sorted { $0.frame < $1.frame }
        guard keys.count >= 2 else { return [] }
        var points: [TwoDPoint] = []
        for index in 0..<(keys.count - 1) {
            let start = keys[index], end = keys[index + 1]
            let steps = max(samplesPerSegment, 1)
            for step in 0..<steps {
                let frame = start.frame
                    + Int((Float(end.frame - start.frame) * Float(step) / Float(steps)).rounded())
                let transform = transform(atFrame: frame)
                let world = document.worldPoint(transform.pivot, onLayer: id, atFrame: frame)
                    ?? transform.pivot
                if points.last != world { points.append(world) }
            }
        }
        if let last = keys.last {
            let transform = transform(atFrame: last.frame)
            let world = document.worldPoint(transform.pivot, onLayer: id, atFrame: last.frame)
                ?? transform.pivot
            if points.last != world { points.append(world) }
        }
        return points
    }
}

// MARK: Document helpers (sculpt / bucket / smudge / FX / keys)

extension TwoDAnimationDocument {
    /// Ensures a cel exists at `frame` on the layer, copying the
    /// exposed drawing when creating one (so editing a held cel does
    /// not blank it). Returns the cel index, or nil when not editable.
    public mutating func ensureCelIndex(onLayer id: UUID, atFrame frame: Int) -> Int? {
        guard (startFrame...endFrame).contains(frame),
              let layerIndex = layers.firstIndex(where: { $0.id == id }),
              layers[layerIndex].kind != .switchGroup,
              layers[layerIndex].kind != .fx,
              layers[layerIndex].follow == nil else { return nil }
        if let index = layers[layerIndex].cels.firstIndex(where: { $0.frame == frame }) {
            return index
        }
        let exposed = layers[layerIndex].exposedCel(atFrame: frame)
        layers[layerIndex].cels.append(TwoDCel(
            frame: frame,
            strokes: exposed?.strokes ?? [],
            images: exposed?.images ?? [],
            fills: exposed?.fills ?? [],
            maskFills: exposed?.maskFills ?? [],
            patches: exposed?.patches ?? []))
        layers[layerIndex].cels.sort { $0.frame < $1.frame }
        return layers[layerIndex].cels.firstIndex { $0.frame == frame }
    }

    private func layerIndexForEditing(_ id: UUID) -> Int? {
        layers.firstIndex { $0.id == id }
    }

    /// One sculpt dab on the cel exposed at `frame`. Returns points moved.
    @discardableResult
    public mutating func sculpt(
        onLayer id: UUID, atFrame frame: Int,
        center: TwoDPoint, delta: TwoDPoint,
        radius: Float, strength: Float = 1,
        mode: TwoDSculptMode = .push
    ) -> Int? {
        guard let layerIndex = layerIndexForEditing(id),
              let celIndex = ensureCelIndex(onLayer: id, atFrame: frame)
        else { return nil }
        var moved = TwoDSculpt.apply(
            to: &layers[layerIndex].cels[celIndex].strokes,
            center: center, delta: delta,
            radius: radius, strength: strength, mode: mode)
        // Raster cels bend too (0.14.0): sculpt the warp mesh of any
        // image whose rect the brush touches.
        for imageIndex in layers[layerIndex].cels[celIndex].images.indices {
            let image = layers[layerIndex].cels[celIndex].images[imageIndex]
            let nearX = center.x >= image.position.x - radius
                && center.x <= image.position.x + image.size.x + radius
            let nearY = center.y >= image.position.y - radius
                && center.y <= image.position.y + image.size.y + radius
            guard nearX, nearY else { continue }
            var warp = image.warp ?? TwoDRasterWarp()
            moved += warp.sculpt(
                center: center, delta: delta, radius: radius,
                strength: strength, mode: mode,
                imagePosition: image.position, imageSize: image.size)
            layers[layerIndex].cels[celIndex].images[imageIndex].warp =
                warp.isIdentity ? nil : warp
        }
        return moved
    }

    /// Adds a flood-fill mask region to the cel at `frame`.
    @discardableResult
    public mutating func addMaskFill(
        _ fill: TwoDMaskFill, onLayer id: UUID, atFrame frame: Int,
        seed: TwoDPoint? = nil
    ) -> Bool {
        guard fill.isValid,
              let layerIndex = layerIndexForEditing(id),
              let celIndex = ensureCelIndex(onLayer: id, atFrame: frame)
        else { return false }
        var fill = fill
        // Paint goes in with the shape that was clicked, so shapes drawn
        // in front of it and its own outline stay on top.
        let cel = layers[layerIndex].cels[celIndex]
        fill.paintGroup = seed.map { cel.paintGroup(at: $0) } ?? cel.topPaintGroup
        layers[layerIndex].cels[celIndex].maskFills.append(fill)
        return true
    }

    /// Adds a smudge patch to the cel at `frame`. Patches auto-flatten
    /// into one merged patch once they reach `patchMergeThreshold`, so
    /// repeated smudging never grows the file without bound (0.14.0).
    /// Undo is snapshot-based in the app, so per-stroke undo still
    /// restores the exact pre-stroke document.
    public static let patchMergeThreshold = 4

    @discardableResult
    public mutating func addPatch(
        _ patch: TwoDRasterPatch, onLayer id: UUID, atFrame frame: Int
    ) -> Bool {
        guard patch.isValid,
              let layerIndex = layerIndexForEditing(id),
              let celIndex = ensureCelIndex(onLayer: id, atFrame: frame)
        else { return false }
        var patch = patch
        patch.paintGroup = layers[layerIndex].cels[celIndex].topPaintGroup
        layers[layerIndex].cels[celIndex].patches.append(patch)
        if layers[layerIndex].cels[celIndex].patches.count
            >= Self.patchMergeThreshold {
            _ = mergePatches(onLayer: id, atFrame: frame)
        }
        return true
    }

    /// Flattens every patch on the cel at `frame` into one. Returns
    /// how many patches were merged (0/1 = nothing to do).
    @discardableResult
    public mutating func mergePatches(onLayer id: UUID, atFrame frame: Int) -> Int {
        guard let layerIndex = layerIndexForEditing(id),
              let celIndex = layers[layerIndex].cels.firstIndex(where: { $0.frame == frame })
                ?? ensureCelIndex(onLayer: id, atFrame: frame)
        else { return 0 }
        // Only patches from the same paint step can become one: an older
        // patch may have shapes drawn over it.
        let all = layers[layerIndex].cels[celIndex].patches
        let group = all.last?.paintGroup
        let patches = all.filter { $0.paintGroup == group }
        guard patches.count > 1, var merged = TwoDRasterPatch.merged(patches)
        else { return 0 }
        merged.paintGroup = group
        layers[layerIndex].cels[celIndex].patches =
            all.filter { $0.paintGroup != group } + [merged]
        return patches.count
    }

    /// Adds an FX layer on top with the given preset.
    @discardableResult
    public mutating func addFXLayer(
        name: String, settings: TwoDFXSettings, parentID: UUID? = nil
    ) -> UUID? {
        guard settings.isValid,
              parentID == nil || layers.contains(where: { $0.id == parentID })
        else { return nil }
        let layer = TwoDLayer(
            name: name, kind: .fx, parentID: parentID, fx: settings)
        layers.append(layer)
        return layer.id
    }

    @discardableResult
    public mutating func setFXSettings(
        _ settings: TwoDFXSettings, forLayer id: UUID
    ) -> Bool {
        guard settings.isValid,
              settings.amountKeyframes.allSatisfy({
                  (startFrame...endFrame).contains($0.frame)
              }),
              settings.positionKeyframes.allSatisfy({
                  (startFrame...endFrame).contains($0.frame)
              }),
              let index = layers.firstIndex(where: { $0.id == id }),
              layers[index].kind == .fx else { return false }
        layers[index].fx = settings
        return true
    }

    /// Keys FX amount at `frame` (creating the key track on first use).
    @discardableResult
    public mutating func setFXAmountKey(
        amount: Float, forLayer id: UUID, atFrame frame: Int,
        interpolation: KeyInterpolation = .easeInOut
    ) -> Bool {
        guard (startFrame...endFrame).contains(frame),
              amount.isFinite, (0...1).contains(amount),
              let index = layers.firstIndex(where: { $0.id == id }),
              layers[index].kind == .fx, layers[index].fx != nil else { return false }
        if let keyIndex = layers[index].fx?.amountKeyframes
            .firstIndex(where: { $0.frame == frame }) {
            layers[index].fx?.amountKeyframes[keyIndex] = TwoDFXAmountKeyframe(
                frame: frame, amount: amount, interpolation: interpolation)
        } else {
            layers[index].fx?.amountKeyframes.append(TwoDFXAmountKeyframe(
                frame: frame, amount: amount, interpolation: interpolation))
        }
        layers[index].fx?.amountKeyframes.sort { $0.frame < $1.frame }
        return true
    }

    /// Keys Shadow Wipe edge position at `frame` (0...1). Once any
    /// position key exists the wipe follows keys, not the cycle.
    @discardableResult
    public mutating func setFXPositionKey(
        position: Float, forLayer id: UUID, atFrame frame: Int,
        interpolation: KeyInterpolation = .easeInOut
    ) -> Bool {
        guard (startFrame...endFrame).contains(frame),
              position.isFinite, (0...1).contains(position),
              let index = layers.firstIndex(where: { $0.id == id }),
              layers[index].kind == .fx, layers[index].fx != nil else { return false }
        if let keyIndex = layers[index].fx?.positionKeyframes
            .firstIndex(where: { $0.frame == frame }) {
            layers[index].fx?.positionKeyframes[keyIndex] = TwoDFXAmountKeyframe(
                frame: frame, amount: position, interpolation: interpolation)
        } else {
            layers[index].fx?.positionKeyframes.append(TwoDFXAmountKeyframe(
                frame: frame, amount: position, interpolation: interpolation))
        }
        layers[index].fx?.positionKeyframes.sort { $0.frame < $1.frame }
        return true
    }

    @discardableResult
    public mutating func removeTransformKey(forLayer id: UUID, atFrame frame: Int) -> Bool {
        guard let index = layers.firstIndex(where: { $0.id == id }) else { return false }
        let before = layers[index].transformKeyframes.count
        layers[index].transformKeyframes.removeAll { $0.frame == frame }
        return layers[index].transformKeyframes.count != before
    }

    /// Sets the easing on the transform key at `frame` (the curve from
    /// that key to the next).
    @discardableResult
    public mutating func setTransformKeyInterpolation(
        _ interpolation: KeyInterpolation, forLayer id: UUID, atFrame frame: Int
    ) -> Bool {
        guard let index = layers.firstIndex(where: { $0.id == id }),
              let keyIndex = layers[index].transformKeyframes
                .firstIndex(where: { $0.frame == frame }) else { return false }
        layers[index].transformKeyframes[keyIndex].interpolation = interpolation
        return true
    }
}

// MARK: Cel rasterization (core, for MCP bucket / tests)

extension TwoDCel {
    /// Rasterizes images, fills, mask fills, patches and strokes into
    /// an RGBA buffer at `scale` (stage px → buffer px; 1 = full
    /// stage resolution). Decoded raster images are supplied by the
    /// platform layer (`imageBuffers`, keyed by image id) so headless
    /// MCP flood fill sees imported cels too (0.14.0); warp is applied.
    public func rasterBuffer(
        stageWidth: Int, stageHeight: Int, scale: Float = 1,
        imageBuffers: [UUID: TwoDRGBABuffer] = [:],
        threads: Int = TwoDPerformanceSettings.standard.resolvedThreads()
    ) -> TwoDRGBABuffer {
        let width = max(Int(Float(stageWidth) * scale), 1)
        let height = max(Int(Float(stageHeight) * scale), 1)
        var buffer = TwoDRGBABuffer(width: width, height: height, fill: (0, 0, 0, 0))
        func blend(x: Int, y: Int, color: Vec4, alpha: Float) {
            guard (0..<width).contains(x), (0..<height).contains(y) else { return }
            let a = min(max(alpha * color.w, 0), 1)
            guard a > 0 else { return }
            let i = (y * width + x) * 4
            buffer.pixels[i] = UInt8(min(max(
                Float(buffer.pixels[i]) * (1 - a) + color.x * 255 * a, 0), 255))
            buffer.pixels[i + 1] = UInt8(min(max(
                Float(buffer.pixels[i + 1]) * (1 - a) + color.y * 255 * a, 0), 255))
            buffer.pixels[i + 2] = UInt8(min(max(
                Float(buffer.pixels[i + 2]) * (1 - a) + color.z * 255 * a, 0), 255))
            buffer.pixels[i + 3] = UInt8(min(max(
                Float(buffer.pixels[i + 3]) + (255 - Float(buffer.pixels[i + 3])) * a, 0), 255))
        }
        // Decoded raster images under paint, warp applied.
        for image in images {
            guard let decoded = imageBuffers[image.id], decoded.isValid else { continue }
            let displayWidth = max(Int((image.size.x * scale).rounded()), 1)
            let displayHeight = max(Int((image.size.y * scale).rounded()), 1)
            let placed = image.warp?.warped(
                decoded, width: displayWidth, height: displayHeight,
                imageSize: image.size, threads: threads)
                ?? decoded.resized(
                    width: displayWidth, height: displayHeight, threads: threads)
            let originX = Int((image.position.x * scale).rounded())
            let originY = Int((image.position.y * scale).rounded())
            for y in 0..<displayHeight {
                for x in 0..<displayWidth {
                    guard let p = placed.pixel(x: x, y: y), p.3 > 0 else { continue }
                    blend(
                        x: originX + x, y: originY + y,
                        color: Vec4(Float(p.0) / 255, Float(p.1) / 255,
                                    Float(p.2) / 255, Float(p.3) / 255),
                        alpha: image.opacity)
                }
            }
        }
        for paint in paintGroups {
            for fill in paint.fills {
                let points = fill.points.map { TwoDPoint($0.x * scale, $0.y * scale) }
                guard let minX = points.map(\.x).min(), let maxX = points.map(\.x).max(),
                      let minY = points.map(\.y).min(), let maxY = points.map(\.y).max(),
                      maxX >= 0, maxY >= 0,
                      minX <= Float(width - 1), minY <= Float(height - 1)
                else { continue }
                for y in max(Int(minY), 0)...min(Int(maxY), height - 1) {
                    for x in max(Int(minX), 0)...min(Int(maxX), width - 1)
                    where TwoDGeometry.pointInPolygon(
                        TwoDPoint(Float(x), Float(y)), points) {
                        blend(x: x, y: y, color: fill.color, alpha: 1)
                    }
                }
            }
            for maskFill in paint.maskFills {
                for rect in maskFill.rects() {
                    let x0 = max(Int(rect.x * scale), 0)
                    let y0 = max(Int(rect.y * scale), 0)
                    let x1 = min(Int((rect.x + rect.width) * scale), width - 1)
                    let y1 = min(Int((rect.y + rect.height) * scale), height - 1)
                    guard x1 >= x0, y1 >= y0 else { continue }
                    for y in y0...y1 {
                        for x in x0...x1 {
                            blend(x: x, y: y, color: maskFill.color, alpha: 1)
                        }
                    }
                }
            }
            for patch in paint.patches {
                let source = patch.buffer
                for y in 0..<patch.height {
                    for x in 0..<patch.width {
                        let stageX = patch.x + Float(x) * patch.scale
                        let stageY = patch.y + Float(y) * patch.scale
                        guard let p = source.pixel(x: x, y: y), p.3 > 0 else { continue }
                        blend(
                            x: Int(stageX * scale), y: Int(stageY * scale),
                            color: Vec4(Float(p.0) / 255, Float(p.1) / 255,
                                        Float(p.2) / 255, Float(p.3) / 255),
                            alpha: 1)
                    }
                }
            }
            for stroke in paint.strokes {
                if stroke.brush != nil {
                    for dab in stroke.brushDabs() {
                        let cx = dab.center.x * scale, cy = dab.center.y * scale
                        let radius = max(dab.radius * scale, 0.6)
                        let r = Int(radius.rounded())
                        for y in (Int(cy) - r)...(Int(cy) + r) {
                            for x in (Int(cx) - r)...(Int(cx) + r)
                            where hypot(Float(x) - cx, Float(y) - cy) <= radius {
                                if stroke.isEraser {
                                    guard (0..<width).contains(x),
                                          (0..<height).contains(y) else { continue }
                                    let i = (y * width + x) * 4
                                    let keep = 1 - min(dab.alpha, 1)
                                    for channel in 0..<4 {
                                        buffer.pixels[i + channel] = UInt8(
                                            Float(buffer.pixels[i + channel]) * keep)
                                    }
                                } else {
                                    blend(x: x, y: y, color: stroke.color, alpha: dab.alpha)
                                }
                            }
                        }
                    }
                } else {
                    // Plain path: stamp discs along segments.
                    let radius = max(stroke.width * scale / 2, 0.6)
                    let points = stroke.points.map { TwoDPoint($0.x * scale, $0.y * scale) }
                    let segments = points.count == 1
                        ? [(points[0], points[0])]
                        : Array(zip(points, points.dropFirst()))
                    for (a, b) in segments {
                        let length = hypot(b.x - a.x, b.y - a.y)
                        let steps = max(Int(length / max(radius * 0.5, 0.5)), 1)
                        for step in 0...steps {
                            let t = Float(step) / Float(steps)
                            let cx = a.x + (b.x - a.x) * t
                            let cy = a.y + (b.y - a.y) * t
                            let r = Int(radius.rounded())
                            for y in (Int(cy) - r)...(Int(cy) + r) {
                                for x in (Int(cx) - r)...(Int(cx) + r)
                                where hypot(Float(x) - cx, Float(y) - cy) <= radius {
                                    blend(x: x, y: y, color: stroke.color, alpha: 1)
                                }
                            }
                        }
                    }
                }
            }
        }
        return buffer
    }
}

// MARK: Raster mesh warp (sculpt imported cels, 0.13.0)

/// A displacement mesh over a raster image: (columns+1)×(rows+1)
/// control points, each displaced in stage pixels from its rest
/// position. Sculpt drags move mesh points with the same falloff as
/// stroke sculpting; renderers warp the bitmap through the mesh
/// (inverse-mapped bilinear sampling, tile-parallel), so an imported
/// cel bends like a drawn one. Stored on the image, back-compatible
/// (absent = unwarped).
public struct TwoDRasterWarp: Codable, Equatable, Sendable {
    public var columns: Int
    public var rows: Int
    /// Row-major displacements, count == (columns+1) * (rows+1).
    public var displacements: [TwoDPoint]

    public init(columns: Int = 12, rows: Int = 7, displacements: [TwoDPoint]? = nil) {
        self.columns = columns
        self.rows = rows
        self.displacements = displacements
            ?? [TwoDPoint](repeating: .zero, count: (columns + 1) * (rows + 1))
    }

    public var isValid: Bool {
        (1...64).contains(columns) && (1...64).contains(rows)
            && displacements.count == (columns + 1) * (rows + 1)
            && displacements.allSatisfy {
                $0.x.isFinite && $0.y.isFinite
                    && abs($0.x) <= 10_000 && abs($0.y) <= 10_000
            }
    }

    public var isIdentity: Bool {
        displacements.allSatisfy { $0 == .zero }
    }

    /// Bilinear displacement at normalized image coords (0...1).
    public func displacement(u: Float, v: Float) -> TwoDPoint {
        let gx = min(max(u, 0), 1) * Float(columns)
        let gy = min(max(v, 0), 1) * Float(rows)
        let x0 = min(Int(gx), columns - 1), y0 = min(Int(gy), rows - 1)
        let tx = gx - Float(x0), ty = gy - Float(y0)
        func point(_ x: Int, _ y: Int) -> TwoDPoint {
            displacements[y * (columns + 1) + x]
        }
        let top = TwoDPoint(
            point(x0, y0).x + (point(x0 + 1, y0).x - point(x0, y0).x) * tx,
            point(x0, y0).y + (point(x0 + 1, y0).y - point(x0, y0).y) * tx)
        let bottom = TwoDPoint(
            point(x0, y0 + 1).x + (point(x0 + 1, y0 + 1).x - point(x0, y0 + 1).x) * tx,
            point(x0, y0 + 1).y + (point(x0 + 1, y0 + 1).y - point(x0, y0 + 1).y) * tx)
        return TwoDPoint(
            top.x + (bottom.x - top.x) * ty,
            top.y + (bottom.y - top.y) * ty)
    }

    /// One sculpt dab on the mesh. `imageRect` is the image placement
    /// in stage coords; center/delta/radius are stage coords, exactly
    /// like stroke sculpting. Returns mesh points moved.
    @discardableResult
    public mutating func sculpt(
        center: TwoDPoint, delta: TwoDPoint, radius: Float,
        strength: Float, mode: TwoDSculptMode,
        imagePosition: TwoDPoint, imageSize: TwoDPoint
    ) -> Int {
        guard radius > 0, strength > 0, imageSize.x > 0, imageSize.y > 0 else { return 0 }
        let strength = min(strength, 1)
        let original = displacements
        var moved = 0
        for row in 0...rows {
            for column in 0...columns {
                let index = row * (columns + 1) + column
                let rest = TwoDPoint(
                    imagePosition.x + Float(column) / Float(columns) * imageSize.x,
                    imagePosition.y + Float(row) / Float(rows) * imageSize.y)
                let current = TwoDPoint(
                    rest.x + original[index].x, rest.y + original[index].y)
                let distance = hypot(current.x - center.x, current.y - center.y)
                let weight = TwoDSculpt.falloff(distance: distance, radius: radius) * strength
                guard weight > 0.001 else { continue }
                var next = original[index]
                switch mode {
                case .push:
                    next = TwoDPoint(
                        next.x + delta.x * weight, next.y + delta.y * weight)
                case .pinch:
                    next = TwoDPoint(
                        next.x + (center.x - current.x) * weight * 0.5,
                        next.y + (center.y - current.y) * weight * 0.5)
                case .smooth:
                    var sum = TwoDPoint.zero
                    var count: Float = 0
                    for (dx, dy) in [(0, 0), (-1, 0), (1, 0), (0, -1), (0, 1)] {
                        let nx = column + dx, ny = row + dy
                        guard (0...columns).contains(nx), (0...rows).contains(ny)
                        else { continue }
                        let neighbor = original[ny * (columns + 1) + nx]
                        let w: Float = (dx == 0 && dy == 0) ? 2 : 1
                        sum = TwoDPoint(sum.x + neighbor.x * w, sum.y + neighbor.y * w)
                        count += w
                    }
                    guard count > 0 else { continue }
                    let average = TwoDPoint(sum.x / count, sum.y / count)
                    next = TwoDPoint(
                        next.x + (average.x - next.x) * weight,
                        next.y + (average.y - next.y) * weight)
                }
                if next != original[index] {
                    displacements[index] = next
                    moved += 1
                }
            }
        }
        return moved
    }

    /// Warps a decoded image buffer through the mesh at the image's
    /// display size. Inverse mapping: each output pixel samples the
    /// source at (pixel − displacement), bilinear, tile-parallel.
    /// Identity warp returns the resized source unchanged.
    public func warped(
        _ source: TwoDRGBABuffer, width: Int, height: Int,
        imageSize: TwoDPoint, threads: Int
    ) -> TwoDRGBABuffer {
        let base = source.resized(width: width, height: height, threads: threads)
        guard base.isValid, !isIdentity, width > 0, height > 0,
              imageSize.x > 0, imageSize.y > 0 else { return base }
        let scaleX = Float(width) / imageSize.x
        let scaleY = Float(height) / imageSize.y
        let columns = self.columns, rows = self.rows
        let displacements = self.displacements
        let pixels = base.pixels
        let outRows: [[UInt8]] = TwoDParallel.map(count: height, threads: threads) { y in
            var row = [UInt8](repeating: 0, count: width * 4)
            // Mesh displacements along this scanline: interpolate the
            // two nearest mesh rows once, then lerp per pixel.
            let gy = (height > 1 ? Float(y) / Float(height - 1) : 0) * Float(rows)
            let y0 = min(Int(gy), rows - 1)
            let ty = gy - Float(y0)
            var scanline = [TwoDPoint](repeating: .zero, count: columns + 1)
            for column in 0...columns {
                let top = displacements[y0 * (columns + 1) + column]
                let bottom = displacements[(y0 + 1) * (columns + 1) + column]
                scanline[column] = TwoDPoint(
                    top.x + (bottom.x - top.x) * ty,
                    top.y + (bottom.y - top.y) * ty)
            }
            let maxX = Float(width - 1), maxY = Float(height - 1)
            for x in 0..<width {
                let gx = (width > 1 ? Float(x) / Float(width - 1) : 0) * Float(columns)
                let x0 = min(Int(gx), columns - 1)
                let tx = gx - Float(x0)
                let dx = (scanline[x0].x
                    + (scanline[x0 + 1].x - scanline[x0].x) * tx) * scaleX
                let dy = (scanline[x0].y
                    + (scanline[x0 + 1].y - scanline[x0].y) * tx) * scaleY
                // Inline bilinear sample (no per-pixel allocation).
                let sx = min(max(Float(x) - dx, 0), maxX)
                let sy = min(max(Float(y) - dy, 0), maxY)
                let ix = Int(sx), iy = Int(sy)
                let jx = min(ix + 1, width - 1), jy = min(iy + 1, height - 1)
                let fx = sx - Float(ix), fy = sy - Float(iy)
                let i00 = (iy * width + ix) * 4
                let i10 = (iy * width + jx) * 4
                let i01 = (jy * width + ix) * 4
                let i11 = (jy * width + jx) * 4
                let o = x * 4
                for c in 0..<4 {
                    let top = Float(pixels[i00 + c])
                        + (Float(pixels[i10 + c]) - Float(pixels[i00 + c])) * fx
                    let bottom = Float(pixels[i01 + c])
                        + (Float(pixels[i11 + c]) - Float(pixels[i01 + c])) * fx
                    let value = top + (bottom - top) * fy
                    row[o + c] = UInt8(min(max(value.rounded(), 0), 255))
                }
            }
            return row
        }
        return TwoDRGBABuffer(
            width: width, height: height, pixels: outRows.flatMap { $0 })
    }
}

// MARK: Smudge patch flattening

extension TwoDRasterPatch {
    /// Composites patches (in order, premultiplied alpha-over) into a
    /// single cropped patch at the finest scale present. Repeated
    /// smudging therefore costs one patch, not a stack.
    public static func merged(_ patches: [TwoDRasterPatch]) -> TwoDRasterPatch? {
        let valid = patches.filter(\.isValid)
        guard let first = valid.first else { return nil }
        if valid.count == 1 { return first }
        let scale = valid.map(\.scale).min() ?? 1
        let minX = valid.map(\.x).min() ?? 0
        let minY = valid.map(\.y).min() ?? 0
        let maxX = valid.map { $0.x + Float($0.width) * $0.scale }.max() ?? 0
        let maxY = valid.map { $0.y + Float($0.height) * $0.scale }.max() ?? 0
        let width = max(Int(((maxX - minX) / scale).rounded()), 1)
        let height = max(Int(((maxY - minY) / scale).rounded()), 1)
        guard width <= 8192, height <= 8192 else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for patch in valid {
            let source = patch.buffer
            let offsetX = (patch.x - minX) / scale
            let offsetY = (patch.y - minY) / scale
            let ratio = patch.scale / scale // target px per source px
            let targetWidth = Int((Float(patch.width) * ratio).rounded())
            let targetHeight = Int((Float(patch.height) * ratio).rounded())
            for ty in 0..<targetHeight {
                let y = Int(offsetY.rounded()) + ty
                guard (0..<height).contains(y) else { continue }
                let sy = min(Int(Float(ty) / ratio), patch.height - 1)
                for tx in 0..<targetWidth {
                    let x = Int(offsetX.rounded()) + tx
                    guard (0..<width).contains(x) else { continue }
                    let sx = min(Int(Float(tx) / ratio), patch.width - 1)
                    guard let p = source.pixel(x: sx, y: sy), p.3 > 0 else { continue }
                    let i = (y * width + x) * 4
                    let keep = 1 - Float(p.3) / 255
                    pixels[i] = UInt8(min(max(
                        Float(p.0) + Float(pixels[i]) * keep, 0), 255))
                    pixels[i + 1] = UInt8(min(max(
                        Float(p.1) + Float(pixels[i + 1]) * keep, 0), 255))
                    pixels[i + 2] = UInt8(min(max(
                        Float(p.2) + Float(pixels[i + 2]) * keep, 0), 255))
                    pixels[i + 3] = UInt8(min(max(
                        Float(p.3) + Float(pixels[i + 3]) * keep, 0), 255))
                }
            }
        }
        // Crop fully transparent borders so the merged patch stays tight.
        var cropMinX = width, cropMaxX = -1, cropMinY = height, cropMaxY = -1
        for y in 0..<height {
            for x in 0..<width where pixels[(y * width + x) * 4 + 3] > 0 {
                cropMinX = min(cropMinX, x); cropMaxX = max(cropMaxX, x)
                cropMinY = min(cropMinY, y); cropMaxY = max(cropMaxY, y)
            }
        }
        guard cropMaxX >= cropMinX, cropMaxY >= cropMinY else { return nil }
        let croppedWidth = cropMaxX - cropMinX + 1
        let croppedHeight = cropMaxY - cropMinY + 1
        var cropped = [UInt8]()
        cropped.reserveCapacity(croppedWidth * croppedHeight * 4)
        for y in cropMinY...cropMaxY {
            let start = (y * width + cropMinX) * 4
            cropped.append(contentsOf: pixels[start..<(start + croppedWidth * 4)])
        }
        return TwoDRasterPatch(
            x: minX + Float(cropMinX) * scale,
            y: minY + Float(cropMinY) * scale,
            scale: scale, width: croppedWidth, height: croppedHeight,
            pixels: Data(cropped))
    }
}

// MARK: True halation (FX Glow)

/// Bloom from the bright areas of whatever is below the Glow layer:
/// threshold → separable box blur (tile-parallel) → tint → screen
/// blend. Same math in canvas and exporter.
public enum TwoDHalation {
    public static func glowLayer(
        from scene: TwoDRGBABuffer,
        amount: Float, tint: Vec4, radius: Int = 12,
        threshold: Float = 0.55, threads: Int
    ) -> TwoDRGBABuffer? {
        guard scene.isValid, amount > 0 else { return nil }
        let width = scene.width, height = scene.height
        // Threshold: keep only highlights, soft knee above threshold.
        let brightRows: [[UInt8]] = TwoDParallel.map(count: height, threads: threads) { y in
            var row = [UInt8](repeating: 0, count: width * 4)
            for x in 0..<width {
                let i = (y * width + x) * 4
                let r = Float(scene.pixels[i]) / 255
                let g = Float(scene.pixels[i + 1]) / 255
                let b = Float(scene.pixels[i + 2]) / 255
                let luminance = 0.299 * r + 0.587 * g + 0.114 * b
                let knee = min(max((luminance - threshold) / max(1 - threshold, 0.01), 0), 1)
                guard knee > 0 else { continue }
                row[x * 4] = UInt8(min(max(r * knee * tint.x * 255, 0), 255))
                row[x * 4 + 1] = UInt8(min(max(g * knee * tint.y * 255, 0), 255))
                row[x * 4 + 2] = UInt8(min(max(b * knee * tint.z * 255, 0), 255))
                row[x * 4 + 3] = 255
            }
            return row
        }
        var bright = TwoDRGBABuffer(
            width: width, height: height, pixels: brightRows.flatMap { $0 })
        bright = boxBlur(bright, radius: max(radius, 1), threads: threads)
        bright = boxBlur(bright, radius: max(radius, 1), threads: threads)
        // Scale by amount into alpha for screen compositing. Alpha follows
        // the glow brightness (not 255), so the glow layer stays transparent
        // where there is no bloom. An opaque alpha here turned transparent
        // compositing segments (masked layers, onion skin) solid black
        // wherever the glow was dark. Colors are normalized by alpha so the
        // premultiplied draw adds the same light as an opaque layer would.
        let scaledRows: [[UInt8]] = TwoDParallel.map(count: height, threads: threads) { y in
            var row = Array(bright.pixels[(y * width * 4)..<((y + 1) * width * 4)])
            for i in stride(from: 0, to: row.count, by: 4) {
                let r = min(max(Float(row[i]) * amount, 0), 255)
                let g = min(max(Float(row[i + 1]) * amount, 0), 255)
                let b = min(max(Float(row[i + 2]) * amount, 0), 255)
                let a = max(r, max(g, b))
                let norm = a > 0 ? 255 / a : 0
                row[i] = UInt8(min(255, r * norm))
                row[i + 1] = UInt8(min(255, g * norm))
                row[i + 2] = UInt8(min(255, b * norm))
                row[i + 3] = UInt8(a)
            }
            return row
        }
        return TwoDRGBABuffer(
            width: width, height: height, pixels: scaledRows.flatMap { $0 })
    }

    /// Separable box blur, sliding-window, tile-parallel per pass.
    public static func boxBlur(
        _ buffer: TwoDRGBABuffer, radius: Int, threads: Int
    ) -> TwoDRGBABuffer {
        guard buffer.isValid, radius > 0 else { return buffer }
        let width = buffer.width, height = buffer.height
        let horizontalRows: [[UInt8]] = TwoDParallel.map(count: height, threads: threads) { y in
            var row = [UInt8](repeating: 0, count: width * 4)
            var sums = [Int](repeating: 0, count: 4)
            for x in 0..<width {
                if x == 0 {
                    for k in 0...min(radius, width - 1) {
                        for c in 0..<4 { sums[c] += Int(buffer.pixels[(y * width + k) * 4 + c]) }
                    }
                } else {
                    if x + radius < width {
                        for c in 0..<4 {
                            sums[c] += Int(buffer.pixels[(y * width + x + radius) * 4 + c])
                        }
                    }
                    if x - radius - 1 >= 0 {
                        for c in 0..<4 {
                            sums[c] -= Int(buffer.pixels[(y * width + x - radius - 1) * 4 + c])
                        }
                    }
                }
                let count = min(x + radius, width - 1) - max(x - radius, 0) + 1
                for c in 0..<4 {
                    row[x * 4 + c] = UInt8(sums[c] / count)
                }
            }
            return row
        }
        let horizontal = TwoDRGBABuffer(
            width: width, height: height, pixels: horizontalRows.flatMap { $0 })
        // Vertical pass: parallel over columns, writing directly
        // into the result buffer (no transpose copy).
        let resultBuffer = UnsafeMutableBufferPointer<UInt8>.allocate(
            capacity: width * height * 4)
        defer { resultBuffer.deallocate() }
        let horizontalPixels = horizontal.pixels
        _ = TwoDParallel.map(count: width, threads: threads) { x -> Bool in
            var sums = [Int](repeating: 0, count: 4)
            for y in 0..<height {
                if y == 0 {
                    for k in 0...min(radius, height - 1) {
                        for c in 0..<4 {
                            sums[c] += Int(horizontalPixels[(k * width + x) * 4 + c])
                        }
                    }
                } else {
                    if y + radius < height {
                        for c in 0..<4 {
                            sums[c] += Int(horizontalPixels[((y + radius) * width + x) * 4 + c])
                        }
                    }
                    if y - radius - 1 >= 0 {
                        for c in 0..<4 {
                            sums[c] -= Int(horizontalPixels[((y - radius - 1) * width + x) * 4 + c])
                        }
                    }
                }
                let count = min(y + radius, height - 1) - max(y - radius, 0) + 1
                for c in 0..<4 {
                    resultBuffer.initializeElement(
                        at: (y * width + x) * 4 + c, to: UInt8(sums[c] / count))
                }
            }
            return true
        }
        let pixels = Array(UnsafeBufferPointer(resultBuffer))
        return TwoDRGBABuffer(width: width, height: height, pixels: pixels)
    }
}
