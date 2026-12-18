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

// MARK: - Shared drawing helpers (Sheets 10-15)
//
// The scenes after the catwalk share one cast and one corridor, so
// they share pose/set helpers. Colors are GlassLungPalette names wherever
// the palette has the color; shade colors and translucent light are hex.
// Character locks: Kai short messy DARK hair (never white/silver), olive/
// khaki work jacket, blue work pants. Animated layers draw on twos: a new
// drawing every 2 frames at 24 fps, 48 frames per scene.

private enum GL {
    static let ink = TwoDColorValue.hex("ink")
    static let wallDark = TwoDColorValue.hex("wall-dark")
    static let wall = TwoDColorValue.hex("wall")
    static let teal = TwoDColorValue.hex("teal-grey")
    static let slate = TwoDColorValue.hex("slate")
    static let cyan = TwoDColorValue.hex("sickly-cyan")
    static let amber = TwoDColorValue.hex("sodium-amber")
    static let skin = TwoDColorValue.hex("kai-skin")
    static let hair = TwoDColorValue.hex("kai-hair")
    static let jacket = TwoDColorValue.hex("kai-jacket")
    static let pants = TwoDColorValue.hex("kai-pants")
    static let tee = TwoDColorValue.hex("kai-tee")
    static let blanket = TwoDColorValue.hex("blanket")
    // Two-tone cel shades and light, not in the named palette.
    static let jacketShade = TwoDColorValue.hex("#3E3F28")
    static let pantsShade = TwoDColorValue.hex("#1D2B3D")
    static let skinShade = TwoDColorValue.hex("#B98F74")
    static let guardUniform = TwoDColorValue.hex("#33506E")
    static let guardShade = TwoDColorValue.hex("#22374E")
    static let beam = TwoDColorValue.hex("#F2C8794D")
    static let beamCore = TwoDColorValue.hex("#FFE3A866")
    static let glassFill = TwoDColorValue.hex("#7FD4D92E")
    static let warm = TwoDColorValue.hex("#F5C97B")
    static let warmDeep = TwoDColorValue.hex("#C98A3D")
    static let rust = TwoDColorValue.hex("#7A4A2E")
}

private func glShape(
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
    shade: TwoDColorValue? = nil,
    lineWidth: Float? = nil
) -> TwoDShapeSpec {
    TwoDShapeSpec(
        type: type, points: points, from: from, to: to,
        x: x, y: y, width: width, height: height,
        center: center, radius: radius, radiusX: radiusX, radiusY: radiusY,
        color: color, fill: fill, shade: shade,
        shadeOffset: shade == nil ? nil : [12, 16],
        lineWidth: lineWidth
    )
}

private func glLerp(_ a: Float, _ b: Float, _ t: Float) -> Float {
    a + (b - a) * min(max(t, 0), 1)
}

/// Smooth 0...1 progress of `frame` through the range `a...b`.
private func glSeg(_ frame: Int, _ a: Int, _ b: Int) -> Float {
    let t = min(max(Float(frame - a) / Float(max(b - a, 1)), 0), 1)
    return t * t * (3 - 2 * t)
}

/// Cels on twos for a 48-frame scene: drawings at 0, 2, ..., 46, hold 2.
private func glOnTwos(_ make: (Int) -> [TwoDShapeSpec]) -> [TwoDCelSpec] {
    stride(from: 0, through: 46, by: 2).map {
        TwoDCelSpec(frame: $0, hold: 2, shapes: make($0))
    }
}

/// Kai's head: skin, messy dark hair cap (locked, never white/silver),
/// eyes glancing toward `look` (-1 left, +1 right).
private func glKaiHead(cx: Float, cy: Float, s: Float, look: Float) -> [TwoDShapeSpec] {
    let rx = 54 * s, ry = 62 * s
    let hairPoints: [[Float]] = [
        [-1.02, 0.05], [-0.95, -0.62], [-0.55, -1.02], [-0.28, -0.78],
        [0.02, -1.08], [0.3, -0.8], [0.68, -0.95], [0.98, -0.45],
        [0.92, 0.12], [0.55, -0.28], [0.12, -0.12], [-0.35, -0.3],
        [-0.72, -0.18],
    ].map { [cx + $0[0] * rx, cy + $0[1] * ry] }
    let eyeY = cy + 0.12 * ry
    let eyeDX = look * 12 * s
    return [
        glShape("ellipse", center: [cx, cy], radiusX: rx, radiusY: ry,
                color: GL.ink, fill: GL.skin, shade: GL.skinShade, lineWidth: 5),
        glShape("polygon", points: hairPoints,
                color: GL.ink, fill: GL.hair, lineWidth: 4),
        glShape("circle", center: [cx - 22 * s + eyeDX, eyeY], radius: 6 * s, fill: GL.ink),
        glShape("circle", center: [cx + 22 * s + eyeDX, eyeY], radius: 6 * s, fill: GL.ink),
        glShape("line", from: [cx - 34 * s + eyeDX, eyeY - 20 * s],
                to: [cx - 12 * s + eyeDX, eyeY - 14 * s], color: GL.ink, lineWidth: 5),
        glShape("line", from: [cx + 34 * s + eyeDX, eyeY - 20 * s],
                to: [cx + 12 * s + eyeDX, eyeY - 14 * s], color: GL.ink, lineWidth: 5),
        glShape("line", from: [cx - 10 * s + eyeDX, cy + 0.58 * ry],
                to: [cx + 12 * s + eyeDX, cy + 0.58 * ry], color: GL.ink, lineWidth: 4),
    ]
}

/// Kai low-crawling on the catwalk grate, facing right. `y` is the floor,
/// `phase` alternates the reaching arm and trailing knee.
private func glCrawlingKai(x: Float, y: Float, s: Float, phase: Float) -> [TwoDShapeSpec] {
    let swing = sin(phase) * 34 * s
    var shapes: [TwoDShapeSpec] = [
        // Trailing leg (blue work pants), knee on the grate, boot behind.
        glShape("polygon", points: [
            [x - 70 * s, y - 120 * s], [x - 150 * s, y - 60 * s],
            [x - 215 * s, y - 8 * s], [x - 120 * s, y - 4 * s],
            [x - 40 * s, y - 55 * s],
        ], color: GL.ink, fill: GL.pants, shade: GL.pantsShade, lineWidth: 5),
        glShape("rectangle", x: x - 265 * s, y: y - 26 * s,
                width: 62 * s, height: 24 * s, color: GL.ink, fill: GL.ink),
        // Front knee planted under the hips.
        glShape("polygon", points: [
            [x - 30 * s, y - 130 * s], [x + 55 * s, y - 95 * s],
            [x + 60 * s, y - 6 * s], [x - 25 * s, y - 6 * s],
        ], color: GL.ink, fill: GL.pants, shade: GL.pantsShade, lineWidth: 5),
        // Olive jacket torso, sloped down toward the shoulders.
        glShape("polygon", points: [
            [x - 115 * s, y - 150 * s], [x + 60 * s, y - 225 * s],
            [x + 140 * s, y - 195 * s], [x + 105 * s, y - 95 * s],
            [x - 45 * s, y - 70 * s],
        ], color: GL.ink, fill: GL.jacket, shade: GL.jacketShade, lineWidth: 6),
        // Far arm planted on the grate.
        glShape("polyline", points: [
            [x + 85 * s, y - 185 * s], [x + 95 * s, y - 95 * s],
            [x + 130 * s - swing, y - 8 * s],
        ], color: GL.jacketShade, lineWidth: 30 * s),
        glShape("circle", center: [x + 138 * s - swing, y - 8 * s], radius: 17 * s,
                color: GL.ink, fill: GL.skin, lineWidth: 4),
        // Near arm reaching forward, alternating with the crawl.
        glShape("polyline", points: [
            [x + 115 * s, y - 175 * s], [x + 175 * s, y - 100 * s],
            [x + 225 * s + swing, y - 10 * s],
        ], color: GL.jacket, lineWidth: 34 * s),
        glShape("circle", center: [x + 235 * s + swing, y - 10 * s], radius: 18 * s,
                color: GL.ink, fill: GL.skin, lineWidth: 4),
    ]
    shapes += glKaiHead(cx: x + 172 * s, cy: y - 228 * s, s: s, look: 0.6)
    return shapes
}

/// Kai curled seated against a wall, knees up, arms wrapped; the near hand
/// rises to cover his mouth as `handToMouth` goes 0...1.
private func glCurledKai(
    x: Float, y: Float, s: Float, handToMouth: Float, tremble: Float, look: Float
) -> [TwoDShapeSpec] {
    let dx = tremble
    let mouth: [Float] = [x + dx + look * 14 * s, y - 302 * s]
    let hand: [Float] = [
        glLerp(x + dx + 60 * s, mouth[0], handToMouth),
        glLerp(y - 150 * s, mouth[1], handToMouth),
    ]
    var shapes: [TwoDShapeSpec] = [
        // Hunched olive jacket torso behind the knees.
        glShape("polygon", points: [
            [x + dx - 105 * s, y - 60 * s], [x + dx - 95 * s, y - 265 * s],
            [x + dx - 10 * s, y - 320 * s], [x + dx + 85 * s, y - 285 * s],
            [x + dx + 95 * s, y - 120 * s],
        ], color: GL.ink, fill: GL.jacket, shade: GL.jacketShade, lineWidth: 6),
        // Knees up (blue work pants), shins down to boots on the grate.
        glShape("polygon", points: [
            [x + dx - 115 * s, y - 40 * s], [x + dx - 95 * s, y - 205 * s],
            [x + dx - 15 * s, y - 215 * s], [x + dx - 5 * s, y - 30 * s],
        ], color: GL.ink, fill: GL.pants, shade: GL.pantsShade, lineWidth: 5),
        glShape("polygon", points: [
            [x + dx + 5 * s, y - 35 * s], [x + dx + 35 * s, y - 195 * s],
            [x + dx + 115 * s, y - 185 * s], [x + dx + 120 * s, y - 25 * s],
        ], color: GL.ink, fill: GL.pants, shade: GL.pantsShade, lineWidth: 5),
        glShape("rectangle", x: x + dx - 130 * s, y: y - 24 * s,
                width: 66 * s, height: 24 * s, color: GL.ink, fill: GL.ink),
        glShape("rectangle", x: x + dx + 55 * s, y: y - 24 * s,
                width: 70 * s, height: 24 * s, color: GL.ink, fill: GL.ink),
        // Far arm wrapped around the shins.
        glShape("polyline", points: [
            [x + dx - 70 * s, y - 260 * s], [x + dx - 95 * s, y - 165 * s],
            [x + dx + 30 * s, y - 140 * s],
        ], color: GL.jacketShade, lineWidth: 30 * s),
    ]
    shapes += glKaiHead(cx: x + dx + 5 * s, cy: y - 348 * s, s: s, look: look)
    // Near arm: wrapped low, then hand clamped over the mouth.
    shapes.append(glShape("polyline", points: [
        [x + dx + 70 * s, y - 255 * s],
        [glLerp(x + dx + 105 * s, x + dx + 85 * s, handToMouth),
         glLerp(y - 165 * s, y - 205 * s, handToMouth)],
        hand,
    ], color: GL.jacket, lineWidth: 32 * s))
    shapes.append(glShape("ellipse", center: hand, radiusX: 30 * s, radiusY: 23 * s,
                          color: GL.ink, fill: GL.skin, shade: GL.skinShade, lineWidth: 4))
    if handToMouth > 0.5 {
        // Fingers pressed over the mouth.
        for i in 0..<3 {
            let fx = mouth[0] - 16 * s + Float(i) * 16 * s
            shapes.append(glShape(
                "line", from: [fx, mouth[1] - 17 * s], to: [fx + 4 * s, mouth[1] + 15 * s],
                color: GL.ink, lineWidth: 3))
        }
    }
    return shapes
}

