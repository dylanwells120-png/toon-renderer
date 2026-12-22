# ToonRenderer

A small stylized 3D renderer for animated-show scenes on the Mac (Apple
Silicon, Metal). Models and sculpts come from Blender as `.glb` files. A
separate 2D stage supports hand-drawn vector cels and hierarchical cutout
layers in `.toon2d` documents.

It now targets **SAKERTON**, Dylan's 30-minute claymation short film, and
keeps the original toon/cel look as a switchable style mode:

- **Clay style (default):** matte hand-sculpted clay with a soft subsurface
  feel, fine fingerprint rings and tool-mark bump, warm film lighting, soft
  shadow map, warm film grade, vignette and depth of field (f/2.8 default).
- **Toon style (`--style toon`):** the original cel shading with flat light
  bands, a hard rim light and inverted-hull ink outlines. Nothing is lost.
- **Stop-motion stepping:** animation moves "on twos" by default (Step Size 2
  = 12 fps on a 24 fps timeline). Use `--step 1` for hero close-ups.
- A macOS window that loads a Blender-exported `.glb` and draws it, an orbit
  camera, a frame-accurate timeline, and PNG frame export from the window or
  the command line.
- The same Metal pipelines draw the window and the PNG, so they look the same.

It is not a game and not a web app.

Click **New Project** in the toolbar (or **File > New Project…**, Cmd+N) and
choose **2D Production** or **3D Production**. Starting a 2D production
removes the current 3D scene and hides the 3D window; closing the 2D window
then quits the app. Starting a 3D production closes the 2D window (after
asking about unsaved 2D changes) and shows the 3D window again. A 2D
production opens a cel animation stage: a 1920×1080 canvas at 24 fps and 48
frames, with **Background** and **Character** drawing layers ready at frame 0.
Sketch with the canvas
brush, make a new blank cel or duplicate the current drawing on a later
frame, delete a cel, and use **Hold −** / **Hold +** to change how many frames
the current drawing stays on screen. Changing the hold of the last drawing
changes the document end frame. Set the **FPS**, **Start** and **End** fields
and press **Apply Timing** to change the stage length; every drawing and key
must stay inside the range. The exposure sheet scrolls to show any number of
layers, with cel marks, hold bars, transform keys and the playhead. Click a
row and frame to select the layer and jump there. Double-click a held cell to
add a new cel there, drag a cel bar left or right to change its hold, press
Delete to remove the cel at the selected frame, and right-click a cell for
**New Cel**, **Duplicate Exposed Cel**, **Delete Cel** and **Hold +1 / −1**.
The 2D window keeps the top toolbar to two grouped rows in a panel bar:
file, layer and **Import ▾** / **Export ▾** commands with **Help** pinned
right, then cel, hold, mirror-lag and look commands. Toolbar buttons are
icon-only — hover any icon and an instant label names the action
(0.35s, custom themed tooltip; native tooltips were too slow/suppressed); sidebar cards keep their text labels. The left
sidebar is a scrolling stack of titled cards — Layers, Switch Layer, Layer
Transform, Drawing Tools, Glass Lung Palette. Dragging the dividers resizes
the sidebar, canvas and timeline panels. Playback and timing controls sit in
a transport bar above the exposure sheet, and the sheet hint shows in that
row. Onion skin shows the two previous
drawings in blue and the next drawing in pink. Cmd+Z / Cmd+Shift+Z undo and
redo 2D edits while the 2D window is frontmost, and Cmd+S saves the 2D
document. Add parented cutout layers and key their position, rotation, scale
and pivot if you need them. The **Add Switch Layer** toolbar icon adds a Moho-style switch layer with
three child drawings (closed, half, open): only one child shows at a time.
Select the switch layer or a child and choose a child in the **Switch Layer**
card of the sidebar to key it at the current frame; **Key Switch** stores the
child shown at this frame as a key. Right-click a switch row cell in the exposure sheet to
**Show** a child or remove its key. Drawing on a hidden child keys the switch
to it automatically. **Lip Sync…** reads the selected Dialogue clip (or a voice file) and
keys the switch children closed → half → open → wide → round from
loudness plus spectral bands (bright/hissy = wide, low/pooled = round)
on twos, with a sensitivity slider and a preview of key/viseme counts
before Apply (one undo step). It is viseme-ish classification, not
phoneme recognition. Save the stage
as a `.toon2d` file. A 3D
production starts a new project with the default scene as Shot 01; save it as
a `.toonproj` file. Paint fills, camera moves, a film look, and PNG/MP4 rendering for 2D are
covered by the Glass Lung look pipeline below.

### Interface

Toon Studio uses one dark design system (`Sources/ToonRenderer/StudioTheme.swift`):
deep charcoal panels, raised surfaces with hairline borders, and a single
warm-amber accent reserved for primary actions (New Project, Play),
selection (active drawing tool, Glass Lung Look, camera view), palette
selection rings, and timeline/exposure-sheet playheads. Toolbars are
icon-only square buttons grouped with separators; hovering an icon shows
an instant themed label naming the action (custom HoverTooltip, 0.35s —
native AppKit tooltips wait ~2s and can be suppressed),
side panels are titled section cards on an 8pt spacing grid, and the
canvas surround is darker than the panels so artwork pops. Both windows,
the inspector, movie assembly/preview, and the Help guide share the theme;
appearance is forced dark so the studio looks the same on every Mac.

### Drawing tools (2D)

The left panel has a real drawing toolset for painterly cels — draw over
imported video/sheet frames or from scratch:

- **Brush (B)** ink with pressure taper, **Grease (G)** textured grease
  pencil (jittered grain dabs, like Blender Grease Pencil / charcoal),
  **Paint (P)** opaque-ish build-up paint, **Airbrush (A)** soft spray,
  **Eraser (E)**, **Fill (F)** paint bucket, **Picker (I)** eyedropper,
  **Sculpt (S)** push/smooth/pinch stroke points, **Smudge (M)** smear
  wet paint (pro animation, 0.12.0 — see below).
- **Anime brush set (0.32.0):** the Drawing Tools card starts with brush
  picker tiles (each tile draws a sample stroke and its name): **G-Pen
  Ink** (hard solid ink lines), **Brush Pen**, **Soft / Medium / Rough
  Pencil** (pick up paper grain), **Flat Marker**, **Screentone Dots**
  and **Screentone Lines**, and **Soft / Hard Eraser**. Brushes also
  accept `gpen`, `brush_pen`, `soft_pencil`, `medium_pencil`,
  `rough_pencil`, `flat_marker`, `screentone_dots`, `screentone_lines`,
  `eraser_soft` and `eraser_hard` names in MCP calls. Each brush
  remembers its own settings. **Paper Grain** checkbox + slider adds a
  subtle paper grain over the stage, saved in the scene and exported.
- **Size** (1–240 px, `[` / `]` keys), **Opacity**, **Density** (how
  much medium each dab lays down), **Hardness** (edge falloff), **Taper**,
  **Texture** and **Stabilizer** (stroke smoothing) sliders; each tool
  remembers its own settings. The brush cursor circle previews the size
  on the canvas.
- **Color wheel (0.31.0):** the sidebar **Color** card has a hue ring,
  a saturation/value square, Hex / RGB / HSV entry, an Opacity slider
  and saved swatches (press **+** to save the current color, click a
  swatch to restore). The active color and swatches persist in
  preferences, and the picker drives every drawing tool. One-click
  **Glass Lung palette** swatches still set the color too.
- Tablet pens report real pressure (size + density respond); a mouse is
  full pressure with ink/grease end taper. Strokes are stored as path +
  brush settings + pressures in the `.toon2d`, never baked pixels, and
  the movie exporter stamps the identical dabs as the canvas.
- **Eraser** lays destination-out dabs that erase only the current cel's
  paint (background and layers below survive). **Option+Eraser** instead
  deletes whole strokes/fills it scrubs over. **Fill** recolors the fill
  region you click, or paints the cel background on empty area.
  **Picker** samples stroke/fill/background color. Undo covers all tools.

Honest limits: no brush-tip shapes beyond round textured dabs. Dab
stamps are cached (0.14.0) so long strokes redraw fast.

### Shaders window (0.35.0)

**Window ▸ Shaders…** (or the filters icon in the toolbar) opens a
Shaders window that stacks Metal shaders on the **whole frame** of a 2D or
3D scene, or on the **selected layer** in 2D. Kinds: **Ink Outline**, **Cel Posterize**, **Bloom
Glow**, **Chromatic Aberration**, **Speed Lines**, **Film Grain** and
**Halftone Screentone**. Add a shader to the stack, select an entry to
edit **Enabled**, **Strength**, **Threshold**, **Density**, **Direction**
and **Color**, reorder with **Move Up / Move Down**, **Remove** one or
**Clear Stack**, or replace the stack with a preset (**Anime Ink**,
**Manga Tone**, **Dream Bloom**, **Action Lines**, **Film Finish**).
The window opens clamped inside the screen, remembers its frame, and
its controls scroll, so nothing is cut off on small displays; shader
compile/render errors show in the window instead of failing silently.
A live preview renders through the same Metal look
pipeline at the current frame. Stacks save in the `.toon2d` document,
undo with Cmd+Z, and apply in canvas preview, PNG renders and movie
export. MCP: `studio_2d_shaders_get`, `studio_2d_shader_add`,
`studio_2d_shader_update`, `studio_2d_shader_remove`,
`studio_2d_shaders_clear`. Core: `Sources/ToonCore/TwoDShaderStack.swift`,
Metal: `Sources/ToonMetal/TwoDShaders.swift`, window:
`Sources/ToonRenderer/ShadersWindow.swift`.

### Shader editor (0.43.0)

The Shaders window also has six shaders built from the Kestrel engine's code:
**Kestrel Sky**, **Water**, **Underwater**, **Snow**, **Film Grade** and
**Texture** (any of the 78 library textures on your art). Add one, or pick
**New Shader…**, then press **Edit Shader…** to change how it works.

The editor shows the Metal code beside a live preview, the sliders and a guide
to what a shader can use. Code that works goes straight into the scene. A
mistake is marked with its line number and the last working version stays in
the scene. **Start From** loads an example, and **Open…** and **Save As…** move
shaders between scenes. The code is saved inside the scene file, and AI tools
can write it with `source` in `studio_2d_shader_add` and
`studio_2d_shader_update`.

Core: `Sources/ToonCore/TwoDCustomShader.swift`, Metal:
`Sources/ToonMetal/CustomShaders.swift`, window:
`Sources/ToonRenderer/ShaderEditorWindow.swift`.

### Shaders on 3D scenes (0.45.0)

Every shader, including the ones you write, also works on 3D scenes in the
clay, toon and realistic styles. The stack covers the whole frame and shows in
the 3D viewport, PNG renders, the render queue and movie export. It saves in
the `.toonscene` file and undoes with Cmd+Z.

3D shaders get the scene's depth and camera, so they act on the scene and not
only on the picture:

- **Ink Outline** follows silhouettes even where colors match.
- **Kestrel Sky** goes behind the scene. Put it before **Water**.
- **Kestrel Water** floods the scene, with depth, reflections and foam.
- **Kestrel Underwater** fades far things and ripples light over the floor.
- **Kestrel Snow** lies on everything that faces up.
- **Kestrel Texture** wraps a library texture around the surfaces.

Your own code can use `in.world`, `in.normal`, `in.distance`, `canvas.screen`
and more when `in.is3D` is true; the shader editor's guide lists them. A shader
added before 0.45.0 keeps its old code; pick it again under **Start From** to
get the 3D version. AI tools set the stack with `shaders` in
`studio_set_render_settings`.

Limits: 3D stacks cover the whole frame, not single objects. Snow and Texture
stay in place in the world, so for a moving object use the material's own
texture or snow effect.

### Collapsible 2D audio panel + Stop (0.33.0)

The 2D Audio panel below the exposure sheet can be hidden and shown again
with the chevron button in its header, the toolbar toggle, or **View ▸
Toggle 2D Audio Panel**. The hidden state is remembered in preferences,
the freed space goes to the timeline and canvas, and every audio clip,
track and setting stays in the scene. The main transport bar also has a
**Stop** button beside Play.

