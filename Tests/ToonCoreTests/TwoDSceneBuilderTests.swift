import XCTest
@testable import ToonCore

/// AI scene building + the shared `studio_2d_*` MCP session logic.
final class TwoDSceneBuilderTests: XCTestCase {

    // MARK: Shapes

    func testShapePrimitivesBecomeStrokes() throws {
        let line = try TwoDShapeSpec(
            type: "line", from: [0, 0], to: [100, 50],
            color: .hex("#FF0000"), lineWidth: 6
        ).strokes()
        XCTAssertEqual(line.count, 1)
        XCTAssertEqual(line[0].points, [TwoDPoint(0, 0), TwoDPoint(100, 50)])
        XCTAssertEqual(line[0].color, Vec4(1, 0, 0, 1))
        XCTAssertEqual(line[0].width, 6)

        let polygon = try TwoDShapeSpec(
            type: "polygon",
            points: [[0, 0], [100, 0], [100, 100]],
            color: .components([0, 0, 1])
        ).strokes()
        XCTAssertEqual(polygon.count, 1)
        XCTAssertEqual(polygon[0].points.count, 4, "polygon closes back to its first point")
        XCTAssertEqual(polygon[0].points.first, polygon[0].points.last)

        let rect = try TwoDShapeSpec(
            type: "rectangle", x: 10, y: 20, width: 300, height: 200,
            color: .hex("#00FF0080")
        ).strokes()
        XCTAssertEqual(rect[0].points.count, 5)
        XCTAssertEqual(rect[0].color.w, 128.0 / 255, accuracy: 0.001)

        let ellipse = try TwoDShapeSpec(
            type: "ellipse", center: [960, 540], radiusX: 200, radiusY: 100,
            segments: 24, color: .hex("#000000")
        ).strokes()
        XCTAssertEqual(ellipse[0].points.count, 25)
        XCTAssertEqual(ellipse[0].points[0], TwoDPoint(1160, 540))

        let circle = try TwoDShapeSpec(
            type: "circle", center: [100, 100], radius: 50, fill: .hex("#123456")
        ).strokes()
        XCTAssertGreaterThan(circle.count, 5, "fill-only circle is scanline strokes, no outline")
    }

    func testFillScanlinesStayInsideShape() throws {
        let strokes = try TwoDShapeSpec(
            type: "rectangle", x: 100, y: 100, width: 400, height: 200,
            color: .hex("#000000"), fill: .hex("#2E5A5E"), fillSpacing: 10
        ).strokes()
        // 20 fill lines + 1 outline.
        XCTAssertEqual(strokes.count, 21)
        for fillStroke in strokes.dropLast() {
            XCTAssertTrue(fillStroke.points.allSatisfy {
                (100...500).contains($0.x) && (100...300).contains($0.y)
            })
        }
        XCTAssertThrowsError(try TwoDShapeSpec(
            type: "line", from: [0, 0], to: [10, 10], fill: .hex("#000000")
        ).strokes())
        XCTAssertThrowsError(try TwoDShapeSpec(type: "star").strokes())
        XCTAssertThrowsError(try TwoDShapeSpec(
            type: "rectangle", x: 0, y: 0, width: -5, height: 10
        ).strokes())
        XCTAssertThrowsError(try TwoDColorValue.hex("not-a-color").vec4())
    }

    func testShapeSpecDecodesAIJSON() throws {
        let json = """
        {"type":"ellipse","center":[960,540],"radius_x":200,"radius_y":100,
         "color":"#7FD4D9","fill":"#7FD4D933","line_width":6}
        """
        let shape = try JSONDecoder().decode(TwoDShapeSpec.self, from: Data(json.utf8))
        XCTAssertEqual(shape.radiusX, 200)
        XCTAssertEqual(shape.lineWidth, 6)
        XCTAssertGreaterThan(try shape.strokes().count, 1)
    }

    // MARK: Scene builder

