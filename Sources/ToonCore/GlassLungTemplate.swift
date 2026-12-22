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
    /// sample ships in samples/): the finished-clip cel versions plus
    /// the cel-art scenes.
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
    /// versions · 11 cel scenes · 0 timing-reference scenes · 8 not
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
        /// Course module this lesson belongs to.
        public var module: String
        /// Hands-on checklist: do these, then tick the lesson off.
        public var tryIt: [String]
        /// Practice scene file in samples/ (tutorial-*.toon2d), if any.
        public var exampleFile: String?
        /// Extra practice scenes this lesson opens.
        public var additionalExampleFiles: [String]

        public init(
            id: Int, title: String, goal: String, detail: String,
            actions: [String], feature: String, exampleSceneID: String? = nil,
            module: String = "Make the episode",
            tryIt: [String] = [], exampleFile: String? = nil,
            additionalExampleFiles: [String] = []
        ) {
            self.id = id
            self.title = title
            self.goal = goal
            self.detail = detail
            self.actions = actions
            self.feature = feature
            self.exampleSceneID = exampleSceneID
            self.module = module
            self.tryIt = tryIt
            self.exampleFile = exampleFile
            self.additionalExampleFiles = additionalExampleFiles
        }

        public var allExampleFiles: [String] {
            (exampleFile.map { [$0] } ?? []) + additionalExampleFiles
        }

        /// Studio features this lesson teaches (feature registry).
        public var features: [StudioFeatureRegistry.Feature] {
            StudioFeatureRegistry.features(forLesson: id)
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
            exampleSceneID: "cold-open",
            tryIt: ["Read the scene list end to end", "Import a sheet and scrub its panels"]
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
            exampleSceneID: "mirror-anomaly",
            tryIt: ["Scrub the mirror scene frame by frame", "Name Kai and Mara locks from memory"]
        ),
        Lesson(
            id: 3, title: "Key cels",
            goal: "Draw the important poses first — usually four per scene.",
            detail: "Keys are the poses that tell the story: entrance, "
                + "action, reaction, exit. Draw or generate just these "
                + "first and the scene already works as a slideshow. "
                + "Sheets 11 and 12 started at exactly this stage — open "
                + "Sheet 11 and press Play to see its finished keys + "
                + "inbetweens, and spot which drawings are the keys.",
            actions: [
                "Start from Template for a ready-made 1920×1080 / 24 fps scene.",
                "Draw with Brush (B) for ink, Grease (G) for textured pencil, Paint (P) to build up color.",
                "Adjust Size, Density, Hardness and Stabilizer in the Drawing Tools card; [ and ] change brush size.",
            ],
            feature: "Drawing Tools card (Brush B, Grease G, Paint P)",
            exampleSceneID: "inspection",
            tryIt: ["Play Sheet 11 and spot the 4 keys", "Draw one key pose of your own"]
        ),
        Lesson(
            id: 4, title: "Inbetweens",
            goal: "Fill the motion between keys so it moves smoothly.",
            detail: "Glass Lung is drawn on twos: 12 drawings per second "
                + "on a 24 fps timeline. Inbetweens are the drawings "
                + "between keys that make motion flow. You do not need a "
                + "drawing for every frame — the catwalk and Sheets 10-19 "
                + "each use just 8 drawings with holds.",
            actions: [
                "Turn on Onion Skin to ghost the neighbouring cels while you draw.",
                "Add a cel between two keys (New Cel) and draw the halfway pose.",
                "Scrub the exposure sheet to check the motion reads.",
            ],
            feature: "Onion Skin + New Cel inbetweening",
            exampleSceneID: "stairwell-flight",
            tryIt: ["Turn on Onion Skin and scrub", "Add one inbetween cel"]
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
            exampleSceneID: "cold-open",
            tryIt: ["Import an image sequence on twos"]
        ),
        Lesson(
            id: 6, title: "Timing on the exposure sheet",
            goal: "Decide how long each drawing stays on screen.",
            detail: "Timing is acting. Keys hold longer (16–24 frames) so "
                + "the audience can read them; inbetweens hold shorter "
                + "(8–12). The exposure sheet at the bottom shows every "
                + "cel as a bar — drag bars, or use Hold −/+, then press "
                + "the amber Play button and watch. If a beat feels rushed, "
                + "hold the key longer. Right-click a cel to mark it Key (X), "
                + "Breakdown (B) or Inbetween ((); switch on Timing Chart to "
                + "read the spacing numbers between keys (even, slow in, slow out).",
            actions: [
                "Drag cel bars on the exposure sheet to change holds.",
                "Use Hold −/+ for exact frame counts.",
                "Right-click cels and mark Key (X), Breakdown (B) and Inbetween ((); turn on Timing Chart to check spacing.",
                "Press Play, then step frame by frame with the ‹ › buttons.",
            ],
            feature: "Exposure sheet (bottom) + Hold −/+ + amber Play transport + pose marks (X/B/() + Timing Chart spacing overlay",
            exampleSceneID: "approaching-shadow",
            tryIt: ["Drag one cel hold longer and Play", "Step frame by frame through a beat"]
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
            exampleSceneID: "catwalk-discovery",
            tryIt: ["Paint one fix on Paint / fixes", "Play the push-in"]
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
            exampleSceneID: "catwalk-discovery",
            tryIt: ["Play the camera push-in", "Change one parallax value"]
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
            exampleSceneID: "tearing-wall",
            tryIt: ["Toggle the look off and on"]
        ),
        Lesson(
            id: 10, title: "Sound and lip sync",
            goal: "Add dialogue, music and effects; sync mouths to voices.",
            detail: "Record or generate your audio and place it on the "
                + "Audio panel tracks (Dialogue, Music, SFX, Ambience) "
                + "under the exposure sheet; Play mixes it live and "
                + "Export mixes it into the movie. For dialogue, Lip "
                + "Sync reads a voice clip — loudness plus where the "
                + "energy sits — and keys switch-layer mouth shapes "
                + "(closed/half/open/wide/round) on twos, so characters "
                + "talk in sync without hand-timing every syllable. "
                + "Lesson 21 goes deep on mixing.",
            actions: [
                "Import ▾ → Audio… adds a clip to the Music track at the playhead (or use + Clip in the Audio panel for any track).",
                "Press Play: the mix plays in sync with the drawings; drag the exposure sheet to scrub-hear a frame.",
                "Select a mouth switch layer, click Lip Sync…, preview the keys, then Apply (Cmd+Z undoes).",
                "Export ▾ → Movie… mixes every track into the MP4.",
            ],
            feature: "Audio panel tracks + Import ▾ → Audio… + Lip Sync… viseme mouth keys on twos",
            exampleSceneID: "plant-7",
            tryIt: ["Add any audio clip and Play it in sync", "Preview a lip-sync pass"]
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
            exampleSceneID: "archive",
            tryIt: ["Export one scene MP4 and watch it fully"]
        ),
        Lesson(
            id: 12, title: "Assemble the episode",
            goal: "Join every finished scene into one episode movie.",
            detail: "When scenes are done, Assemble Episode renders every "
                + "openable template scene in story order into a single "
                + "MP4 — the whole cut so far. Scenes still in progress are "
                + "included as they are, so you can watch the episode grow. "
                + "Each scene's audio tracks mix into the episode at "
                + "their cut, with an optional crossfade, master "
                + "volume and loudness normalize.",
            actions: [
                "In this template window, click Assemble Episode…, set crossfade/master/normalize, and choose where to save.",
                "Watch the assembled cut and note which scenes need work.",
                "Tick off lessons as you repeat the pipeline scene by scene.",
            ],
            feature: "Assemble Episode… (template window) renders scenes in story order to one MP4",
            exampleSceneID: "glass-slide",
            tryIt: ["Assemble the episode and watch the cut"]
        ),
        Lesson(
            id: 13, title: "Every drawing tool, hands-on",
            goal: "Master the full toolset on one practice cel.",
            detail: "Lesson 3 introduced Brush, Grease and Paint. This "
                + "practice cel exercises the rest: Airbrush (A) soft "
                + "spray, Eraser (E) cel-only erase, Option+Eraser "
                + "deleting whole strokes, Fill (F) flood-filling inside "
                + "ink (small gaps seal automatically, full resolution), "
                + "Picker (I), two-tone shade fills, Sculpt (S / Shift+S "
                + "smooth / Option+S pinch — including mesh-warping "
                + "imported raster cels), and Smudge (M) with auto-merge "
                + "/ Merge Paint. Size, Density, Hardness and Stabilizer "
                + "are per-tool; a tablet pen drives size+density with "
                + "real pressure.",
            actions: [
                "Open the drawing-tools practice scene.",
                "Fill (F) inside the jacket outline and the circle; recolor one, paint the background on empty stage.",
                "Smudge (M) the amber blob's edge; Sculpt (S) the wobbly amber line straight, Shift+S smooth, Option+S pinch.",
                "Airbrush (A) a glow, Eraser (E) part of it, Option+Eraser a whole stroke, Picker (I) a palette color. Cmd+Z / Cmd+Shift+Z through it all.",
            ],
            feature: "Airbrush A, Eraser E / Option+E, Fill F flood + recolor, Picker I, Sculpt S, Smudge M + Merge Paint, two-tone fills, pressure",
            module: "Pro tools",
            tryIt: ["Flood-fill both closed shapes", "Smudge + sculpt the practice cel", "Erase cel-only, then delete a stroke with Option+Eraser"],
            exampleFile: "tutorial-drawing-tools.toon2d"
        ),
        Lesson(
            id: 14, title: "Rigging: cutouts, switches, mirror lag",
            goal: "Animate without redrawing: parented parts, swapped drawings, lagged reflections.",
            detail: "Cutout layers parent into a hierarchy (arm and head "
                + "follow the torso) and move with eased transform keys "
                + "— watch the amber motion path. Switch layers swap "
                + "alternate drawings per frame (mouths, blinks); Lip "
                + "Sync keys them from a voice clip's loudness on twos. "
                + "Mirror Lag shows the same drawing delayed — Kai's "
                + "reflection rule. Layer opacity and Show/Hide help "
                + "stage all of it.",
            actions: [
                "Open the cutout-rig practice: Play, select Torso/Head/Arm, read their Layer Transform keys and easing.",
                "Open the switch/lip-sync practice: scrub the mouth keys, Key Switch a different mouth, then Lip Sync… with any voice clip.",
                "Open the mirror-lag practice: scrub and watch the reflection trail 3 frames, same expression; change the Lag field.",
            ],
            feature: "Cutout parenting, transform keys + easing + motion path, Switch layers + Key Switch, Lip Sync…, Mirror Lag, layer opacity/show-hide",
            module: "Pro tools",
            tryIt: ["Play all three practice scenes", "Re-key one transform with a different easing", "Change the mirror Lag and scrub"],
            exampleFile: "tutorial-cutout-rig.toon2d",
            additionalExampleFiles: ["tutorial-switch-lipsync.toon2d", "tutorial-mirror-lag.toon2d"]
        ),
        Lesson(
            id: 15, title: "FX layers: rain, steam, flicker, glow, shadow",
            goal: "Procedural atmosphere over real cel art, keyframed.",
            detail: "FX layers render deterministically every frame, "
                + "identical in canvas and export — no drawings needed. "
                + "The practice scene stacks all five over Tearing Wall "
                + "art: Steam behind, Glow as true halation bloom of the "
                + "bright areas, Flicker, Rain keyed in with Key Amount, "
                + "and a Shadow Wipe driven by position keys (or a Wipe "
                + "Cycle). Amount, Speed and color live in the Effects card.",
            actions: [
                "Open the FX practice scene and Play: rain fades in, shadow sweeps across.",
                "Select each FX layer; change Amount/Speed and watch it update live.",
                "Key Amount at two frames on Rain; move a Shadow Wipe position key.",
            ],
            feature: "FX layers Rain/Steam/Flicker/Glow/Shadow Wipe, Effects card, Key Amount, Key Wipe Position",
            module: "Pro tools",
            tryIt: ["Play the FX stack over the art", "Tune each preset's Amount/Speed", "Re-key the rain fade"],
            exampleFile: "tutorial-fx-layers.toon2d"
        ),
        Lesson(
            id: 16, title: "Camera, parallax and look, deeper",
            goal: "Multiplane depth and the film finish, tuned.",
            detail: "Per-layer parallax (far 0.3, mid 0.6, character "
                + "1.0) plus camera keyframes (center, zoom, rotation, "
                + "interpolation) fake 3D depth from flat cels. The "
                + "Glass Lung Look finishes it: grain, gate weave, "
                + "halation, vignette, teal/amber grade — toggle it and "
                + "compare; it bakes into export.",
            actions: [
                "Open the camera/parallax practice and Play the pan + push-in.",
                "Check each layer's parallax value and scrub the camera keys.",
                "Toggle Glass Lung Look off/on and compare the same frame.",
            ],
            feature: "Camera keyframes, per-layer parallax, Glass Lung Look toggle",
            module: "Pro tools",
            tryIt: ["Play the multiplane move", "Compare look on vs off"],
            exampleFile: "tutorial-camera-parallax.toon2d"
        ),
        Lesson(
            id: 17, title: "Export, performance and portability",
            goal: "Ship movies fast, safely, on all your cores.",
            detail: "Export ▾ Movie… writes MP4 + PNG frames with "
                + "soundtrack muxed; Celpack… writes the portable "
                + "manifest; Assemble Episode renders the cut. Long "
                + "exports stream in bounded batches across every core "
                + "and replace the old movie atomically only on success. "
                + "The Performance card sets threads and cache (decoded "
                + "cels + pre-rendered neighbor frames make scrubbing "
                + "and Play instant). Saving rebases imported assets "
                + "into a <scene>-assets/ folder so scenes stay portable.",
            actions: [
                "Export the FX practice scene to MP4 and watch Activity Monitor use all cores; check memory stays bounded.",
                "Open the Performance card: confirm cores/RAM, try Threads and Cache settings.",
                "Save a scene with imported art outside the studio folder and find its <scene>-assets/ folder; export a Celpack and read it.",
            ],
            feature: "Export Movie/Celpack, Assemble Episode, streaming + atomic export, Performance card, frame cache, asset rebase",
            module: "Ship it",
            tryIt: ["Export one scene MP4 + PNGs", "Check Performance card values", "Verify a portable save"],
            exampleFile: "tutorial-fx-layers.toon2d"
        ),
        Lesson(
            id: 18, title: "Workspace, updates and help",
            goal: "Know where everything lives and keep the app current.",
            detail: "The studio folder holds Projects/, Scenes/, "
                + "Assets/ and Renders/ (File > Reveal Studio Folder); "
                + "the DMG installs app + folders together. Check for "
                + "Updates pulls, rebuilds and reopens; Install Update "
                + "from Folder works without git; the app also checks "
                + "on launch. Help (top of both windows, Cmd+Shift+?) "
                + "opens the guide; toolbars are icon-only with instant "
                + "hover labels; panels resize by their dividers; About "
                + "shows version/build and the performance summary. "
                + "Open/Save/Save As keep .toon2d scenes in Scenes/.",
            actions: [
                "File > Reveal Studio Folder; note where your scenes, assets and renders live.",
                "Hover five toolbar icons and read their labels; drag a panel divider.",
                "Open Help and About; run Check for Updates once.",
            ],
            feature: "Studio folders, DMG, updates, Help guide, hover labels/shortcuts, resizable panels, About, Open/Save",
            module: "Ship it",
            tryIt: ["Reveal the studio folder", "Open Help + About", "Check for updates"]
        ),
        Lesson(
            id: 19, title: "The 3D side: film, clay, toon and stop-motion",
            goal: "Use Toon Studio's 3D production for film, clay and toon shots.",
            detail: "New Project also starts 3D Production: load "
                + "Blender .glb scenes (meshes, materials, camera, "
                + "skinning), orbit/zoom with Reset Free View and "
                + "framing, and choose Film style (animated-feature look: "
                + "large soft lights, light under the skin, rounded "
                + "models, glow and lens blur; new scenes start in it), "
                + "Clay style (fingerprint bump, "
                + "subsurface, soft shadows, depth of field by "
                + "f-stop/focus) or Toon style (cel bands, rim light, "
                + "ink outlines). The timeline plays on twos by default "
                + "(stop-motion stepping; ones for hero close-ups, step "
                + "offset to shift the pattern) with a procedural "
                + "stop-motion idle animator. The Sakerton clay sample "
                + "ships for CLI/tests (not in the DMG); a normal launch "
                + "opens the 2D studio.",
            actions: [
                "New Project → 3D Production; orbit, zoom, Reset Free View.",
                "Switch Film/Clay/Toon style; adjust f-stop/focus and watch depth of field.",
                "Play the timeline on twos, then on ones; try a step offset.",
            ],
            feature: "3D Production, GLB/Blender import, Film + Clay + Toon styles, orbit camera, DOF, stop-motion stepping/animator",
            module: "3D production",
            tryIt: ["Orbit and reset the 3D view", "Compare Film, Clay and Toon", "Play on twos vs ones"]
        ),
        Lesson(
            id: 20, title: "3D animation, projects and rendering",
            goal: "Keyframe, rig, light, assemble and render 3D episodes.",
            detail: "Keyframe object/camera/FOV/light values "
                + "(Constant/Linear/Ease, Interp), Capture Pose for "
                + "rigged characters, edit bones (add/remove/rename/"
                + "reparent, auto-weight starter rigs), and use the "
                + "Scene/Lighting/Clay Look/Library tabs with "
                + "Select/Move/Rotate modes and the prop library. "
                + "Lighting editor: sky/ground/ambient/shadow plus "
                + "point/directional lights. Episode projects "
                + "(.toonproj) hold shots you add/import/rename/"
                + "duplicate/delete/navigate; Movie Assembly trims a "
                + "cut list, places audio tracks with volume, Previews, "
                + "and exports .mov. Render Frame / Shot Range / All "
                + "Shots write PNG sequences with progress/cancel. The "
                + "CLI renders headless (--glb/--out/--style/--step/"
                + "--fstop…).",
            actions: [
                "In 3D: set two object keys, change Interp, Capture Pose on a rigged character.",
                "Open the Lighting tab; move a light and key its intensity.",
                "Add the scene as a shot in a project, open Movie Assembly, Preview, then Render Current Shot Range.",
            ],
            feature: "3D keyframes, Capture Pose/rig bones, lighting editor, scene tabs + prop library, episode projects, Movie Assembly, render queue, CLI",
            module: "3D production",
            tryIt: ["Key and ease one 3D move", "Preview a movie assembly", "Render a shot range to PNGs"]
        ),
        Lesson(
            id: 21, title: "Audio mixing, recording and cues",
            goal: "Mix dialogue, music, SFX and ambience like a real soundtrack.",
            detail: "The Audio panel under the exposure sheet is a "
                + "small DAW: Dialogue, Music, SFX and Ambience tracks "
                + "(add/rename/delete/reorder custom tracks too), clips "
                + "with waveforms you drag to move, edge-drag to trim, "
                + "and split at the playhead. Every clip and track has "
                + "volume, pan, mute and solo; clips add fades and "
                + "looping (rain beds, hums). Record voiceover straight "
                + "onto Dialogue at the playhead with an optional "
                + "count-in and live level meter. Markers/cues name "
                + "line starts and hits; Prev/Next cue jumps between "
                + "them. The master section sets overall volume and "
                + "loudness normalize, Director Check warns about "
                + "muted-all mixes and clipping, Export ▾ → WAV "
                + "Mixdown… writes the mix as a WAV, and Assemble "
                + "Episode mixes every scene's tracks across the cuts "
                + "with a crossfade. Old single-soundtrack scenes "
                + "migrate onto the Music track automatically.",
            actions: [
                "Open the audio practice scene: five viseme mouths, preset track mix, cue markers.",
                "Add Clip (or Import ▾ → Audio…) onto Music; drag it, edge-trim it, Split at Playhead (K, Audio panel focused).",
                "Record (red dot) a line onto Dialogue at a marker; watch the level meter, stop, Play it back in sync.",
                "Balance the mix: dialogue center, music under (-), pan SFX, solo Dialogue to check, then un-solo.",
                "Add a marker (M) at a hit; jump Prev/Next cue (Shift+←/→). Set Master + Normalize, Export ▾ → WAV Mixdown… and listen.",
                "Run Lip Sync… on the mouth switch from your recorded line: adjust Sensitivity, read the preview counts, Apply.",
            ],
            feature: "Audio panel: tracks/clips/waveforms, drag/trim/split, volume/pan/fades/loop/mute/solo, voiceover recording + count-in, markers/cues, master/normalize, WAV mixdown, assemble crossfade",
            module: "Sound",
            tryIt: [
                "Record one line and lip-sync the mouths to it",
                "Loop an ambience clip under the whole scene",
                "Export a WAV mixdown and an MP4; compare loudness",
            ],
            exampleFile: "tutorial-audio-mix.toon2d"
        ),
        Lesson(
            id: 22, title: "Audio effects, automation and mastering",
            goal: "Polish dialogue, place it in concrete space, and master to delivery loudness.",
            detail: "Every clip, track and the master bus has an "
                + "insert effects rack (Audio Effects card): parametric "
                + "EQ, compressor, de-esser, noise gate, noise "
                + "reduction with a captured noise print, reverb, "
                + "frame-synced delay, pitch shift, distortion, "
                + "telephone/intercom and limiter — reorder, bypass "
                + "and preset chains (Dialogue Clean, Radio Guard for "
                + "Mara/guard comms, Concrete Hall, Dream Memory, "
                + "Archive Tape, System Voice). Volume/pan automation "
                + "keys draw over the strip; music auto-ducks under "
                + "dialogue. Clip Speed time-stretches without pitch "
                + "change and Clip Pitch shifts without duration "
                + "change. The spectral view shows hiss and hum; "
                + "Capture Noise Print at a quiet moment and denoise. "
                + "Punch In/Out + Loop Record records take after take "
                + "onto one clip; comp the best parts from the playhead. "
                + "Mastering measures LUFS + true peak and targets "
                + "YouTube -14, Podcast -16 or Film -23 on export and "
                + "Assemble Episode, with the loudness report in the "
                + "export alert. Preview and export run identical DSP. "
                + "AU plugins are not hosted yet — the built-in rack "
                + "is the supported path.",
            actions: [
                "Open the audio practice scene: Dialogue Clean on Dialogue, Music Bed + ducking + volume automation on Music, Concrete Hall on Ambience, master glue/limiter, YouTube mastering.",
                "Record or import a line; Capture Noise Print at a quiet moment, then tune Noise Reduction Strength.",
                "Apply Radio Guard to a guard line and Concrete Hall to ambience; bypass each effect to A/B.",
                "Add Volume/Pan keys at two playhead positions on Music; enable Auto-duck and Play under dialogue.",
                "Set Punch In/Out around a line, enable Loop Record, record three takes, then Comp From Playhead with the best take.",
                "Toggle Spectral view on a noisy clip; try Clip Speed 0.8x and Clip Pitch -4 st on a copy.",
                "Export WAV Mixdown and read the LUFS/true-peak report; Assemble Episode with YouTube mastering.",
            ],
            feature: "Audio Effects rack (clip/track/master), presets, automation + ducking, denoise/noise print, spectral view, pitch/time, takes/comp/punch loop record, LUFS mastering",
            module: "Sound",
            tryIt: [
                "Denoise one recorded line with a captured print",
                "Duck music under dialogue automatically",
                "Comp two takes into one line",
                "Export at -14 LUFS and check the report",
            ],
            exampleFile: "tutorial-audio-mix.toon2d"
        ),
        Lesson(
            id: 23, title: "Review: contact sheets, continuity, passes and masks",
            goal: "Catch drift before export and revise one element at a time.",
            detail: "Export \u{25B8} Contact Sheet Preview\u{2026} renders every "
                + "drawing on twos into one labelled sheet \u{2014} read the "
                + "scene at a glance. Director Check (Copilot panel) now "
                + "also compares the actual images: palette drift, "
                + "brightness flicker, silhouette jumps, framing jumps "
                + "and background changes, with frame numbers. Export "
                + "\u{25B8} Layer Passes writes a transparent PNG per layer "
                + "(character, background, FX separated) so one element "
                + "can be repainted or regenerated without touching the "
                + "rest; alpha is preserved on import and export. A "
                + "layer can be masked by another layer's alpha "
                + "(mask-from-alpha, invertible) \u{2014} the mask layer "
                + "itself is not drawn. Import \u{25B8} Production "
                + "Reference\u{2026} adds turnarounds, expression/pose/"
                + "costume/environment sheets with tags and lock notes; "
                + "matching references travel with generation requests "
                + "so Kai never drifts. The Guides checkbox overlays rule of "
                + "thirds, centre cross and action/title-safe areas on the stage. "
                + "Director Check also prints the shot checklist from The "
                + "Fundamentals of Animation: automatic marks/holds/look checks "
                + "plus manual prompts on staging, anticipation, arcs, "
                + "follow-through, stop-motion timing, sound and editing.",
            actions: [
                "Export a contact sheet of Sheet 10; check poses read in order.",
                "Turn on Guides and reframe a shot on a thirds line inside the action-safe area.",
                "Run Director Check; fix any continuity warning it names and read the shot checklist.",
                "Export layer passes at a discovery frame; open the character pass and confirm transparency.",
                "Import a Kai reference sheet tagged kai; prepare a request and see the lock in the brief.",
            ],
            feature: "Contact sheet preview, image-aware continuity Director Check, transparent layer passes, mask-from-alpha layers, production reference library",
            module: "Review & finish",
            tryIt: [
                "Spot one drift on a contact sheet before playing the scene",
                "Repaint only the FX pass and recomposite",
                "Mask a glow layer by the character silhouette",
            ]
        ),
        Lesson(
            id: 24, title: "Puppet rigging: pose Kai without redrawing",
            goal: "Rig a character once, then pose, walk and lip-sync it in minutes.",
            detail: "Cel-by-cel is for hero action; dialogue and "
                + "reaction shots are puppet work. Window \u{25B8} "
                + "Puppet Creator builds a bone rig from your cutout "
                + "layers (name parts like 'Upper Arm L', 'Hair', "
                + "'Mouth (switch)' and roles, IK chains and the face "
                + "rig wire themselves). Drag bone rotation, solve arm "
                + "and leg IK to a target (Flip Pole chooses the elbow "
                + "side), set mouth viseme, blink, brow and head turn, "
                + "then Key Pose at the playhead — poses hold on twos "
                + "with easing. Save poses to the library (Wave, Point, "
                + "Listening, Resolve ship with Kai), blend between "
                + "them, generate a walk or run cycle, and let idle "
                + "breathing plus spring hair/clothes add life. Bake "
                + "Range writes ordinary transform/switch keys; Convert "
                + "to Cels stamps editable drawings on twos so you can "
                + "redraw smears and holds by hand. Export the puppet "
                + "as a .toonpuppet library file and import Kai or Mara "
                + "into any scene. Puppet for speed, cels for soul: "
                + "pose on twos, keep the Glass Lung look, and hand-fix "
                + "the hero frames.",
            actions: [
                "Open the Kai puppet practice and press Play: the walk is keyed and baked on twos.",
                "Window \u{25B8} Puppet Creator: select Upper Arm L, drag rotation, then solve Arm L IK to a target and Flip Pole.",
                "Apply the Wave pose, blend it 50% with Listening, and Key Pose at the playhead.",
                "Set mouth to open, tick Blink, raise the brow, turn the head; scrub and watch the face rig.",
                "Generate Run over 48 frames, Bake Range on twos, then Convert to Cels and redraw one smear frame.",
                "Export Puppet to a .toonpuppet file; import it into a fresh scene.",
            ],
            feature: "Puppet Creator (bones/pivots/roles), IK + pole, face rig, pose library/blend, walk/run generator, idle + spring secondary, mesh bend, bake/convert to cels, puppet library",
            module: "Pro tools",
            tryIt: [
                "Pose Kai listening at the louvers with IK, no redraw",
                "Blend Wave into Resolve over 12 frames on twos",
                "Convert a walk to cels and add a hand-drawn smear",
            ],
            exampleFile: "tutorial-puppet-rig.toon2d"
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
            look: look,
            references: ProductionReference.glassLungDefaults
        )
    }
}
