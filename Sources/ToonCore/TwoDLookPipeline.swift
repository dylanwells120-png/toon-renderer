import Foundation

// MARK: - Glass Lung look pipeline (core model + math)
//
// Everything in this file is platform-independent and unit-tested on
// Linux: the palette, video/sheet import plans, flood fill, camera and
// parallax math, film-look settings with deterministic grain/weave, and
// the movie-export plan. The macOS targets turn these plans into pixels
// (AVFoundation extraction, canvas compositing, MP4 writing).

// MARK: Palette

/// A named production color. AI callers may write palette names
/// ("glasslung:teal-grey", "kai-hair", ...) anywhere a color is accepted.
public struct TwoDPaletteColor: Codable, Equatable, Sendable {
    public var name: String
    public var hex: String

    public init(name: String, hex: String) {
        self.name = name
        self.hex = hex
    }

    public var vec4: Vec4 {
        // Palette colors are validated before they are stored on a document.
        try! TwoDColorValue.hex(hex).vec4()
    }

    public var isValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (hex.trimmingCharacters(in: .whitespaces).dropFirstIfHash().count == 6
                || hex.trimmingCharacters(in: .whitespaces).dropFirstIfHash().count == 8)
            && UInt64(hex.trimmingCharacters(in: .whitespaces).dropFirstIfHash(), radix: 16) != nil
    }
}

private extension String {
    func dropFirstIfHash() -> String {
        hasPrefix("#") ? String(dropFirst()) : self
    }
}

/// A project palette. Built-in templates are copied into a document, so
/// editing one project never changes the built-in or any other project.
public struct TwoDPalette: Codable, Equatable, Sendable {
    public var name: String
    public var colors: [TwoDPaletteColor]

    public init(name: String, colors: [TwoDPaletteColor]) {
        self.name = name
        self.colors = colors
    }

    public static let glassLung = TwoDPalette(
        name: "Glass Lung", colors: GlassLungPalette.colors)
    public static let classicAnime = TwoDPalette(name: "Classic Anime", colors: [
        .init(name: "ink", hex: "#17131A"),
        .init(name: "skin", hex: "#F2C8A8"),
        .init(name: "hair", hex: "#332337"),
        .init(name: "shadow", hex: "#70465B"),
        .init(name: "blue", hex: "#4D82B8"),
        .init(name: "red", hex: "#D9515B"),
        .init(name: "gold", hex: "#F2C45E"),
        .init(name: "highlight", hex: "#FFF0D7"),
    ])
    public static let monochrome = TwoDPalette(name: "Monochrome", colors: [
        .init(name: "ink", hex: "#111111"),
        .init(name: "shadow", hex: "#444444"),
        .init(name: "mid-grey", hex: "#888888"),
        .init(name: "light-grey", hex: "#CCCCCC"),
        .init(name: "paper", hex: "#F5F2EA"),
    ])

    public static let templates: [TwoDPalette] = [
        .glassLung, .classicAnime, .monochrome,
    ]

    public static func template(named raw: String) -> TwoDPalette? {
        let key = normalizedName(raw)
        return templates.first { normalizedName($0.name) == key }
            ?? templates.first { normalizedName($0.name.replacingOccurrences(of: " ", with: "-")) == key }
    }

    public static func normalizedName(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .replacingOccurrences(of: "glasslung:", with: "")
            .replacingOccurrences(of: "glass-lung:", with: "")
            .replacingOccurrences(of: "glass lung ", with: "")
            .replacingOccurrences(of: " ", with: "-")
            .replacingOccurrences(of: "_", with: "-")
    }

    public func color(named raw: String) -> TwoDPaletteColor? {
        let key = Self.normalizedName(raw)
        return colors.first { Self.normalizedName($0.name) == key }
    }

    public var isValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !colors.isEmpty && colors.count <= 128
            && colors.allSatisfy(\.isValid)
            && Set(colors.map { Self.normalizedName($0.name) }).count == colors.count
    }
}