    func testBuildSceneWithMirrorLagAndHolds() throws {
        let spec = TwoDSceneSpec(
            name: "Mirror Test",
            backgroundColor: .hex("#16242B"),
            layers: [
                TwoDLayerSpec(name: "Background", cels: [
                    TwoDCelSpec(frame: 0, hold: 48, shapes: [
                        TwoDShapeSpec(
                            type: "rectangle", x: 0, y: 0, width: 1920, height: 1080,
                            fill: .hex("#22333A")
                        ),
                    ]),
                ]),
                TwoDLayerSpec(name: "Kai", cels: [
                    TwoDCelSpec(frame: 0, hold: 2, shapes: [
                        TwoDShapeSpec(
                            type: "circle", center: [800, 400], radius: 80,
                            color: .hex("#0B1114"), fill: .hex("#D9BBA6")
                        ),
                    ]),
                    TwoDCelSpec(frame: 2, hold: 2, shapes: [
                        TwoDShapeSpec(
                            type: "circle", center: [820, 400], radius: 80,
                            color: .hex("#0B1114"), fill: .hex("#D9BBA6")
                        ),
                    ]),
                ]),
                TwoDLayerSpec(
                    name: "Mirror",
                    follow: TwoDLagSpec(source: "Kai", delayFrames: 3)
                ),
            ]
        )
        let document = try TwoDSceneBuilder.build(spec)
        try document.validate()
        XCTAssertEqual(document.layers.map(\.name), ["Background", "Kai", "Mirror"])
        XCTAssertEqual(document.endFrame, 47)

        let mirrorID = try XCTUnwrap(document.layers.last?.id)
        XCTAssertNil(
            document.resolvedCel(forLayer: mirrorID, atFrame: 2),
            "reflection never appears before the source cel + delay"
        )
        let kaiID = try XCTUnwrap(document.layers[1].id)
        XCTAssertEqual(
            document.resolvedCel(forLayer: mirrorID, atFrame: 3),
            document.layers[1].cel(exactlyAtFrame: 0),
            "mirror shows the identical cel 3 frames late"
        )
        XCTAssertEqual(
            document.resolvedCel(forLayer: mirrorID, atFrame: 5),
            document.layers[1].cel(exactlyAtFrame: 2)
        )
        _ = kaiID

        // Round-trips through .toon2d JSON.
        let data = try JSONEncoder().encode(document)
        XCTAssertEqual(
            try JSONDecoder().decode(TwoDAnimationDocument.self, from: data), document
        )
    }

    func testBuildSceneValidationErrors() {
        // Duplicate layer names.
        XCTAssertThrowsError(try TwoDSceneBuilder.build(TwoDSceneSpec(
            name: "X",
            layers: [TwoDLayerSpec(name: "A"), TwoDLayerSpec(name: "A")]
        )))
        // Follow source missing.
        XCTAssertThrowsError(try TwoDSceneBuilder.build(TwoDSceneSpec(
            name: "X",
            layers: [TwoDLayerSpec(
                name: "Mirror", follow: TwoDLagSpec(source: "Ghost")
            )]
        )))
        // Mirror with its own cels.
        XCTAssertThrowsError(try TwoDSceneBuilder.build(TwoDSceneSpec(
            name: "X",
            layers: [
                TwoDLayerSpec(name: "Kai"),
                TwoDLayerSpec(
                    name: "Mirror",
                    follow: TwoDLagSpec(source: "Kai"),
                    cels: [TwoDCelSpec(frame: 0)]
                ),
            ]
        )))
        // Hold overlapping the next cel.
        XCTAssertThrowsError(try TwoDSceneBuilder.build(TwoDSceneSpec(
            name: "X",
            layers: [TwoDLayerSpec(name: "Kai", cels: [
                TwoDCelSpec(frame: 0, hold: 10),
                TwoDCelSpec(frame: 4),
            ])]
        )))
        // Bad shape reports layer/frame context.
        XCTAssertThrowsError(try TwoDSceneBuilder.build(TwoDSceneSpec(
            name: "X",
            layers: [TwoDLayerSpec(name: "Kai", cels: [
                TwoDCelSpec(frame: 0, shapes: [TwoDShapeSpec(type: "star")]),
            ])]
        ))) { error in
            XCTAssertTrue(error.localizedDescription.contains("Kai"))
        }
    }