### Pro animation (0.12.0, limits removed 0.14.0)

- **Sculpt (S):** drag near drawn strokes to push their points with
  smooth falloff (Size = radius, Density = strength); **Shift+S**
  smooths points toward their neighbors, **Option+S** pinches them
  toward the cursor. One undo per drag; sculpting a held cel keys a new
  cel at the playhead. Strokes are path + settings, so canvas and export
  match exactly. **Raster-image cels bend too (0.14.0):** sculpting an
  imported cel pushes a 12×7 mesh warp stored on the image
  (`TwoDRasterWarp`, back-compatible), rendered warped in canvas and
  exporter with tile-parallel bilinear sampling; smooth/pinch act on the
  mesh. Warped bitmaps are LRU-cached.
- **Flood-fill bucket (F):** clicking inside ink outlines flood-fills the
  enclosed region at **full stage resolution** (1920×1080, tile-parallel
  matching/dilation across cores, tolerance + gap closing so small line
  gaps do not leak) and stores it as a mask fill under the lines.
  Headless MCP flood-fill decodes raster cels (JPEG/PNG via ImageIO,
  warp applied) — imported cels fill too. Clicking an existing fill recolors it; clicking empty
  stage paints the background (previous behavior kept as fallback).
- **Smudge (M):** drag through paint to pick it up and smear it along
  the path (Size = brush, Density = strength). The result is a cropped
  full-resolution raster patch over the cel — original strokes stay
  underneath, undo removes the smear. Patches **auto-merge** into one
  cropped patch per cel (threshold 4; Effects card **Merge Paint**
  flattens on demand), so file size stays bounded; per-stroke undo is
  snapshot-based and unaffected.
- **Motion with easing:** layer transform keys now ease — Hold, Linear,
  Ease In, Ease Out, Ease In-Out — picked in the Layer Transform card
  (Set Transform Key / Delete Key at the playhead). With 2+ keys the
  motion path previews on canvas (dashed amber, diamond keys, white
  playhead dot). Camera keys accept the same easing names.
- **FX layers:** Add FX Layer (toolbar sparkles icon / Effects card)
  adds a procedural layer — **Rain, Steam/Fog, Flicker, Glow, Shadow
  Wipe** — deterministic per frame, identical in canvas and exporter.
  Effects card: preset, Amount, Speed, color from the color well,
  **Key Amount** keyframes the amount with easing. **Glow is true
  halation (0.14.0):** it snapshots the layers below, thresholds the
  bright areas, blurs and screen-blends them back (Amount = strength,
  Speed = pulse; canvas preview half-res, export full-res, same math).
  **Shadow Wipe** sweeps on a settable **Wipe Cycle** (frames) or
  **Key Wipe Position** keys (Amount = edge 0…1) — no fixed cycle.
- MCP: `studio_2d_sculpt` (strokes + raster warp), `studio_2d_flood_fill`
  (full-res, raster cels decoded headless), `studio_2d_add_fx`
  (`cycle_frames`, `position_keys`), `studio_2d_set_transform_key`;
  `build_scene` layers accept `kind: "fx"` + `fx: {kind, amount, speed,
  color, amount_keys, cycle_frames, position_keys}`.
  Core: `Sources/ToonCore/TwoDProAnimation.swift`.

### Performance engine (0.14.0)

Built for Dylan's Mac (8 cores, 16 GB): **Export Movie** and **Assemble
Episode** render frames in parallel across all cores with ordered
output (episode rendering is batch-parallel so memory stays bounded);
bucket/smudge/cleanup/blend/warp/halation are tile-parallel; decoded
cels + warped variants live in a thread-safe LRU cache (default
**4 GB** budget); neighboring frames **pre-render in the background**
and Play draws from the frame cache; brush dab stamps are cached.
Parallel output is byte-identical to serial (unit-tested). The
**Performance card** (2D window sidebar) sets Threads (Auto = all
cores) and Cache size (1/2/4/8 GB) and shows cores/RAM/threads/cache;
About shows the same summary. Settings persist between launches.
Release-build core benchmarks on the 4-core Linux VM: full-res flood
≈0.09 s, halation ≈0.20 s, warp ≈0.17 s at 1920×1080.

### Glass Lung production workflow (2D)

**Help button:** the top bar of both the main window and the 2D window
has a **Help** button (also Help ▸ Toon Studio Guide, Cmd+Shift+?) opening
the in-app how-to guide: quick start with the cel scenes, timing/holds,
drawing tools and shortcuts, import, layers/onion/mirror lag, camera and
look, export, MCP, and updating. Guide content lives in
`Sources/ToonCore/StudioGuide.swift`.

**Glass Lung template (New 2D Anime Project):** starting a new 2D anime
project — **New Project → 2D Anime Project…**, **File ▸ New 2D Anime
Project…** (Cmd+Option+N), the **Template** button at the top of the 2D
window, or **Help ▸ Glass Lung Template** any time — opens the Glass Lung
episode as a template/guide window, set up as if made from scratch:
episode overview and format, every scene with an honest status chip, a
22-lesson course teaching **every feature of the studio** (story/boards →
character locks → key cels → inbetweens → import → exposure timing →
layers/paint → camera/parallax → look → sound/lip sync → export →
assemble episode → every drawing tool hands-on → cutout/switch/mirror
rigging → all five FX layers → camera/look deeper →
export/performance/portability → workspace/updates/help → the 3D side:
film/clay/toon/stop-motion and 3D animation/projects/rendering → audio
mixing/recording/cues; plain-language
what/why, exact clicks, Try-it checklists, Open example/practice per
lesson, tick-off checkboxes with progress saved). AI Copilot and MCP are
intentionally **not** part of the tutorial (Dylan, 2026-12-18). A
**Feature coverage** section lists every registered feature with its
lesson(s); `StudioFeatureRegistry` in ToonCore maps features → lessons
and a test fails if a new feature ships without a lesson, so coverage
stays at 100% of required features. Hands-on practice scenes ship as
`samples/tutorial-*.toon2d` (drawing tools, cutout rig, switch/lip-sync,
mirror lag, FX over Tearing Wall art, camera/parallax, audio mix with
preset tracks/markers and a five-mouth switch; regenerate with
`TOON_WRITE_TUTORIAL_SAMPLES=1 swift test`). Character locks and the
palette follow.
**Open Scene** loads any shipped scene straight into the 2D window,
resolving `samples/` from the app bundle, `~/Developer/toon-renderer/samples`,
or the working directory. **Assemble Episode…** renders every openable
scene in story order into one 1280×720 MP4, mixing each scene's audio
tracks at its cut (options dialog: 12-frame cut crossfade, master
volume, loudness normalize).
**Start from Template** creates a fresh scene preconfigured like Glass
Lung: 1920×1080, 24 fps, Background / Cels / Paint-fixes layers,
wall-dark stage, Glass Lung Look on. Template content/model:
`GlassLungTemplate` in `Sources/ToonCore/GlassLungTemplate.swift`
(derived from the episode manifest, so statuses stay in sync); window:
`Sources/ToonRenderer/GlassLungTemplateWindow.swift`. Plain 2D/3D
production starts are unchanged.

**Audio tracks, recording and mixing (0.23.0):** under the exposure
sheet sits the audio strip — Dialogue / Music / SFX / Ambience tracks
plus custom tracks (add/rename/reorder/delete in the sidebar Audio
card), sharing the exposure sheet's frame columns so playheads line
up. **+ clip** (or Import ▾ → Audio…, which lands on Music) places a
file at the playhead; clips draw cached waveforms (parallel peak
extraction, 64 MB LRU) with fade wedges. Drag a clip to move it (up/
down changes track), drag its edges to trim, **K** splits at the
playhead (strip focused), Delete removes. Track headers carry mute
(M), solo (S) and a volume bar; the Audio card edits the selected
clip's volume/pan/fade-in/fade-out/loop/mute, track volume/pan,
master volume and loudness-normalize-on-export. Equal-power pan law;
volume range 0–200%. Play runs the mix in sync from the playhead
(48 kHz stereo render in 0.5 s chunks, loop wrap restarts it);
scrubbing the exposure sheet or audio strip plays a short snippet.
**Record** captures microphone voiceover onto Dialogue at the
playhead (macOS asks permission on first use; optional 3-beep
count-in, live level meter; the take is saved as WAV into
`<scene>-assets/` with a portable relative path, and save-time asset
rebasing covers every audio clip). **Markers** flag named cues on
the ruler (M with the strip focused, Shift+←/→ jump prev/next, cue
popup in the Audio card). Old scenes' single `audioFilePath`
soundtrack migrates to a Music clip on open, and the first clip is
still written back as `audioFilePath` so older builds hear
something. Director Check notes missing audio, everything-muted,
clipping risk, and dialogue without cue markers. MCP:
`studio_2d_audio_list`, `studio_2d_audio_add_clip`,
`studio_2d_audio_add_marker`; `studio_2d_get_state` and export
responses carry track/clip/audible/missing counts, master volume
and normalize state. Honest limits: the strip shows as many track
rows as fit (no internal scroll yet — many custom tracks need a
taller bottom panel), fades are capped at 96 frames in the sidebar
sliders (MCP/core accept longer), and lip sync is band
classification, not phonemes.

**Audio effects suite (0.25.0):** the sidebar **Audio Effects** card
is an insert rack for the selected clip, track or master bus —
parametric EQ, compressor, de-esser, noise gate, noise reduction
(capture a noise print at the playhead from room tone), reverb,
frame-synced delay, pitch shift, distortion, telephone/intercom and
limiter, with reorder/bypass and presets (Dialogue Clean, Radio
Guard, Concrete Hall, Dream Memory, Archive Tape, Music Bed, Master
YouTube/Film, System Voice). Volume/pan automation keys draw over
the strip (amber/cyan), music auto-ducks under dialogue, Clip Speed
time-stretches without pitch change and Clip Pitch shifts without
duration change, and the spectral view swaps a clip's waveform for a
spectrogram. Punch In/Out + Loop Record records take after take onto
one dialogue clip; comp the best parts from the playhead. Mastering
targets YouTube -14 / Podcast -16 / Film -23 LUFS with a true-peak
ceiling; movie/WAV/Assemble exports measure LUFS + true peak and
report loudness. All DSP is deterministic core Swift — preview and
export run identical processing (chunk renders warm up effect tails
so reverb/delay match across boundaries). MCP:
`studio_2d_audio_fx`, `studio_2d_audio_automation`. Honest limits:
AU plugins are not hosted yet (offline-render parity/state recall
planned, not half-built — registry-excluded), pitch/time are granular
(not formant-corrected), noise reduction is spectral subtraction
(not ML), and the rack edits one effect's sliders at a time.

**AI Copilot (0.11.0):** the Copilot icon at the top of the 2D window
(or **Help ▸ AI Copilot**) opens a panel for asking an external AI for
cels and for on-device assists. The panel can generate images itself —
free with AI Horde (saved local key on this Mac or no key) or with your own
Gemini/OpenAI key, see
the next paragraph — and it never fakes generation. **Prepare
Request** writes a package to `copilot-requests/<timestamp>/` in the
project folder — `brief.md` (action, scene description, character
locks, Glass Lung palette with hex values, 16:9 full-frame format,
no-text rule, reference list), `request.json`, `references/`
(neighbouring keys for inbetweens, current cel for cleanup), and an
empty `results/`. Hand the brief to Muse (or any image AI); results
named `cel_001`, `cel_002`, … in `results/` come back via **Import
Results…** as cels on twos at the target layer/frame, or Muse fulfills
directly over MCP: `studio_2d_copilot_list_requests`,
`studio_2d_copilot_get_request`, `studio_2d_copilot_fulfill` (live into
the open document, or headless into the request's scene file with
save-back). On-device assists need no AI: **Blend Inbetween**
crossfades the raster cels around the playhead and inserts the blend
splitting the hold (a dissolve, labelled as such), **Palette Cleanup**
pulls the current cel toward the Glass Lung palette (contrast + ink
deepening) onto a new Cleanup layer, and **Director Check** lists
plain-language notes on holds, camera, look, empty layers, audio and
drawing count. Core: `Sources/ToonCore/TwoDCopilot.swift`; panel:
`Sources/ToonRenderer/CopilotPanelWindow.swift`.

