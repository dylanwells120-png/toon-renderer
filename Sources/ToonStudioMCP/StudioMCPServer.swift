import Foundation
import MCP
import StudioMCPBridge

enum StudioMCPServer {
    static let tools: [Tool] = [
        tool("studio_get_state", "Read the current scene, project, active shot, timeline and render status."),
        tool("studio_get_scene_document", "Read the complete editable scene document as JSON."),
        tool(
            "studio_replace_scene_document",
            "Replace the active scene document from validated JSON. This can edit objects, characters, lights, cameras, materials, style and keyframes.",
            properties: ["document_json": property("string", "The complete SceneDocument JSON.")],
            required: ["document_json"],
            destructive: true
        ),
        tool(
            "studio_open_scene",
            "Open a .toonscene or .glb file into the live app or headless session.",
            properties: [
                "path": property("string", "Absolute path to the scene or GLB file."),
                "confirm_discard": property("boolean", "Set true to replace the active document."),
            ],
            required: ["path"],
            destructive: true
        ),
        tool(
            "studio_open_project",
            "Open a .toonproj episode project.",
            properties: [
                "path": property("string", "Absolute path to the .toonproj file."),
                "confirm_discard": property("boolean", "Set true to replace the active document."),
            ],
            required: ["path"],
            destructive: true
        ),
        tool(
            "studio_create_project",
            "Create an episode project from the active standalone scene.",
            properties: [
                "path": property("string", "Absolute path for the new .toonproj file."),
                "name": property("string", "Optional project name."),
                "overwrite": property("boolean", "Set true to replace an existing project file."),
                "confirm_discard": property("boolean", "Set true to replace the current project."),
            ],
            required: ["path"],
            destructive: true
        ),
        tool(
            "studio_save",
            "Save the active scene or episode project. Project saves package their GLB dependencies.",
            properties: ["path": property("string", "Optional absolute path for Save As.")],
            destructive: true
        ),
        tool("studio_list_shots", "List ordered episode shots and identify the active shot."),
        tool(
            "studio_select_shot",
            "Switch to an existing project shot.",
            properties: ["shot_id": property("string", "The shot UUID.")],
            required: ["shot_id"],
            destructive: true
        ),
        tool(
            "studio_manage_shot",
            "Add, rename, duplicate or delete a project shot. Deletion requires confirm=true.",
            properties: [
                "action": enumeration(["add", "rename", "duplicate", "delete"]),
                "shot_id": property("string", "Shot UUID for rename, duplicate or delete."),
                "name": property("string", "Shot name for add or rename."),
                "confirm": property("boolean", "Required true for deletion."),
            ],
            required: ["action"],
            destructive: true
        ),
        tool(
            "studio_set_timeline",
            "Set the playhead and optionally the frame rate, range and stop-motion step settings.",
            properties: [
                "frame": property("integer", "Playhead frame."),
                "fps": property("number", "Timeline frame rate."),
                "start_frame": property("integer", "Inclusive start frame."),
                "end_frame": property("integer", "Inclusive end frame."),
                "step_size": property("integer", "Held pose length in frames."),
                "step_offset": property("integer", "Stop-motion hold offset."),
            ],
            destructive: true
        ),
        tool(
            "studio_import_asset",
            "Import a GLB prop or rigged character into the active scene.",
            properties: ["path": property("string", "Absolute path to the GLB asset.")],
            required: ["path"],
            destructive: true
        ),
        tool(
            "studio_render_frame",
            "Render a still PNG from the current shot camera.",
            properties: [
                "frame": property("integer", "Optional frame; defaults to the current playhead."),
                "output_path": property("string", "Optional absolute PNG output path."),
                "overwrite": property("boolean", "Set true to replace an existing PNG."),
            ],
            destructive: true
        ),
        tool(
            "studio_start_render",
            "Start a serial PNG sequence render for the active shot or all project shots.",
            properties: ["scope": enumeration(["current_shot", "project"])],
            required: ["scope"],
            destructive: true
        ),
        tool("studio_render_status", "Read render progress, output path and any error."),
        tool("studio_cancel_render", "Cancel the active render queue between frames.", destructive: true),
        tool(
            "studio_set_view",
            "Control the preview camera: reset the free view or toggle the active shot camera.",
            properties: ["action": enumeration(["reset", "toggle_shot_camera"])],
            required: ["action"],
            destructive: true
        ),

        // MARK: 2D cel animation tools
        //
        // Coordinate space for every 2D tool: stage pixels, origin at the
        // TOP-LEFT, x right, y down (default stage 1920x1080). Colors are
        // "#RRGGBB"/"#RRGGBBAA" hex or [r,g,b]/[r,g,b,a] arrays (0...1).
        // Frames are timeline frames; drawings on twos hold 2 frames at
        // 24 fps. Layers are addressed by exact name or UUID from
        // studio_2d_get_state. Shape objects for draw/build_scene:
        // {type:"line",from:[x,y],to:[x,y]},
        // {type:"polyline"|"polygon",points:[[x,y],...]},
        // {type:"rectangle",x,y,width,height},
        // {type:"ellipse",center:[x,y],radius_x,radius_y},
        // {type:"circle",center:[x,y],radius};
        // each with optional color (outline), fill (true paint region),
        // shade + shade_offset (two-tone cel shadow), line_width (4).
        // Colors may be Glass Lung palette names: ink, wall-dark, wall,
        // teal-grey, slate, sickly-cyan, sodium-amber, clock-red,
        // kai-skin, kai-hair, kai-jacket, kai-pants, kai-tee,
        // mara-maroon, mara-hair, blanket, paper.
        tool(
            "studio_2d_get_state",
            "Read the open 2D cel document: name, path, stage size, fps, frame range, and every layer (id, name, kind, mirror/lag follow, cels with frame/hold/stroke counts). Returns open=false when no 2D document is open."
        ),
        tool(
            "studio_2d_get_document",
            "Read the complete editable 2D document (.toon2d) as JSON, including every stroke."
        ),
        tool(
            "studio_2d_create",
            "Create a new 2D cel document (1920x1080, 24 fps, Background+Character layers unless template=false). Optionally saves to path (.toon2d). Replacing the current 2D document requires confirm_discard=true; replacing an existing file requires overwrite=true.",
            properties: [
                "name": property("string", "Document name."),
                "path": property("string", "Optional absolute .toon2d path to save to."),
                "width": property("integer", "Stage width in pixels (default 1920)."),
                "height": property("integer", "Stage height in pixels (default 1080)."),
                "fps": property("number", "Timeline frame rate (default 24)."),
                "start_frame": property("integer", "Inclusive start frame (default 0)."),
                "end_frame": property("integer", "Inclusive end frame (default 47)."),
                "background_color": colorProperty("Stage background color."),
                "template": property("boolean", "Start with Background+Character layers (default true)."),
                "overwrite": property("boolean", "Set true to replace an existing file at path."),
                "confirm_discard": property("boolean", "Set true to replace the current 2D document."),
            ],
            destructive: true
        ),
        tool(
            "studio_2d_open",
            "Open a .toon2d document. Replacing the current 2D document requires confirm_discard=true.",
            properties: [
                "path": property("string", "Absolute path to the .toon2d file."),
                "confirm_discard": property("boolean", "Set true to replace the current 2D document."),
            ],
            required: ["path"],
            destructive: true
        ),
        tool(
            "studio_2d_save",
            "Save the open 2D document, optionally to a new absolute .toon2d path (existing files require overwrite=true).",
            properties: [
                "path": property("string", "Optional absolute .toon2d path for Save As."),
                "overwrite": property("boolean", "Set true to replace an existing file at path."),
            ],
            destructive: true
        ),
        tool(
            "studio_2d_add_layer",
            "Add a drawing, cutout or switch layer. Names must be unique (MCP addresses layers by name). Layers draw back-to-front in list order; new layers go on top. A switch layer (kind \"switch\") holds child layers as alternatives; give the children parent=<switch name> and choose one per frame with studio_2d_set_switch. Switch layers have no cels of their own.",
            properties: [
                "name": property("string", "Unique layer name."),
                "kind": enumeration(["drawing", "cutout", "switch", "fx"]),
                "parent": property("string", "Optional parent layer name or UUID (cutout hierarchy)."),
                "opacity": property("number", "Layer opacity 0...1 (default 1)."),
                "visible": property("boolean", "Layer visibility (default true)."),
                "parallax": property("number", "Multiplane depth 0...2 (1 = moves with camera, 0.5 = background, 0 = frame-locked)."),
                "with_cel": property("boolean", "Start with an empty cel at start_frame (default true)."),
            ],
            required: ["name"],
            destructive: true
        ),
        tool(
            "studio_2d_draw",
            "Draw shapes and brush strokes onto a layer at a frame — the main way an AI draws a cel. Coordinates are stage pixels, origin top-left, y down. Shapes: line{from,to}, polyline/polygon{points:[[x,y]...]}, rectangle{x,y,width,height}, ellipse{center,radius_x,radius_y}, circle{center,radius}; each takes color (hex, palette name like kai-jacket, or [r,g,b,a]), fill, shade, line_width. For painterly hand-drawn art use stroke{points:[[x,y] or [x,y,pressure]...], color, brush:{kind: ink|grease|paint|airbrush|eraser, size, density 0...1, hardness 0...1, spacing, seed}} — grease pencil and paint stamp textured dabs, eraser removes paint in its cel. Shapes may also take brush for their outline. The document end grows to cover frame+hold (hold default 2 = on twos).",
            properties: [
                "layer": property("string", "Layer exact name (or use layer_id)."),
                "layer_id": property("string", "Layer UUID from studio_2d_get_state."),
                "frame": property("integer", "Timeline frame the cel starts on (default start_frame)."),
                "hold": property("integer", "Frames the drawing holds (default 2)."),
                "mode": enumeration(["append", "replace_strokes", "replace_cel"]),
                "shapes": arrayProperty(
                    "Shape/stroke objects to draw, in order. Examples: [{\"type\":\"ellipse\",\"center\":[960,500],\"radius_x\":90,\"radius_y\":110,\"color\":\"#0B1114\",\"fill\":\"#D9BBA6\"}] or a grease-pencil stroke [{\"type\":\"stroke\",\"color\":\"ink\",\"points\":[[700,300,0.3],[960,260,0.9],[1220,320,0.4]],\"brush\":{\"kind\":\"grease\",\"size\":16,\"density\":0.85}}]"
                ),
            ],
            required: ["shapes"],
            destructive: true
        ),
        tool(
            "studio_2d_import_raster",
            "Import raster image(s) as cels: one path places an image at frame (x/y/width/height/opacity in stage pixels); multiple paths import a sequence held `hold` frames each (default 2 = on twos) and grow the document end. Images beside the .toon2d are stored by filename.",
            properties: [
                "layer": property("string", "Layer exact name (or use layer_id)."),
                "layer_id": property("string", "Layer UUID from studio_2d_get_state."),
                "path": property("string", "Absolute path to one image file."),
                "paths": arrayProperty("Absolute image paths for a sequence import."),
                "frame": property("integer", "First frame (default start_frame)."),
                "hold": property("integer", "Frames each image holds (default 2)."),
                "x": property("number", "Single-image left edge in stage pixels (default 0)."),
                "y": property("number", "Single-image top edge in stage pixels (default 0)."),
                "width": property("number", "Display width in stage pixels (default stage width)."),
                "height": property("number", "Display height in stage pixels (default stage height)."),
                "opacity": property("number", "Single-image opacity 0...1 (default 1)."),
            ],
            destructive: true
        ),
        tool(
            "studio_2d_add_mirror_lag",
            "Add a mirror layer that shows the source layer's cel delay_frames later — the identical drawing and expression, only timing lags (the Glass Lung mirror rule). Re-adding a mirror with the same name/source updates its delay. Mirror layers cannot be drawn on; draw on the source.",
            properties: [
                "source_layer": property("string", "Source layer exact name or UUID."),
                "name": property("string", "Mirror layer name (default Mirror)."),
                "delay_frames": property("integer", "Lag in timeline frames (default 3)."),
                "opacity": property("number", "Mirror opacity 0...1 (default 1)."),
            ],
            required: ["source_layer"],
            destructive: true
        ),
        tool(
            "studio_2d_set_switch",
            "Key a switch layer (Moho-style alternatives such as mouth shapes, hand poses or expressions): its child layers are alternatives and only the chosen child shows at each frame. Pass layer (switch layer name or UUID) with child (child layer name or UUID) and optional frame, or keys: [{frame, child}] to replace the whole track, or clear=true. Children keep their own cels, so one cel per child can hold for the whole timeline.",
            properties: [
                "layer": property("string", "Switch layer exact name (or use layer_id)."),
                "layer_id": property("string", "Switch layer UUID from studio_2d_get_state."),
                "child": property("string", "Child layer exact name or UUID to show."),
                "frame": property("integer", "Frame for the switch key (default start_frame)."),
                "keys": arrayProperty("Replace the switch track with [{frame, child}] keys."),
                "clear": property("boolean", "Remove all switch keys so the first child shows."),
            ],
            destructive: true
        ),
        tool(
            "studio_2d_set_timing",
            "Set fps/start_frame/end_frame, and/or change one cel's hold (layer + frame + hold_frames; later cels on the layer shift, the last cel's hold grows the timeline).",
            properties: [
                "fps": property("number", "Timeline frame rate."),
                "start_frame": property("integer", "Inclusive start frame."),
                "end_frame": property("integer", "Inclusive end frame."),
                "layer": property("string", "Layer exact name for a hold change."),
                "layer_id": property("string", "Layer UUID for a hold change."),
                "frame": property("integer", "Frame the cel starts on, for a hold change."),
                "hold_frames": property("integer", "New hold length in frames for that cel."),
            ],
            destructive: true
        ),
        tool(
            "studio_2d_export_celpack",
            "Export a .celpack JSON manifest (layers, cels, holds, mirror-lag links, referenced asset files) to an absolute path. Existing files require overwrite=true.",
            properties: [
                "path": property("string", "Absolute output path for the celpack JSON."),
                "overwrite": property("boolean", "Set true to replace an existing file."),
            ],
            required: ["path"],
            destructive: true
        ),
        tool(
            "studio_2d_build_scene",
            "Build a complete 2D scene in one call from a structured description and make it the open document. scene = {name, width, height, fps, start_frame, end_frame, background_color, camera:[{frame,center:[x,y],zoom,rotation,interpolation}], look: glass-lung / none /{grain,gate_weave,halation,vignette,grade,saturation,contrast}, layers:[{name, kind, parent, opacity, visible, parallax, follow:{source, delay_frames}, switch_keys:[{frame, child}], cels:[{frame, hold, shapes:[...], images:[{path,x,y,width,height,opacity}]}]}]}. Layers draw back-to-front in list order; layer names must be unique; mirror layers use follow and have no cels. A switch layer (kind \"switch\") has no cels: give its alternative drawings parent=<switch name> and use switch_keys to choose which child shows from each frame (first child shows before the first key). Coordinates are stage pixels, origin top-left, y down; colors are hex or [r,g,b,a]. Optionally saves to path (.toon2d). Replacing the current document requires confirm_discard=true.",
            properties: [
                "scene": objectProperty("The structured scene description object."),
                "scene_json": property("string", "The scene description as a JSON string (alternative to scene)."),
                "path": property("string", "Optional absolute .toon2d path to save to."),
                "overwrite": property("boolean", "Set true to replace an existing file at path."),
                "confirm_discard": property("boolean", "Set true to replace the current 2D document."),
            ],
            destructive: true
        ),
        tool(
            "studio_2d_import_video",
            "Import a video clip as cels on twos: extracts PNG frames beside the .toon2d (AVFoundation, works live and headless) and imports them as a raster sequence held 2 frames each at 24 fps. This is the fastest way to match generated Glass Lung footage — its own frames become the drawings. Without path, returns the extraction plan only (needs duration_seconds).",
            properties: [
                "path": property("string", "Absolute path to the video file (mp4/mov)."),
                "layer": property("string", "Layer exact name (default top layer)."),
                "layer_id": property("string", "Layer UUID from studio_2d_get_state."),
                "frame": property("integer", "First timeline frame (default start_frame)."),
                "drawing_fps": property("number", "Drawings per second (default 12 = on twos)."),
                "base_name": property("string", "Extracted PNG name prefix (default video name)."),
                "output_directory": property("string", "Where extracted PNGs go (default beside the .toon2d)."),
                "duration_seconds": property("number", "Plan-only mode: source duration when no path is given."),
                "source_fps": property("number", "Plan-only mode: source frame rate (default 24)."),
            ],
            destructive: true
        ),
        tool(
            "studio_2d_import_sheet",
            "Slice a production sheet into panel cels in reading order (default Dylan's 12-panel 4x3 sheets with header + labels) and import as a raster sequence on twos. Panel PNGs land beside the .toon2d. Without path, returns slicing geometry only.",
            properties: [
                "path": property("string", "Absolute path to the sheet image (png/jpg)."),
                "layer": property("string", "Layer exact name (default top layer)."),
                "layer_id": property("string", "Layer UUID from studio_2d_get_state."),
                "frame": property("integer", "First timeline frame (default start_frame)."),
                "hold": property("integer", "Frames each panel holds (default 2 = on twos)."),
                "columns": property("integer", "Panel columns (default 4)."),
                "rows": property("integer", "Panel rows (default 3)."),
                "margin_x": property("number", "Edge margin fraction (default 0.02)."),
                "margin_y": property("number", "Edge margin fraction (default 0.02)."),
                "header_fraction": property("number", "Header strip fraction of height (default 0.09)."),
                "label_fraction": property("number", "Per-panel label fraction (default 0.16)."),
                "gutter_fraction": property("number", "Gutter fraction of cell (default 0.04)."),
                "base_name": property("string", "Panel PNG name prefix (default sheet name)."),
                "output_directory": property("string", "Where panel PNGs go (default beside the .toon2d)."),
            ],
            destructive: true
        ),
        tool(
            "studio_2d_set_camera",
            "Set the camera move: keys = [{frame, center:[x,y], zoom, rotation, interpolation: constant|linear|ease}] in stage pixels (zoom 1 = full stage; push-in = zoom rising). Optional layer_parallax {layerName: 0...2} for multiplane (background 0.5, foreground 1). clear=true removes the move. Timeline grows to cover the last key.",
            properties: [
                "keys": arrayProperty("Camera keyframes, e.g. [{\"frame\":0,\"center\":[960,540],\"zoom\":1},{\"frame\":47,\"center\":[900,520],\"zoom\":1.18}]"),
                "layer_parallax": objectProperty("Map of layer name/UUID to parallax factor 0...2."),
                "clear": property("boolean", "Remove all camera keys."),
            ],
            destructive: true
        ),
        tool(
            "studio_2d_set_look",
            "Set the film look: look = \"glass-lung\" (grain, gate weave, halation, vignette, teal/amber grade), \"none\", or a settings object {grain, gate_weave, halation, vignette, grade, saturation, contrast, seed}. Applies in the canvas preview and movie export.",
            properties: [
                "look": anyProperty("\"glass-lung\" / \"none\" string, or a settings object {grain, gate_weave, halation, vignette, grade, saturation, contrast, seed}; or pass settings fields directly."),
                "grain": property("number", "Grain amount 0...1."),
                "gate_weave": property("number", "Gate weave pixels 0...16."),
                "halation": property("number", "Halation/bloom glow 0...1."),
                "vignette": property("number", "Vignette 0...1."),
                "grade": property("number", "Teal shadows / amber highlights strength 0...1."),
                "saturation": property("number", "Saturation 0...3 (1 = unchanged)."),
                "contrast": property("number", "Contrast 0...3 (1 = unchanged)."),
                "seed": property("integer", "Grain/weave seed (deterministic per frame)."),
            ],
            destructive: true
        ),
        tool(
            "studio_2d_export_movie",
            "Render the 2D document to a PNG sequence + H.264 MP4 (raster cels, paint fills, camera/parallax, film look; every audible audio-track clip is mixed in with volume/pan/fades/loop, and the response reports has_audio/audio_tracks/audio_clips). Works live and headless. Long exports stream in bounded batches and replace the destination only on success. Without path, returns the render plan only. Existing MP4 requires overwrite=true.",
            properties: [
                "path": property("string", "Absolute output .mp4 path."),
                "frames_directory": property("string", "PNG sequence folder (default <movie>-frames beside the MP4)."),
                "start_frame": property("integer", "First frame (default document start)."),
                "end_frame": property("integer", "Last frame (default document end)."),
                "width": property("integer", "Output width, even (default stage width)."),
                "height": property("integer", "Output height, even (default stage height)."),
                "overwrite": property("boolean", "Replace an existing MP4."),
            ],
            destructive: true
        ),

        // MARK: AI Copilot request loop
        //
        // The studio has no image-generation API. The Copilot panel
        // writes request packages (brief.md with character locks,
        // palette, format rules + request.json + references/) under
        // <project>/copilot-requests/. An external AI lists/gets a
        // request, generates the cels into its results/ folder
        // (cel_001, cel_002, …), then fulfills to import them on twos.
        tool(
            "studio_2d_copilot_list_requests",
            "List AI Copilot request packages in a project folder (copilot-requests/): scene, action (key-cels/inbetweens/background/cleanup), description, character lock, cel count, target layer/frame, status, and how many result images are waiting. Works with no document open; defaults to the open document's folder.",
            properties: [
                "project_directory": property("string", "Absolute project folder containing copilot-requests/ (default: open document's folder)."),
            ]
        ),
        tool(
            "studio_2d_copilot_get_request",
            "Read one Copilot request package in full, including the generation brief (character locks, Glass Lung palette, 16:9 full-frame format, no-text rule, reference list) and the references/results folder paths. Generate the requested cels into results/ as cel_001, cel_002, … then call studio_2d_copilot_fulfill.",
            properties: [
                "request_path": property("string", "Absolute path to the request package folder (or its request.json)."),
            ],
            required: ["request_path"]
        ),
        tool(
            "studio_2d_copilot_fulfill",
            "Fulfill a Copilot request: import the generated result images (package results/ folder, or result_paths) as cels on twos onto the target layer/frame from the request, and mark the package fulfilled. Live: imports into the open 2D document. Headless/no document open: opens the request's document_path (or scene_path), imports, and saves back unless save=false.",
            properties: [
                "request_path": property("string", "Absolute path to the request package folder (or its request.json)."),
                "result_paths": arrayProperty("Explicit absolute result image paths in story order (default: images in the package results/ folder)."),
                "results_directory": property("string", "Folder of result images to import in name order."),
                "scene_path": property("string", "Absolute .toon2d to open and fulfill into when no document is open."),
                "layer": property("string", "Target layer exact name (default: request target layer, else Cels)."),
                "layer_id": property("string", "Target layer UUID."),
                "frame": property("integer", "First frame (default: request target frame)."),
                "hold": property("integer", "Frames each cel holds (default: request hold, 2 = on twos)."),
                "save": property("boolean", "Save the scene file after importing (default true when fulfill opened the file itself)."),
            ],
            destructive: true
        ),
        tool(
            "studio_2d_sculpt",
            "Sculpt a cel after drawing: stroke points and raster-image cels (mesh warp stored on the image) both bend — push points near center by delta with smooth falloff (radius), smooth them toward their neighbors, or pinch them toward the center. Coordinates are stage pixels. Creates a cel at frame if the drawing is held from earlier.",
            properties: [
                "layer": property("string", "Layer exact name (or use layer_id)."),
                "layer_id": property("string", "Layer UUID from studio_2d_get_state."),
                "frame": property("integer", "Frame whose cel to sculpt (default start_frame)."),
                "center": arrayProperty("[x, y] sculpt center in stage pixels."),
                "delta": arrayProperty("[dx, dy] push direction/distance (push mode)."),
                "radius": property("number", "Falloff radius in stage pixels (default 80)."),
                "strength": property("number", "Strength 0...2 (default 1)."),
                "mode": enumeration(["push", "smooth", "pinch"]),
            ],
            required: ["center"],
            destructive: true
        ),
        tool(
            "studio_2d_flood_fill",
            "Flood-fill inside ink outlines on a cel (the bucket tool) at full stage resolution: rasterizes strokes/fills and decoded raster-image cels (JPEG/PNG via ImageIO, warp applied), fills the enclosed region at point with gap-closing so small line gaps do not leak, stores a mask fill under the lines. Tile-parallel across cores.",
            properties: [
                "layer": property("string", "Layer exact name (or use layer_id)."),
                "layer_id": property("string", "Layer UUID from studio_2d_get_state."),
                "frame": property("integer", "Frame whose cel to fill (default start_frame)."),
                "point": arrayProperty("[x, y] inside the outline, stage pixels."),
                "color": property("string", "Fill color: hex, palette name, or [r,g,b,a]."),
                "tolerance": property("integer", "Color match tolerance 0...255 (default 40)."),
                "gap_close": property("integer", "Line-gap sealing radius in stage pixels (default 4)."),
            ],
            required: ["point", "color"],
            destructive: true
        ),
        tool(
            "studio_2d_add_fx",
            "Add a procedural effects layer rendered deterministically per frame in canvas and export: rain, steam (fog), flicker, glow (true halation: blooms bright areas of layers below), or shadow_wipe. Amount 0...1 and speed adjustable; amount_keys keyframe amount; shadow_wipe takes cycle_frames (sweep length) or position_keys [{frame, position, interpolation}] to key the edge directly. Color defaults per preset.",
            properties: [
                "kind": enumeration(["rain", "steam", "flicker", "glow", "shadow_wipe"]),
                "name": property("string", "Unique layer name (default '<Kind> FX')."),
                "amount": property("number", "Effect amount 0...1 (default 0.6)."),
                "speed": property("number", "Effect speed multiplier (default 1)."),
                "color": property("string", "Effect color: hex, palette name, or [r,g,b,a]."),
                "parent": property("string", "Optional parent layer name or UUID."),
                "amount_keys": arrayProperty("[{frame, amount, interpolation}] amount keyframes."),
                "cycle_frames": property("integer", "Shadow Wipe sweep length in frames (default 192; ignored with position_keys)."),
                "position_keys": arrayProperty("[{frame, position, interpolation}] Shadow Wipe edge keys 0...1."),
            ],
            destructive: true
        ),
        tool(
            "studio_2d_set_transform_key",
            "Set or delete a layer transform keyframe (peg/motion): position [x,y], rotation degrees, scale [x,y], pivot [x,y] at frame, with easing to the next key (hold, linear, ease_in, ease_out, ease_in_out; default ease_in_out). Omitted fields keep the layer's current interpolated value. delete=true removes the key at frame. The motion path previews on canvas when the layer is selected.",
            properties: [
                "layer": property("string", "Layer exact name (or use layer_id)."),
                "layer_id": property("string", "Layer UUID from studio_2d_get_state."),
                "frame": property("integer", "Keyframe frame (default start_frame)."),
                "position": arrayProperty("[x, y] stage pixels."),
                "rotation": property("number", "Rotation in degrees."),
                "scale": arrayProperty("[scale_x, scale_y]."),
                "pivot": arrayProperty("[x, y] pivot in stage pixels."),
                "interpolation": enumeration(["hold", "linear", "ease_in", "ease_out", "ease_in_out"]),
                "delete": property("boolean", "Delete the key at frame instead of setting it."),
            ],
            destructive: true
        ),
        tool(
            "studio_2d_audio_list",
            "List the 2D scene audio timeline: Dialogue/Music/SFX/Ambience + custom tracks with clips (start/trim/duration/volume/pan/fades/loop/mute), markers/cues, master volume, normalize, assemble crossfade, and truthful mix status (has_audio, audible/missing clip counts, peak gain estimate).",
            properties: [:]
        ),
        tool(
            "studio_2d_audio_add_clip",
            "Add an audio clip to a track (Dialogue/Music/SFX/Ambience by name or kind, or a new custom track name). Frames are timeline frames at the document fps. Path may be absolute (stored relative when portable) or document-relative. Optional master_volume/normalize update the mix section.",
            properties: [
                "path": property("string", "Audio file path (absolute or document-relative)."),
                "track": property("string", "Track name or kind: dialogue/music/sfx/ambience/custom name (default Music)."),
                "track_id": property("string", "Track UUID from studio_2d_audio_list."),
                "create_track": property("boolean", "Create the named track when missing (default true)."),
                "name": property("string", "Clip display name (default file name)."),
                "start_frame": property("integer", "First timeline frame (default start_frame)."),
                "duration_frames": property("integer", "Timeline duration in frames (default source duration or scene length)."),
                "source_duration_frames": property("integer", "Source file length in timeline frames, when known."),
                "trim_in_frames": property("integer", "Frames trimmed from the source head."),
                "trim_out_frames": property("integer", "Frames trimmed from the source tail."),
                "volume": property("number", "Linear gain 0...2 (default 1)."),
                "pan": property("number", "Pan -1 (left) ... 1 (right), default 0."),
                "fade_in_frames": property("integer", "Fade-in length in frames."),
                "fade_out_frames": property("integer", "Fade-out length in frames."),
                "muted": property("boolean", "Start muted."),
                "loop": property("boolean", "Loop the trimmed segment to fill duration_frames."),
                "master_volume": property("number", "Also set master volume 0...2."),
                "normalize": property("boolean", "Also set loudness normalize on export."),
            ],
            required: ["path"],
            destructive: true
        ),
        tool(
            "studio_2d_audio_add_marker",
            "Add a named marker/cue at a timeline frame (line starts, SFX hits). Markers show in the Audio panel cue list with Prev/Next jump.",
            properties: [
                "name": property("string", "Cue name, e.g. 'Kai line 2'."),
                "frame": property("integer", "Timeline frame (default start_frame)."),
                "note": property("string", "Optional cue note."),
            ],
            required: ["name"],
            destructive: true
        ),
    ]