    func testBuildSceneEndFrameGrowsToCoverHolds() throws {
        let document = try TwoDSceneBuilder.build(TwoDSceneSpec(
            name: "Long",
            endFrame: 10,
            layers: [TwoDLayerSpec(name: "Kai", cels: [
                TwoDCelSpec(frame: 40, hold: 24, shapes: [
                    TwoDShapeSpec(type: "line", from: [0, 0], to: [10, 10]),
                ]),
            ])]
        ))
        XCTAssertEqual(document.endFrame, 63)
    }

    // MARK: Glass Lung catwalk sample

    func testGlassLungCatwalkSceneBuildsAndRoundTrips() throws {
        let document = try TwoDSceneBuilder.build(.glassLungCatwalk())
        try document.validate()
        XCTAssertEqual(document.name, "Glass Lung EP01 - Catwalk Discovery")
        XCTAssertEqual(document.width, 1920)
        XCTAssertEqual(document.height, 1080)
        XCTAssertEqual(document.endFrame, 47)
        XCTAssertEqual(document.layers.count, 5)
        let kai = try XCTUnwrap(document.layers.last)
        XCTAssertTrue(kai.name.contains("dark hair"), "character lock stays in the layer name")
        XCTAssertEqual(kai.cels.map(\.frame), [0, 24])
        let totalStrokes = document.layers.flatMap(\.cels).flatMap(\.strokes).count
        let totalFills = document.layers.flatMap(\.cels).flatMap(\.fills).count
        XCTAssertGreaterThan(totalStrokes + totalFills, 80, "a drawn scene, not a stub")
        XCTAssertGreaterThan(totalFills, 15, "true paint fills, not scanlines")
        // Look pipeline: push-in camera, multiplane, Glass Lung film look.
        XCTAssertEqual(document.cameraKeyframes.count, 2)
        XCTAssertEqual(document.camera(atFrame: 0).zoom, 1, accuracy: 0.001)
        XCTAssertEqual(document.camera(atFrame: 47).zoom, 1.18, accuracy: 0.001)
        XCTAssertGreaterThan(document.camera(atFrame: 24).zoom, 1.05)
        XCTAssertEqual(document.look, .glassLung)
        XCTAssertEqual(document.layers[0].parallaxFactor, 0.55, accuracy: 0.001)
        XCTAssertEqual(document.layers[1].parallaxFactor, 0.75, accuracy: 0.001)
        XCTAssertEqual(kai.parallaxFactor, 1, accuracy: 0.001)

        // Save/load through a real .toon2d file.
        let directory = URL(
            fileURLWithPath: "/tmp/ToonCatwalk-\(UUID().uuidString)", isDirectory: true
        )
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("catwalk.toon2d")
        try document.save(to: url)
        XCTAssertEqual(try TwoDAnimationDocument.load(from: url), document)

        // Regenerate the committed sample when asked:
        // TOON_WRITE_CATWALK_SAMPLE=/path/to/samples/glass-lung-catwalk.toon2d swift test
        if let samplePath = ProcessInfo.processInfo.environment["TOON_WRITE_CATWALK_SAMPLE"] {
            try document.save(to: URL(fileURLWithPath: samplePath))
        }

        // The committed sample must load, validate, and match the builder
        // (modulo UUIDs, which are regenerated each build).
        let sampleURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("samples/glass-lung-catwalk.toon2d")
        if FileManager.default.fileExists(atPath: sampleURL.path) {
            let sample = try TwoDAnimationDocument.load(from: sampleURL)
            XCTAssertEqual(sample.name, document.name)
            XCTAssertEqual(sample.layers.map(\.name), document.layers.map(\.name))
            XCTAssertEqual(
                sample.layers.flatMap(\.cels).flatMap(\.strokes).count,
                totalStrokes
            )
            XCTAssertEqual(
                sample.layers.flatMap(\.cels).flatMap(\.fills).count,
                totalFills
            )
            XCTAssertEqual(sample.cameraKeyframes.map(\.frame),
                           document.cameraKeyframes.map(\.frame))
            XCTAssertEqual(sample.cameraKeyframes.map(\.zoom),
                           document.cameraKeyframes.map(\.zoom))
            XCTAssertEqual(sample.cameraKeyframes.map(\.center),
                           document.cameraKeyframes.map(\.center))
            XCTAssertEqual(sample.look, document.look)
            XCTAssertEqual(
                sample.layers.flatMap(\.cels).map(\.frame),
                document.layers.flatMap(\.cels).map(\.frame)
            )
        }
    }

