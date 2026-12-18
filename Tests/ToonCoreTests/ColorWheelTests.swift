import XCTest
@testable import ToonCore

final class ColorWheelTests: XCTestCase {
    func testHSVRoundTripsPureHues() {
        let cases: [(Float, Vec4)] = [
            (0, Vec4(1, 0, 0, 1)),
            (60, Vec4(1, 1, 0, 1)),
            (120, Vec4(0, 1, 0, 1)),
            (180, Vec4(0, 1, 1, 1)),
            (240, Vec4(0, 0, 1, 1)),
            (300, Vec4(1, 0, 1, 1)),
        ]
        for (hue, expected) in cases {
            let hsv = ColorWheelHSV(rgba: expected)
            XCTAssertEqual(hsv.hue, hue, accuracy: 0.01)
            XCTAssertEqual(hsv.saturation, 1, accuracy: 0.001)
            XCTAssertEqual(hsv.value, 1, accuracy: 0.001)
            let back = hsv.rgba
            XCTAssertEqual(back.x, expected.x, accuracy: 0.001)
            XCTAssertEqual(back.y, expected.y, accuracy: 0.001)
            XCTAssertEqual(back.z, expected.z, accuracy: 0.001)
            XCTAssertEqual(back.w, 1, accuracy: 0.001)
        }
    }

    func testHSVRoundTripsArbitraryColorWithAlpha() {
        let original = Vec4(0.35, 0.62, 0.81, 0.4)
        let hsv = ColorWheelHSV(rgba: original)
        XCTAssertEqual(hsv.alpha, 0.4, accuracy: 0.001)
        let back = hsv.rgba
        XCTAssertEqual(back.x, original.x, accuracy: 0.001)
        XCTAssertEqual(back.y, original.y, accuracy: 0.001)
        XCTAssertEqual(back.z, original.z, accuracy: 0.001)
        XCTAssertEqual(back.w, 0.4, accuracy: 0.001)
    }

    func testGrayAndBlackHaveZeroSaturation() {
        let gray = ColorWheelHSV(rgba: Vec4(0.5, 0.5, 0.5, 1))
        XCTAssertEqual(gray.saturation, 0, accuracy: 0.0001)
        XCTAssertEqual(gray.value, 0.5, accuracy: 0.0001)
        XCTAssertEqual(gray.hue, 0, accuracy: 0.0001)
        let black = ColorWheelHSV(rgba: Vec4(0, 0, 0, 1))
        XCTAssertEqual(black.value, 0, accuracy: 0.0001)
        // HSV with saturation 0 ignores hue and returns a neutral gray.
        let neutral = ColorWheelHSV(hue: 200, saturation: 0, value: 0.75).rgba
        XCTAssertEqual(neutral.x, 0.75, accuracy: 0.001)
        XCTAssertEqual(neutral.y, 0.75, accuracy: 0.001)
        XCTAssertEqual(neutral.z, 0.75, accuracy: 0.001)
    }

    func testHueWrapsNegativeAndOverflow() {
        XCTAssertEqual(ColorWheelHSV.normalizedHue(-30), 330, accuracy: 0.001)
        XCTAssertEqual(ColorWheelHSV.normalizedHue(720), 0, accuracy: 0.001)
        XCTAssertEqual(ColorWheelHSV.normalizedHue(361), 1, accuracy: 0.001)
        let hsv = ColorWheelHSV(hue: 359, saturation: 1, value: 1)
        let back = ColorWheelHSV(rgba: hsv.rgba)
        XCTAssertEqual(back.hue, 359, accuracy: 0.5)
    }

    func testHexParseFormats() {
        XCTAssertEqual(ColorWheelFormat.parseHex("#FF8000"), Vec4(1, 128.0 / 255, 0, 1))
        XCTAssertEqual(ColorWheelFormat.parseHex("ff8000"), Vec4(1, 128.0 / 255, 0, 1))
        XCTAssertEqual(ColorWheelFormat.parseHex("#f80"), Vec4(1, 136.0 / 255, 0, 1))
        let withAlpha = ColorWheelFormat.parseHex("#11223380")
        XCTAssertNotNil(withAlpha)
        XCTAssertEqual(withAlpha?.x ?? -1, 17.0 / 255, accuracy: 0.0001)
        XCTAssertEqual(withAlpha?.w ?? -1, 128.0 / 255, accuracy: 0.0001)
        XCTAssertNil(ColorWheelFormat.parseHex("#12"))
        XCTAssertNil(ColorWheelFormat.parseHex("#GGGGGG"))
        XCTAssertNil(ColorWheelFormat.parseHex(""))
        XCTAssertNil(ColorWheelFormat.parseHex("#12345"))
    }