**AI Copilot image generation (0.24.0; keyed local defaults 0.28.0):** the
Copilot panel generates images itself. **Generate Image** (AI Horde, top
card) submits the prompt (or `generate image: …`) to AI Horde's shared
queue, polls with queue position and wait time, shows errors/timeouts,
lets you Cancel (which also cancels the remote request), and converts
the returned WebP/PNG to a real PNG. Key and settings live only on this
Mac in `~/Library/Application Support/Toon Studio/aihorde.json`
(owner-only permissions, never in the git repo; override the path with
`AIHORDE_SETTINGS_PATH`), so the key is never committed. The panel lets
you change or clear the key, endpoint, model, width, height and steps.
With a registered key the defaults are Flux.1-Schnell fp8 (Compact),
1024×576, 4 steps; a blank key uses free anonymous 512×512, 4 steps
(switching between them swaps the untouched defaults). If a larger
request is refused at submit time (HTTP 400 or 403), the client retries
once at 512×512 with the same key, and the panel/MCP result reports the
actual width/height, `used_fallback` and the reason. A legacy Keychain
key is migrated once only when no local file exists and remains a
fallback for MCP when the local file has no registered key. The PNG saves to
`<scene folder>/generated/<timestamp>_<slug>.png`, appears in the panel,
and is added to the open 2D scene centered on a `Generated` drawing
layer at the playhead (the 3D renderer has no image textures, so raster
cel import is the scene integration). The same flow is the MCP tool
`studio_2d_copilot_generate_image` (arguments and `AIHORDE_*` env vars
override the saved settings; an explicit env key uses its own defaults).
The **Generate cels with AI** card can also draw request packages
directly with Google Gemini (Nano Banana) or OpenAI (GPT Image) when
you paste a key. Honest limits: AI Horde is a shared volunteer queue,
so jobs can wait minutes and larger sizes need a registered key; WebP
decoding uses macOS ImageIO. Core: `Sources/ToonCore/AIHordeClient.swift`
and `TwoDCopilotGenerator.swift`.

**makemeshes 3D model generation (0.36.0):** the Copilot panel also
generates 3D models. The **Generate 3D model (makemeshes)** card
submits a prompt (or `generate model: …`) to makemeshes as a `mesh`
job with faces (default 100k Detailed, or 20k Low-poly) and textures
(default 2048 Sharper, or 1024 Standard), polls the job with queue
status and elapsed time, and lets you Cancel. On completion it
downloads the GLB and preview PNG, previews the PNG in the panel, and
saves both under `<scene folder>/generated/<timestamp>_<slug>.glb` and
`<timestamp>_<slug>_preview.png`. With a 3D scene open the GLB is
added to the scene; in a 2D project the files are saved and the card
offers **Open GLB** and **Place in 3D Scene** (opens it as a new 3D
scene). The API key is stored in the macOS Keychain (account
`copilot.makeMeshesKey`, editable in the panel), with `MAKEMESHES_API_KEY`
and a local-only `~/Library/Application Support/Toon Studio/makemeshes.json`
seed (owner-only permissions, never in the repo; override the path with
`MAKEMESHES_SETTINGS_PATH`). The same flow is the MCP tool
`studio_copilot_generate_mesh`, which saves the files and imports the
GLB into the open 3D scene through `studio_import_asset`. Core:
`Sources/ToonCore/MakeMeshesClient.swift`.

**Cel scenes (the real art):** every scene that exists ships as an
openable cel scene. The 7 finished clips are also set up from scratch as
cel animations — `samples/glass-lung-{cold-open,mirror-anomaly,transit,
plant-7,glass-slide,archive,tearing-wall}-cels.toon2d`, frames extracted
at 4 drawings/sec (1280×720 JPEGs, 6-frame holds, timing matches the
clip; labelled "cels from finished clip" so nobody mistakes extraction
for hand keys). Generated cel-by-cel artwork: catwalk (8 cels, 128f),
Sheet 10 (8 cels, 116f), Sheet 11 The Inspection (8 cels, 116f),
Sheet 12 The Escape Attempt (8 cels, 116f), Sheet 13 Stairwell Flight
(8 cels, 108f), Sheet 14 The Lower Hatch (8 cels, 116f, JPEGs in
`samples/glass-lung-cels/sheet14/`), Sheet 15 The Utility Crawl
(8 cels, 116f, JPEGs in `samples/glass-lung-cels/sheet15/`), Sheet 16
The Vertical Climb (8 cels, 116f, JPEGs in
`samples/glass-lung-cels/sheet16/`), Sheet 17 The Upper Mezzanine
(8 cels, 116f, JPEGs in `samples/glass-lung-cels/sheet17/`), Sheet 18
Peering Through the Louvers (8 cels, 116f, JPEGs in
`samples/glass-lung-cels/sheet18/`), Sheet 19 The Overheard Command
(8 cels, 116f, JPEGs in `samples/glass-lung-cels/sheet19/`).
Cel JPEGs live in
`samples/glass-lung-cels/<scene>/` (~71MB total)
and are referenced relative to the `.toon2d`, so keep them together.
Each scene has a full-frame **Cels** layer with timing-chart holds, an
empty **Paint / fixes** layer on top for brush work, the Glass Lung look
on, and a gentle push-in on the catwalk discovery / Sheet 11 inspection /
Sheet 12 slip-through hold / Sheet 14 sealed-inside hold / Sheet 15
warm light-shaft hold / Sheet 16 half-out scanning hold / Sheet 17
louver close-up hold / Sheet 18 final ping reaction hold /
Sheet 19 desperate-resolve hold.
Open one, press Play, retime holds on the exposure sheet, paint over,
then **Export ▾ → Movie…**. The shape-drawn samples below are
timing/blocking reference only. Regenerate cel scenes with
`TOON_WRITE_GLASS_LUNG_CEL_SAMPLES=1 swift test` (builder:
`GlassLungCelScenes` in `Sources/ToonCore/TwoDGlassLungCels.swift`).

The 2D stage now supports the *Glass Lung* pilot workflow:

- **Import ▾ → Image…** brings production sheets or generated frames into the
  selected layer as raster cels. One image is fitted to the stage at the
  current frame; several images become consecutive drawings held **on twos**
  (2 frames each on the 24 fps timeline), growing the document end frame as
  needed. Images are stored as file references (relative to the `.toon2d`
  file when possible), so keep the sheet/frame files next to the document.
- **Add Mirror Lag** creates a mirror layer that follows the selected layer
  delayed by the **Lag** field (default 3 frames). The reflection is the
  *same* drawing and expression, only its timing lags — it never draws its
  own cels. Select the mirror layer and press the button again to change
  the delay.
- **Import ▾ → Video…** extracts a clip's frames as PNGs beside the `.toon2d`
  and imports them as cels **on twos** (12 drawings/sec on the 24 fps
  timeline). This is the fastest way to match the generated *Glass Lung*
  videos exactly: their own frames become the drawings, ready to paint
  over, retime, or hold.
- **Import ▾ → Sheet…** slices a 12-panel production sheet (4×3, header and
  labels skipped) into panel PNGs beside the `.toon2d`, imported on twos
  in reading order.
- **Glass Lung Look** toggles the film finish: grain, gate weave,
  halation glow, vignette, and a teal-shadows/amber-highlights grade.
  The canvas previews grain/weave/vignette/grade (halation is a wash in
  preview, a real blurred glow in export).
- **Export ▾ → Movie…** renders every frame to a PNG sequence
  (`<movie>-frames/` beside the MP4) and encodes a H.264 MP4 with
  raster cels, paint fills, camera/parallax, and the film look applied,
  mixing every audible audio track (below) to AAC. **Export ▾ → WAV
  Mixdown…** writes the same mix as a 48 kHz stereo WAV and reports
  peak dBFS / clipping.
- Paint is real filled regions now (with an optional two-tone `shade`
  offset), and colors accept Glass Lung palette names (`teal-grey`,
  `sodium-amber`, `sickly-cyan`, `clock-red`, `kai-hair`, `kai-jacket`,
  `mara-maroon`, …) anywhere hex works. Camera keyframes (center/zoom/
  rotation, ease/linear/constant) plus per-layer parallax (background
  0.5, foreground 1) give push-ins and multiplane moves; drawing with
  the mouse stays accurate under a moved camera.
- **Export ▾ → Celpack…** writes a `.celpack` JSON manifest describing layers,
  cels, holds, mirror-lag links, and every referenced asset file, for other
  tools in the pipeline. Asset files are referenced, not copied.
- `samples/glass-lung-ep01-episode.json` is the Ep01 scene library
  (7 finished clips; catwalk + Sheets 10–19 as cel artwork, status
  `cels`, sampleFiles pointing at the `*-cels.toon2d` scenes above —
  catwalk rendered video still blocked on the video limit; Sheets
  20–27 not started;
  plus the Kai/Mara character locks). Regenerate the shape samples with
  `TOON_WRITE_GLASS_LUNG_SAMPLES=1 swift test` and the library with
  `TOON_WRITE_EPISODE_JSON=1 swift test`. In code it is
  `EpisodeManifest.glassLungEp01()` in `Sources/ToonCore/TwoDProduction.swift`,
  which also holds the on-twos import timing plan (`TwoDImportTiming`:
  which source frame becomes each 12 fps drawing on the 24 fps timeline).

Look-pipeline workflow: **Import ▾ → Video…** (clip → cels on twos) → paint /
palette cleanup → camera push-in (`studio_2d_set_camera` or build-scene
`camera` keys) → **Glass Lung Look** → **Export Movie…** (MP4 + PNGs).
Cel-by-cel workflow: generate key cels, then inbetweens between keys,
import as a raster sequence, retime holds on the exposure sheet, paint
fixes on a layer above, export. The shape-drawn scenes
(`glass-lung-catwalk`, `glass-lung-approaching-shadow`,
`glass-lung-inspection`, `glass-lung-escape-attempt`,
`glass-lung-stairwell-flight`, `glass-lung-lower-hatch`,
`glass-lung-utility-crawl`) remain as timing/blocking reference for the
escape sequence; the `*-cels.toon2d` scenes are the production art.

Character locks for the show: Kai has short messy dark black hair (never
white/silver), Mara a short dark bob with a maroon suit, and the mirror
reflection only lags in timing with Kai's exact expression.

Repository: <https://github.com/dylanwells120-png/toon-renderer>

## Install the Mac app, DMG, and studio folder

### Installer (choose where it goes)

```sh
scripts/build_installer.sh
open dist/*-Installer.dmg
```

Open **Install Toon Studio** in the disk image. It asks where to put the app
(Applications, your own Applications folder, or any other folder or drive)
and which folder to use for your projects, and can add a Desktop shortcut.
It updates an older copy in place and never changes existing projects. If you
pick a different projects folder, work in the old one stays there. The app is
not notarized by Apple, so on another Mac a downloaded copy has to be allowed
in System Settings > Privacy & Security the first time.

The same install works from Terminal:

```sh
"/Volumes/Install Toon Studio/Install Toon Studio.app/Contents/MacOS/ToonInstaller" \
  --silent --app-folder ~/Applications --work-folder ~/"Toon Studio"
```

### DMG installer

Build a drag-to-install disk image with one command:

```sh
scripts/build_dmg.sh
open dist/"Toon Studio-0.18.0.dmg"
```

The DMG holds one **Toon Studio** folder with `Toon Studio.app` and ready
`Projects/`, `Scenes/`, `Assets/` and `Renders/` subfolders, plus an
`Applications` shortcut. Drag the **Toon Studio** folder into Applications,
then open **Toon Studio.app** from Applications > Toon Studio.

All saved work stays in that folder:

