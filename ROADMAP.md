# Toon Studio roadmap

Turn ToonRenderer into a stop-motion animation studio for claymation shows on
Dylan's Mac. Tim Burton claymation look stays the house style; the studio
workflow comes first. Every phase is built as a Swift Package Manager app and
committed to `main`.

## Phase 1 — Scene editor (done)

A studio window with a Metal preview and a left sidebar. The sidebar lists
meshes, lights and cameras. Pick a row to edit position, rotation and scale of
a mesh, or move and rotate a camera, or set a light's color, intensity and
direction, and enable/disable lights. `+ Light` and `+ Point` add new lights;
the key light and active camera can be switched. The **Lighting** tab edits
sky/ground fill colors, ambient strength, and shadow strength/softness. The
**Clay Look** tab edits the selected material (base color, roughness) and clay
surface look (subsurface, specular, bump, fingerprint and tool marks, exposure,
warm tint, vignette, depth of field). **Open Scene…** and **Save Scene…** read
and write a `.toonscene` JSON file that points at the `.glb` geometry and
stores every edit. `--scene <file>` opens or renders a scene file from the
command line. The 3D window groups its toolbar in two compact rows and uses
small fields, buttons, color wells, popups and section labels in the left
sidebar tabs.

## Phase 2 — Timeline and shots (done)

The window has a timeline strip under the preview: frame ruler, draggable
play head, keyframe diamonds, and transport controls (play/pause, step back
and forward, jump to start/end, editable frame, start, end and step size).
Keyframes live in the same `.toonscene` file: object position/rotation/scale,
camera position/rotation/FOV, and light color/intensity. Add/remove keys at
the play head with Linear or Ease interpolation; editing a keyed property
updates the key at the current pose frame. Playback previews at 24 fps with
stop-motion stepping on 2s (or 1s), and `--frame N` renders the same
keyframed pose. Multiple shots per scene file are not built yet; that moves
to the later project-file phase.

## Phase 3 — Characters and props (done)

Rigged characters exported from Blender (`GLBLoader` reads skin weights and
joints) appear in the list with a joint tree. Select a joint and rotate it to
pose the character; "Capture Pose" stores the pose on the current frame as a
stop-motion snap, saved in the `.toonscene` file and interpolated with Linear
or Ease. CPU linear-blend skinning deforms the mesh in the preview and in CLI
renders. The **Library** tab lists `.glb` models from
`~/Developer/toon-renderer/library` and the folder next to the scene file.
**Add to Scene** places the model at the camera target; rigged files become
characters and other files become props. **Import GLB…** adds a model from
any folder. Sample props and the rigged Sakerton dog are in `library/`.
Thumbnails and texture loading are not built yet.

Static props can now get an editable two-bone starter rig with automatic
weights from the Scene tab. Bone names, hierarchy, rest transforms and pose
rotations are editable; adding/removing bones and changing rest transforms
recalculates weights, and captured rig poses are stored in the scene timeline.
This is a rigging foundation, not a finished auto-rigger: manual weight
painting, editing the rest hierarchy of Blender-imported rigs, and GLB export
are still to do.

## Phase 4 — Episode project files (done)

One project file per episode (`.toonproj`, JSON) holds the scenes, shots,
timelines, render settings and character poses. Opening a project restores
every shot, camera and setting; saving is atomic.

Implemented in `Sources/ToonCore/ProjectDocument.swift` and the app: `.toonproj`
stores ordered shots with each shot's complete `SceneDocument`, saves
atomically, and packages each shot's GLB dependencies in a neighboring
`Assets/` folder. The File and Project menus create/open/save projects, import
scenes as shots, and add/rename/duplicate/delete/navigate shots.

Project files and their `Assets/` folders must remain together when moved.
Still to do: a visual shot browser and reordering, and copying scenes/shots
between projects.

## Phase 5 — Render queue (in progress)

The Project menu renders the current shot's inclusive PNG frame range or all
shot ranges in an episode. Rendering runs serially in the background, evaluates
each frame's stepped timeline, keyframes, camera, settings, rig poses and
procedural stop-motion motion, and reuses a Metal exporter per shot. A progress
panel reports each saved frame and can cancel between frames. Each run writes
to a unique `out/renders-<id>/` directory grouped by shot; completed frames are
preserved when cancelled or when a later frame fails.

Still to do: resume interrupted runs, sequence thumbnails and playback
preview, plus visual and sustained-performance validation on the target
MacBook Air M2. Final video encoding and audio composition are tracked in
Phase 7.

## Phase 6 — MCP control (in progress)

An MCP stdio server exposes live-app control through a protected local Unix
socket and a separate headless mode for project, timeline, shot, asset and
render workflows. Tools include explicit confirmation for replacing documents
or output files, plus read/edit access to the complete scene document.

Implemented: server/client configuration guidance, live and headless tool
execution, bridge locking and permissions, project/PNG overwrite safeguards,
headless tests, and an MCP protocol smoke test.

2D cel tools (2026-12-17): `studio_2d_*` tools let an AI draw complete 2D
scenes in the studio — one-shot structured scene building
(`studio_2d_build_scene`: layers → cels → line/polyline/polygon/rectangle/
ellipse/circle shapes with hex/RGBA/palette colors, true paint fills), per-cel
drawing (`studio_2d_draw`), raster import on twos, mirror/lag layers
(identical cel delayed N frames), timing/hold edits, and `.celpack`
export. All operation logic lives in ToonCore (`TwoDSceneBuilder`,
`TwoDStudioSession`) shared by the headless executor and the live app
bridge, with Linux tests; the live app applies edits to the open 2D
window with undo. Samples: `samples/glass-lung-catwalk.toon2d` plus Sheets 10–15 drawn on
twos (`glass-lung-approaching-shadow`, `glass-lung-inspection`,
`glass-lung-escape-attempt`, `glass-lung-stairwell-flight`,
`glass-lung-lower-hatch`, `glass-lung-utility-crawl`), tracked as status
`drawn` with `sampleFile`
in the Ep01 episode library; the catwalk rendered video remains blocked.

