import Foundation

/// The in-app how-to guide, shown by the Help button at the top of the
/// main and 2D windows. Content lives here (not in the AppKit layer) so
/// it is unit-tested and easy to update alongside features. Body text is
/// plain: lines starting with "- " render as bullets, "Key — action"
/// lines in the shortcuts section render as a table-like list.
public enum StudioGuide {
    public struct Section: Equatable, Sendable {
        public var title: String
        public var body: String

        public init(title: String, body: String) {
            self.title = title
            self.body = body
        }
    }

    public static let title = "Toon Studio Guide"

    public static let sections: [Section] = [
        Section(
            title: "New 2D Anime Project: the Glass Lung template",
            body: """
            Starting a new 2D anime project opens the Glass Lung episode as a template/guide: New Project → 2D Anime Project…, File → New 2D Anime Project… (Cmd+Option+N), the Template (sparkles) icon at the top of the 2D window, or Help → Glass Lung Template any time.

            Everything is set up as if made from scratch: all 7 finished clips are ALSO cel animation scenes in the studio (frames extracted with holds matching the clip), alongside the cel-by-cel scenes (catwalk, Sheets 10-19). The template window shows the episode overview, every scene with its status, the character locks, the palette, and a 22-lesson course that teaches every feature of the studio — story/boards → character locks → key cels → inbetweens → import → exposure timing → layers/paint → camera/parallax → look → sound/lip sync → export → assemble episode, then pro tools (every drawing tool, cutout/switch/mirror rigging, all five FX layers, camera/look deeper), export/performance/portability, workspace/updates/help, the 3D side, and a deep audio lessons (mixing, recording, cues, effects, automation, mastering) (clay/toon/stop-motion, keyframes/rigging/lighting/projects/movie assembly/rendering/CLI). Each lesson explains what and why, lists exact clicks, a Try-it checklist, the features it covers, an Open example/practice button (tutorial-*.toon2d practice scenes; AI Copilot/MCP intentionally not part of the tutorial), and a checkbox (progress saved). The Feature coverage section lists every studio feature with its lesson — coverage is test-enforced at 100%.

            - Open Scene beside a scene loads that shipped .toon2d straight into the 2D window.
            - Start from Template creates a fresh scene preconfigured like Glass Lung: 1920×1080, 24 fps, Background / Cels / Paint-fixes layers, wall-dark stage, Glass Lung Look already on, palette card ready.
            - Assemble Episode… renders every openable scene in story order into one MP4 — the whole cut so far.
            """
        ),
        Section(
            title: "Quick start: open a Glass Lung cel scene",
            body: """
            The real Glass Lung artwork ships as cel scenes in the repo's samples folder. Toolbars are icon-only — hover any icon and a tooltip names it. In the 2D window, click the Open (folder) icon and pick one:

            - samples/glass-lung-catwalk-cels.toon2d — Catwalk Discovery, 8 cels (keys + inbetweens), 128 frames
            - samples/glass-lung-sheet10-cels.toon2d — Sheet 10 The Approaching Shadow, 8 cels, 116 frames
            - samples/glass-lung-sheet11-cels.toon2d — Sheet 11 The Inspection, 8 cels (keys + inbetweens), 116 frames
            - samples/glass-lung-sheet12-cels.toon2d — Sheet 12 The Escape Attempt, 8 cels (keys + inbetweens), 116 frames
            - samples/glass-lung-sheet13-cels.toon2d — Sheet 13 Stairwell Flight, 8 cels (keys + inbetweens), 108 frames
            - samples/glass-lung-sheet14-cels.toon2d — Sheet 14 The Lower Hatch, 8 cels (keys + inbetweens), 116 frames
            - samples/glass-lung-sheet15-cels.toon2d — Sheet 15 The Utility Crawl, 8 cels (keys + inbetweens), 116 frames
            - samples/glass-lung-sheet16-cels.toon2d — Sheet 16 The Vertical Climb, 8 cels (keys + inbetweens), 116 frames
            - samples/glass-lung-sheet17-cels.toon2d — Sheet 17 The Upper Mezzanine, 8 cels (keys + inbetweens), 116 frames
            - samples/glass-lung-sheet18-cels.toon2d — Sheet 18 Peering Through the Louvers, 8 cels (keys + inbetweens), 116 frames
            - samples/glass-lung-sheet19-cels.toon2d — Sheet 19 The Overheard Command, 8 cels (keys + inbetweens), 116 frames
            - samples/glass-lung-cold-open-cels.toon2d (and mirror-anomaly / transit / plant-7 / glass-slide / archive / tearing-wall) — the 7 finished clips as editable cel scenes

            The cel images live beside them in samples/glass-lung-cels/<scene>/ — keep them together; scenes reference the images by relative path. The older shape-drawn samples (glass-lung-catwalk.toon2d, Sheets 10-15) are timing/blocking reference only.

            Press the amber Play button in the transport bar above the exposure sheet to watch, use the ‹ › buttons beside it to step frame by frame, or type a frame number in the Frame field. Drag on the exposure sheet at the bottom to scrub. The episode library (scene list, statuses, character locks) is samples/glass-lung-ep01-episode.json.
            """
        ),
        Section(
            title: "Timing: holds and animating on twos",
            body: """
            Glass Lung runs at 24 fps with drawings held on twos (each drawing shows for 2 frames) or longer for key poses. A cel starts on its frame and holds until the next cel on that layer.

            - The exposure sheet (bottom) shows every layer's cels, hold bars, and the playhead. Click a row and frame to select and seek; double-click a held cell to add a cel there; drag a cel bar to change its hold.
            - Hold − / Hold + change the selected drawing's hold (the last drawing's hold moves the end frame). The hold label shows the current drawing's length.
            - New Cel adds a blank drawing at the current frame, Duplicate Cel copies the exposed drawing, Delete Cel removes the cel at the current frame.
            - FPS / start / end fields plus Apply Timing change the scene's frame rate and range.
            - To retime a cel scene, select the Cels layer, click a cel on the exposure sheet, and drag its bar or use Hold −/+.
            """
        ),
        Section(
            title: "Dope sheet marks, timing charts, staging guides and shot checklist",
            body: """
            These working methods follow The Fundamentals of Animation (dope sheet, walk cycles, staging and the director's pass).

            - Pose marks: right-click a cel on the exposure sheet and choose Mark as Key (X), Breakdown (B) or Inbetween ((). The mark is stored in the .toon2d file and shows on the cel. A breakdown is the drawing that decides how the character moves between two keys.
            - Timing Chart checkbox: shows spacing numbers between key cels (or all cels when no keys are marked) on the selected layer, like a timing chart on a dope sheet (even spacing, slow in, slow out).
            - Guides checkbox: overlays the rule of thirds, centre cross, action-safe (90%) and title-safe (80%) areas on the stage. Guides show only in the studio, never in the export.
            - Director Check (Copilot panel) reads the pose marks: it warns when keys far apart have no breakdown and when inbetweens have no key pose. It also prints the shot checklist: automatic checks for marks, hold lengths and film look, plus the book's manual questions on staging, anticipation, arcs, follow-through, stop-motion timing, sound and editing.
            """
        ),
        Section(
            title: "Drawing tools",
            body: """
            Pick a tool in the Drawing Tools card (left sidebar of the 2D window; the active tool is highlighted amber) or press its key. Drawing happens on the selected layer's cel at the current frame — in the cel scenes, draw on the "Paint / fixes" layer so the artwork underneath stays clean. Undo is Cmd+Z, redo Cmd+Shift+Z.

            - Brush (B) — ink line with pressure taper
            - Grease (G) — textured grease pencil with tooth/grain, like Blender's Grease Pencil
            - Paint (P) — build-up paint that gets more opaque as you layer strokes
            - Airbrush (A) — soft spray
            - Eraser (E) — erases paint inside the current cel only; layers below survive. Option+Eraser deletes whole strokes/fills you scrub over
            - Fill (F) — bucket: recolors a filled region, or paints a background fill on empty stage
            - Picker (I) — eyedropper: samples stroke, fill, or background color

            Anime brush set (brush picker tiles at the top of the Drawing Tools card, each tile shows a sample stroke and its name; the tile selects the brush and its saved settings):

            - G-Pen Ink — hard, solid ink for clean anime line art
            - Brush Pen — bouncy tapered ink pen
            - Soft Pencil, Medium Pencil, Rough Pencil — pencils that pick up paper grain
            - Flat Marker — solid, untapered flat marker
            - Screentone Dots, Screentone Lines — halftone dot and line screentone
            - Soft Eraser, Hard Eraser — soft-edged and solid erasers

            Sliders: Size (1-240 px, or [ and ] keys), Opacity (how opaque the stroke is), Density (how strong each dab is), Hardness (edge falloff), Taper (pressure/end taper), Texture (grain and tooth) and Stabilizer (stroke smoothing). Each tool remembers its own settings. Paper Grain checkbox and slider add a subtle paper grain over the stage (saved in the project and exported). The circle cursor previews brush size. A tablet pen gives real pressure; with a mouse, ink/grease taper at stroke ends.

            Color: the Color card in the sidebar has a full color wheel picker — drag the hue ring, drag the saturation/value square, or type Hex, RGB or HSV values. The Opacity slider sets the drawing color's alpha. Press + to save the current color as a swatch and click a swatch to restore it (swatches and the active color are remembered between launches). It drives every drawing tool. The Glass Lung palette swatches (teal-grey, sodium-amber, sickly-cyan, clock-red, kai-jacket, mara-maroon, …) set the color in one click too.
            """
        ),
        Section(
            title: "Importing artwork",
            body: """
            Use the Import (tray with down arrow) dropdown at the top of the 2D window. Imported images become raster cels on the selected layer; keep the image files next to your .toon2d (paths are stored relative when possible).

            - Import ▾ Image… — one image fitted to the stage at the current frame; several images become consecutive drawings held on twos.
            - Import ▾ Video… — extracts a clip's frames as PNGs beside the .toon2d and imports them as cels on twos (12 drawings/sec). The fastest way to match the generated Glass Lung clips exactly.
            - Import ▾ Sheet… — slices a 12-panel production sheet (4×3, header/labels skipped) into panel PNGs imported on twos in reading order.
            - Import ▾ Audio… — adds the file as a clip on the Music track at the playhead (see the Audio panel section). Keep the audio file beside the .toon2d; saving rebases it into <scene>-assets/ if it lives elsewhere.
            """
        ),
        Section(
            title: "Layers, onion skin, and mirror lag",
            body: """
            - + Drawing / + Cutout / + Child add layers; Delete Layer and Show/Hide manage them. Layers draw back-to-front in list order; cutout layers can be parented and transformed with keys (LAYER TRANSFORM panel, Set Transform Key).
            - Onion Skin (checkbox) shows the two previous drawings and the next one faintly, for inbetweening by hand.
            - Add Mirror Lag creates a mirror layer showing the selected layer's cel delayed by the Lag field (default 3 frames). The reflection is the same drawing and expression, only its timing lags — the Glass Lung mirror rule. Select the mirror layer and click again to change the delay.
            """
        ),
        Section(
            title: "Camera, parallax, and the Glass Lung look",
            body: """
            - Camera keyframes (center, zoom, rotation, ease/linear/constant) make push-ins and pans; per-layer parallax makes backgrounds drift slower than foregrounds (multiplane). The catwalk and Sheet 11 cel scenes already carry a gentle push-in. Camera moves are set via the MCP tools (studio_2d_set_camera / build-scene camera keys) — drawing with the mouse stays accurate under a moved camera.
            - Glass Lung Look (wand icon, second toolbar row, solid amber while on) toggles the film finish: grain, gate weave, halation glow, vignette, and teal-shadows/amber-highlights grade. The canvas previews grain/weave/vignette/grade; export renders the full halation glow.
            """
        ),
        Section(
            title: "Audio: tracks, clips, recording, markers",
            body: """
            The Audio panel sits under the exposure sheet. It is collapsible: click the chevron button in the panel header, the toolbar toggle, or View > Toggle 2D Audio Panel to hide or show it. The panel frees the space for the timeline and canvas when hidden, remembers its state in preferences, and keeps every audio clip, track and setting in the scene. The main transport bar has Stop beside Play. Scenes start with Dialogue, Music, SFX and Ambience tracks; the + button adds custom tracks, and track headers carry mute (M), solo (S) and volume. Old scenes with a single soundtrack migrate onto the Music track automatically.

            - Add Clip… (or Import ▾ → Audio…) places a file on the selected track at the playhead, waveform drawn in the clip. Drag a clip to move it (drag vertically to change track), drag its edges to trim, Split at Playhead (K, Audio panel focused) cuts it in two, Delete removes the selected clip.
            - The inspector sliders set the selected clip's Volume, Pan, Fade In and Fade Out; Loop repeats the trimmed segment (rain/hum beds), Mute silences one clip. Track volume/pan combine with clip settings; Master sets the whole mix, Normalize peak-normalizes exports to -1 dB.
            - Play mixes every audible track in sync with the drawings from the playhead (looping with the picture). Dragging the exposure sheet or audio strip plays a short scrub snippet at that frame.
            - Record (red dot) captures the microphone onto the Dialogue track at the playhead — macOS asks for microphone permission the first time. Count-in gives three beeps before recording starts; the level meter shows your voice; Stop drops the take in as a clip saved beside the scene.
            - Markers/cues: M (or the flag button) names a cue at the playhead; the cue list jumps to a marker, Shift+←/→ step to the previous/next cue.
            - Lip Sync… (Switch Layer card) analyzes a dialogue clip — loudness plus low/mid/high energy — into closed/half/open/wide/round mouth shapes. Sensitivity trades quiet speech against flapping; the preview shows key counts per shape before you Apply. Keys land on twos; Cmd+Z undoes the whole pass. Order switch children closed, half, open, wide, round for the full set.
            - Director Check warns when every clip is muted, when overlapping clips may clip, and when dialogue has no cue markers.
            """
        ),
        Section(
            title: "Audio effects, automation, mastering",
            body: """
            The Audio Effects card is an insert rack for the selected clip, the selected track, or the master bus (Chain picker). Signal flows through the chain in list order; Add/Remove/Up/Down reorder, Bypass A/B-compares, and the sliders edit the selected effect. Preview and export run identical DSP, so what you hear is what renders.

            - Effects: Parametric EQ (low/mid/high), Compressor, De-esser, Noise Gate, Noise Reduction, Reverb (room to cathedral via Size/Damping), Delay/Echo (milliseconds or Sync to Frames), Pitch Shift, Distortion, Telephone/Intercom, Limiter.
            - Presets: Dialogue Clean, Radio Guard (Mara/guard comms), Concrete Hall, Dream Memory, Telephone/Intercom, Archive Tape, Music Bed, Master — YouTube/Film, System Voice. Apply Preset replaces the chain; tweak after.
            - Noise reduction: park the playhead on a quiet moment (room tone), Capture Noise Print at Playhead, then set Strength. Spectral view shows hiss/hum inside the clip instead of the waveform.
            - Automation: Volume Key / Pan Key drop eased keys at the playhead on the Clip/Track target; curves draw over the audio strip (amber volume, cyan pan). Re-key the same frame to change a value.
            - Auto-duck under dialogue dips a music/ambience track automatically while lines play; Duck Amt sets how far.
            - Clip Speed time-stretches without pitch change; Clip Pitch shifts semitones without changing duration.
            - Takes: set Punch In/Out around a line, enable Loop Record, and Record — each pass becomes a take on one clip. Takes picker + Use Take chooses a whole take; Comp From Playhead sounds the chosen take from the playhead to the clip end.
            - Mastering: choose YouTube -14 LUFS, Podcast -16, or Film/Broadcast -23; movie, WAV and Assemble Episode exports measure LUFS + true peak, apply mastering gain under the ceiling, and report loudness in the export alert. A master Limiter in the chain guards peaks before mastering.
            - AU plugins are not hosted yet (offline-render parity and state recall are planned rather than half-built); the built-in rack is the supported path.
            """
        ),
        Section(
            title: "Exporting",
            body: """
            - Export ▾ Movie… renders every frame to a PNG sequence (<movie>-frames/ beside the MP4) and encodes an H.264 MP4 with raster cels, paint, camera, and film look applied. Every audible Audio-panel track is mixed in (volume/pan/fades/loop); with no audible clips the MP4 is silent and the export says so. Long exports stream in batches (memory stays bounded), and overwriting an existing movie only replaces it after the new one finishes — a failed export keeps the old movie. Saving a scene copies any imported cels/audio that live elsewhere into a `<scene>-assets/` folder beside the .toon2d, so the scene stays portable when you move it.
            - Export ▾ WAV Mixdown… writes just the scene mix as a 48 kHz stereo WAV (master volume + normalize applied).
            - Assemble Episode… (in the Glass Lung template window) renders every openable scene in story order into one episode MP4 at 1280×720 and mixes each scene's audio tracks at its cut, with options for a crossfade at cuts, master volume, loudness normalize, and LUFS mastering target.
            - Export ▾ Celpack… writes a .celpack JSON manifest (layers, cels, holds, mirror links, asset files) for other tools. Assets are referenced, not copied; the export dialog starts in Renders/.
            - Save keeps the .toon2d scene in Scenes/; imported images are copied into Assets/ and referenced relative to the studio folder.
            """
        ),
        Section(
            title: "AI Copilot: generate images, request cels, assists",
            body: """
            Click the Copilot icon (sparkles stack, top of the 2D window) or Help → AI Copilot.

            Generating images:
            - Generate Image (AI Horde — top card): type a prompt (or "generate image: …") and click Generate Image. The card reads the key and settings saved only on this Mac in Application Support/Toon Studio/aihorde.json (never in the repo); change or clear the key in the API key field, and closing the panel or generating saves it. With a registered key the defaults are Flux.1-Schnell fp8 (Compact), 1024×576, 4 steps; a blank key uses free anonymous 512×512, 4 steps (clearing or pasting a key swaps the untouched defaults). If a larger request is refused, it retries once at 512×512 with the same key and the log/result shows the fallback and actual size. Status shows submitting, queue position and wait time; Cancel stops the job on the server too. On success the PNG previews in the panel, saves to <scene folder>/generated/<timestamp>_<slug>.png, and is added to the open scene centered on a Generated layer at the playhead. Endpoint, model, width, height and steps are saved for next time (sizes snap to multiples of 64). The same flow is the MCP tool studio_2d_copilot_generate_image.
            - Generate cels with AI: paste a Google Gemini (Nano Banana) or OpenAI (GPT Image) key (kept in Keychain) and Generate & Import draws a request package directly, then places the cels on the exposure sheet on twos.
            - Honest limits: AI Horde is a shared volunteer queue, so jobs can wait minutes; a registered key allows the 1024×576 default and shorter queues. The 2D scene accepts the PNG as a raster cel (the 3D renderer has no image textures).

            Generating 3D models:
            - Generate 3D model (makemeshes — second card): type a prompt (or "generate model: …"), pick Faces (100k Detailed default, or 20k Low-poly) and Textures (2048 Sharper default, or 1024 Standard), and click Generate Model. The API key lives in the macOS Keychain; enter or replace it in the card. Status shows queue/running progress, percent and elapsed time; Cancel stops polling. On success the preview PNG appears, the GLB and preview PNG save under <scene folder>/generated/<timestamp>_<slug>.glb and _preview.png, and Place in 3D Scene opens the model in the 3D window (or adds it to an open 3D scene). Open GLB opens the saved file in your default app. The same flow is the MCP tool studio_copilot_generate_mesh. makemeshes jobs can take a few minutes in the queue.

            Asking for cels:
            - Describe the scene beat by beat, pick an action (Key cels / Inbetweens between selected keys / Background / Cleanup pass), a character lock (Kai, Mara, both, or your own), a style, and how many cels.
            - Prepare Request writes a package into copilot-requests/ in your project folder: brief.md (task, description, character locks, Glass Lung palette with hex values, 16:9 full-frame format, no-text rule), request.json, references/ (neighbouring key cels for inbetweens, current cel for cleanup), and an empty results/ folder.
            - Hand brief.md to Muse or any image AI. Results go in results/ named cel_001, cel_002, … in story order.
            - Import Results… brings them onto the target layer at the target frame, held on twos. Muse can also do this itself through MCP (studio_2d_copilot_list_requests / get_request / fulfill) — just say "fulfill my copilot requests".

            On-device assists (no AI, work offline):
            - Blend Inbetween crossfades the two raster cels around the playhead and inserts the blend between them, splitting the hold. It is a dissolve, not a drawn inbetween — great for soft moves; paint over it to make it real.
            - Palette Cleanup pulls the current cel toward the Glass Lung palette with contrast and ink-line deepening, on a new Cleanup layer. Your original cel is never touched.
            - Director Check reads the scene and lists plain-language notes: holds that freeze or strobe, missing breakdowns between marked keys, no camera move, look off, empty layers, missing soundtrack, too few drawings for the duration — plus image-aware continuity warnings (palette drift, brightness flicker, silhouette/framing jumps, background changes) with frame numbers. Below the notes it prints the shot checklist from The Fundamentals of Animation.
            - Export ▾ Contact Sheet Preview… renders every drawing on twos into one labelled sheet. Export ▾ Layer Passes… writes a transparent PNG per layer (alpha preserved) so one element can be revised alone. A layer can be masked by another layer's alpha (mask-from-alpha, invertible; the mask layer is not drawn) in canvas, preview and export.
            - Import ▾ Production Reference… adds turnaround/expression/pose/costume/environment sheets with tags + lock notes. Matching references auto-include in Copilot request packages; Glass Lung scenes start with Kai/Mara/environment locks.
            - API keys live in the environment or the macOS Keychain (Copilot panel). Passing api_key in an MCP tool call is deprecated and warned — clients may keep it in history.
            """
        ),
        Section(
            title: "Pro animation: sculpt, bucket, smudge, motion, FX",
            body: """
            - Sculpt (S): drag near drawn strokes to push their points with a soft falloff — Size is the radius, Density the strength. Shift+S smooths wobbly points toward their neighbors; Option+S pinches points toward the cursor (taper a limb, sharpen a silhouette). One undo per drag. Sculpting a held cel keys a new cel at the playhead so earlier frames keep the old drawing. Imported raster cels bend too: sculpting one pushes a mesh warp stored on the image, rendered warped on canvas and in export (smooth/pinch work on the mesh as well).
            - Fill bucket (F) flood-fills inside ink outlines at full stage resolution (1920x1080, computed across all your cores): click inside a closed (or nearly closed — small gaps are sealed automatically) outline and the region fills under the lines with the current color. Clicking an existing fill recolors it; clicking empty stage paints the background, as before.
            - Smudge (M): drag through wet paint to pick it up and smear it along the drag — Size is the brush, Density the strength. The smear is stored as a full-resolution patch over the cel, so the original strokes stay underneath and undo removes the smear. Patches auto-merge into one as you keep smudging (Effects card > Merge Paint flattens on demand), so the file does not grow without bound.
            - Motion with easing: select a layer, set Position/Rotation/Scale/Pivot in the Layer Transform card, pick an Easing (Hold, Linear, Ease In, Ease Out, Ease In-Out), and Set Transform Key at the playhead. Key another pose later and the layer moves between them with that easing — ease-out for landings, ease-in for take-offs. With two or more keys the motion path draws on the canvas (amber dashed line, diamond keys, white dot = playhead). Delete Key removes the key at the playhead.
            - Performance: the Performance card (below Effects) shows your cores/RAM and lets you set render Threads (Auto = every core) and Cache size (default 4 GB of decoded cels and pre-rendered frames). Export and Assemble render frames across all cores; bucket, smudge, cleanup, blend and halation are tile-parallel; neighboring frames pre-render in the background so scrubbing and Play stay smooth. About shows the same summary.
            - Effects layers: Add FX Layer (sparkles icon in the toolbar, or the Effects card) adds a procedural layer — Rain, Steam/Fog, Flicker, Glow, Shadow Wipe — rendered the same in canvas and export, frame by frame, no drawings needed. Select the FX layer and tune Effect / Amount / Speed in the Effects card (color comes from the color well); Key Amount keys the amount at the playhead so rain can fade in or a flicker can die out. Glow is true halation: it blooms the bright areas of the layers below it (Amount = bloom strength, Speed = pulse). Shadow Wipe sweeps on its Wipe Cycle (frames) or, better, Key Wipe Position with Amount as the edge position at the playhead — key it twice and the shadow moves exactly when you say. FX layers stack like any layer — put rain above the character, steam behind.
            """
        ),
        Section(
            title: "Shaders: Metal shader stacks for 2D and 3D",
            body: """
            Open the Shaders window from Window > Shaders… or the filters icon in the toolbar. It stacks Metal shaders on the whole frame of a 2D or 3D scene, or on the selected layer in 2D. Stacks save in the scene file, undo with Cmd+Z, and run in the 2D canvas, the 3D viewport, PNG renders and movie export.

            - Apply to: pick Whole Frame or Selected Layer at the top of the window. Each target has its own stack.
            - Shaders: Ink Outline (draws ink lines on edges), Cel Posterize (flat color bands), Bloom Glow (glow on bright areas), Chromatic Aberration (splits red and blue channels), Speed Lines (radial manga focus lines), Film Grain (moving grain) and Halftone Screentone (dots in dark areas).
            - Kestrel shaders: Sky, Water, Underwater, Snow, Film Grade and Texture. Their code can be changed with Edit Shader…, and New Shader… starts your own.
            - In 3D, shaders know where every pixel is in the scene: Ink Outline follows silhouettes, Kestrel Sky goes behind the scene, Water floods it with real depth and reflections, Underwater fades far things, Snow lies on everything that faces up, and Texture wraps the surfaces. Put Sky before Water. Texture and Snow stay in place in the world, so give a moving object its texture or snow in its material instead.
            - Pick a shader, click Add Shader, and it lands at the end of the stack. Clear Stack removes every shader from that target.
            - Select an entry to edit its controls: Enabled checkbox, Strength, Threshold, Density, Direction and Color. The summary under the name explains what each slider does for that shader.
            - Move Up / Move Down change the order (the stack runs top to bottom), Remove deletes the selected shader, and the live preview shows the result at the current frame.
            - Presets (Anime Ink, Manga Tone, Dream Bloom, Action Lines, Film Finish) replace the current target's stack in one undoable step.
            - The window fits inside the screen and its controls scroll on small displays; if Metal or a shader fails, the error shows at the bottom of the window.
            - MCP tools: studio_2d_shaders_get, studio_2d_shader_add, studio_2d_shader_update, studio_2d_shader_remove and studio_2d_shaders_clear. For 3D scenes use shaders in studio_set_render_settings.

            What shader code can use:
            \(TwoDShaderTemplate.reference)
            """
        ),
        Section(
            title: "Puppet Creator: 2D rigging, IK, poses, walk cycles",
            body: """
            Open Window > Puppet Creator… or the figure icon in the 2D toolbar. A puppet is a bone rig bound to cutout layers: rig once, then pose dialogue and reaction shots in minutes instead of redrawing cels. The window fits the screen and scrolls; every control has a hover label.

            - Create Puppet From Layers builds bones from your cutout/drawing layers. Name parts "Upper Arm L", "Forearm R", "Hair", "Mouth (switch)", "Blink (switch)" and roles, arm/leg IK chains and the face rig wire themselves. Add Kai Sample Puppet loads the built-in Kai rig (dark hair, olive jacket) with pose library and a baked walk.
            - Bones list shows the hierarchy. Select a bone to set its role, pivot X/Y, mesh-deform Bend (raster parts warp as the bone rotates so elbows bend, not hinge), and Secondary spring motion for hair/clothes (stiffness/damping).
            - Pose at Playhead: drag the selected bone rotation and root offset; edits key the pose at the playhead and bake that frame live on canvas. IK: pick a chain, set target X/Y, Solve IK; Flip Pole chooses which way the elbow/knee bends.
            - Face rig: mouth viseme (closed/half/open/wide/round switch), Blink, Brow and Head Turn sliders key with the pose.
            - Pose Library: Save Pose by name, Apply Pose, or Blend With Current. Key Pose at Playhead with easing; poses hold on twos.
            - Animation: Generate Walk or Run keys a full cycle (counter-swing arms, knee bend, bob, lean). Idle breathing/blink and spring secondary motion add life at bake time; toggle them off for exact holds.
            - Bake Range writes ordinary transform/switch keyframes on twos (or ones) so canvas, preview and export agree. Convert to Cels stamps editable drawings on twos — redraw smears and hero holds by hand.
            - Puppet Library: Export/Import .toonpuppet files to reuse Kai, Mara or your own rigs across scenes (ids remap on import, so importing twice is safe).
            - MCP tools: studio_2d_puppet_list, studio_2d_puppet_create, studio_2d_puppet_pose, studio_2d_puppet_ik, studio_2d_puppet_walk and studio_2d_puppet_bake.
            """
        ),
        Section(
            title: "AI control (MCP)",
            body: """
            Toon Studio has an MCP server, so an AI assistant can drive the studio: create/open/save 2D scenes, draw shapes and textured brush strokes, import images/video/sheets as cels, add mirror lag, set timing, camera, look and shader stacks, build whole scenes in one call, and export celpack/movie. Tool names look like studio_2d_open, studio_2d_draw, studio_2d_build_scene, studio_2d_import_video, studio_2d_set_camera, studio_2d_set_look, studio_2d_export_movie. Shapes support linear/radial `fill_gradient` stops, `clip_polygon` masks, `smooth` Catmull-Rom curves, and `pressures` for tapered ink outlines — enough for gradient-lit, masked and calligraphic drawn cels without raster imports.

            Text and titles: studio_2d_add_text draws a styled line with CoreText (font, size, fill, outline, drop shadow, letter spacing, rotation, opacity) to a transparent PNG under generated/ and places it as a raster cel on a drawing layer. Titles ride the normal raster, camera and export pipeline. Add several calls with different opacity to fade a title in or out.

            Shaders: studio_2d_shaders_get reads the whole-frame and layer stacks, studio_2d_shader_add adds one (outline, posterize, bloom, chromatic_aberration, speed_lines, film_grain, halftone), studio_2d_shader_update changes its controls or moves it in the stack, studio_2d_shader_remove removes one, and studio_2d_shaders_clear empties a stack. In 3D, shaders in studio_set_render_settings sets the stack.

            Copilot tools are studio_2d_copilot_list_requests, studio_2d_copilot_get_request, studio_2d_copilot_generate (Gemini/OpenAI key), studio_2d_copilot_generate_image (free AI Horde, saves PNG under generated/ and adds a Generated layer cel), studio_copilot_generate_mesh (makemeshes 3D model: saves GLB + preview under generated/ and imports into the open 3D scene), and studio_2d_copilot_fulfill. Pro animation: studio_2d_sculpt, studio_2d_flood_fill, studio_2d_add_fx and studio_2d_set_transform_key (easing).

            Live bridge (drive the open app): open App menu > MCP Server… (or the network button in the 2D toolbar). The live bridge is built into the app and starts with it. The window shows whether the bridge is running, the socket path and the server command, and a ready MCP client config. Click Copy Client Config, paste it into your MCP client (Claude Desktop, Muse, and others), and keep Toon Studio open. Tools then act on the open 2D window with undo. The installed app includes the ToonStudioMCP helper; source builds use .build/release/ToonStudioMCP. Only local processes can reach the socket.

            Headless mode: add "--headless" to the client config args. The server then opens and saves scene files itself without the app window — good for batch builds and renders. Use the live bridge when you want to see each change in the open document; use headless for unattended runs.
            """
        ),
        Section(
            title: "Updating the app",
            body: """
            - App menu > Check for Updates… only checks GitHub main. The sheet shows "Checking for updates…", then "Toon Studio is up to date" or "Update available" with Install Update and Later; closing it does nothing. Only pressing Install Update pulls the latest main, rebuilds, replaces the running app bundle (in Applications/Toon Studio or ~/Applications) and reopens it.
            - On launch the app checks GitHub main quietly. If a newer commit exists, a small notice appears with Install Update and Later; closing it does nothing. It never installs automatically.
            - App menu > Install Update from Folder… installs a build without git.
            - Samples and the episode manifest live in the repo's samples/ folder (~/Developer/toon-renderer/samples after an update): cel scenes, cel images in glass-lung-cels/, shape/timing samples, and glass-lung-ep01-episode.json.
            """
        ),
        Section(
            title: "Keyboard shortcuts",
            body: """
            B — Brush (ink)
            G — Grease pencil
            P — Paint
            A — Airbrush
            E — Eraser (Option+E deletes whole strokes)
            F — Fill bucket (flood-fills inside ink outlines)
            I — Picker (eyedropper)
            S — Sculpt (push stroke points and raster cels; Shift+S smooth, Option+S pinch)
            M — Smudge (smear wet paint)
            [ — Smaller brush
            ] — Bigger brush
            Cmd+Z — Undo
            Cmd+Shift+Z — Redo
            Cmd+N — New Project
            Cmd+Option+N — New 2D Anime Project (Glass Lung template)
            Cmd+O — Open Scene
            Cmd+S — Save
            Cmd+Shift+S — Save As
            Cmd+U — Check for Updates
            Cmd+Q — Quit
            M — Add audio marker at playhead (Audio panel)
            Shift+← / Shift+→ — Previous / next audio cue
            K — Split selected audio clip at playhead (Audio panel focused)
            Delete — Delete selected audio clip (Audio panel focused)
            """
        ),
    ]

    /// Whole guide as one plain-text document (also used by tests).
    public static var plainText: String {
        ([title] + sections.map { "\($0.title)\n\n\($0.body)" })
            .joined(separator: "\n\n")
    }
}