- `Projects/` — saved `.toonproj` episode projects
- `Scenes/` — saved `.toon2d` animations and `.toonscene` 3D scenes
- `Assets/` — imported images, clips, audio and `.glb` models
- `Renders/` — rendered PNG frames, movies and exports

A normal launch opens the 2D studio directly. The Sakerton clay sample scene
is not bundled in the app; pass `--glb <path>` to the command-line binary to
open a 3D scene. Save, Open, Import and Export dialogs start in these folders.
Imported images, clips, audio and models are copied into `Assets/`. **File >
Reveal Studio Folder** opens the folder in Finder. The prop library also scans
`Assets/`. If the app runs from somewhere else (for example `swift run` or
`~/Applications/Toon Studio.app`), it uses `~/Toon Studio` with the same
subfolders and creates them on first launch. Set `TOON_STUDIO_FOLDER` to use
another folder.

### Command-line install into ~/Applications

Build and install **Toon Studio.app** into `~/Applications` with one command:

```sh
scripts/install_app.sh
open ~/Applications/"Toon Studio".app
```

The script runs `swift build -c release`, builds the clay clapperboard app
icon from `scripts/AppIcon-1024.png` with `scripts/make_icns.sh` (`sips` +
`iconutil`), and puts the app binary, `Info.plist`, the sample `.glb` files,
the prop library and the update helper inside the bundle. No Xcode project is
used. The app works from Finder.

### Updates