public enum GlassLungPalette {
    public static let colors: [TwoDPaletteColor] = [
        .init(name: "ink", hex: "#0B1114"),
        .init(name: "wall-dark", hex: "#16242B"),
        .init(name: "wall", hex: "#22333A"),
        .init(name: "teal-grey", hex: "#2E5A5E"),
        .init(name: "slate", hex: "#3A4A4F"),
        .init(name: "sickly-cyan", hex: "#7FD4D9"),
        .init(name: "sodium-amber", hex: "#D99A3D"),
        .init(name: "clock-red", hex: "#E33B2E"),
        .init(name: "kai-skin", hex: "#D9BBA6"),
        .init(name: "kai-hair", hex: "#14100E"),
        .init(name: "kai-jacket", hex: "#5A5B3A"),
        .init(name: "kai-pants", hex: "#2C3E55"),
        .init(name: "kai-tee", hex: "#E8E2D4"),
        .init(name: "mara-maroon", hex: "#5E2430"),
        .init(name: "mara-hair", hex: "#1C1518"),
        .init(name: "blanket", hex: "#33555C"),
        .init(name: "paper", hex: "#E8E2D4"),
    ]

    /// Resolves "teal-grey", "glasslung:teal-grey" or "Glass Lung Teal Grey".
    public static func color(named raw: String) -> TwoDPaletteColor? {
        TwoDPalette.glassLung.color(named: raw)
    }
}

// MARK: Paint fills

/// A true filled polygon region on a cel — flat cel paint, optionally
/// with a two-tone shade copy offset behind it (the hard cel shadow).
/// Renderers fill the polygon path directly; no scanline strokes.
/// One color stop of a fill gradient. `offset` runs 0...1 from the start
/// (linear) or center (radial) to the end.
public struct TwoDGradientStop: Codable, Equatable, Sendable {
    public var offset: Float
    public var color: Vec4

    public init(offset: Float, color: Vec4) {
        self.offset = offset
        self.color = color
    }

    public var isValid: Bool {
        offset.isFinite && (0...1).contains(offset)
            && [color.x, color.y, color.z, color.w].allSatisfy {
                $0.isFinite && (0...1).contains($0)
            }
    }
}

public enum TwoDGradientKind: String, Codable, Equatable, Sendable {
    case linear
    case radial
}

/// Gradient paint for one fill region. Linear gradients run `start` to
/// `end`; radial gradients center at `start` with radius = distance from
/// `start` to `end`.
public struct TwoDFillGradient: Codable, Equatable, Sendable {
    public var kind: TwoDGradientKind
    public var start: TwoDPoint
    public var end: TwoDPoint
    public var stops: [TwoDGradientStop]

    public init(
        kind: TwoDGradientKind,
        start: TwoDPoint,
        end: TwoDPoint,
        stops: [TwoDGradientStop]
    ) {
        self.kind = kind
        self.start = start
        self.end = end
        self.stops = stops
    }

    public var radius: Float {
        hypot(end.x - start.x, end.y - start.y)
    }

    public var isValid: Bool {
        guard start.x.isFinite, start.y.isFinite,
              end.x.isFinite, end.y.isFinite,
              stops.count >= 2,
              stops.allSatisfy(\.isValid) else { return false }
        var previous: Float = -1
        for stop in stops {
            guard stop.offset >= previous else { return false }
            previous = stop.offset
        }
        switch kind {
        case .linear:
            return start != end
        case .radial:
            return radius > 1e-6
        }
    }
}