    // MARK: Glass Lung Sheets 10-15 samples

    func testGlassLungSheets10To15BuildAndSamplesMatch() throws {
        let scenes: [(spec: TwoDSceneSpec, sample: String)] = [
            (.glassLungApproachingShadow(), "glass-lung-approaching-shadow.toon2d"),
            (.glassLungInspection(), "glass-lung-inspection.toon2d"),
            (.glassLungEscapeAttempt(), "glass-lung-escape-attempt.toon2d"),
            (.glassLungStairwellFlight(), "glass-lung-stairwell-flight.toon2d"),
            (.glassLungLowerHatch(), "glass-lung-lower-hatch.toon2d"),
            (.glassLungUtilityCrawl(), "glass-lung-utility-crawl.toon2d"),
        ]
        let samplesDirectory = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("samples")
        for (spec, sampleName) in scenes {
            let document = try TwoDSceneBuilder.build(spec)
            try document.validate()
            XCTAssertEqual(document.width, 1920, sampleName)
            XCTAssertEqual(document.height, 1080, sampleName)
            XCTAssertEqual(document.fps, 24, accuracy: 0.001, sampleName)
            XCTAssertEqual(document.endFrame, 47, sampleName)
            XCTAssertGreaterThanOrEqual(document.layers.count, 6, sampleName)
            XCTAssertEqual(document.look, .glassLung, sampleName)
            XCTAssertEqual(document.cameraKeyframes.count, 2, sampleName)
            XCTAssertGreaterThan(document.camera(atFrame: 47).zoom,
                                 document.camera(atFrame: 0).zoom, sampleName)
            // Per-layer parallax: background drifts, foreground leads.
            XCTAssertLessThan(document.layers[0].parallaxFactor, 1, sampleName)
            XCTAssertGreaterThan(document.layers[document.layers.count - 1].parallaxFactor,
                                 1, sampleName)
            // Kai's lock stays readable in his layer name.
            let kai = try XCTUnwrap(
                document.layers.first { $0.name.contains("Kai (dark hair") }, sampleName)
            // Drawn on twos: a drawing every 2 frames across the scene.
            XCTAssertEqual(kai.cels.map(\.frame),
                           Array(stride(from: 0, through: 46, by: 2)), sampleName)
            let totalStrokes = document.layers.flatMap(\.cels).flatMap(\.strokes).count
            let totalFills = document.layers.flatMap(\.cels).flatMap(\.fills).count
            XCTAssertGreaterThan(totalStrokes + totalFills, 300,
                                 "\(sampleName): a drawn scene, not a stub")
            XCTAssertGreaterThan(totalFills, 100,
                                 "\(sampleName): true paint fills, not scanlines")
            let shaded = document.layers.flatMap(\.cels).flatMap(\.fills)
                .filter { $0.shadeColor != nil }.count
            XCTAssertGreaterThan(shaded, 30, "\(sampleName): two-tone cel shade")

            // Save/load round-trip through a real .toon2d file.
            let directory = URL(
                fileURLWithPath: "/tmp/ToonGlassLung-\(UUID().uuidString)", isDirectory: true
            )
            defer { try? FileManager.default.removeItem(at: directory) }
            let url = directory.appendingPathComponent(sampleName)
            try document.save(to: url)
            XCTAssertEqual(try TwoDAnimationDocument.load(from: url), document, sampleName)

            // Regenerate the committed samples when asked:
            // TOON_WRITE_GLASS_LUNG_SAMPLES=1 swift test
            let sampleURL = samplesDirectory.appendingPathComponent(sampleName)
            if ProcessInfo.processInfo.environment["TOON_WRITE_GLASS_LUNG_SAMPLES"] != nil {
                try document.save(to: sampleURL)
            }

            // The committed sample must exist, load, validate, and match the
            // builder (modulo UUIDs, which are regenerated each build).
            XCTAssertTrue(FileManager.default.fileExists(atPath: sampleURL.path),
                          "missing committed sample \(sampleName)")
            let sample = try TwoDAnimationDocument.load(from: sampleURL)
            try sample.validate()
            XCTAssertEqual(sample.name, document.name, sampleName)
            XCTAssertEqual(sample.layers.map(\.name), document.layers.map(\.name), sampleName)
            XCTAssertEqual(sample.layers.map(\.parallaxFactor),
                           document.layers.map(\.parallaxFactor), sampleName)
            XCTAssertEqual(sample.layers.flatMap(\.cels).flatMap(\.strokes).count,
                           totalStrokes, sampleName)
            XCTAssertEqual(sample.layers.flatMap(\.cels).flatMap(\.fills).count,
                           totalFills, sampleName)
            XCTAssertEqual(sample.layers.flatMap(\.cels).map(\.frame),
                           document.layers.flatMap(\.cels).map(\.frame), sampleName)
            XCTAssertEqual(sample.cameraKeyframes.map(\.frame),
                           document.cameraKeyframes.map(\.frame), sampleName)
            XCTAssertEqual(sample.cameraKeyframes.map(\.zoom),
                           document.cameraKeyframes.map(\.zoom), sampleName)
            XCTAssertEqual(sample.cameraKeyframes.map(\.center),
                           document.cameraKeyframes.map(\.center), sampleName)
            XCTAssertEqual(sample.look, document.look, sampleName)
            // The sample itself round-trips unchanged.
            let resaved = directory.appendingPathComponent("resaved-\(sampleName)")
            try sample.save(to: resaved)
            XCTAssertEqual(try TwoDAnimationDocument.load(from: resaved), sample, sampleName)
        }
    }

