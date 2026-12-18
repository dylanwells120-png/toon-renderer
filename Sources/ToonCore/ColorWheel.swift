import Foundation

// MARK: - Color wheel model
//
// Pure color math for the 2D drawing color picker: HSV <-> RGBA, hex
// parsing/formatting, hue-ring geometry, and a small preferences store for
// the active color and recent swatches. Platform-independent and unit-tested.

/// Hue (0..<360), saturation (0...1), value (0...1), alpha (0...1).
public struct ColorWheelHSV: Equatable, Sendable {
    public var hue: Float
    public var saturation: Float
    public var value: Float
    public var alpha: Float

    public init(hue: Float, saturation: Float, value: Float, alpha: Float = 1) {
        self.hue = ColorWheelHSV.normalizedHue(hue)
        self.saturation = ColorWheelHSV.clamp01(saturation)
        self.value = ColorWheelHSV.clamp01(value)
        self.alpha = ColorWheelHSV.clamp01(alpha)
    }

    public init(rgba: Vec4) {
        let r = ColorWheelHSV.clamp01(rgba.x)
        let g = ColorWheelHSV.clamp01(rgba.y)
        let b = ColorWheelHSV.clamp01(rgba.z)
        let maxC = max(r, max(g, b))
        let minC = min(r, min(g, b))
        let delta = maxC - minC
        var hue: Float = 0
        if delta > 1e-6 {
            if maxC == r {
                hue = 60 * (((g - b) / delta).truncatingRemainder(dividingBy: 6))
            } else if maxC == g {
                hue = 60 * ((b - r) / delta + 2)
            } else {
                hue = 60 * ((r - g) / delta + 4)
            }
            if hue < 0 { hue += 360 }
        }
        self.hue = ColorWheelHSV.normalizedHue(hue)
        self.saturation = maxC > 1e-6 ? delta / maxC : 0
        self.value = maxC
        self.alpha = ColorWheelHSV.clamp01(rgba.w)
    }

    /// RGBA with sRGB components in 0...1.
    public var rgba: Vec4 {
        let h = ColorWheelHSV.normalizedHue(hue)
        let c = value * saturation
        let hp = h / 60
        let x = c * (1 - abs(hp.truncatingRemainder(dividingBy: 2) - 1))
        var r: Float = 0
        var g: Float = 0
        var b: Float = 0
        switch hp {
        case 0..<1: (r, g, b) = (c, x, 0)
        case 1..<2: (r, g, b) = (x, c, 0)
        case 2..<3: (r, g, b) = (0, c, x)
        case 3..<4: (r, g, b) = (0, x, c)
        case 4..<5: (r, g, b) = (x, 0, c)
        default: (r, g, b) = (c, 0, x)
        }
        let m = value - c
        return Vec4(
            ColorWheelHSV.clamp01(r + m),
            ColorWheelHSV.clamp01(g + m),
            ColorWheelHSV.clamp01(b + m),
            ColorWheelHSV.clamp01(alpha))
    }

    /// Uppercase `#RRGGBB` (alpha ignored).
    public var hexString: String { ColorWheelFormat.hex(rgba, includeAlpha: false) }
    /// Uppercase `#RRGGBBAA`.
    public var hexWithAlpha: String { ColorWheelFormat.hex(rgba, includeAlpha: true) }

    /// Hue in degrees mapped into 0..<360.
    public static func normalizedHue(_ raw: Float) -> Float {
        guard raw.isFinite else { return 0 }
        let wrapped = raw.truncatingRemainder(dividingBy: 360)
        return wrapped < 0 ? wrapped + 360 : wrapped
    }

    public static func clamp01(_ raw: Float) -> Float {
        guard raw.isFinite else { return 0 }
        return min(max(raw, 0), 1)
    }
}

