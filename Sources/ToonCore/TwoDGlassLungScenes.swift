import Foundation

// MARK: - Glass Lung sample scenes (drawn by the scene builder)

extension TwoDSceneSpec {
    /// The Glass Lung catwalk-discovery scene as a structured description an
    /// AI can build in one call: awake Kai on the observation catwalk above
    /// a glass floor, his duplicate asleep in the replica Hab-Unit below,
    /// red 05:58 clock (abstract digit blocks, no text). Stylized shape
    /// blocking — proof the studio can draw a scene, not final art.
    ///
    /// Character locks: Kai has short messy DARK hair (never white/silver)
    /// and an olive/khaki work jacket awake; the duplicate wears an
    /// off-white tee. Gloomy teal-grey / sodium-amber palette.
    public static func glassLungCatwalk() -> TwoDSceneSpec {
        // Palette
        let ink = TwoDColorValue.hex("#0B1114")
        let wall = TwoDColorValue.hex("#22333A")
        let wallDark = TwoDColorValue.hex("#16242B")
        let teal = TwoDColorValue.hex("#2E5A5E")
        let glass = TwoDColorValue.hex("#7FD4D9")
        let glassFill = TwoDColorValue.hex("#7FD4D933")
        let amber = TwoDColorValue.hex("#D99A3D")
        let skin = TwoDColorValue.hex("#D9BBA6")
        let hair = TwoDColorValue.hex("#14100E") // Kai: dark hair, locked
        let jacket = TwoDColorValue.hex("#5A5B3A") // olive/khaki work jacket
        let pants = TwoDColorValue.hex("#2C3E55")
        let tee = TwoDColorValue.hex("#E8E2D4")
        let blanket = TwoDColorValue.hex("#33555C")
        let clockRed = TwoDColorValue.hex("#E33B2E")

        func shape(
            _ type: String,
            points: [[Float]]? = nil,
            from: [Float]? = nil,
            to: [Float]? = nil,
            x: Float? = nil, y: Float? = nil,
            width: Float? = nil, height: Float? = nil,
            center: [Float]? = nil, radius: Float? = nil,
            radiusX: Float? = nil, radiusY: Float? = nil,
            color: TwoDColorValue? = nil,
            fill: TwoDColorValue? = nil,
            lineWidth: Float? = nil
        ) -> TwoDShapeSpec {
            TwoDShapeSpec(
                type: type, points: points, from: from, to: to,
                x: x, y: y, width: width, height: height,
                center: center, radius: radius, radiusX: radiusX, radiusY: radiusY,
                color: color, fill: fill, lineWidth: lineWidth
            )
        }

        // Awake Kai, standing on the catwalk (feet ~y=470), leaning on the
        // railing, looking down through the glass. `dx` shifts the pose for
        // the second drawing (a step closer to the glass edge).
        func awakeKai(dx: Float, headTilt: Float) -> [TwoDShapeSpec] {
            [
                // Legs (blue work pants) and boots
                shape("polygon", points: [
                    [760 + dx, 330], [800 + dx, 330], [795 + dx, 455], [755 + dx, 455],
                ], color: ink, fill: pants, lineWidth: 5),
                shape("polygon", points: [
                    [815 + dx, 330], [855 + dx, 330], [880 + dx, 455], [835 + dx, 455],
                ], color: ink, fill: pants, lineWidth: 5),
                shape("rectangle", x: 745 + dx, y: 450, width: 60, height: 20,
                      color: ink, fill: ink),
                shape("rectangle", x: 830 + dx, y: 450, width: 65, height: 20,
                      color: ink, fill: ink),
                // Olive work jacket torso, hunched forward
                shape("polygon", points: [
                    [745 + dx, 205], [860 + dx, 195], [875 + dx, 340],
                    [740 + dx, 345], [730 + dx, 260],
                ], color: ink, fill: jacket, lineWidth: 6),
                // Arm reaching down to the railing
                shape("polyline", points: [
                    [855 + dx, 230], [930 + dx, 300], [985 + dx, 345],
                ], color: jacket, lineWidth: 34),
                shape("polyline", points: [
                    [855 + dx, 230], [930 + dx, 300], [985 + dx, 345],
                ], color: ink, lineWidth: 5),
                shape("circle", center: [990 + dx, 348], radius: 17,
                      color: ink, fill: skin, lineWidth: 4),
                // Head: skin, then dark messy hair cap (never white/silver)
                shape("ellipse", center: [815 + dx + headTilt, 150],
                      radiusX: 46, radiusY: 54, color: ink, fill: skin, lineWidth: 5),
                shape("polygon", points: [
                    [768 + dx + headTilt, 150], [772 + dx + headTilt, 105],
                    [800 + dx + headTilt, 88], [818 + dx + headTilt, 102],
                    [845 + dx + headTilt, 90], [862 + dx + headTilt, 118],
                    [858 + dx + headTilt, 152], [838 + dx + headTilt, 128],
                    [812 + dx + headTilt, 136], [788 + dx + headTilt, 126],
                ], color: ink, fill: hair, lineWidth: 4),
                // Eye looking down through the glass
                shape("circle", center: [838 + dx + headTilt, 158], radius: 6,
                      fill: ink),
            ]
        }

        let background: [TwoDShapeSpec] = [
            shape("rectangle", x: 0, y: 0, width: 1920, height: 1080,
                  fill: wallDark, lineWidth: 1),
            // Back wall panels and pipes above the duplicate room
            shape("rectangle", x: 0, y: 0, width: 1920, height: 520,
                  fill: wall, lineWidth: 1),
            shape("line", from: [0, 130], to: [1920, 130], color: ink, lineWidth: 4),
            shape("line", from: [0, 300], to: [1920, 300], color: ink, lineWidth: 4),
            shape("line", from: [240, 0], to: [240, 520], color: ink, lineWidth: 4),
            shape("line", from: [1680, 0], to: [1680, 520], color: ink, lineWidth: 4),
            shape("polyline", points: [[120, 60], [1800, 60], [1800, 110]],
                  color: teal, lineWidth: 22),
            shape("circle", center: [1800, 150], radius: 34,
                  color: ink, fill: amber, lineWidth: 5),
            // Amber work light glow slit
            shape("rectangle", x: 1480, y: 40, width: 260, height: 16,
                  fill: amber, lineWidth: 1),
        ]

        // Replica Hab-Unit below the glass floor (room interior y 620...1030)
        let duplicateRoom: [TwoDShapeSpec] = [
            shape("rectangle", x: 420, y: 620, width: 1080, height: 410,
                  color: ink, fill: TwoDColorValue.hex("#2A3F45"), lineWidth: 6),
            // Floor boards
            shape("line", from: [420, 950], to: [1500, 950], color: ink, lineWidth: 4),
            shape("line", from: [420, 990], to: [1500, 990], color: ink, lineWidth: 3),
            // Cot frame and mattress
            shape("rectangle", x: 620, y: 850, width: 640, height: 34,
                  color: ink, fill: TwoDColorValue.hex("#8A8D84"), lineWidth: 5),
            shape("line", from: [650, 884], to: [650, 950], color: ink, lineWidth: 10),
            shape("line", from: [1230, 884], to: [1230, 950], color: ink, lineWidth: 10),
            shape("rectangle", x: 620, y: 818, width: 640, height: 36,
                  color: ink, fill: tee, lineWidth: 4),
            // Pillow
            shape("rectangle", x: 645, y: 792, width: 150, height: 42,
                  color: ink, fill: tee, lineWidth: 4),
            // Sleeping duplicate Kai: dark hair on the pillow, off-white tee,
            // blanket over the body. Same face, calmly asleep.
            shape("ellipse", center: [735, 782], radiusX: 48, radiusY: 40,
                  color: ink, fill: skin, lineWidth: 5),
            shape("polygon", points: [
                [688, 782], [692, 748], [722, 734], [742, 746],
                [768, 736], [784, 760], [780, 786], [752, 766], [716, 768],
            ], color: ink, fill: hair, lineWidth: 4),
            // Closed eye
            shape("line", from: [742, 786], to: [764, 788], color: ink, lineWidth: 5),
            shape("polygon", points: [
                [785, 790], [900, 778], [920, 830], [790, 838],
            ], color: ink, fill: tee, lineWidth: 5),
            shape("polygon", points: [
                [895, 782], [1255, 800], [1260, 852], [905, 845],
            ], color: ink, fill: blanket, lineWidth: 5),
            // Red 05:58 clock: housing + abstract digit blocks (no text)
            shape("rectangle", x: 1330, y: 700, width: 150, height: 64,
                  color: clockRed, fill: ink, lineWidth: 5),
            shape("rectangle", x: 1346, y: 716, width: 22, height: 32, fill: clockRed),
            shape("rectangle", x: 1376, y: 716, width: 22, height: 32, fill: clockRed),
            shape("circle", center: [1412, 724], radius: 5, fill: clockRed),
            shape("circle", center: [1412, 742], radius: 5, fill: clockRed),
            shape("rectangle", x: 1426, y: 716, width: 22, height: 32, fill: clockRed),
            // Ceiling vent / aperture the duplicate does not know about
            shape("rectangle", x: 900, y: 632, width: 220, height: 26,
                  color: ink, fill: wallDark, lineWidth: 4),
            shape("line", from: [930, 632], to: [930, 658], color: teal, lineWidth: 5),
            shape("line", from: [980, 632], to: [980, 658], color: teal, lineWidth: 5),
            shape("line", from: [1030, 632], to: [1030, 658], color: teal, lineWidth: 5),
            shape("line", from: [1080, 632], to: [1080, 658], color: teal, lineWidth: 5),
        ]

        let glassFloor: [TwoDShapeSpec] = [
            shape("rectangle", x: 360, y: 520, width: 1200, height: 100,
                  color: glass, fill: glassFill, lineWidth: 6),
            // Panel seams
            shape("line", from: [660, 520], to: [660, 620], color: glass, lineWidth: 5),
            shape("line", from: [960, 520], to: [960, 620], color: glass, lineWidth: 5),
            shape("line", from: [1260, 520], to: [1260, 620], color: glass, lineWidth: 5),
            // Diagonal reflections
            shape("line", from: [480, 612], to: [760, 528], color: glass, lineWidth: 7),
            shape("line", from: [1080, 612], to: [1360, 528], color: glass, lineWidth: 7),
        ]

        var catwalk: [TwoDShapeSpec] = [
            // Grate platform Kai stands on
            shape("rectangle", x: 300, y: 468, width: 1320, height: 26,
                  color: ink, fill: TwoDColorValue.hex("#3A4A4F"), lineWidth: 5),
            // Support struts down to the glass frame
            shape("line", from: [420, 494], to: [420, 560], color: ink, lineWidth: 12),
            shape("line", from: [1500, 494], to: [1500, 560], color: ink, lineWidth: 12),
            // Railing top bar (Kai's hand rests on it) and mid bar
            shape("line", from: [340, 345], to: [1580, 345], color: amber, lineWidth: 9),
            shape("line", from: [340, 405], to: [1580, 405], color: teal, lineWidth: 6),
        ]
        // Railing uprights
        for x in stride(from: Float(360), through: 1560, by: 120) {
            catwalk.append(shape(
                "line", from: [x, 345], to: [x, 468], color: teal, lineWidth: 7
            ))
        }
        // Grate ticks
        for x in stride(from: Float(340), through: 1580, by: 60) {
            catwalk.append(shape(
                "line", from: [x, 472], to: [x + 26, 490], color: ink, lineWidth: 4
            ))
        }

        return TwoDSceneSpec(
            name: "Glass Lung EP01 - Catwalk Discovery",
            width: 1920,
            height: 1080,
            fps: 24,
            startFrame: 0,
            endFrame: 47,
            backgroundColor: wallDark,
            // Slow push-in toward Kai and the glass floor, film finish on.
            camera: [
                TwoDCameraKeySpec(frame: 0, center: [960, 540], zoom: 1,
                                  interpolation: "ease"),
                TwoDCameraKeySpec(frame: 47, center: [900, 520], zoom: 1.18,
                                  interpolation: "ease"),
            ],
            look: .preset("glass-lung"),
            layers: [
                TwoDLayerSpec(
                    name: "Background - catwalk void",
                    parallax: 0.55,
                    cels: [TwoDCelSpec(frame: 0, hold: 48, shapes: background)]
                ),
                TwoDLayerSpec(
                    name: "Duplicate Hab-Unit - duplicate Kai asleep (dark hair)",
                    parallax: 0.75,
                    cels: [TwoDCelSpec(frame: 0, hold: 48, shapes: duplicateRoom)]
                ),
                TwoDLayerSpec(
                    name: "Glass floor panels",
                    parallax: 0.9,
                    cels: [TwoDCelSpec(frame: 0, hold: 48, shapes: glassFloor)]
                ),
                TwoDLayerSpec(
                    name: "Observation catwalk and railing",
                    cels: [TwoDCelSpec(frame: 0, hold: 48, shapes: catwalk)]
                ),
                TwoDLayerSpec(
                    name: "Kai awake (dark hair, olive jacket)",
                    cels: [
                        TwoDCelSpec(frame: 0, hold: 24, shapes: awakeKai(dx: 0, headTilt: 0)),
                        TwoDCelSpec(frame: 24, hold: 24, shapes: awakeKai(dx: 36, headTilt: 10)),
                    ]
                ),
            ]
        )
    }
}