/// Kai kneeling upright working a latch to his right; `rise` lifts him
/// toward standing as he slips through the door.
private func glKneelingKai(
    x: Float, y: Float, s: Float, rise: Float, look: Float, reach: Float
) -> [TwoDShapeSpec] {
    let hipY = y - glLerp(150, 235, rise) * s
    let shoulderY = hipY - 185 * s
    let latchHand: [Float] = [
        glLerp(x + 95 * s, x + 205 * s, reach),
        glLerp(shoulderY + 120 * s, shoulderY + 55 * s, reach),
    ]
    var shapes: [TwoDShapeSpec] = [
        // Kneeling leg (blue work pants) and planted boot.
        glShape("polygon", points: [
            [x - 60 * s, hipY], [x - 95 * s, y - 30 * s],
            [x - 20 * s, y - 18 * s], [x + 15 * s, hipY + 30 * s],
        ], color: GL.ink, fill: GL.pants, shade: GL.pantsShade, lineWidth: 5),
        glShape("polygon", points: [
            [x + 5 * s, hipY], [x + 85 * s, glLerp(y - 120 * s, y - 215 * s, rise)],
            [x + 105 * s, y - 22 * s], [x + 35 * s, y - 18 * s],
        ], color: GL.ink, fill: GL.pants, shade: GL.pantsShade, lineWidth: 5),
        glShape("rectangle", x: x + 55 * s, y: y - 24 * s,
                width: 68 * s, height: 24 * s, color: GL.ink, fill: GL.ink),
        // Olive jacket torso, leaning into the door.
        glShape("polygon", points: [
            [x - 75 * s, hipY + 25 * s], [x - 60 * s, shoulderY],
            [x + 55 * s, shoulderY - 15 * s], [x + 85 * s, hipY + 15 * s],
        ], color: GL.ink, fill: GL.jacket, shade: GL.jacketShade, lineWidth: 6),
        // Far arm braced low.
        glShape("polyline", points: [
            [x - 45 * s, shoulderY + 35 * s], [x - 85 * s, shoulderY + 130 * s],
            [x - 55 * s, hipY + 45 * s],
        ], color: GL.jacketShade, lineWidth: 30 * s),
        glShape("circle", center: [x - 52 * s, hipY + 50 * s], radius: 17 * s,
                color: GL.ink, fill: GL.skin, lineWidth: 4),
        // Near arm working the latch.
        glShape("polyline", points: [
            [x + 55 * s, shoulderY + 30 * s],
            [glLerp(x + 95 * s, x + 150 * s, reach), shoulderY + 95 * s],
            latchHand,
        ], color: GL.jacket, lineWidth: 34 * s),
        glShape("circle", center: latchHand, radius: 19 * s,
                color: GL.ink, fill: GL.skin, lineWidth: 4),
    ]
    shapes += glKaiHead(cx: x + 25 * s, cy: shoulderY - 75 * s, s: s, look: look)
    return shapes
}

/// Where the guard's flashlight hand sits, so the beam layer (drawn under
/// the characters) can aim from the same point the guard layer draws.
private func glGuardTorchHand(x: Float, y: Float, s: Float, crouch: Float) -> [Float] {
    [x + 128 * s, y - glLerp(245, 185, crouch) * s]
}

/// Masked Sector 26 guard: blue uniform, cap, black face mask, flashlight
/// in the near hand, radio rising to the ear as `radio` goes 0...1.
/// `silhouette` renders him as the approaching shadow (ink fills, amber
/// eye glints) for Sheet 10. `y` is the floor, `step` swings the legs.
private func glGuard(
    x: Float, y: Float, s: Float, crouch: Float, radio: Float,
    step: Float, silhouette: Bool = false
) -> [TwoDShapeSpec] {
    let uniform = silhouette ? GL.ink : GL.guardUniform
    let uniformShade = silhouette ? GL.wallDark : GL.guardShade
    let hipY = y - glLerp(225, 160, crouch) * s
    let shoulderY = hipY - glLerp(185, 150, crouch) * s
    let swing = sin(step) * 42 * s * (1 - crouch)
    let torch = glGuardTorchHand(x: x, y: y, s: s, crouch: crouch)
    let radioHand: [Float] = [
        glLerp(x - 95 * s, x - 48 * s, radio),
        glLerp(hipY + 40 * s, shoulderY - 55 * s, radio),
    ]
    var shapes: [TwoDShapeSpec] = [
        // Legs and heavy boots.
        glShape("polygon", points: [
            [x - 52 * s, hipY], [x - 8 * s, hipY],
            [x - 28 * s - swing, y - 26 * s], [x - 72 * s - swing, y - 26 * s],
        ], color: GL.ink, fill: uniform, shade: uniformShade, lineWidth: 5),
        glShape("polygon", points: [
            [x + 8 * s, hipY], [x + 54 * s, hipY],
            [x + 78 * s + swing, y - 26 * s], [x + 34 * s + swing, y - 26 * s],
        ], color: GL.ink, fill: uniform, shade: uniformShade, lineWidth: 5),
        glShape("rectangle", x: x - 88 * s - swing, y: y - 28 * s,
                width: 72 * s, height: 28 * s, color: GL.ink, fill: GL.ink),
        glShape("rectangle", x: x + 28 * s + swing, y: y - 28 * s,
                width: 76 * s, height: 28 * s, color: GL.ink, fill: GL.ink),
        // Uniform torso, belt, badge.
        glShape("polygon", points: [
            [x - 72 * s, hipY + 18 * s], [x - 66 * s, shoulderY],
            [x + 62 * s, shoulderY - 8 * s], [x + 74 * s, hipY + 18 * s],
        ], color: GL.ink, fill: uniform, shade: uniformShade, lineWidth: 6),
        glShape("rectangle", x: x - 70 * s, y: hipY - 6 * s,
                width: 142 * s, height: 22 * s, color: GL.ink, fill: GL.ink),
        glShape("circle", center: [x + 38 * s, shoulderY + 48 * s], radius: 13 * s,
                color: GL.ink, fill: silhouette ? GL.ink : GL.amber, lineWidth: 3),
        // Radio arm (far side), hand rising to the ear.
        glShape("polyline", points: [
            [x - 58 * s, shoulderY + 30 * s],
            [x - 105 * s, glLerp(shoulderY + 115 * s, shoulderY + 40 * s, radio)],
            radioHand,
        ], color: uniformShade, lineWidth: 32 * s),
        glShape("rectangle", x: radioHand[0] - 13 * s, y: radioHand[1] - 34 * s,
                width: 26 * s, height: 44 * s, color: GL.ink, fill: GL.ink),
        glShape("line", from: [radioHand[0] + 6 * s, radioHand[1] - 34 * s],
                to: [radioHand[0] + 16 * s, radioHand[1] - 78 * s],
                color: GL.ink, lineWidth: 5),
        // Flashlight arm (near side) and the torch itself.
        glShape("polyline", points: [
            [x + 55 * s, shoulderY + 28 * s],
            [x + 105 * s, shoulderY + 105 * s],
            torch,
        ], color: uniform, lineWidth: 34 * s),
        glShape("rectangle", x: torch[0] - 8 * s, y: torch[1] - 13 * s,
                width: 46 * s, height: 26 * s, color: GL.ink, fill: GL.ink),
        glShape("circle", center: [torch[0] + 40 * s, torch[1]], radius: 11 * s,
                fill: GL.warm),
    ]
    // Head: cap, eye strip, black mask over nose and mouth.
    let headCX = x + 4 * s, headCY = shoulderY - 62 * s
    shapes += [
        glShape("ellipse", center: [headCX, headCY], radiusX: 46 * s, radiusY: 54 * s,
                color: GL.ink, fill: silhouette ? GL.ink : GL.skin, lineWidth: 5),
        glShape("polygon", points: [
            [headCX - 48 * s, headCY + 2 * s], [headCX + 48 * s, headCY + 2 * s],
            [headCX + 36 * s, headCY + 54 * s], [headCX - 36 * s, headCY + 54 * s],
        ], color: GL.ink, fill: GL.ink, lineWidth: 4),
        glShape("circle", center: [headCX - 18 * s, headCY - 12 * s], radius: 6 * s,
                fill: silhouette ? GL.amber : GL.ink),
        glShape("circle", center: [headCX + 20 * s, headCY - 12 * s], radius: 6 * s,
                fill: silhouette ? GL.amber : GL.ink),
        glShape("polygon", points: [
            [headCX - 52 * s, headCY - 28 * s], [headCX - 40 * s, headCY - 72 * s],
            [headCX + 42 * s, headCY - 72 * s], [headCX + 52 * s, headCY - 28 * s],
        ], color: GL.ink, fill: uniform, shade: uniformShade, lineWidth: 5),
        glShape("polygon", points: [
            [headCX + 30 * s, headCY - 34 * s], [headCX + 92 * s, headCY - 24 * s],
            [headCX + 88 * s, headCY - 12 * s], [headCX + 34 * s, headCY - 18 * s],
        ], color: GL.ink, fill: uniformShade, lineWidth: 4),
        glShape("circle", center: [headCX, headCY - 52 * s], radius: 10 * s,
                color: GL.ink, fill: silhouette ? GL.ink : GL.amber, lineWidth: 3),
    ]
    if radio > 0.6 {
        // Radio chatter arcs by the antenna ("Sector 26 clear...").
        for i in 0..<2 {
            let r = (26 + Float(i) * 22) * s
            shapes.append(glShape("polyline", points: [
                [radioHand[0] - r, radioHand[1] - 70 * s],
                [radioHand[0] - r - 14 * s, radioHand[1] - 92 * s],
                [radioHand[0] - r, radioHand[1] - 114 * s],
            ], color: GL.cyan, lineWidth: 5))
        }
    }
    return shapes
}

/// Flashlight beam: translucent cone, brighter core, pool where it lands.
private func glBeam(from: [Float], to: [Float], spread: Float) -> [TwoDShapeSpec] {
    [
        glShape("polygon", points: [
            from, [to[0], to[1] - spread], [to[0] + spread * 0.7, to[1] + spread * 0.35],
        ], fill: GL.beam),
        glShape("polygon", points: [
            from, [to[0], to[1] - spread * 0.45],
            [to[0] + spread * 0.35, to[1] + spread * 0.18],
        ], fill: GL.beamCore),
        glShape("ellipse", center: to, radiusX: spread * 1.35, radiusY: spread * 0.36,
                fill: GL.beamCore),
        glShape("circle", center: from, radius: 26, fill: GL.beamCore),
    ]
}

/// One-point catwalk corridor: truss walls, converging railings, grate
/// floor, dark doorway at the vanishing point.
private func glCorridor(vx: Float, vy: Float) -> [TwoDShapeSpec] {
    var shapes: [TwoDShapeSpec] = [
        glShape("rectangle", x: 0, y: 0, width: 1920, height: 1080, fill: GL.wallDark),
        // Ceiling, side walls, floor planes.
        glShape("polygon", points: [[0, 0], [1920, 0], [vx + 190, vy - 190], [vx - 190, vy - 190]],
                fill: GL.wallDark),
        glShape("polygon", points: [[0, 0], [vx - 190, vy - 190], [vx - 190, vy + 210], [0, 1080]],
                fill: GL.wall),
        glShape("polygon", points: [[1920, 0], [vx + 190, vy - 190], [vx + 190, vy + 210], [1920, 1080]],
                fill: GL.wall),
        glShape("polygon", points: [[0, 1080], [vx - 190, vy + 210], [vx + 190, vy + 210], [1920, 1080]],
                color: GL.ink, fill: GL.slate, lineWidth: 4),
        // Far doorway, near-black with an amber slit.
        glShape("rectangle", x: vx - 105, y: vy - 165, width: 210, height: 375,
                color: GL.ink, fill: GL.ink, lineWidth: 5),
        glShape("rectangle", x: vx - 60, y: vy - 140, width: 120, height: 12, fill: GL.amber),
    ]
    // Truss diagonals on both walls.
    for i in 0..<4 {
        let t0 = Float(i) / 4, t1 = Float(i + 1) / 4
        func wallPoint(side: Float, t: Float, top: Bool) -> [Float] {
            let edgeX = side < 0 ? Float(0) : Float(1920)
            let farX = vx + side * 190
            let edgeY: Float = top ? 60 : 1010
            let farY = top ? vy - 170 : vy + 195
            return [glLerp(edgeX, farX, t), glLerp(edgeY, farY, t)]
        }
        for side: Float in [-1, 1] {
            shapes.append(glShape("line", from: wallPoint(side: side, t: t0, top: true),
                                  to: wallPoint(side: side, t: t1, top: false),
                                  color: GL.teal, lineWidth: 13))
            shapes.append(glShape("line", from: wallPoint(side: side, t: t0, top: false),
                                  to: wallPoint(side: side, t: t1, top: true),
                                  color: GL.teal, lineWidth: 13))
            shapes.append(glShape("line", from: wallPoint(side: side, t: t0, top: true),
                                  to: wallPoint(side: side, t: t0, top: false),
                                  color: GL.ink, lineWidth: 10))
        }
    }
    // Railings converging to the vanishing point, with uprights.
    for side: Float in [-1, 1] {
        let edgeX = side < 0 ? Float(30) : Float(1890)
        for railY: Float in [560, 700] {
            shapes.append(glShape(
                "line", from: [edgeX, railY],
                to: [vx + side * 185, vy + (railY - 700) * 0.32],
                color: GL.amber, lineWidth: 8))
        }
        for i in 0...5 {
            let t = Float(i) / 5
            let ux = glLerp(edgeX, vx + side * 185, t)
            shapes.append(glShape(
                "line", from: [ux, glLerp(560, vy - 45, t)],
                to: [ux, glLerp(905, vy + 205, t)], color: GL.teal, lineWidth: 8))
        }
    }
    // Grate lines across the floor, spacing tightening with distance.
    for i in 0..<7 {
        let t = pow(Float(i) / 7, 1.6)
        let gy = glLerp(1055, vy + 218, t)
        let inset = glLerp(40, vx - 185, t)
        shapes.append(glShape("line", from: [inset, gy], to: [1920 - inset, gy],
                              color: GL.ink, lineWidth: 4))
    }
    return shapes
}