    // MARK: MCP session (studio_2d_* logic)

    func testSessionDrawFlowEndToEnd() throws {
        var session = TwoDStudioSession()
        // Drawing before opening a document is a clear error.
        XCTAssertThrowsError(try session.execute(
            tool: "studio_2d_draw",
            arguments: ["layer": "Kai", "shapes": []]
        ))

        _ = try session.execute(tool: "studio_2d_create", arguments: [
            "name": "Mirror Scene", "end_frame": 47,
        ])
        // Replacing without confirmation is rejected.
        XCTAssertThrowsError(try session.execute(
            tool: "studio_2d_create", arguments: ["name": "Other"]
        ))

        _ = try session.execute(tool: "studio_2d_add_layer", arguments: [
            "name": "Kai",
        ])
        let drawn = try session.execute(tool: "studio_2d_draw", arguments: [
            "layer": "Kai",
            "frame": 0,
            "hold": 2,
            "shapes": [
                [
                    "type": "ellipse", "center": [800, 400],
                    "radius_x": 90, "radius_y": 110,
                    "color": "#0B1114", "fill": "#D9BBA6", "line_width": 6,
                ],
                [
                    "type": "polygon",
                    "points": [[720, 380], [740, 300], [860, 290], [885, 385], [800, 340]],
                    "color": "#0B1114", "fill": "#14100E",
                ],
            ],
        ]) as? [String: Any]
        XCTAssertGreaterThan(drawn?["strokes_added"] as? Int ?? 0, 2)

        let mirror = try session.execute(tool: "studio_2d_add_mirror_lag", arguments: [
            "source_layer": "Kai", "name": "Mirror", "delay_frames": 3,
        ]) as? [String: Any]
        XCTAssertEqual(mirror?["delay_frames"] as? Int, 3)
        // Re-adding updates the delay instead of duplicating the layer.
        let updated = try session.execute(tool: "studio_2d_add_mirror_lag", arguments: [
            "source_layer": "Kai", "name": "Mirror", "delay_frames": 5,
        ]) as? [String: Any]
        XCTAssertEqual(updated?["updated_existing"] as? Bool, true)
        XCTAssertEqual(updated?["delay_frames"] as? Int, 5)

        // Drawing on the mirror layer is rejected with guidance.
        XCTAssertThrowsError(try session.execute(tool: "studio_2d_draw", arguments: [
            "layer": "Mirror",
            "shapes": [["type": "line", "from": [0, 0], "to": [10, 10]]],
        ]))
        // Unknown layer lists what exists.
        XCTAssertThrowsError(try session.execute(tool: "studio_2d_draw", arguments: [
            "layer": "Ghost",
            "shapes": [["type": "line", "from": [0, 0], "to": [10, 10]]],
        ])) { error in
            XCTAssertTrue(error.localizedDescription.contains("Kai"))
        }

        let state = try session.execute(
            tool: "studio_2d_get_state", arguments: [:]
        ) as? [String: Any]
        XCTAssertEqual(state?["open"] as? Bool, true)
        let layers = state?["layers"] as? [[String: Any]]
        XCTAssertEqual(layers?.map { $0["name"] as? String },
                       ["Background", "Character", "Kai", "Mirror"])

        // Save + celpack + reopen in a fresh session.
        let directory = URL(
            fileURLWithPath: "/tmp/ToonSession-\(UUID().uuidString)", isDirectory: true
        )
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let documentURL = directory.appendingPathComponent("mirror.toon2d")
        _ = try session.execute(tool: "studio_2d_save", arguments: [
            "path": documentURL.path,
        ])
        let celpackURL = directory.appendingPathComponent("mirror.celpack.json")
        _ = try session.execute(tool: "studio_2d_export_celpack", arguments: [
            "path": celpackURL.path,
        ])
        XCTAssertTrue(FileManager.default.fileExists(atPath: celpackURL.path))
        XCTAssertThrowsError(try session.execute(
            tool: "studio_2d_export_celpack", arguments: ["path": celpackURL.path]
        ), "celpack export refuses to overwrite without overwrite=true")

        var reopened = TwoDStudioSession()
        _ = try reopened.execute(tool: "studio_2d_open", arguments: [
            "path": documentURL.path,
        ])
        let document = try XCTUnwrap(reopened.document)
        XCTAssertEqual(document.name, "Mirror Scene")
        XCTAssertEqual(document.layers.count, 4)
    }