/// Parsing and formatting helpers for the picker's numeric fields.
public enum ColorWheelFormat {
    /// Parses `#RGB`, `RGB`, `#RRGGBB`, `RRGGBB`, `#RRGGBBAA` or `RRGGBBAA`.
    /// Alpha is 1 for 3/6-digit forms. Returns nil for invalid input.
    public static func parseHex(_ raw: String) -> Vec4? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.allSatisfy({ $0.isHexDigit }) else { return nil }
        let chars = Array(text)
        func byte(_ high: Character, _ low: Character) -> Float? {
            guard let value = UInt8(String([high, low]), radix: 16) else { return nil }
            return Float(value) / 255
        }
        switch chars.count {
        case 3:
            guard let r = byte(chars[0], chars[0]),
                  let g = byte(chars[1], chars[1]),
                  let b = byte(chars[2], chars[2]) else { return nil }
            return Vec4(r, g, b, 1)
        case 6:
            guard let r = byte(chars[0], chars[1]),
                  let g = byte(chars[2], chars[3]),
                  let b = byte(chars[4], chars[5]) else { return nil }
            return Vec4(r, g, b, 1)
        case 8:
            guard let r = byte(chars[0], chars[1]),
                  let g = byte(chars[2], chars[3]),
                  let b = byte(chars[4], chars[5]),
                  let a = byte(chars[6], chars[7]) else { return nil }
            return Vec4(r, g, b, a)
        default:
            return nil
        }
    }

    /// Uppercase `#RRGGBB` or `#RRGGBBAA`.
    public static func hex(_ rgba: Vec4, includeAlpha: Bool = false) -> String {
        func channel(_ value: Float) -> Int {
            Int((min(max(value, 0), 1) * 255).rounded())
        }
        let base = String(
            format: "#%02X%02X%02X",
            channel(rgba.x), channel(rgba.y), channel(rgba.z))
        return includeAlpha ? base + String(format: "%02X", channel(rgba.w)) : base
    }

    /// 0...255 integer channel value.
    public static func byte(fromUnit value: Float) -> Int {
        Int((min(max(value.isFinite ? value : 0, 0), 1) * 255).rounded())
    }

    /// Unit 0...1 channel value from 0...255 text. Nil when not a valid byte.
    public static func unit(fromByteText raw: String) -> Float? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Int(trimmed), (0...255).contains(value) else { return nil }
        return Float(value) / 255
    }
}

/// Hue-ring geometry shared by the picker view and its tests. Angles are
/// degrees with 0 at +x and increasing clockwise in view coordinates (y down).
public enum ColorWheelGeometry {
    public static func hue(forAngleDegrees angle: Float) -> Float {
        ColorWheelHSV.normalizedHue(angle)
    }

    public static func angleDegrees(x: Float, y: Float) -> Float {
        guard x != 0 || y != 0 else { return 0 }
        var degrees = atan2(y, x) * 180 / .pi
        if degrees < 0 { degrees += 360 }
        return degrees
    }

    public static func ringPoint(hue: Float, radius: Float) -> (x: Float, y: Float) {
        let radians = ColorWheelHSV.normalizedHue(hue) * .pi / 180
        return (cos(radians) * radius, sin(radians) * radius)
    }

    /// Saturation/value for a point inside the square (normalized 0...1
    /// coordinates with (0,0) at the top-left). Top = value 1, left = white.
    public static func saturationValue(x: Float, y: Float) -> (saturation: Float, value: Float) {
        let s = ColorWheelHSV.clamp01(x)
        let v = 1 - ColorWheelHSV.clamp01(y)
        return (s, v)
    }
}

/// Active 2D drawing color and the user's recent color swatches, persisted
/// in preferences (UserDefaults) so they survive across projects and launches.
public struct ColorWheelPreferences: Codable, Equatable, Sendable {
    public static let maxSwatches = 8
    public static let defaultsKey = "toonstudio.twoD.colorWheel"

    /// Active color as `#RRGGBBAA`.
    public var activeHex: String
    /// Most recently added swatches first, each `#RRGGBBAA`.
    public var swatches: [String]

    public init(activeHex: String = "#000000FF", swatches: [String] = []) {
        self.activeHex = activeHex.uppercased()
        self.swatches = swatches.map { $0.uppercased() }
    }

    public var activeColor: Vec4 {
        ColorWheelFormat.parseHex(activeHex) ?? Vec4(0, 0, 0, 1)
    }

    public var swatchColors: [Vec4] {
        swatches.compactMap { ColorWheelFormat.parseHex($0) }
    }

    public mutating func setActive(_ rgba: Vec4) {
        activeHex = ColorWheelFormat.hex(rgba, includeAlpha: true)
    }

    /// Adds a color to the front of the swatch list (deduplicated, capped).
    /// Returns false when the color was already the newest swatch.
    @discardableResult
    public mutating func addSwatch(_ rgba: Vec4) -> Bool {
        let hex = ColorWheelFormat.hex(rgba, includeAlpha: true)
        if swatches.first == hex { return false }
        swatches.removeAll { $0 == hex }
        swatches.insert(hex, at: 0)
        if swatches.count > Self.maxSwatches {
            swatches.removeLast(swatches.count - Self.maxSwatches)
        }
        return true
    }

    public static func load(from defaults: UserDefaults = .standard) -> ColorWheelPreferences {
        guard let data = defaults.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode(ColorWheelPreferences.self, from: data)
        else { return ColorWheelPreferences() }
        var cleaned = decoded
        if ColorWheelFormat.parseHex(cleaned.activeHex) == nil {
            cleaned.activeHex = "#000000FF"
        }
        cleaned.swatches = cleaned.swatches
            .filter { ColorWheelFormat.parseHex($0) != nil }
            .prefix(maxSwatches)
            .map { $0.uppercased() }
        return cleaned
    }

    public func save(to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
    }
}
