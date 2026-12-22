import Foundation
import MCP
import Security
import StudioMCPBridge
import ToonCore

enum StudioMCPServer {
    static let tools: [Tool] = coreTools + editingTools

    private static let coreTools: [Tool] = [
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
            "Render a still PNG from the current shot camera and return the picture (scaled to fit 1280 px; the saved file is full size).",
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
        tool(
            "studio_export_movie",
            "Render the episode cut from studio_movie_timeline, with its audio, to a finished .mov. Returns at once; follow it with studio_render_status and stop it with studio_cancel_render.",
            properties: [
                "output_path": property("string", "Absolute path ending in .mov."),
                "overwrite": property("boolean", "Set true to replace an existing movie."),
            ],
            required: ["output_path"],
            destructive: true
        ),
        tool("studio_render_status", "Read render or movie export progress, output path and any error."),
        tool("studio_cancel_render", "Cancel the active render or movie export between frames.", destructive: true),
        tool("studio_undo", "Undo the last edit to the open 3D scene. Switching shots or opening a scene starts a new history; project-level changes such as the movie timeline are not included.", destructive: true),
        tool("studio_redo", "Redo the last undone edit to the open 3D scene.", destructive: true),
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
        // shade + shade_offset (two-tone cel shadow), line_width (4),
        // fill_gradient ({type:"linear",from,to,stops} or
        // {type:"radial",center,radius,stops}), clip_polygon ([[x,y]...]
        // clips fills and strokes), smooth (true = Catmull-Rom curve for
        // polygon/polyline/stroke), pressures (0...1 per point tapers a
        // plain outline or polyline into a variable-width ink ribbon).
        // Colors may use named roles from the active project palette; the
        // built-in Glass Lung names are available in its default template.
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
            "studio_2d_get_palette",
            "Read the active project palette and its named color roles."
        ),
        tool(
            "studio_2d_set_palette",
            "Select a built-in palette template or edit the current project palette. Palette changes affect new artwork only; existing art is never recolored automatically.",
            properties: [
                "template": enumeration(["Glass Lung", "Classic Anime", "Monochrome"]),
                "name": property("string", "Optional display name for the project palette."),
                "colors": arrayProperty("Replace all swatches with [{name, hex}, ...]."),
                "color": objectProperty("Add or update one named swatch: {name, hex}."),
                "remove_color": property("string", "Remove one swatch by name."),
            ],
            destructive: true
        ),
        tool(
            "studio_2d_audit_palette",
            "Audit vector artwork colors against the active palette and list exact swatches that are not present. Raster image pixels are not scanned.",
            destructive: false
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
                "background_color": colorProperty("Stage background color; may use a name from the selected palette."),
                "palette": anyProperty("Optional built-in template name (Glass Lung, Classic Anime, Monochrome) or project palette object {name, colors:[{name,hex}]} ."),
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
            "Add a drawing, cutout or switch layer. Names must be unique (MCP addresses layers by name). Shapes in a cel paint in order, so later shapes cover earlier ones (under_lines:true keeps a fill beneath the lines already drawn). Layers draw back-to-front in list order; new layers go on top. A switch layer (kind \"switch\") holds child layers as alternatives; give the children parent=<switch name> and choose one per frame with studio_2d_set_switch. Switch layers have no cels of their own.",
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
            "Draw shapes and brush strokes onto a layer at a frame — the main way an AI draws a cel. Coordinates are stage pixels, origin top-left, y down. Shapes: line{from,to}, polyline/polygon{points:[[x,y]...]}, rectangle{x,y,width,height}, ellipse{center,radius_x,radius_y}, circle{center,radius}; each takes color (hex, palette name like kai-jacket, or [r,g,b,a]), fill, shade, line_width. Shape fills also accept fill_gradient: linear{type:\"linear\",from:[x,y],to:[x,y],stops:[{offset:0...1,color}]} or radial{type:\"radial\",center:[x,y],radius,stops}; use gradient stops for soft lighting, sky haze and metal sheen. Any shape can take clip_polygon:[[x,y]...] to clip its fills and outlines to a shape mask, smooth:true to bend polygon/polyline/stroke control points into a Catmull-Rom curve, and pressures:[0...1 per point] on a plain outline or polyline (line_width + pressures, no brush) to taper ink from thin to thick to thin. For painterly hand-drawn art use stroke{points:[[x,y] or [x,y,pressure]...], color, brush:{kind: ink|grease|paint|airbrush|eraser, size, density 0...1, hardness 0...1, spacing, seed}} — grease pencil and paint stamp textured dabs, eraser removes paint in its cel. Shapes may also take brush for their outline. Shapes paint in order: a filled shape covers the fills and outlines of the shapes before it. To color in line art that is already drawn, give the filled shape under_lines:true. Reuse parts with {type:\"symbol\",name,at:[x,y],rotation,scale,flip_x} after studio_2d_define_symbol. Check work with studio_2d_render_preview grid=100. The document end grows to cover frame+hold (hold default 2 = on twos).",
            properties: [
                "layer": property("string", "Layer exact name (or use layer_id)."),
                "layer_id": property("string", "Layer UUID from studio_2d_get_state."),
                "frame": property("integer", "Timeline frame the cel starts on (default start_frame)."),
                "hold": property("integer", "Frames the drawing holds (default 2)."),
                "mode": enumeration(["append", "replace_strokes", "replace_cel"]),
                "shapes": arrayProperty(
                    "Shape/stroke objects to draw, in order. Examples: [{\"type\":\"ellipse\",\"center\":[960,500],\"radius_x\":90,\"radius_y\":110,\"color\":\"#0B1114\",\"fill\":\"#D9BBA6\"}] or a softened face with a gradient and clip: {\"type\":\"polygon\",\"smooth\":true,\"points\":[[800,300],[950,280],[1040,420],[860,460]],\"fill_gradient\":{\"type\":\"linear\",\"from\":[800,280],\"to\":[1040,460],\"stops\":[{\"offset\":0,\"color\":\"#F2C9B0\"},{\"offset\":1,\"color\":\"#8C4A3E\"}]},\"clip_polygon\":[[760,250],[1100,250],[1100,520],[760,520]],\"color\":\"ink\",\"line_width\":5,\"pressures\":[0.3,0.9,0.7,0.4]} or a grease-pencil stroke [{\"type\":\"stroke\",\"color\":\"ink\",\"points\":[[700,300,0.3],[960,260,0.9],[1220,320,0.4]],\"brush\":{\"kind\":\"grease\",\"size\":16,\"density\":0.85}}]"
                ),
            ],
            required: ["shapes"],
            destructive: true
        ),
        tool(
            "studio_2d_define_symbol",
            "Define a reusable part (hand, head, eye, prop, tree) once and place it in any drawing, so it looks the same in every pose and frame. shapes are the same shape objects studio_2d_draw takes, drawn in the part's own coordinates with [0,0] as its pivot (the joint it turns around, e.g. the wrist for a hand). Place it in studio_2d_draw with {\"type\":\"symbol\",\"name\":\"hand\",\"at\":[x,y],\"rotation\":deg,\"scale\":1 or [sx,sy],\"flip_x\":true}. Symbols may place other symbols. Redefining a name replaces it for future draws (existing cels keep their shapes); delete=true removes it. Names are listed in studio_2d_get_state.",
            properties: [
                "name": property("string", "Symbol name, e.g. hero-hand-open."),
                "shapes": arrayProperty("Shapes in local coordinates around the [0,0] pivot."),
                "delete": property("boolean", "Remove the symbol."),
            ],
            required: ["name"],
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
            "studio_2d_add_text",
            "Render styled text or a title card (font, size, fill color, outline, drop shadow, letter tracking, rotation) with system fonts to a transparent PNG under <scene>/generated/ and place it as a raster cel on a drawing layer (created if missing) at frame, held for `hold` frames. x/y are the top-left of the rendered text box in stage pixels (default: centered on the stage); width/height are the rendered box size in stage pixels. Pass parallax 0 to keep the title frame-locked during camera moves. Existing layer cels at other frames are kept; add several calls to fade a title in or out with different opacity.",
            properties: [
                "text": property("string", "Text to draw (single line)."),
                "layer": property("string", "Target drawing layer name (default Text; created if missing, no cel added)."),
                "parallax": property("number", "Parallax for a newly created layer 0...2 (default 1; use 0 for frame-locked titles)."),
                "frame": property("integer", "Timeline frame for the text cel (default start_frame)."),
                "hold": property("integer", "Frames the text holds (default 12)."),
                "x": property("number", "Left edge of the text box in stage pixels (default centered)."),
                "y": property("number", "Top edge of the text box in stage pixels (default centered)."),
                "font": property("string", "Font name (default AvenirNext-HeavyItalic; any macOS font, e.g. Impact, Futura-CondensedExtraBold, HiraginoSans-W9)."),
                "size": property("number", "Font size in pixels (default 120)."),
                "color": colorProperty("Fill color: hex, palette name, or [r,g,b,a] (default #FFFFFF)."),
                "outline_color": colorProperty("Outline color (used when outline_width > 0; default #0B1114)."),
                "outline_width": property("number", "Outline thickness in pixels (default 0 = no outline)."),
                "shadow_color": colorProperty("Optional drop-shadow color (default none)."),
                "shadow_offset": arrayProperty("[dx, dy] drop-shadow offset in pixels (default [0, 0])."),
                "tracking": property("number", "Extra letter spacing in pixels (default 0)."),
                "rotation": property("number", "Clockwise rotation in degrees (default 0)."),
                "opacity": property("number", "Cel opacity 0...1 (default 1)."),
                "output_directory": property("string", "Absolute folder for the PNG (default <scene folder>/generated)."),
            ],
            required: ["text"],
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
            "Build a complete 2D scene in one call from a structured description and make it the open document. scene = {name, width, height, fps, start_frame, end_frame, background_color, camera:[{frame,center:[x,y],zoom,rotation,interpolation}], look: glass-lung / none /{grain,gate_weave,halation,vignette,grade,saturation,contrast}, layers:[{name, kind, parent, opacity, visible, parallax, follow:{source, delay_frames}, switch_keys:[{frame, child}], cels:[{frame, hold, shapes:[...], images:[{path,x,y,width,height,opacity}]}]}]}. Shape types: line, polyline, polygon, rectangle, ellipse, circle, stroke. Shapes accept color (outline), fill, shade + shade_offset (two-tone shadow), line_width, brush, fill_gradient ({type:\"linear\",from,to,stops} or {type:\"radial\",center,radius,stops} with stops [{offset,color}]), clip_polygon ([[x,y]...] clips that shape's fills and strokes), smooth (true = Catmull-Rom curve through polygon/polyline/stroke points) and pressures (0...1 per point to taper plain outlines/polylines into variable-width ink; stroke points may also be [x,y,pressure]). Layers draw back-to-front in list order; layer names must be unique; mirror layers use follow and have no cels. A switch layer (kind \"switch\") has no cels: give its alternative drawings parent=<switch name> and use switch_keys to choose which child shows from each frame (first child shows before the first key). Coordinates are stage pixels, origin top-left, y down; colors are hex or [r,g,b,a]. Optionally saves to path (.toon2d). Replacing the current document requires confirm_discard=true.",
            properties: [
                "scene": objectProperty("The structured scene description object; optional palette is {name, colors:[{name,hex}]} and named colors resolve against it."),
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

        // MARK: AI Copilot
        //
        // The Copilot panel generates cels directly with Google Gemini
        // (Nano Banana) or OpenAI (GPT Image) using a key from the panel
        // (macOS Keychain) or the environment, then imports them on twos.
        // Request packages still live under <project>/copilot-requests/
        // (brief.md + request.json + references/ + results/). MCP tools
        // list/get requests, generate them directly with the server's
        // GEMINI_API_KEY / OPENAI_API_KEY, or fulfill external results.
        tool(
            "studio_2d_copilot_list_requests",
            "List AI Copilot request packages in a project folder (copilot-requests/): scene, action (key-cels/inbetweens/background/cleanup), description, character lock, cel count, target layer/frame, status, and how many result images are waiting. Works with no document open; defaults to the open document's folder.",
            properties: [
                "project_directory": property("string", "Absolute project folder containing copilot-requests/ (default: open document's folder)."),
            ]
        ),
        tool(
            "studio_2d_copilot_get_request",
            "Read one Copilot request package in full, including the generation brief (character locks, Glass Lung palette, 16:9 full-frame format, no-text rule, reference list) and the references/results folder paths. Call studio_2d_copilot_generate to make the cels in the studio with Gemini/OpenAI, or generate them yourself into results/ as cel_001, cel_002, … then call studio_2d_copilot_fulfill.",
            properties: [
                "request_path": property("string", "Absolute path to the request package folder (or its request.json)."),
            ],
            required: ["request_path"]
        ),
        tool(
            "studio_2d_copilot_generate",
            "Generate and import the cels for a Copilot request package with an image model: reads the request, calls Google Gemini (Nano Banana) or OpenAI (GPT Image) for each cel with the package references attached, writes results/cel_001, cel_002, … into the package, then fulfills onto the target layer/frame on twos. API key resolution: MCP server environment (GEMINI_API_KEY / OPENAI_API_KEY) first, then the Copilot panel macOS Keychain; api_key argument is deprecated (warned, never logged). provider is gemini or openai (default: first key found), model overrides the default (gemini-nano-banana-3 / gpt-image-2.6-flare). Extra fulfill options: scene_path, layer, layer_id, frame, hold, save.",
            properties: [
                "request_path": property("string", "Absolute path to the request package folder (or its request.json)."),
                "provider": enumeration(["gemini", "openai"]),
                "api_key": property("string", "DEPRECATED: prefer GEMINI_API_KEY / OPENAI_API_KEY in the server environment or the Copilot panel Keychain. Tool-call keys may be retained in client history; used once, never logged/stored, and the response warns."),
                "model": property("string", "Optional model name override."),
                "scene_path": property("string", "Absolute .toon2d to open and fulfill into when no document is open."),
                "layer": property("string", "Layer exact name to import onto (default: request target layer)."),
                "layer_id": property("string", "Layer UUID to import onto."),
                "frame": property("integer", "First timeline frame to import at (default: request target frame)."),
                "hold": property("integer", "Frames each generated cel holds (default: request hold)."),
                "save": property("boolean", "Headless: save the scene after import (default true)."),
            ],
            required: ["request_path"],
            destructive: true
        ),
        tool(
            "studio_2d_copilot_generate_image",
            "Generate an image with AI Horde from a prompt, save it as PNG under <scene folder>/generated/<timestamp>_<slug>.png, and add it to the open 2D scene centered on a Generated drawing layer at the start frame (or the frame argument). Uses the local-only saved key/settings when present (Application Support/Toon Studio/aihorde.json; registered key defaults to Flux.1-Schnell fp8 (Compact), 1024x576, 4 steps); a blank key uses free anonymous Flux.1-Schnell fp8 (Compact), 512x512, 4 steps. A refused larger request retries once at 512x512. Arguments override saved settings; env AIHORDE_ENDPOINT / AIHORDE_MODEL / AIHORDE_API_KEY / AIHORDE_WIDTH / AIHORDE_HEIGHT / AIHORDE_STEPS / AIHORDE_TIMEOUT_SECONDS also work. Blocks silently while the queue runs; returns saved path, actual width/height, fallback flag, model/seed/worker and scene import result.",
            properties: [
                "prompt": property("string", "Image prompt. Also accepts the form \"generate image: <prompt>\"."),
                "endpoint": property("string", "Optional AI Horde endpoint (default https://aihorde.net/api/v2)."),
                "model": property("string", "Optional model name (default Flux.1-Schnell fp8 (Compact))."),
                "api_key": property("string", "DEPRECATED: prefer AIHORDE_API_KEY in the server environment or the saved local key in Application Support/Toon Studio/aihorde.json (legacy Keychain is a fallback; blank = free anonymous). Tool-call keys may be retained in client history."),
                "width": property("integer", "Optional image width in pixels, snapped to a multiple of 64 (default 1024 with a saved registered key, else 512; refused larger requests retry at 512)."),
                "height": property("integer", "Optional image height in pixels, snapped to a multiple of 64 (default 576 with a saved registered key, else 512; refused larger requests retry at 512)."),
                "steps": property("integer", "Optional sampling steps (default 4)."),
                "timeout_seconds": property("number", "Optional timeout in seconds (default 1200)."),
                "layer": property("string", "Optional target layer name (default Generated; created if missing)."),
                "frame": property("integer", "Optional timeline frame for the raster cel (default current frame, or start_frame)."),
            ],
            required: ["prompt"],
            destructive: true
        ),
        tool(
            "studio_copilot_generate_mesh",
            "Generate a 3D model (.glb) with makemeshes from a prompt, save the GLB and preview PNG under <scene or project folder>/generated/<timestamp>_<slug>.glb and _preview.png, and import the GLB into the open 3D scene (studio_import_asset) when a 3D scene is open. In a 2D project the files are still saved under the scene folder's generated/ and returned, with added_to_scene=false. Defaults: faces=100000, texture_size=2048 (Sharper; 1024 Standard), detail=standard. Key: MAKEMESHES_API_KEY env first, then the Copilot panel macOS Keychain (copilot.makeMeshesKey), then a local-only makemeshes.json key (api_key argument is deprecated). Job queue can take a few minutes; blocks while polling. Env overrides: MAKEMESHES_ENDPOINT / MAKEMESHES_API_KEY / MAKEMESHES_FACES / MAKEMESHES_TEXTURE_SIZE / MAKEMESHES_DETAIL / MAKEMESHES_TIMEOUT_SECONDS.",
            properties: [
                "prompt": property("string", "Model prompt. Also accepts the form \"generate model: <prompt>\"."),
                "faces": property("integer", "Optional face budget: 100000 (Detailed, default) or 20000 (Low-poly)."),
                "texture_size": property("integer", "Optional texture size: 2048 (Sharper, default) or 1024 (Standard)."),
                "detail": enumeration(["standard", "high"]),
                "endpoint": property("string", "Optional makemeshes endpoint (default https://makemeshes.com/api/v1)."),
                "api_key": property("string", "DEPRECATED: prefer MAKEMESHES_API_KEY in the server environment, the Copilot panel Keychain, or the local-only makemeshes.json. Tool-call keys may be retained in client history."),
                "timeout_seconds": property("number", "Optional timeout in seconds (default 1200)."),
            ],
            required: ["prompt"],
            destructive: true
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
        tool(
            "studio_2d_audio_fx",
            "Edit insert effect chains (clip/track/master): parametric EQ, compressor, de-esser, noise gate, noise reduction, reverb, delay (frame-sync), pitch shift, distortion, telephone, limiter. Actions: add (kind + params), preset (dialogue-clean, radio-guard, concrete-hall, dream-memory, telephone-intercom, archive-tape, music-bed, master-youtube, master-film, system-voice), clear, remove, bypass, set_param, move. Preview and export use identical core DSP.",
            properties: [
                "target": enumeration(["clip", "track", "master"]),
                "track": property("string", "Track name/kind when target=track (default Dialogue)."),
                "clip_id": property("string", "Clip UUID when target=clip (default first clip)."),
                "action": enumeration(["add", "preset", "clear", "remove", "bypass", "set_param", "move"]),
                "kind": enumeration(["eq", "compressor", "deesser", "noise_gate", "noise_reduction", "reverb", "delay", "pitch_shift", "distortion", "telephone", "limiter"]),
                "preset": property("string", "Preset id for action=preset."),
                "effect_id": property("string", "Effect UUID for remove/bypass/set_param/move."),
                "index": property("integer", "Effect index in chain (default last)."),
                "param": property("string", "Parameter key for set_param (see studio_2d_audio_list fx params)."),
                "value": property("number", "Parameter value for set_param."),
                "direction": property("integer", "Move direction -1 (earlier) or 1 (later)."),
                "bypassed": property("boolean", "Bypass state for action=bypass."),
            ],
            destructive: true
        ),
        tool(
            "studio_2d_render_preview",
            "VISUAL FEEDBACK: render one frame, or a contact sheet (grid with frame numbers) over a range, and return it as MCP image content plus JSON (frames/size/path) so you can inspect the result, revise, and render again. Defaults: frame=start, contact sheet every 2 frames (on twos) at scale 0.5, film look on. Options: frame or start_frame/end_frame/every, columns, scale, format png|jpeg, look on/off, solo_layer, transparent (alpha), onion (ghost neighbours), grid (coordinate overlay — use it while drawing), output_path to also save the file.",
            properties: [
                "frame": property("integer", "Single frame to render."),
                "start_frame": property("integer", "Contact-sheet first frame."),
                "end_frame": property("integer", "Contact-sheet last frame."),
                "every": property("integer", "Frame step for contact sheet (default 2)."),
                "columns": property("integer", "Contact-sheet columns."),
                "scale": property("number", "Render scale vs stage (default 0.5)."),
                "format": enumeration(["png", "jpeg"]),
                "look": property("boolean", "Apply film look (default true)."),
                "solo_layer": property("string", "Render only this layer (name or UUID)."),
                "transparent": property("boolean", "Transparent background / alpha."),
                "onion": property("boolean", "Ghost previous/next drawings."),
                "grid": property("number", "Overlay a stage-pixel coordinate grid (true = 100 px, or a spacing like 50) with x labels along the top and y labels down the left, drawn through the camera. Use it to see exactly which coordinates to change."),
                "output_path": property("string", "Optional absolute path to also save the image."),
            ]
        ),
        tool(
            "studio_2d_continuity_check",
            "Image-aware continuity check: renders sampled drawings and warns in plain language about palette drift, luminance flicker, silhouette jumps, framing jumps and background changes between consecutive cels, with frame numbers. Use after generating/importing cels, before export.",
            properties: [
                "start_frame": property("integer", "First frame (default start)."),
                "end_frame": property("integer", "Last frame (default end)."),
                "every": property("integer", "Sample step (default 2 = each drawing on twos)."),
                "look": property("boolean", "Check with film look applied (default false = raw cels)."),
                "palette_threshold": property("number", "Palette distance warning threshold 0...1."),
                "luminance_threshold": property("number", "Brightness jump warning threshold."),
            ]
        ),
        tool(
            "studio_2d_references_list",
            "List the scene production reference library (turnarounds, expressions, poses, costume/environment locks with tags). Pass tags to see which references auto-include for a request.",
            properties: [
                "tags": arrayProperty("Optional tag terms to match, e.g. [\"kai\", \"expression\"]."),
            ]
        ),
        tool(
            "studio_2d_references_add",
            "Add a production reference (turnaround/expression/pose/costume/environment/prop/style) with tags and a lock note; matching references auto-include in Copilot request packages. path is an absolute image path stored document-relative when portable. seed_glass_lung=true adds the Glass Lung Kai/Mara/environment locks.",
            properties: [
                "name": property("string", "Reference name."),
                "kind": enumeration(["turnaround", "expression", "pose", "costume", "environment", "prop", "style"]),
                "tags": arrayProperty("Tags for auto-include matching, e.g. [\"kai\", \"always\"]."),
                "lock_note": property("string", "Design lock text that travels into briefs."),
                "path": property("string", "Absolute image path for the reference sheet."),
                "seed_glass_lung": property("boolean", "Seed Glass Lung lock entries instead."),
            ],
            destructive: true
        ),
        tool(
            "studio_2d_audio_automation",
            "Volume/pan automation keys (easing), auto-ducking under dialogue, LUFS mastering target (none/youtube/film/podcast/broadcast), and clip time-stretch rate / pitch semitones.",
            properties: [
                "target": enumeration(["clip", "track"]),
                "track": property("string", "Track name/kind (default Music)."),
                "clip_id": property("string", "Clip UUID when target=clip."),
                "parameter": enumeration(["volume", "pan"]),
                "frame": property("integer", "Automation key frame."),
                "value": property("number", "Volume 0...2 or pan -1...1."),
                "easing": enumeration(["constant", "linear", "ease", "ease_in", "ease_out", "ease_in_out"]),
                "ducking": property("boolean", "Enable auto-duck under dialogue on the track."),
                "ducking_amount_db": property("number", "Duck amount in dB."),
                "loudness_target": enumeration(["none", "youtube", "film", "podcast", "broadcast"]),
                "playback_rate": property("number", "Clip time-stretch rate 0.25...4 (pitch preserved)."),
                "pitch_semitones": property("number", "Clip pitch shift -12...12 (duration preserved)."),
            ],
            destructive: true
        ),
        tool(
            "studio_2d_render_passes",
            "Export transparent PNG layer passes (character/background/FX separated, alpha preserved) for one frame into output_directory (default <scene>/passes/), so one element can be revised without regenerating the whole frame. Returns each pass path + alpha coverage.",
            properties: [
                "frame": property("integer", "Frame to render (default start)."),
                "layer": property("string", "Only this layer (name or UUID)."),
                "output_directory": property("string", "Absolute output folder."),
                "scale": property("number", "Render scale (default 1)."),
                "look": property("boolean", "Apply film look (default false for clean passes)."),
            ],
            destructive: true
        ),
        tool(
            "studio_2d_set_layer_mask",
            "Mask-from-alpha: layer shows only where mask_layer alpha is opaque (invert flips). The mask layer is not drawn itself. clear=true removes the mask. Applies in canvas, preview and export.",
            properties: [
                "layer": property("string", "Layer to mask (name or UUID)."),
                "mask_layer": property("string", "Mask source layer (name or UUID)."),
                "invert": property("boolean", "Invert the mask."),
                "clear": property("boolean", "Remove the mask."),
            ],
            required: ["layer"],
            destructive: true
        ),
        tool(
            "studio_2d_shaders_get",
            "Read the 2D shader stacks: the whole-frame stack and every layer's stack, each entry with id, kind, enabled, strength, threshold, density, direction and color. Optional target=frame|layer (with layer/layer_id) returns just that stack plus available_kinds and their defaults. available_kinds also lists the editable kestrel_ shaders with their code, and custom_shader_reference explains how to write one. Shaders run in Metal in the look pipeline and apply in canvas preview, PNG preview/passes and movie export.",
            properties: [
                "target": enumeration(["frame", "layer"]),
                "layer": property("string", "Layer name or UUID when target=layer."),
                "layer_id": property("string", "Layer UUID when target=layer."),
            ]
        ),
        tool(
            "studio_2d_shader_add",
            "Add a 2D shader. The first seven kinds are fixed effects; the kestrel_ kinds (sky, water, underwater, snow, film grade, texture) are shaders whose code can be edited, and custom takes code you write in source. Goes on the whole frame (target=frame, default) or a layer (target=layer with layer name/UUID). Optional settings: strength 0...1, threshold 0...1, density 0...1, direction -180...180 degrees, color (#RRGGBB, palette name or [r,g,b]), enabled (default true). Stack order is application order (index 0 first, max 32 entries). Undoable in the live app.",
            properties: [
                "kind": enumeration(["outline", "posterize", "bloom", "chromatic_aberration", "speed_lines", "film_grain", "halftone"] + TwoDShaderTemplate.all.map(\.id)),
                "name": property("string", "Name of a custom or kestrel_ shader."),
                "source": property("string", "Metal code of a custom shader: float4 shade(ShaderInput in, Canvas canvas). Read custom_shader_reference in studio_2d_shaders_get first. Code that does not compile is refused with the error."),
                "texture": property("string", "Library texture id for kestrel_texture and custom shaders (studio_list_textures), or \"none\"."),
                "target": enumeration(["frame", "layer"]),
                "layer": property("string", "Layer name or UUID when target=layer."),
                "layer_id": property("string", "Layer UUID when target=layer."),
                "enabled": property("boolean", "Shader on/off (default true)."),
                "strength": property("number", "Effect strength 0...1."),
                "threshold": property("number", "Edge/brightness/darkness threshold 0...1."),
                "density": property("number", "Density 0...1: line thickness, bands, grain size, dot frequency or glow radius."),
                "direction": property("number", "Direction/rotation in degrees, -180...180."),
                "color": colorProperty("Ink or tint color."),
                "parameters": anyProperty("Optional nested object with strength, threshold, density, direction and color."),
            ],
            required: ["kind"],
            destructive: true
        ),
        tool(
            "studio_2d_shader_update",
            "Update one 2D shader in a stack: enabled, strength, threshold, density, direction, color. Address it by id or 0-based index; target=frame (default) or target=layer. A layer shader's id is found on its layer automatically when target is omitted. Pass move_to to reorder it in the stack (e.g. move_to=0 puts it first).",
            properties: [
                "id": property("string", "Shader UUID from studio_2d_shaders_get."),
                "index": property("integer", "0-based stack index when id is not given."),
                "target": enumeration(["frame", "layer"]),
                "layer": property("string", "Layer name or UUID when target=layer."),
                "layer_id": property("string", "Layer UUID when target=layer."),
                "enabled": property("boolean", "Shader on/off."),
                "strength": property("number", "Effect strength 0...1."),
                "threshold": property("number", "Edge/brightness/darkness threshold 0...1."),
                "density": property("number", "Density 0...1."),
                "direction": property("number", "Direction/rotation in degrees, -180...180."),
                "color": colorProperty("Ink or tint color."),
                "move_to": property("integer", "New 0-based stack index (reorders the shader)."),
                "name": property("string", "New name of a custom or kestrel_ shader."),
                "source": property("string", "New Metal code of a custom or kestrel_ shader."),
                "texture": property("string", "Library texture id, or \"none\"."),
            ],
            destructive: true
        ),
        tool(
            "studio_2d_shader_remove",
            "Remove one 2D shader from a stack by id or 0-based index (target=frame default or target=layer). Pass clear=true to empty the stack.",
            properties: [
                "id": property("string", "Shader UUID."),
                "index": property("integer", "0-based stack index."),
                "clear": property("boolean", "Remove every shader from the target stack."),
                "target": enumeration(["frame", "layer"]),
                "layer": property("string", "Layer name or UUID when target=layer."),
                "layer_id": property("string", "Layer UUID when target=layer."),
            ],
            destructive: true
        ),
        tool(
            "studio_2d_shaders_clear",
            "Remove every shader from the whole-frame stack (default) or one layer's stack (target=layer with layer/layer_id).",
            properties: [
                "target": enumeration(["frame", "layer"]),
                "layer": property("string", "Layer name or UUID when target=layer."),
                "layer_id": property("string", "Layer UUID when target=layer."),
            ],
            destructive: true
        ),
    ]


    /// Converts a JSON result carrying image_base64/mime_type into
    /// real MCP image content (text keeps frames/path metadata, the
    /// base64 moves out of the text so it is not duplicated).
    static func withImageContent(_ result: CallTool.Result) -> CallTool.Result {
        guard result.isError != true else { return result }
        var content: [Tool.Content] = []
        for item in result.content {
            guard case .text(let text, _, _) = item,
                  let data = text.data(using: .utf8),
                  var object = try? JSONSerialization.jsonObject(with: data)
                    as? [String: Any],
                  let base64 = object["image_base64"] as? String,
                  !base64.isEmpty else {
                content.append(item)
                continue
            }
            let mime = object["mime_type"] as? String ?? "image/png"
            object.removeValue(forKey: "image_base64")
            if let meta = try? JSONSerialization.data(
                withJSONObject: object, options: [.prettyPrinted, .sortedKeys]) {
                content.append(.text(
                    text: String(decoding: meta, as: UTF8.self),
                    annotations: nil, _meta: nil))
            }
            content.append(.image(
                data: base64, mimeType: mime, annotations: nil, _meta: nil))
        }
        return .init(content: content, isError: result.isError)
    }

    /// Reads a Copilot key from the macOS Keychain (same service the
    /// Copilot panel writes). Never logs the value.
    static func keychainValue(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "ToonStudio.Copilot",
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let value = String(data: data, encoding: .utf8),
              !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        return value
    }

    static func makeServer(executor: StudioMCPToolExecutor) async -> Server {
        let server = Server(
            name: "toon-studio",
            version: "1.0.0",
            title: "Toon Studio",
            instructions: "Control the Toon Studio scene editor, episode projects, timeline and renderer, plus 2D cel animation. For 3D, read studio_list_scene, then use studio_edit_object, studio_edit_light, studio_edit_camera, studio_edit_material, studio_set_render_settings, studio_set_keyframe and studio_rig; studio_movie_timeline edits the episode cut and studio_export_movie renders it. studio_render_frame returns the picture, so look at your work; studio_undo reverts a 3D edit. Use studio_replace_scene_document only for what those cannot do. Correct 2D work with studio_2d_update_layer, studio_2d_edit_cel, studio_2d_erase and studio_2d_undo; studio_2d_puppet_* poses and walks cutout characters; studio_guide explains the app. For 2D, read studio_2d_get_state first; draw whole scenes with studio_2d_build_scene or cel by cel with studio_2d_draw (stage pixels, origin top-left, y down; layers by exact name; drawings on twos hold 2 frames at 24 fps; mirror layers lag the identical cel, expression never changes; switch layers hold child alternatives and studio_2d_set_switch keys which child shows). Shapes support gradient fills, clip polygons, smooth curves and pressure-tapered ink strokes. Look pipeline: studio_2d_import_video turns a generated clip into cels on twos, studio_2d_set_camera adds push-ins/multiplane, studio_2d_set_look applies the Glass Lung film finish, studio_2d_shader_add/studio_2d_shader_update stack 2D anime shaders (outline, posterize, bloom, chromatic_aberration, speed_lines, film_grain, halftone) on the whole frame or a layer, studio_2d_export_movie renders PNGs + MP4. AI Copilot: the Copilot panel can draw request packages directly with Google Gemini (Nano Banana) or OpenAI (GPT Image) using its own API key — request packages (brief + locks + references) live under copilot-requests/. Use studio_2d_copilot_list_requests / studio_2d_copilot_get_request to read one, studio_2d_copilot_generate to generate the cels with GEMINI_API_KEY or OPENAI_API_KEY in the server environment, or generate them yourself into results/ and call studio_2d_copilot_fulfill to import them on twos. Free or keyed image generation: call studio_2d_copilot_generate_image with a prompt (e.g. \"generate image: a foggy harbor at dusk\") — AI Horde reads the local-only saved key and settings from Application Support/Toon Studio/aihorde.json when present (registered key defaults to Flux.1-Schnell fp8 (Compact), 1024x576, 4 steps; blank key uses free anonymous 512x512, 4 steps; a refused larger request retries once at 512x512), saves the PNG under <scene folder>/generated/, and adds it to the open 2D scene on a Generated layer; endpoint, model, width, height, steps and optional api_key are arguments or AIHORDE_* env vars; AIHORDE_API_KEY in the environment overrides the saved key. Pro animation: studio_2d_sculpt pushes/smooths/pinches stroke points and raster cels (mesh warp), studio_2d_flood_fill buckets inside ink outlines at full resolution (raster cels decoded), studio_2d_add_fx adds rain/steam/flicker/glow (true halation)/shadow_wipe (cycle_frames or position_keys) layers, studio_2d_set_transform_key keys layer motion with easing (hold/linear/ease_in/ease_out/ease_in_out). Audio: studio_2d_audio_list reads tracks/clips/markers/mix status, studio_2d_audio_add_clip places dialogue/music/SFX/ambience clips (trim/volume/pan/fades/loop), studio_2d_audio_add_marker adds cues; exports mix every audible track. studio_2d_audio_fx edits clip/track/master insert chains (EQ/comp/de-ess/gate/denoise/reverb/delay/pitch/distortion/telephone/limiter + presets like radio-guard/concrete-hall), studio_2d_audio_automation sets volume/pan keys, ducking, LUFS mastering target and clip rate/pitch; exports mix every audible track through the chains. Visual feedback: after drawing/generating/importing, call studio_2d_render_preview (one frame or contact sheet, returns image content) to inspect your work, revise, and re-render; studio_2d_continuity_check catches palette/flicker/silhouette/framing drift; studio_2d_render_passes exports transparent layer passes; studio_2d_references_list/add manage production locks auto-included in Copilot packages; studio_2d_set_layer_mask masks by layer alpha. 3D models: studio_copilot_generate_mesh (makemeshes) generates a .glb from a prompt, saves the GLB and preview PNG under <scene or project folder>/generated/, and imports the model into the open 3D scene when one is open. Key: MAKEMESHES_API_KEY, the Copilot panel macOS Keychain, or a local-only makemeshes.json. Keys: environment or Keychain only — api_key arguments are deprecated."
        )
        await server.withMethodHandler(ListTools.self) { _ in
            .init(tools: tools)
        }
        await server.withMethodHandler(CallTool.self) { parameters in
            let arguments = parameters.arguments ?? [:]
            if parameters.name == "studio_2d_copilot_generate" {
                return await CopilotGenerateTool.run(
                    arguments: arguments, executor: executor)
            }
            if parameters.name == "studio_2d_copilot_generate_image" {
                return await CopilotGenerateImageTool.run(
                    arguments: arguments, executor: executor)
            }
            if parameters.name == "studio_copilot_generate_mesh" {
                return await CopilotGenerateMeshTool.run(
                    arguments: arguments, executor: executor)
            }
            let result = await executor.execute(tool: parameters.name, arguments: arguments)
            return Self.withImageContent(result)
        }
        return server
    }

    static func tool(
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

    static func property(_ type: String, _ description: String) -> Value {
        .object([
            "type": .string(type),
            "description": .string(description),
        ])
    }

    static func enumeration(_ values: [String]) -> Value {
        .object([
            "type": .string("string"),
            "enum": .array(values.map(Value.string)),
        ])
    }

    static func arrayProperty(_ description: String) -> Value {
        .object([
            "type": .string("array"),
            "description": .string(description),
        ])
    }

    static func objectProperty(_ description: String) -> Value {
        .object([
            "type": .string("object"),
            "description": .string(description),
        ])
    }

    static func anyProperty(_ description: String) -> Value {
        .object(["description": .string(description)])
    }

    static func colorProperty(_ description: String) -> Value {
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

private struct CopilotToolError: LocalizedError {
    var message: String

    init(_ message: String) {
        self.message = message
    }

    var errorDescription: String? { message }
}

/// Handles studio_2d_copilot_generate: calls the image provider with an
/// API key from the server environment (or api_key argument), writes
/// results into the request package, then hands off to the normal COPILOT
/// fulfill path so live and headless import behave identically.
enum CopilotGenerateTool {
    static func run(
        arguments: [String: Value],
        executor: any StudioMCPToolExecutor
    ) async -> CallTool.Result {
        do {
            guard let rawPath = arguments["request_path"]?.stringValue,
                  rawPath.hasPrefix("/") else {
                throw CopilotToolError("request_path must be an absolute path to a request package.")
            }
            var folder = URL(fileURLWithPath: rawPath).standardizedFileURL
            if folder.lastPathComponent == CopilotPackage.requestFileName {
                folder = folder.deletingLastPathComponent()
            }
            let request = try CopilotPackage.load(at: folder)
            var preferredProvider: CopilotImageProvider?
            if let rawProvider = arguments["provider"]?.stringValue,
               !rawProvider.isEmpty {
                guard let provider = CopilotImageProvider(rawValue: rawProvider.lowercased()) else {
                    throw CopilotToolError("provider must be gemini or openai.")
                }
                preferredProvider = provider
            }
            let modelOverride = arguments["model"]?.stringValue ?? ""
            // Safer keys: environment > Keychain > deprecated argument.
            let providers = preferredProvider.map { [$0] }
                ?? [CopilotImageProvider.gemini, .openAI]
            var resolved: (provider: CopilotImageProvider, key: String,
                           source: CopilotKeySource, warning: String?)?
            for provider in providers {
                let r = CopilotKeyPolicy.resolve(
                    environment: CopilotImageConfig.apiKey(for: provider),
                    keychain: StudioMCPServer.keychainValue(
                        account: provider.keychainAccount),
                    argument: arguments["api_key"]?.stringValue)
                if let key = r.key {
                    resolved = (provider, key, r.source, r.warning)
                    break
                }
            }
            guard let resolved else {
                let providerName = preferredProvider?.displayName ?? "Gemini or OpenAI"
                throw CopilotToolError(
                    "No API key for \(providerName). Set GEMINI_API_KEY or "
                    + "OPENAI_API_KEY in the MCP server environment, or save a key "
                    + "in the Copilot panel (macOS Keychain).")
            }
            var config = CopilotImageConfig(
                provider: resolved.provider, apiKey: resolved.key,
                model: modelOverride)
            let keyWarning = resolved.warning
            let keySource = resolved.source.rawValue

            let referencesFolder = folder.appendingPathComponent(
                CopilotPackage.referencesFolderName, isDirectory: true)
            let referenceContents: [URL]
            if let listed = try? FileManager.default.contentsOfDirectory(
                at: referencesFolder, includingPropertiesForKeys: nil
            ) {
                referenceContents = listed
            } else {
                referenceContents = []
            }
            let referenceURLs = referenceContents.filter {
                CopilotPackage.imageExtensions.contains($0.pathExtension.lowercased())
            }.sorted {
                $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent)
                    == .orderedAscending
            }
            let references = referenceURLs.compactMap { url -> CopilotReferenceImage? in
                guard let data = try? Data(contentsOf: url) else { return nil }
                return CopilotReferenceImage(fileName: url.lastPathComponent, data: data)
            }
            let images = try await CopilotImageClient().generateCels(
                for: request, config: config, references: references)
            let resultsFolder = folder.appendingPathComponent(
                CopilotPackage.resultsFolderName, isDirectory: true)
            try FileManager.default.createDirectory(
                at: resultsFolder, withIntermediateDirectories: true)
            var written: [URL] = []
            for (index, image) in images.enumerated() {
                let name = String(format: "cel_%03d", index + 1)
                    + ".\(image.fileExtension)"
                let url = resultsFolder.appendingPathComponent(name)
                try image.data.write(to: url, options: .atomic)
                written.append(url)
            }
            var fulfillArguments: [String: Value] = [
                "request_path": .string(folder.path),
            ]
            for key in ["scene_path", "layer", "layer_id", "frame", "hold", "save"] {
                if let value = arguments[key] { fulfillArguments[key] = value }
            }
            let fulfillResult = await executor.execute(
                tool: "studio_2d_copilot_fulfill", arguments: fulfillArguments)
            if fulfillResult.isError == true { return fulfillResult }
            var message = "Generated \(written.count) cel(s) with "
                + "\(config.provider.displayName) (\(config.resolvedModel), "
                + "key from \(keySource)) and fulfilled \(folder.lastPathComponent)."
            if let keyWarning { message += "\nWarning: " + keyWarning }
            return .init(
                content: [.text(text: message, annotations: nil, _meta: nil)],
                isError: false)
        } catch {
            return .init(
                content: [.text(text: CopilotKeyPolicy.redact(error.localizedDescription), annotations: nil, _meta: nil)],
                isError: true)
        }
    }
}

/// Handles studio_2d_copilot_generate_image: calls AI Horde, saves
/// the PNG under <scene folder>/generated/, then adds it to the open 2D
/// scene on a Generated layer through the normal MCP tools so live and
/// headless import behave the same.
enum CopilotGenerateImageTool {
    static func text(of result: CallTool.Result) -> String {
        for content in result.content {
            if case .text(let text, _, _) = content { return text }
        }
        return ""
    }

    private static func jsonObject(_ text: String) -> [String: Any]? {
        guard let data = text.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private static func intArgument(_ arguments: [String: Value], _ key: String) -> Int? {
        guard let value = arguments[key] else { return nil }
        if let number = value.intValue { return number }
        if let number = value.doubleValue { return Int(number) }
        if let string = value.stringValue { return Int(string) }
        return nil
    }

    private static func doubleArgument(_ arguments: [String: Value], _ key: String) -> Double? {
        guard let value = arguments[key] else { return nil }
        if let number = value.doubleValue { return number }
        if let number = value.intValue { return Double(number) }
        if let string = value.stringValue { return Double(string) }
        return nil
    }

    private static func fallbackScenesFolder() -> URL {
        let environment = ProcessInfo.processInfo.environment
        if let override = environment["TOON_STUDIO_FOLDER"]?
            .trimmingCharacters(in: .whitespacesAndNewlines), !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
                .appendingPathComponent("Scenes", isDirectory: true)
        }
        let fileManager = FileManager.default
        let markers = ["Projects", "Scenes", "Assets", "Renders", "Read Me.txt"]
        // Walk up from the helper bundle to find a Toon Studio workspace
        // (e.g. /Applications/Toon Studio beside the installed app).
        var candidate = Bundle.main.bundleURL.standardizedFileURL
        for _ in 0..<6 {
            if !candidate.path.hasPrefix("/Volumes/"),
               markers.contains(where: {
                   fileManager.fileExists(
                       atPath: candidate.appendingPathComponent($0).path)
               }) {
                return candidate.appendingPathComponent("Scenes", isDirectory: true)
            }
            let parent = candidate.deletingLastPathComponent()
            if parent.path == candidate.path || parent.path == "/" { break }
            candidate = parent
        }
        let installed = URL(fileURLWithPath: "/Applications/Toon Studio/Scenes",
                            isDirectory: true)
        if fileManager.fileExists(atPath: installed.path) { return installed }
        return fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Toon Studio/Scenes", isDirectory: true)
    }

    static func run(
        arguments: [String: Value],
        executor: any StudioMCPToolExecutor
    ) async -> CallTool.Result {
        do {
            guard var prompt = arguments["prompt"]?.stringValue?
                .trimmingCharacters(in: .whitespacesAndNewlines), !prompt.isEmpty else {
                throw CopilotToolError("prompt is required, for example \"a foggy harbor at dusk\".")
            }
            let prefix = "generate image:"
            if prompt.lowercased().hasPrefix(prefix) {
                prompt = String(prompt.dropFirst(prefix.count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard !prompt.isEmpty else {
                throw CopilotToolError("prompt is empty after \"generate image:\".")
            }

            let environment = ProcessInfo.processInfo.environment
            var settings = AIHordeSettings.fromEnvironment(environment)
            func environmentValue(_ key: String) -> String? {
                let value = environment[key]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return value.isEmpty ? nil : value
            }
            // Merge saved panel settings when no environment override exists.
            // An explicit environment key uses that key's defaults instead of
            // the saved key and saved dimensions.
            let saved: AIHordeSettings? = environmentValue("AIHORDE_API_KEY") == nil
                ? AIHordeSettings.load(localURL: AIHordeSettings.defaultLocalSettingsURL) : nil
            if let saved {
                if environmentValue("AIHORDE_ENDPOINT") == nil { settings.endpoint = saved.endpoint }
                if environmentValue("AIHORDE_MODEL") == nil { settings.model = saved.model }
                if environmentValue("AIHORDE_API_KEY") == nil {
                    // Local-only saved settings file first; legacy Keychain
                    // only when the local file has no registered key.
                    settings.apiKey = saved.apiKey
                    if settings.apiKey.isEmpty {
                        settings.apiKey = StudioMCPServer.keychainValue(
                            account: "copilot.aiHordeKey") ?? ""
                    }
                }
                if environmentValue("AIHORDE_WIDTH") == nil { settings.width = saved.width }
                if environmentValue("AIHORDE_HEIGHT") == nil { settings.height = saved.height }
                if environmentValue("AIHORDE_STEPS") == nil { settings.steps = saved.steps }
                if environmentValue("AIHORDE_TIMEOUT_SECONDS") == nil {
                    settings.timeoutSeconds = saved.timeoutSeconds
                }
            }

            if let endpoint = arguments["endpoint"]?.stringValue,
               !endpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                settings.endpoint = endpoint
            }
            if let model = arguments["model"]?.stringValue,
               !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                settings.model = model
            }
            var hordeKeyWarning: String?
            if settings.apiKey.isEmpty,
               let key = arguments["api_key"]?.stringValue,
               !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                settings.apiKey = key
                hordeKeyWarning = CopilotKeyPolicy.deprecationWarning
            }
            if let width = intArgument(arguments, "width") { settings.width = width }
            if let height = intArgument(arguments, "height") { settings.height = height }
            if let steps = intArgument(arguments, "steps") { settings.steps = steps }
            if let timeout = doubleArgument(arguments, "timeout_seconds") {
                settings.timeoutSeconds = timeout
            }
            settings.width = settings.snappedWidth
            settings.height = settings.snappedHeight
            settings.steps = settings.clampedSteps

            let stateResult = await executor.execute(
                tool: "studio_2d_get_state", arguments: [:])
            let state = stateResult.isError == true ? nil : jsonObject(text(of: stateResult))
            let isOpen = (state?["open"] as? NSNumber)?.boolValue ?? (state?["open"] as? Bool) ?? false
            let sceneFolder: URL
            if let path = state?["path"] as? String, !path.isEmpty {
                sceneFolder = URL(fileURLWithPath: path).deletingLastPathComponent()
            } else {
                sceneFolder = fallbackScenesFolder()
            }

            let client = AIHordeClient()
            let result = try await client.generateImage(prompt: prompt, settings: settings)
            guard let png = AIHordeImageConverter.pngData(
                from: result.data, mimeType: result.mimeType
            ) else {
                throw AIHordeError.invalidImageData
            }
            let savedURL = try AIHordeOutput.savePNG(
                png, prompt: prompt, sceneFolder: sceneFolder)

            var response: [String: Any] = [
                "saved_path": savedURL.path,
                "prompt": prompt,
                "request_id": result.requestID,
                "endpoint": settings.resolvedEndpoint,
                "model": result.model ?? settings.resolvedModel,
                "requested_width": settings.width,
                "requested_height": settings.height,
                "width": result.width,
                "height": result.height,
                "steps": settings.steps,
                "used_fallback": result.usedFallback,
                "added_to_scene": false,
            ]
            if let seed = result.seed { response["seed"] = seed }
            if let worker = result.workerName { response["worker"] = worker }
            if result.censored { response["censored"] = true }
            if let hordeKeyWarning { response["warning"] = hordeKeyWarning }
            if let reason = result.fallbackReason { response["fallback_reason"] = reason }

            if isOpen, let state {
                let requested = arguments["layer"]?.stringValue?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let layerName = requested.isEmpty ? "Generated" : requested
                let layers = state["layers"] as? [[String: Any]] ?? []
                var chosenLayerName = layerName
                var layerID = layers.first(where: {
                    ($0["name"] as? String) == layerName
                        && (($0["kind"] as? String) == "drawing"
                            || ($0["kind"] as? String) == "cutout")
                })?["id"] as? String
                if layerID == nil {
                    var candidate = layerName
                    var suffix = 2
                    while layers.contains(where: { ($0["name"] as? String) == candidate }) {
                        candidate = "\(layerName) \(suffix)"
                        suffix += 1
                    }
                    chosenLayerName = candidate
                    let addResult = await executor.execute(
                        tool: "studio_2d_add_layer",
                        arguments: [
                            "name": .string(candidate),
                            "kind": .string("drawing"),
                        ])
                    if addResult.isError != true,
                       let added = jsonObject(text(of: addResult)) {
                        layerID = added["layer_id"] as? String
                    } else {
                        response["scene_import_error"] = text(of: addResult)
                    }
                }
                if let layerID {
                    let stageWidth = (state["width"] as? NSNumber)?.doubleValue ?? 1920
                    let stageHeight = (state["height"] as? NSNumber)?.doubleValue ?? 1080
                    let imageWidth = Double(result.width)
                    let imageHeight = Double(result.height)
                    let scale = min(
                        1,
                        stageWidth / max(imageWidth, 1),
                        stageHeight / max(imageHeight, 1))
                    let displayWidth = imageWidth * scale
                    let displayHeight = imageHeight * scale
                    let x = (stageWidth - displayWidth) / 2
                    let y = (stageHeight - displayHeight) / 2
                    let frame = intArgument(arguments, "frame")
                        ?? (state["start_frame"] as? NSNumber)?.intValue ?? 1
                    let importResult = await executor.execute(
                        tool: "studio_2d_import_raster",
                        arguments: [
                            "layer_id": .string(layerID),
                            "path": .string(savedURL.path),
                            "frame": .int(frame),
                            "x": .double(x),
                            "y": .double(y),
                            "width": .double(displayWidth),
                            "height": .double(displayHeight),
                        ])
                    if importResult.isError == true {
                        response["scene_import_error"] = text(of: importResult)
                    } else {
                        response["added_to_scene"] = true
                        response["layer"] = chosenLayerName
                        response["layer_id"] = layerID
                        response["frame"] = frame
                        if let imported = jsonObject(text(of: importResult)) {
                            response["import"] = imported
                        }
                    }
                }
            }

            let data = try JSONSerialization.data(
                withJSONObject: response, options: [.prettyPrinted, .sortedKeys])
            return .init(
                content: [.text(
                    text: String(decoding: data, as: UTF8.self),
                    annotations: nil, _meta: nil)],
                isError: false)
        } catch {
            return .init(
                content: [.text(
                    text: error.localizedDescription,
                    annotations: nil, _meta: nil)],
                isError: true)
        }
    }
}

/// Handles studio_copilot_generate_mesh: calls makemeshes, saves the GLB
/// and preview PNG under <scene or project folder>/generated/, then
/// imports the GLB into the open 3D scene when one is open.
enum CopilotGenerateMeshTool {
    static func text(of result: CallTool.Result) -> String {
        for content in result.content {
            if case .text(let text, _, _) = content { return text }
        }
        return ""
    }

    private static func jsonObject(_ text: String) -> [String: Any]? {
        guard let data = text.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private static func intArgument(_ arguments: [String: Value], _ key: String) -> Int? {
        guard let value = arguments[key] else { return nil }
        if let number = value.intValue { return number }
        if let number = value.doubleValue { return Int(number) }
        if let string = value.stringValue { return Int(string) }
        return nil
    }

    private static func doubleArgument(_ arguments: [String: Value], _ key: String) -> Double? {
        guard let value = arguments[key] else { return nil }
        if let number = value.doubleValue { return number }
        if let number = value.intValue { return Double(number) }
        if let string = value.stringValue { return Double(string) }
        return nil
    }

    private static func boolValue(_ value: Any?) -> Bool {
        if let number = value as? NSNumber { return number.boolValue }
        if let flag = value as? Bool { return flag }
        return false
    }

    private static func fallbackScenesFolder() -> URL {
        let environment = ProcessInfo.processInfo.environment
        if let override = environment["TOON_STUDIO_FOLDER"]?
            .trimmingCharacters(in: .whitespacesAndNewlines), !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
                .appendingPathComponent("Scenes", isDirectory: true)
        }
        let fileManager = FileManager.default
        let markers = ["Projects", "Scenes", "Assets", "Renders", "Read Me.txt"]
        var candidate = Bundle.main.bundleURL.standardizedFileURL
        for _ in 0..<6 {
            if !candidate.path.hasPrefix("/Volumes/"),
               markers.contains(where: {
                   fileManager.fileExists(
                       atPath: candidate.appendingPathComponent($0).path)
               }) {
                return candidate.appendingPathComponent("Scenes", isDirectory: true)
            }
            let parent = candidate.deletingLastPathComponent()
            if parent.path == candidate.path || parent.path == "/" { break }
            candidate = parent
        }
        let installed = URL(fileURLWithPath: "/Applications/Toon Studio/Scenes",
                            isDirectory: true)
        if fileManager.fileExists(atPath: installed.path) { return installed }
        return fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Toon Studio/Scenes", isDirectory: true)
    }

    static func run(
        arguments: [String: Value],
        executor: any StudioMCPToolExecutor
    ) async -> CallTool.Result {
        do {
            guard var prompt = arguments["prompt"]?.stringValue?
                .trimmingCharacters(in: .whitespacesAndNewlines), !prompt.isEmpty else {
                throw CopilotToolError("prompt is required, for example \"a small red robot\"")
            }
            let prefix = "generate model:"
            if prompt.lowercased().hasPrefix(prefix) {
                prompt = String(prompt.dropFirst(prefix.count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard !prompt.isEmpty else {
                throw CopilotToolError("prompt is empty after \"generate model:\".")
            }

            let environment = ProcessInfo.processInfo.environment
            func environmentValue(_ key: String) -> String? {
                let value = environment[key]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return value.isEmpty ? nil : value
            }
            let saved = MakeMeshesSettings.loadLocal()
            var settings = MakeMeshesSettings.fromEnvironment(environment)
            if let saved {
                if environmentValue("MAKEMESHES_ENDPOINT") == nil { settings.endpoint = saved.endpoint }
                if environmentValue("MAKEMESHES_FACES") == nil { settings.faces = saved.faces }
                if environmentValue("MAKEMESHES_TEXTURE_SIZE") == nil { settings.textureSize = saved.textureSize }
                if environmentValue("MAKEMESHES_DETAIL") == nil { settings.detail = saved.detail }
                if environmentValue("MAKEMESHES_TIMEOUT_SECONDS") == nil {
                    settings.timeoutSeconds = saved.timeoutSeconds
                }
            }
            if let endpoint = arguments["endpoint"]?.stringValue,
               !endpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                settings.endpoint = endpoint
            }
            if let faces = intArgument(arguments, "faces") { settings.faces = faces }
            if let textureSize = intArgument(arguments, "texture_size") {
                settings.textureSize = textureSize
            }
            if let detail = arguments["detail"]?.stringValue, !detail.isEmpty {
                settings.detail = detail
            }
            if let timeout = doubleArgument(arguments, "timeout_seconds") {
                settings.timeoutSeconds = timeout
            }
            // Key: environment > Keychain > local-only seed file > deprecated argument.
            var key = settings.trimmedAPIKey
            var keyWarning: String?
            if key.isEmpty {
                key = StudioMCPServer.keychainValue(
                    account: MakeMeshesSettings.keychainAccount) ?? ""
            }
            if key.isEmpty, let savedKey = saved?.trimmedAPIKey { key = savedKey }
            if key.isEmpty, let argumentKey = arguments["api_key"]?.stringValue?
                .trimmingCharacters(in: .whitespacesAndNewlines), !argumentKey.isEmpty {
                key = argumentKey
                keyWarning = CopilotKeyPolicy.deprecationWarning
            }
            guard !key.isEmpty else {
                throw CopilotToolError(
                    "No makemeshes API key. Paste one in the Copilot panel (saved in macOS Keychain), set MAKEMESHES_API_KEY, or save it in Application Support/Toon Studio/makemeshes.json.")
            }

            let twoDResult = await executor.execute(
                tool: "studio_2d_get_state", arguments: [:])
            let twoDState = twoDResult.isError == true ? nil : jsonObject(text(of: twoDResult))
            let twoDOpen = boolValue(twoDState?["open"])
            let threeDResult = await executor.execute(tool: "studio_get_state", arguments: [:])
            let threeDState = threeDResult.isError == true ? nil : jsonObject(text(of: threeDResult))
            let threeDOpen = boolValue(threeDState?["document_open"])
                || threeDState?["scene_name"] as? String != nil

            let sceneFolder: URL
            if twoDOpen, let path = twoDState?["path"] as? String, !path.isEmpty {
                sceneFolder = URL(fileURLWithPath: path).deletingLastPathComponent()
            } else if let path = threeDState?["scene_path"] as? String, !path.isEmpty {
                sceneFolder = URL(fileURLWithPath: path).deletingLastPathComponent()
            } else if let path = threeDState?["project_path"] as? String, !path.isEmpty {
                sceneFolder = URL(fileURLWithPath: path).deletingLastPathComponent()
            } else {
                sceneFolder = fallbackScenesFolder()
            }

            let result = try await MakeMeshesClient().generateModel(
                prompt: prompt, settings: settings, apiKey: key)
            let savedFiles = try MakeMeshesOutput.save(
                glbData: result.glbData,
                previewData: result.previewData,
                prompt: prompt,
                sceneFolder: sceneFolder)

            var response: [String: Any] = [
                "saved_path": savedFiles.glb.path,
                "prompt": prompt,
                "job_id": result.jobID,
                "endpoint": settings.resolvedEndpoint,
                "faces": result.faces,
                "texture_size": result.textureSize,
                "added_to_scene": false,
            ]
            if let preview = savedFiles.preview { response["preview_path"] = preview.path }
            if let detail = result.detail { response["detail"] = detail }
            if let credits = result.creditsLeft { response["credits_left"] = credits }
            if let keyWarning { response["warning"] = keyWarning }

            if threeDOpen {
                let importResult = await executor.execute(
                    tool: "studio_import_asset",
                    arguments: ["path": .string(savedFiles.glb.path)])
                if importResult.isError == true {
                    response["scene_import_error"] = text(of: importResult)
                } else {
                    response["added_to_scene"] = true
                    if let imported = jsonObject(text(of: importResult)) {
                        response["import"] = imported
                    }
                }
            } else if twoDOpen {
                response["note"] = "Saved under the 2D scene's generated/ folder. 3D models are not placed on the 2D timeline; open it in the 3D scene or editor."
            }

            let data = try JSONSerialization.data(
                withJSONObject: response, options: [.prettyPrinted, .sortedKeys])
            return .init(
                content: [.text(
                    text: String(decoding: data, as: UTF8.self),
                    annotations: nil, _meta: nil)],
                isError: false)
        } catch {
            return .init(
                content: [.text(
                    text: error.localizedDescription,
                    annotations: nil, _meta: nil)],
                isError: true)
        }
    }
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
