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
    ]

    static func makeServer(executor: StudioMCPToolExecutor) async -> Server {
        let server = Server(
            name: "toon-studio",
            version: "1.0.0",
            title: "Toon Studio",
            instructions: "Control the Toon Studio scene editor, episode projects, timeline and renderer. Read studio_get_state and studio_get_scene_document before changing a scene."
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