/// Foreground pipe cluster Kai hides behind: verticals, joint bands, valve.
private func glPipes(x: Float) -> [TwoDShapeSpec] {
    var shapes: [TwoDShapeSpec] = []
    let columns: [(Float, Float, TwoDColorValue)] = [
        (0, 74, GL.teal), (92, 54, GL.slate), (164, 88, GL.teal),
    ]
    for (offset, width, fill) in columns {
        shapes.append(glShape("rectangle", x: x + offset, y: -20,
                              width: width, height: 1120,
                              color: GL.ink, fill: fill, shade: GL.wallDark, lineWidth: 6))
        for bandY: Float in [210, 520, 830] {
            shapes.append(glShape("rectangle", x: x + offset - 7, y: bandY,
                                  width: width + 14, height: 34,
                                  color: GL.ink, fill: GL.slate, lineWidth: 5))
        }
    }
    // Valve wheel on the widest pipe.
    let valve: [Float] = [x + 208, 400]
    shapes.append(glShape("circle", center: valve, radius: 58,
                          color: GL.rust, lineWidth: 13))
    for angle in stride(from: Float(0), to: 180, by: 60) {
        let rad = angle * .pi / 180
        shapes.append(glShape(
            "line",
            from: [valve[0] - 54 * cos(rad), valve[1] - 54 * sin(rad)],
            to: [valve[0] + 54 * cos(rad), valve[1] + 54 * sin(rad)],
            color: GL.rust, lineWidth: 9))
    }
    // Junction box with a red indicator.
    shapes.append(glShape("rectangle", x: x - 118, y: 300, width: 96, height: 128,
                          color: GL.ink, fill: GL.slate, shade: GL.wallDark, lineWidth: 5))
    shapes.append(glShape("circle", center: [x - 70, 338], radius: 11,
                          fill: TwoDColorValue.hex("clock-red")))
    return shapes
}

/// Kai running facing right, leaning into the run; `phase` strides the
/// legs and pumps the far arm, the near hand stays out for the railing.
/// `y` is the tread under his feet.
private func glRunningKai(
    x: Float, y: Float, s: Float, phase: Float, look: Float
) -> [TwoDShapeSpec] {
    let stride = sin(phase)
    let lift = abs(cos(phase))
    let hip: [Float] = [x, y - 238 * s]
    let frontFoot: [Float] = [x + (105 + 95 * stride) * s, y - 12 * s - 46 * lift * s]
    let backFoot: [Float] = [x + (-95 - 85 * stride) * s, y - 10 * s - 30 * (1 - lift) * s]
    let frontKnee: [Float] = [x + (70 + 55 * stride) * s, y - 128 * s]
    let backKnee: [Float] = [x + (-55 - 40 * stride) * s, y - 140 * s]
    var shapes: [TwoDShapeSpec] = [
        // Far leg trailing, near leg driving (blue work pants), sneakers.
        glShape("polyline", points: [hip, backKnee, backFoot],
                color: GL.pantsShade, lineWidth: 46 * s),
        glShape("polyline", points: [hip, frontKnee, frontFoot],
                color: GL.pants, lineWidth: 50 * s),
        glShape("rectangle", x: backFoot[0] - 16 * s, y: backFoot[1] - 12 * s,
                width: 72 * s, height: 24 * s, color: GL.ink, fill: GL.tee, lineWidth: 4),
        glShape("rectangle", x: frontFoot[0] - 10 * s, y: frontFoot[1] - 12 * s,
                width: 76 * s, height: 24 * s, color: GL.ink, fill: GL.tee, lineWidth: 4),
        // Olive jacket torso pitched forward over the hips.
        glShape("polygon", points: [
            [x - 78 * s, y - 262 * s], [x - 38 * s, y - 408 * s],
            [x + 78 * s, y - 432 * s], [x + 112 * s, y - 292 * s],
            [x + 38 * s, y - 222 * s],
        ], color: GL.ink, fill: GL.jacket, shade: GL.jacketShade, lineWidth: 6),
        // Far arm pumping back.
        glShape("polyline", points: [
            [x - 28 * s, y - 392 * s],
            [x - 92 * s - 30 * stride * s, y - 318 * s],
            [x - 58 * s - 44 * stride * s, y - 252 * s],
        ], color: GL.jacketShade, lineWidth: 30 * s),
        glShape("circle", center: [x - 56 * s - 44 * stride * s, y - 248 * s],
                radius: 17 * s, color: GL.ink, fill: GL.skin, lineWidth: 4),
        // Near arm reaching ahead/down for the railing.
        glShape("polyline", points: [
            [x + 72 * s, y - 398 * s], [x + 150 * s, y - 330 * s],
            [x + 198 * s, y - 262 * s],
        ], color: GL.jacket, lineWidth: 34 * s),
        glShape("circle", center: [x + 202 * s, y - 258 * s], radius: 18 * s,
                color: GL.ink, fill: GL.skin, lineWidth: 4),
    ]
    shapes += glKaiHead(cx: x + 82 * s, cy: y - 492 * s, s: s, look: look)
    return shapes
}

/// Kai stopped mid-flight, breathing hard, one hand on the rail, head
/// turned toward `look` (the whirring corridor, or back up the stairs).
private func glStandingKai(
    x: Float, y: Float, s: Float, look: Float, breath: Float
) -> [TwoDShapeSpec] {
    let heave = breath * 7 * s
    var shapes: [TwoDShapeSpec] = [
        glShape("polygon", points: [
            [x - 62 * s, y - 250 * s], [x - 12 * s, y - 250 * s],
            [x - 22 * s, y - 18 * s], [x - 70 * s, y - 18 * s],
        ], color: GL.ink, fill: GL.pants, shade: GL.pantsShade, lineWidth: 5),
        glShape("polygon", points: [
            [x + 8 * s, y - 250 * s], [x + 58 * s, y - 246 * s],
            [x + 88 * s, y - 16 * s], [x + 34 * s, y - 16 * s],
        ], color: GL.ink, fill: GL.pants, shade: GL.pantsShade, lineWidth: 5),
        glShape("rectangle", x: x - 86 * s, y: y - 24 * s, width: 74 * s,
                height: 24 * s, color: GL.ink, fill: GL.tee, lineWidth: 4),
        glShape("rectangle", x: x + 30 * s, y: y - 24 * s, width: 78 * s,
                height: 24 * s, color: GL.ink, fill: GL.tee, lineWidth: 4),
        // Olive jacket torso rising and falling with the breath.
        glShape("polygon", points: [
            [x - 78 * s, y - 238 * s], [x - 66 * s, y - 402 * s - heave],
            [x + 62 * s, y - 416 * s - heave], [x + 84 * s, y - 240 * s],
        ], color: GL.ink, fill: GL.jacket, shade: GL.jacketShade, lineWidth: 6),
        // Far arm hanging, near hand gripping the rail ahead.
        glShape("polyline", points: [
            [x - 52 * s, y - 382 * s - heave], [x - 88 * s, y - 292 * s],
            [x - 72 * s, y - 212 * s],
        ], color: GL.jacketShade, lineWidth: 30 * s),
        glShape("circle", center: [x - 70 * s, y - 206 * s], radius: 17 * s,
                color: GL.ink, fill: GL.skin, lineWidth: 4),
        glShape("polyline", points: [
            [x + 58 * s, y - 386 * s - heave], [x + 128 * s, y - 322 * s],
            [x + 176 * s, y - 272 * s],
        ], color: GL.jacket, lineWidth: 34 * s),
        glShape("circle", center: [x + 180 * s, y - 268 * s], radius: 18 * s,
                color: GL.ink, fill: GL.skin, lineWidth: 4),
    ]
    shapes += glKaiHead(cx: x + 16 * s, cy: y - 486 * s - heave, s: s, look: look)
    return shapes
}

/// Kai braced against the hatch wheel, both hands on the rim, whole body
/// leaning into the turn as `lean` goes 0...1.
private func glStrainingKai(
    x: Float, y: Float, s: Float, lean: Float, grip: [Float]
) -> [TwoDShapeSpec] {
    let dx = lean * 42 * s
    var shapes: [TwoDShapeSpec] = [
        // Braced legs: front knee bent, back leg straight (blue pants).
        glShape("polyline", points: [
            [x + dx, y - 248 * s], [x + 118 * s, y - 150 * s], [x + 128 * s, y - 16 * s],
        ], color: GL.pants, lineWidth: 50 * s),
        glShape("polyline", points: [
            [x + dx - 18 * s, y - 248 * s], [x - 112 * s, y - 138 * s],
            [x - 168 * s, y - 16 * s],
        ], color: GL.pantsShade, lineWidth: 46 * s),
        glShape("rectangle", x: x + 104 * s, y: y - 24 * s, width: 78 * s,
                height: 24 * s, color: GL.ink, fill: GL.tee, lineWidth: 4),
        glShape("rectangle", x: x - 196 * s, y: y - 24 * s, width: 74 * s,
                height: 24 * s, color: GL.ink, fill: GL.tee, lineWidth: 4),
        // Olive jacket torso thrown toward the wheel.
        glShape("polygon", points: [
            [x + dx - 84 * s, y - 238 * s], [x + dx - 30 * s, y - 412 * s],
            [x + dx + 92 * s, y - 428 * s], [x + dx + 118 * s, y - 262 * s],
            [x + dx + 30 * s, y - 218 * s],
        ], color: GL.ink, fill: GL.jacket, shade: GL.jacketShade, lineWidth: 6),
        // Both arms locked onto the wheel rim.
        glShape("polyline", points: [
            [x + dx + 40 * s, y - 392 * s],
            [(x + grip[0]) / 2, grip[1] + 96 * s],
            [grip[0] - 24 * s, grip[1] + 58 * s],
        ], color: GL.jacketShade, lineWidth: 30 * s),
        glShape("polyline", points: [
            [x + dx + 82 * s, y - 398 * s],
            [(x + grip[0]) / 2 + 30 * s, grip[1] - 40 * s],
            grip,
        ], color: GL.jacket, lineWidth: 34 * s),
        glShape("circle", center: [grip[0] - 24 * s, grip[1] + 58 * s], radius: 18 * s,
                color: GL.ink, fill: GL.skin, lineWidth: 4),
        glShape("circle", center: grip, radius: 19 * s,
                color: GL.ink, fill: GL.skin, shade: GL.skinShade, lineWidth: 4),
    ]
    shapes += glKaiHead(cx: x + dx + 92 * s, cy: y - 492 * s, s: s, look: 0.9)
    return shapes
}

