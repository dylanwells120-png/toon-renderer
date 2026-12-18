import Foundation

/// Hands-on practice scenes for the Glass Lung tutorial course.
/// Each one is built programmatically (deterministic UUIDs) and
/// shipped in samples/ as `tutorial-*.toon2d`, using real Glass Lung
/// cel art where the feature is about artwork, and simple drawn
/// shapes where the feature is about drawing. They are NOT part of
/// Assemble Episode (not in the episode manifest).
public enum TutorialPracticeScenes {
    public struct Practice: Equatable, Sendable, Identifiable {
        public var id: String
        public var title: String
        public var sampleFile: String
        /// Lesson that opens this practice scene.
        public var lessonID: Int
        public var document: TwoDAnimationDocument
    }

    private static func uuid(_ seed: String, _ index: Int) -> UUID {
        var hash: UInt32 = 5381
        for byte in seed.utf8 { hash = hash &* 33 &+ UInt32(byte) }
        let text = String(format: "7e570000-0000-4000-8000-%08x%04x", hash, index)
        return UUID(uuidString: text) ?? UUID()
    }

    private static func color(_ name: String) -> Vec4 {
        GlassLungPalette.color(named: name)?.vec4 ?? Vec4(1, 1, 1, 1)
    }

    private static func doc(
        name: String, endFrame: Int, layers: [TwoDLayer],
        camera: [TwoDCameraKeyframe] = [],
        audio: TwoDAudioTimeline? = nil
    ) -> TwoDAnimationDocument {
        TwoDAnimationDocument(
            name: name, width: 1920, height: 1080, fps: 24,
            startFrame: 0, endFrame: endFrame,
            backgroundColor: color("wall-dark"),
            layers: layers, cameraKeyframes: camera, look: .glassLung,
            audioTimeline: audio)
    }

    private static func celLayer(
        _ seed: String, _ index: Int, name: String, folder: String,
        files: [String], hold: Int, parallax: Float = 1
    ) -> TwoDLayer {
        TwoDLayer(
            id: uuid(seed, index), name: name, kind: .drawing,
            cels: files.enumerated().map { i, file in
                TwoDCel(
                    id: uuid(seed, index * 100 + i), frame: i * hold,
                    images: [TwoDRasterImage(
                        id: uuid(seed, index * 100 + 50 + i),
                        filePath: "\(folder)/\(file)",
                        size: TwoDPoint(1920, 1080))])
            },
            parallaxFactor: parallax)
    }

    private static func stroke(
        _ seed: String, _ index: Int, _ points: [(Float, Float)],
        _ colorName: String, width: Float = 8
    ) -> TwoDStroke {
        TwoDStroke(
            id: uuid(seed, index),
            points: points.map { TwoDPoint($0.0, $0.1) },
            color: color(colorName), width: width)
    }

    private static func fill(
        _ seed: String, _ index: Int, _ points: [(Float, Float)],
        _ colorName: String, shade: String? = nil
    ) -> TwoDFill {
        TwoDFill(
            id: uuid(seed, index),
            points: points.map { TwoDPoint($0.0, $0.1) },
            color: color(colorName),
            shadeColor: shade.map { color($0) })
    }

    // MARK: Scenes