public struct TwoDFill: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var points: [TwoDPoint]
    public var color: Vec4
    /// Two-tone shade color drawn as an offset copy under the main fill.
    public var shadeColor: Vec4?
    /// Offset of the shade copy in stage pixels (default down-right).
    public var shadeOffset: TwoDPoint
    /// Optional gradient paint drawn inside the fill polygon (overrides
    /// the solid `color` when present).
    public var gradient: TwoDFillGradient?
    /// Optional stage-space polygon that clips this fill (shape masking).
    public var clipPoints: [TwoDPoint]?
    /// Paint step inside the cel (see `TwoDCel.paintGroups`). Nil = the
    /// first step, which is how every older file was drawn.
    public var paintGroup: Int?

    public init(
        id: UUID = UUID(),
        points: [TwoDPoint],
        color: Vec4,
        shadeColor: Vec4? = nil,
        shadeOffset: TwoDPoint = TwoDPoint(14, 18),
        gradient: TwoDFillGradient? = nil,
        clipPoints: [TwoDPoint]? = nil
    ) {
        self.id = id
        self.points = points
        self.color = color
        self.shadeColor = shadeColor
        self.shadeOffset = shadeOffset
        self.gradient = gradient
        self.clipPoints = clipPoints
    }

    private enum CodingKeys: String, CodingKey {
        case id, points, color, shadeColor, shadeOffset, gradient, clipPoints, paintGroup
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        points = try container.decode([TwoDPoint].self, forKey: .points)
        color = try container.decode(Vec4.self, forKey: .color)
        shadeColor = try container.decodeIfPresent(Vec4.self, forKey: .shadeColor)
        shadeOffset = try container.decodeIfPresent(TwoDPoint.self, forKey: .shadeOffset)
            ?? TwoDPoint(14, 18)
        gradient = try container.decodeIfPresent(TwoDFillGradient.self, forKey: .gradient)
        clipPoints = try container.decodeIfPresent([TwoDPoint].self, forKey: .clipPoints)
        paintGroup = try container.decodeIfPresent(Int.self, forKey: .paintGroup)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(points, forKey: .points)
        try container.encode(color, forKey: .color)
        try container.encodeIfPresent(shadeColor, forKey: .shadeColor)
        try container.encode(shadeOffset, forKey: .shadeOffset)
        try container.encodeIfPresent(gradient, forKey: .gradient)
        try container.encodeIfPresent(clipPoints, forKey: .clipPoints)
        try container.encodeIfPresent(paintGroup, forKey: .paintGroup)
    }

    public var isValid: Bool {
        points.count >= 3
            && points.allSatisfy { $0.x.isFinite && $0.y.isFinite }
            && Self.isValidColor(color)
            && (shadeColor.map(Self.isValidColor) ?? true)
            && shadeOffset.x.isFinite && shadeOffset.y.isFinite
            && (gradient?.isValid ?? true)
            && (clipPoints.map { clip in
                clip.count >= 3 && clip.allSatisfy { $0.x.isFinite && $0.y.isFinite }
            } ?? true)
    }

    static func isValidColor(_ color: Vec4) -> Bool {
        [color.x, color.y, color.z, color.w].allSatisfy {
            $0.isFinite && (0...1).contains($0)
        }
    }
}

// MARK: Flood fill (raster cleanup)

/// An RGBA8 pixel buffer flood fill can operate on. The macOS side
/// decodes a raster cel into this, fills, and writes it back as PNG.
public struct TwoDRGBABuffer: Equatable, Sendable {
    public var width: Int
    public var height: Int
    /// Row-major RGBA bytes, count == width * height * 4.
    public var pixels: [UInt8]

    public init(width: Int, height: Int, pixels: [UInt8]) {
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    public init(width: Int, height: Int, fill: (UInt8, UInt8, UInt8, UInt8)) {
        self.width = width
        self.height = height
        self.pixels = (0..<(width * height)).flatMap { _ in
            [fill.0, fill.1, fill.2, fill.3]
        }
    }

    public var isValid: Bool {
        width > 0 && height > 0 && pixels.count == width * height * 4
    }

    public func pixel(x: Int, y: Int) -> (UInt8, UInt8, UInt8, UInt8)? {
        guard (0..<width).contains(x), (0..<height).contains(y) else { return nil }
        let i = (y * width + x) * 4
        return (pixels[i], pixels[i + 1], pixels[i + 2], pixels[i + 3])
    }

    /// Flood-fills the connected region around (x, y) whose channels are
    /// each within `tolerance` of the seed pixel. Returns pixels changed,
    /// or nil for an invalid buffer/seed. Iterative scanline fill, so
    /// full-stage buffers cannot overflow the stack.
    @discardableResult
    public mutating func floodFill(
        x seedX: Int, y seedY: Int,
        color: (UInt8, UInt8, UInt8, UInt8),
        tolerance: UInt8 = 0
    ) -> Int? {
        guard isValid, let seed = pixel(x: seedX, y: seedY) else { return nil }
        let tol = Int(tolerance)
        func matches(_ x: Int, _ y: Int) -> Bool {
            guard let p = pixel(x: x, y: y) else { return false }
            return abs(Int(p.0) - Int(seed.0)) <= tol
                && abs(Int(p.1) - Int(seed.1)) <= tol
                && abs(Int(p.2) - Int(seed.2)) <= tol
                && abs(Int(p.3) - Int(seed.3)) <= tol
        }
        if seed == color { return 0 }
        var visited = [Bool](repeating: false, count: width * height)
        var stack: [(Int, Int)] = [(seedX, seedY)]
        var changed = 0
        while let (x, y) = stack.popLast() {
            guard (0..<width).contains(x), (0..<height).contains(y),
                  !visited[y * width + x], matches(x, y) else { continue }
            // Expand this scanline left/right.
            var left = x
            while left > 0, !visited[y * width + left - 1], matches(left - 1, y) {
                left -= 1
            }
            var right = x
            while right + 1 < width, !visited[y * width + right + 1],
                  matches(right + 1, y) {
                right += 1
            }
            for fillX in left...right {
                visited[y * width + fillX] = true
                let i = (y * width + fillX) * 4
                pixels[i] = color.0
                pixels[i + 1] = color.1
                pixels[i + 2] = color.2
                pixels[i + 3] = color.3
                changed += 1
                if y > 0, !visited[(y - 1) * width + fillX] {
                    stack.append((fillX, y - 1))
                }
                if y + 1 < height, !visited[(y + 1) * width + fillX] {
                    stack.append((fillX, y + 1))
                }
            }
        }
        return changed
    }
}

// MARK: Camera / multiplane

public struct TwoDCameraKeyframe: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var frame: Int
    /// Stage point the camera centers on.
    public var center: TwoDPoint
    /// 1 = full stage; 1.18 = a gentle push-in.
    public var zoom: Float
    public var rotationDegrees: Float
    /// Interpolation from this key to the next.
    public var interpolation: KeyInterpolation