/// Kai on the utility ladder, seen from behind-side: arms up alternating
/// rungs, one knee bent onto a rung. `y` is the lower foot.
private func glLadderKai(
    x: Float, y: Float, s: Float, phase: Float
) -> [TwoDShapeSpec] {
    let reach = sin(phase) * 34 * s
    var shapes: [TwoDShapeSpec] = [
        // Legs (blue work pants): one foot planted low, one knee up.
        glShape("polyline", points: [
            [x - 34 * s, y - 252 * s], [x - 58 * s, y - 128 * s], [x - 52 * s, y - 14 * s],
        ], color: GL.pantsShade, lineWidth: 46 * s),
        glShape("polyline", points: [
            [x + 36 * s, y - 252 * s], [x + 96 * s, y - 186 * s], [x + 84 * s, y - 92 * s],
        ], color: GL.pants, lineWidth: 50 * s),
        glShape("rectangle", x: x - 82 * s, y: y - 22 * s, width: 72 * s,
                height: 22 * s, color: GL.ink, fill: GL.tee, lineWidth: 4),
        glShape("rectangle", x: x + 56 * s, y: y - 100 * s, width: 74 * s,
                height: 22 * s, color: GL.ink, fill: GL.tee, lineWidth: 4),
        // Olive jacket back, shoulders working.
        glShape("polygon", points: [
            [x - 82 * s, y - 238 * s], [x - 72 * s, y - 408 * s],
            [x + 70 * s, y - 418 * s], [x + 84 * s, y - 240 * s],
        ], color: GL.ink, fill: GL.jacket, shade: GL.jacketShade, lineWidth: 6),
        glShape("line", from: [x, y - 404 * s], to: [x - 4 * s, y - 248 * s],
                color: GL.jacketShade, lineWidth: 8),
        // Arms reaching up the rungs, alternating.
        glShape("polyline", points: [
            [x - 58 * s, y - 392 * s], [x - 96 * s, y - 486 * s],
            [x - 88 * s, y - 566 * s - reach],
        ], color: GL.jacketShade, lineWidth: 30 * s),
        glShape("polyline", points: [
            [x + 58 * s, y - 396 * s], [x + 98 * s, y - 492 * s],
            [x + 92 * s, y - 572 * s + reach],
        ], color: GL.jacket, lineWidth: 34 * s),
        glShape("circle", center: [x - 88 * s, y - 570 * s - reach], radius: 17 * s,
                color: GL.ink, fill: GL.skin, lineWidth: 4),
        glShape("circle", center: [x + 92 * s, y - 576 * s + reach], radius: 18 * s,
                color: GL.ink, fill: GL.skin, lineWidth: 4),
    ]
    // Head turned up toward the light, dark hair cap over the jacket collar.
    shapes += glKaiHead(cx: x + 6 * s, cy: y - 486 * s, s: s, look: 0.5)
    return shapes
}

/// Breath mist / steam puffs drifting right from a point.
private func glPuffs(cx: Float, cy: Float, s: Float, drift: Float) -> [TwoDShapeSpec] {
    let steam = TwoDColorValue.hex("#CFE3E04D")
    let steamCore = TwoDColorValue.hex("#E8F2EF66")
    var shapes: [TwoDShapeSpec] = []
    for i in 0..<5 {
        let t = Float(i) / 4
        shapes.append(glShape(
            "ellipse",
            center: [cx + drift * t + t * 130 * s, cy - t * 46 * s + sin(t * 9) * 12 * s],
            radiusX: (26 + 44 * t) * s, radiusY: (17 + 26 * t) * s,
            fill: i % 2 == 0 ? steamCore : steam))
    }
    return shapes
}

/// Water splash kicked up off a wet tread/grate.
private func glSplash(x: Float, y: Float, s: Float, spread: Float) -> [TwoDShapeSpec] {
    var shapes: [TwoDShapeSpec] = [
        glShape("ellipse", center: [x, y], radiusX: 86 * s * spread,
                radiusY: 15 * s, fill: TwoDColorValue.hex("#9FD8DC40")),
    ]
    for i in 0..<7 {
        let a = Float(i) / 6
        let dx = (a - 0.5) * 190 * s * spread
        shapes.append(glShape(
            "line", from: [x + dx * 0.4, y - 4],
            to: [x + dx, y - (34 + 40 * sin(a * .pi)) * s],
            color: GL.cyan, lineWidth: 4))
        shapes.append(glShape(
            "circle", center: [x + dx, y - (42 + 46 * sin(a * .pi)) * s],
            radius: 5 * s, fill: GL.cyan))
    }
    return shapes
}

/// Rusty hatch wheel: rim, three spoke diameters, hub, grip knobs.
/// `angle` in degrees rotates the spokes as Kai turns it.
private func glWheel(cx: Float, cy: Float, r: Float, angle: Float) -> [TwoDShapeSpec] {
    var shapes: [TwoDShapeSpec] = [
        glShape("circle", center: [cx, cy], radius: r, color: GL.rust, lineWidth: 26),
        glShape("circle", center: [cx, cy], radius: r - 30, color: GL.wallDark, lineWidth: 5),
    ]
    for i in 0..<3 {
        let rad = (angle + Float(i) * 60) * .pi / 180
        shapes.append(glShape(
            "line",
            from: [cx - (r - 8) * cos(rad), cy - (r - 8) * sin(rad)],
            to: [cx + (r - 8) * cos(rad), cy + (r - 8) * sin(rad)],
            color: GL.rust, lineWidth: 20))
        shapes.append(glShape(
            "circle",
            center: [cx + r * cos(rad), cy + r * sin(rad)],
            radius: 17, color: GL.ink, fill: GL.rust, lineWidth: 4))
    }
    shapes.append(glShape("circle", center: [cx, cy], radius: 34,
                          color: GL.ink, fill: GL.slate, shade: GL.wallDark, lineWidth: 6))
    return shapes
}

/// One straight stair flight from (x0,y0) down to (x1,y1): treads with
/// rust nosings, risers, and a stringer under the flight.
private func glStairFlight(
    x0: Float, y0: Float, x1: Float, y1: Float, steps: Int
) -> [TwoDShapeSpec] {
    var shapes: [TwoDShapeSpec] = [
        glShape("polygon", points: [
            [x0 - 30, y0 + 26], [x1 + 40, y1 + 26], [x1 + 40, y1 + 150],
            [x0 - 30, y0 + 230],
        ], color: GL.ink, fill: GL.wallDark, lineWidth: 5),
    ]
    for i in 0..<steps {
        let t = Float(i) / Float(steps)
        let sx = glLerp(x0, x1, t), sy = glLerp(y0, y1, t)
        let treadW = (x1 - x0) / Float(steps) + 26
        let riserH = (y1 - y0) / Float(steps)
        shapes.append(glShape("rectangle", x: sx, y: sy, width: treadW,
                              height: 20, color: GL.ink, fill: GL.slate,
                              shade: GL.wallDark, lineWidth: 4))
        shapes.append(glShape("rectangle", x: sx, y: sy + 20, width: treadW - 18,
                              height: max(riserH - 14, 12), color: GL.ink,
                              fill: GL.wall, lineWidth: 3))
        shapes.append(glShape("line", from: [sx + 6, sy + 6],
                              to: [sx + treadW - 20, sy + 6],
                              color: GL.rust, lineWidth: 5))
    }
    return shapes
}

/// Railing along a flight: rust top rail, teal mid rail, uprights
/// dropping `drop` to the treads.
private func glRailing(
    x0: Float, y0: Float, x1: Float, y1: Float, drop: Float, posts: Int
) -> [TwoDShapeSpec] {
    var shapes: [TwoDShapeSpec] = [
        glShape("line", from: [x0, y0], to: [x1, y1], color: GL.rust, lineWidth: 17),
        glShape("line", from: [x0, y0 + drop * 0.48], to: [x1, y1 + drop * 0.48],
                color: GL.teal, lineWidth: 9),
    ]
    for i in 0...posts {
        let t = Float(i) / Float(posts)
        let px = glLerp(x0, x1, t), py = glLerp(y0, y1, t)
        shapes.append(glShape("line", from: [px, py], to: [px, py + drop],
                              color: GL.teal, lineWidth: 10))
    }
    return shapes
}

extension TwoDSceneSpec {
    /// Sheet 10, The Approaching Shadow: Kai low-crawls along the catwalk,
    /// scrambles behind the foreground pipes and curls up covering his
    /// mouth while the guard's flashlight beam and silhouette approach
    /// down the corridor. On twos, 48 frames.
    public static func glassLungApproachingShadow() -> TwoDSceneSpec {
        // Glowing glass floor panel the beam sweeps across.
        let glassPanel: [TwoDShapeSpec] = [
            glShape("polygon", points: [[560, 1010], [760, 845], [1230, 845], [1420, 1010]],
                    color: GL.cyan, fill: GL.glassFill, lineWidth: 6),
            glShape("line", from: [800, 1010], to: [905, 845], color: GL.cyan, lineWidth: 5),
            glShape("line", from: [1080, 1010], to: [1085, 845], color: GL.cyan, lineWidth: 5),
            glShape("line", from: [640, 955], to: [1330, 955], color: GL.cyan, lineWidth: 5),
        ]
        func guardPose(_ frame: Int) -> (x: Float, y: Float, s: Float) {
            let t = glSeg(frame, 20, 47)
            return (glLerp(765, 885, t), glLerp(665, 910, t), glLerp(0.38, 1.02, t))
        }
        return TwoDSceneSpec(
            name: "Glass Lung EP01 - The Approaching Shadow",
            width: 1920, height: 1080, fps: 24, startFrame: 0, endFrame: 47,
            backgroundColor: GL.wallDark,
            // Slow push-in toward Kai behind the pipes.
            camera: [
                TwoDCameraKeySpec(frame: 0, center: [960, 540], zoom: 1, interpolation: "ease"),
                TwoDCameraKeySpec(frame: 47, center: [1130, 565], zoom: 1.22, interpolation: "ease"),
            ],
            look: .preset("glass-lung"),
            layers: [
                TwoDLayerSpec(
                    name: "Background - catwalk corridor",
                    parallax: 0.55,
                    cels: [TwoDCelSpec(frame: 0, hold: 48, shapes: glCorridor(vx: 760, vy: 500))]
                ),
                TwoDLayerSpec(
                    name: "Glass floor panel",
                    parallax: 0.8,
                    cels: [TwoDCelSpec(frame: 0, hold: 48, shapes: glassPanel)]
                ),
                TwoDLayerSpec(
                    name: "Guard silhouette approaching",
                    parallax: 0.85,
                    cels: glOnTwos { frame in
                        guard frame >= 20 else { return [] }
                        let pose = guardPose(frame)
                        return glGuard(x: pose.x, y: pose.y, s: pose.s,
                                       crouch: 0, radio: 0,
                                       step: Float(frame) * 0.55, silhouette: true)
                    }
                ),
                TwoDLayerSpec(
                    name: "Flashlight beam",
                    parallax: 0.9,
                    cels: glOnTwos { frame in
                        guard frame >= 22 else { return [] }
                        let pose = guardPose(frame)
                        let from = glGuardTorchHand(x: pose.x, y: pose.y, s: pose.s, crouch: 0)
                        // Beam sweeps the glass panel, stops short of Kai.
                        let sweep = glSeg(frame, 22, 38)
                        let target: [Float] = [glLerp(720, 1130, sweep), glLerp(825, 905, sweep)]
                        return glBeam(from: [from[0] + 40 * pose.s, from[1]],
                                      to: target, spread: glLerp(55, 120, sweep))
                    }
                ),
                TwoDLayerSpec(
                    name: "Kai (dark hair, olive jacket) - crawl, hide, cover mouth",
                    cels: glOnTwos { frame in
                        if frame < 18 {
                            let x = glLerp(430, 1115, glSeg(frame, 0, 17))
                            return glCrawlingKai(x: x, y: 918, s: 1.05,
                                                 phase: Float(frame) * 0.85)
                        }
                        let tremble = frame >= 24 ? sin(Float(frame) * 1.7) * 3 : 0
                        return glCurledKai(
                            x: 1295, y: 932, s: 1.05,
                            handToMouth: glSeg(frame, 24, 30),
                            tremble: tremble, look: -1)
                    }
                ),
                TwoDLayerSpec(
                    name: "Foreground pipes Kai hides behind",
                    parallax: 1.3,
                    cels: [TwoDCelSpec(frame: 0, hold: 48, shapes: glPipes(x: 1452))]
                ),
            ]
        )
    }

