import Foundation

/// The Glass Lung episode as a reusable 2D anime project template/guide.
///
/// Starting a "New 2D Anime Project" opens this template: the episode
/// overview, the scene library with honest production statuses, the
/// character locks, the palette/look preset, and the step-by-step
/// cel-by-cel workflow — each step naming the real studio feature that
/// does it. "Start from template" then creates a fresh 2D document
/// preconfigured the way every Glass Lung scene is set up.
///
/// Content lives in ToonCore (derived from `EpisodeManifest.glassLungEp01()`)
/// so it is unit-tested and stays in sync with the episode library; the
/// AppKit layer only renders it.
public enum GlassLungTemplate {
    public static let title = "GLASS LUNG — EP01 “The Second Shadow”"
    public static let logline =
        "2120. Kai, a municipal air-filter technician in the smog-choked "
        + "Neo-Veridia, wakes in Hab-Unit 404B and starts noticing the seams: "
        + "a mirror reflection that lags, a maintenance log signed for "
        + "tomorrow, a glass slide etched with his own floorplan. A 60-minute "
        + "cel-animated thriller about the iteration who refuses to reset."
    public static let formatSummary =
        "1920×1080 · 24 fps timeline, drawings on twos (12 fps) with longer "
        + "holds on key poses · painterly 2-tone cel shading · teal-grey / "
        + "sodium-amber palette with red accents · film grain, gate weave, "
        + "halation and grade (Glass Lung Look)."

    public static let width = 1920
    public static let height = 1080
    public static let fps: Double = 24
    public static let drawingRate: Double = 12
    /// Starter scene length: 48 frames (2 seconds) to block a first beat.
    public static let starterEndFrame = 47
    /// Layer stack every template scene starts with, back to front.
    public static let layerNames = ["Background", "Cels", "Paint / fixes"]

    /// The episode library this template is built from.
    public static var manifest: EpisodeManifest { .glassLungEp01() }
    public static var scenes: [EpisodeScene] { manifest.scenes }
    public static var characterLocks: [String] { manifest.characterLocks }
    public static var palette: [TwoDPaletteColor] { GlassLungPalette.colors }
    public static var look: TwoDFilmLook { .glassLung }

    /// Scenes that can be opened in the studio right now (a `.toon2d`
    /// sample ships in samples/): the cel-art scenes plus the Sheets 13–15
    /// timing-reference scenes.
    public static var openableScenes: [EpisodeScene] {
        scenes.filter { $0.sampleFile != nil }
    }

    /// Honest one-line status for the scene list. Cel scenes distinguish
    /// complete artwork from key-cels-only; shape scenes are labelled
    /// timing reference so nobody mistakes them for production art.
    public static func statusLabel(for scene: EpisodeScene) -> String {
        switch scene.status {
        case .done:
            if let seconds = scene.durationSeconds {
                return "Finished clip · \(Int(seconds))s"
            }
            return "Finished clip"
        case .cels:
            if scene.notes?.contains("inbetweens pending") == true {
                return "Key cels · inbetweens pending"
            }
            return "Cel artwork complete"
        case .drawn:
            return "Timing reference (shape blocking)"
        case .blocked:
            return "Blocked"
        case .notStarted:
            return "Not started"
        }
    }

    /// Progress summary, e.g. "7 finished clips (1:42) · 4 cel scenes ·
    /// 3 timing-reference scenes · 12 not started".
    public static var progressSummary: String {
        let manifest = manifest
        let finished = Int(manifest.finishedDurationSeconds)
        let runtime = String(format: "%d:%02d", finished / 60, finished % 60)
        return "\(manifest.scenes(withStatus: .done).count) finished clips (\(runtime)) · "
            + "\(manifest.scenes(withStatus: .cels).count) cel scenes · "
            + "\(manifest.scenes(withStatus: .drawn).count) timing-reference scenes · "
            + "\(manifest.scenes(withStatus: .notStarted).count) not started"
    }

    // MARK: Workflow guide

    public struct WorkflowStep: Equatable, Sendable, Identifiable {
        public var id: Int
        public var title: String
        public var detail: String
        /// The studio feature that performs this step.
        public var feature: String

        public init(id: Int, title: String, detail: String, feature: String) {
            self.id = id
            self.title = title
            self.detail = detail
            self.feature = feature
        }
    }