    /// All five FX presets over real tearing-wall art, amount-keyed.
    public static var fxPractice: Practice {
        let seed = "tutorial-fx"
        let art = celLayer(
            seed, 1, name: "Cels (Tearing Wall art)",
            folder: "glass-lung-cels/tearing-wall",
            files: (1...8).map { String(format: "cel_%03d.jpg", $0) }, hold: 12)
        func fx(_ index: Int, _ name: String, _ settings: TwoDFXSettings) -> TwoDLayer {
            TwoDLayer(id: uuid(seed, index), name: name, kind: .fx, fx: settings)
        }
        let layers = [
            art,
            fx(2, "FX Steam (behind glow)", TwoDFXSettings(
                kind: .steam, amount: 0.45, speed: 0.7)),
            fx(3, "FX Glow (halation)", TwoDFXSettings(
                kind: .glow, amount: 0.7, speed: 1)),
            fx(4, "FX Flicker", TwoDFXSettings(
                kind: .flicker, amount: 0.35, speed: 1.4)),
            fx(5, "FX Rain (keyed in)", TwoDFXSettings(
                kind: .rain, amount: 0.8, speed: 1,
                amountKeyframes: [
                    .init(id: uuid(seed, 501), frame: 0, amount: 0),
                    .init(id: uuid(seed, 502), frame: 48, amount: 0.85),
                    .init(id: uuid(seed, 503), frame: 95, amount: 0.85),
                ])),
            fx(6, "FX Shadow Wipe (position keys)", TwoDFXSettings(
                kind: .shadowWipe, amount: 0.85, speed: 1, cycleFrames: 96,
                positionKeyframes: [
                    .init(id: uuid(seed, 601), frame: 0, amount: 0),
                    .init(id: uuid(seed, 602), frame: 95, amount: 1),
                ])),
            TwoDLayer(id: uuid(seed, 7), name: "Paint / fixes", kind: .drawing,
                      cels: [TwoDCel(id: uuid(seed, 700), frame: 0)]),
        ]
        return Practice(
            id: seed, title: "Tutorial — FX Layers over Tearing Wall",
            sampleFile: "tutorial-fx-layers.toon2d", lessonID: 15,
            document: doc(name: "Tutorial — FX Layers over Tearing Wall",
                          endFrame: 95, layers: layers))
    }

    /// Mirror lag: source cels + a lag-follow layer delayed 3 frames.
    public static var mirrorLagPractice: Practice {
        let seed = "tutorial-mirror"
        let source = celLayer(
            seed, 1, name: "Kai (source)",
            folder: "glass-lung-cels/mirror-anomaly",
            files: (1...8).map { String(format: "cel_%03d.jpg", $0) }, hold: 6)
        let mirror = TwoDLayer(
            id: uuid(seed, 2), name: "Mirror (lag 3, same expression)",
            kind: .drawing, opacity: 0.55,
            follow: TwoDLagFollow(sourceLayerID: source.id, delayFrames: 3))
        let paint = TwoDLayer(
            id: uuid(seed, 3), name: "Paint / fixes", kind: .drawing,
            cels: [TwoDCel(id: uuid(seed, 300), frame: 0)])
        return Practice(
            id: seed, title: "Tutorial — Mirror Lag",
            sampleFile: "tutorial-mirror-lag.toon2d", lessonID: 14,
            document: doc(name: "Tutorial — Mirror Lag",
                          endFrame: 47, layers: [source, mirror, paint]))
    }