    /// Sheet 11, The Inspection: the masked guard inspects the glass-fronted
    /// sleeping compartment (duplicate Kai asleep inside) with his
    /// flashlight, sweeps the beam near the hiding Kai, radios "Sector 26
    /// clear", and walks away down the corridor. On twos, 48 frames.
    public static func glassLungInspection() -> TwoDSceneSpec {
        let background: [TwoDShapeSpec] = [
            glShape("rectangle", x: 0, y: 0, width: 1920, height: 1080, fill: GL.wall),
            glShape("rectangle", x: 0, y: 0, width: 1920, height: 210, fill: GL.wallDark),
            // Overhead pipes running the corridor length.
            glShape("rectangle", x: 0, y: 58, width: 1920, height: 46,
                    color: GL.ink, fill: GL.teal, shade: GL.wallDark, lineWidth: 5),
            glShape("rectangle", x: 0, y: 128, width: 1920, height: 32,
                    color: GL.ink, fill: GL.slate, shade: GL.wallDark, lineWidth: 5),
            // Wall panel seams and a sodium work light.
            glShape("line", from: [700, 210], to: [700, 880], color: GL.ink, lineWidth: 4),
            glShape("line", from: [1180, 210], to: [1180, 880], color: GL.ink, lineWidth: 4),
            glShape("line", from: [1660, 210], to: [1660, 880], color: GL.ink, lineWidth: 4),
            glShape("rectangle", x: 1240, y: 238, width: 220, height: 18, fill: GL.amber),
            // Grate floor.
            glShape("polygon", points: [[0, 880], [1920, 880], [1920, 1080], [0, 1080]],
                    color: GL.ink, fill: GL.slate, lineWidth: 4),
            glShape("line", from: [0, 940], to: [1920, 940], color: GL.ink, lineWidth: 4),
            glShape("line", from: [0, 1005], to: [1920, 1005], color: GL.ink, lineWidth: 4),
        ] + stride(from: Float(80), through: 1880, by: 120).map {
            glShape("line", from: [$0, 884], to: [$0 - 46, 1076], color: GL.ink, lineWidth: 3)
        }

        // Glass-fronted sleeping compartment, duplicate asleep inside.
        var compartment: [TwoDShapeSpec] = [
            glShape("polygon", points: [[90, 250], [600, 330], [600, 880], [90, 880]],
                    color: GL.ink, fill: TwoDColorValue.hex("#1E3438"), lineWidth: 7),
            // Cot, mattress, pillow.
            glShape("rectangle", x: 140, y: 676, width: 420, height: 30,
                    color: GL.ink, fill: GL.slate, lineWidth: 5),
            glShape("rectangle", x: 140, y: 640, width: 420, height: 38,
                    color: GL.ink, fill: GL.tee, shade: GL.skinShade, lineWidth: 4),
            glShape("rectangle", x: 158, y: 606, width: 128, height: 40,
                    color: GL.ink, fill: GL.tee, lineWidth: 4),
            // Sleeping duplicate: dark hair, off-white tee, blanket.
            glShape("ellipse", center: [240, 598], radiusX: 46, radiusY: 38,
                    color: GL.ink, fill: GL.skin, shade: GL.skinShade, lineWidth: 5),
            glShape("polygon", points: [
                [196, 598], [202, 566], [232, 554], [252, 566],
                [276, 558], [288, 580], [282, 602], [252, 584], [218, 586],
            ], color: GL.ink, fill: GL.hair, lineWidth: 4),
            glShape("line", from: [246, 602], to: [266, 604], color: GL.ink, lineWidth: 5),
            glShape("polygon", points: [[288, 606], [400, 598], [412, 644], [292, 648]],
                    color: GL.ink, fill: GL.tee, shade: GL.skinShade, lineWidth: 5),
            glShape("polygon", points: [[398, 602], [552, 616], [556, 660], [404, 654]],
                    color: GL.ink, fill: GL.blanket, shade: GL.wallDark, lineWidth: 5),
            // Red clock blocks inside the compartment (abstract, no text).
            glShape("rectangle", x: 452, y: 420, width: 118, height: 52,
                    color: TwoDColorValue.hex("clock-red"), fill: GL.ink, lineWidth: 4),
            glShape("rectangle", x: 466, y: 434, width: 18, height: 24,
                    fill: TwoDColorValue.hex("clock-red")),
            glShape("rectangle", x: 492, y: 434, width: 18, height: 24,
                    fill: TwoDColorValue.hex("clock-red")),
            glShape("rectangle", x: 526, y: 434, width: 18, height: 24,
                    fill: TwoDColorValue.hex("clock-red")),
            // The glass itself: tint, frame, diagonal reflections.
            glShape("polygon", points: [[90, 250], [600, 330], [600, 880], [90, 880]],
                    fill: GL.glassFill),
            glShape("polygon", points: [[90, 250], [600, 330], [600, 880], [90, 880]],
                    color: GL.cyan, lineWidth: 8),
            glShape("line", from: [150, 840], to: [430, 360], color: GL.cyan, lineWidth: 7),
            glShape("line", from: [330, 860], to: [560, 470], color: GL.cyan, lineWidth: 6),
            glShape("line", from: [90, 560], to: [600, 610], color: GL.cyan, lineWidth: 5),
        ]
        compartment.append(glShape("rectangle", x: 84, y: 866, width: 524, height: 26,
                                   color: GL.ink, fill: GL.slate, lineWidth: 5))

        // Guard blocking shared by the guard and beam layers.
        func guardPose(_ frame: Int) -> (x: Float, y: Float, s: Float, crouch: Float, radio: Float) {
            let crouch = glSeg(frame, 4, 12) * (1 - glSeg(frame, 14, 19))
            let radio = glSeg(frame, 17, 21) * (1 - glSeg(frame, 30, 34))
            let walk = glSeg(frame, 33, 47)
            return (glLerp(770, 1030, walk), glLerp(928, 884, walk),
                    glLerp(1.02, 0.74, walk), crouch, radio)
        }
        return TwoDSceneSpec(
            name: "Glass Lung EP01 - The Inspection",
            width: 1920, height: 1080, fps: 24, startFrame: 0, endFrame: 47,
            backgroundColor: GL.wallDark,
            // Slow pan right, following the guard as he leaves.
            camera: [
                TwoDCameraKeySpec(frame: 0, center: [930, 540], zoom: 1, interpolation: "ease"),
                TwoDCameraKeySpec(frame: 47, center: [1030, 545], zoom: 1.12, interpolation: "ease"),
            ],
            look: .preset("glass-lung"),
            layers: [
                TwoDLayerSpec(
                    name: "Background - Sector 26 corridor",
                    parallax: 0.55,
                    cels: [TwoDCelSpec(frame: 0, hold: 48, shapes: background)]
                ),
                TwoDLayerSpec(
                    name: "Sleeping compartment - duplicate Kai asleep (dark hair)",
                    parallax: 0.75,
                    cels: [TwoDCelSpec(frame: 0, hold: 48, shapes: compartment)]
                ),
                TwoDLayerSpec(
                    name: "Flashlight beam",
                    parallax: 0.9,
                    cels: glOnTwos { frame in
                        let pose = guardPose(frame)
                        let from = glGuardTorchHand(x: pose.x, y: pose.y, s: pose.s,
                                                    crouch: pose.crouch)
                        let target: [Float]
                        if frame < 16 {
                            // Inspecting the duplicate through the glass.
                            target = [330, 665]
                        } else if frame < 33 {
                            // Sweep across the floor, stopping short of Kai.
                            let sweep = glSeg(frame, 16, 27)
                            target = [glLerp(560, 1405, sweep), glLerp(790, 905, sweep)]
                        } else {
                            // Beam ahead of him as he walks away.
                            target = [pose.x + 330 * pose.s, 905]
                        }
                        return glBeam(from: [from[0] + 40 * pose.s, from[1]],
                                      to: target, spread: 105)
                    }
                ),
                TwoDLayerSpec(
                    name: "Masked guard - inspect, radio Sector 26 clear, walk away",
                    cels: glOnTwos { frame in
                        let pose = guardPose(frame)
                        return glGuard(x: pose.x, y: pose.y, s: pose.s,
                                       crouch: pose.crouch, radio: pose.radio,
                                       step: frame >= 33 ? Float(frame) * 0.6 : 0)
                    }
                ),
                TwoDLayerSpec(
                    name: "Kai (dark hair, olive jacket) - hiding, covering mouth",
                    cels: glOnTwos { frame in
                        // Flinch hardest while the beam sweeps near him.
                        let nearBeam = glSeg(frame, 20, 26) * (1 - glSeg(frame, 29, 35))
                        return glCurledKai(
                            x: 1608, y: 936, s: 1.0,
                            handToMouth: 0.35 + 0.65 * glSeg(frame, 18, 25),
                            tremble: sin(Float(frame) * 1.9) * (1.5 + 3.5 * nearBeam),
                            look: -1)
                    }
                ),
                TwoDLayerSpec(
                    name: "Foreground pipes framing Kai",
                    parallax: 1.25,
                    cels: [TwoDCelSpec(frame: 0, hold: 48, shapes: glPipes(x: 1696))]
                ),
            ]
        )
    }