    /// How a Glass Lung scene is made, sheet to screen. This is the same
    /// pipeline the catwalk and Sheet 10 scenes went through.
    public static let workflowSteps: [WorkflowStep] = [
        WorkflowStep(
            id: 1, title: "Storyboard sheet",
            detail: "Break the scene into beats on a production sheet "
                + "(12 panels, reading order) before drawing anything. "
                + "Sheets 01–27 are the episode's map — check the scene "
                + "list below for what each sheet covers.",
            feature: "Import ▾ → Sheet… slices a sheet into cels on twos"
        ),
        WorkflowStep(
            id: 2, title: "Key cels",
            detail: "Generate or draw the key poses first — usually four "
                + "per scene (entrance, action, reaction, exit). Keep the "
                + "character locks: Kai dark-haired in his olive jacket, "
                + "Mara dark bob and maroon suit, mirror reflection only "
                + "lagging with Kai's exact expression.",
            feature: "Drawing Tools card (Brush B, Grease G, Paint P) + Glass Lung Palette"
        ),
        WorkflowStep(
            id: 3, title: "Inbetweens",
            detail: "Fill the motion between keys with breakdown/inbetween "
                + "drawings so the action reads at 12 drawings a second. "
                + "Catwalk and Sheet 10 are fully inbetweened; Sheets 11 "
                + "and 12 are keys-only until their inbetweens land.",
            feature: "Onion Skin ghosts neighbouring cels while you draw"
        ),
        WorkflowStep(
            id: 4, title: "Import the sequence",
            detail: "Bring the cel images into the scene as a raster "
                + "sequence on the Cels layer. Keep the image files beside "
                + "the .toon2d — paths are stored relative. A generated "
                + "video clip can also become cels frame-by-frame.",
            feature: "Import ▾ → Image… (sequence on twos) or Video… (clip → cels)"
        ),
        WorkflowStep(
            id: 5, title: "Timing on the exposure sheet",
            detail: "Set holds: keys hold longer (16–24 frames), "
                + "inbetweens shorter (8–12), everything on twos at "
                + "24 fps. Drag cel bars or use Hold −/+ until the beat "
                + "plays right, then scrub and Play to check.",
            feature: "Exposure sheet (bottom) + Hold −/+ + amber Play transport"
        ),
        WorkflowStep(
            id: 6, title: "Paint fixes",
            detail: "Clean up and embellish on the Paint / fixes layer so "
                + "the cel artwork underneath stays untouched: grease "
                + "pencil grain, airbrush steam, eraser touch-ups, palette "
                + "colors by name (teal-grey, sodium-amber, clock-red…).",
            feature: "Paint / fixes layer + brushes, Eraser (E), Fill (F), Picker (I)"
        ),
        WorkflowStep(
            id: 7, title: "Camera and parallax",
            detail: "Add a slow push-in on discovery beats and set layer "
                + "parallax (background ~0.5, foreground 1) for multiplane "
                + "depth. The catwalk discovery pushes in across the hold.",
            feature: "Camera keyframes + per-layer parallaxFactor"
        ),
        WorkflowStep(
            id: 8, title: "Glass Lung Look",
            detail: "Turn on the film finish — grain, gate weave, "
                + "halation, vignette, teal-shadows/amber-highlights "
                + "grade. Template scenes start with it already on; "
                + "toggle it to compare clean vs finished.",
            feature: "Glass Lung Look toggle (top toolbar, amber while on)"
        ),
        WorkflowStep(
            id: 9, title: "Export",
            detail: "Render the scene to a silent H.264 MP4 plus a PNG "
                + "frame sequence for editing/sound, or export a celpack "
                + "manifest describing layers, holds and assets for other "
                + "tools in the pipeline.",
            feature: "Export ▾ → Movie… (MP4 + PNGs) or Celpack…"
        ),
    ]

    // MARK: Start from template

    /// A fresh 2D document preconfigured like a Glass Lung scene:
    /// 1920×1080 at 24 fps, Background / Cels / Paint-fixes layers each
    /// with a cel on frame 0, wall-dark stage, Glass Lung Look on. The
    /// palette is the studio's built-in Glass Lung palette card.
    public static func newDocument(
        name: String = "Untitled Glass Lung Scene"
    ) -> TwoDAnimationDocument {
        TwoDAnimationDocument(
            name: name,
            width: width,
            height: height,
            fps: fps,
            startFrame: 0,
            endFrame: starterEndFrame,
            // Wall-dark, so letterbox/weave edges match the art.
            backgroundColor: GlassLungPalette.color(named: "wall-dark")!.vec4,
            layers: layerNames.map {
                TwoDLayer(name: $0, kind: .drawing, cels: [TwoDCel(frame: 0)])
            },
            look: look
        )
    }
}