- **App menu > Check for Updates…** checks for a newer
  [GitHub release](https://github.com/dylanwells120-png/toon-renderer/releases).
  Commits on `main` don't count until they are released. If there is a newer
  release, press **Install Update** to download its installer, check it against
  the release's checksum, replace the app and reopen it. Nothing is built on
  your Mac, and closing the sheet does nothing.
- **Launch check:** on launch Toon Studio quietly checks for a newer release.
  If there is one, a small notice appears with **Install Update** and
  **Later**; closing it does nothing. It never installs automatically.
- **App menu > Install Update from Folder…** installs a new app build from
  your Mac. Choose a folder that holds `Toon Studio.app`, or choose the `.app`
  itself. It copies the new bundle over the running app location
  (`/Applications/Toon Studio/Toon Studio.app` or
  `~/Applications/Toon Studio.app`) and reopens it. If the new build is bad,
  the old app stays in place. In-app updates replace the app bundle and leave
  `Projects/`, `Scenes/`, `Assets/` and `Renders/` beside it untouched.
- **Terminal update:**

  ```sh
  ~/Developer/toon-renderer/scripts/update.sh
  ```

  This installs the latest release the same way. To build from source, use
  `scripts/install_app.sh`.

The app version is shown in the window title, in the toolbar (`v0.5.5`) and
in **About Toon Studio**. `scripts/install_app.sh` reads the version from
`Sources/ToonCore/Version.swift` for `Info.plist`. It also writes the built
git commit to `Contents/Resources/BuildCommit`, so you can tell which
code a build came from.

## Get it and run it on the Mac

This is a plain command-line Swift package. No Xcode project file and no
Xcode app are needed. You need a Mac with Apple Silicon, macOS 14 or newer,
and Apple's Command Line Tools (they include Swift).

Clone the repo, then run:

```sh
git clone https://github.com/dylanwells120-png/toon-renderer.git
cd toon-renderer

swift test                 # logic tests: math, .glb loading, timeline, styles, CLI
swift run ToonRenderer     # opens the 2D studio window
swift run ToonRenderer --glb samples/sakerton_state_a_set01.glb  # opens the 3D clay sample
```

If `swift` is not found, install the tools once, then open a new Terminal:

```sh
xcode-select --install
```

Render one frame to a PNG (no window):

```sh
swift run ToonRenderer --out out/frame_0000.png --frame 0
open out/frame_0000.png
```

Render the old toon look, or a hero close-up on ones:

```sh
swift run ToonRenderer --glb samples/toon_sample.glb --style toon --out out/toon.png
swift run ToonRenderer --step 1 --fstop 2.8 --focus 1.6 --out out/hero.png
```

Release build (optional):

```sh
swift build -c release
.build/release/ToonRenderer --out out/frame_0000.png
```

### Window controls

| Input            | Action                                            |
|------------------|---------------------------------------------------|
| Drag             | Orbit the camera around the scene                 |
| Scroll           | Zoom in and out                                   |
| Space            | Play / pause the timeline                         |
| Left / Right     | Step one frame back / forward                     |
| R                | Render the current frame to `Renders/frame_<n>.png` |
| Cmd+N            | Start a new 2D or 3D production                   |
| Cmd+R            | Render the current frame                          |
| Cmd+Shift+R      | Render the current shot's PNG range               |
| Cmd+Option+Shift+R | Render every project shot's PNG range            |
| View > Reset Free View | Restore the scene's default orbit camera    |

The 3D window uses the same two-row compact, icon-only toolbar as the 2D
window (hover an icon for its name). The first row holds **New Project**
(2D or 3D production), Open/Save, previous/next shot, camera view, framing
and transform mode, with the project title and version at the right. The
second row holds add/remove key, **Capture Pose**, **Interp** and the
render shortcuts. Buttons, fields, color
wells and popups in the Scene, Lighting, Clay Look and Library sidebar tabs
use small controls with grouped section labels, and the timeline strip uses
the same small style with separators. Menus provide the same shot navigation
and rendering actions, plus project, animation, and view commands.
**Render > Show Output Folder** opens the destination in Finder.

### MCP control

Open **App menu > MCP Server…** (or **Help > MCP Server…**, or the
**network** button in the 2D toolbar). The panel shows whether the live
bridge is running, the socket path, the server command, and buttons to copy
the client config, reveal the MCP folder, and start or stop the server.

Toon Studio provides an MCP stdio server with two modes:

- **Live app:** the bridge starts with the app. Use **Copy Client Config**
  in the MCP Server panel, paste it into your MCP client, and keep Toon
  Studio open. The installed app bundles the helper at
  `Toon Studio.app/Contents/Resources/ToonStudioMCP`. Source builds can use
  `.build/release/ToonStudioMCP` (`swift build -c release`).
- **Headless:** add `--headless` to the server arguments. It opens scene and
  episode files itself and supports timeline changes, shot management, asset
  import and Metal still/sequence rendering without opening a window.

Example client configuration (the panel copies the exact path):

```json
{
  "mcpServers": {
    "toon-studio": {
      "command": "/Applications/Toon Studio/Toon Studio.app/Contents/Resources/ToonStudioMCP",
      "args": []
    }
  }
}
```

For headless use, set `"args": ["--headless"]`. The MCP server uses stdout
only for protocol messages; diagnostics go to stderr.

Available tools cover reading/replacing the full scene document, opening,
saving and creating projects, listing/selecting/managing shots, timeline
settings, GLB import, still and sequence rendering, movie export
(`studio_export_movie`), render progress/cancel, 3D undo/redo (`studio_undo`,
`studio_redo`),
and live preview camera controls. For detailed object/material/light/camera
edits, read `studio_get_scene_document`, edit its JSON, and pass the complete
document to `studio_replace_scene_document`. Opening another document or
replacing a project session requires `confirm_discard=true`; creating a
project over an existing file or rendering a still over an existing PNG
requires `overwrite=true`.

#### Drawing 2D cel scenes over MCP

The `studio_2d_*` tools let an AI draw complete 2D cel scenes in the
studio, headless or in the live 2D window (create/open/build opens the 2D
window and applies edits there with undo). Coordinates are **stage pixels,
origin top-left, x right, y down** (default stage 1920×1080). Colors are
`"#RRGGBB"`/`"#RRGGBBAA"` hex or `[r, g, b]`/`[r, g, b, a]` arrays
(0...1). Frames are timeline frames; drawings on twos hold 2 frames at
24 fps. Layers are addressed by exact name or UUID from
`studio_2d_get_state`, and draw back-to-front in list order.

- `studio_2d_create` / `studio_2d_open` / `studio_2d_save` /
  `studio_2d_get_state` / `studio_2d_get_document` — document lifecycle.
  Replacing the current 2D document requires `confirm_discard=true`.
- `studio_2d_build_scene` — one-shot: pass a structured `scene` object
  (layers → cels → shapes) and get a finished `.toon2d` document,
  optionally saved to `path`. This is the fastest way to draw a scene.
- `studio_2d_draw` — draw shapes onto one layer at one frame
  (`append` / `replace_strokes` / `replace_cel`, `hold` default 2).
  Shapes: `line{from,to}`, `polyline`/`polygon{points:[[x,y],...]}`,
  `rectangle{x,y,width,height}`, `ellipse{center,radius_x,radius_y}`,
  `circle{center,radius}` — each with optional `color` (outline),
  `fill` (true paint region under the outline, optional `shade` +
  `shade_offset` two-tone shadow; omit `color` for fill-only) and
  `line_width` (default 4). Colors also accept Glass Lung palette
  names (`teal-grey`, `sodium-amber`, `kai-hair`, …). For richer
  illustration, fills take `fill_gradient` (`{type:"linear",from,to,stops}`
  or `{type:"radial",center,radius,stops}` with `stops:[{offset,color}]`),
  shapes take `clip_polygon:[[x,y],...]` to mask fills and outlines,
  `smooth:true` bends polygon/polyline/stroke points into a Catmull-Rom
  curve, and `pressures:[0...1,...]` on a plain outline or polyline
  tapers ink width from thin to thick to thin (rendered as a ribbon with
  round caps in both export and preview). For painterly
  hand-drawn art, `stroke` shapes paint textured brush dabs:
  `{"type":"stroke","color":"ink","points":[[700,300,0.3],[960,260,0.9],
  [1220,320,0.4]],"brush":{"kind":"grease","size":16,"density":0.85}}`
  — points are `[x, y]` or `[x, y, pressure]`, brush kinds are `ink`,
  `grease` (grease pencil), `paint`, `airbrush`, `eraser` (destination-
  out in its cel), plus the anime set `gpen`, `brush_pen`,
  `soft_pencil`, `medium_pencil`, `rough_pencil`, `flat_marker`,
  `screentone_dots`, `screentone_lines`, `eraser_soft`, `eraser_hard`,
  with `size`/`density`/`hardness`/`opacity`/`taper`/`texture`/`spacing`/`seed`.
  Shapes may also carry `brush` for their outline.
- `studio_2d_add_text` (0.34.0) — render a styled title or caption with
  CoreText (font, size, fill, outline color/width, drop shadow, letter
  tracking, rotation, opacity) to a transparent PNG under `<scene>/generated/`
  and place it as a raster cel on a drawing layer (created if missing) at
  `frame`, held for `hold` frames. `x`/`y` default to centered; `parallax 0`
  keeps a title frame-locked during camera moves. Add several calls with
  different opacity to fade a title in or out.
- `studio_2d_add_layer`, `studio_2d_set_timing` — layers (drawing, cutout
  or `switch`), fps/frame range, and per-cel hold changes. Switch children
  use `parent` = the switch layer name; switch layers have no cels of their
  own.
- `studio_2d_set_switch` — key a switch layer: `child` (+ optional `frame`)
  shows one child alternative, `keys: [{frame, child}]` replaces the whole
  switch track, and `clear: true` returns to the first child. `studio_2d_get_state`
  lists each switch layer's `switch_children`, `switch_keys` and
  `switch_child_at_start`.
- `studio_2d_import_raster` — one image, or a `paths` sequence held on
  twos, into a layer.
- `studio_2d_add_mirror_lag` — a mirror layer showing the source
  layer's cel `delay_frames` later (default 3): the identical drawing
  and expression, only timing lags. Mirror layers cannot be drawn on.
- `studio_2d_export_celpack` — `.celpack` JSON manifest export.
- `studio_2d_import_video` — clip → PNG frames beside the `.toon2d` →
  cels on twos (AVFoundation; live and headless). Without `path`,
  returns the extraction plan only.
- `studio_2d_import_sheet` — production sheet → panel PNGs → cels on
  twos (configurable grid/margins/header). Without `path`, returns
  slicing geometry only.
- `studio_2d_set_camera` — camera keys
  `[{frame, center:[x,y], zoom, rotation, interpolation}]` plus
  `layer_parallax` multiplane factors.
- `studio_2d_set_look` — `look: "glass-lung" | "none" | {grain,
  gate_weave, halation, vignette, grade, saturation, contrast, seed}`.
- `studio_2d_shaders_get` / `studio_2d_shader_add` /
  `studio_2d_shader_update` / `studio_2d_shader_remove` /
  `studio_2d_shaders_clear` (0.35.0) — stackable 2D anime Metal shaders
  on the whole frame (`target: "frame"`, default) or a layer
  (`target: "layer"` + `layer`/`layer_id`). Kinds: `outline`,
  `posterize`, `bloom`, `chromatic_aberration`, `speed_lines`,
  `film_grain`, `halftone`; controls `enabled`, `strength`, `threshold`,
  `density`, `direction (-180...180)`, `color`, plus `move_to` to reorder.
  Stack order is application order (max 32 entries). They save in the
  `.toon2d` document, are undoable in the live app and apply in canvas
  preview, PNG renders and movie export. The Shaders window (Window ▸
  Shaders…) edits the same stacks with a live preview.
- `studio_2d_export_movie` — PNG sequence + H.264 MP4 with
  fills/camera/look and every audible audio track mixed to AAC
  (live and headless). Without `path`, returns the render plan plus
  audio track/clip/audible/missing/marker counts, master volume
  and normalize state.
- `studio_2d_audio_list` — tracks, clips (start/trim/duration/
  volume/pan/fades/loop/mute), markers, master/normalize/crossfade
  and peak-gain estimate.
- `studio_2d_audio_add_clip` — add a clip by track name/kind (or
  `track_id`; unknown names create a custom track unless
  `create_track: false`) with start/trim/duration/volume/pan/
  fades/loop/muted, optional `master_volume`/`normalize`.
- `studio_2d_audio_add_marker` — named cue marker at a frame.
- `studio_2d_build_scene` scenes may also carry `camera`, `look`, and
  per-layer `parallax`.

Worked example — the Glass Lung mirror scene in one `studio_2d_build_scene`
call (Kai dark-haired, reflection lagging 3 frames with the same
expression). A larger built-in example ships as
`samples/glass-lung-catwalk.toon2d` (awake Kai on the catwalk, duplicate
asleep below the glass floor, red 05:58 clock):

```json
{
  "confirm_discard": true,
  "path": "/Users/you/Developer/toon-renderer/samples/mirror.toon2d",
  "scene": {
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
}
```

Live control uses a Unix-domain socket under
`~/Library/Application Support/Toon Studio/MCP/`; the directory is restricted
to the current user, the socket is mode `0600`, and no network listener is
opened. Only one app instance can own the bridge at a time. This is local
process control, not remote access.

Notes:

- The window starts at the scene camera's position and direction, so the
  first view matches the PNG export.
- "Render Frame" and the `R` key write to `Renders/` in the studio folder
  (`~/Toon Studio/Renders` unless the app runs from a DMG-installed studio
  folder).
- The window uses the window's aspect ratio. The PNG uses the `--width` and
  `--height` aspect ratio (16:9 by default, like the film).
- To make "Render Frame" write 1920x1080, the app re-renders off-screen with
  the same camera and shaders. The window stays at its own size.

### Command line

```
ToonRenderer [options]                   Open the window
ToonRenderer --out <file.png> [options]  Render one frame to PNG and exit

--glb <path>          .glb file (default: samples/sakerton_state_a_set01.glb)
--out <path>          render one frame to this PNG, then exit
--frame <n>           frame number to show or render (default: 0)
--width <px>          export width (default: 1920, max 16384)
--height <px>         export height (default: 1080, max 16384)
--fps <n>             timeline frame rate (default: 24)
--start-frame <n>     first frame of the timeline (default: 0)
--end-frame <n>       last frame of the timeline (default: 23)
--style <name>        clay = Sakerton claymation look (default)
                      toon = cel shading + ink outlines
                      realistic = sun, sky and reflections
                      film = animated-feature look: soft lights,
                      rounded models, glow and lens blur
--step <1|2>          stop-motion hold in frames: 2 = on twos (12 fps),
                      1 = on ones for hero close-ups (default: 2)
--step-offset <n>     shift the hold pattern by n frames (default: 0)
--fstop <n>           lens f-stop for depth of field (default: 2.8)
--focus <meters>      focus distance (default: the camera target)
--no-dof              turn depth of field off
--no-animation        turn the built-in stop-motion idle motion off
-h, --help            show help
```

`swift run ToonRenderer -- --out ...` works too; put the options after `--`
so Swift does not read them.

## SAKERTON sample: State A on Set 01

`samples/sakerton_state_a_set01.glb` is the 3D clay sample for tests and
command-line rendering (`--glb ...`). It is not bundled in the DMG app, and a
normal app launch opens the 2D studio instead. It follows the film's
preproduction notes:

- **Sakerton State A:** husky–German Shepherd clay dog, metric scale
  (shoulder height about 0.56 m, nose-to-rump about 0.78 m), charcoal saddle
  (`MAT_Sakerton_Clay`, roughness 0.62), silver-grey flanks, warm tan
  eyebrows, cheeks and lower legs, cream chest, muzzle underside and paws,
  heterochromia (right eye warm amber, left eye pale ice-blue), upright left
  ear, floppy right ear, mustard scarf, leather collar with brass tag.
- **Set 01 Attic Violin Workshop:** about 5.5 x 4.5 x 3.4 m, walnut floor,
  plaster walls, timber rafters, skylight, workbench, stool, two hanging
  violins, iron stove with glow, rug, warm 2700K lamp glow.
- **Camera `CAM_Sakerton_Hero`:** 50 mm look (26 degree vertical FOV), 16:9,
  three-quarter hero view of the dog.
- **Stop-motion idle motion:** `StopMotionAnimator` gives Sakerton, Head,
  Tail, Ear.R and Scarf small procedural motions. With `--step 2` the pose
  holds for two frames (12 fps on the 24 fps timeline), like the Blender
  STEPPED F-curve modifier in the film.

The sample was generated on a Linux machine (no Blender there) by
`tools/generate_sakerton_sample_glb.py`. `blender/make_sakerton_sample_scene.py`
rebuilds the same scene inside Blender with the film's `MAT_Sakerton_Clay`
(Wave rings scale 42, Noise scale 18, bump strength 0.14, subsurface weight
0.12, scale 0.004, specular IOR level 0.35) and lets Blender's exporter write
the `.glb`:

```sh
/Applications/Blender.app/Contents/MacOS/Blender --background --factory-startup \
    --python blender/make_sakerton_sample_scene.py -- --out samples/sakerton_state_a_set01_blender.glb
swift run ToonRenderer --glb samples/sakerton_state_a_set01_blender.glb
```

## Blender bridge

The renderer reads **glTF 2.0 binary (`.glb`)** written by Blender's own
exporter.

In Blender:

1. Model or sculpt your scene (metric scale, +Y up on export).
2. Set a material base color and roughness on each object (Principled BSDF
   "Base Color" and "Roughness"). For clay, use roughness around 0.62. For
   lamps and windows, set an emission color.
3. Add a camera if you want a specific shot (optional).
4. File -> Export -> glTF 2.0, format **glTF Binary (.glb)**. Keep "+Y Up"
   on (the default). Cameras: include them.
5. Load it:

   ```sh
   swift run ToonRenderer --glb /path/to/your_scene.glb
   ```

What the loader reads today: meshes (positions, normals, triangles, u8/u16/u32
indices), node hierarchy with matrix or translation/rotation/scale, material
base color, roughness (`roughnessFactor`) and emissive color
(`emissiveFactor`), skin joints and weights, inverse bind matrices, and the
first perspective camera. It computes normals if a mesh has none. Not yet:
textures, animation clips, morph targets, multiple buffers, or lights from the
file. Rigged characters can be posed and their poses captured in the editor;
animation clips authored in Blender are not imported. Static props can be
given an auto-weighted starter rig in the Scene tab, where bones can be added,
removed, renamed, reparented and edited; rest-pose edits recalculate weights.
This does not yet include manual weight painting, rest-hierarchy editing for
Blender-imported rigs, or GLB export.

### Rebuild the toon sample with Blender

`samples/toon_sample.glb` is the original toon sample (coral character, teal
hat, rocks, blue sky). It was generated by `tools/generate_sample_glb.py`.
`blender/make_sample_scene.py` builds the same scene inside Blender:

```sh
/Applications/Blender.app/Contents/MacOS/Blender --background --factory-startup \
    --python blender/make_sample_scene.py -- --out samples/toon_sample_blender.glb
swift run ToonRenderer --glb samples/toon_sample_blender.glb --style toon
```

## Animation and timeline

- Frames are integers. Scene time is always `frame / fps` (default 24 fps).
- The timeline runs from `--start-frame` to `--end-frame` (default 0..23) and
  loops. Playback only moves to a new frame when a whole frame has elapsed,
  so it does not drift.
- **Stop-motion stepping:** `Timeline.steppedFrame(forFrame:)` maps a
  timeline frame to the held pose frame. Step Size 2 gives 0,1 -> 0; 2,3 -> 2
  (12 fps on a 24 fps timeline). Step Size 1 is on ones (24 fps) for hero
  close-ups. `--step-offset` shifts the hold pattern, like the film's
  `frame_offset` for Arthur.
- Rendering a frame never depends on wall-clock time. The same scene, camera,
  and frame give the same image.
- The editor supports keyframes for object transforms, camera transforms and
  FOV, light color and intensity, and captured character joint poses. Keys and
  poses are stored in the `.toonscene` file and support Constant/Hold, Linear
  and Ease interpolation. The built-in stop-motion animator also moves the
  named Sakerton nodes with a pure function of stepped time. Blender-authored
  glTF animation clips are not imported.

## Lighting editor

The **Lighting** tab exposes clay environment sky/ground colors, ambient fill,
and shadow strength/softness. In the **Scene** tab, select a light to set its
enabled state, color, intensity, position (point) or direction (directional),
and active key role. Up to four point lights affect every render style; the
active directional light drives toon shading, the clay key and the realistic
sun. Soft shadows apply to the clay, realistic and film styles.

## The film look (0.46.0)

Pick **Film (animated feature)** in the Clay Look tab, `--style film`, or
`"style": "film"` in `studio_set_render_settings`. New 3D productions and
`.glb` files opened or imported as a new scene or shot in the app or by the AI
tools start in it; saved scenes keep the style they were saved with, and the
command line still starts in clay.

- **Lights:** a large warm key, a cool fill, a rim from behind and light from
  the whole room, all with soft shadows. Shadows are sharp where things touch
  and softer farther away. The key follows the active directional light.
- **Surfaces:** red light spreads under skin and wax (Subsurface), rough
  surfaces catch light at their edges, and shiny ones reflect the softboxes.
- **Models:** low-polygon parts that are shaded smooth are drawn round. Flat
  faces, hard edges and faceted models keep their shape. The file is not
  changed.
- **Camera:** smooth edges, lens blur that keeps the subject clean, glow around
  very bright things, and a film color curve.
- **Quality:** PNG and movie frames average 16 passes (about 0.6 seconds for a
  1920x1080 frame on an M2). The viewport uses one pass while you work and
  redraws sharper when it rests.

It uses these Lighting and Clay Look fields: sky, ground and ambient, Shadow
Strength and Softness (a higher softness makes the key larger), Subsurface,
Specular, Exposure, Warm Tint, Vignette and DOF Radius. Fingerprints and tool
marks belong to clay only.

What it cannot do: it does not trace every bounce of light as a film studio's
renderer does over hours per frame, so there are no true mirror reflections of
other objects, glass, or colored light bouncing from one object to another.
Hair and cloth fibers are not simulated. And a render shows the model it is
given: appealing characters still need good modeling, textures and rigs.

## Textures, snow, water and the realistic look

The style tab picks the look and edits the materials:

- **Realistic** lights the scene with the Kestrel engine's shaders: metal and
  rough surfaces, a sky with moving clouds, and a filmic finish. The active
  directional light is the sun, so turning it changes the time of day.
- **Texture** puts one of 78 ground, rock, building, nature and fabric
  textures on a material in any style. They need no UV map. Imported models
  keep their own pictures until you pick something else.
- **Effect** adds snow on the parts that face up, or turns a surface into
  moving water.

The textures live in `library/textures`; `LICENCE.md` there names every source.

## Episode projects

The core `.toonproj` format stores an ordered list of shots, with each shot's
complete editable scene document embedded in the project. Use **File → New
Project from Current Scene…** or **Open Project…**; **Save** and **Save As…**
work with the active project. The **Project** menu imports a `.toonscene` or
`.glb` as a shot, adds the current scene as a shot, renames/duplicates/deletes
shots, and navigates to the previous or next shot.

Saving copies each shot's source and imported `.glb` files into an `Assets/`
folder next to the `.toonproj`; keep the project file and that folder together
when moving or backing up an episode. Scene state is embedded and project saves
are atomic. Shot order is insertion order; a visual shot browser, drag
reordering, and copying shots between projects are not implemented yet.

Use **Render → Render Current Shot Range…** for the active shot, or
**Render → Render All Project Shots…** for the episode. PNG frames render
serially in the background with progress and cancellation. Each run writes to
a new `Renders/renders-<id>/` folder in the studio folder, with frames grouped
under `shot_01/`, `shot_02/`, and so on. Cancelling leaves completed frames in that folder; the
queue does not yet resume an earlier run.

## Movie assembly

Open an episode project and choose **Project → Movie Assembly…**. The cut list
starts with every project shot in order. Add or remove clips, move them up or
down, set inclusive in/out frames, and choose the output frame rate. Add one
or more audio files, then set each clip's timeline start frame and volume.
Export renders the edited shot ranges from their source scenes and writes an
H.264 QuickTime `.mov`; it does not depend on a prior PNG render queue. Audio
files are copied into the project's `Assets/movie-audio/` folder when the
project is saved.

Use **Preview** to render a temporary, low-resolution movie (maximum dimension
960 pixels, up to 3,600 frames) with the current cut and audio. It opens in a
player with play, pause, and scrubbing controls. Editing the timeline closes
the old preview; preview again to refresh it. The temporary preview is removed
when its player closes. Export longer cuts with **Export Movie**.

The current editor uses hard cuts, has no audio fades, and limits a movie to
1,000,000 output frames. Full exports use the first movie shot's resolution
(rounding odd dimensions up for H.264).

## Render sequences

The queue renders each shot's inclusive start-to-end frame range using its
timeline stepping, keyframes, camera, render settings, rig poses, and enabled
procedural stop-motion motion. It reuses the Metal renderer for each shot and
updates progress after every saved PNG. A failure is reported with the shot
name and error, and leaves completed frames available. Video encoding, audio,
and resume are not part of this sequence-queue workflow. Use Movie Assembly
to render project shots and encode a finished video with audio.

## Project layout

```
Package.swift                    Swift package: ToonCore, ToonMetal, ToonRenderer
Sources/
  ToonCore/                      Pure Swift, no Metal. Tested on Linux and macOS.
    Math.swift                   Vec3, Vec4, Quaternion, Mat4 (column-major, orthographic)
    Scene.swift                  materials (roughness, emissive), meshes, instances, camera
    GLBLoader.swift              .glb container + glTF scene reader
    ProjectDocument.swift        episode shots + persisted movie cut/audio timeline
    Timeline.swift               frame-accurate timeline + stop-motion stepping
    StopMotion.swift             procedural stop-motion idle motion for Sakerton nodes
    SurfaceSmoothing.swift       rounds low-polygon models for the film look
    Style.swift                  RenderStyle (clay/toon/realistic/film), ClayStyle, ToonStyle, RenderSettings
    OrbitCamera.swift            orbit camera, focus distance, f-stop
    CLIOptions.swift             command-line parsing
  ToonMetal/                     macOS only
    Shaders.swift                Metal shader source (clay, toon, outline, shadow, post/DoF)
    FilmShaders.swift, FilmLook.swift  the film look: shader source, lights and targets
    MetalRenderer.swift          pipelines, shadow map, off-screen targets, draw encoding
    FrameExporter.swift          off-screen render + PNG writer
    MovieExporter.swift           AVFoundation H.264 and audio-mix exporter
  ToonRenderer/                  macOS only: app + CLI entry point
    main.swift                   CLI parsing, frame export mode, window mode
    AppDelegate.swift            window, controls, timeline playback, MTKView drawing
    MovieAssemblyWindow.swift     cut list, trims, audio tracks and movie export UI
    MovieFrameRenderer.swift      renders selected project cuts for movie export
    RenderView.swift             MTKView subclass with orbit/zoom mouse input
Tests/ToonCoreTests/             XCTest: core, studio workflow, project persistence and .glb loading
blender/make_sakerton_sample_scene.py  builds the Sakerton sample in Blender and exports .glb
blender/make_sample_scene.py           builds the toon sample in Blender and exports .glb
tools/generate_sakerton_sample_glb.py  writes samples/sakerton_state_a_set01.glb without Blender
tools/generate_sample_glb.py           writes samples/toon_sample.glb without Blender
samples/sakerton_state_a_set01.glb     3D clay sample for tests/CLI (not bundled in the DMG app)
samples/toon_sample.glb                original toon sample scene
dist/                                  DMG output from scripts/build_dmg.sh (ignored by git)
out/                                   CLI --out default frames (created on demand, ignored by git)
```

On Linux, `Package.swift` builds only `ToonCore` and its tests. `ToonMetal`
and `ToonRenderer` are added on macOS only, because they need Metal, AppKit,
and MetalKit.

## How the clay look works

- **Clay surface:** each material's glTF roughness (0.62 for
  `MAT_Sakerton_Clay`) drives a soft wrapped diffuse term, a broad low sheen
  and a warm subsurface scatter (`subsurfaceWeight` 0.12). There is no hard
  specular highlight.