    /// Sheet 12, The Escape Attempt: Kai waits for the guard to retreat,
    /// crawls to the ACCESS 404-SUB door, works the heavy latch (close-up
    /// inset), checks behind him, and slips through into warm light.
    /// On twos, 48 frames.
    public static func glassLungEscapeAttempt() -> TwoDSceneSpec {
        // Warm interior behind the door plus the light spill as it opens.
        func doorGlow(_ frame: Int) -> [TwoDShapeSpec] {
            let open = glSeg(frame, 33, 45)
            var shapes: [TwoDShapeSpec] = [
                glShape("rectangle", x: 1196, y: 150, width: 548, height: 800,
                        color: GL.ink, fill: GL.wallDark, lineWidth: 7),
            ]
            if frame >= 29 {
                // Crack of warm light, widening into the open doorway.
                let crack = glSeg(frame, 29, 33) * 26 + open * 470
                shapes.append(glShape(
                    "rectangle", x: 1206, y: 166, width: crack, height: 768,
                    fill: GL.warm))
                shapes.append(glShape(
                    "polygon", points: [
                        [1206, 934], [1206 + crack, 934],
                        [glLerp(1230, 760, open), 1062], [glLerp(1180, 420, open), 1062],
                    ], fill: GL.beam))
                // Interior hint: warm wall panel and hanging lamp.
                if open > 0.25 {
                    shapes.append(glShape("rectangle", x: 1260, y: 300, width: 240,
                                          height: 420, color: GL.warmDeep,
                                          fill: GL.warm, lineWidth: 5))
                    shapes.append(glShape("circle", center: [1380, 250], radius: 34,
                                          color: GL.warmDeep, fill: GL.warm, lineWidth: 5))
                }
            }
            return shapes
        }
        // The door slab swings toward camera-right, sign riding with it.
        func doorSlab(_ frame: Int) -> [TwoDShapeSpec] {
            let open = glSeg(frame, 33, 45)
            let leftTop = glLerp(1206, 1575, open)
            let leftBottom = glLerp(1206, 1510, open)
            let signX = glLerp(1330, 1605, open)
            var shapes: [TwoDShapeSpec] = [
                glShape("polygon", points: [
                    [leftTop, 166], [1736, 150], [1736, 950], [leftBottom, 934],
                ], color: GL.ink, fill: GL.slate, shade: GL.wallDark, lineWidth: 7),
                // Rust streaks down the slab.
                glShape("line", from: [glLerp(1300, 1610, open), 300],
                        to: [glLerp(1290, 1600, open), 720], color: GL.rust, lineWidth: 9),
                glShape("line", from: [glLerp(1560, 1690, open), 260],
                        to: [glLerp(1555, 1688, open), 640], color: GL.rust, lineWidth: 7),
                // ACCESS 404-SUB sign plate (abstract blocks, no text).
                glShape("rectangle", x: signX, y: 300, width: glLerp(190, 120, open),
                        height: 104, color: GL.rust, fill: GL.tee, lineWidth: 5),
                glShape("rectangle", x: signX + 18, y: 322, width: 62, height: 20,
                        fill: GL.rust),
                glShape("rectangle", x: signX + 92, y: 322, width: 42, height: 20,
                        fill: GL.rust),
                glShape("rectangle", x: signX + 18, y: 356, width: 34, height: 26,
                        fill: GL.ink),
                glShape("rectangle", x: signX + 62, y: 356, width: 34, height: 26,
                        fill: GL.ink),
                glShape("rectangle", x: signX + 106, y: 356, width: 34, height: 26,
                        fill: GL.ink),
                // Latch housing on the slab edge.
                glShape("rectangle", x: glLerp(1218, 1545, open), y: 560,
                        width: 92, height: 118, color: GL.ink, fill: GL.wallDark,
                        lineWidth: 5),
                glShape("line", from: [glLerp(1232, 1558, open), 618],
                        to: [glLerp(1330, 1635, open), 618], color: GL.ink, lineWidth: 24),
            ]
            // Hinge barrels on the right edge.
            for hingeY: Float in [260, 540, 820] {
                shapes.append(glShape("rectangle", x: 1722, y: hingeY, width: 34,
                                      height: 84, color: GL.ink, fill: GL.wallDark,
                                      lineWidth: 4))
            }
            return shapes
        }
        // Latch close-up inset (Sheet 12 panels FR 138-140), frames 18-35.
        func latchInset(_ frame: Int) -> [TwoDShapeSpec] {
            guard frame >= 18, frame < 36 else { return [] }
            let press = glSeg(frame, 20, 32)
            let angle = glLerp(-6, 34, press) * .pi / 180
            let pivot: [Float] = [300, 878]
            let grip: [Float] = [pivot[0] + 245 * cos(angle), pivot[1] + 245 * sin(angle)]
            var shapes: [TwoDShapeSpec] = [
                glShape("rectangle", x: 70, y: 735, width: 620, height: 310,
                        color: GL.amber, fill: GL.slate, shade: GL.wallDark, lineWidth: 8),
                glShape("line", from: [150, 760], to: [140, 1010], color: GL.rust, lineWidth: 10),
                glShape("line", from: [610, 760], to: [620, 1010], color: GL.rust, lineWidth: 8),
                // Latch plate and bolts.
                glShape("rectangle", x: 215, y: 815, width: 175, height: 180,
                        color: GL.ink, fill: GL.wallDark, lineWidth: 6),
            ]
            for bolt: [Float] in [[245, 845], [360, 845], [245, 965], [360, 965]] {
                shapes.append(glShape("circle", center: bolt, radius: 15,
                                      color: GL.ink, fill: GL.slate, lineWidth: 4))
            }
            shapes += [
                // Heavy handle rotating down under Kai's hand.
                glShape("line", from: pivot, to: grip, color: GL.ink, lineWidth: 44),
                glShape("line", from: pivot, to: grip, color: GL.slate, lineWidth: 26),
                glShape("circle", center: pivot, radius: 40,
                        color: GL.ink, fill: GL.wallDark, lineWidth: 6),
                // Olive sleeve in from the right, hand gripping the bar.
                glShape("polyline", points: [[690, grip[1] + 58], [grip[0] + 95, grip[1] + 26], grip],
                        color: GL.jacket, lineWidth: 72),
                glShape("ellipse", center: grip, radiusX: 58, radiusY: 44,
                        color: GL.ink, fill: GL.skin, shade: GL.skinShade, lineWidth: 5),
            ]
            for i in 0..<3 {
                let fx = grip[0] - 34 + Float(i) * 32
                shapes.append(glShape("line", from: [fx, grip[1] - 36],
                                      to: [fx + 8, grip[1] + 30], color: GL.ink, lineWidth: 4))
            }
            if press > 0.05, press < 0.95 {
                // Strain ticks while the latch gives.
                for tick: [Float] in [[455, 800], [520, 835], [470, 1015]] {
                    shapes.append(glShape("line", from: tick,
                                          to: [tick[0] + 26, tick[1] - 18],
                                          color: GL.amber, lineWidth: 6))
                }
            }
            return shapes
        }
        return TwoDSceneSpec(
            name: "Glass Lung EP01 - The Escape Attempt",
            width: 1920, height: 1080, fps: 24, startFrame: 0, endFrame: 47,
            backgroundColor: GL.wallDark,
            // Push-in toward the ACCESS 404-SUB door.
            camera: [
                TwoDCameraKeySpec(frame: 0, center: [960, 540], zoom: 1, interpolation: "ease"),
                TwoDCameraKeySpec(frame: 47, center: [1175, 560], zoom: 1.2, interpolation: "ease"),
            ],
            look: .preset("glass-lung"),
            layers: [
                TwoDLayerSpec(
                    name: "Background - catwalk corridor",
                    parallax: 0.55,
                    cels: [TwoDCelSpec(frame: 0, hold: 48, shapes: glCorridor(vx: 400, vy: 480))]
                ),
                TwoDLayerSpec(
                    name: "Guard retreating down the corridor",
                    parallax: 0.65,
                    cels: glOnTwos { frame in
                        let t = glSeg(frame, 0, 26)
                        let x = glLerp(545, 435, t), y = glLerp(712, 668, t)
                        let s = glLerp(0.55, 0.34, t)
                        let hand = glGuardTorchHand(x: x, y: y, s: s, crouch: 0)
                        return glBeam(from: [hand[0] + 40 * s, hand[1]],
                                      to: [x + 240 * s, y + 30], spread: 42 * s + 18)
                            + glGuard(x: x, y: y, s: s, crouch: 0, radio: 0,
                                      step: Float(frame) * 0.5, silhouette: true)
                    }
                ),
                TwoDLayerSpec(
                    name: "ACCESS 404-SUB doorway - warm light beyond",
                    parallax: 0.85,
                    cels: glOnTwos(doorGlow)
                ),
                TwoDLayerSpec(
                    name: "Kai (dark hair, olive jacket) - crawl, latch, slip through",
                    cels: glOnTwos { frame in
                        if frame < 18 {
                            let x = glLerp(560, 985, glSeg(frame, 0, 17))
                            return glCrawlingKai(x: x, y: 930, s: 1.02,
                                                 phase: Float(frame) * 0.85)
                        }
                        if frame < 34 {
                            // Working the latch; checks behind him at 28-32.
                            let checking = glSeg(frame, 27, 29) * (1 - glSeg(frame, 31, 34))
                            return glKneelingKai(
                                x: 1015, y: 940, s: 1.02, rise: 0,
                                look: glLerp(1, -1, checking),
                                reach: 0.55 + 0.45 * glSeg(frame, 20, 32))
                        }
                        // Slipping through into the warm light.
                        let through = glSeg(frame, 34, 46)
                        return glKneelingKai(
                            x: glLerp(1050, 1395, through), y: 940,
                            s: glLerp(1.02, 0.94, through), rise: through,
                            look: 0.4, reach: 1 - through * 0.7)
                    }
                ),
                TwoDLayerSpec(
                    name: "ACCESS 404-SUB door slab swinging open",
                    parallax: 1.1,
                    cels: glOnTwos(doorSlab)
                ),
                TwoDLayerSpec(
                    name: "Latch close-up inset - hand pressing the heavy latch",
                    parallax: 1.3,
                    cels: glOnTwos(latchInset)
                ),
            ]
        )
    }
    /// Sheet 13, The Stairwell Flight: Kai bursts down the upper flight
    /// gripping the rust railing, pivots on the wet landing grate, charges
    /// down the second flight, then stops dead at a whirring sound from
    /// the corridor below, breath misting. On twos, 48 frames.
    public static func glassLungStairwellFlight() -> TwoDSceneSpec {
        let background: [TwoDShapeSpec] = [
            glShape("rectangle", x: 0, y: 0, width: 1920, height: 1080, fill: GL.wall),
            glShape("rectangle", x: 0, y: 0, width: 1920, height: 190, fill: GL.wallDark),
            // Overhead pipe and sodium lamp over the landing.
            glShape("rectangle", x: 0, y: 54, width: 1920, height: 42,
                    color: GL.ink, fill: GL.teal, shade: GL.wallDark, lineWidth: 5),
            glShape("ellipse", center: [1010, 252], radiusX: 255, radiusY: 92,
                    fill: GL.beam),
            glShape("rectangle", x: 905, y: 196, width: 210, height: 20, fill: GL.amber),
            // Wall panel seams and rust weep streaks.
            glShape("line", from: [470, 190], to: [470, 1080], color: GL.ink, lineWidth: 4),
            glShape("line", from: [1180, 190], to: [1180, 1080], color: GL.ink, lineWidth: 4),
            glShape("line", from: [1640, 190], to: [1640, 1080], color: GL.ink, lineWidth: 4),
            glShape("line", from: [560, 230], to: [545, 620], color: GL.rust, lineWidth: 11),
            glShape("line", from: [1290, 220], to: [1305, 560], color: GL.rust, lineWidth: 9),
            glShape("line", from: [1730, 300], to: [1715, 700], color: GL.rust, lineWidth: 10),
            glShape("line", from: [240, 260], to: [255, 540], color: GL.rust, lineWidth: 8),
            // Dark upper doorway Kai bursts from, amber slit above it.
            glShape("rectangle", x: 36, y: 150, width: 190, height: 330,
                    color: GL.ink, fill: GL.ink, lineWidth: 6),
            glShape("rectangle", x: 76, y: 176, width: 110, height: 12, fill: GL.amber),
        ]
        // Two flights meeting at the landing grate (pivot corner).
        var stairs: [TwoDShapeSpec] = []
        stairs += glStairFlight(x0: 120, y0: 430, x1: 860, y1: 660, steps: 7)
        stairs += glStairFlight(x0: 1080, y0: 700, x1: 1740, y1: 985, steps: 6)
        // Landing grate between the flights, wet sheen and drain slots.
        stairs.append(glShape("polygon", points: [
            [845, 655], [1105, 680], [1105, 745], [845, 725],
        ], color: GL.ink, fill: GL.slate, shade: GL.wallDark, lineWidth: 6))
        for i in 0..<6 {
            let gx = 875 + Float(i) * 40
            stairs.append(glShape("line", from: [gx, 672], to: [gx + 12, 728],
                                  color: GL.ink, lineWidth: 6))
        }
        stairs.append(glShape("ellipse", center: [975, 700], radiusX: 120,
                              radiusY: 17, fill: TwoDColorValue.hex("#9FD8DC33")))
        // Railings: upper flight, landing guard, lower flight.
        stairs += glRailing(x0: 150, y0: 300, x1: 900, y1: 530, drop: 150, posts: 6)
        stairs += glRailing(x0: 900, y0: 530, x1: 1120, y1: 560, drop: 150, posts: 2)
        stairs += glRailing(x0: 1120, y0: 560, x1: 1780, y1: 845, drop: 150, posts: 5)
        // Lower corridor mouth at bottom right: warm slit, dark throat.
        let corridor: [TwoDShapeSpec] = [
            glShape("polygon", points: [
                [1690, 760], [1905, 800], [1905, 1080], [1690, 1080],
            ], color: GL.ink, fill: GL.ink, lineWidth: 6),
            glShape("rectangle", x: 1735, y: 800, width: 125, height: 14, fill: GL.warm),
            glShape("polygon", points: [
                [1740, 1080], [1860, 1080], [1825, 900], [1765, 900],
            ], fill: GL.beam),
        ]
        // Kai's path shared by the character and FX layers.
        func kaiPose(_ frame: Int) -> (x: Float, y: Float, s: Float) {
            if frame < 17 {
                let t = glSeg(frame, 0, 16)
                return (glLerp(320, 905, t), glLerp(492, 668, t), glLerp(0.74, 0.88, t))
            }
            if frame < 35 {
                let t = glSeg(frame, 17, 34)
                return (glLerp(950, 1330, t), glLerp(692, 918, t), glLerp(0.9, 1.02, t))
            }
            return (1375, 940, 1.03)
        }
        // Foreground railing sweeping the lower-left, out of focus scale.
        var foreground: [TwoDShapeSpec] = [
            glShape("line", from: [-40, 760], to: [760, 1010], color: GL.rust, lineWidth: 30),
            glShape("line", from: [-40, 905], to: [760, 1140], color: GL.teal, lineWidth: 16),
        ]
        for i in 0...4 {
            let t = Float(i) / 4
            let px = glLerp(30, 700, t), py = glLerp(782, 992, t)
            foreground.append(glShape("line", from: [px, py], to: [px, py + 190],
                                      color: GL.teal, lineWidth: 17))
        }
        return TwoDSceneSpec(
            name: "Glass Lung EP01 - The Stairwell Flight",
            width: 1920, height: 1080, fps: 24, startFrame: 0, endFrame: 47,
            backgroundColor: GL.wallDark,
            // Camera pans down-right chasing the descent, then settles.
            camera: [
                TwoDCameraKeySpec(frame: 0, center: [880, 500], zoom: 1, interpolation: "ease"),
                TwoDCameraKeySpec(frame: 47, center: [1090, 615], zoom: 1.18, interpolation: "ease"),
            ],
            look: .preset("glass-lung"),
            layers: [
                TwoDLayerSpec(
                    name: "Background - stairwell walls and lamp",
                    parallax: 0.55,
                    cels: [TwoDCelSpec(frame: 0, hold: 48, shapes: background)]
                ),
                TwoDLayerSpec(
                    name: "Stair flights, landing grate and railings",
                    parallax: 0.75,
                    cels: [TwoDCelSpec(frame: 0, hold: 48, shapes: stairs)]
                ),
                TwoDLayerSpec(
                    name: "Lower corridor mouth - whirring sound source",
                    parallax: 0.85,
                    cels: [TwoDCelSpec(frame: 0, hold: 48, shapes: corridor)]
                ),
                TwoDLayerSpec(
                    name: "Kai (dark hair, olive jacket) - stair run, pivot, stop",
                    cels: glOnTwos { frame in
                        let pose = kaiPose(frame)
                        if frame < 35 {
                            return glRunningKai(x: pose.x, y: pose.y, s: pose.s,
                                                phase: Float(frame) * 0.95, look: 0.8)
                        }
                        // Stopped dead, listening toward the corridor.
                        let breath = sin(Float(frame) * 0.9) * 0.5 + 0.5
                        return glStandingKai(x: pose.x, y: pose.y, s: pose.s,
                                             look: 1, breath: breath)
                    }
                ),
                TwoDLayerSpec(
                    name: "FX - tread splash, breath mist, whirring arcs",
                    parallax: 1.1,
                    cels: glOnTwos { frame in
                        let pose = kaiPose(frame)
                        var shapes: [TwoDShapeSpec] = []
                        if frame < 35 {
                            // Splash off the wet treads, biggest at the pivot.
                            let pivot = frame >= 14 && frame <= 20
                            shapes += glSplash(x: pose.x + 60 * pose.s, y: pose.y + 4,
                                               s: pose.s, spread: pivot ? 1.5 : 0.9)
                        }
                        if frame >= 18 {
                            // Breath mist, uneven once he stops.
                            let mouth: [Float] = frame < 35
                                ? [pose.x + 128 * pose.s, pose.y - 462 * pose.s]
                                : [pose.x + 66 * pose.s, pose.y - 456 * pose.s]
                            shapes += glPuffs(cx: mouth[0], cy: mouth[1],
                                              s: pose.s, drift: Float(frame % 6) * 9)
                        }
                        if frame >= 36 {
                            // Whirring arcs pulsing from the corridor mouth.
                            let pulse = Float(frame % 8) / 8
                            for i in 0..<3 {
                                let r = 46 + Float(i) * 42 + pulse * 30
                                shapes.append(glShape("polyline", points: [
                                    [1795 - r, 905 - r * 0.55],
                                    [1795 - r - 26, 905],
                                    [1795 - r, 905 + r * 0.55],
                                ], color: GL.amber, lineWidth: 6))
                            }
                        }
                        return shapes
                    }
                ),
                TwoDLayerSpec(
                    name: "Foreground railing sweeping past",
                    parallax: 1.3,
                    cels: [TwoDCelSpec(frame: 0, hold: 48, shapes: foreground)]
                ),
            ]
        )
    }