    static func makeServer(executor: StudioMCPToolExecutor) async -> Server {
        let server = Server(
            name: "toon-studio",
            version: "1.0.0",
            title: "Toon Studio",
            instructions: "Control the Toon Studio scene editor, episode projects, timeline and renderer, plus 2D cel animation. For 3D, read studio_get_state and studio_get_scene_document before changing a scene. For 2D, read studio_2d_get_state first; draw whole scenes with studio_2d_build_scene or cel by cel with studio_2d_draw (stage pixels, origin top-left, y down; layers by exact name; drawings on twos hold 2 frames at 24 fps; mirror layers lag the identical cel, expression never changes; switch layers hold child alternatives and studio_2d_set_switch keys which child shows). Look pipeline: studio_2d_import_video turns a generated clip into cels on twos, studio_2d_set_camera adds push-ins/multiplane, studio_2d_set_look applies the Glass Lung film finish, studio_2d_export_movie renders PNGs + MP4. AI Copilot: the studio cannot generate images itself; the Copilot panel writes request packages (brief + locks + references) under copilot-requests/ — use studio_2d_copilot_list_requests / studio_2d_copilot_get_request to read one, generate the cels into its results/ folder, then studio_2d_copilot_fulfill imports them on twos. Pro animation: studio_2d_sculpt pushes/smooths/pinches stroke points and raster cels (mesh warp), studio_2d_flood_fill buckets inside ink outlines at full resolution (raster cels decoded), studio_2d_add_fx adds rain/steam/flicker/glow (true halation)/shadow_wipe (cycle_frames or position_keys) layers, studio_2d_set_transform_key keys layer motion with easing (hold/linear/ease_in/ease_out/ease_in_out). Audio: studio_2d_audio_list reads tracks/clips/markers/mix status, studio_2d_audio_add_clip places dialogue/music/SFX/ambience clips (trim/volume/pan/fades/loop), studio_2d_audio_add_marker adds cues; exports mix every audible track."
        )
        await server.withMethodHandler(ListTools.self) { _ in
            .init(tools: tools)
        }
        await server.withMethodHandler(CallTool.self) { parameters in
            await executor.execute(tool: parameters.name, arguments: parameters.arguments ?? [:])
        }
        return server
    }