    func testReadmeMirrorExampleBuilds() throws {
        // The worked example from README's MCP section, verbatim scene JSON.
        let json = """
        {
          "name": "Glass Lung EP01 - Mirror Anomaly",
          "background_color": "#16242B",
          "layers": [
            { "name": "Background", "cels": [{ "frame": 0, "hold": 48, "shapes": [
              { "type": "rectangle", "x": 0, "y": 0, "width": 1920, "height": 1080,
                "fill": "#22333A" },
              { "type": "rectangle", "x": 980, "y": 120, "width": 620, "height": 760,
                "color": "#7FD4D9", "fill": "#7FD4D91A", "line_width": 8 }
            ]}]},
            { "name": "Kai (dark hair)", "cels": [
              { "frame": 0, "hold": 2, "shapes": [
                { "type": "ellipse", "center": [700, 420], "radius_x": 95,
                  "radius_y": 115, "color": "#0B1114", "fill": "#D9BBA6",
                  "line_width": 6 },
                { "type": "polygon",
                  "points": [[612,400],[628,312],[700,292],[742,318],[792,300],
                             [806,402],[748,356],[676,362]],
                  "color": "#0B1114", "fill": "#14100E" }
              ]},
              { "frame": 2, "hold": 2, "shapes": [
                { "type": "ellipse", "center": [700, 428], "radius_x": 95,
                  "radius_y": 115, "color": "#0B1114", "fill": "#D9BBA6",
                  "line_width": 6 },
                { "type": "polygon",
                  "points": [[612,408],[628,320],[700,300],[742,326],[792,308],
                             [806,410],[748,364],[676,370]],
                  "color": "#0B1114", "fill": "#14100E" }
              ]}
            ]},
            { "name": "Mirror", "follow": { "source": "Kai (dark hair)",
                                            "delay_frames": 3 } }
          ]
        }
        """
        var session = TwoDStudioSession()
        let state = try session.execute(tool: "studio_2d_build_scene", arguments: [
            "scene_json": json,
        ]) as? [String: Any]
        XCTAssertEqual(state?["name"] as? String, "Glass Lung EP01 - Mirror Anomaly")
        let document = try XCTUnwrap(session.document)
        let mirrorID = try document.layerID(namedOrID: "Mirror")
        XCTAssertNil(document.resolvedCel(forLayer: mirrorID, atFrame: 2))
        XCTAssertNotNil(document.resolvedCel(forLayer: mirrorID, atFrame: 3))
    }