    /// Sheet 14, The Lower Hatch: Kai reaches the oval SUB-UTILITY hatch,
    /// throws his weight on the rusty wheel (iron grinding, rust flakes),
    /// steam hisses as it cracks open onto the warm pipe tunnel, and he
    /// climbs through and sits inside, spent. On twos, 48 frames.
    public static func glassLungLowerHatch() -> TwoDSceneSpec {
        var background: [TwoDShapeSpec] = [
            glShape("rectangle", x: 0, y: 0, width: 1920, height: 1080, fill: GL.wall),
            glShape("rectangle", x: 0, y: 0, width: 1920, height: 185, fill: GL.wallDark),
            glShape("rectangle", x: 0, y: 50, width: 1920, height: 44,
                    color: GL.ink, fill: GL.teal, shade: GL.wallDark, lineWidth: 5),
            glShape("rectangle", x: 0, y: 116, width: 1920, height: 30,
                    color: GL.ink, fill: GL.slate, shade: GL.wallDark, lineWidth: 5),
            // Wall seams, rust weeps, junction box with red indicator.
            glShape("line", from: [640, 185], to: [640, 920], color: GL.ink, lineWidth: 4),
            glShape("line", from: [1010, 185], to: [1010, 920], color: GL.ink, lineWidth: 4),
            glShape("line", from: [720, 240], to: [705, 640], color: GL.rust, lineWidth: 10),
            glShape("line", from: [940, 300], to: [955, 700], color: GL.rust, lineWidth: 8),
            glShape("rectangle", x: 1712, y: 330, width: 92, height: 124,
                    color: GL.ink, fill: GL.slate, shade: GL.wallDark, lineWidth: 5),
            glShape("circle", center: [1758, 368], radius: 11,
                    fill: TwoDColorValue.hex("clock-red")),
            // Floor with drain grate.
            glShape("polygon", points: [[0, 920], [1920, 920], [1920, 1080], [0, 1080]],
                    color: GL.ink, fill: GL.slate, lineWidth: 4),
            glShape("line", from: [0, 982], to: [1920, 982], color: GL.ink, lineWidth: 4),
            glShape("rectangle", x: 760, y: 992, width: 240, height: 44,
                    color: GL.ink, fill: GL.wallDark, lineWidth: 4),
        ]
        for i in 0..<6 {
            let gx = 788 + Float(i) * 38
            background.append(glShape("line", from: [gx, 998], to: [gx, 1030],
                                      color: GL.slate, lineWidth: 7))
        }
        // Stair flight Kai arrives down, upper left.
        var stairs: [TwoDShapeSpec] = []
        stairs += glStairFlight(x0: 40, y0: 470, x1: 520, y1: 800, steps: 6)
        stairs += glRailing(x0: 70, y0: 345, x1: 550, y1: 675, drop: 140, posts: 5)
        stairs.append(glShape("polygon", points: [
            [500, 800], [760, 845], [760, 925], [500, 925],
        ], color: GL.ink, fill: GL.wallDark, lineWidth: 5))

        // Warm pipe tunnel revealed inside the hatch as it opens.
        func tunnelInterior(_ frame: Int) -> [TwoDShapeSpec] {
            let open = glSeg(frame, 28, 38)
            guard open > 0.02 else { return [] }
            let rx = glLerp(30, 238, open)
            var shapes: [TwoDShapeSpec] = [
                glShape("ellipse", center: [1370, 545], radiusX: rx, radiusY: 322,
                        color: GL.ink, fill: GL.warmDeep, lineWidth: 6),
                glShape("ellipse", center: [1370, 545], radiusX: rx * 0.78,
                        radiusY: 262, fill: GL.warm),
            ]
            if open > 0.45 {
                // Receding tunnel rings, side pipes, amber lamps, far dark.
                for i in 0..<3 {
                    let t = Float(i) / 3
                    shapes.append(glShape(
                        "ellipse", center: [1370, 545],
                        radiusX: rx * glLerp(0.72, 0.34, t),
                        radiusY: glLerp(238, 118, t),
                        color: GL.warmDeep, lineWidth: 9))
                }
                shapes.append(glShape("ellipse", center: [1370, 545],
                                      radiusX: rx * 0.3, radiusY: 104, fill: GL.ink))
                shapes.append(glShape("line", from: [1370 - rx * 0.8, 735],
                                      to: [1370 - rx * 0.28, 625],
                                      color: GL.rust, lineWidth: 26))
                shapes.append(glShape("line", from: [1370 + rx * 0.8, 735],
                                      to: [1370 + rx * 0.28, 625],
                                      color: GL.rust, lineWidth: 26))
                shapes.append(glShape("circle", center: [1370 - rx * 0.55, 385],
                                      radius: 17, color: GL.warmDeep, fill: GL.warm,
                                      lineWidth: 4))
                shapes.append(glShape("circle", center: [1370 + rx * 0.55, 385],
                                      radius: 17, color: GL.warmDeep, fill: GL.warm,
                                      lineWidth: 4))
                // Warm spill across the floor.
                shapes.append(glShape("polygon", points: [
                    [1180, 905], [1560, 905], [1690, 1065], [1020, 1065],
                ], fill: GL.beam))
            }
            return shapes
        }
        // The hatch itself: oval frame, swinging door, rotating wheel.
        func hatch(_ frame: Int) -> [TwoDShapeSpec] {
            let turn = glSeg(frame, 14, 28)
            let open = glSeg(frame, 28, 38)
            let doorCX = glLerp(1370, 1595, open)
            let doorRX = glLerp(252, 128, open)
            let wheelAngle = glLerp(18, -168, turn) + open * 40
            var shapes: [TwoDShapeSpec] = [
                // Riveted oval frame as a thick ring, so the tunnel
                // interior is not covered when the door opens.
                glShape("ellipse", center: [1370, 545], radiusX: 302, radiusY: 378,
                        color: GL.ink, lineWidth: 8),
                glShape("ellipse", center: [1370, 545], radiusX: 286, radiusY: 361,
                        color: GL.slate, lineWidth: 34),
                // Inner seal ring only: the warm tunnel shows through it
                // once the door swings clear.
                glShape("ellipse", center: [1370, 545], radiusX: 268, radiusY: 342,
                        color: GL.ink, lineWidth: 14),
            ]
            for i in 0..<12 {
                let rad = Float(i) / 12 * 2 * .pi
                shapes.append(glShape(
                    "circle",
                    center: [1370 + 285 * cos(rad), 545 + 360 * sin(rad)],
                    radius: 13, color: GL.ink, fill: GL.wall, lineWidth: 4))
            }
            // Hinge barrels on the right, locking dogs on the left.
            for hingeY: Float in [330, 545, 760] {
                shapes.append(glShape("rectangle", x: 1638, y: hingeY - 42,
                                      width: 52, height: 84, color: GL.ink,
                                      fill: GL.wallDark, lineWidth: 5))
            }
            for dogY: Float in [400, 690] {
                shapes.append(glShape("rectangle", x: 1046, y: dogY - 20,
                                      width: 74, height: 40, color: GL.ink,
                                      fill: GL.wallDark, lineWidth: 5))
            }
            // Door slab swinging toward the hinges as it opens.
            shapes.append(glShape("ellipse", center: [doorCX, 545],
                                  radiusX: doorRX, radiusY: 330,
                                  color: GL.ink, fill: GL.wall,
                                  shade: GL.slate, lineWidth: 7))
            shapes.append(glShape("ellipse", center: [doorCX, 545],
                                  radiusX: doorRX * 0.82, radiusY: 282,
                                  color: GL.slate, lineWidth: 6))
            // SUB-UTILITY sign plate riding the door (abstract blocks).
            let signW = glLerp(196, 104, open)
            shapes.append(glShape("rectangle", x: doorCX - signW / 2, y: 262,
                                  width: signW, height: 58, color: GL.rust,
                                  fill: GL.tee, lineWidth: 5))
            shapes.append(glShape("rectangle", x: doorCX - signW / 2 + 16, y: 282,
                                  width: signW * 0.42, height: 18, fill: GL.rust))
            shapes.append(glShape("rectangle", x: doorCX + signW * 0.08, y: 282,
                                  width: signW * 0.3, height: 18, fill: GL.ink))
            // Rust streaks down the slab.
            shapes.append(glShape("line", from: [doorCX - doorRX * 0.45, 360],
                                  to: [doorCX - doorRX * 0.5, 720],
                                  color: GL.rust, lineWidth: 10))
            shapes.append(glShape("line", from: [doorCX + doorRX * 0.4, 380],
                                  to: [doorCX + doorRX * 0.45, 660],
                                  color: GL.rust, lineWidth: 8))
            // The wheel, turning past half a turn under Kai's hands.
            shapes += glWheel(cx: doorCX, cy: 545, r: glLerp(138, 86, open),
                              angle: wheelAngle)
            return shapes
        }
        return TwoDSceneSpec(
            name: "Glass Lung EP01 - The Lower Hatch",
            width: 1920, height: 1080, fps: 24, startFrame: 0, endFrame: 47,
            backgroundColor: GL.wallDark,
            // Push-in toward the hatch wheel.
            camera: [
                TwoDCameraKeySpec(frame: 0, center: [940, 540], zoom: 1, interpolation: "ease"),
                TwoDCameraKeySpec(frame: 47, center: [1130, 555], zoom: 1.2, interpolation: "ease"),
            ],
            look: .preset("glass-lung"),
            layers: [
                TwoDLayerSpec(
                    name: "Background - lower landing wall and floor",
                    parallax: 0.55,
                    cels: [TwoDCelSpec(frame: 0, hold: 48, shapes: background)]
                ),
                TwoDLayerSpec(
                    name: "Arrival stair flight and railing",
                    parallax: 0.7,
                    cels: [TwoDCelSpec(frame: 0, hold: 48, shapes: stairs)]
                ),
                TwoDLayerSpec(
                    name: "Warm pipe tunnel inside the hatch",
                    parallax: 0.82,
                    cels: glOnTwos(tunnelInterior)
                ),
                TwoDLayerSpec(
                    name: "Oval hatch door and rusty wheel",
                    parallax: 1.08,
                    cels: glOnTwos(hatch)
                ),
                TwoDLayerSpec(
                    name: "Kai (dark hair, olive jacket) - run in, strain, climb through",
                    cels: glOnTwos { frame in
                        if frame < 12 {
                            let t = glSeg(frame, 0, 11)
                            return glRunningKai(x: glLerp(430, 905, t), y: 935,
                                                s: 0.98, phase: Float(frame) * 0.95,
                                                look: 0.9)
                        }
                        if frame < 30 {
                            // Gripping the rim, weight thrown into the turn.
                            let lean = glSeg(frame, 12, 20)
                            let shudder = frame >= 18
                                ? sin(Float(frame) * 2.3) * 4 * lean : 0
                            return glStrainingKai(
                                x: 950 + shudder, y: 938, s: 0.98, lean: lean,
                                grip: [1262, 452])
                        }
                        if frame < 36 {
                            // Steam bursts out; Kai recoils a step.
                            let back = glSeg(frame, 30, 33)
                            return glStandingKai(x: glLerp(985, 905, back), y: 938,
                                                 s: 0.98, look: 0.9,
                                                 breath: sin(Float(frame)) * 0.5 + 0.5)
                        }
                        if frame < 44 {
                            // Climbing through the oval onto the sill.
                            let through = glSeg(frame, 36, 43)
                            return glKneelingKai(
                                x: glLerp(1080, 1335, through), y: 905,
                                s: glLerp(0.98, 0.88, through), rise: through * 0.5,
                                look: 0.6, reach: 1)
                        }
                        // Inside at last, seated against the tunnel wall.
                        return glCurledKai(x: 1405, y: 888, s: 0.78,
                                           handToMouth: 0, tremble: 0, look: -0.6)
                    }
                ),
                TwoDLayerSpec(
                    name: "FX - rust flakes, strain ticks, steam hiss",
                    parallax: 1.15,
                    cels: glOnTwos { frame in
                        var shapes: [TwoDShapeSpec] = []
                        if frame >= 14, frame < 30 {
                            // Rust flakes raining off the grinding wheel.
                            for i in 0..<9 {
                                let fall = Float((frame * 3 + i * 17) % 26) / 26
                                let fx = 1215 + Float(i % 5) * 62 + sin(Float(i * 7)) * 26
                                shapes.append(glShape(
                                    "rectangle", x: fx, y: 560 + fall * 330,
                                    width: 13, height: 9, fill: GL.rust))
                            }
                            // Strain ticks at the rim.
                            for tick: [Float] in [[1175, 405], [1245, 355], [1150, 640]] {
                                shapes.append(glShape(
                                    "line", from: tick,
                                    to: [tick[0] - 30, tick[1] - 20],
                                    color: GL.amber, lineWidth: 6))
                            }
                        }
                        if frame >= 28, frame < 42 {
                            // Steam hissing around the seal as it cracks.
                            let burst = glSeg(frame, 28, 34)
                            shapes += glPuffs(cx: 1165, cy: 470, s: 1.5 * burst + 0.4,
                                              drift: -Float(frame - 28) * 14)
                            shapes += glPuffs(cx: 1195, cy: 660, s: 1.2 * burst + 0.3,
                                              drift: -Float(frame - 28) * 10)
                        }
                        return shapes
                    }
                ),
                TwoDLayerSpec(
                    name: "Foreground pipes framing the hatch",
                    parallax: 1.3,
                    cels: [TwoDCelSpec(frame: 0, hold: 48, shapes: glPipes(x: 1812))]
                ),
            ]
        )
    }