- **Hand-sculpted bump:** the fragment shader builds a height field from
  fingerprint rings (`fingerprintScale` 42, like the film's Wave rings) and
  tool-mark fbm noise (`toolMarkScale` 18, like the film's Noise), then
  perturbs the normal with its gradient (`bumpStrength` 0.14).
- **Warm film lighting:** a warm 2700K key light (`keyColor`), cool dusk sky
  fill from above, warm bounce from below, exposure, a warm tint, a slight
  contrast lift and a vignette.
- **Soft shadows:** a 2048x2048 depth map is rendered from the key light with
  an orthographic matrix fitted to the scene bounds. The clay shader samples
  it with 3x3 PCF and a bias (`shadowStrength` 0.72, `shadowSoftness` 2.0).
- **Depth of field:** the clay shader writes a circle of confusion into the
  alpha channel (from view depth, focus distance and f-stop). A full-screen
  post pass blurs with a 16-tap disc kernel scaled by that value. Focus
  defaults to the camera target; `--focus` sets it in meters.
- **Color:** glTF base colors are linear. The clay shader encodes to sRGB at
  the end, so the window and the PNG match.

## How the toon look works (`--style toon`)

- **Cel shading:** the fragment shader takes `N dot L` and snaps it to three
  flat bands (shadow 0.42, mid 0.68, light 1.0). Colors are multiplied by the
  band, so each surface shows two or three flat patches.
- **Rim light:** surfaces turned away from the camera get a hard-stepped warm
  rim, controlled by `rimStrength` and `rimPower` in `ToonStyle`.
- **Outlines:** inverted hull. Back faces are drawn first, pushed out along
  the normal by `outlineWidth` (world units, default 0.018), in dark ink.
  Then the lit front faces are drawn on top. `ToonStyle` holds these values.
- **One key light:** a directional light from the upper front-left
  (`lightDirection`). No shadows in toon mode.
- **Color:** glTF base colors are linear. The shader encodes to sRGB at the
  end, so the window and the PNG match.

Tuning tips: all look values live in `ClayStyle` and `ToonStyle` in
`Sources/ToonCore/Style.swift`. Outline width is in world units, not pixels.

## Testing

On any machine with Swift (Linux or Mac):

```sh
swift test
```

The cross-platform `ToonCore` target has 366 tests; macOS adds 3 MCP tests,
6 Metal tests and 2 bridge tests (377 total). They cover:

- `MathTests`: vector math, quaternion rotation, matrix order, 4x4 inverse,
  normal matrix with non-uniform scale, look-at, perspective and orthographic
  depth 0..1.
- `GLBLoaderTests`: parses a synthetic `.glb` (triangle, transform, material
  roughness/emissive, camera), computes missing normals, checks error cases,
  loads the bundled `samples/toon_sample.glb` and
  `samples/sakerton_state_a_set01.glb` and validates every primitive, normal,
  material, instance, heterochromia, scale and camera framing.
- `TimelineTests`: 24 fps timing, frame stepping, whole-frame playback, loop
  wrap, pause/play, invalid time values, on-twos stepping, step offset,
  on-ones hero mode.
- `StopMotionTests`: named nodes move, the set stays still, same time gives
  the same pose, on-twos holds the pose for two frames, disabled animator.
- `StyleTests`: clay defaults follow `MAT_Sakerton_Clay`, toon style is kept
  as a switchable mode, light direction is normalized.
- `OrbitCameraTests`: orbit/zoom limits, exact match between the scene camera
  and the starting orbit camera, default framing, focus distance and f-stop.
- `CLIOptionsTests`: defaults, style/step/fstop/focus options, render mode,
  help, invalid and missing values.
- `KeyframeTests`, `RiggingTests`, `SceneDocumentTests` and
  `StudioWorkflowTests`: key evaluation, skeletal pose/skinning, document
  persistence and validation, editor workflows, asset import, and viewport
  picking/drag math.
- `ProjectDocumentTests`: ordered shot persistence, duplicate/remove
  operations, movie shot order and trims, audio asset packaging, relative
  geometry resolution and invalid project rejection.
- `MovieRenderLimitsTests`: preview and full-export frame limits (3,600 preview
  frames, 1,000,000 full frames) and output sizing (960 px preview limit, even
  dimensions, no upscaling).
- `TwoDAnimationTests`: the cel animation template, held cel exposure,
  duplicate/delete cel, hold length changes that move later cels or the
  document end frame without pushing other layers out of range, all-or-nothing
  and bounded timing updates, unsorted cel edge cases, cutout parent-child
  transforms and inverse point mapping, constant/linear/ease key interpolation,
  `.toon2d` save/load round trip, layer removal, frame range checks and
  validation of cyclic or missing parents.
- `TwoDSwitchTests`: switch layers (child alternatives, keyed selection and
  hold, parent/hidden visibility, no drawing or cels on the switch itself,
  removal stripping keys, timing and validation, save/load, `.celpack`,
  scene builder `switch_keys` and `studio_2d_set_switch`), plus lip-sync
  loudness levels and on-twos key selection. `TwoDSwitchRenderTests` (macOS)
  renders a switch layer offscreen and checks that only the keyed child is
  drawn.
- `StudioMCPBridgeTests` and `HeadlessStudioExecutorTests` (macOS): Unix-socket
  request/response and owner locking, headless project creation safeguards,
  and document replacement confirmation.
- `MovieExporterTests` and `MovieFrameRendererTests` (macOS): valid H.264
  QuickTime output, audio-track muxing, renderer rejection over the 3,600-frame
  preview and 1,000,000-frame export caps, and a real preview render that
  writes a 960×540 PNG from a 1280×720 shot.

On the target MacBook Air M2, run these manual smoke checks (automated tests
and builds do not verify runtime shader compilation or sustained performance):

1. `swift test` passes.
2. `swift run ToonRenderer` opens the 2D studio window (Untitled 2D
   Animation). `swift run ToonRenderer --glb samples/sakerton_state_a_set01.glb`
   opens the 3D clay sample showing Sakerton (charcoal clay dog with mustard
   scarf) in the attic workshop, with warm light, soft shadows, matte clay
   surfaces and a blurred background.
3. Drag and scroll: the view orbits and zooms smoothly. "Reset View" returns
   to the hero camera.
4. Space plays/pauses; the frame counter advances and loops 1..24 at 24 fps,
   and the pose changes on twos (12 fps).
5. Click "Render Frame". `Renders/frame_0000.png` appears in the studio folder
   (`~/Toon Studio` or the DMG-installed studio folder). Open it: it should
   match the window (16:9 framing, 1920x1080, same colors).
6. Render a short shot range and verify the numbered PNGs appear under the
   reported `Renders/renders-<id>/shot_01/` folder. Cancel a longer range and
   check that completed frames remain on disk.
7. Run the command line exports above and open the PNGs.
8. `swift run ToonRenderer --glb samples/toon_sample.glb --style toon` shows
   the old cel + outline look.
9. Open **Project → Movie Assembly…**, reorder and trim shots, add a short
    audio clip, press **Preview**, and verify playback and scrubbing before
    exporting a `.mov`. Check image, audio placement, and duration in QuickTime
    Player.
10. Click **New Project**, choose **2D Production**, and check that the 3D
    window disappears. Check the **Background** and **Character** layers on the
    exposure sheet, draw a stroke on **Character** at frame 0, move to frame 4,
    draw another stroke, use **Duplicate Cel**, **Delete Cel**, **Hold −** /
    **Hold +**, Cmd+Z / Cmd+Shift+Z, and the onion-skin colors and playback. In
    the sheet, double-click a held cell to add a cel, drag a cel bar to change
    its hold, right-click for add/duplicate/delete/hold options, press Delete
    on a selected cel, and add more than six layers to check that the sheet
    scrolls. Press the **Add Switch Layer** icon, draw different marks on its Closed/Half/Open
    children, use the **Switch** popup and **Key Switch** to change which child
    shows at different frames, and right-click the switch row to Show a child
    or remove a key. Try **Lip Sync…** with a short voice clip. Change **FPS**,
    **End** and press **Apply Timing**. Save the
    `.toon2d` file, then reopen it. Click **New Project** in the 2D window, choose **3D Production**,
    and check that the 2D window closes, the 3D window returns, the title shows
    **Untitled 3D Production — Shot 01**, and Save asks for a `.toonproj` path.
11. Optional: run the Blender script and load the exported `.glb`.
12. For MCP, run a client with the live app open, then try `studio_get_state`
    and `studio_list_shots`; or launch the server with `--headless` and
    inspect its state with `studio_get_state`. For 2D, call
    `studio_2d_build_scene` with the Glass Lung mirror example above (live:
    the 2D window should open showing the drawn scene; scrub frames and
    check the Mirror layer lags Kai by 3 frames), then
    `studio_2d_open` on `samples/glass-lung-catwalk.toon2d` (it should
    open with the Glass Lung look on; scrub frames 0→47 and check the
    slow push-in, background parallax, grain and vignette). Repeat with
    `samples/glass-lung-approaching-shadow.toon2d`,
    `samples/glass-lung-inspection.toon2d`,
    `samples/glass-lung-escape-attempt.toon2d`,
    `samples/glass-lung-stairwell-flight.toon2d`,
    `samples/glass-lung-lower-hatch.toon2d`, and
    `samples/glass-lung-utility-crawl.toon2d`: each should open with the
    look on, Kai dark-haired in his olive jacket, drawings changing on
    twos, and the camera move/parallax playing across frames 0→47.
13. Look pipeline: in the 2D window, **Import ▾ → Video…** one of the
    generated Glass Lung clips onto a layer and check cels land on twos
    with PNGs beside the `.toon2d`; **Import ▾ → Sheet…** a production sheet
    and check 12 panels in reading order; toggle **Glass Lung Look**;
    **Export ▾ → Movie…** and play the MP4 (silent) plus spot-check the
    `-frames` PNGs for halation/grain. Repeat import/export headless
    via MCP (`studio_2d_import_video`, `studio_2d_export_movie` with
    paths) — both should really extract/render, not just plan.
14. Drawing tools: pick **Grease (G)**, draw over an imported clip frame
    and check the grainy textured line, brush cursor circle, and
    Size/Density/Hardness sliders changing the stroke; **Paint (P)** at
    size ~80 should build up opaque color, **Airbrush (A)** a soft
    spray; **Eraser (E)** should erase only this cel's paint (layers
    below intact), **Option+Eraser** should delete whole strokes;
    **Fill (F)** recolors a fill / paints the background, **Picker (I)**
    and the palette swatches set the color; `[`/`]` resize; a tablet
    pen (if available) varies width with pressure. Export a movie and
    check brush strokes match the canvas.
15. Cel scenes + Help: click **Help** at the top of the main window and
    of the 2D window — the guide window should open scrollable at the
    top (also Help ▸ Toon Studio Guide). Then open
    `samples/glass-lung-catwalk-cels.toon2d`: painterly cels should fill
    the stage, Play should run vent → climb → crawl → discovery with
    holds and a slow push-in on the discovery, look on. Scrub the
    exposure sheet, drag a cel bar to retime, paint on the
    **Paint / fixes** layer, and **Export ▾ → Movie…**. Repeat open/play
    for the Sheet 10/11/12 cel scenes.
16. Interface redesign (0.7.0): launch — both windows should be dark
    charcoal with amber accents, grouped icon toolbars in panel bars,
    and **Help** at the top right. Main window: hover toolbar buttons
    (they should lighten), toggle the camera-view button (amber when
    on), Play should be amber and swap to Pause. 2D window: sidebar
    cards (Layers / Switch Layer / Layer Transform / Drawing Tools /
    Palette) scroll; drag the dividers to resize the sidebar and
    timeline; the timeline and exposure sheet stay inside the screen.
    The active drawing tool is solid amber, palette swatches get an
    amber ring when picked, sliders have amber tracks, transport Play
    is amber, exposure-sheet playhead/cel bars are amber. Resize both
    windows to minimum — nothing should overlap or clip; sidebar
    scrolls instead of squashing.
17. Glass Lung template (0.8.0): **New Project → 2D Anime Project…**
    (also File ▸ New 2D Anime Project…, Cmd+Option+N; **Template**
    button in the 2D window; Help ▸ Glass Lung Template) opens the
    template window — episode overview, scene list with status chips,
    9-step workflow, character locks, palette swatches; it scrolls and
    text wraps on resize. **Open Scene** on Catwalk Discovery loads the
    cel scene into the 2D window and Play runs it; **Start from
    Template** creates a 1920×1080/24 fps scene with Background / Cels /
    Paint-fixes layers and the Glass Lung Look on (amber toggle).
    Unsaved work prompts before either replaces the open document.
18. Icon-only toolbars (0.8.2): both windows' toolbars and transport bars
    show icons only (no text labels); hovering any icon shows a label
    naming the action. 2D: New Project is the amber square, Import/Export
    are tray icons with a chevron, Template (sparkles) and Help (?) sit
    top-right, Glass Lung Look is solid amber while on, Hold readout and
    Lag field remain. Main window: transform-mode segments are icons with
    per-segment tooltips. Sidebar cards still show text labels.
19. Template course + cel clips + hover labels (0.10.0): hover any
    toolbar icon — a themed label appears after ~0.35s naming the button
    (also drawing tools and palette swatches); it hides on exit/click and
    never blocks clicking. **New Project → 2D Anime Project…** opens the
    template: all 7 finished clips show "cel version in studio" with
    **Open Scene** (e.g. Cold Open plays 60 extracted cels over 15s),
    Sheet 13 is cel-complete, and the 12-lesson beginner course has
    checkboxes (tick one, close/reopen — progress persists) and
    **Open example** buttons. **Assemble Episode…** renders 14 scenes in
    story order to one MP4 (~2:15, silent). In a scene, **Import ▾ →
    Audio…** attaches a soundtrack and **Export ▾ → Movie…** mixes it in.
20. AI Copilot (0.11.0): open a cel scene, click the Copilot icon
    (sparkles stack, top of the 2D window; hover names it). Describe a
    beat, pick Key cels / Kai / Glass Lung style, **Prepare Request** —
    Finder reveals `copilot-requests/<timestamp>/` with `brief.md`
    (locks, palette, no-text rule), `request.json`, `references/`,
    `results/`. Drop two images named `cel_001.jpg`, `cel_002.jpg`
    into `results/`, then **Import Results…** on the package: cels land
    on the Cels layer on twos at the target frame and Play runs them.
    With the playhead between two raster cels, **Blend Inbetween**
    inserts a crossfade cel splitting the hold; **Palette Cleanup**
    adds a Cleanup layer version of the current cel (original
    untouched); **Director Check** lists notes (try it on a scene with
    the look off). From Muse, `studio_2d_copilot_list_requests`
    shows the pending request and `studio_2d_copilot_fulfill` imports
    results headless/live.
21. Pro animation (0.12.0): draw a closed grease-pencil blob, Fill (F)
    inside it — region fills under the lines; leave a small gap in the
    outline and fill again — still contained. Sculpt (S) drag bends the
    outline (Shift+S smooths, Option+S pinches; Cmd+Z once undoes the
    whole drag). Smudge (M) drag smears the fill edge. Select a layer,
    Set Transform Key at frame 0 (Ease Out), move playhead +24 frames,
    change Position X, Set Transform Key — motion path shows on canvas
    and Play eases out. Add FX Layer → Rain: rain falls over the scene;
    Effects card Amount/Speed change it live, Key Amount at two frames
    fades it; Export ▾ Movie… shows the same rain/fill/smudge in the MP4.
22. No limits + performance (0.14.0): open a cel scene (e.g. Sheet 10),
    Sculpt (S) drag across Kai — the imported cel itself bends (Shift+S
    smooths the bend, Cmd+Z undoes). Fill (F) inside a shape on a raster
    cel — fills at full resolution. Smudge (M) several strokes, save,
    check the .toon2d size stays sane; Effects card Merge Paint flattens.
    Add FX Glow above a bright scene — bright areas bloom (Amount/Speed
    live); add Shadow Wipe, set Wipe Cycle 48, then Key Wipe Position at
    two frames — edge follows keys. Performance card shows 8 cores /
    16 GB; Export ▾ Movie… a scene and watch Activity Monitor use all
    cores; Play scrubs smoothly after a second of pre-render. About
    shows the performance summary.
23. Export safety (0.17.1): export a long scene (or Assemble Episode)
    and watch memory in Activity Monitor — it should stay bounded
    (frames stream in batches) instead of climbing per frame. Export
    over an existing MP4, then cancel/fail an overwrite (e.g. detach
    the soundtrack file first is not a failure — instead export to a
    folder you then make read-only mid-export, or simply trust the
    unit tests) and confirm the previous movie still plays. Import a
    video/sheet into a brand-new unsaved scene, save it somewhere
    outside the studio folder, and confirm a `<scene>-assets/` folder
    appears beside the .toon2d with the cels inside and the scene
    reopens with art intact after moving both. Attach a soundtrack,
    export via MCP `studio_2d_export_movie`, and confirm the response
    says `has_audio: true` with the soundtrack name.
24. Sheet 16 cel scene (0.19.0): open
    `samples/glass-lung-sheet16-cels.toon2d` — Kai (dark hair, olive
    jacket) grips the first rung, climbs, looks to the grate, pushes
    through the hatch and scans half-out over 116 frames with a slow
    push-in on the final hold, Glass Lung look on, Paint / fixes layer
    on top. In the template window The Vertical Climb shows "Cel
    artwork complete" with **Open Scene**, and **Assemble Episode…**
    now renders 15 scenes in story order.

24. Tutorial coverage (0.20.0): open the Glass Lung template — the
    course shows 20 lessons with modules, Try-it checklists, covered
    features and Open example/practice buttons; the Feature coverage
    section reads 100% (copilot/MCP marked not in tutorial) and its
    Lesson buttons scroll to the lesson. Open each tutorial practice
    scene (drawing tools, cutout rig, switch/lip-sync, mirror lag, FX
    layers, camera/parallax) and Play it; tick a new lesson, close and
    reopen — progress persists.
25. Sheets 11/12 completed + Sheet 17 cel scene (0.21.0): open
    `samples/glass-lung-sheet11-cels.toon2d` — the masked guard raises
    his flashlight, leans in to inspect the glass, radios and leaves
    over 116 frames (8 cels now, push-in across the inspection);
    `samples/glass-lung-sheet12-cels.toon2d` — Kai strains on the
    latch, the door cracks open and he slips through over 116 frames
    with a push-in on the final hold; and
    `samples/glass-lung-sheet17-cels.toon2d` — Kai emerges from the
    hatch, closes it, low-crawls the mezzanine corridor and peers
    through the louvers over 116 frames with a slow push-in on the
    louver close-up. All three: Glass Lung look on, Paint / fixes
    layer on top. In the template window The Inspection, The Escape
    Attempt and The Upper Mezzanine all show "Cel artwork complete"
    with **Open Scene**, and **Assemble Episode…** now renders 16
    scenes in story order.
26. Sheet 18 cel scene (0.22.0): open
    `samples/glass-lung-sheet18-cels.toon2d` — Kai peers through the
    rusty louvers into the control room, duplicate monitors show him
    asleep in Hab-Unit beds, the SUBJECT 404B - ITERATION 14 readout,
    operators react to the red anomaly alarm, Kai listens with breath
    fog, and a final ping snaps his eyes wide over 116 frames (8 cels,
    push-in on the final hold; Glass Lung look on, Paint / fixes layer
    on top). In the template window Peering Through the Louvers shows
    "Cel artwork complete" with **Open Scene**, and **Assemble
    Episode…** now renders 17 scenes in story order.

27. Audio batch (0.23.0): open a cel scene — the audio strip sits
    under the exposure sheet with Dialogue/Music/SFX/Ambience rows
    and aligned playheads; check the layout at minimum window size.
    Add a music file (**+ clip** / Import ▾ → Audio…): waveform
    draws, drag moves it, edge-drag trims, **K** splits at the
    playhead, header M/S/volume work. Press Play mid-scene: mix
    starts at the playhead in sync; loop wrap restarts it; scrub
    the sheet/strip and hear snippets. Press **Record**: macOS asks
    for microphone permission on first use (deny once and check the
    guidance, then allow in System Settings); with count-in on,
    speak a line — level meter moves, Stop drops the take on
    Dialogue at the start frame and `<scene>-assets/voiceover-*.wav`
    appears after save. Add markers (M, strip focused), jump with
    Shift+←/→. Select the dialogue clip, **Lip Sync…** on a
    five-child switch: preview counts change with sensitivity,
    Apply keys on twos, Cmd+Z undoes in one step. **Export ▾ →
    Movie…** and listen: volume/pan/fades/loop match the panel;
    **Export ▾ → WAV Mixdown…** reports peak/clipping. **Assemble
    Episode…**: toggle crossfade/master/normalize and listen across
    a cut for dips, level and sync. Reopen an old scene with a
    soundtrack: it arrives as a Music clip.

28. AI Horde image generation (0.24.0): open a cel scene, click the
    Copilot icon, type `generate image: a foggy harbor at dusk`, and
    click **Generate Image**. Status shows Submitting, then queue
    position / wait time (the free anonymous queue can take minutes;
    **Cancel** stops cleanly and sends DELETE). On success the preview
    appears, `<scene folder>/generated/<timestamp>_a-foggy-harbor-at-dusk.png`
    exists, and a Generated layer holds the centered raster cel at the
    playhead. Change Endpoint/Model/Width/Height/Steps in the card
    (sizes snap to multiples of 64) and reopen the panel to confirm
    they persist; paste a registered key to test shorter queues. From
    MCP: `studio_2d_copilot_generate_image` with prompt (optional
    endpoint/model/width/height/steps arguments; key from
    AIHORDE_API_KEY env or Keychain).

    makemeshes 3D model generation (0.36.0): in the Copilot panel's
    **Generate 3D model (makemeshes)** card, type a prompt and click
    **Generate Model** (defaults: 100k faces, 2048 textures). Status
    shows queue/running progress with elapsed time; **Cancel** stops
    polling. On success the preview appears, the GLB and preview PNG save
    under `<scene folder>/generated/`, and **Place in 3D Scene** opens
    the model in Toon Studio's 3D window (a 3D scene with the model is
    added directly). The API key is kept in the macOS Keychain and can
    be entered or replaced in the card. From MCP:
    `studio_copilot_generate_mesh` with prompt (optional faces,
    texture_size, detail, endpoint, timeout_seconds).

