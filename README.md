# ToonRenderer

A small stylized 3D renderer for animated-show scenes on the Mac (Apple
Silicon, Metal). Models and sculpts come from Blender as `.glb` files.

This is the **first working piece**:

- A macOS window that loads a Blender-exported `.glb` and draws it lit.
- Toon (cel) shading with flat light bands, a rim light, and inverted-hull
  outlines.
- Orbit camera with the mouse, a frame-accurate timeline (24 fps default),
  and play/pause.
- Render one frame to a PNG, from the window or from the command line.
- The same Metal pipelines draw the window and the PNG, so they look the same.

It is not a game and not a web app.

Repository (private): <https://github.com/dylanwells120-png/toon-renderer>

## Get it and run it on the Mac

This is a plain command-line Swift package. No Xcode project file and no
Xcode app are needed. You need a Mac with Apple Silicon, macOS 14 or newer,
and Apple's Command Line Tools (they include Swift).

Clone the repo, then run:

```sh
git clone https://github.com/dylanwells120-png/toon-renderer.git
cd toon-renderer

swift test                 # logic tests: math, .glb loading, timeline, CLI
swift run ToonRenderer     # opens the window with samples/toon_sample.glb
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
| R                | Render the current frame to `out/frame_<n>.png`   |
| "Reset View"     | Go back to the scene camera (or first view)       |

Notes:

- The window starts at the scene camera's position and direction, so the
  first view matches the PNG export.
- "Render Frame" and the `R` key write to `out/` inside the folder you started
  the app from. Start it from the project root (`swift run ToonRenderer`) so
  files land in this project's `out/` folder.
- The window uses the window's aspect ratio. The PNG uses the `--width` and
  `--height` aspect ratio (16:9 by default, like the sample camera).
- To make "Render Frame" write 1920x1080, the app re-renders off-screen with
  the same camera and shaders. The window stays at its own size.

### Command line

```
ToonRenderer [options]                   Open the window
ToonRenderer --out <file.png> [options]  Render one frame to PNG and exit

--glb <path>        .glb file (default: samples/toon_sample.glb)
--out <path>        render one frame to this PNG, then exit
--frame <n>         frame number to show or render (default: 0)
--width <px>        export width (default: 1920, max 16384)
--height <px>       export height (default: 1080, max 16384)
--fps <n>           timeline frame rate (default: 24)
--start-frame <n>   first frame of the timeline (default: 0)
--end-frame <n>     last frame of the timeline (default: 23)
-h, --help          show help
```

`swift run ToonRenderer -- --out ...` works too; put the options after `--`
so Swift does not read them.

## Blender bridge

The renderer reads **glTF 2.0 binary (`.glb`)** written by Blender's own
exporter.

In Blender:

1. Model or sculpt your scene.
2. Set a material base color on each object (Principled BSDF "Base Color").
   Toon bands and outlines are added by ToonRenderer; use flat, bright colors.
3. Add a camera if you want a specific shot (optional).
4. File -> Export -> glTF 2.0, format **glTF Binary (.glb)**. Keep "+Y Up"
   on (the default). Cameras: include them.
5. Load it:

   ```sh
   swift run ToonRenderer --glb /path/to/your_scene.glb
   ```

What the loader reads today: meshes (positions, normals, triangles, u8/u16/u32
indices), node hierarchy with matrix or translation/rotation/scale, material
base color, and one perspective camera. It computes normals if a mesh has
none. Not yet: textures, skinning, shape keys, animation, morph targets,
multiple buffers, lights from the file.

### Rebuild the sample with Blender

`samples/toon_sample.glb` was generated on a Linux machine (no Blender there)
by `tools/generate_sample_glb.py`. The Blender script below builds the same
scene inside Blender and lets Blender's own exporter write the file, so you
can check the real pipeline on the M2:

```sh
/Applications/Blender.app/Contents/MacOS/Blender --background --factory-startup \
    --python blender/make_sample_scene.py -- --out samples/toon_sample_blender.glb