Cel artwork + Help guide (2026-12-18): production direction is cel-by-cel
artwork, not shape blocking or generated video. Catwalk + Sheet 10 cel
scenes ship complete (keys + inbetweens), Sheets 11/12 key cels only
(inbetweens pending): `samples/glass-lung-*-cels.toon2d` with full-frame
JPEG cels in `samples/glass-lung-cels/<scene>/`, timing-chart holds,
Paint/fixes layer, Glass Lung look, discovery/inspection push-ins
(builder `GlassLungCelScenes` in `TwoDGlassLungCels.swift`; episode
library status `cels`; shape samples are timing reference only; catwalk
rendered video still blocked). A **Help** button at the top of the main
and 2D windows (plus Help menu) opens the in-app how-to guide
(`StudioGuide` content in ToonCore, `HelpGuideWindow` renderer): quick
start, timing, drawing tools/shortcuts, import, layers/onion/mirror,
camera/look, export, MCP, updating.

Drawing tools (2026-12-18): the 2D window is a real drawing surface —
ink brush, textured grease pencil, build-up paint, airbrush, eraser
(destination-out per cel, Option = delete whole strokes), paint bucket,
eyedropper, Glass Lung palette swatches, Size/Density/Hardness/
Stabilizer sliders, brush cursor, tablet pressure, keyboard shortcuts.
Brush strokes store path + settings + pressures (`TwoDBrush.swift` core
dab math, deterministic texture); canvas and MP4 exporter stamp identical
dabs. MCP `studio_2d_draw`/`build_scene` accept `stroke` shapes with
brush settings so an AI can paint textured strokes too. Next: smudge/
blend tool, flood fill inside ink outlines on raster cels, dab caching
for long strokes, brush-tip shapes.

Still to do: runtime-test the bridge against the installed GUI app, add
dedicated tools for object transforms, materials, lights, cameras, rig joints
and keyframes, and validate longer renders and cancellation through MCP.

## Phase 7 — Movie assembly (in progress)

The Project menu opens a movie assembly editor with a persisted cut list:
reorder or repeat shots, trim inclusive frame ranges, set output frame rate,
and add audio clips with timeline offsets and volume. Export renders those
cuts from their source scenes, encodes H.264 QuickTime video, and mixes audio
using AVFoundation. Audio sources are packaged with the episode project.

The Movie Assembly window can render a temporary preview at up to 960 pixels
wide/tall and 3,600 frames, then play and scrub it with AVKit controls. The
preview includes current audio and is removed when its player closes.

Still to do: transitions, audio source trimming and fades, subtitle/caption
support, and validation of full-length exports and preview performance on the
target MacBook Air M2.

## Phase 8 — 2D cel animation setup (in progress)