    public init(
        id: UUID = UUID(),
        frame: Int,
        center: TwoDPoint,
        zoom: Float = 1,
        rotationDegrees: Float = 0,
        interpolation: KeyInterpolation = .ease
    ) {
        self.id = id
        self.frame = frame
        self.center = center
        self.zoom = zoom
        self.rotationDegrees = rotationDegrees
        self.interpolation = interpolation
    }

    public var isValid: Bool {
        center.x.isFinite && center.y.isFinite
            && zoom.isFinite && zoom > 0.05 && zoom <= 20
            && rotationDegrees.isFinite
    }
}

public struct TwoDCameraState: Equatable, Sendable {
    public var center: TwoDPoint
    public var zoom: Float
    public var rotationDegrees: Float

    public init(center: TwoDPoint, zoom: Float = 1, rotationDegrees: Float = 0) {
        self.center = center
        self.zoom = zoom
        self.rotationDegrees = rotationDegrees
    }
}

extension TwoDAnimationDocument {
    /// Resolved camera at a frame. No keys = full stage, no move.
    public func camera(atFrame frame: Int) -> TwoDCameraState {
        let stageCenter = TwoDPoint(Float(width) / 2, Float(height) / 2)
        let keys = cameraKeyframes.sorted { $0.frame < $1.frame }
        guard let first = keys.first, let last = keys.last else {
            return TwoDCameraState(center: stageCenter)
        }
        func state(_ key: TwoDCameraKeyframe) -> TwoDCameraState {
            TwoDCameraState(
                center: key.center, zoom: key.zoom,
                rotationDegrees: key.rotationDegrees
            )
        }
        if frame <= first.frame { return state(first) }
        if frame >= last.frame { return state(last) }
        for index in 0..<(keys.count - 1) {
            let start = keys[index]
            let end = keys[index + 1]
            guard frame >= start.frame, frame <= end.frame else { continue }
            if frame == end.frame || end.frame == start.frame { return state(end) }
            let t = Float(frame - start.frame) / Float(end.frame - start.frame)
            let amount = start.interpolation.amount(at: t)
            return TwoDCameraState(
                center: TwoDPoint(
                    start.center.x + (end.center.x - start.center.x) * amount,
                    start.center.y + (end.center.y - start.center.y) * amount
                ),
                zoom: start.zoom + (end.zoom - start.zoom) * amount,
                rotationDegrees: start.rotationDegrees
                    + (end.rotationDegrees - start.rotationDegrees) * amount
            )
        }
        return state(last)
    }