    func testHexFormatting() {
        XCTAssertEqual(ColorWheelFormat.hex(Vec4(1, 0, 0.5, 1)), "#FF0080")
        XCTAssertEqual(ColorWheelFormat.hex(Vec4(0, 0, 0, 1)), "#000000")
        XCTAssertEqual(ColorWheelFormat.hex(Vec4(0, 0, 0, 1), includeAlpha: true), "#000000FF")
        XCTAssertEqual(ColorWheelFormat.hex(Vec4(0.35, 0.62, 0.81, 0.4)), "#599ECF")
    }

    func testByteHelpers() {
        XCTAssertEqual(ColorWheelFormat.byte(fromUnit: 1), 255)
        XCTAssertEqual(ColorWheelFormat.byte(fromUnit: 0.5), 128)
        XCTAssertEqual(ColorWheelFormat.unit(fromByteText: "255"), 1)
        XCTAssertNil(ColorWheelFormat.unit(fromByteText: "256"))
        XCTAssertNil(ColorWheelFormat.unit(fromByteText: "-1"))
        XCTAssertNil(ColorWheelFormat.unit(fromByteText: "abc"))
    }

    func testGeometryMapsAnglesToHues() {
        XCTAssertEqual(ColorWheelGeometry.angleDegrees(x: 1, y: 0), 0, accuracy: 0.001)
        XCTAssertEqual(ColorWheelGeometry.angleDegrees(x: 0, y: 1), 90, accuracy: 0.001)
        XCTAssertEqual(ColorWheelGeometry.angleDegrees(x: -1, y: 0), 180, accuracy: 0.001)
        XCTAssertEqual(ColorWheelGeometry.angleDegrees(x: 0, y: -1), 270, accuracy: 0.001)
        let point = ColorWheelGeometry.ringPoint(hue: 90, radius: 10)
        XCTAssertEqual(point.x, 0, accuracy: 0.001)
        XCTAssertEqual(point.y, 10, accuracy: 0.001)
        let sv = ColorWheelGeometry.saturationValue(x: 0, y: 0)
        XCTAssertEqual(sv.saturation, 0)
        XCTAssertEqual(sv.value, 1)
        let sv2 = ColorWheelGeometry.saturationValue(x: 1, y: 1)
        XCTAssertEqual(sv2.saturation, 1)
        XCTAssertEqual(sv2.value, 0)
    }

    func testPreferencesPersistActiveColorAndSwatches() throws {
        let suite = "ColorWheelTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        var prefs = ColorWheelPreferences.load(from: defaults)
        XCTAssertEqual(prefs.activeHex, "#000000FF")
        XCTAssertTrue(prefs.swatches.isEmpty)

        prefs.setActive(Vec4(1, 0, 0, 0.5))
        XCTAssertEqual(prefs.activeHex, "#FF000080")
        XCTAssertEqual(prefs.activeColor.x, 1, accuracy: 0.001)
        XCTAssertEqual(prefs.activeColor.w, 128.0 / 255, accuracy: 0.001)

        XCTAssertTrue(prefs.addSwatch(Vec4(1, 0, 0, 1)))
        XCTAssertTrue(prefs.addSwatch(Vec4(0, 1, 0, 1)))
        XCTAssertFalse(prefs.addSwatch(Vec4(0, 1, 0, 1)))
        XCTAssertEqual(prefs.swatches.count, 2)
        // Newest first.
        XCTAssertEqual(prefs.swatches.first, "#00FF00FF")
        // Re-adding an older color moves it to the front.
        XCTAssertTrue(prefs.addSwatch(Vec4(1, 0, 0, 1)))
        XCTAssertEqual(prefs.swatches, ["#FF0000FF", "#00FF00FF"])

        for index in 0..<20 {
            prefs.addSwatch(Vec4(Float(index) / 20, 0.2, 0.2, 1))
        }
        XCTAssertEqual(prefs.swatches.count, ColorWheelPreferences.maxSwatches)

        prefs.save(to: defaults)
        let loaded = ColorWheelPreferences.load(from: defaults)
        XCTAssertEqual(loaded, prefs)
        XCTAssertEqual(loaded.activeHex, "#FF000080")
        XCTAssertEqual(loaded.swatchColors.count, ColorWheelPreferences.maxSwatches)
    }

    func testPreferencesDropInvalidStoredHex() throws {
        let suite = "ColorWheelTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let raw = ColorWheelPreferences(
            activeHex: "not-a-color",
            swatches: ["#FF0000FF", "nope", "#00FF0080"])
        raw.save(to: defaults)
        let loaded = ColorWheelPreferences.load(from: defaults)
        XCTAssertEqual(loaded.activeHex, "#000000FF")
        XCTAssertEqual(loaded.swatches, ["#FF0000FF", "#00FF0080"])
    }
}
