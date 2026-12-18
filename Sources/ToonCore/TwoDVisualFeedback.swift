import Foundation

// MARK: - Visual feedback loop (FreeMilk review, 0.25.0)
//
// Core math/models for: MCP preview/contact-sheet planning, image-aware
// continuity checks, the production reference library, alpha mask
// compositing for layer passes, and safer API-key source resolution.
// Platform rendering (CoreGraphics) and Keychain live in ToonMetal /
// the app; everything here is deterministic and Linux-tested.

// MARK: Preview planning

public enum TwoDPreviewPlan {
    /// Frames to render: explicit frame, or start...end stepping by
    /// `every` (default: whole range on twos for contact sheets).
    public static func frames(
        document: TwoDAnimationDocument,
        frame: Int?, startFrame: Int?, endFrame: Int?, every: Int?
    ) -> [Int] {
        if let frame {
            return [min(max(frame, document.startFrame), document.endFrame)]
        }
        let start = min(max(startFrame ?? document.startFrame, document.startFrame),
                        document.endFrame)
        let end = min(max(endFrame ?? document.endFrame, start), document.endFrame)
        let step = max(1, every ?? 2)
        var result: [Int] = []
        var f = start
        while f <= end, result.count < 96 {
            result.append(f)
            f += step
        }
        if result.last != end, result.count < 96 { result.append(end) }
        return result
    }

    /// Contact-sheet grid: near-square, capped columns.
    public static func grid(count: Int, columns: Int?) -> (columns: Int, rows: Int) {
        let n = max(1, count)
        let cols = min(max(1, columns ?? Int(ceil(sqrt(Double(n))))), n, 8)
        return (cols, Int(ceil(Double(n) / Double(cols))))
    }
}

// MARK: Production reference library

public enum ProductionReferenceKind: String, Codable, Sendable, CaseIterable {
    case turnaround, expression, pose, costume, environment, prop, style
    public var displayName: String { rawValue.capitalized }
}

/// One persistent production reference: a turnaround / expression /
/// pose / costume / environment sheet (image file, document-relative
/// when possible) plus the lock note that must travel with it into
/// generation briefs. References auto-include in Copilot packages
/// when their tags match the request (character/action/description).
public struct ProductionReference: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var kind: ProductionReferenceKind
    public var tags: [String]
    public var lockNote: String
    /// Image path (document-relative preferred); nil = text-only lock.
    public var filePath: String?

    public init(id: UUID = UUID(), name: String,
                kind: ProductionReferenceKind = .turnaround,
                tags: [String] = [], lockNote: String = "",
                filePath: String? = nil) {
        self.id = id; self.name = name; self.kind = kind
        self.tags = Self.normalize(tags); self.lockNote = lockNote
        self.filePath = filePath
    }

    public static func normalize(_ tags: [String]) -> [String] {
        var seen = Set<String>(); var out: [String] = []
        for tag in tags {
            let t = tag.lowercased().trimmingCharacters(in: .whitespaces)
            if !t.isEmpty, seen.insert(t).inserted { out.append(t) }
        }
        return out
    }

    /// Matches when any tag appears in the query terms, or the
    /// reference is tagged "always".
    public func matches(terms: [String]) -> Bool {
        if tags.contains("always") { return true }
        let query = Set(Self.normalize(terms))
        return tags.contains { query.contains($0) }
    }

    public var briefLine: String {
        var line = "- \(name) (\(kind.displayName))"
        if let filePath { line += " — references/\((filePath as NSString).lastPathComponent)" }
        if !lockNote.isEmpty { line += ": \(lockNote)" }
        return line
    }

    /// Glass Lung lock entries seeded into the template / new scenes.
    public static var glassLungDefaults: [ProductionReference] {
        [
            .init(name: "Kai turnaround + costume lock", kind: .turnaround,
                  tags: ["kai", "always"],
                  lockNote: "Short messy dark black hair (never white/silver), olive work jacket, white tee, blue jeans. Match the color concept board."),
            .init(name: "Mara turnaround + costume lock", kind: .turnaround,
                  tags: ["mara"],
                  lockNote: "Short dark bob, maroon/burgundy suit in color work."),
            .init(name: "Kai expression sheet", kind: .expression,
                  tags: ["kai", "expression", "close-up", "closeup"],
                  lockNote: "Mirror rule: reflection only lags in timing, exact same expression, no independent smile."),
            .init(name: "Neo-Veridia environment lock", kind: .environment,
                  tags: ["environment", "background", "city", "always"],
                  lockNote: "2120 brutalist concrete, smog, sodium-amber / bruised-slate / teal-grey, red accents."),
        ]
    }
}

