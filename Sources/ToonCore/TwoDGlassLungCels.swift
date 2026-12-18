import Foundation

// MARK: - Glass Lung cel-art scenes (samples/glass-lung-*-cels.toon2d)
//
// The real show art, generated cel by cel (keys + inbetweens) and shipped
// as full-frame raster cels under samples/glass-lung-cels/<scene>/. Each
// scene document references its JPEGs by path relative to the .toon2d in
// samples/, holds per the timing chart, Glass Lung film look on, plus an
// empty "Paint / fixes" layer on top so Dylan can paint over the cels
// with the brush tools without touching the artwork layer.
//
// The shape-drawn samples (glass-lung-catwalk.toon2d, Sheets 10-15) stay
// in the repo as timing/blocking reference only — these cel scenes are
// the production art.

public struct GlassLungCelScene: Equatable, Sendable {
    public struct Cel: Equatable, Sendable {
        /// JPEG filename inside `folder`.
        public var file: String
        /// Timeline frames this drawing holds (24 fps).
        public var holdFrames: Int
        public var isKey: Bool

        public init(file: String, holdFrames: Int, isKey: Bool) {
            self.file = file
            self.holdFrames = holdFrames
            self.isKey = isKey
        }
    }

    public var id: String
    public var title: String
    /// Committed document in samples/.
    public var sampleFile: String
    /// Cel image folder, relative to samples/.
    public var folder: String
    public var cels: [Cel]
    /// True when cels were extracted from a finished rendered clip
    /// (video reference -> editable cels), not generated cel by cel.
    public var extractedFromClip: Bool
    /// Optional gentle push-in: (startFrame, endZoom). Nil = locked off.
    public var pushIn: (startFrame: Int, endZoom: Float)?

    public init(
        id: String, title: String, sampleFile: String, folder: String,
        cels: [Cel], pushIn: (startFrame: Int, endZoom: Float)? = nil,
        extractedFromClip: Bool = false
    ) {
        self.id = id
        self.title = title
        self.sampleFile = sampleFile
        self.folder = folder
        self.cels = cels
        self.extractedFromClip = extractedFromClip
        self.pushIn = pushIn
    }

    public static func == (lhs: GlassLungCelScene, rhs: GlassLungCelScene) -> Bool {
        lhs.id == rhs.id && lhs.title == rhs.title
            && lhs.sampleFile == rhs.sampleFile && lhs.folder == rhs.folder
            && lhs.cels == rhs.cels
            && lhs.extractedFromClip == rhs.extractedFromClip
            && lhs.pushIn?.startFrame == rhs.pushIn?.startFrame
            && lhs.pushIn?.endZoom == rhs.pushIn?.endZoom
    }

    public var totalFrames: Int { cels.map(\.holdFrames).reduce(0, +) }
    public var keyCount: Int { cels.filter(\.isKey).count }
    public var inbetweenCount: Int { cels.count - keyCount }

    /// Start frame of each cel on the timeline.
    public var celStartFrames: [Int] {
        var frames: [Int] = []
        var frame = 0
        for cel in cels {
            frames.append(frame)
            frame += cel.holdFrames
        }
        return frames
    }

