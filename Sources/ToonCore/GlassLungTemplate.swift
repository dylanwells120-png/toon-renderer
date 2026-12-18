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
                return "Finished clip · \(Int(seconds))s · cel version in studio"
            }
            return "Finished clip · cel version in studio"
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

    /// Progress summary, e.g. "7 finished clips (1:42), all with cel
    /// versions · 5 cel scenes · 2 timing-reference scenes · 12 not
    /// started".
    public static var progressSummary: String {
        let manifest = manifest
        let finished = Int(manifest.finishedDurationSeconds)
        let runtime = String(format: "%d:%02d", finished / 60, finished % 60)
        return "\(manifest.scenes(withStatus: .done).count) finished clips (\(runtime)), all with cel versions · "
            + "\(manifest.scenes(withStatus: .cels).count) cel scenes · "
            + "\(manifest.scenes(withStatus: .drawn).count) timing-reference scenes · "
            + "\(manifest.scenes(withStatus: .notStarted).count) not started"
    }

    // MARK: Guided course (beginner, start to finish)

    /// One lesson in the start-to-finish course. Written for a beginner
    /// who has never made anime: what this stage is, why it matters, the
    /// exact clicks in this studio, and a finished Glass Lung scene to
    /// open and study. Tick lessons off as you do them — progress is
    /// saved between launches.
    public struct Lesson: Equatable, Sendable, Identifiable {
        public var id: Int
        public var title: String
        /// One-line goal in plain language.
        public var goal: String
        /// What/why, beginner language.
        public var detail: String
        /// Exact studio actions, in order.
        public var actions: [String]
        /// The studio feature that performs this step.
        public var feature: String
        /// Episode scene id to open as the worked example, if any.
        public var exampleSceneID: String?

        public init(
            id: Int, title: String, goal: String, detail: String,
            actions: [String], feature: String, exampleSceneID: String? = nil
        ) {
            self.id = id
            self.title = title
            self.goal = goal
            self.detail = detail
            self.actions = actions
            self.feature = feature
            self.exampleSceneID = exampleSceneID
        }
    }

    public static let lessons: [Lesson] = [
        Lesson(
            id: 1, title: "Story and storyboard sheets",
            goal: "Plan the whole episode before drawing a single cel.",
            detail: "Anime is planned on paper first. Glass Lung EP01 is "
                + "broken into 27 production sheets; each sheet is one "
                + "scene split into 12 small panels showing the action "
                + "beat by beat. If a scene reads clearly as tiny panels, "
                + "it will read on screen. Start every scene from its sheet.",
            actions: [
                "Read the scene list in this template — that is the episode map.",
                "Pick one scene and look at its sheet panels in reading order.",
                "In a new scene, use Import ▾ → Sheet… to slice a sheet into cels on twos as a timing guide.",
            ],
            feature: "Import ▾ → Sheet… slices a sheet into cels on twos",
            exampleSceneID: "cold-open"
        ),
        Lesson(
            id: 2, title: "Character locks",
            goal: "Keep every character looking like themselves in every scene.",
            detail: "Before animating, lock the designs: hair, clothes, "
                + "colors, and special rules. Kai has short messy dark "
                + "black hair and an olive jacket (never white/silver "
                + "hair); Mara has a dark bob and maroon suit; Kai's mirror "
                + "reflection only lags in timing with his exact same "
                + "expression. Write your locks down and check every cel "
                + "against them — drift is the #1 beginner mistake.",
            actions: [
                "Read the Character locks section in this template.",
                "Open the Mirror Anomaly cel scene and scrub it: the reflection lags, same expression.",
                "Use the Glass Lung Palette card so colors match scene to scene.",
            ],
            feature: "Character locks + Glass Lung Palette card",
            exampleSceneID: "mirror-anomaly"
        ),
        Lesson(
            id: 3, title: "Key cels",
            goal: "Draw the important poses first — usually four per scene.",
            detail: "Keys are the poses that tell the story: entrance, "
                + "action, reaction, exit. Draw or generate just these "
                + "first and the scene already works as a slideshow. "
                + "Sheets 11 and 12 are at exactly this stage — open one "
                + "and press Play to see keys-only animation.",
            actions: [
                "Start from Template for a ready-made 1920×1080 / 24 fps scene.",
                "Draw with Brush (B) for ink, Grease (G) for textured pencil, Paint (P) to build up color.",
                "Or open the AI Copilot (sparkles icon, top toolbar), describe the beat, and Prepare Request — it writes a brief with the character locks and palette for Muse to generate keys from, then Import Results brings them in on twos.",
                "Adjust Size, Density, Hardness and Stabilizer in the Drawing Tools card; [ and ] change brush size.",
            ],
            feature: "Drawing Tools card (Brush B, Grease G, Paint P) + AI Copilot key-cel requests",
            exampleSceneID: "inspection"
        ),
        Lesson(
            id: 4, title: "Inbetweens",
            goal: "Fill the motion between keys so it moves smoothly.",
            detail: "Glass Lung is drawn on twos: 12 drawings per second "
                + "on a 24 fps timeline. Inbetweens are the drawings "
                + "between keys that make motion flow. You do not need a "
                + "drawing for every frame — catwalk, Sheet 10 and Sheet "
                + "13 each use just 8 drawings with holds.",
            actions: [
                "Turn on Onion Skin to ghost the neighbouring cels while you draw.",
                "Add a cel between two keys (New Cel) and draw the halfway pose.",
                "Or use the AI Copilot: Inbetweens between selected keys packages the two neighbouring keys as references for Muse; Blend Inbetween makes an instant crossfade cel on this Mac for dissolves.",
                "Scrub the exposure sheet to check the motion reads.",
            ],
            feature: "Onion Skin + AI Copilot inbetween requests / Blend Inbetween",
            exampleSceneID: "stairwell-flight"
        ),
        Lesson(
            id: 5, title: "Import your drawings",
            goal: "Get generated or scanned artwork into the scene as cels.",
            detail: "Cels made outside the studio (generated images, "
                + "scans, a reference video) come in as a raster sequence "
                + "on the Cels layer. Every finished Glass Lung clip in "
                + "this template was also converted back into cels this "
                + "way, so you can open and study exactly how a finished "
                + "scene is built. Keep image files beside the .toon2d — "
                + "paths are stored relative.",
            actions: [
                "Import ▾ → Image… brings in a sequence on twos.",
                "Import ▾ → Video… extracts a clip's frames as cels.",
                "Open the Cold Open cel scene: 60 extracted cels, 6-frame holds, matching the finished clip.",
            ],
            feature: "Import ▾ → Image… (sequence on twos) or Video… (clip → cels)",
            exampleSceneID: "cold-open"
        ),
        Lesson(
            id: 6, title: "Timing on the exposure sheet",
            goal: "Decide how long each drawing stays on screen.",
            detail: "Timing is acting. Keys hold longer (16–24 frames) so "
                + "the audience can read them; inbetweens hold shorter "
                + "(8–12). The exposure sheet at the bottom shows every "
                + "cel as a bar — drag bars, or use Hold −/+, then press "
                + "the amber Play button and watch. If a beat feels rushed, "
                + "hold the key longer.",
            actions: [
                "Drag cel bars on the exposure sheet to change holds.",
                "Use Hold −/+ for exact frame counts.",
                "Press Play, then step frame by frame with the ‹ › buttons.",
            ],
            feature: "Exposure sheet (bottom) + Hold −/+ + amber Play transport",
            exampleSceneID: "approaching-shadow"
        ),
        Lesson(
            id: 7, title: "Layers and paint fixes",
            goal: "Polish on separate layers so the artwork stays safe.",
            detail: "Every template scene has Background, Cels and Paint / "
                + "fixes layers. Clean up, add steam, grain and glow on "
                + "Paint / fixes — the cel artwork underneath is never "
                + "touched, so you can always undo a fix. Switch layers "
                + "hold alternate drawings (mouth shapes, blinks) you can "
                + "swap per frame.",
            actions: [
                "Select the Paint / fixes layer before painting over cels.",
                "Eraser (E) removes paint; Option+Eraser deletes whole strokes. Fill (F) flood-fills inside ink outlines; Picker (I) matches colors.",
                "Sculpt (S) pushes drawn lines into shape (Shift+S smooths, Option+S pinches); Smudge (M) smears wet paint.",
                "Add a Switch Layer for mouths/blinks you swap on the exposure sheet.",
                "Add an FX Layer (rain, steam, flicker, glow, shadow wipe) and tune Amount/Speed in the Effects card; Key Amount fades it over time.",
            ],
            feature: "Paint / fixes layer + brushes, Eraser (E), Fill bucket (F) flood-fills inside ink, Sculpt (S), Smudge (M), Picker (I), Switch layers, FX layers (rain/steam/flicker/glow/shadow wipe)",
            exampleSceneID: "catwalk-discovery"
        ),
        Lesson(
            id: 8, title: "Camera and parallax",
            goal: "Move the camera for drama and depth.",
            detail: "A slow push-in makes a discovery feel huge; parallax "
                + "(background layers moving slower than foreground) fakes "
                + "3D depth from flat drawings. The catwalk discovery "
                + "pushes in across the hold while Kai stares at himself "
                + "asleep below.",
            actions: [
                "Open the Catwalk Discovery cel scene and Play the push-in.",
                "Set camera keyframes for push-ins and pans.",
                "Set per-layer parallax (background ~0.5, foreground 1).",
                "Key a layer's transform with easing (Layer Transform card): Set Transform Key at two poses and watch the motion path on canvas.",
            ],
            feature: "Camera keyframes + per-layer parallaxFactor + layer transform keys with easing (Hold/Linear/Ease In/Out/In-Out) and motion-path preview",
            exampleSceneID: "catwalk-discovery"
        ),
        Lesson(
            id: 9, title: "The Glass Lung Look",
            goal: "Finish the image: grain, weave, glow and grade.",
            detail: "Raw cels look flat and digital. The Glass Lung Look "
                + "adds film grain, gate weave, halation (glow around "
                + "bright areas), a vignette, and a teal-shadows / "
                + "amber-highlights grade — the show's signature. Template "
                + "scenes start with it on; toggle it to compare.",
            actions: [
                "Toggle Glass Lung Look in the top toolbar (amber while on).",
                "Compare clean vs finished on any cel scene.",
                "Keep the look on for export — it is baked into the movie.",
            ],
            feature: "Glass Lung Look toggle (top toolbar, amber while on)",
            exampleSceneID: "tearing-wall"
        ),
        Lesson(
            id: 10, title: "Sound and lip sync",
            goal: "Add dialogue, music and effects; sync mouths to voices.",
            detail: "Record or generate your audio, attach it to the scene, "
                + "and it is mixed into the exported movie. For dialogue, "
                + "the lip-sync tools read an audio file and key switch-layer "
                + "mouth shapes to the sound, so characters talk in sync "
                + "without hand-timing every syllable.",
            actions: [
                "Import ▾ → Audio… attaches a soundtrack to the scene (stored beside the .toon2d).",
                "Use the lip-sync tools with a voice file to key mouth shapes on a switch layer.",
                "Export ▾ → Movie… mixes the soundtrack into the MP4.",
            ],
            feature: "Import ▾ → Audio… + lip sync (switch-layer mouth keys)",
            exampleSceneID: "plant-7"
        ),
        Lesson(
            id: 11, title: "Export a scene",
            goal: "Render one scene to a movie file you can share.",
            detail: "Export renders every frame with timing, camera and "
                + "look applied: an H.264 MP4 to watch/share, a PNG frame "
                + "sequence for editing, and a celpack manifest describing "
                + "layers, holds and assets for other tools.",
            actions: [
                "Export ▾ → Movie… writes the MP4 (with soundtrack if attached) plus PNG frames.",
                "Export ▾ → Celpack… writes the portable scene manifest.",
                "Watch the MP4 start to finish — timing mistakes hide until you do.",
            ],
            feature: "Export ▾ → Movie… (MP4 + PNGs) or Celpack…",
            exampleSceneID: "archive"
        ),
        Lesson(
            id: 12, title: "Assemble the episode",
            goal: "Join every finished scene into one episode movie.",
            detail: "When scenes are done, Assemble Episode renders every "
                + "openable template scene in story order into a single "
                + "MP4 — the whole cut so far. Scenes still in progress are "
                + "included as they are, so you can watch the episode grow. "
                + "Attach a final mix in an editor, or per-scene audio "
                + "before assembling.",
            actions: [
                "In this template window, click Assemble Episode… and choose where to save.",
                "Watch the assembled cut and note which scenes need work.",
                "Tick off lessons as you repeat the pipeline scene by scene.",
            ],
            feature: "Assemble Episode… (template window) renders scenes in story order to one MP4",
            exampleSceneID: "glass-slide"
        ),
    ]

    /// Saved course progress: which lessons are ticked off. Persisted by
    /// the app (UserDefaults); the model lives here so it is tested.
    public struct CourseProgress: Codable, Equatable, Sendable {
        public var completedLessonIDs: Set<Int>
        public init(completedLessonIDs: Set<Int> = []) {
            self.completedLessonIDs = completedLessonIDs
        }
        public func isComplete(_ lesson: Lesson) -> Bool {
            completedLessonIDs.contains(lesson.id)
        }
        public mutating func setComplete(_ complete: Bool, lesson: Lesson) {
            if complete { completedLessonIDs.insert(lesson.id) }
            else { completedLessonIDs.remove(lesson.id) }
        }
        public var completedCount: Int {
            lessons.filter { completedLessonIDs.contains($0.id) }.count
        }
        public var fractionComplete: Double {
            lessons.isEmpty ? 0
                : Double(completedCount) / Double(lessons.count)
        }
        public var summary: String {
            "\(completedCount) of \(lessons.count) lessons complete"
        }
    }

    /// Scenes Assemble Episode renders, in story order: every scene with
    /// a shipped .toon2d (finished-clip cel versions, cel scenes, and
    /// timing references), so the cut grows as production advances.
    public static var assemblyScenes: [EpisodeScene] { openableScenes }

    /// Total assembled runtime from cel-scene timing where known
    /// (finished clips use their clip duration; timing references are
    /// 48 frames). Seconds at 24 fps.
    public static var assemblyDurationSeconds: Double {
        assemblyScenes.reduce(0) { total, scene in
            if let celScene = GlassLungCelScenes.scene(id: scene.id) {
                return total + Double(celScene.totalFrames) / fps
            }
            return total + (scene.durationSeconds ?? 2)
        }
    }

    // MARK: Workflow steps (compatibility view of the lessons)

    public struct WorkflowStep: Equatable, Sendable, Identifiable {
        public var id: Int
        public var title: String
        public var detail: String
        public var feature: String
        public init(id: Int, title: String, detail: String, feature: String) {
            self.id = id
            self.title = title
            self.detail = detail
            self.feature = feature
        }
    }

    public static var workflowSteps: [WorkflowStep] {
        lessons.map {
            WorkflowStep(id: $0.id, title: $0.title,
                         detail: $0.detail, feature: $0.feature)
        }
    }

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