    /// Switch-layer mouths keyed like a lip-sync pass, over a drawn head.
    public static var switchLipSyncPractice: Practice {
        let seed = "tutorial-switch"
        let head = TwoDLayer(
            id: uuid(seed, 1), name: "Head (drawn)", kind: .drawing,
            cels: [TwoDCel(
                id: uuid(seed, 100), frame: 0,
                strokes: [stroke(seed, 101, [
                    (760, 240), (900, 170), (1060, 190), (1160, 330),
                    (1140, 560), (1020, 700), (860, 700), (740, 540),
                    (760, 240)], "ink", width: 10)],
                fills: [fill(seed, 102, [
                    (760, 240), (900, 170), (1060, 190), (1160, 330),
                    (1140, 560), (1020, 700), (860, 700), (740, 540)],
                    "kai-skin", shade: "teal-grey")])])
        func mouth(_ index: Int, _ name: String,
                   _ points: [(Float, Float)]) -> TwoDLayer {
            TwoDLayer(
                id: uuid(seed, index), name: name, kind: .drawing,
                parentID: uuid(seed, 5),
                cels: [TwoDCel(
                    id: uuid(seed, index * 100), frame: 0,
                    strokes: [stroke(seed, index * 100 + 1, points,
                                     "clock-red", width: 12)])])
        }
        let closed = mouth(2, "Mouth Closed", [(880, 590), (960, 600), (1040, 590)])
        let half = mouth(3, "Mouth Half", [
            (880, 580), (960, 560), (1040, 580), (960, 630), (880, 580)])
        let open = mouth(4, "Mouth Open", [
            (870, 560), (960, 540), (1050, 560), (1030, 660),
            (960, 690), (890, 660), (870, 560)])
        // Loudness-style pattern on twos: closed half open half closed…
        let pattern = [closed, half, open, open, half, closed,
                       half, open, half, closed, closed, half]
        let switchLayer = TwoDLayer(
            id: uuid(seed, 5), name: "Mouth (switch)", kind: .switchGroup,
            switchKeyframes: pattern.enumerated().map { i, child in
                TwoDSwitchKeyframe(
                    id: uuid(seed, 500 + i), frame: i * 4, childLayerID: child.id)
            })
        return Practice(
            id: seed, title: "Tutorial — Switch Layer + Lip Sync",
            sampleFile: "tutorial-switch-lipsync.toon2d", lessonID: 14,
            document: doc(name: "Tutorial — Switch Layer + Lip Sync",
                          endFrame: 47,
                          layers: [head, switchLayer, closed, half, open]))
    }

    /// Parented cutout rig with eased transform keys + motion path.
    public static var cutoutRigPractice: Practice {
        let seed = "tutorial-cutout"
        func part(_ index: Int, _ name: String, parent: UUID?,
                  _ points: [(Float, Float)], _ colorName: String,
                  keys: [TwoDTransformKeyframe]) -> TwoDLayer {
            TwoDLayer(
                id: uuid(seed, index), name: name, kind: .cutout,
                parentID: parent,
                cels: [TwoDCel(
                    id: uuid(seed, index * 100), frame: 0,
                    strokes: [stroke(seed, index * 100 + 1, points + [points[0]],
                                     "ink", width: 8)],
                    fills: [fill(seed, index * 100 + 2, points, colorName,
                                 shade: "teal-grey")])],
                transformKeyframes: keys)
        }
        let torsoID = uuid(seed, 1)
        let torso = part(1, "Torso (cutout parent)", parent: nil,
            [(820, 420), (1100, 420), (1140, 820), (780, 820)], "kai-jacket",
            keys: [
                .init(id: uuid(seed, 110), frame: 0, interpolation: .easeInOut,
                      transform: .init(position: TwoDPoint(-160, 0),
                                       pivot: TwoDPoint(960, 820))),
                .init(id: uuid(seed, 111), frame: 47, interpolation: .easeInOut,
                      transform: .init(position: TwoDPoint(160, 0),
                                       pivot: TwoDPoint(960, 820))),
            ])
        let head = part(2, "Head (child of Torso)", parent: torsoID,
            [(860, 190), (1060, 190), (1080, 420), (840, 420)], "kai-skin",
            keys: [
                .init(id: uuid(seed, 210), frame: 0, interpolation: .easeOut,
                      transform: .init(rotationDegrees: -6,
                                       pivot: TwoDPoint(960, 420))),
                .init(id: uuid(seed, 211), frame: 24, interpolation: .easeInOut,
                      transform: .init(rotationDegrees: 6,
                                       pivot: TwoDPoint(960, 420))),
                .init(id: uuid(seed, 212), frame: 47, interpolation: .easeIn,
                      transform: .init(rotationDegrees: -6,
                                       pivot: TwoDPoint(960, 420))),
            ])
        let arm = part(3, "Arm (child of Torso)", parent: torsoID,
            [(1100, 450), (1330, 620), (1270, 700), (1080, 560)], "kai-jacket",
            keys: [
                .init(id: uuid(seed, 310), frame: 0, interpolation: .easeIn,
                      transform: .init(rotationDegrees: 0,
                                       pivot: TwoDPoint(1100, 500))),
                .init(id: uuid(seed, 311), frame: 47, interpolation: .easeOut,
                      transform: .init(rotationDegrees: -38,
                                       pivot: TwoDPoint(1100, 500))),
            ])
        return Practice(
            id: seed, title: "Tutorial — Cutout Rig + Easing",
            sampleFile: "tutorial-cutout-rig.toon2d", lessonID: 14,
            document: doc(name: "Tutorial — Cutout Rig + Easing",
                          endFrame: 47, layers: [torso, head, arm]))
    }

