import Foundation

/// Registry of every user-facing Toon Studio feature, mapped to the
/// Glass Lung tutorial lesson(s) that teach it.
///
/// This is the guarantee behind "the tutorial uses every feature":
/// adding a feature to the app means adding an entry here, and the
/// coverage test fails until at least one real lesson teaches it.
/// Keep titles in sync with the UI/README/guide wording.
public enum StudioFeatureRegistry {
    public struct Feature: Equatable, Sendable, Identifiable {
        public var id: String
        public var title: String
        public var category: String
        /// Lesson ids (GlassLungTemplate.lessons) teaching this feature.
        public var lessonIDs: [Int]
        /// Non-nil = deliberately NOT taught in the tutorial (Dylan:
        /// copilot/MCP excluded 2026-12-18). Excluded features are
        /// listed for completeness but don't count against coverage.
        public var excludedReason: String?
        public init(id: String, title: String, category: String, lessonIDs: [Int],
                    excludedReason: String? = nil) {
            self.id = id; self.title = title
            self.category = category; self.lessonIDs = lessonIDs
            self.excludedReason = excludedReason
        }
        public var isExcluded: Bool { excludedReason != nil }
    }

    private static func f(_ id: String, _ title: String, _ category: String,
                          _ lessons: [Int]) -> Feature {
        Feature(id: id, title: title, category: category, lessonIDs: lessons)
    }
    private static func excluded(_ id: String, _ title: String,
                                 _ category: String) -> Feature {
        Feature(id: id, title: title, category: category, lessonIDs: [],
                excludedReason: "Excluded from the tutorial by Dylan "
                    + "(2026-12-18): the template doesn't need to use "
                    + "the copilot or MCP.")
    }

