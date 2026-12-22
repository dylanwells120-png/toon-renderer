import XCTest
@testable import ToonCore

final class StyleTests: XCTestCase {
    func testDefaultSettingsAreClay() {
        let settings = RenderSettings()
        XCTAssertEqual(settings.mode, .clay)
        XCTAssertEqual(settings.clay, ClayStyle())
        XCTAssertEqual(settings.toon, ToonStyle())
        XCTAssertEqual(settings.lightDirection, settings.clay.lightDirection)
    }

    func testToonStyleIsKeptAsSwitchableMode() {
        let settings = RenderSettings(mode: .toon)
        XCTAssertEqual(settings.mode, .toon)
        XCTAssertEqual(settings.lightDirection, settings.toon.lightDirection)
        XCTAssertEqual(RenderStyle(rawValue: "toon"), .toon)
        XCTAssertEqual(RenderStyle(rawValue: "clay"), .clay)
        XCTAssertNil(RenderStyle(rawValue: "pixel"))
        XCTAssertEqual(Set(RenderStyle.allCases), [.clay, .toon, .realistic, .film])
    }

    func testClayDefaultsFollowTheFilmMaterial() {
        let clay = ClayStyle()
        // MAT_Sakerton_Clay: roughness 0.62, subsurface weight 0.12,
        // specular IOR level 0.35, Wave rings scale 42, Noise scale 18,
        // bump strength 0.14.
        XCTAssertEqual(clay.roughnessScale, 1.0, accuracy: 1e-6)
        XCTAssertEqual(clay.subsurfaceWeight, 0.12, accuracy: 1e-6)
        XCTAssertEqual(clay.specular, 0.35, accuracy: 1e-6)
        XCTAssertEqual(clay.fingerprintScale, 42.0, accuracy: 1e-6)
        XCTAssertEqual(clay.toolMarkScale, 18.0, accuracy: 1e-6)
        XCTAssertEqual(clay.bumpStrength, 0.14, accuracy: 1e-6)
        // Warm 2700K key, cool dusk fill, soft shadows, shallow depth of field.
        XCTAssertGreaterThan(clay.keyColor.x, clay.keyColor.z)
        XCTAssertGreaterThan(clay.skyColor.z, clay.skyColor.x)
        XCTAssertGreaterThan(clay.shadowStrength, 0)
        XCTAssertGreaterThan(clay.dofMaxRadius, 0)
        XCTAssertEqual(clay.lightDirection.length, 1, accuracy: 1e-5)
    }

    func testLightDirectionIsNormalized() {
        let clay = ClayStyle(lightDirection: Vec3(0, 2, 0))
        XCTAssertEqual(clay.lightDirection.length, 1, accuracy: 1e-5)
        XCTAssertEqual(clay.lightDirection.y, 1, accuracy: 1e-5)
        let toon = ToonStyle(lightDirection: Vec3(3, 4, 0))
        XCTAssertEqual(toon.lightDirection.length, 1, accuracy: 1e-5)
        XCTAssertEqual(toon.lightDirection.x, 0.6, accuracy: 1e-5)
    }
}