29. Audio effects suite (0.25.0): open the audio practice scene
    (Lesson 22) — Dialogue Clean on Dialogue, Music Bed + ducking +
    volume automation on Music, Concrete Hall on Ambience, master
    glue/limiter, YouTube mastering. Record a line with room tone
    before it: park the playhead on the quiet part, **Capture Noise
    Print at Playhead**, Play and tune Strength; toggle **Spectral
    view** and watch hiss drop. Apply **Radio Guard** to a guard
    line, **Concrete Hall** to ambience; bypass each effect to A/B;
    reorder and remove effects; check the Audio Effects card layout
    at minimum window size. Add Volume/Pan keys on Music at two
    frames and Play — curves draw over the strip and the bed dips
    under dialogue. Try Clip Speed 0.8x (pitch held) and Clip Pitch
    -4 st (duration held). Set Punch In/Out around a line, enable
    Loop Record, record three takes (each pass restarts), Stop,
    then Comp From Playhead with the best take and Play the comp.
    Export WAV + Movie: loudness report shows LUFS/true peak near
    -14 LUFS; Assemble Episode with YouTube mastering and listen
    across cuts. Confirm preview matches export (reverb tail across
    a chunk boundary, delay repeats).

30. Visual feedback loop (0.26.0): Export ▾ → Contact Sheet
    Preview… and read the labelled drawings; Export ▾ → Layer
    Passes… into a folder and confirm transparent PNGs per layer
    (character pass alpha, background pass opaque). Import ▾ →
    Production Reference… a Kai sheet tagged `kai`, prepare a
    Copilot request, and check the lock + reference land in
    brief.md/references/. Mask a layer by another layer's alpha
    (MCP `studio_2d_set_layer_mask`) and compare canvas, preview
    and movie export. Director Check names continuity warnings
    with frame numbers. From MCP: `studio_2d_render_preview`
    returns image content (inspect → revise → re-render),
    `studio_2d_continuity_check`, `studio_2d_render_passes`,
    `studio_2d_references_list/add`. Keys: unset env keys and
    confirm generation uses the saved local key (or legacy Keychain
    key); pass api_key once and confirm the deprecation warning
    (key never echoed).