    /// Maps a world (stage) point to camera-view stage coordinates for a
    /// layer with the given parallax factor. Parallax 1 moves with the
    /// camera; 0.5 (background) moves half as much; 0 is locked to the
    /// frame. Zoom scales around the camera center.
    public func cameraPoint(
        _ point: TwoDPoint,
        parallaxFactor: Float,
        atFrame frame: Int
    ) -> TwoDPoint {
        let stageCenter = TwoDPoint(Float(width) / 2, Float(height) / 2)
        let camera = camera(atFrame: frame)
        let parallax = min(max(parallaxFactor, 0), 2)
        let effectiveCenter = TwoDPoint(
            stageCenter.x + (camera.center.x - stageCenter.x) * parallax,
            stageCenter.y + (camera.center.y - stageCenter.y) * parallax
        )
        let effectiveZoom = 1 + (camera.zoom - 1) * parallax
        let dx = (point.x - effectiveCenter.x) * effectiveZoom
        let dy = (point.y - effectiveCenter.y) * effectiveZoom
        let radians = -camera.rotationDegrees * parallax * .pi / 180
        return TwoDPoint(
            dx * cos(radians) - dy * sin(radians) + stageCenter.x,
            dx * sin(radians) + dy * cos(radians) + stageCenter.y
        )
    }

    /// Inverse of `cameraPoint`, for drawing input under a camera move.
    public func worldPoint(
        fromCameraPoint point: TwoDPoint,
        parallaxFactor: Float,
        atFrame frame: Int
    ) -> TwoDPoint {
        let stageCenter = TwoDPoint(Float(width) / 2, Float(height) / 2)
        let camera = camera(atFrame: frame)
        let parallax = min(max(parallaxFactor, 0), 2)
        let effectiveCenter = TwoDPoint(
            stageCenter.x + (camera.center.x - stageCenter.x) * parallax,
            stageCenter.y + (camera.center.y - stageCenter.y) * parallax
        )
        let effectiveZoom = max(1 + (camera.zoom - 1) * parallax, 0.001)
        let dx = point.x - stageCenter.x
        let dy = point.y - stageCenter.y
        let radians = camera.rotationDegrees * parallax * .pi / 180
        return TwoDPoint(
            (dx * cos(radians) - dy * sin(radians)) / effectiveZoom + effectiveCenter.x,
            (dx * sin(radians) + dy * cos(radians)) / effectiveZoom + effectiveCenter.y
        )
    }

    /// Replaces the camera track. Keys must be valid, unique-framed and
    /// inside the document range. Pass [] to clear the move.
    @discardableResult
    public mutating func setCameraKeyframes(_ keys: [TwoDCameraKeyframe]) -> Bool {
        guard Set(keys.map(\.frame)).count == keys.count,
              keys.allSatisfy({ $0.isValid && (startFrame...endFrame).contains($0.frame) })
        else { return false }
        cameraKeyframes = keys.sorted { $0.frame < $1.frame }
        return true
    }
}

// MARK: Film look

/// The 90s-cel finish: grain, gate weave, halation, vignette and a
/// teal-shadow / amber-highlight grade. Stored in the document so the
/// canvas, PNG export and MP4 export all apply the same look.
public struct TwoDFilmLook: Codable, Equatable, Sendable {
    /// 0 = clean digital, ~0.35 = Glass Lung grain.
    public var grainAmount: Float
    public var grainSeed: UInt64
    /// Gate weave amplitude in stage pixels (1-2 = physical cel jitter).
    public var gateWeavePixels: Float
    /// Halation/bloom strength 0...1 (warm bleed on bright edges).
    public var halationAmount: Float
    /// Vignette strength 0...1.
    public var vignetteAmount: Float
    /// Teal shadows / amber highlights split-tone strength 0...1.
    public var gradeAmount: Float
    public var saturation: Float
    public var contrast: Float

    public init(
        grainAmount: Float = 0,
        grainSeed: UInt64 = 404,
        gateWeavePixels: Float = 0,
        halationAmount: Float = 0,
        vignetteAmount: Float = 0,
        gradeAmount: Float = 0,
        saturation: Float = 1,
        contrast: Float = 1
    ) {
        self.grainAmount = grainAmount
        self.grainSeed = grainSeed
        self.gateWeavePixels = gateWeavePixels
        self.halationAmount = halationAmount
        self.vignetteAmount = vignetteAmount
        self.gradeAmount = gradeAmount
        self.saturation = saturation
        self.contrast = contrast
    }