    /// Closed ink shapes to flood-fill, a paint blob to smudge, and a
    /// wobbly line to sculpt — every pro drawing tool in one cel.
    public static var drawingToolsPractice: Practice {
        let seed = "tutorial-drawing"
        let jacket: [(Float, Float)] = [
            (420, 300), (760, 260), (900, 420), (860, 860),
            (480, 880), (380, 560), (420, 300)]
        let circle: [(Float, Float)] = (0...24).map { i in
            let a = Float(i) / 24 * 2 * .pi
            return (1300 + 210 * cos(a), 480 + 210 * sin(a))
        }
        var wobbly: [(Float, Float)] = []
        for i in 0...20 {
            let x: Float = 300 + Float(i) * 65
            let y: Float = i % 2 == 0 ? 916 : 984
            wobbly.append((x, y))
        }
        let layer = TwoDLayer(
            id: uuid(seed, 1), name: "Practice cel (fill / smudge / sculpt)",
            kind: .drawing,
            cels: [TwoDCel(
                id: uuid(seed, 100), frame: 0,
                strokes: [
                    stroke(seed, 101, jacket, "ink", width: 10),
                    stroke(seed, 102, circle, "ink", width: 10),
                    stroke(seed, 103, wobbly, "sodium-amber", width: 14),
                ],
                fills: [fill(seed, 104, [
                    (1150, 760), (1500, 720), (1560, 900), (1200, 940)],
                    "sodium-amber", shade: "clock-red")])])
        let paint = TwoDLayer(
            id: uuid(seed, 2), name: "Paint / fixes", kind: .drawing,
            cels: [TwoDCel(id: uuid(seed, 200), frame: 0)])
        return Practice(
            id: seed, title: "Tutorial — Drawing Tools Practice",
            sampleFile: "tutorial-drawing-tools.toon2d", lessonID: 13,
            document: doc(name: "Tutorial — Drawing Tools Practice",
                          endFrame: 47, layers: [layer, paint]))
    }

    /// Three-plane multiplane: parallax 0.3 / 0.6 / 1.0 + camera move.
    public static var cameraParallaxPractice: Practice {
        let seed = "tutorial-camera"
        func plane(_ index: Int, _ name: String, _ parallax: Float,
                   _ rect: [(Float, Float)], _ colorName: String) -> TwoDLayer {
            TwoDLayer(
                id: uuid(seed, index), name: name, kind: .drawing,
                cels: [TwoDCel(
                    id: uuid(seed, index * 100), frame: 0,
                    fills: [fill(seed, index * 100 + 1, rect, colorName)])],
                parallaxFactor: parallax)
        }
        let layers = [
            plane(1, "Far skyline (parallax 0.3)", 0.3,
                  [(0, 0), (1920, 0), (1920, 700), (0, 700)], "teal-grey"),
            plane(2, "Mid pipes (parallax 0.6)", 0.6,
                  [(0, 620), (1920, 560), (1920, 900), (0, 960)], "slate"),
            celLayer(seed, 3, name: "Kai cels (parallax 1.0)",
                     folder: "glass-lung-cels/catwalk",
                     files: ["cel_003_catwalk_crawl.jpg",
                             "cel_003b_approach_glass.jpg",
                             "cel_004_discovery_0558.jpg"], hold: 16),
        ]
        let camera = [
            TwoDCameraKeyframe(
                id: uuid(seed, 401), frame: 0,
                center: TwoDPoint(820, 540), zoom: 1, interpolation: .easeInOut),
            TwoDCameraKeyframe(
                id: uuid(seed, 402), frame: 47,
                center: TwoDPoint(1100, 540), zoom: 1.18, interpolation: .easeInOut),
        ]
        return Practice(
            id: seed, title: "Tutorial — Camera + Parallax",
            sampleFile: "tutorial-camera-parallax.toon2d", lessonID: 16,
            document: doc(name: "Tutorial — Camera + Parallax",
                          endFrame: 47, layers: layers, camera: camera))
    }


