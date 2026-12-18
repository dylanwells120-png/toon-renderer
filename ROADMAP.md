# Toon Studio roadmap

Turn ToonRenderer into a stop-motion animation studio for claymation shows on
Dylan's Mac. Tim Burton claymation look stays the house style; the studio
workflow comes first. Every phase is built as a Swift Package Manager app and
committed to `main`.

## Phase 1 — Scene editor (done)

A studio window with a Metal preview and a left sidebar. The sidebar lists
meshes, lights and cameras. Pick a row to edit position, rotation and scale of
a mesh, or move and rotate a camera, or set a light's color, intensity and
direction. `+ Light` and `+ Camera` add new items; the key light and active
camera can be switched. The **Clay Look** tab edits the selected material
(base color, roughness) and the clay look (subsurface, specular, bump,
fingerprint and tool marks, shadows, ambient, exposure, warm tint, vignette,
depth of field). **Open Scene…** and **Save Scene…** read and write a
`.toonscene` JSON file that points at the `.glb` geometry and stores every
edit. `--scene <file>` opens or renders a scene file from the command line.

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

Still to do: resume interrupted runs, video/audio delivery, sequence thumbnails
and playback preview, plus visual and sustained-performance validation on the
target MacBook Air M2.