extension Array where Element == ProductionReference {
    public func matching(terms: [String]) -> [ProductionReference] {
        filter { $0.matches(terms: terms) }
    }
}

// MARK: Continuity checks (image-aware Director Check)

public struct TwoDFrameStats: Equatable, Sendable {
    public var frame: Int
    public var meanR: Double, meanG: Double, meanB: Double
    public var luminance: Double, luminanceStdDev: Double
    /// Quantized color histogram (4 bits/channel), normalized.
    public var palette: [Int: Double]
    /// Fraction of pixels that are strong edges (silhouette proxy).
    public var edgeDensity: Double
    /// Fraction of pixels with alpha > 16.
    public var coverage: Double
    /// Centroid of non-background pixels, normalized 0...1.
    public var centroidX: Double, centroidY: Double
    /// Mean color of the four corners (background proxy).
    public var backgroundR: Double, backgroundG: Double, backgroundB: Double

    public static func measure(frame: Int, buffer: TwoDRGBABuffer) -> TwoDFrameStats? {
        guard buffer.isValid, buffer.width > 2, buffer.height > 2 else { return nil }
        let w = buffer.width, h = buffer.height, px = buffer.pixels
        var sumR = 0.0, sumG = 0.0, sumB = 0.0, sumL = 0.0, sumL2 = 0.0
        var palette: [Int: Double] = [:]
        var opaque = 0
        // Background proxy first (corners), for centroid masking.
        func pixel(_ x: Int, _ y: Int) -> (Double, Double, Double, Double) {
            let i = (y * w + x) * 4
            return (Double(px[i]), Double(px[i + 1]), Double(px[i + 2]), Double(px[i + 3]))
        }
        let corners = [pixel(0, 0), pixel(w - 1, 0), pixel(0, h - 1), pixel(w - 1, h - 1)]
        let bgR = corners.map(\.0).reduce(0, +) / 4
        let bgG = corners.map(\.1).reduce(0, +) / 4
        let bgB = corners.map(\.2).reduce(0, +) / 4
        var cx = 0.0, cy = 0.0, cw = 0.0
        var edges = 0, edgeSamples = 0
        for y in 0..<h {
            for x in 0..<w {
                let (r, g, b, a) = pixel(x, y)
                sumR += r; sumG += g; sumB += b
                let lum = 0.299 * r + 0.587 * g + 0.114 * b
                sumL += lum; sumL2 += lum * lum
                if a > 16 {
                    opaque += 1
                    let key = (Int(r) >> 4) << 8 | (Int(g) >> 4) << 4 | (Int(b) >> 4)
                    palette[key, default: 0] += 1
                }
                let distBG = abs(r - bgR) + abs(g - bgG) + abs(b - bgB)
                if distBG > 60, a > 16 {
                    cx += Double(x); cy += Double(y); cw += 1
                }
                if x + 1 < w {
                    let (r2, g2, b2, _) = pixel(x + 1, y)
                    if abs(r - r2) + abs(g - g2) + abs(b - b2) > 90 { edges += 1 }
                    edgeSamples += 1
                }
            }
        }
        let n = Double(w * h)
        let meanL = sumL / n
        let variance = max(0, sumL2 / n - meanL * meanL)
        if opaque > 0 {
            for key in palette.keys { palette[key]! /= Double(opaque) }
        }
        return TwoDFrameStats(
            frame: frame, meanR: sumR / n, meanG: sumG / n, meanB: sumB / n,
            luminance: meanL, luminanceStdDev: sqrt(variance), palette: palette,
            edgeDensity: edgeSamples > 0 ? Double(edges) / Double(edgeSamples) : 0,
            coverage: Double(opaque) / n,
            centroidX: cw > 0 ? (cx / cw) / Double(w) : 0.5,
            centroidY: cw > 0 ? (cy / cw) / Double(h) : 0.5,
            backgroundR: bgR, backgroundG: bgG, backgroundB: bgB)
    }
}