    public static let none = TwoDFilmLook()

    /// The Glass Lung finish from Dylan's generated clips.
    public static let glassLung = TwoDFilmLook(
        grainAmount: 0.35,
        grainSeed: 404,
        gateWeavePixels: 1.5,
        halationAmount: 0.45,
        vignetteAmount: 0.4,
        gradeAmount: 0.55,
        saturation: 0.92,
        contrast: 1.06
    )

    public var isEnabled: Bool { self != .none }

    public var isValid: Bool {
        [grainAmount, gateWeavePixels, halationAmount, vignetteAmount,
         gradeAmount, saturation, contrast].allSatisfy(\.isFinite)
            && (0...1).contains(grainAmount)
            && (0...16).contains(gateWeavePixels)
            && (0...1).contains(halationAmount)
            && (0...1).contains(vignetteAmount)
            && (0...1).contains(gradeAmount)
            && (0...3).contains(saturation)
            && (0...3).contains(contrast)
    }

    /// Deterministic per-frame weave offset in stage pixels. Same frame
    /// + seed always gives the same offset, so exports match previews.
    public func weaveOffset(frame: Int) -> TwoDPoint {
        guard gateWeavePixels > 0 else { return .zero }
        let hx = Self.hash(seed: grainSeed, a: UInt64(bitPattern: Int64(frame)), b: 0xA53A)
        let hy = Self.hash(seed: grainSeed, a: UInt64(bitPattern: Int64(frame)), b: 0x5C3B)
        return TwoDPoint(
            (Self.unit(hx) * 2 - 1) * gateWeavePixels,
            (Self.unit(hy) * 2 - 1) * gateWeavePixels
        )
    }

    /// Deterministic grain value in -1...1 for a pixel/frame. Renderers
    /// add `value * grainAmount * 0.12` to the pixel (or draw it as a
    /// speck overlay at that alpha).
    public func grainValue(frame: Int, x: Int, y: Int) -> Float {
        guard grainAmount > 0 else { return 0 }
        let h = Self.hash(
            seed: grainSeed,
            a: UInt64(bitPattern: Int64(frame)) &* 0x9E3779B1,
            b: (UInt64(bitPattern: Int64(x)) &<< 32) | UInt64(bitPattern: Int64(y))
        )
        return Self.unit(h) * 2 - 1
    }

    /// Split-tone grade: shadows toward teal, highlights toward amber,
    /// plus saturation/contrast. Alpha passes through.
    public func graded(_ color: Vec4) -> Vec4 {
        var r = color.x, g = color.y, b = color.z
        // Contrast around mid-grey, then saturation around luminance.
        r = (r - 0.5) * contrast + 0.5
        g = (g - 0.5) * contrast + 0.5
        b = (b - 0.5) * contrast + 0.5
        let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
        r = luminance + (r - luminance) * saturation
        g = luminance + (g - luminance) * saturation
        b = luminance + (b - luminance) * saturation
        if gradeAmount > 0 {
            let shadowWeight = max(0, 1 - luminance * 2) * gradeAmount
            let highlightWeight = max(0, luminance * 2 - 1) * gradeAmount
            // Teal shadows (#2E5A5E direction), amber highlights (#D99A3D).
            r += (0.18 - r) * shadowWeight * 0.55 + (0.85 - r) * highlightWeight * 0.35
            g += (0.35 - g) * shadowWeight * 0.55 + (0.60 - g) * highlightWeight * 0.35
            b += (0.37 - b) * shadowWeight * 0.55 + (0.24 - b) * highlightWeight * 0.35
        }
        return Vec4(
            min(max(r, 0), 1), min(max(g, 0), 1),
            min(max(b, 0), 1), color.w
        )
    }

    /// Vignette darkening factor (1 = untouched) at a normalized stage
    /// position (0...1 across the frame).
    public func vignetteFactor(normalizedX: Float, normalizedY: Float) -> Float {
        guard vignetteAmount > 0 else { return 1 }
        let dx = normalizedX - 0.5
        let dy = normalizedY - 0.5
        let distance = (dx * dx + dy * dy).squareRoot() * 2 // 0 center, ~1.41 corner
        let falloff = max(0, distance - 0.55) / 0.85
        return 1 - vignetteAmount * min(falloff * falloff, 1)
    }