    /// Builds the scene document. Deterministic UUIDs (derived from the
    /// scene id + index) so regenerating samples produces no churn.
    public func document() -> TwoDAnimationDocument {
        func uuid(_ suffix: String) -> UUID {
            // Stable, human-readable ids: 404b0000-…-<scene hash>-<index>.
            var hash: UInt32 = 5381
            for byte in id.utf8 { hash = hash &* 33 &+ UInt32(byte) }
            let text = String(
                format: "404b0000-0000-4000-8000-%08x%04x",
                hash, Int(suffix) ?? 0
            )
            return UUID(uuidString: text) ?? UUID()
        }
        let starts = celStartFrames
        let celLayer = TwoDLayer(
            id: uuid("1"), name: "Cels", kind: .drawing,
            cels: zip(cels, starts).enumerated().map { index, pair in
                TwoDCel(
                    id: uuid(String(100 + index)),
                    frame: pair.1,
                    images: [TwoDRasterImage(
                        id: uuid(String(200 + index)),
                        filePath: "\(folder)/\(pair.0.file)",
                        position: .zero,
                        size: TwoDPoint(1920, 1080)
                    )]
                )
            }
        )
        let paintLayer = TwoDLayer(
            id: uuid("2"), name: "Paint / fixes", kind: .drawing,
            cels: [TwoDCel(id: uuid("300"), frame: 0)]
        )
        var camera: [TwoDCameraKeyframe] = []
        if let pushIn {
            let center = TwoDPoint(960, 540)
            camera = [
                TwoDCameraKeyframe(
                    id: uuid("400"), frame: pushIn.startFrame,
                    center: center, zoom: 1, interpolation: .ease
                ),
                TwoDCameraKeyframe(
                    id: uuid("401"), frame: totalFrames - 1,
                    center: center, zoom: pushIn.endZoom, interpolation: .ease
                ),
            ]
        }
        return TwoDAnimationDocument(
            name: title,
            width: 1920, height: 1080, fps: 24,
            startFrame: 0, endFrame: totalFrames - 1,
            // Wall-dark, so letterbox/weave edges match the art.
            backgroundColor: GlassLungPalette.color(named: "wall-dark")!.vec4,
            layers: [celLayer, paintLayer],
            cameraKeyframes: camera,
            look: .glassLung
        )
    }
}

public enum GlassLungCelScenes {
    /// Every scene that exists as cel artwork, in story order: the 7
    /// finished clips converted back into editable cel scenes (frames
    /// extracted at 4 drawings/sec, each cel holding 6 frames at 24 fps,
    /// so timing matches the clip), then catwalk + Sheets 10-19
    /// generated cel by cel. Holds come from their timing charts
    /// (Sheets 11/12 inbetweens landed with Sheet 17).
    public static let all: [GlassLungCelScene] =
        clipScenes + generatedScenes

    /// A finished clip as cels: `count` extracted drawings, 6f holds.
    private static func extracted(
        id: String, title: String, folder: String, count: Int
    ) -> GlassLungCelScene {
        GlassLungCelScene(
            id: id,
            title: "Glass Lung EP01 - \(title) (cels from finished clip)",
            sampleFile: "glass-lung-\(id)-cels.toon2d",
            folder: "glass-lung-cels/\(folder)",
            cels: (1...count).map { index in
                .init(
                    file: String(format: "cel_%03d.jpg", index),
                    holdFrames: 6,
                    isKey: (index - 1) % 8 == 0
                )
            },
            extractedFromClip: true
        )
    }

    public static let clipScenes: [GlassLungCelScene] = [
        extracted(id: "cold-open", title: "Cold Open", folder: "cold-open", count: 60),
        extracted(id: "mirror-anomaly", title: "Mirror Anomaly", folder: "mirror-anomaly", count: 48),
        extracted(id: "transit", title: "Transit", folder: "transit", count: 60),
        extracted(id: "plant-7", title: "Plant 7", folder: "plant-7", count: 60),
        extracted(id: "glass-slide", title: "Glass Slide Discovery", folder: "glass-slide", count: 60),
        extracted(id: "archive", title: "Archive Discovery", folder: "archive", count: 60),
        extracted(id: "tearing-wall", title: "Tearing Wall", folder: "tearing-wall", count: 60),
    ]

