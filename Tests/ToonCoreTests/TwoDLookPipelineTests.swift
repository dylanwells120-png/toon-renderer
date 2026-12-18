import XCTest
@testable import ToonCore

final class TwoDLookPipelineTests: XCTestCase {

    // MARK: Palette + paint

    func testGlassLungPaletteNamesAndHex() throws {
        XCTAssertEqual(GlassLungPalette.color(named: "teal-grey")?.hex, "#2E5A5E")
        XCTAssertEqual(GlassLungPalette.color(named: "glasslung:sodium amber")?.hex, "#D99A3D")
        XCTAssertEqual(GlassLungPalette.color(named: "KAI_HAIR")?.hex, "#14100E")
        XCTAssertEqual(GlassLungPalette.color(named: "mara-maroon")?.hex, "#5E2430")
        XCTAssertNil(GlassLungPalette.color(named: "hot-pink"))
        // Palette names work anywhere a shape color does.
        let teal = try TwoDColorValue.hex("teal-grey").vec4()
        XCTAssertEqual(teal.x, Float(0x2E) / 255, accuracy: 0.001)
        XCTAssertThrowsError(try TwoDColorValue.hex("not-a-palette-color").vec4())
    }

    func testPaletteTemplatesAndProjectColorRoles() throws {
        XCTAssertEqual(TwoDPalette.templates.map(\.name), [
            "Glass Lung", "Classic Anime", "Monochrome",
        ])
        XCTAssertTrue(TwoDPalette.templates.allSatisfy(\.isValid))
        let custom = TwoDPalette(name: "Night Market", colors: [
            TwoDPaletteColor(name: "line", hex: "#160D24"),
            TwoDPaletteColor(name: "coat", hex: "#C73366"),
        ])
        XCTAssertTrue(custom.isValid)
        XCTAssertEqual(TwoDPalette.template(named: "classic-anime"), .classicAnime)
        let artwork = try TwoDShapeSpec(
            type: "rectangle", x: 0, y: 0, width: 20, height: 20,
            color: .hex("line"), fill: .hex("coat")
        ).artwork(palette: custom)
        XCTAssertEqual(artwork.strokes.first?.color, try TwoDColorValue.hex("#160D24").vec4())
        XCTAssertEqual(artwork.fills.first?.color, try TwoDColorValue.hex("#C73366").vec4())
        XCTAssertFalse(TwoDPalette(name: "Bad", colors: [
            .init(name: "same role", hex: "#000000"),
            .init(name: "same_role", hex: "#FFFFFF"),
        ]).isValid)
    }

    func testShapeArtworkIsTrueFillWithShade() throws {
        let artwork = try TwoDShapeSpec(
            type: "rectangle", x: 100, y: 100, width: 400, height: 200,
            color: .hex("ink"), fill: .hex("kai-jacket"),
            shade: .hex("#33331F"), shadeOffset: [16, 20]
        ).artwork()
        XCTAssertEqual(artwork.fills.count, 1)
        XCTAssertEqual(artwork.strokes.count, 1, "one outline, no scanlines")
        XCTAssertEqual(artwork.fills[0].shadeOffset, TwoDPoint(16, 20))
        XCTAssertNotNil(artwork.fills[0].shadeColor)

        // Fill-only shape: paint region, no outline stroke.
        let fillOnly = try TwoDShapeSpec(
            type: "circle", center: [100, 100], radius: 50, fill: .hex("clock-red")
        ).artwork()
        XCTAssertEqual(fillOnly.fills.count, 1)
        XCTAssertTrue(fillOnly.strokes.isEmpty)

        XCTAssertThrowsError(try TwoDShapeSpec(
            type: "line", from: [0, 0], to: [10, 10], shade: .hex("ink")
        ).artwork())
    }