public enum TwoDContinuityCheck {
    public struct Thresholds: Sendable {
        public var paletteDistance = 0.45
        public var luminanceJump = 28.0
        public var edgeChangeRatio = 0.55
        public var centroidJump = 0.18
        public var backgroundJump = 70.0
        public init() {}
    }

    public struct Warning: Equatable, Sendable {
        public var kind: String
        public var fromFrame: Int, toFrame: Int
        public var message: String
        public var value: Double
    }

    /// Histogram intersection distance 0 (identical) ... 1 (disjoint).
    public static func paletteDistance(_ a: TwoDFrameStats, _ b: TwoDFrameStats) -> Double {
        var intersection = 0.0
        for (key, value) in a.palette {
            intersection += min(value, b.palette[key] ?? 0)
        }
        return 1 - intersection
    }

    public static func analyze(
        _ stats: [TwoDFrameStats], thresholds: Thresholds = .init()
    ) -> [Warning] {
        let sorted = stats.sorted { $0.frame < $1.frame }
        var warnings: [Warning] = []
        for (a, b) in zip(sorted, sorted.dropFirst()) {
            let pal = paletteDistance(a, b)
            if pal > thresholds.paletteDistance {
                warnings.append(.init(
                    kind: "palette-drift", fromFrame: a.frame, toFrame: b.frame,
                    message: "Palette shifts hard between frames \(a.frame) and \(b.frame) — check character/costume colors did not drift.",
                    value: pal))
            }
            let lum = abs(a.luminance - b.luminance)
            if lum > thresholds.luminanceJump {
                warnings.append(.init(
                    kind: "luminance-flicker", fromFrame: a.frame, toFrame: b.frame,
                    message: "Brightness jumps \(Int(lum)) levels between frames \(a.frame) and \(b.frame) — background flicker or a lighting pop.",
                    value: lum))
            }
            let edgeBase = max(a.edgeDensity, 0.001)
            let edgeRatio = abs(a.edgeDensity - b.edgeDensity) / edgeBase
            if edgeRatio > thresholds.edgeChangeRatio {
                warnings.append(.init(
                    kind: "silhouette-jump", fromFrame: a.frame, toFrame: b.frame,
                    message: "Silhouette/line density changes \(Int(edgeRatio * 100))% between frames \(a.frame) and \(b.frame) — a pose or design jump may read as a pop.",
                    value: edgeRatio))
            }
            let centroid = hypot(a.centroidX - b.centroidX, a.centroidY - b.centroidY)
            if centroid > thresholds.centroidJump {
                warnings.append(.init(
                    kind: "framing-jump", fromFrame: a.frame, toFrame: b.frame,
                    message: "Subject framing jumps between frames \(a.frame) and \(b.frame) — check camera/character position continuity.",
                    value: centroid))
            }
            let bg = abs(a.backgroundR - b.backgroundR)
                + abs(a.backgroundG - b.backgroundG)
                + abs(a.backgroundB - b.backgroundB)
            if bg > thresholds.backgroundJump {
                warnings.append(.init(
                    kind: "background-change", fromFrame: a.frame, toFrame: b.frame,
                    message: "Background color changes between frames \(a.frame) and \(b.frame) — plate swap or grade inconsistency.",
                    value: bg))
            }
        }
        return warnings
    }

    /// Director Check suggestions from continuity warnings.
    public static func suggestions(_ warnings: [Warning]) -> [DirectorCheck.Suggestion] {
        warnings.prefix(12).map {
            .init(id: "continuity-\($0.kind)-\($0.fromFrame)-\($0.toFrame)",
                  severity: .warning,
                  title: "Continuity: \($0.kind.replacingOccurrences(of: "-", with: " ")) at frame \($0.toFrame)",
                  detail: $0.message)
        }
    }
}