    public static let generatedScenes: [GlassLungCelScene] = [
        GlassLungCelScene(
            id: "catwalk-discovery",
            title: "Glass Lung EP01 - Catwalk Discovery (cels)",
            sampleFile: "glass-lung-catwalk-cels.toon2d",
            folder: "glass-lung-cels/catwalk",
            cels: [
                .init(file: "cel_001_vent_rip.jpg", holdFrames: 16, isKey: true),
                .init(file: "cel_001b_grate_open_climb.jpg", holdFrames: 10, isKey: false),
                .init(file: "cel_002_climb_through.jpg", holdFrames: 16, isKey: true),
                .init(file: "cel_002b_emerge_catwalk.jpg", holdFrames: 10, isKey: false),
                .init(file: "cel_003_catwalk_crawl.jpg", holdFrames: 16, isKey: true),
                .init(file: "cel_003b_approach_glass.jpg", holdFrames: 12, isKey: false),
                .init(file: "cel_004_discovery_0558.jpg", holdFrames: 24, isKey: true),
                .init(file: "cel_004b_reaction_close.jpg", holdFrames: 24, isKey: false),
            ],
            // Slow push-in across the discovery hold.
            pushIn: (startFrame: 80, endZoom: 1.12)
        ),
        GlassLungCelScene(
            id: "approaching-shadow",
            title: "Glass Lung EP01 - Sheet 10 The Approaching Shadow (cels)",
            sampleFile: "glass-lung-sheet10-cels.toon2d",
            folder: "glass-lung-cels/sheet10-approaching-shadow",
            cels: [
                .init(file: "cel_001_freeze_listen.jpg", holdFrames: 16, isKey: true),
                .init(file: "cel_001b_turn_to_pipes.jpg", holdFrames: 8, isKey: false),
                .init(file: "cel_002_scramble_pipes.jpg", holdFrames: 12, isKey: true),
                .init(file: "cel_002b_shrink_shadow.jpg", holdFrames: 8, isKey: false),
                .init(file: "cel_003_curled_beam.jpg", holdFrames: 24, isKey: true),
                .init(file: "cel_003b_guard_silhouette.jpg", holdFrames: 12, isKey: false),
                .init(file: "cel_004_guard_passes.jpg", holdFrames: 16, isKey: true),
                .init(file: "cel_004b_exhale.jpg", holdFrames: 20, isKey: false),
            ]
        ),
        GlassLungCelScene(
            id: "inspection",
            title: "Glass Lung EP01 - Sheet 11 The Inspection (cels)",
            sampleFile: "glass-lung-sheet11-cels.toon2d",
            folder: "glass-lung-cels/sheet11-inspection",
            cels: [
                .init(file: "cel_001_guard_arrives.jpg", holdFrames: 16, isKey: true),
                .init(file: "cel_002_raises_flashlight.jpg", holdFrames: 8, isKey: false),
                .init(file: "cel_003_leans_in_close.jpg", holdFrames: 8, isKey: false),
                .init(file: "cel_004_inspect_glass.jpg", holdFrames: 20, isKey: true),
                .init(file: "cel_005_rises_hand_to_radio.jpg", holdFrames: 12, isKey: false),
                .init(file: "cel_006_radio_report.jpg", holdFrames: 20, isKey: true),
                .init(file: "cel_007_turns_away_exits.jpg", holdFrames: 8, isKey: false),
                .init(file: "cel_008_guard_leaves.jpg", holdFrames: 24, isKey: true),
            ],
            // Gentle push-in while the guard inspects and radios.
            pushIn: (startFrame: 32, endZoom: 1.10)
        ),
        GlassLungCelScene(
            id: "escape-attempt",
            title: "Glass Lung EP01 - Sheet 12 The Escape Attempt (cels)",
            sampleFile: "glass-lung-sheet12-cels.toon2d",
            folder: "glass-lung-cels/sheet12-escape-attempt",
            cels: [
                .init(file: "cel_001_crawl_to_door.jpg", holdFrames: 16, isKey: true),
                .init(file: "cel_002_reaching_for_latch.jpg", holdFrames: 8, isKey: false),
                .init(file: "cel_003_latch_close.jpg", holdFrames: 16, isKey: true),
                .init(file: "cel_004_latch_turning_strain.jpg", holdFrames: 12, isKey: false),
                .init(file: "cel_005_door_cracks_open.jpg", holdFrames: 12, isKey: false),
                .init(file: "cel_006_door_opens.jpg", holdFrames: 16, isKey: true),
                .init(file: "cel_007_squeezing_through_gap.jpg", holdFrames: 12, isKey: false),
                .init(file: "cel_008_slip_through.jpg", holdFrames: 24, isKey: true),
            ],
            // Slow push-in across the slip-through hold.
            pushIn: (startFrame: 92, endZoom: 1.10)
        ),
        GlassLungCelScene(
            id: "stairwell-flight",
            title: "Glass Lung EP01 - Sheet 13 Stairwell Flight (cels)",
            sampleFile: "glass-lung-sheet13-cels.toon2d",
            folder: "glass-lung-cels/sheet13-stairwell-flight",
            cels: [
                .init(file: "cel_001_stair_run.jpg", holdFrames: 16, isKey: true),
                .init(file: "cel_001b_swing_corner.jpg", holdFrames: 8, isKey: false),
                .init(file: "cel_002_pivot_corner.jpg", holdFrames: 12, isKey: true),
                .init(file: "cel_002b_push_off.jpg", holdFrames: 8, isKey: false),
                .init(file: "cel_003_uneven_breaths.jpg", holdFrames: 16, isKey: true),
                .init(file: "cel_003b_skid_halt.jpg", holdFrames: 8, isKey: false),
                .init(file: "cel_004_whirring_stop.jpg", holdFrames: 24, isKey: true),
                .init(file: "cel_004b_creep_step.jpg", holdFrames: 16, isKey: false),
            ]
        ),
        GlassLungCelScene(
            id: "lower-hatch",
            title: "Glass Lung EP01 - Sheet 14 The Lower Hatch (cels)",
            sampleFile: "glass-lung-sheet14-cels.toon2d",
            folder: "glass-lung-cels/sheet14",
            cels: [
                .init(file: "cel_001_hatch_arrival.jpg", holdFrames: 16, isKey: true),
                .init(file: "cel_002_grip_wheel.jpg", holdFrames: 8, isKey: false),
                .init(file: "cel_003_wheel_strain.jpg", holdFrames: 20, isKey: true),
                .init(file: "cel_004_wheel_gives_steam_burst.jpg", holdFrames: 8, isKey: false),
                .init(file: "cel_005_halfway_through_hatch.jpg", holdFrames: 12, isKey: false),
                .init(file: "cel_006_climb_through.jpg", holdFrames: 16, isKey: true),
                .init(file: "cel_007_hatch_swings_shut.jpg", holdFrames: 12, isKey: false),
                .init(file: "cel_008_sealed_inside.jpg", holdFrames: 24, isKey: true),
            ],
            // Slow push-in across the sealed-inside hold.
            pushIn: (startFrame: 92, endZoom: 1.10)
        ),
        GlassLungCelScene(
            id: "utility-crawl",
            title: "Glass Lung EP01 - Sheet 15 The Utility Crawl (cels)",
            sampleFile: "glass-lung-sheet15-cels.toon2d",
            folder: "glass-lung-cels/sheet15",
            cels: [
                .init(file: "cel_001_crawl_entry_steam_tunnel.jpg", holdFrames: 16, isKey: true),
                .init(file: "cel_002_low_crawl_advance.jpg", holdFrames: 8, isKey: false),
                .init(file: "cel_003_red_steam_valve_pass.jpg", holdFrames: 16, isKey: true),
                .init(file: "cel_004_squeeze_cable_trunk_start.jpg", holdFrames: 8, isKey: false),
                .init(file: "cel_005_under_cable_trunk.jpg", holdFrames: 16, isKey: true),
                .init(file: "cel_006_emerge_reach_ladder.jpg", holdFrames: 12, isKey: false),
                .init(file: "cel_007_climb_ladder.jpg", holdFrames: 16, isKey: false),
                .init(file: "cel_008_into_warm_light_shaft.jpg", holdFrames: 24, isKey: true),
            ],
            // Slow push-in across the warm light-shaft hold.
            pushIn: (startFrame: 92, endZoom: 1.10)
        ),
        GlassLungCelScene(
            id: "vertical-climb",
            title: "Glass Lung EP01 - Sheet 16 The Vertical Climb (cels)",
            sampleFile: "glass-lung-sheet16-cels.toon2d",
            folder: "glass-lung-cels/sheet16",
            cels: [
                .init(file: "cel_001_grip_first_rung.jpg", holdFrames: 16, isKey: true),
                .init(file: "cel_002_climb_up.jpg", holdFrames: 8, isKey: false),
                .init(file: "cel_003_reach_closeup.jpg", holdFrames: 16, isKey: true),
                .init(file: "cel_004_boots_metal_creak.jpg", holdFrames: 8, isKey: false),
                .init(file: "cel_005_look_to_grate.jpg", holdFrames: 16, isKey: true),
                .init(file: "cel_006_reach_rim.jpg", holdFrames: 12, isKey: false),
                .init(file: "cel_007_push_through_hatch.jpg", holdFrames: 16, isKey: false),
                .init(file: "cel_008_half_out_scanning.jpg", holdFrames: 24, isKey: true),
            ],
            // Slow push-in across the half-out scanning hold.
            pushIn: (startFrame: 92, endZoom: 1.10)
        ),
        GlassLungCelScene(
            id: "upper-mezzanine",
            title: "Glass Lung EP01 - Sheet 17 The Upper Mezzanine (cels)",
            sampleFile: "glass-lung-sheet17-cels.toon2d",
            folder: "glass-lung-cels/sheet17",
            cels: [
                .init(file: "cel_001_emerge_from_hatch.jpg", holdFrames: 16, isKey: true),
                .init(file: "cel_002_crawl_clear.jpg", holdFrames: 8, isKey: false),
                .init(file: "cel_003_close_hatch.jpg", holdFrames: 16, isKey: true),
                .init(file: "cel_004_wipe_face_recover.jpg", holdFrames: 8, isKey: false),
                .init(file: "cel_005_corridor_reveal.jpg", holdFrames: 16, isKey: true),
                .init(file: "cel_006_low_crawl_corridor.jpg", holdFrames: 12, isKey: false),
                .init(file: "cel_007_prone_louver_approach.jpg", holdFrames: 16, isKey: false),
                .init(file: "cel_008_peer_through_louvers.jpg", holdFrames: 24, isKey: true),
            ],
            // Slow push-in across the louver close-up hold.
            pushIn: (startFrame: 92, endZoom: 1.10)
        ),
        GlassLungCelScene(
            id: "louvers",
            title: "Glass Lung EP01 - Sheet 18 Peering Through the Louvers (cels)",
            sampleFile: "glass-lung-sheet18-cels.toon2d",
            folder: "glass-lung-cels/sheet18",
            cels: [
                .init(file: "cel_001_eyes_through_louvers.jpg", holdFrames: 16, isKey: true),
                .init(file: "cel_002_control_room_pov.jpg", holdFrames: 8, isKey: false),
                .init(file: "cel_003_duplicate_monitors.jpg", holdFrames: 16, isKey: true),
                .init(file: "cel_004_eyes_widen_grip_slat.jpg", holdFrames: 8, isKey: false),
                .init(file: "cel_005_subject_404b_monitor.jpg", holdFrames: 16, isKey: true),
                .init(file: "cel_006_operators_alarm.jpg", holdFrames: 12, isKey: false),
                .init(file: "cel_007_listening_breath_fog.jpg", holdFrames: 16, isKey: false),
                .init(file: "cel_008_ping_eyes_snap_wide.jpg", holdFrames: 24, isKey: true),
            ],
            // Slow push-in across the final ping reaction hold.
            pushIn: (startFrame: 92, endZoom: 1.10)
        ),
        GlassLungCelScene(
            id: "overheard-command",
            title: "Glass Lung EP01 - Sheet 19 The Overheard Command (cels)",
            sampleFile: "glass-lung-sheet19-cels.toon2d",
            folder: "glass-lung-cels/sheet19",
            cels: [
                .init(file: "cel_001_frozen_listening.jpg", holdFrames: 16, isKey: true),
                .init(file: "cel_002_check_feed_fourteen.jpg", holdFrames: 8, isKey: false),
                .init(file: "cel_003_status_unverified.jpg", holdFrames: 16, isKey: true),
                .init(file: "cel_004_mara_enters.jpg", holdFrames: 8, isKey: false),
                .init(file: "cel_005_mara_orders_security.jpg", holdFrames: 16, isKey: true),
                .init(file: "cel_006_sweat_drop.jpg", holdFrames: 12, isKey: false),
                .init(file: "cel_007_grid_26e.jpg", holdFrames: 16, isKey: false),
                .init(file: "cel_008_desperate_resolve.jpg", holdFrames: 24, isKey: true),
            ],
            // Slow push-in across the final desperate-resolve hold.
            pushIn: (startFrame: 92, endZoom: 1.10)
        ),
    ]

    public static func scene(id: String) -> GlassLungCelScene? {
        all.first { $0.id == id }
    }
}