    func testFloodFillRespectsBoundsAndTolerance() {
        // 4x3: left half teal, right half amber, one near-teal pixel.
        var buffer = TwoDRGBABuffer(width: 4, height: 3, fill: (0, 0, 0, 255))
        func set(_ x: Int, _ y: Int, _ r: UInt8, _ g: UInt8, _ b: UInt8) {
            let i = (y * 4 + x) * 4
            buffer.pixels[i] = r; buffer.pixels[i + 1] = g
            buffer.pixels[i + 2] = b; buffer.pixels[i + 3] = 255
        }
        for y in 0..<3 {
            set(0, y, 46, 90, 94); set(1, y, 46, 90, 94)
            set(2, y, 217, 154, 61); set(3, y, 217, 154, 61)
        }
        set(1, 1, 50, 94, 98)
        let filled = buffer.floodFill(
            x: 0, y: 0, color: (20, 20, 20, 255), tolerance: 8)
        XCTAssertEqual(filled, 6, "only the teal region, incl. near-teal pixel")
        XCTAssertEqual(buffer.pixel(x: 2, y: 0)?.0, 217, "amber untouched")
        XCTAssertEqual(buffer.pixel(x: 1, y: 1)?.0, 20)
        XCTAssertNil(buffer.floodFill(x: -1, y: 0, color: (0, 0, 0, 255)))
        XCTAssertEqual(buffer.floodFill(x: 0, y: 0, color: (20, 20, 20, 255)), 0)
    }

    // MARK: Camera / multiplane

    func testCameraInterpolationAndParallax() {
        var document = TwoDAnimationDocument(
            name: "Cam", width: 1920, height: 1080, endFrame: 47)
        XCTAssertEqual(document.camera(atFrame: 10).zoom, 1)
        XCTAssertTrue(document.setCameraKeyframes([
            TwoDCameraKeyframe(frame: 0, center: TwoDPoint(960, 540), zoom: 1),
            TwoDCameraKeyframe(frame: 47, center: TwoDPoint(760, 540), zoom: 2),
        ]))
        XCTAssertEqual(document.camera(atFrame: 0).center.x, 960, accuracy: 0.01)
        XCTAssertEqual(document.camera(atFrame: 47).zoom, 2, accuracy: 0.01)
        let mid = document.camera(atFrame: 23)
        XCTAssertTrue(mid.zoom > 1.4 && mid.zoom < 1.6, "ease midpoint ~1.5")
        XCTAssertTrue(mid.center.x > 840 && mid.center.x < 880)
        // Holds outside the key range.
        XCTAssertEqual(document.camera(atFrame: 47).center.x, 760, accuracy: 0.01)

        // Parallax: background moves less than foreground under the camera.
        let world = TwoDPoint(960, 540)
        let foreground = document.cameraPoint(world, parallaxFactor: 1, atFrame: 47)
        let background = document.cameraPoint(world, parallaxFactor: 0.5, atFrame: 47)
        let locked = document.cameraPoint(world, parallaxFactor: 0, atFrame: 47)
        XCTAssertEqual(foreground.x, 960 + (960 - 760) * 2, accuracy: 0.01)
        XCTAssertLessThan(background.x, foreground.x)
        XCTAssertGreaterThan(background.x, world.x)
        XCTAssertEqual(locked, world)
        // Inverse round-trips (mouse drawing under a moved camera).
        let back = document.worldPoint(
            fromCameraPoint: background, parallaxFactor: 0.5, atFrame: 47)
        XCTAssertEqual(back.x, world.x, accuracy: 0.01)
        XCTAssertEqual(back.y, world.y, accuracy: 0.01)

        // Invalid keys are rejected whole.
        XCTAssertFalse(document.setCameraKeyframes([
            TwoDCameraKeyframe(frame: 0, center: TwoDPoint(0, 0), zoom: 0),
        ]))
        XCTAssertFalse(document.setCameraKeyframes([
            TwoDCameraKeyframe(frame: 0, center: TwoDPoint(0, 0), zoom: 1),
            TwoDCameraKeyframe(frame: 0, center: TwoDPoint(0, 0), zoom: 2),
        ]))
    }