The toolbar **New Project** button (also `File > New Project…`) offers **2D
Production** or **3D Production**. Starting a 2D production removes the current
3D scene and hides the 3D window (with its own **New Project** button in the 2D
window); starting a 3D production closes the 2D window and shows the 3D window
again. A 2D production opens a standalone `.toon2d`
cel animation document: a 1920×1080, 24 fps, 48-frame stage with Background and
Character drawing layers ready at frame 0. Draw freehand strokes on held cels,
create blank or duplicated cels, delete cels, and change each drawing's hold
with **Hold −** / **Hold +** (the last drawing's hold changes the end frame).
Edit FPS and the frame range with **Apply Timing**, and undo/redo 2D edits with
Cmd+Z / Cmd+Shift+Z while the 2D window is frontmost. Onion skin shows the two
previous drawings and the next drawing. The exposure sheet scrolls for any
number of layers with cel marks, hold bars, transform keys and a playhead;
click a row and frame to select and seek, double-click a held cell to add a
cel, drag a cel bar to change its hold, press Delete to remove the cel at the
selected frame, and right-click a cell for add, duplicate, delete and hold
options. The 2D window groups commands in two compact toolbar rows with
Import/Export menus, puts layer transforms in the left panel, and puts
playback, brush and timing controls above the exposure sheet. Timeline
playback runs at the document frame
rate. A 3D production starts a
new `.toonproj` project with the default scene as Shot 01. Cutout layers share
the same drawing data and support parent-child transforms with position,
rotation, scale, pivot, and keyframes. Documents are validated and saved as
JSON.

Glass Lung upgrade (2026-12-17): raster/image import as cels (single image
fitted to stage; sequences held on twos, document grows as needed),
mirror/lag-follow layers (same cel delayed N frames, expression locked —
the reflection rule), an episode scene-library manifest type with the
Glass Lung Ep01 library in `samples/glass-lung-ep01-episode.json`, an
on-twos import timing plan (12 fps drawings on a 24 fps timeline), and
`.celpack` JSON export. Core logic lives in
`Sources/ToonCore/TwoDProduction.swift` with tests in
`Tests/ToonCoreTests/TwoDProductionTests.swift`; old `.toon2d` files
without image/follow keys still decode.

Glass Lung look pipeline (2026-12-17): video-to-cel import (clip frames
extracted beside the `.toon2d`, cels on twos), production-sheet slicing
(12-panel default, configurable geometry), true paint fills with two-tone
shade + locked Glass Lung palette + core flood-fill for raster cleanup,
camera keyframes with per-layer parallax/multiplane, film look (grain,
gate weave, halation, vignette, teal/amber grade, Glass Lung preset), and
PNG-sequence + silent H.264 MP4 export. Core plans/math in
`Sources/ToonCore/TwoDLookPipeline.swift` (Linux-tested); macOS execution
in `Sources/ToonMetal/TwoDLookMedia.swift`, shared by the live window
(Import ▾ → Video…/Sheet…, Glass Lung Look, Export ▾ → Movie…) and both MCP
executors (`studio_2d_import_video`, `studio_2d_import_sheet`,
`studio_2d_set_camera`, `studio_2d_set_look`, `studio_2d_export_movie` —
headless really extracts/renders; without a path they return plans).
Catwalk sample carries a push-in + parallax + look. Old `.toon2d` files
without fills/parallax/camera/look keys still decode. Needs Mac
verification: build, canvas look preview, import/export click-through.

Moho-inspired switch layers and lip sync (2026-12-18): the 2D stage adds
**switch layers** (`kind: "switch"`, `TwoDLayerKind.switchGroup`): child
layers are alternatives (mouths, hands, expressions) and a keyed switch
track (`TwoDSwitchKeyframe`) picks the one child that shows at each frame,
holding until the next key. `document.isLayerVisible(_:atFrame:)` resolves
the selected child for both the canvas and the PNG/MP4 exporter; the
exposure sheet draws switch bars/diamonds and right-click can show a child
or remove its key. The 2D toolbar adds an **Add Switch Layer** icon button (three ready children:
closed, half, open), and the sidebar **Switch Layer** card holds the
**Switch** popup, **Key Switch** and **Lip Sync…**.
Drawing on a hidden child keys its switch automatically. **Lip Sync…** reads
a voice clip with AVFoundation, measures loudness per frame
(`TwoDSwitchLipSync.frameLevels`) and keys the switch children closed → half
→ open on twos (amplitude based, not phoneme recognition). `.celpack`
includes switch keys, and MCP gains `studio_2d_set_switch`,
`studio_2d_add_layer` accepts `kind: "switch"`, and
`studio_2d_build_scene` accepts switch layers with `switch_keys`.

Still to do: paint-bucket UI on raster cels (flood fill is core-only),
reusable rig controls, phoneme-level
lip sync (band-based mouth switching is in, 0.23.0), a scene-library panel in
the 2D window, and integration with `.toonproj` shot and movie assembly
workflows.

## Interface redesign (0.7.0, 2026-12-18)

Dylan: buttons messy/primitive, needs to look sellable. Added a design
system (`StudioTheme.swift`): forced dark appearance, charcoal panels,
raised surfaces, hairlines, one sodium-amber accent for primary actions
and selection, 8pt grid, consistent 28/32pt controls, hover + selected
states (`ThemedButton`). Both windows reorganized: grouped icon toolbars
in panel bars (Help pinned top-right), 2D sidebar as scrolling titled
cards (Layers / Transform / Drawing Tools icon grid / palette chips with
selection ring), amber transport Play, themed inspector/timeline/
exposure sheet/movie windows/Help guide. No controls or shortcuts
removed. Version bumped 0.6.0 → 0.7.0 per the every-update rule. Needs
Mac eyeball (README check 16): layout at min size, hover/selected
states, sidebar scrolling — checked in the 0.9.0 panel pass.

## Glass Lung template / New 2D Anime Project (0.8.0, 2026-12-18)

Dylan: the Glass Lung episode as a template/guide that opens when
starting a new 2D anime project. Core model `GlassLungTemplate`
(ToonCore, derived from `EpisodeManifest.glassLungEp01()`): title/
logline/format, honest per-scene status labels (finished / cel complete /
key cels inbetweens pending / timing reference / not started), progress
summary, character locks, palette + look preset, 9-step sheet-to-screen
workflow naming the real studio feature per step, and `newDocument()`
(1920×1080/24fps, Background/Cels/Paint-fixes, wall-dark, look on).
UI: themed `GlassLungTemplateWindow` (overview, scene list with status
chips + Open Scene, workflow, locks, palette swatches, amber Start from
Template), reached via New Project picker (2D Anime Project…), File ▸
New 2D Anime Project… (Cmd+Option+N), Template button in the 2D window,
Help ▸ Glass Lung Template. Open Scene resolves samples/ from the app
bundle, ~/Developer/toon-renderer, or cwd, with a graceful not-found
message; unsaved 3D/2D work prompts before replacing. Existing 2D/3D
starts unchanged. Guide + README updated (manual check 17). Version
0.7.0 → 0.8.0 per the every-update rule. Needs Mac eyeball: template
window layout/scroll at min size, Open Scene from the installed bundle,
Start from Template layer/look state.

## Resizable 2D panels (0.9.0, 2026-12-18)

Dylan: the 2D window was taller than the screen and the timeline sat behind
the Dock; each panel needs to resize. The 2D window now opens at a height
that fits the screen's visible area and clamps its frame inside it. The
sidebar, canvas and bottom timeline/exposure sheet are separate panels with
draggable dividers: drag the vertical divider to resize the sidebar, and
drag the horizontal divider to grow or shrink the timeline and exposure
sheet. Minimum sizes keep the canvas and timeline usable, and the sidebar
still scrolls. The Switch Layer card sits under Layers so it is visible
without scrolling, and the controls moved there so the toolbar stays two
rows. Also fixed the 0.7.0 Help guide build error
(`NSMutableParagraphStyle` uses `paragraphSpacing` / `paragraphSpacingBefore`)
that made the in-app update fail, and corrected `scripts/app_update.sh
--check` so unpushed local commits do not trigger a rebuild/relaunch loop.
Version bumped 0.8.2 → 0.9.0.

## Template from scratch + hover labels + Sheet 13 (0.10.0, 2026-12-18)

Dylan: Sheet 13 inbetweens; hover icon names were not popping up; the
template must be set up as if made from scratch — every finished video
clip also as a cel animation — so a beginner can learn anime start to
finish, adding missing features. Done: Sheet 13 cel scene (8 cels, 108f,
keys+inbetweens); all 7 finished clips extracted to editable cel scenes
(4 drawings/sec, 1280x720 JPEGs, 6f holds, ~31MB added, labelled
extracted); custom instant HoverTooltip (0.35s themed floating label on
all icon buttons, drawing tools, palette; native toolTip kept as
fallback); template is now a 12-lesson beginner course (what/why, exact
clicks, Open example, tick-off progress persisted in UserDefaults);
missing features added: Assemble Episode (all 14 openable scenes in
story order to one 1280x720 MP4, streaming render) and scene soundtrack
(Import ▾ → Audio…, stored relative in the .toon2d, mixed into movie
export). Honest limits: assembly is silent (per-scene audio not yet
mixed across scenes), extracted cels are 4/sec samples not hand keys,
Sheets 11/12 inbetweens still pending. Version 0.9.0 → 0.10.0 build 18.
234 ToonCore tests pass on Linux; macOS files parse. Needs Mac eyeball:
hover label position/timing, template course layout, assemble render
time/output, audio mux.

## AI Copilot batch (0.11.0, 2026-12-18)

Dylan chose the AI copilot over the pro-animation batch. Honest
constraint: no bundled image-generation API/key, so no fake generation.
Built: Copilot panel (2D toolbar icon + Help menu) that prepares
request packages (`copilot-requests/<timestamp>/`: brief.md with
character locks/palette/format/no-text rule, request.json,
references/ neighbouring keys, results/) and imports returned images
as cels on twos; MCP loop for an external AI
(studio_2d_copilot_list_requests / get_request / fulfill, live +
headless save-back); on-device assists — Blend Inbetween crossfade
cel splitting the hold, Palette Cleanup quantize/contrast/ink pass on
a new layer, Director Check plain-language timing/camera/look notes.
Guide section + template lessons 3-4 updated. Version 0.10.0 ->
0.11.0 build 19.

## Pro animation batch (0.12.0, 2026-12-18)

Dylan: "ok do pro animation next" after the AI copilot. Built:
Sculpt tool (S push / Shift+S smooth / Option+S pinch, falloff radius
from Size, one undo per drag, held cels key at playhead); real
flood-fill bucket (F renders cel at half res, tolerance + gap-closing
dilation, mask fill under lines, old recolor/background fallback);
Smudge tool (M, picks up and smears paint, cropped raster patch over
cel, Density = strength); easing curves Hold/Linear/Ease In/Out/In-Out
on layer transform keys + camera keys, motion-path preview on canvas,
Easing picker + Delete Key in Layer Transform card; FX layers (rain,
steam/fog, flicker, glow, shadow wipe) deterministic per frame in
canvas + exporter, Effects card (preset/amount/speed/color/Key Amount
with eased amount keys). MCP: studio_2d_sculpt, studio_2d_flood_fill,
studio_2d_add_fx, studio_2d_set_transform_key; build_scene fx layers.
Guide section + template lessons 7-8 updated; README manual check 21.
Limits: sculpt bends stroke points only (not raster cels); smudge
stacks patches (file growth); headless flood-fill cannot decode raster
images; glow is procedural ellipses, not true halation. Version
0.11.0 -> 0.12.0 build 20.

## DMG installer and studio folder (0.13.0, 2026-12-18)

Dylan: need a .dmg installer that installs a folder so saved projects,
scenes and assets live in one organized place. `scripts/build_dmg.sh`
builds `dist/Toon Studio-<version>.dmg` with a `Toon Studio` folder
containing `Toon Studio.app` plus ready `Projects/`, `Scenes/`, `Assets/`
and `Renders/` subfolders, and an Applications shortcut. `StudioWorkspace`
uses the folder around the app when it is installed that way, and falls
back to `~/Toon Studio` elsewhere (override `TOON_STUDIO_FOLDER`).
Save/Open/Import/Export dialogs start in the right workspace folder,
imported images/clips/audio/GLB files are copied into `Assets/`, renders
and movie/celpack exports default to `Renders/`, the prop library scans
`Assets/`, and **File > Reveal Studio Folder** opens the folder. In-app
updates pass the running app bundle path, and `app_update.sh` finds the
DMG install under `/Applications/Toon Studio/` as well as
`~/Applications`. Version bumped 0.12.0 → 0.13.0 build 21.

## Limits removed + performance engine (0.14.0, 2026-12-18)

Dylan: "we need to fix those limits. cant have any limits with this.
My mac has 8 cores and 16gb of ram so lets make use of it". Built:
raster-cel sculpt via 12x7 mesh warp stored on the image (push/smooth/
pinch, warped in canvas + exporter, LRU-cached bitmaps); smudge
patches auto-merge into one cropped patch per cel (threshold 4 +
Merge Paint button, snapshot undo unchanged, file-growth test);
headless MCP flood-fill decodes JPEG/PNG raster cels via ImageIO in
the shared runner (warp applied) at full stage resolution; FX Glow is
true halation (threshold + separable blur + screen over layers below,
canvas half-res preview / export full-res, Amount/Speed controls);
Shadow Wipe cycle_frames parameter + keyframable position keys;
bucket/smudge at full 1920x1080 tile-parallel. Performance engine:
parallel frame rendering for export (ordered) and assemble
(batch-parallel, bounded memory), tile-parallel pixel ops
(flood/smudge/cleanup/blend/warp/halation), dab stamp cache, decoded
cel/warp LRU cache (4 GB default), background pre-render of neighbor
frames + playback frame cache, Performance card (Threads Auto=cores,
Cache 1/2/4/8 GB, cores/RAM summary also in About). Parallel output
byte-identical to serial (tested). Release core benchmarks (4-core
Linux VM): flood 1920x1080 ~0.09 s, halation ~0.20 s, warp ~0.17 s.
Remaining honest limits: canvas glow preview is half-res; warp mesh
is 12x7 (fine detail bends smoothly, not per-pixel); playback cache
renders 1280x720 previews; nested parallelism (frames x halation)
relies on GCD balancing. README manual check 22. Version
0.13.0 -> 0.14.0 build 22 (Freebuff shipped DMG/workspace as 0.13.0
build 21 while this was in flight; rebased onto it).

## Remove Sakerton clay scene from app startup and DMG (0.15.0, 2026-12-18)

Dylan: the SakertonSet01 (clay) scene should not be on the app; remove it.
A normal app launch now opens the 2D studio window (Untitled 2D Animation)
instead of loading the 3D clay scene. `--scene` and `--glb` still open a 3D
scene directly for command-line and development use, and 3D Production uses
the non-clay toon sample. `install_app.sh` leaves
`samples/sakerton_state_a_set01.glb` and `library/sakerton_rigged.glb` out
of the app bundle, so the DMG no longer contains the Sakerton clay scene or
rig; the repo keeps them for tests and CLI rendering. README updated.
Version 0.14.0 -> 0.15.0 build 23.

## Sheet 14 The Lower Hatch cel scene (0.16.0, 2026-12-18)

Sheet 14 inbetweens done: 8 cels (4 keys + 4 inbetweens, holds
16/8/20/8/12/16/12/24 = 116f, 4.83s) shipped as
`samples/glass-lung-sheet14-cels.toon2d` with JPEGs in
`samples/glass-lung-cels/sheet14/`, timing-chart holds, Glass Lung
look, Paint / fixes layer, and a slow push-in across the
sealed-inside hold. Template manifest now marks The Lower Hatch
"Cel artwork complete" with Open Scene; Assemble Episode includes
it in story order after Sheet 13 (shape sample
`glass-lung-lower-hatch.toon2d` stays as timing reference only).
Guide/README updated. Version 0.15.0 -> 0.16.0 build 24.

## Sheet 15 The Utility Crawl cel scene (0.17.0, 2026-12-18)

Sheet 15 complete: 8 cels (4 keys + 4 inbetweens, holds
16/8/16/8/16/12/16/24 = 116f, 4.83s) shipped as
`samples/glass-lung-sheet15-cels.toon2d` with JPEGs in
`samples/glass-lung-cels/sheet15/`, timing-chart holds, Glass Lung
look, Paint / fixes layer, and a slow push-in across the warm
light-shaft hold. Template manifest now marks The Utility Crawl
"Cel artwork complete" with Open Scene; Assemble Episode includes
it in story order after Sheet 14 (shape sample
`glass-lung-utility-crawl.toon2d` stays as timing reference only).
Guide/README updated. Version 0.16.0 -> 0.17.0 build 25.
## Export safety fixes (0.17.1, 2026-12-18)

Code-review fixes: (1) 2D movie export streams in bounded batches
(parallel within batch, PNGs written as frames render, writer
backpressure) instead of retaining every CGImage — in-flight pixels
capped by a 512 MiB budget in `TwoDExportBatching`; episode assembly
uses the same batch sizing. (2) Movie/episode/3D exports encode to a
temporary file beside the destination and atomically replace it only
on success (`TwoDAtomicReplace`, rename(2)), so a failed overwrite
keeps the previous movie; celpack/document writes were already
atomic. (3) Saving rebases asset paths: absolute or non-portable
imports are copied into `<scene>-assets/` beside the .toon2d and
rewritten relative (sibling `Assets/` workspace paths stay portable),
in the app, MCP session, and plain `save(to:)`; missing files are
reported, never fatal. (4) MCP movie export reports real audio status
(`has_audio`, `audio_file`, message) instead of always claiming
silent; the plan-only response and app alert match. 10 new core tests
in `TwoDExportSafetyTests`. Version 0.16.0 -> 0.17.1 build 26
(parent may renumber when rebasing over Sheet 15).


## Visible MCP controls and bundled MCP helper (0.18.0, 2026-12-18)

Dylan: no MCP button, menu or setting was visible. Added App menu >
MCP Server… (Cmd+Shift+M), Help > MCP Server…, and a network button in the
2D toolbar. The MCP Server panel shows live bridge status, socket path and
server command, copies a ready client config, reveals the MCP folder, and
starts/stops the server. `install_app.sh` now bundles `ToonStudioMCP` at
`Toon Studio.app/Contents/Resources/ToonStudioMCP` so the copied config
works for DMG installs; source builds fall back to `.build/release/`. README
and StudioGuide updated. Also removes a stray atomic-replace call in
MovieExporter.swift from 0.17.1 that broke the build. Version
0.17.1 -> 0.18.0 build 27.

## Sheet 16 The Vertical Climb cel scene (0.19.0, 2026-12-18)

Sheet 16 complete: 8 cels (4 keys + 4 inbetweens, holds
16/8/16/8/16/12/16/24 = 116f, 4.83s) shipped as
`samples/glass-lung-sheet16-cels.toon2d` with JPEGs in
`samples/glass-lung-cels/sheet16/`, timing-chart holds, Glass Lung
look, Paint / fixes layer, and a slow push-in across the half-out
scanning hold. Template manifest now marks The Vertical Climb
"Cel artwork complete" with Open Scene; Assemble Episode includes
it in story order after Sheet 15 (15 scenes; no shape sample was
ever drawn for Sheet 16). Guide/README updated.
Version 0.18.0 -> 0.19.0 build 28.

## Tutorial covers every feature (0.20.0, 2026-12-18)

Dylan: the tutorial template must use every feature of the software —
except AI Copilot and MCP, which he explicitly excluded. Audit found
the 12-lesson course missed: airbrush/option-eraser/two-tone/pressure
depth, cutout parenting, switch/lip-sync/mirror-lag practice, steam/
flicker/glow/shadow-wipe FX, performance/export-safety/portability,
workspace/DMG/updates/help, and the whole 3D side. Course is now 20
lessons in modules with Try-it checklists; 6 practice scenes ship as
`samples/tutorial-*.toon2d` (FX stack over Tearing Wall art, mirror
lag, switch mouths, cutout rig, drawing-tools cel, camera/parallax).
`StudioFeatureRegistry` inventories 85 user-facing features mapped to
lessons (9 copilot/MCP entries marked intentionally excluded with
reason); template window shows a Feature coverage checklist with
lesson links; `TutorialCoverageTests` fails if any required feature
loses its lesson. Version 0.19.0 -> 0.20.0 build 29.

## Sheets 11/12 completed + Sheet 17 The Upper Mezzanine (0.21.0, 2026-12-18)

Sheet 11 The Inspection and Sheet 12 The Escape Attempt inbetweens
landed: both scenes are now 8 cels (4 keys + 4 inbetweens) at their
timing-chart holds (Sheet 11: 16/8/8/20/12/20/8/24; Sheet 12:
16/8/16/12/12/16/12/24; both 116f, 4.83s), JPEGs renumbered to the
full cel sequence in `samples/glass-lung-cels/sheet11-inspection/` and
`sheet12-escape-attempt/`. Sheet 11 keeps its inspection push-in
(now from frame 32); Sheet 12 gains a slow push-in across the
slip-through hold. Sheet 17 The Upper Mezzanine complete: 8 cels
(4 keys + 4 inbetweens, holds 16/8/16/8/16/12/16/24 = 116f) shipped
as `samples/glass-lung-sheet17-cels.toon2d` with JPEGs in
`samples/glass-lung-cels/sheet17/`, Glass Lung look, Paint / fixes
layer, slow push-in across the louver close-up hold. Template
manifest now marks The Inspection, The Escape Attempt and The Upper
Mezzanine "Cel artwork complete" with Open Scene (no key-cels-only
scenes left); Assemble Episode renders 16 scenes in story order with
Sheets 11/12 at their real 116f and Sheet 17 after Sheet 16.
Guide/README updated (template lesson 3 no longer calls Sheets 11/12
keys-only). Version 0.20.0 -> 0.21.0 build 30.

## Sheet 18 Peering Through the Louvers (0.22.0, 2026-12-18)

Sheet 18 Peering Through the Louvers complete: 8 cels (4 keys + 4
inbetweens, holds 16/8/16/8/16/12/16/24 = 116f) shipped as
`samples/glass-lung-sheet18-cels.toon2d` with JPEGs in
`samples/glass-lung-cels/sheet18/`, Glass Lung look, Paint / fixes
layer, slow push-in across the final ping reaction hold. Kai peers
through the rusty louvers into the control room: duplicate monitors
of himself asleep in Hab-Unit beds, SUBJECT 404B - ITERATION 14
readout, operators reacting to the red anomaly alarm, listening
with breath fog, final ping. Template manifest marks Peering
Through the Louvers "Cel artwork complete" with Open Scene;
Assemble Episode renders 17 scenes in story order with Sheet 18
after Sheet 17. Guide/README updated. Version 0.21.0 -> 0.22.0
build 31.

## Audio batch (0.23.0, 2026-12-18)

Multi-track audio timeline in the 2D window: Dialogue/Music/SFX/
Ambience + custom tracks, clips with start/trim/volume/pan/fades/
loop/mute, track solo, markers/cues, waveforms (parallel peaks,
cached), synced playback + scrub snippets, microphone voiceover
recording onto Dialogue (count-in, level meter, portable
`<scene>-assets/` WAV), viseme-band lip sync with sensitivity +
preview, master volume + loudness normalize, WAV mixdown export,
movie export mixing all tracks to AAC, and Assemble Episode mixing
per-scene audio with cut crossfade/master/normalize options. Old
single-soundtrack scenes migrate to a Music clip; the first clip is
mirrored back to `audioFilePath` for older builds. Lesson 21 +
audio practice scene + feature-registry entries; MCP
`studio_2d_audio_list` / `studio_2d_audio_add_clip` /
`studio_2d_audio_add_marker`. Honest limits: audio strip rows clip
without internal scroll when many custom tracks exceed the panel,
sidebar fade sliders cap at 96 frames, lip sync is spectral-band
classification (not phonemes), and microphone/playback/export
listening need Mac verification. Version 0.22.0 -> 0.23.0 build 32.

## AI Horde Copilot image generation (0.24.0, 2026-12-18)

Free image generation inside the Copilot panel. A new `AIHordeClient`
(submit `POST /api/v2/generate/async`, poll `GET /generate/check/{id}`,
fetch `GET /generate/status/{id}`, cancel `DELETE /generate/status/{id}`)
uses the anonymous AI Horde key `0000000000` and a `Client-Agent` header.
Defaults stay small so anonymous requests are accepted: model
`Flux.1-Schnell fp8 (Compact)`, 512×512, 4 steps, `k_euler`, cfg 1,
nsfw off, R2 download. Endpoint, model, width, height, steps, optional
registered API key (Keychain in the panel), poll interval and timeout are
configurable; environment `AIHORDE_*` overrides work for MCP. WebP/PNG
base64 or R2 URLs are decoded and converted to PNG with macOS ImageIO.
The panel's **Generate Image** card accepts a prompt or `generate image:
<prompt>`, shows queue position and wait time, logs errors/timeouts,
cancels remotely on Cancel/close, previews the image, saves it to
`<scene folder>/generated/<timestamp>_<slug>.png`, and imports it into the
open 2D scene centered on a `Generated` drawing layer at the playhead
(fit inside the stage). MCP registers `studio_2d_copilot_generate_image`
for the same flow headlessly or live. Tests use a real localhost fake
HTTP server covering request JSON/headers, submit/check/status parsing,
queue polling progress, base64 and R2 URL images, timeouts, remote
cancel, HTTP/fault errors, WebP→PNG conversion and file naming. Honest
limits: the shared anonymous queue can take minutes; 3D scenes have no
image textures so scene integration is a 2D raster cel; live GUI layout
and a real queued render need Mac verification. Version 0.23.0 -> 0.24.0
build 33.

## Audio effects suite (0.25.0, 2026-12-18)

Full insert-effects system on the 0.23 multi-track timeline: clip/
track/master chains (parametric EQ, compressor, de-esser, noise
gate, spectral noise reduction with captured noise print, Schroeder
reverb, frame-synced delay, granular pitch shift + clip time-stretch/
pitch, distortion, telephone/intercom, lookahead limiter), reorder/
bypass, presets (Dialogue Clean, Radio Guard, Concrete Hall, Dream
Memory, Archive Tape, Music Bed, Master YouTube/Film, System Voice),
volume/pan automation lanes with easing drawn over the strip,
auto-ducking under dialogue, spectral view, take lanes + comping +
punch/loop recording, and LUFS mastering (YouTube -14 / Podcast -16 /
Film -23, true-peak ceiling, loudness report) across movie/WAV/
Assemble exports. DSP is deterministic core Swift; chunk renders use
context warm-up so preview == export. Lesson 22 + practice-scene
chains/automation/ducking/mastering + registry entries (coverage
100%); MCP `studio_2d_audio_fx` / `studio_2d_audio_automation`.
AU plugin hosting deliberately not shipped (offline parity/state
recall risk) — registry-excluded with reason, planned. Version
0.24.0 -> 0.25.0 build 34.
## Visual feedback loop + safer keys (0.26.0, 2026-12-18)

FreeMilk second-opinion batch. MCP `studio_2d_render_preview`
renders one frame or a labelled contact sheet (range/every/columns/
scale/format/look/solo/transparent/onion) and returns real MCP image
content + JSON metadata/path, live and headless — agents inspect,
revise, re-render. `studio_2d_continuity_check` + Director Check
compare rendered drawings image-aware: palette drift, luminance
flicker, silhouette jumps, framing jumps, background changes with
frame numbers and thresholds. Production reference library in the
document (turnaround/expression/pose/costume/environment, tags +
lock notes, Glass Lung locks seeded in template scenes) auto-includes
by tag match in Copilot packages/briefs; MCP list/add + Import menu.
Layer separation: transparent PNG passes per layer/group with alpha
coverage, alpha-aware import/export, mask-from-alpha layers
(invertible, mask not drawn) composited identically in canvas,
preview and export. Safer keys: environment > macOS Keychain >
deprecated tool-call api_key (warned, used once, never logged/
echoed/stored, errors redacted); AI Horde settings no longer persist
keys in UserDefaults. Tutorial Lesson 23 + registry entries
(copilot/MCP still excluded). Honest limits: continuity stats are
whole-frame (no character segmentation), masked segment rendering
skips per-color grade inside segments (final look wash still
applies), contact-sheet labels are bitmap digits.

## Sheet 19 The Overheard Command (0.27.0, 2026-12-18)

Sheet 19 The Overheard Command complete: 8 cels (4 keys + 4
inbetweens, holds 16/8/16/8/16/12/16/24 = 116f) shipped as
`samples/glass-lung-sheet19-cels.toon2d` with JPEGs in
`samples/glass-lung-cels/sheet19/`, Glass Lung look, Paint / fixes
layer, slow push-in across the final desperate-resolve hold. Kai
freezes behind the louvers listening; a technician calls to check
feed fourteen; a CRT flashes SUBJECT 404B: STATUS UNVERIFIED; Mara
enters and orders security to check access hatch 404-SUB ("we have
a sync break"); a sweat drop falls; the tracking screen pinpoints
GRID 26-E; Kai pulls back from terror to desperate resolve.
Template manifest marks The Overheard Command "Cel artwork
complete" with Open Scene; Assemble Episode renders 18 scenes in
story order with Sheet 19 after Sheet 18. Guide/README updated.
Version 0.26.0 -> 0.27.0 build 36.

## Keyed AI Horde defaults and check-first updates (0.28.0, 2026-12-18)

AI Horde Copilot settings now use a local-only file on this Mac
(`~/Library/Application Support/Toon Studio/aihorde.json`, override with
`AIHORDE_SETTINGS_PATH`, owner-only permissions, never committed). The
panel lets Dylan change or clear the key; with a registered key the
defaults are Flux.1-Schnell fp8 (Compact), 1024×576, 4 steps, while a
blank/anonymous key uses 512×512, 4 steps. Clearing or pasting a key
swaps the untouched defaults. The local file takes priority over legacy
UserDefaults; the legacy Keychain key migrates once only when no local
file exists. If a larger request is refused at submit time (HTTP 400
or 403), `AIHordeClient.generateImage` retries once at 512×512 with the
same key and reports actual width/height, `usedFallback` and the reason
in the panel and MCP result; bad keys (401), rate limits, server errors
and polling/status errors never trigger a fallback. MCP merges saved
settings unless an env key override is set; the saved local key wins over
the legacy Keychain, which is only a fallback. The panel shows the
registered 1024×576 defaults for an env key too, without saving it.

Updates are now check-first. `app_update.sh --check` only fetches
GitHub `main` and compares the installed app's `BuildCommit` (nothing is
pulled, cloned, built, swapped or relaunched; if the repo is missing it
asks the remote with `git ls-remote`). **Check for Updates…** opens a
sheet that shows checking, then up to date or Update available with
**Install Update** and **Later**; closing does nothing. Only Install
Update runs the existing update helper (after the unsaved-changes check)
and relaunches. The launch check is quiet: a newer commit shows a small
non-modal notice near the main window with **Install Update** and
**Later**; closing it does nothing and it never auto-installs.

Tests: five new AI Horde tests cover the local settings file
round-trip/defaults, submit-refusal fallback to 512×512 with the same
key, no retry for a refused 512 request, no retry for a 401 bad key, and
no retry for a polling-stage 403. README, Studio Guide and ROADMAP
updated. Version 0.27.0 -> 0.28.0 build 37.

## Pose marks, timing charts and staging guides (0.29.0, 2026-12-18)

Dope-sheet pose marks (Key/Breakdown/Inbetween, stored in the .toon2d),
timing-chart spacing numbers, rule-of-thirds/action-safe/title-safe guides
on stage (never exported), and a shot checklist in Director Check following
The Fundamentals of Animation. Guide and template updated.

## Color wheel, anime brushes, collapsible audio panel, text, shaders (0.31.0–0.35.0, 2026-12-18)

- 0.31.0: full color wheel picker in the 2D sidebar — hue ring,
  saturation/value square, Hex/RGB/HSV entry, opacity slider, saved
  swatches remembered in preferences; drives every drawing tool
  (`ColorWheel.swift`, `ColorWheelView.swift`).
- 0.32.0: anime brush set — G-Pen hard ink, brush pen, soft/medium/rough
  pencils, flat marker, airbrush, screentone dots and lines, soft and hard
  erasers, paper grain checkbox/slider, and brush picker tiles with sample
  strokes; new Taper/Texture/Opacity sliders (`TwoDBrush.swift`).
- 0.33.0: 2D audio panel is collapsible (header chevron, toolbar toggle,
  View ▸ Toggle 2D Audio Panel, remembered in preferences, clips kept) and
  Stop is added to the main transport.
- 0.33.2/0.33.3: MCP fixes — `studio_2d_build_scene` decodes shadow_wipe
  `position_keys` written as `{frame, position}` and names bad keys;
  masked layers/onion skin/glow composite right-side up; glow alpha no
  longer blacks out segments; shadow wipe travels the full stage width.
- 0.34.0: `studio_2d_add_text` title/caption tool rendered with CoreText
  (font, size, fill, outline, drop shadow, tracking, rotation, opacity) to
  a transparent PNG under `generated/` placed as a raster cel.
- 0.35.0: Shaders window — stackable Metal shaders per layer or whole
  frame (ink outline, cel posterize, bloom glow, chromatic aberration,
  speed lines, film grain, halftone), with controls, reorder, toggle, live
  preview, saved in the .toon2d, undo, export, and MCP tools
  `studio_2d_shaders_get`, `studio_2d_shader_add`, `studio_2d_shader_update`,
  `studio_2d_shader_remove`, `studio_2d_shaders_clear`
  (`TwoDShaderStack.swift`, `TwoDShaders.swift`, `ShadersWindow.swift`).
## Guide and docs sync for 0.31.0–0.35.0 (0.35.1, 2026-12-18)

Studio Guide: Drawing tools section now covers the color wheel picker
(hue ring, SV square, Hex/RGB/HSV, opacity, saved swatches), the anime
brush set and picker tiles, Taper/Texture/Opacity controls and Paper
Grain; Audio section covers the collapsible panel and transport Stop; new
Shaders section; MCP section documents `studio_2d_add_text`, the shader
tools and the live bridge workflow (socket/config in the MCP Server window)
plus headless mode. README and ROADMAP updated to match.

## makemeshes 3D model generation in the Copilot (0.36.0, 2026-12-18)

3D model generation next to AI Horde image generation. New
`MakeMeshesClient` in ToonCore submits `type: "mesh"` jobs to
`https://makemeshes.com/api/v1/jobs` (params `faces`, `texture_size`,
optional `detail`), polls `/jobs/<id>` asynchronously, and downloads
the GLB and preview PNG from `https://makemeshes.com` + the returned
relative URLs. The Copilot panel has a **Generate 3D model
(makemeshes)** card with a prompt field, faces (100k/20k) and textures
(2048/1024) controls, Generate Model, Cancel, queue/progress status with
elapsed time, a preview image, and Open GLB / Place in 3D Scene buttons.
Files save to `<scene folder>/generated/<timestamp>_<slug>.glb` and
`_preview.png` with collision suffixes. In the 3D window the GLB is
added to the open scene (or opened as a new 3D scene). The API key lives
in the macOS Keychain (`copilot.makeMeshesKey`), with a local-only
`makemeshes.json` seed (owner-only, never committed) and
`MAKEMESHES_API_KEY` env override. MCP adds
`studio_copilot_generate_mesh`, which saves the files and imports the
GLB through `studio_import_asset` when a 3D scene is open. Tested with
unit tests (mocked transport, polling, naming) and a real small job.
Honest limits: jobs wait in a queue (a few minutes); no remote cancel
endpoint, so Cancel stops polling only; GLBLoader ignores textures.