    static func hash(seed: UInt64, a: UInt64, b: UInt64) -> UInt64 {
        var h = seed ^ (a &* 0xBF58476D1CE4E5B9) ^ (b &* 0x94D049BB133111EB)
        h ^= h >> 30
        h = h &* 0xBF58476D1CE4E5B9
        h ^= h >> 27
        h = h &* 0x94D049BB133111EB
        h ^= h >> 31
        return h
    }

    static func unit(_ hash: UInt64) -> Float {
        Float(hash >> 40) / Float(1 << 24)
    }
}

// MARK: Video-to-cel import plan

/// Which frames to pull from a source clip so it becomes drawings on
/// twos, what to name the extracted PNGs, and where each drawing lands.
public struct TwoDVideoImportPlan: Codable, Equatable, Sendable {
    public struct Drawing: Codable, Equatable, Sendable {
        public var index: Int
        public var sourceTimeSeconds: Double
        public var sourceFrame: Int
        public var timelineFrame: Int
        public var holdFrames: Int
        public var fileName: String
    }

    public var sourceDurationSeconds: Double
    public var sourceFPS: Double
    public var timelineFPS: Double
    public var drawingFPS: Double
    public var startFrame: Int
    public var drawings: [Drawing]

    public var holdFrames: Int {
        max(1, Int((timelineFPS / drawingFPS).rounded()))
    }

    public var endFrame: Int {
        drawings.last.map { $0.timelineFrame + $0.holdFrames - 1 } ?? startFrame
    }

    public static func plan(
        sourceDurationSeconds: Double,
        sourceFPS: Double,
        timelineFPS: Double = 24,
        drawingFPS: Double = 12,
        startFrame: Int = 0,
        baseName: String = "frame"
    ) -> TwoDVideoImportPlan? {
        guard sourceDurationSeconds.isFinite, sourceDurationSeconds > 0,
              sourceFPS.isFinite, sourceFPS > 0,
              timelineFPS > 0, drawingFPS > 0, drawingFPS <= timelineFPS,
              startFrame >= 0 else { return nil }
        let drawingCount = max(1, Int((sourceDurationSeconds * drawingFPS).rounded()))
        let hold = max(1, Int((timelineFPS / drawingFPS).rounded()))
        let safeBase = baseName
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: "-")
        let base = safeBase.isEmpty ? "frame" : safeBase
        let drawings = (0..<drawingCount).map { index -> Drawing in
            // Sample the middle of each drawing's time slice so motion
            // blur at cut points is avoided.
            let time = min(
                sourceDurationSeconds - 0.001,
                (Double(index) + 0.5) / drawingFPS
            )
            return Drawing(
                index: index,
                sourceTimeSeconds: max(time, 0),
                sourceFrame: Int((time * sourceFPS).rounded()),
                timelineFrame: startFrame + index * hold,
                holdFrames: hold,
                fileName: String(format: "%@_%04d.png", base, index)
            )
        }
        return TwoDVideoImportPlan(
            sourceDurationSeconds: sourceDurationSeconds,
            sourceFPS: sourceFPS,
            timelineFPS: timelineFPS,
            drawingFPS: drawingFPS,
            startFrame: startFrame,
            drawings: drawings
        )
    }
}

// MARK: Production-sheet slicing

/// Geometry for slicing a production sheet (default: Dylan's 12-panel
/// 3 rows x 4 sheet with a header strip and per-panel frame labels)
/// into individual panel cels in reading order.
public struct TwoDSheetSlicing: Codable, Equatable, Sendable {
    public var columns: Int
    public var rows: Int
    /// Fraction of image width/height cropped from each edge.
    public var marginX: Double
    public var marginY: Double
    /// Fraction of image height taken by the title/header strip.
    public var headerFraction: Double
    /// Fraction of each cell taken by the frame label under the panel.
    public var labelFraction: Double
    /// Gutter between cells, as a fraction of cell size.
    public var gutterFraction: Double

    public init(
        columns: Int = 4,
        rows: Int = 3,
        marginX: Double = 0.02,
        marginY: Double = 0.02,
        headerFraction: Double = 0.09,
        labelFraction: Double = 0.16,
        gutterFraction: Double = 0.04
    ) {
        self.columns = columns
        self.rows = rows
        self.marginX = marginX
        self.marginY = marginY
        self.headerFraction = headerFraction
        self.labelFraction = labelFraction
        self.gutterFraction = gutterFraction
    }