    // MARK: Film look

    func testFilmLookDeterminismAndGrade() {
        let look = TwoDFilmLook.glassLung
        XCTAssertTrue(look.isEnabled)
        XCTAssertFalse(TwoDFilmLook.none.isEnabled)
        XCTAssertEqual(look.weaveOffset(frame: 12), look.weaveOffset(frame: 12))
        XCTAssertNotEqual(look.weaveOffset(frame: 12), look.weaveOffset(frame: 13))
        XCTAssertLessThanOrEqual(abs(look.weaveOffset(frame: 99).x), look.gateWeavePixels)
        XCTAssertEqual(look.grainValue(frame: 5, x: 10, y: 20),
                       look.grainValue(frame: 5, x: 10, y: 20))
        XCTAssertNotEqual(look.grainValue(frame: 5, x: 10, y: 20),
                          look.grainValue(frame: 6, x: 10, y: 20))
        XCTAssertEqual(look.vignetteFactor(normalizedX: 0.5, normalizedY: 0.5), 1, accuracy: 0.001)
        XCTAssertLessThan(look.vignetteFactor(normalizedX: 0, normalizedY: 0), 0.75)
        // Grade pushes shadows teal and highlights amber.
        let shadow = look.graded(Vec4(0.05, 0.05, 0.05, 1))
        XCTAssertGreaterThan(shadow.z, shadow.x)
        let highlight = look.graded(Vec4(0.95, 0.95, 0.95, 1))
        XCTAssertGreaterThan(highlight.x, highlight.z)
        XCTAssertEqual(TwoDFilmLook.none.graded(Vec4(0.5, 0.4, 0.3, 1)).x, 0.5, accuracy: 0.001)
    }

    func testPartialSetLookKeepsGateWeaveAndSeed() throws {
        var session = TwoDStudioSession()
        _ = try session.execute(tool: "studio_2d_create", arguments: ["name": "Look Merge"])
        _ = try session.execute(tool: "studio_2d_set_look", arguments: [
            "grain": 0.16, "gate_weave": 1.0, "halation": 0.42,
            "vignette": 0.32, "grade": 0.10, "saturation": 1.22,
            "contrast": 1.12, "seed": 7,
        ])

        // Flat partial update keeps gate weave and seed.
        let flat = try XCTUnwrap(session.execute(
            tool: "studio_2d_set_look", arguments: ["contrast": 1.2]) as? [String: Any])
        let look = try XCTUnwrap(flat["look"] as? [String: Any])
        XCTAssertEqual(look["contrast"] as? Double ?? 0, 1.2, accuracy: 0.001)
        XCTAssertEqual(look["gate_weave"] as? Double ?? 0, 1.0, accuracy: 0.001)
        XCTAssertEqual(look["seed"] as? Int, 7)
        XCTAssertEqual(look["grain"] as? Double ?? 0, 0.16, accuracy: 0.001)
        XCTAssertEqual(look["saturation"] as? Double ?? 0, 1.22, accuracy: 0.001)

        // A settings object changes only the fields it names.
        let object = try XCTUnwrap(session.execute(
            tool: "studio_2d_set_look",
            arguments: ["look": ["saturation": 1.3]]) as? [String: Any])
        let look2 = try XCTUnwrap(object["look"] as? [String: Any])
        XCTAssertEqual(look2["saturation"] as? Double ?? 0, 1.3, accuracy: 0.001)
        XCTAssertEqual(look2["contrast"] as? Double ?? 0, 1.2, accuracy: 0.001)
        XCTAssertEqual(look2["gate_weave"] as? Double ?? 0, 1.0, accuracy: 0.001)
        XCTAssertEqual(look2["seed"] as? Int, 7)

        // A named preset still replaces the whole look.
        let preset = try XCTUnwrap(session.execute(
            tool: "studio_2d_set_look", arguments: ["look": "glass-lung"]) as? [String: Any])
        let look3 = try XCTUnwrap(preset["look"] as? [String: Any])
        XCTAssertEqual(look3["gate_weave"] as? Double ?? 0, 1.5, accuracy: 0.001)
        XCTAssertEqual(look3["seed"] as? Int, 404)
    }

