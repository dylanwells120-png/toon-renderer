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
        // each with optional color (outline), fill, line_width (default 4).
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
            "Add a drawing or cutout layer. Names must be unique (MCP addresses layers by name). Layers draw back-to-front in list order; new layers go on top.",
            properties: [
                "name": property("string", "Unique layer name."),
                "kind": enumeration(["drawing", "cutout"]),
                "parent": property("string", "Optional parent layer name or UUID (cutout hierarchy)."),
                "opacity": property("number", "Layer opacity 0...1 (default 1)."),
                "visible": property("boolean", "Layer visibility (default true)."),
                "with_cel": property("boolean", "Start with an empty cel at start_frame (default true)."),
            ],
            required: ["name"],
            destructive: true
        ),
        tool(
            "studio_2d_draw",
            "Draw shapes onto a layer at a frame — the main way an AI draws a cel. Coordinates are stage pixels, origin top-left, y down. Shapes: line{from,to}, polyline/polygon{points:[[x,y]...]}, rectangle{x,y,width,height}, ellipse{center,radius_x,radius_y}, circle{center,radius}; each shape takes color (outline, hex or [r,g,b,a]), fill, line_width (default 4). Fill renders as scanline strokes under the outline; omit color for fill-only. The document end grows to cover frame+hold (hold default 2 = on twos).",
            properties: [
                "layer": property("string", "Layer exact name (or use layer_id)."),
                "layer_id": property("string", "Layer UUID from studio_2d_get_state."),
                "frame": property("integer", "Timeline frame the cel starts on (default start_frame)."),
                "hold": property("integer", "Frames the drawing holds (default 2)."),
                "mode": enumeration(["append", "replace_strokes", "replace_cel"]),
                "shapes": arrayProperty(
                    "Shape objects to draw, in order. Example: [{\"type\":\"ellipse\",\"center\":[960,500],\"radius_x\":90,\"radius_y\":110,\"color\":\"#0B1114\",\"fill\":\"#D9BBA6\",\"line_width\":6}]"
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
            "Build a complete 2D scene in one call from a structured description and make it the open document. scene = {name, width, height, fps, start_frame, end_frame, background_color, layers:[{name, kind, parent, opacity, visible, follow:{source, delay_frames}, cels:[{frame, hold, shapes:[...], images:[{path,x,y,width,height,opacity}]}]}]}. Layers draw back-to-front in list order; layer names must be unique; mirror layers use follow and have no cels. Coordinates are stage pixels, origin top-left, y down; colors are hex or [r,g,b,a]. Optionally saves to path (.toon2d). Replacing the current document requires confirm_discard=true.",
            properties: [
                "scene": objectProperty("The structured scene description object."),
                "scene_json": property("string", "The scene description as a JSON string (alternative to scene)."),
                "path": property("string", "Optional absolute .toon2d path to save to."),
                "overwrite": property("boolean", "Set true to replace an existing file at path."),
                "confirm_discard": property("boolean", "Set true to replace the current 2D document."),
            ],
            destructive: true
        ),
    ]

    static func makeServer(executor: StudioMCPToolExecutor) async -> Server {
        let server = Server(
            name: "toon-studio",
            version: "1.0.0",
            title: "Toon Studio",
            instructions: "Control the Toon Studio scene editor, episode projects, timeline and renderer, plus 2D cel animation. For 3D, read studio_get_state and studio_get_scene_document before changing a scene. For 2D, read studio_2d_get_state first; draw whole scenes with studio_2d_build_scene or cel by cel with studio_2d_draw (stage pixels, origin top-left, y down; layers by exact name; drawings on twos hold 2 frames at 24 fps; mirror layers lag the identical cel, expression never changes)."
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