    public static let all: [Feature] = [
        // Getting started / workspace
        f("new-project-picker", "New Project picker (2D / 3D / 2D Anime)", "Getting started", [1, 19]),
        f("glass-lung-template", "Glass Lung template window + Start from Template", "Getting started", [1, 2]),
        f("studio-folders", "Studio folder (Projects/Scenes/Assets/Renders) + Reveal", "Getting started", [18]),
        f("dmg-install", "DMG installer / install_app.sh", "Getting started", [18]),
        f("updates", "Check for Updates + Install Update from Folder + auto-check", "Getting started", [18]),
        f("help-guide", "Help guide (Help button, Cmd+Shift+?)", "Getting started", [18]),
        f("hover-shortcuts", "Icon toolbars, instant hover labels, keyboard shortcuts", "Getting started", [3, 18]),
        f("about-version", "About panel + version/build display", "Getting started", [18]),
        f("resizable-panels", "Resizable sidebar/canvas/timeline panels", "Getting started", [6, 18]),
        // 2D stage
        f("open-save-2d", "Open / Save / Save As .toon2d", "2D stage", [5, 18]),
        f("undo-redo", "Undo / redo (Cmd+Z / Cmd+Shift+Z)", "2D stage", [3, 13]),
        f("transport", "Transport: Play, frame step, frame field, scrub", "2D stage", [6]),
        f("exposure-sheet", "Exposure sheet (select, double-click add, drag holds, right-click menu, Delete)", "2D stage", [6]),
        f("cel-ops", "New / Duplicate / Delete Cel", "2D stage", [4, 6]),
        f("holds", "Hold −/+ timing on twos", "2D stage", [6]),
        f("scene-timing", "FPS / Start / End + Apply Timing", "2D stage", [6]),
        f("onion-skin", "Onion skin (2 previous + next)", "2D stage", [4]),
        f("pose-marks", "Dope-sheet pose marks: Key (X), Breakdown (B), Inbetween (() on cels", "2D stage", [6]),
        f("timing-chart", "Timing Chart overlay: spacing numbers between key cels", "2D stage", [6]),
        f("staging-guides", "Staging guides: rule of thirds, centre cross, action-safe and title-safe areas", "Import, camera & look", [8, 23]),
        f("shot-checklist", "Shot checklist from The Fundamentals of Animation in Director Check", "Review", [23]),
        f("layer-manage", "Add/Delete/Show-Hide layers, opacity, back-to-front order", "2D stage", [7, 14]),
        // Drawing
        f("brush-ink", "Brush (B) ink with pressure taper", "Drawing", [3, 13]),
        f("grease", "Grease (G) textured grease pencil", "Drawing", [3, 13]),
        f("paint-brush", "Paint (P) build-up paint", "Drawing", [3, 13]),
        f("airbrush", "Airbrush (A)", "Drawing", [13]),
        f("eraser", "Eraser (E) cel-only erase", "Drawing", [7, 13]),
        f("option-eraser", "Option+Eraser deletes whole strokes/fills", "Drawing", [7, 13]),
        f("fill-recolor-bg", "Fill (F) recolor region / paint background", "Drawing", [7, 13]),
        f("picker", "Picker (I) eyedropper", "Drawing", [7, 13]),
        f("brush-settings", "Size/Density/Hardness/Stabilizer, per-tool memory, [ ] keys, cursor preview", "Drawing", [3, 13]),
        f("tablet-pressure", "Tablet pen pressure (size + density)", "Drawing", [13]),
        f("palette-colorwell", "Glass Lung palette swatches + color well", "Drawing", [2, 13]),
        f("two-tone-fills", "Paint fills with two-tone shade offset", "Drawing", [13, 14]),
        // Pro animation
        f("sculpt", "Sculpt (S) push / Shift+S smooth / Option+S pinch", "Pro animation", [7, 13]),
        f("raster-warp", "Sculpt mesh-warp on raster cels", "Pro animation", [13]),
        f("flood-fill", "Flood-fill bucket inside ink, gap closing, full res", "Pro animation", [7, 13]),
        f("smudge-merge", "Smudge (M) + auto-merge / Merge Paint", "Pro animation", [7, 13]),
        f("easing-motion-path", "Transform easing (Hold/Linear/Ease In/Out/In-Out) + motion path", "Pro animation", [8, 14]),
        f("fx-rain", "FX layer: Rain", "Pro animation", [7, 15]),
        f("fx-steam", "FX layer: Steam/Fog", "Pro animation", [15]),
        f("fx-flicker", "FX layer: Flicker", "Pro animation", [15]),
        f("fx-glow", "FX layer: Glow (true halation bloom)", "Pro animation", [15]),
        f("fx-shadow-wipe", "FX layer: Shadow Wipe (cycle + position keys)", "Pro animation", [15]),
        f("fx-key-amount", "FX Amount/Speed/color + Key Amount", "Pro animation", [7, 15]),
        // Layers / rigging 2D
        f("drawing-layers", "Drawing layers (Background/Cels/Paint-fixes workflow)", "Layers & rigging", [7]),
        f("cutout-parenting", "Cutout layers + parenting hierarchy", "Layers & rigging", [14]),
        f("transform-keys", "Layer Transform card: position/rotation/scale/pivot keys, Delete Key", "Layers & rigging", [8, 14]),
        f("switch-layers", "Switch layers (children, Key Switch, exposure-sheet Show)", "Layers & rigging", [7, 14]),
        f("lip-sync", "Lip Sync… viseme mouth keys on twos (sensitivity + preview)", "Layers & rigging", [10, 14, 21]),
        f("puppet-creator", "Puppet Creator window: create puppet from layers, bone tree, pivots, roles", "Layers & rigging", [24]),
        f("puppet-ik", "Puppet IK arms/legs with pole flip + target solve", "Layers & rigging", [24]),
        f("puppet-face-rig", "Puppet face rig: mouth visemes, blink, brow, head turn", "Layers & rigging", [24]),
        f("puppet-poses", "Pose library: save/apply/blend poses, key poses on twos with easing", "Layers & rigging", [24]),
        f("puppet-walk-idle", "Walk/run cycle generator + idle breathing/blink", "Layers & rigging", [24]),
        f("puppet-secondary", "Spring secondary motion (hair/clothes) + mesh-deform bend", "Layers & rigging", [24]),
        f("puppet-library", "Puppet library export/import (.toonpuppet), Kai/Mara sample puppets", "Layers & rigging", [24]),
        f("puppet-bake-cels", "Bake puppet range to keys + Convert to Cels for hand redraw", "Layers & rigging", [24]),
        f("mirror-lag", "Mirror Lag layer (same drawing, delayed)", "Layers & rigging", [2, 14]),
        f("parallax", "Per-layer parallax (multiplane)", "Layers & rigging", [8, 16]),
        // Import / camera / look
        f("import-image", "Import ▾ Image… sequence on twos", "Import, camera & look", [5]),
        f("import-video", "Import ▾ Video… clip → cels on twos", "Import, camera & look", [5]),
        f("import-sheet", "Import ▾ Sheet… 12-panel slicing", "Import, camera & look", [1, 5]),
        f("import-audio", "Import ▾ Audio… clip onto Music track at playhead", "Import, camera & look", [10, 21]),
        f("asset-portability", "Asset portability: relative paths, <scene>-assets/ rebase on save", "Import, camera & look", [5, 17]),
        f("camera-keys", "Camera keyframes (center/zoom/rotation/interpolation)", "Import, camera & look", [8, 16]),
        f("glass-lung-look", "Glass Lung Look (grain/weave/halation/vignette/grade)", "Import, camera & look", [9, 16]),
        // Audio (0.23.0)
        f("audio-tracks", "Audio panel tracks: Dialogue/Music/SFX/Ambience + custom add/rename/delete/reorder", "Audio", [21]),
        f("audio-clips", "Audio clips: drag move, edge trim, split at playhead, waveforms", "Audio", [21]),
        f("audio-mix", "Clip/track volume, pan, fades, loop, mute/solo, master volume", "Audio", [21]),
        f("audio-playback", "Synced mix playback + scrub audio snippet", "Audio", [10, 21]),
        f("audio-record", "Voiceover recording onto Dialogue (count-in, level meter, mic permission)", "Audio", [21]),
        f("audio-markers", "Markers/cues: add, cue list, Prev/Next jump", "Audio", [21]),
        f("audio-normalize", "Loudness normalize + clipping/muted-all Director Check notes", "Audio", [21]),
        f("export-wav", "Export ▾ WAV Mixdown…", "Audio", [21]),
        // Audio effects suite (0.25.0)
        f("audio-fx-rack", "Audio Effects rack: clip/track/master insert chains, reorder, bypass", "Audio", [22]),
        f("audio-fx-eq-dynamics", "Parametric EQ, compressor (GR meter), de-esser, noise gate", "Audio", [22]),
        f("audio-fx-denoise", "Noise reduction + Capture Noise Print at playhead", "Audio", [22]),
        f("audio-fx-space", "Reverb (room/hall/cathedral), frame-synced delay/echo", "Audio", [22]),
        f("audio-fx-voice", "Pitch shift, distortion, telephone/intercom, Radio Guard preset", "Audio", [22]),
        f("audio-fx-presets", "Effect presets: Dialogue Clean, Concrete Hall, Dream Memory, Archive Tape, System Voice, master chains", "Audio", [22]),
        f("audio-automation", "Volume/pan automation keys with easing, drawn over the strip", "Audio", [22]),
        f("audio-ducking", "Auto-duck music/ambience under dialogue", "Audio", [22]),
        f("audio-pitch-time", "Clip Speed time-stretch (pitch preserved) + Clip Pitch (duration preserved)", "Audio", [22]),
        f("audio-spectral", "Spectral view (spectrogram) for the selected clip", "Audio", [22]),
        f("audio-takes-comp", "Take lanes, Use Take, Comp From Playhead", "Audio", [22]),
        f("audio-punch-loop", "Punch In/Out + loop recording takes", "Audio", [22]),
        f("audio-mastering", "Master chain + LUFS targets (YouTube -14 / Podcast -16 / Film -23), true-peak ceiling, loudness report", "Audio", [22]),
        Feature(id: "au-plugins", title: "AU plugin hosting", category: "Audio",
                lessonIDs: [],
                excludedReason: "Not shipped: hosting Audio Units with offline-render parity and state recall is planned, not half-built (0.25.0). The built-in effects rack is the supported path."),
        f("contact-sheet", "Export ▾ Contact Sheet Preview (labelled drawings on twos)", "Review", [23]),
        f("continuity-check", "Image-aware continuity Director Check (palette/flicker/silhouette/framing/background)", "Review", [23]),
        f("layer-passes", "Export ▾ Layer Passes: transparent PNG per layer, alpha-aware import", "Review", [23]),
        f("layer-mask", "Mask-from-alpha layer (invertible, mask not drawn)", "Review", [23]),
        f("reference-library", "Production reference library (turnaround/expression/pose/costume/environment, tags + locks)", "Review", [23]),
        // Copilot
        excluded("copilot-prepare", "AI Copilot Prepare Request package (brief/references/results)", "AI Copilot"),
        excluded("copilot-import", "AI Copilot Import Results on twos", "AI Copilot"),
        excluded("copilot-blend", "Blend Inbetween (crossfade cel)", "AI Copilot"),
        excluded("copilot-cleanup", "Palette Cleanup layer", "AI Copilot"),
        excluded("copilot-director", "Director Check notes", "AI Copilot"),
        // Export / performance
        f("export-movie", "Export ▾ Movie… MP4 + PNG sequence, multi-track audio mix", "Export & performance", [11, 17, 21]),
        f("export-celpack", "Export ▾ Celpack… manifest", "Export & performance", [11, 17]),
        f("assemble-episode", "Assemble Episode… story-order MP4 + per-scene audio, crossfade/master/normalize", "Export & performance", [12, 17, 21]),
        f("export-safety", "Streaming batched export + atomic overwrite", "Export & performance", [17]),
        f("performance-card", "Performance card: threads/cache, cores/RAM summary", "Export & performance", [17]),
        f("frame-cache", "Background pre-render + playback frame cache", "Export & performance", [17]),
        // MCP
        excluded("mcp-panel", "MCP Server panel (status, copy config, start/stop, reveal)", "AI control (MCP)"),
        excluded("mcp-live-headless", "MCP live bridge + headless server", "AI control (MCP)"),
        excluded("mcp-2d-tools", "MCP studio_2d_* tools (draw/build/import/camera/look/export/copilot/pro)", "AI control (MCP)"),
        excluded("mcp-3d-tools", "MCP studio_* 3D/project/render tools", "AI control (MCP)"),
        // 3D production
        f("glb-blender", "GLB import from Blender (meshes/materials/camera/skinning)", "3D production", [19]),
        f("clay-style", "Clay style (fingerprint bump, subsurface, soft shadows)", "3D production", [19]),
        f("toon-style", "Toon style (cel bands, rim, ink outlines)", "3D production", [19]),
        f("film-style", "Film style (large soft lights, subsurface, rounded models, glow, lens blur)", "3D production", [19]),
        f("orbit-camera", "Orbit/zoom camera + Reset Free View + framing", "3D production", [19]),
        f("dof", "Depth of field (f-stop/focus)", "3D production", [19]),
        f("timeline-3d", "3D timeline: play/step, stop-motion stepping on twos/ones, step offset", "3D production", [19]),
        f("keyframes-3d", "3D keyframes: object/camera/FOV/light, Constant/Linear/Ease, Interp", "3D production", [20]),
        f("rig-pose", "Character rigging: bones add/remove/rename/reparent, auto-weight, Capture Pose", "3D production", [20]),
        f("lighting-editor", "Lighting editor (sky/ground/ambient/shadow, point/directional lights)", "3D production", [20]),
        f("scene-editor", "Scene editor tabs (Scene/Lighting/Clay Look/Library), Select/Move/Rotate modes, prop library", "3D production", [20]),
        f("render-3d", "Render Frame / Shot Range / All Shots PNG sequences, progress/cancel, output folder", "3D production", [20]),
        f("episode-projects", "Episode projects .toonproj: shots add/import/rename/duplicate/delete/navigate", "3D production", [20]),
        f("movie-assembly", "Movie Assembly: cut list, trims, audio tracks/volume, Preview, .mov export", "3D production", [20]),
        f("cli-render", "Command-line render + options (--glb/--out/--style/--step/--fstop…)", "3D production", [20]),
        f("stop-motion-animator", "Procedural stop-motion idle animator", "3D production", [19]),
    ]

    public static var categories: [String] {
        var seen: [String] = []
        for feature in all where !seen.contains(feature.category) {
            seen.append(feature.category)
        }
        return seen
    }

    /// Features taught by a lesson.
    public static func features(forLesson id: Int) -> [Feature] {
        all.filter { $0.lessonIDs.contains(id) }
    }

    /// Features with no lesson — must stay empty (test-enforced).
    /// Features the tutorial must teach (all except excluded).
    public static var required: [Feature] { all.filter { !$0.isExcluded } }
    public static var excludedFeatures: [Feature] { all.filter(\.isExcluded) }

    public static var uncovered: [Feature] {
        let lessonIDs = Set(GlassLungTemplate.lessons.map(\.id))
        return required.filter {
            $0.lessonIDs.isEmpty || $0.lessonIDs.allSatisfy { !lessonIDs.contains($0) }
        }
    }

    public static var coveredCount: Int { required.count - uncovered.count }

    public static var coverageSummary: String {
        "\(coveredCount)/\(required.count) studio features covered by the course"
            + " (\(excludedFeatures.count) intentionally excluded: copilot/MCP/AU hosting)"
    }

    public static var coveragePercent: Int {
        required.isEmpty ? 100 : coveredCount * 100 / required.count
    }
}