    func testLookSpecParsing() throws {
        XCTAssertEqual(try TwoDLookSpec.preset("glass-lung").look(), .glassLung)
        XCTAssertEqual(try TwoDLookSpec.preset("none").look(), .none)
        let custom = try TwoDLookSpec.settings(["grain": 0.2, "halation": 0.6]).look()
        XCTAssertEqual(custom.grainAmount, 0.2, accuracy: 0.001)
        XCTAssertEqual(custom.halationAmount, 0.6, accuracy: 0.001)
        XCTAssertThrowsError(try TwoDLookSpec.preset("technicolor").look())
        XCTAssertThrowsError(try TwoDLookSpec.settings(["sparkle": 1]).look())
        XCTAssertThrowsError(try TwoDLookSpec.settings(["grain": 4]).look())
    }

    // MARK: Import / export plans

    func testVideoImportPlanOnTwos() throws {
        let plan = try XCTUnwrap(TwoDVideoImportPlan.plan(
            sourceDurationSeconds: 15, sourceFPS: 24, timelineFPS: 24,
            drawingFPS: 12, startFrame: 0, baseName: "cold-open"))
        XCTAssertEqual(plan.drawings.count, 180)
        XCTAssertEqual(plan.holdFrames, 2)
        XCTAssertEqual(plan.endFrame, 359)
        XCTAssertEqual(plan.drawings[0].timelineFrame, 0)
        XCTAssertEqual(plan.drawings[1].timelineFrame, 2)
        XCTAssertEqual(plan.drawings[0].fileName, "cold-open_0000.png")
        XCTAssertEqual(plan.drawings[0].sourceTimeSeconds, 1.0 / 24, accuracy: 0.001)
        XCTAssertNil(TwoDVideoImportPlan.plan(
            sourceDurationSeconds: 0, sourceFPS: 24, timelineFPS: 24))
        XCTAssertNil(TwoDVideoImportPlan.plan(
            sourceDurationSeconds: 10, sourceFPS: 24, timelineFPS: 24, drawingFPS: 48))
    }

    func testSheetSlicingReadingOrder() {
        let slicing = TwoDSheetSlicing()
        XCTAssertEqual(slicing.panelCount, 12)
        let panels = slicing.panels()
        XCTAssertEqual(panels.count, 12)
        XCTAssertEqual(panels.map(\.index), Array(0..<12))
        // Reading order: left-to-right, then next row down.
        XCTAssertLessThan(panels[0].x, panels[1].x)
        XCTAssertLessThan(panels[0].y, panels[4].y)
        XCTAssertEqual(panels[0].y, panels[3].y, accuracy: 0.0001)
        // Header is skipped, panels stay inside the sheet.
        XCTAssertGreaterThan(panels[0].y, 0.08)
        for panel in panels {
            XCTAssertLessThanOrEqual(panel.x + panel.width, 1.0001)
            XCTAssertLessThanOrEqual(panel.y + panel.height, 1.0001)
        }
        let pixel = panels[0].pixelRect(imageWidth: 2400, imageHeight: 1800)
        XCTAssertGreaterThan(pixel.width, 400)
        XCTAssertEqual(slicing.panelFileNames(baseName: "sheet04").first, "sheet04_01.png")
        XCTAssertFalse(TwoDSheetSlicing(columns: 0).isValid)
    }