## 2D Puppet Creator + rigging (0.37.0, 2026-12-18)

Bone rigs bound to cutout layers (`TwoDPuppet.swift`): part roles
inferred from layer names, pivots, FK via parented layer transforms,
two-bone IK with pole flip for arms/legs, mesh-deform bend warp on
raster parts, face rig (mouth viseme switch, blink, brow, head turn),
pose library with blend, pose keys held on twos with easing,
walk/run cycle generator, idle breathing/blink, spring secondary
motion for hair/clothes, bake range to transform/switch keys,
convert to editable cels on twos, `.toonpuppet` library export/import
with id remapping. Kai and Mara sample puppets ship programmatically
(Kai in the Lesson 24 practice scene `tutorial-puppet-rig.toon2d`
with Wave/Point/Listening/Resolve poses and a baked walk).
Puppet Creator window (screen-clamped, scrollable, themed, hover
labels), toolbar + Window menu entry, MCP tools
`studio_2d_puppet_list/create/pose/ik/walk/bake`. Tutorial Lesson 24
+ 8 registry features keep coverage at 100%.
Limits: parts are rigid cutouts with bend warp (no per-vertex skinning
weights), IK is two-bone only, walk is in-place (root travel is
keyed by hand), face turn is switch/squash rather than true 3D head.