    public var panelCount: Int { columns * rows }

    public var isValid: Bool {
        columns >= 1 && rows >= 1 && columns * rows <= 512
            && [marginX, marginY, headerFraction, labelFraction, gutterFraction]
                .allSatisfy { $0.isFinite && $0 >= 0 && $0 < 0.9 }
            && marginX * 2 < 1 && marginY * 2 + headerFraction < 1
    }

    public struct PanelRect: Codable, Equatable, Sendable {
        public var index: Int
        public var row: Int
        public var column: Int
        /// Normalized rect (0...1 of image size), origin top-left.
        public var x: Double
        public var y: Double
        public var width: Double
        public var height: Double

        public func pixelRect(imageWidth: Int, imageHeight: Int)
            -> (x: Int, y: Int, width: Int, height: Int) {
            let px = Int((x * Double(imageWidth)).rounded())
            let py = Int((y * Double(imageHeight)).rounded())
            let pw = max(1, Int((width * Double(imageWidth)).rounded()))
            let ph = max(1, Int((height * Double(imageHeight)).rounded()))
            return (
                min(max(px, 0), max(imageWidth - 1, 0)),
                min(max(py, 0), max(imageHeight - 1, 0)),
                min(pw, max(imageWidth - px, 1)),
                min(ph, max(imageHeight - py, 1))
            )
        }
    }

    public func panels() -> [PanelRect] {
        guard isValid else { return [] }
        let contentX = marginX
        let contentY = marginY + headerFraction
        let contentWidth = 1 - marginX * 2
        let contentHeight = 1 - marginY * 2 - headerFraction
        let cellWidth = contentWidth / Double(columns)
        let cellHeight = contentHeight / Double(rows)
        let gutterX = cellWidth * gutterFraction
        let gutterY = cellHeight * gutterFraction
        var result: [PanelRect] = []
        for row in 0..<rows {
            for column in 0..<columns {
                let cellX = contentX + Double(column) * cellWidth
                let cellY = contentY + Double(row) * cellHeight
                result.append(PanelRect(
                    index: row * columns + column,
                    row: row,
                    column: column,
                    x: cellX + gutterX / 2,
                    y: cellY + gutterY / 2,
                    width: cellWidth - gutterX,
                    height: (cellHeight - gutterY) * (1 - labelFraction)
                ))
            }
        }
        return result
    }

    public func panelFileNames(baseName: String = "panel") -> [String] {
        let safeBase = baseName
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: "-")
        let base = safeBase.isEmpty ? "panel" : safeBase
        return panels().map { String(format: "%@_%02d.png", base, $0.index + 1) }
    }
}

// MARK: Movie export plan

/// Frames to render for an MP4/PNG-sequence export of a 2D document.
public struct TwoDMovieExportPlan: Codable, Equatable, Sendable {
    public var frameNumbers: [Int]
    public var fps: Double
    public var width: Int
    public var height: Int
    public var fileNamePrefix: String

    public var durationSeconds: Double {
        fps > 0 ? Double(frameNumbers.count) / fps : 0
    }

    public func fileName(forFrame frame: Int) -> String {
        String(format: "%@_%06d.png", fileNamePrefix, frame)
    }

    public static func plan(
        document: TwoDAnimationDocument,
        startFrame: Int? = nil,
        endFrame: Int? = nil,
        width: Int? = nil,
        height: Int? = nil,
        fileNamePrefix: String = "frame"
    ) -> TwoDMovieExportPlan? {
        let start = startFrame ?? document.startFrame
        let end = endFrame ?? document.endFrame
        let outputWidth = width ?? document.width
        let outputHeight = height ?? document.height
        guard start >= document.startFrame, end <= document.endFrame, end >= start,
              end - start <= 1_000_000,
              outputWidth > 0, outputHeight > 0,
              outputWidth % 2 == 0, outputHeight % 2 == 0, // H.264 needs even
              outputWidth <= 16_384, outputHeight <= 16_384 else { return nil }
        return TwoDMovieExportPlan(
            frameNumbers: Array(start...end),
            fps: document.fps,
            width: outputWidth,
            height: outputHeight,
            fileNamePrefix: fileNamePrefix
        )
    }
}