    func testMovieExportPlan() throws {
        var document = TwoDAnimationDocument(
            name: "M", width: 1920, height: 1080, fps: 24, endFrame: 47)
        document.look = .glassLung
        let plan = try XCTUnwrap(TwoDMovieExportPlan.plan(document: document))
        XCTAssertEqual(plan.frameNumbers.count, 48)
        XCTAssertEqual(plan.durationSeconds, 2, accuracy: 0.001)
        XCTAssertEqual(plan.fileName(forFrame: 0), "frame_000000.png")
        XCTAssertNil(TwoDMovieExportPlan.plan(document: document, width: 1919))
        XCTAssertNil(TwoDMovieExportPlan.plan(
            document: document, startFrame: 40, endFrame: 10))
    }

    // MARK: Back-compat + session tools

    func testOldDocumentWithoutLookFieldsLoads() throws {
        let json = """
        {"version":1,"name":"Old","width":1920,"height":1080,"fps":24,
         "startFrame":0,"endFrame":23,"backgroundColor":{"x":1,"y":1,"z":1,"w":1},
         "layers":[{"id":"\(UUID().uuidString)","name":"BG","kind":"drawing",
           "isVisible":true,"opacity":1,
           "cels":[{"id":"\(UUID().uuidString)","frame":0,"strokes":[]}],
           "transformKeyframes":[]}]}
        """
        let document = try JSONDecoder().decode(
            TwoDAnimationDocument.self, from: Data(json.utf8))
        XCTAssertEqual(document.look, .none)
        XCTAssertEqual(document.palette, .glassLung)
        XCTAssertTrue(document.cameraKeyframes.isEmpty)
        XCTAssertEqual(document.layers[0].parallaxFactor, 1)
        XCTAssertTrue(document.layers[0].cels[0].fills.isEmpty)
        try document.validate()
    }

    func testSessionPaletteSelectionEditingDrawingAndAudit() throws {
        var session = TwoDStudioSession()
        _ = try session.execute(tool: "studio_2d_create", arguments: ["name": "Palette Test"])
        _ = try session.execute(tool: "studio_2d_set_palette", arguments: [
            "template": "Classic Anime",
        ])
        let shape: [String: Any] = [
            "type": "rectangle", "x": 10, "y": 10,
            "width": 40, "height": 40, "fill": "skin",
        ]
        _ = try session.execute(tool: "studio_2d_draw", arguments: [
            "layer": "Character", "shapes": [shape], "frame": 0,
        ])
        let originalFill = try XCTUnwrap(session.document?.layers
            .first { $0.name == "Character" }?.cels.first?.fills.first?.color)
        XCTAssertEqual(originalFill, try TwoDColorValue.hex("#F2C8A8").vec4())

        _ = try session.execute(tool: "studio_2d_set_palette", arguments: [
            "color": ["name": "skin", "hex": "#00FF00"],
        ])
        _ = try session.execute(tool: "studio_2d_draw", arguments: [
            "layer": "Character", "shapes": [shape], "frame": 2,
        ])
        let document = try XCTUnwrap(session.document)
        let fills = document.layers.first { $0.name == "Character" }?.cels
            .flatMap(\.fills) ?? []
        XCTAssertEqual(fills.map(\.color), [originalFill, Vec4(0, 1, 0, 1)])

        let audit = try XCTUnwrap(session.execute(
            tool: "studio_2d_audit_palette", arguments: [:]) as? [String: Any])
        let unmatched = try XCTUnwrap(audit["unmatched_colors"] as? [[String: Any]])
        XCTAssertTrue(unmatched.contains { $0["hex"] as? String == "#F2C8A8FF" })
        XCTAssertEqual(audit["unmatched_color_count"] as? Int, 1)
        let palette = try XCTUnwrap(session.execute(
            tool: "studio_2d_get_palette", arguments: [:]) as? [String: Any])
        XCTAssertEqual(palette["name"] as? String, "Classic Anime")
    }