    private static func tool(
        _ name: String,
        _ description: String,
        properties: [String: Value] = [:],
        required: [String] = [],
        destructive: Bool = false
    ) -> Tool {
        var schema: [String: Value] = [
            "type": .string("object"),
            "properties": .object(properties),
        ]
        if !required.isEmpty {
            schema["required"] = .array(required.map(Value.string))
        }
        return Tool(
            name: name,
            description: description,
            inputSchema: .object(schema),
            annotations: .init(
                readOnlyHint: !destructive,
                destructiveHint: destructive,
                openWorldHint: false
            )
        )
    }

    private static func property(_ type: String, _ description: String) -> Value {
        .object([
            "type": .string(type),
            "description": .string(description),
        ])
    }

    private static func enumeration(_ values: [String]) -> Value {
        .object([
            "type": .string("string"),
            "enum": .array(values.map(Value.string)),
        ])
    }

    private static func arrayProperty(_ description: String) -> Value {
        .object([
            "type": .string("array"),
            "description": .string(description),
        ])
    }

    private static func objectProperty(_ description: String) -> Value {
        .object([
            "type": .string("object"),
            "description": .string(description),
        ])
    }

    private static func anyProperty(_ description: String) -> Value {
        .object(["description": .string(description)])
    }

    private static func colorProperty(_ description: String) -> Value {
        .object([
            "description": .string(
                description + " \"#RRGGBB\"/\"#RRGGBBAA\" hex or [r, g, b] / [r, g, b, a] with components 0...1."
            ),
        ])
    }
}

protocol StudioMCPToolExecutor: Sendable {
    func execute(tool: String, arguments: [String: Value]) async -> CallTool.Result
}

struct LiveStudioExecutor: StudioMCPToolExecutor {
    func execute(tool: String, arguments: [String: Value]) async -> CallTool.Result {
        do {
            let argumentsData = try JSONEncoder().encode(arguments)
            let request = StudioBridgeRequest(tool: tool, arguments: argumentsData)
            let response = try await Task.detached {
                try StudioBridgeClient.send(request)
            }.value

            if let error = response.error {
                return .init(content: [.text(text: error, annotations: nil, _meta: nil)], isError: true)
            }
            guard let result = response.result,
                  let text = String(data: result, encoding: .utf8) else {
                return .init(
                    content: [.text(text: "Toon Studio returned no result.", annotations: nil, _meta: nil)],
                    isError: true
                )
            }
            return .init(content: [.text(text: text, annotations: nil, _meta: nil)], isError: false)
        } catch {
            return .init(
                content: [.text(text: error.localizedDescription, annotations: nil, _meta: nil)],
                isError: true
            )
        }
    }
}