31. Sheet 19 cel scene (0.27.0): open
    `samples/glass-lung-sheet19-cels.toon2d` — Kai freezes behind the
    louvers listening, a technician calls to check feed fourteen, a
    CRT flashes SUBJECT 404B: STATUS UNVERIFIED, Mara enters and
    orders security to check access hatch 404-SUB ("we have a sync
    break"), a sweat drop falls, the tracking screen pinpoints
    GRID 26-E, and Kai pulls back from terror to desperate resolve
    over 116 frames (8 cels, push-in on the final hold; Glass Lung
    look on, Paint / fixes layer on top). In the template window
    The Overheard Command shows "Cel artwork complete" with
    **Open Scene**, and **Assemble Episode…** now renders 18 scenes
    in story order.

32. Keyed AI Horde defaults and check-first updates (0.28.0): open the
    Copilot panel; it shows the saved key loaded from
    `~/Library/Application Support/Toon Studio/aihorde.json` and defaults to
    1024×576, 4 steps, Flux schnell. Generate Image should submit with the
    saved key; if a larger request is refused, the log/result shows the
    fallback to 512×512 and the PNG still imports. Clear the key field and
    close/reopen: the panel returns to anonymous 512×512; paste the key
    again to restore 1024×576 (change key/clear key work). In **App menu >
    Check for Updates…**, the sheet must only check GitHub `main`: show "up
    to date" or "Update available" with **Install Update** and **Later**;
    closing does nothing. Only pressing Install Update may pull, build,
    swap the app and relaunch. On launch with a newer commit on `main`, a
    small notice with **Install Update** / **Later** appears; closing it
    does nothing.

33. Shaders window fix (0.35.4): Window > Shaders… opens fully
    inside the screen (also after moving/resizing and reopening —
    no duplicated controls), controls scroll at minimum size, every
    control works (target, add, preset, reorder, remove, clear,
    enable, sliders, color), slider drags stay smooth, outline /
    bloom / speed-lines on a transparent layer draw outside the art,
    and the preview matches canvas and movie export.

34. Puppet Creator (0.37.0): Window > Puppet Creator… opens fully
    on screen and scrolls at minimum size; Add Kai Sample Puppet,
    Play the baked walk, drag a bone rotation, solve Arm L IK and
    Flip Pole, apply/blend library poses, set mouth/blink/brow/head
    turn, Generate Run, Bake Range on twos, Convert to Cels and
    redraw one frame, Export/Import a .toonpuppet library file.
    Preview, canvas and movie export must agree.

## What was verified, and what was not

The 366 cross-platform `ToonCore` tests pass (including the audio
timeline/effects, Copilot and visual-feedback suites and 17 AI Horde
tests against a localhost fake HTTP server, covering local settings
file round-trips/defaults, registered-key sizing, the 512×512
submit-refusal fallback, and no fallback for bad keys or polling-stage
errors), and the macOS run adds 3 MCP tests, 6 Metal tests and 2 bridge
tests (377 total). They
cover the 2D scene-builder, `studio_2d_*` session logic, switch layers,
lip sync, and look-pipeline core math — palette, flood fill, camera/parallax,
grain/weave/grade, video/sheet/movie plans — plus the 2D Metal path. The
AVFoundation/CoreGraphics media path (`TwoDLookMedia`) still needs the
manual import/export checks above. These checks do not launch the app or
exercise runtime Metal shader compilation. MCP initialization, tool
discovery, a headless state call and clean stdin-close exit have been
smoke-tested. Live GUI bridge behavior, the app's visual output, Blender
scripts, and sustained performance on the target MacBook Air M2 still need
the manual checks above. The movie encoder and audio muxer have automated
smoke coverage; full scene rendering through the Movie Assembly window still
needs a manual check. The 2D window was launched and clicked through on the
Mac for the 0.9.0 panel pass: switch/lip-sync flow, resizable sidebar and
timeline dividers, and screen-fit layout at default and minimum size. The
**New Project** picker and the new 3D production flow are not covered by
automated tests.

## Known limits (on purpose, for now)

- Blender-authored glTF animation clips and morph targets are not imported.
  Motion currently comes from editor keyframes/captured rig poses and the
  built-in procedural stop-motion animator.
- No textures, transparency, or screen-space outlines.
- One shadow-casting key light in clay mode; no point lights from the file
  (lamp and stove glow come from emissive materials).
- Depth of field is a single-pass disc blur, not a physically exact bokeh.
- Inverted-hull outlines can show small breaks on hard edges of boxes; smooth
  shapes (spheres, organic sculpts) look best.
- GLB import reads only the first perspective camera in the file (additional
  cameras can be created in the editor).
- Render resume, output playback, and sequence thumbnails are not implemented
  yet.
- Movie Assembly currently exports H.264 `.mov` files with hard cuts and
  simple audio clips. It has no transitions, audio fades/source trimming, or
  subtitles.
- 2D lip sync is loudness + spectral-band classification (closed →
  half → open → wide → round on twos), not phoneme recognition.
- The audio strip has no internal track scroll (rows clip when many
  custom tracks exceed the bottom panel height), and sidebar fade
  sliders cap at 96 frames; longer fades via MCP/core still render.
- MCP scene editing is currently full-document JSON replacement rather than
  dedicated per-object, rig-joint, material and keyframe tools. Live GUI
  control still needs a runtime smoke test with the installed app.