    /// Audio mixing practice: five viseme mouths (closed/half/open/
    /// wide/round) on a switch layer, the four standard audio tracks
    /// preset for a mix, and cue markers to jump between. No binary
    /// audio ships — record or import your own voice/music clips.
    public static var audioMixPractice: Practice {
        let seed = "tutorial-audio"
        let head = TwoDLayer(
            id: uuid(seed, 1), name: "Head (drawn)", kind: .drawing,
            cels: [TwoDCel(
                id: uuid(seed, 100), frame: 0,
                strokes: [stroke(seed, 101, [
                    (760, 240), (900, 170), (1060, 190), (1160, 330),
                    (1140, 560), (1020, 700), (860, 700), (740, 540),
                    (760, 240)], "ink", width: 10)],
                fills: [fill(seed, 102, [
                    (760, 240), (900, 170), (1060, 190), (1160, 330),
                    (1140, 560), (1020, 700), (860, 700), (740, 540)],
                    "kai-skin", shade: "teal-grey")])])
        func mouth(_ index: Int, _ name: String,
                   _ points: [(Float, Float)]) -> TwoDLayer {
            TwoDLayer(
                id: uuid(seed, index), name: name, kind: .drawing,
                parentID: uuid(seed, 7),
                cels: [TwoDCel(
                    id: uuid(seed, index * 100), frame: 0,
                    strokes: [stroke(seed, index * 100 + 1, points,
                                     "clock-red", width: 12)])])
        }
        let closed = mouth(2, "Mouth Closed", [(880, 590), (960, 600), (1040, 590)])
        let half = mouth(3, "Mouth Half", [
            (880, 580), (960, 560), (1040, 580), (960, 630), (880, 580)])
        let open = mouth(4, "Mouth Open", [
            (870, 560), (960, 540), (1050, 560), (1030, 660),
            (960, 690), (890, 660), (870, 560)])
        let wide = mouth(5, "Mouth Wide", [
            (850, 585), (920, 570), (1000, 570), (1070, 585),
            (1000, 615), (920, 615), (850, 585)])
        let round = mouth(6, "Mouth Round", [
            (930, 565), (990, 565), (1005, 600), (990, 635),
            (930, 635), (915, 600), (930, 565)])
        let pattern = [closed, half, open, wide, round, half,
                       closed, open, round, wide, half, closed]
        let switchLayer = TwoDLayer(
            id: uuid(seed, 7), name: "Mouth (switch)", kind: .switchGroup,
            switchKeyframes: pattern.enumerated().map { i, child in
                TwoDSwitchKeyframe(
                    id: uuid(seed, 700 + i), frame: i * 8, childLayerID: child.id)
            })
        var audio = TwoDAudioTimeline.standard
        // A sensible starting mix: dialogue front and center, music
        // under, SFX slightly right, ambience wide and quiet.
        for index in audio.tracks.indices {
            switch audio.tracks[index].kind {
            case .dialogue: audio.tracks[index].volume = 1
            case .music: audio.tracks[index].volume = 0.55
            case .sfx:
                audio.tracks[index].volume = 0.8
                audio.tracks[index].pan = 0.25
            case .ambience: audio.tracks[index].volume = 0.35
            case .custom: break
            }
        }
        audio.masterVolume = 0.9
        audio.normalizeOnExport = true
        audio.assembleCrossfadeFrames = 12
        // Effects-suite practice (0.25.0, Lesson 22): Dialogue Clean
        // on Dialogue, Music Bed + auto-duck + volume automation on
        // Music, Concrete Hall on Ambience, master glue + limiter,
        // YouTube LUFS mastering, punch region for loop takes.
        func presetChain(_ id: String, seedOffset: Int) -> [TwoDAudioEffect] {
            guard let preset = TwoDAudioPresets.preset(id: id) else { return [] }
            return preset.effects.enumerated().map { index, effect in
                TwoDAudioEffect(
                    id: uuid(seed, seedOffset + index), kind: effect.kind,
                    name: effect.name, params: effect.params)
            }
        }
        for index in audio.tracks.indices {
            switch audio.tracks[index].kind {
            case .dialogue:
                audio.tracks[index].effects = presetChain(
                    "dialogue-clean", seedOffset: 810)
            case .music:
                audio.tracks[index].effects = presetChain(
                    "music-bed", seedOffset: 820)
                audio.tracks[index].ducking = TwoDAudioDucking(
                    isEnabled: true, amountDB: 8)
                audio.tracks[index].automation = [
                    TwoDAudioAutomationLane(
                        id: uuid(seed, 830), parameter: .volume,
                        points: [
                            TwoDAudioAutomationPoint(
                                id: uuid(seed, 831), frame: 0, value: 0.4,
                                easing: .easeInOut),
                            TwoDAudioAutomationPoint(
                                id: uuid(seed, 832), frame: 72, value: 0.85,
                                easing: .easeInOut),
                            TwoDAudioAutomationPoint(
                                id: uuid(seed, 833), frame: 95, value: 0.5),
                        ]),
                ]
            case .ambience:
                audio.tracks[index].effects = presetChain(
                    "concrete-hall", seedOffset: 840)
            case .sfx, .custom:
                break
            }
        }
        audio.masterEffects = presetChain("master-youtube", seedOffset: 850)
        audio.loudnessTarget = .youtube
        audio.punchInFrame = 0
        audio.punchOutFrame = 48
        audio.loopRecord = true
        audio.markers = [
            TwoDAudioMarker(
                id: uuid(seed, 801), name: "Line 1 start", frame: 0),
            TwoDAudioMarker(
                id: uuid(seed, 802), name: "Door slam (SFX hit)",
                frame: 48, note: "Place the slam clip here"),
            TwoDAudioMarker(
                id: uuid(seed, 803), name: "Music swell", frame: 72),
        ]
        return Practice(
            id: seed, title: "Tutorial — Audio Mixing + Lip Sync",
            sampleFile: "tutorial-audio-mix.toon2d", lessonID: 21,
            document: doc(
                name: "Tutorial — Audio Mixing + Lip Sync",
                endFrame: 95,
                layers: [head, switchLayer, closed, half, open, wide, round],
                audio: audio))
    }

    /// Kai puppet: bone rig + IK + face switches + pose library,
    /// walk cycle keyed and baked on twos (Lesson 24).
    public static var puppetPractice: Practice {
        Practice(
            id: "tutorial-puppet", title: "Tutorial — Kai Puppet Rig",
            sampleFile: "tutorial-puppet-rig.toon2d", lessonID: 24,
            document: TwoDPuppetSample.kaiDocument())
    }

    public static var all: [Practice] {
        [drawingToolsPractice, cutoutRigPractice, switchLipSyncPractice,
         mirrorLagPractice, fxPractice, cameraParallaxPractice,
         audioMixPractice, puppetPractice]
    }

    public static func practice(sampleFile: String) -> Practice? {
        all.first { $0.sampleFile == sampleFile }
    }
}