// MARK: Alpha masks / layer passes

extension TwoDRGBABuffer {
    /// Multiply this buffer's alpha by the mask buffer's alpha
    /// (mask-from-alpha). Premultiplied pixels scale together.
    public func applyingAlphaMask(
        _ mask: TwoDRGBABuffer, invert: Bool = false
    ) -> TwoDRGBABuffer? {
        guard isValid, mask.isValid, width == mask.width, height == mask.height
        else { return nil }
        var out = pixels
        for i in stride(from: 0, to: pixels.count, by: 4) {
            var m = Double(mask.pixels[i + 3]) / 255
            if invert { m = 1 - m }
            for c in 0..<4 {
                out[i + c] = UInt8((Double(pixels[i + c]) * m).rounded())
            }
        }
        return TwoDRGBABuffer(width: width, height: height, pixels: out)
    }

    /// Source-over composite of `top` onto self (premultiplied).
    public func compositedOver(_ top: TwoDRGBABuffer) -> TwoDRGBABuffer? {
        guard isValid, top.isValid, width == top.width, height == top.height
        else { return nil }
        var out = pixels
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let ta = Double(top.pixels[i + 3]) / 255
            for c in 0..<4 {
                out[i + c] = UInt8(min(255,
                    Double(top.pixels[i + c]) + Double(pixels[i + c]) * (1 - ta)))
            }
        }
        return TwoDRGBABuffer(width: width, height: height, pixels: out)
    }

    public var alphaCoverage: Double {
        guard isValid else { return 0 }
        var opaque = 0
        for i in stride(from: 3, to: pixels.count, by: 4) where pixels[i] > 16 {
            opaque += 1
        }
        return Double(opaque) / Double(width * height)
    }
}

public enum TwoDLayerPassPlan {
    public static func fileName(layerName: String, frame: Int) -> String {
        let safe = layerName.lowercased().map {
            $0.isLetter || $0.isNumber ? $0 : "-"
        }
        let slug = String(safe).split(separator: "-").joined(separator: "-")
        return "\(slug.isEmpty ? "layer" : slug)-f\(String(format: "%04d", frame)).png"
    }
}

// MARK: Safer API-key handling

public enum CopilotKeySource: String, Sendable {
    case environment, keychain, argument, none
}

public enum CopilotKeyPolicy {
    public static let deprecationWarning =
        "api_key passed in a tool call is deprecated: MCP clients may retain it in history. "
        + "Set the provider key in the MCP server environment or save it in the Copilot panel (macOS Keychain) instead. "
        + "The key was used for this call only and was not logged or stored."

    /// Resolution order: environment > Keychain > tool argument.
    /// Returns the key (never log it), its source, and a warning when
    /// the deprecated argument path was used.
    public static func resolve(
        environment: String?, keychain: String?, argument: String?
    ) -> (key: String?, source: CopilotKeySource, warning: String?) {
        func clean(_ s: String?) -> String? {
            let t = s?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return t.isEmpty ? nil : t
        }
        if let key = clean(environment) { return (key, .environment, nil) }
        if let key = clean(keychain) { return (key, .keychain, nil) }
        if let key = clean(argument) { return (key, .argument, deprecationWarning) }
        return (nil, .none, nil)
    }

    /// Redact anything key-shaped from text before it is logged or
    /// returned: long token runs and known key prefixes.
    public static func redact(_ text: String, secrets: [String] = []) -> String {
        var out = text
        for secret in secrets where secret.count >= 8 {
            out = out.replacingOccurrences(of: secret, with: "[redacted]")
        }
        // Bearer tokens and long opaque runs.
        let patterns = [
            #"(?i)(bearer\s+)[A-Za-z0-9._\-]{8,}"#,
            #"(?i)(x-goog-api-key[:=]\s*)[^\s]+"#,
            #"\b(sk|AIza)[A-Za-z0-9._\-]{12,}\b"#,
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern) {
                out = regex.stringByReplacingMatches(
                    in: out, range: NSRange(out.startIndex..., in: out),
                    withTemplate: "$1[redacted]")
            }
        }
        return out
    }
}