    func testSessionCameraLookAndPlans() throws {
        var session = TwoDStudioSession()
        _ = try session.execute(tool: "studio_2d_create", arguments: ["name": "Look Test"])
        _ = try session.execute(tool: "studio_2d_add_layer", arguments: [
            "name": "BG", "parallax": 0.5,
        ])
        let camera = try XCTUnwrap(session.execute(tool: "studio_2d_set_camera", arguments: [
            "keys": [
                ["frame": 0, "center": [960, 540], "zoom": 1],
                ["frame": 47, "center": [900, 520], "zoom": 1.18],
            ],
            "layer_parallax": ["Character": 1.0],
        ]) as? [String: Any])
        XCTAssertEqual((camera["camera_keyframes"] as? [Any])?.count, 2)
        let look = try XCTUnwrap(session.execute(tool: "studio_2d_set_look", arguments: [
            "look": "glass-lung",
        ]) as? [String: Any])
        XCTAssertEqual((look["look"] as? [String: Any])?["enabled"] as? Bool, true)

        // Core-only import/export return plans, never fake media.
        let videoPlan = try XCTUnwrap(session.execute(tool: "studio_2d_import_video", arguments: [
            "layer": "Character", "duration_seconds": 15.0, "source_fps": 24.0,
        ]) as? [String: Any])
        XCTAssertEqual(videoPlan["status"] as? String, "plan_only")
        XCTAssertEqual(videoPlan["drawings"] as? Int, 180)
        let sheetPlan = try XCTUnwrap(session.execute(tool: "studio_2d_import_sheet", arguments: [
            "layer": "Character",
        ]) as? [String: Any])
        XCTAssertEqual(sheetPlan["status"] as? String, "plan_only")
        XCTAssertEqual(sheetPlan["panels"] as? Int, 12)
        let moviePlan = try XCTUnwrap(session.execute(tool: "studio_2d_export_movie", arguments: [:]) as? [String: Any])
        XCTAssertEqual(moviePlan["status"] as? String, "plan_only")
        XCTAssertEqual(moviePlan["frames"] as? Int, 48)

        // Extracted frames import as cels on twos through core.
        let imported = try XCTUnwrap(session.execute(tool: "studio_2d_import_video", arguments: [
            "layer": "Character",
            "extracted_paths": ["/tmp/a-0001.png", "/tmp/a-0002.png"],
            "duration_seconds": 1.0, "source_fps": 24.0,
        ]) as? [String: Any])
        XCTAssertEqual(imported["status"] as? String, "imported")
        XCTAssertEqual(imported["hold_frames"] as? Int, 2)
        let state = try XCTUnwrap(session.execute(tool: "studio_2d_get_state", arguments: [:]) as? [String: Any])
        XCTAssertEqual((state["look"] as? [String: Any])?["grain"] as? Double ?? 0,
                       0.35, accuracy: 0.001)
    }

    func testBuilderSceneCameraLookParallax() throws {
        let json = """
        {"name":"Push","end_frame":47,"look":"glass-lung",
         "camera":[{"frame":0,"center":[960,540],"zoom":1},
                   {"frame":47,"center":[900,520],"zoom":1.18}],
         "layers":[
           {"name":"BG","parallax":0.5,"cels":[{"frame":0,"hold":48,"shapes":[
             {"type":"rectangle","x":0,"y":0,"width":1920,"height":1080,
              "fill":"wall-dark"}]}]},
           {"name":"Kai","cels":[{"frame":0,"hold":48,"shapes":[
             {"type":"polygon","points":[[700,300],[900,300],[900,700],[700,700]],
              "color":"ink","fill":"kai-jacket","shade":"#33331F"}]}]}
         ]}
        """
        let spec = try JSONDecoder().decode(TwoDSceneSpec.self, from: Data(json.utf8))
        let document = try TwoDSceneBuilder.build(spec)
        try document.validate()
        XCTAssertEqual(document.look, .glassLung)
        XCTAssertEqual(document.cameraKeyframes.count, 2)
        XCTAssertEqual(document.layers[0].parallaxFactor, 0.5, accuracy: 0.001)
        XCTAssertEqual(document.layers[1].cels[0].fills.count, 1)
        XCTAssertNotNil(document.layers[1].cels[0].fills[0].shadeColor)
    }
}