    /// Sheet 15, The Utility Crawl: Kai low-crawls the round utility
    /// tunnel through steam, under the cable trunk, reaches up to the
    /// hanging cables, then finds the ladder and starts to climb toward
    /// the light. On twos, 48 frames.
    public static func glassLungUtilityCrawl() -> TwoDSceneSpec {
        // Round tunnel receding to a dark vanishing point, left of center.
        var tunnel: [TwoDShapeSpec] = [
            glShape("rectangle", x: 0, y: 0, width: 1920, height: 1080, fill: GL.wallDark),
            glShape("ellipse", center: [860, 540], radiusX: 1010, radiusY: 560,
                    color: GL.ink, fill: GL.wall, lineWidth: 8),
        ]
        for i in 0..<5 {
            let t = Float(i) / 5
            tunnel.append(glShape(
                "ellipse",
                center: [glLerp(860, 735, t), glLerp(540, 522, t)],
                radiusX: glLerp(880, 300, t), radiusY: glLerp(482, 168, t),
                color: i % 2 == 0 ? GL.teal : GL.slate, lineWidth: 13))
        }
        tunnel.append(glShape("ellipse", center: [725, 520], radiusX: 255,
                              radiusY: 145, color: GL.ink, fill: GL.ink, lineWidth: 6))
        // Amber tunnel lamps with glow, shrinking with distance.
        for (lx, ly, lr) in [(300.0, 300.0, 30.0), (560.0, 345.0, 21.0), (700.0, 385.0, 14.0)] as [(Float, Float, Float)] {
            tunnel.append(glShape("ellipse", center: [lx, ly], radiusX: lr * 3.4,
                                  radiusY: lr * 2.1, fill: GL.beam))
            tunnel.append(glShape("circle", center: [lx, ly], radius: lr,
                                  color: GL.warmDeep, fill: GL.warm, lineWidth: 5))
        }
        // Pipes running the tunnel length, top and bottom, both sides.
        var pipes: [TwoDShapeSpec] = []
        let runs: [(Float, Float, Float, Float, TwoDColorValue, Float)] = [
            (-40, 150, 700, 392, GL.teal, 54),
            (-40, 245, 705, 428, GL.slate, 38),
            (1960, 120, 790, 390, GL.teal, 54),
            (1960, 225, 800, 425, GL.slate, 38),
            (-40, 905, 690, 655, GL.teal, 62),
            (1960, 890, 800, 650, GL.teal, 62),
            (1960, 985, 815, 700, GL.slate, 42),
        ]
        for (x0, y0, x1, y1, color, width) in runs {
            pipes.append(glShape("line", from: [x0, y0], to: [x1, y1],
                                 color: color, lineWidth: width))
            pipes.append(glShape("line", from: [x0, y0 - width * 0.28],
                                 to: [x1, y1 - width * 0.28],
                                 color: GL.ink, lineWidth: 5))
            // Joint bands along each run.
            for i in 1...3 {
                let t = Float(i) / 4
                let bx = glLerp(x0, x1, t), by = glLerp(y0, y1, t)
                pipes.append(glShape("line", from: [bx, by - width * 0.62],
                                     to: [bx, by + width * 0.62],
                                     color: GL.ink, lineWidth: 11))
            }
        }
        // Steam valve on the upper-left pipe, red wheel.
        pipes.append(glShape("rectangle", x: 468, y: 218, width: 34, height: 74,
                             color: GL.ink, fill: GL.slate, lineWidth: 5))
        pipes += glWheel(cx: 485, cy: 196, r: 52, angle: 24)
        // Floor grate walkway down the tunnel center.
        pipes.append(glShape("polygon", points: [
            [180, 1080], [700, 700], [860, 700], [1500, 1080],
        ], color: GL.ink, fill: GL.slate, shade: GL.wallDark, lineWidth: 5))
        for i in 0..<8 {
            let t = pow(Float(i) / 8, 1.5)
            let gy = glLerp(1060, 712, t)
            pipes.append(glShape("line", from: [glLerp(215, 705, t), gy],
                                 to: [glLerp(1440, 855, t), gy],
                                 color: GL.ink, lineWidth: 5))
        }
        // Cable trunk overhead right: bundled runs sagging between clamps.
        var cables: [TwoDShapeSpec] = []
        for i in 0..<5 {
            let sag = Float(i) * 26
            cables.append(glShape("polyline", points: [
                [1010, 120 + sag], [1240, 235 + sag], [1470, 150 + sag],
                [1700, 250 + sag], [1940, 165 + sag],
            ], color: i % 2 == 0 ? GL.ink : GL.teal, lineWidth: 17))
        }
        for clampX: Float in [1240, 1700] {
            cables.append(glShape("rectangle", x: clampX - 20, y: 128, width: 40,
                                  height: 150, color: GL.ink, fill: GL.rust,
                                  lineWidth: 5))
        }
        // Loose cable ends hanging where Kai reaches up.
        for i in 0..<4 {
            let hx = 1160 + Float(i) * 52
            cables.append(glShape("polyline", points: [
                [hx, 245], [hx + 26, 360 + Float(i) * 22], [hx - 8, 470 + Float(i) * 26],
            ], color: GL.ink, lineWidth: 13))
            cables.append(glShape("circle", center: [hx - 8, 478 + Float(i) * 26],
                                  radius: 11, color: GL.ink, fill: GL.rust, lineWidth: 3))
        }
        // Ladder at the tunnel's right end, warm light shaft from above.
        var ladder: [TwoDShapeSpec] = [
            glShape("polygon", points: [
                [1425, 60], [1665, 60], [1725, 950], [1365, 950],
            ], fill: GL.beam),
            glShape("rectangle", x: 1392, y: 40, width: 306, height: 54,
                    color: GL.ink, fill: GL.warm, lineWidth: 6),
            glShape("line", from: [1436, 90], to: [1436, 960], color: GL.rust, lineWidth: 22),
            glShape("line", from: [1654, 90], to: [1654, 960], color: GL.rust, lineWidth: 22),
        ]
        for i in 0..<10 {
            let ry = 165 + Float(i) * 84
            ladder.append(glShape("line", from: [1436, ry], to: [1654, ry],
                                  color: GL.slate, lineWidth: 16))
        }
        // Foreground hanging cables, big and near.
        var foreground: [TwoDShapeSpec] = []
        for i in 0..<3 {
            let fx = 120 + Float(i) * 120
            foreground.append(glShape("polyline", points: [
                [fx, -30], [fx + 70, 210 + Float(i) * 60], [fx + 6, 430 + Float(i) * 70],
            ], color: GL.ink, lineWidth: 30))
        }
        foreground.append(glShape("polyline", points: [
            [1870, -30], [1795, 260], [1860, 520],
        ], color: GL.ink, lineWidth: 32))
        return TwoDSceneSpec(
            name: "Glass Lung EP01 - The Utility Crawl",
            width: 1920, height: 1080, fps: 24, startFrame: 0, endFrame: 47,
            backgroundColor: GL.wallDark,
            // Pan right with the crawl, tilting up to the ladder light.
            camera: [
                TwoDCameraKeySpec(frame: 0, center: [890, 555], zoom: 1, interpolation: "ease"),
                TwoDCameraKeySpec(frame: 47, center: [1075, 525], zoom: 1.16, interpolation: "ease"),
            ],
            look: .preset("glass-lung"),
            layers: [
                TwoDLayerSpec(
                    name: "Background - round utility tunnel",
                    parallax: 0.55,
                    cels: [TwoDCelSpec(frame: 0, hold: 48, shapes: tunnel)]
                ),
                TwoDLayerSpec(
                    name: "Tunnel pipes, steam valve and floor grate",
                    parallax: 0.72,
                    cels: [TwoDCelSpec(frame: 0, hold: 48, shapes: pipes)]
                ),
                TwoDLayerSpec(
                    name: "Cable trunk and hanging cable ends",
                    parallax: 0.85,
                    cels: [TwoDCelSpec(frame: 0, hold: 48, shapes: cables)]
                ),
                TwoDLayerSpec(
                    name: "Ladder and warm light shaft",
                    parallax: 0.9,
                    cels: [TwoDCelSpec(frame: 0, hold: 48, shapes: ladder)]
                ),
                TwoDLayerSpec(
                    name: "Kai (dark hair, olive jacket) - low crawl, reach, climb",
                    cels: glOnTwos { frame in
                        if frame < 27 {
                            let x = glLerp(420, 1045, glSeg(frame, 0, 26))
                            return glCrawlingKai(x: x, y: 928, s: 1.0,
                                                 phase: Float(frame) * 0.8)
                        }
                        if frame < 37 {
                            // Kneeling up, reaching for the hanging cables.
                            let reach = glSeg(frame, 27, 33)
                            return glKneelingKai(x: 1175, y: 938, s: 1.0,
                                                 rise: reach * 0.45, look: 0.7,
                                                 reach: reach)
                        }
                        // On the ladder, climbing toward the light.
                        let climb = glSeg(frame, 37, 47)
                        return glLadderKai(x: 1545, y: glLerp(958, 862, climb),
                                           s: 0.96, phase: Float(frame) * 0.8)
                    }
                ),
                TwoDLayerSpec(
                    name: "FX - drifting steam in the tunnel",
                    parallax: 1.12,
                    cels: glOnTwos { frame in
                        var shapes: [TwoDShapeSpec] = []
                        // Steam rolling along the floor past Kai.
                        let roll = Float(frame % 16) / 16
                        shapes += glPuffs(cx: glLerp(240, 980, roll), cy: 905,
                                          s: 1.7, drift: 60)
                        shapes += glPuffs(cx: glLerp(1050, 320, roll), cy: 845,
                                          s: 1.25, drift: -50)
                        // Valve leak jetting sideways.
                        if frame % 12 < 8 {
                            shapes += glPuffs(cx: 540, cy: 255, s: 0.85,
                                              drift: Float(frame % 12) * 16)
                        }
                        return shapes
                    }
                ),
                TwoDLayerSpec(
                    name: "Foreground hanging cables",
                    parallax: 1.35,
                    cels: [TwoDCelSpec(frame: 0, hold: 48, shapes: foreground)]
                ),
            ]
        )
    }
}