    func testSessionBuildSceneAndRasterImport() throws {
        var session = TwoDStudioSession()
        let scene: [String: Any] = [
            "name": "Built Scene",
            "background_color": "#16242B",
            "layers": [
                [
                    "name": "Background",
                    "cels": [[
                        "frame": 0, "hold": 24,
                        "shapes": [[
                            "type": "rectangle", "x": 0, "y": 0,
                            "width": 1920, "height": 1080, "fill": "#22333A",
                        ]],
                    ]],
                ],
                [
                    "name": "Kai",
                    "cels": [[
                        "frame": 0, "hold": 2,
                        "shapes": [[
                            "type": "circle", "center": [960, 500], "radius": 100,
                            "color": "#0B1114", "fill": "#D9BBA6",
                        ]],
                    ]],
                ],
                [
                    "name": "Mirror",
                    "follow": ["source": "Kai", "delay_frames": 3],
                ],
            ],
        ]
        let state = try session.execute(tool: "studio_2d_build_scene", arguments: [
            "scene": scene,
        ]) as? [String: Any]
        XCTAssertEqual(state?["name"] as? String, "Built Scene")
        XCTAssertEqual(state?["end_frame"] as? Int, 47)

        // Raster sequence import on twos grows the timeline.
        let imported = try session.execute(tool: "studio_2d_import_raster", arguments: [
            "layer": "Background",
            "frame": 48,
            "hold": 2,
            "paths": ["/tmp/sheet-a.png", "/tmp/sheet-b.png", "/tmp/sheet-c.png"],
        ]) as? [String: Any]
        XCTAssertEqual(imported?["imported"] as? Int, 3)
        XCTAssertEqual(imported?["end_frame"] as? Int, 52)

        // Timing: cel hold change shifts later cels on the layer.
        _ = try session.execute(tool: "studio_2d_draw", arguments: [
            "layer": "Kai", "frame": 24, "hold": 2,
            "shapes": [[
                "type": "circle", "center": [980, 500], "radius": 100,
                "color": "#0B1114", "fill": "#D9BBA6",
            ]],
        ])
        _ = try session.execute(tool: "studio_2d_set_timing", arguments: [
            "layer": "Kai", "frame": 0, "hold_frames": 6,
        ])
        let document = try XCTUnwrap(session.document)
        let kaiID = try document.layerID(namedOrID: "Kai")
        XCTAssertEqual(document.exposureLength(forLayer: kaiID, atFrame: 0), 6)
        XCTAssertEqual(
            document.layers.first { $0.id == kaiID }?.cels.map(\.frame), [0, 6]
        )
    }

    func testShadowWipePositionKeysDecodeWithPositionField() throws {
        let scene: [String: Any] = [
            "name": "Wipe",
            "layers": [[
                "name": "Wipe FX", "kind": "fx",
                "fx": [
                    "kind": "shadow_wipe", "amount": 0.85,
                    "position_keys": [
                        ["frame": 0, "position": 0.0, "interpolation": "linear"],
                        ["frame": 24, "position": 1.0, "interpolation": "linear"],
                    ],
                ],
            ]],
        ]
        var session = TwoDStudioSession()
        _ = try session.execute(tool: "studio_2d_build_scene", arguments: ["scene": scene])
        let document = try XCTUnwrap(session.document)
        let fx = try XCTUnwrap(document.layers.first?.fx)
        XCTAssertEqual(fx.positionKeyframes.map(\.frame), [0, 24])
        XCTAssertEqual(fx.positionKeyframes.map(\.amount), [0, 1])
        XCTAssertEqual(fx.position(atFrame: 12) ?? -1, 0.5, accuracy: 0.001)
    }

    func testBuildSceneDecodeErrorNamesMissingKey() throws {
        let scene: [String: Any] = ["name": "Bad", "layers": [["kind": "drawing"]]]
        var session = TwoDStudioSession()
        XCTAssertThrowsError(
            try session.execute(tool: "studio_2d_build_scene", arguments: ["scene": scene])
        ) { error in
            let message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            XCTAssertTrue(message.contains("name"), message)
        }
    }
}