swift run ToonRenderer --glb samples/toon_sample_blender.glb
```

The Blender export will not be byte-identical (Blender triangulates and
orders data its own way), but the scene looks the same. If Blender renames
exporter options in a future version, the script falls back to the basic
`export_format='GLB'` call.

## Animation and timeline

- Frames are integers. Scene time is always `frame / fps` (default 24 fps).
- The timeline runs from `--start-frame` to `--end-frame` (default 0..23) and
  loops. Playback only moves to a new frame when a whole frame has elapsed,
  so it does not drift.
- Rendering a frame never depends on wall-clock time. The same scene, camera,
  and frame give the same image.
- There are no keyframes or file animation yet. The sample scene is static,
  so playback shows the same picture on every frame. The timeline and export
  are built so animation can be added without changing the interface.

## Project layout

```
Package.swift                    Swift package: ToonCore, ToonMetal, ToonRenderer
Sources/
  ToonCore/                      Pure Swift, no Metal. Tested on Linux and macOS.
    Math.swift                   Vec3, Vec4, Quaternion, Mat4 (column-major)
    Scene.swift                  materials, meshes, instances, camera, draw items
    GLBLoader.swift              .glb container + glTF scene reader
    Timeline.swift               frame-accurate timeline
    OrbitCamera.swift            orbit camera + "start from scene camera"
    CLIOptions.swift             command-line parsing
  ToonMetal/                     macOS only
    Shaders.swift                Metal shader source (toon, rim, outline)
    MetalRenderer.swift          pipelines, GPU buffers, draw encoding
    FrameExporter.swift          off-screen render + PNG writer
  ToonRenderer/                  macOS only: app + CLI entry point
    main.swift                   CLI parsing, frame export mode, window mode
    AppDelegate.swift            window, controls, timeline playback, MTKView drawing
    RenderView.swift             MTKView subclass with orbit/zoom mouse input
Tests/ToonCoreTests/             XCTest: math, camera, timeline, CLI, .glb loading
blender/make_sample_scene.py     builds the sample in Blender and exports .glb
tools/generate_sample_glb.py     writes samples/toon_sample.glb without Blender
samples/toon_sample.glb          test scene (character, ground, rocks, camera)
out/                             rendered frames (created on demand, ignored by git)
```

On Linux, `Package.swift` builds only `ToonCore` and its tests. `ToonMetal`
and `ToonRenderer` are added on macOS only, because they need Metal, AppKit,
and MetalKit.

## How the toon look works

- **Cel shading:** the fragment shader takes `N dot L` and snaps it to three
  flat bands (shadow 0.42, mid 0.68, light 1.0). Colors are multiplied by the
  band, so each surface shows two or three flat patches.
- **Rim light:** surfaces turned away from the camera get a hard-stepped warm
  rim, controlled by `rimStrength` and `rimPower` in `ToonStyle`.
- **Outlines:** inverted hull. Back faces are drawn first, pushed out along
  the normal by `outlineWidth` (world units, default 0.018), in dark ink.
  Then the lit front faces are drawn on top. `ToonStyle` holds these values.
- **One key light:** a directional light from the upper front-left
  (`lightDirection`). No shadows yet.
- **Color:** glTF base colors are linear. The shaders encode to sRGB at the
  end, so the window and the PNG match.

Tuning tips: if outlines look too thick or too thin on a scene of a very
different size, change `ToonStyle.outlineWidth` in `MetalRenderer.swift`.
Outline width is in world units, not pixels.

## Testing

On any machine with Swift (Linux or Mac):

```sh
swift test
```

53 tests cover:

- `MathTests`: vector math, quaternion rotation, matrix order, 4x4 inverse,
  normal matrix with non-uniform scale, look-at, perspective depth 0..1.
- `GLBLoaderTests`: parses a synthetic `.glb` (triangle, transform, material,
  camera), computes missing normals, checks error cases, and loads the
  bundled `samples/toon_sample.glb` and validates every primitive, normal,
  material, instance and the camera framing.
- `TimelineTests`: 24 fps timing, frame stepping, whole-frame playback, loop
  wrap, pause/play, invalid time values.
- `OrbitCameraTests`: orbit/zoom limits, exact match between the scene camera
  and the starting orbit camera, default framing.
- `CLIOptionsTests`: defaults, render mode, help, invalid and missing values.

On the M2 (cannot run on Linux):

1. `swift test` passes.
2. `swift run ToonRenderer` opens a window showing the coral character with a
   teal hat on green ground, two lavender rocks, flat light bands, dark
   outlines, and a blue sky background.
3. Drag and scroll: the view orbits and zooms smoothly. "Reset View" returns
   to the shot camera.
4. Space plays/pauses; the frame counter advances and loops 1..24 at 24 fps.
   Left/Right step one frame.
5. Click "Render Frame". `out/frame_0000.png` appears. Open it: it should
   match the window (16:9 framing, 1920x1080, same colors).
6. Run the command line export above and open the PNG.
7. Optional: export your own `.glb` from Blender and load it.

## What was verified, and what was not

Verified on the Linux build machine (Swift 6.0.3): `swift test` (53 tests, all
pass), `swift build`, and syntax parsing of every macOS-only Swift file.

Not verified here: compiling against Metal/AppKit, compiling the Metal shader
source, and running the app. Those need the Mac. If the M2 build reports an
error, send me the exact compiler message and I will fix it.

## Known limits (on purpose, for now)

- Static scenes only; no animation playback from the file yet.
- No textures, shadows, transparency, or screen-space outlines.
- Inverted-hull outlines can show small breaks on hard edges of boxes; smooth
  shapes (spheres, organic sculpts) look best. A screen-space outline pass is
  the next step if needed.
- One camera: the first perspective camera found in the file.
- PNG export only; no image sequence command yet (the timeline and export
  are ready for it).
