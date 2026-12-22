import MCP
import ToonCore

// Tool descriptions for the editing tools: everything that changes, removes
// or finishes what is already in a scene. The logic lives in ToonCore
// (SceneEditTools, TwoDStudioSession+Editing) and TwoDLookToolRunner.

extension StudioMCPServer {
    private static let layer = property("string", "Layer name (exact) or UUID.")
    private static let confirm = property("boolean", "Must be true to delete or clear.")
    private static let interpolation = enumeration(["hold", "linear", "ease_in", "ease_out", "ease_in_out"])
    private static let puppet = property("string", "Puppet name or UUID; optional with one puppet.")
    private static let overwrite = property("boolean", "Set true to replace an existing file.")

    static let editingTools: [Tool] = sceneEditingTools + twoDEditingTools + puppetTools

    // MARK: 3D

    private static let sceneEditingTools: [Tool] = [
        tool(
            "studio_list_scene",
            "List every 3D object, character, light, camera and material with its values at a frame, plus render settings and key frames. Read this before editing; it is much shorter than studio_get_scene_document.",
            properties: ["frame": property("integer", "Frame to read (default: playhead).")]
        ),
        tool(
            "studio_edit_object",
            "Update, duplicate or delete a 3D object or character. Keyframed channels get a key at frame; others change for the whole shot unless key=true.",
            properties: [
                "action": enumeration(["update", "duplicate", "delete"]),
                "object": property("string", "Object or character name or UUID."),
                "name": property("string", "New name."),
                "position": arrayProperty("[x, y, z] in metres, y up."),
                "rotation": arrayProperty("[x, y, z] degrees."),
                "scale": anyProperty("One number or [x, y, z]."),
                "visible": property("boolean", "Show or hide."),
                "key": property("boolean", "Set true to keyframe the given channels (objects only)."),
                "interpolation": interpolation,
                "frame": property("integer", "Frame for keys (default: playhead)."),
            ],
            required: ["action", "object"], destructive: true
        ),
        tool(
            "studio_edit_light",
            "Add, update, duplicate or delete a light.",
            properties: [
                "action": enumeration(["add", "update", "duplicate", "delete"]),
                "light": property("string", "Light name or UUID (not for add)."),
                "name": property("string", "Light name."),
                "kind": enumeration(["directional", "point"]),
                "color": colorProperty("Light color."),
                "intensity": property("number", "Brightness, 0 or more."),
                "position": arrayProperty("[x, y, z] for a point light."),
                "direction": arrayProperty("[x, y, z] for a directional light."),
                "enabled": property("boolean", "Turn on or off."),
                "key_light": property("boolean", "Set true to make this directional light the shadow-casting key light."),
                "key": property("boolean", "Set true to keyframe color/intensity."),
                "interpolation": interpolation,
                "frame": property("integer", "Frame for keys (default: playhead)."),
            ],
            required: ["action"], destructive: true
        ),
        tool(
            "studio_edit_camera",
            "Add, update, duplicate or delete a shot camera. Use look_at to aim it at a point.",
            properties: [
                "action": enumeration(["add", "update", "duplicate", "delete"]),
                "camera": property("string", "Camera name or UUID (default: the active camera)."),
                "name": property("string", "Camera name."),
                "position": arrayProperty("[x, y, z]."),
                "look_at": arrayProperty("[x, y, z] point to face; use instead of rotation."),
                "rotation": arrayProperty("[x, y, z] degrees."),
                "fov": property("number", "Vertical field of view in degrees, 1...170."),
                "near": property("number", "Near clip distance."),
                "far": property("number", "Far clip distance."),
                "active": property("boolean", "Set true to render through this camera."),
                "key": property("boolean", "Set true to keyframe the given channels."),
                "interpolation": interpolation,
                "frame": property("integer", "Frame for keys (default: playhead)."),
            ],
            required: ["action"], destructive: true
        ),
        tool(
            "studio_edit_material",
            "Change a material's color, roughness, metal, glow, texture or surface effect. Pass material (name) or index. texture takes an id from studio_list_textures (cobblestone, denim_blue, marble, ...) and sets the texture's usual color; pass color too for another one. effect=snow gathers snow on parts that face up; effect=water turns the surface into moving waves. Metal, reflections and snow glints show best with the realistic style.",
            properties: [
                "material": property("string", "Material name."),
                "index": property("integer", "Material index from studio_list_scene."),
                "name": property("string", "New name."),
                "color": colorProperty("Base color."),
                "roughness": property("number", "0 (shiny) to 1 (matte)."),
                "emissive": colorProperty("Glow color; black for none."),
                "metallic": property("number", "0 (not metal) to 1 (metal). Shown by the realistic and film styles."),
                "texture": property("string", "Library texture id or name, \"model\" for the model's own pictures, or \"none\"."),
                "texture_scale": property("number", "Size of the texture or waves (default 1)."),
                "effect": enumeration(["none", "snow", "water"]),
                "effect_amount": property("number", "Snow cover or foam, 0...1 (default 0.6)."),
            ],
            destructive: true
        ),
        tool(
            "studio_list_textures",
            "List the library textures (ground, rock, buildings, nature, fabrics) for studio_edit_material and for custom and kestrel_texture shaders, with id, name, category and the size of one repeat.",
            properties: ["category": property("string", "Only categories containing this text, e.g. fabric.")]
        ),
        tool(
            "studio_set_render_settings",
            "Set render style, size, depth of field, the clay/toon look or sky, and the shaders over the 3D picture. realistic lights the scene with a real sun and sky (the key light is the sun). film looks like a computer-animated feature: big soft lights, light under the skin, rounded models, lens blur and glow; the clay fields for key, sky, ground, ambient, subsurface, shadows, exposure, tint, vignette and focus blur tune it. studio_list_scene shows the clay, toon and sky field names.",
            properties: [
                "style": enumeration(["clay", "toon", "realistic", "film"]),
                "width": property("integer", "Render width in pixels."),
                "height": property("integer", "Render height in pixels."),
                "dof_enabled": property("boolean", "Depth of field."),
                "fstop": property("number", "Aperture; lower blurs more."),
                "animation_enabled": property("boolean", "Built-in idle motion."),
                "clay": objectProperty("Clay fields to change; the others keep their values."),
                "toon": objectProperty("Toon fields to change; the others keep their values."),
                "sky": objectProperty("Sky of the realistic style: is_visible, cloud_coverage 0...1, cloud_speed 0...0.5, haze 1...10."),
                "shaders": arrayProperty("The whole shader stack of the 3D scene, first runs first; [] removes all. Each item: kind (outline, posterize, bloom, chromatic_aberration, speed_lines, film_grain, halftone, \(TwoDShaderTemplate.all.map(\.id).joined(separator: ", "))) or the id of a current shader from studio_list_scene to keep or change it, plus optional enabled, strength/threshold/density 0...1, direction -180...180, color, name, texture and source. source is Metal code; the shaders topic of studio_guide explains what it can use."),
            ],
            destructive: true
        ),
        tool(
            "studio_set_keyframe",
            "Set, delete or ease keyframes on an object, light or camera. clear without target removes every key in the scene.",
            properties: [
                "action": enumeration(["set", "delete", "set_interpolation", "clear"]),
                "target": property("string", "Object, light or camera name or UUID."),
                "channel": enumeration(["position", "rotation", "scale", "fov", "intensity", "color"]),
                "value": anyProperty("Channel value (number, [x, y, z] or color). Default: the current value."),
                "frame": property("integer", "Frame (default: playhead)."),
                "interpolation": interpolation,
                "confirm": confirm,
            ],
            required: ["action"], destructive: true
        ),
        tool(
            "studio_rig",
            "Rig and pose. Objects: create an automatic rig, edit bones, pose and key. GLB characters: get, pose and capture_pose only.",
            properties: [
                "action": enumeration(["get", "create", "add_bone", "update_bone", "remove_bone", "rebind", "pose", "capture_pose", "delete"]),
                "object": property("string", "Object or character name or UUID."),
                "bone": property("string", "Bone name or id for update_bone/remove_bone."),
                "parent": property("string", "Parent bone; \"none\" makes a root."),
                "name": property("string", "Bone name."),
                "position": arrayProperty("Bone rest position [x, y, z] relative to its parent."),
                "rotations": objectProperty("{\"Bone name\": [x, y, z]} degrees for pose/capture_pose."),
                "frame": property("integer", "Frame (default: playhead)."),
                "interpolation": interpolation,
                "confirm": confirm,
            ],
            required: ["action", "object"], destructive: true
        ),
        tool(
            "studio_movie_timeline",
            "Read or edit the episode cut: which shots play, in what order, trimmed how, with which audio.",
            properties: [
                "action": enumeration(["get", "reset", "set_frame_rate", "add_clip", "trim_clip", "move_clip", "remove_clip", "add_audio", "update_audio", "remove_audio"]),
                "clip_id": property("string", "Clip UUID from action=get."),
                "shot_id": property("string", "Shot UUID for add_clip."),
                "in_frame": property("integer", "First shot frame used."),
                "out_frame": property("integer", "Last shot frame used."),
                "position": property("integer", "New 1-based place for move_clip."),
                "frame_rate": property("number", "Movie frame rate, 1...120."),
                "audio_id": property("string", "Audio UUID from action=get."),
                "path": property("string", "Absolute audio file path for add_audio."),
                "start_frame": property("integer", "Movie frame where the audio starts."),
                "source_start_seconds": property("number", "Trim from the start of the file."),
                "source_end_seconds": property("number", "Stop at this time in the file."),
                "volume": property("number", "0...1."),
                "confirm": confirm,
            ],
            required: ["action"], destructive: true
        ),
        tool(
            "studio_list_library",
            "List .glb props in the library folders, ready for studio_import_asset.",
            properties: ["query": property("string", "Only names containing this.")]
        ),
        tool(
            "studio_guide",
            "Read Toon Studio's built-in guide. Without topic, lists the topics.",
            properties: ["topic": property("string", "Part of a topic title.")]
        ),
    ]

    // MARK: 2D

    private static let twoDEditingTools: [Tool] = [
        tool(
            "studio_2d_update_document",
            "Change the 2D scene's name, stage size, background color or paper grain.",
            properties: [
                "name": property("string", "Scene name."),
                "background_color": colorProperty("Stage background."),
                "width": property("integer", "Stage width."),
                "height": property("integer", "Stage height."),
                "paper_grain": property("number", "0...1."),
            ],
            destructive: true
        ),
        tool(
            "studio_2d_update_layer",
            "Rename, show/hide, fade, reparent or reorder a layer.",
            properties: [
                "layer": layer,
                "name": property("string", "New unique name."),
                "visible": property("boolean", "Show or hide."),
                "opacity": property("number", "0...1."),
                "parallax": property("number", "Camera parallax factor; 1 moves with the stage."),
                "delay_frames": property("integer", "Lag for a mirror layer."),
                "parent": property("string", "Parent layer, or \"none\"."),
                "order": enumeration(["front", "back", "forward", "backward"]),
                "above": property("string", "Place just in front of this layer."),
                "below": property("string", "Place just behind this layer."),
            ],
            required: ["layer"], destructive: true
        ),
        tool(
            "studio_2d_delete_layer",
            "Delete a layer and its drawings.",
            properties: [
                "layer": layer, "confirm": confirm,
                "include_children": property("boolean", "Also delete child and mirror layers."),
            ],
            required: ["layer", "confirm"], destructive: true
        ),
        tool(
            "studio_2d_edit_cel",
            "Add a blank cel, or duplicate, move, delete, clear or mark one. merge_paint flattens smudge patches.",
            properties: [
                "action": enumeration(["new", "duplicate", "move", "delete", "clear", "mark", "merge_paint"]),
                "layer": layer,
                "frame": property("integer", "Frame where the cel starts."),
                "to_frame": property("integer", "Target frame for duplicate/move."),
                "role": enumeration(["key", "breakdown", "inbetween", "none"]),
            ],
            required: ["action", "layer", "frame"], destructive: true
        ),
        tool(
            "studio_2d_erase",
            "Remove whole strokes and fills touched by a path. To repaint part of a drawing, clear the cel and draw it again.",
            properties: [
                "layer": layer, "frame": property("integer", "Frame where the cel starts."),
                "points": arrayProperty("[[x, y], ...] in stage pixels; one point is a dab."),
                "size": property("number", "Eraser width (default 24)."),
            ],
            required: ["layer", "frame", "points"], destructive: true
        ),
        tool(
            "studio_2d_smudge",
            "Smear the paint on a cel along a path, like a finger through wet paint.",
            properties: [
                "layer": layer, "frame": property("integer", "Frame (default start)."),
                "points": arrayProperty("At least two [x, y] stage points, in drag order."),
                "size": property("number", "Brush radius in stage pixels, 2...500 (default 40)."),
                "strength": property("number", "Above 0, up to 1 (default 0.6)."),
            ],
            required: ["layer", "points"], destructive: true
        ),
        tool(
            "studio_2d_update_fx",
            "Change an existing FX layer (rain, steam, flicker, glow, shadow wipe).",
            properties: [
                "layer": layer,
                "amount": property("number", "0...1."),
                "speed": property("number", "Speed multiplier."),
                "color": colorProperty("Effect color."),
                "cycle_frames": property("integer", "Frames per cycle."),
                "amount_keys": arrayProperty("[{frame, amount, interpolation}] replaces the amount keys."),
                "position_keys": arrayProperty("[{frame, position, interpolation}] replaces the shadow-wipe keys."),
            ],
            required: ["layer"], destructive: true
        ),
        tool(
            "studio_2d_lip_sync",
            "Key a mouth switch layer from a voice clip. The switch's children must be ordered closed, half, open, wide, round. Uses clip_id, path, or the first Dialogue clip.",
            properties: [
                "layer": layer,
                "clip_id": property("string", "Audio clip UUID from studio_2d_audio_list."),
                "path": property("string", "Absolute voice file path, instead of a clip."),
                "start_frame": property("integer", "First frame when using path."),
                "end_frame": property("integer", "Last frame when using path."),
                "sensitivity": property("number", "0...1 (default 0.5)."),
                "hold": property("integer", "Frames per mouth shape (default 2)."),
                "preview_only": property("boolean", "Report the keys without applying them."),
            ],
            required: ["layer"], destructive: true
        ),
        tool(
            "studio_2d_blend_inbetween",
            "Insert a crossfade of the two raster cels around a frame. Save the scene first.",
            properties: [
                "layer": layer, "frame": property("integer", "Frame between the two cels."),
                "amount": property("number", "0 = first cel, 1 = second (default 0.5)."),
            ],
            required: ["layer"], destructive: true
        ),
        tool(
            "studio_2d_palette_cleanup",
            "Pull a raster cel's colors toward the scene palette and place the result on a new layer. Save the scene first.",
            properties: ["layer": layer, "frame": property("integer", "Frame (default start).")],
            required: ["layer"], destructive: true
        ),
        tool(
            "studio_2d_director_check",
            "Review the shot with built-in rules: timing, holds, staging and a shot checklist. Changes nothing."
        ),
        tool(
            "studio_2d_copilot_prepare_request",
            "Write an image-generation request package (brief, locks, references) next to the scene, for studio_2d_copilot_generate or your own generator.",
            properties: [
                "description": property("string", "What to draw."),
                "request_action": enumeration(CopilotAction.allCases.map(\.rawValue)),
                "character": enumeration(CopilotCharacter.allCases.map(\.rawValue)),
                "custom_lock": property("string", "Design description when character=custom."),
                "style": enumeration(CopilotStyle.allCases.map(\.rawValue)),
                "layer": property("string", "Target layer name or UUID."),
                "frame": property("integer", "Target frame (default start)."),
                "cel_count": property("integer", "Drawings wanted (default 4)."),
                "hold": property("integer", "Frames per drawing (default 2)."),
                "project_directory": property("string", "Absolute folder; needed for an unsaved scene."),
            ],
            required: ["description"], destructive: true
        ),
        tool(
            "studio_2d_audio_edit_clip",
            "Move, trim, split, mix or delete an audio clip.",
            properties: [
                "action": enumeration(["update", "split", "delete"]),
                "clip_id": property("string", "Clip UUID from studio_2d_audio_list."),
                "frame": property("integer", "Split frame."),
                "name": property("string", "Clip name."),
                "track": property("string", "Move to this track (name, kind or UUID)."),
                "start_frame": property("integer", "Timeline start."),
                "duration_frames": property("integer", "Length."),
                "trim_in_frames": property("integer", "Trim from the start."),
                "trim_out_frames": property("integer", "Trim from the end."),
                "volume": property("number", "0...2."),
                "pan": property("number", "-1 left to 1 right."),
                "fade_in_frames": property("integer", "Fade in."),
                "fade_out_frames": property("integer", "Fade out."),
                "muted": property("boolean", "Mute."),
                "loop": property("boolean", "Loop."),
                "active_take_id": property("string", "Take UUID to use."),
            ],
            required: ["action", "clip_id"], destructive: true
        ),
        tool(
            "studio_2d_audio_edit_track",
            "Add, rename, mix, reorder or delete an audio track.",
            properties: [
                "action": enumeration(["add", "update", "move", "delete"]),
                "track": property("string", "Track name, kind or UUID (not for add)."),
                "name": property("string", "Track name."),
                "volume": property("number", "0...2."),
                "pan": property("number", "-1...1."),
                "muted": property("boolean", "Mute."),
                "solo": property("boolean", "Solo."),
                "direction": property("integer", "-1 up or 1 down for move."),
                "confirm": confirm,
            ],
            required: ["action"], destructive: true
        ),
        tool(
            "studio_2d_audio_edit_marker",
            "Rename, move, annotate or delete a cue marker.",
            properties: [
                "action": enumeration(["update", "delete"]),
                "marker": property("string", "Marker name or UUID."),
                "name": property("string", "New name."),
                "frame": property("integer", "New frame."),
                "note": property("string", "Note text."),
            ],
            required: ["action", "marker"], destructive: true
        ),
        tool(
            "studio_2d_audio_set_master",
            "Set master volume, export normalizing and the audio crossfade used between assembled scenes.",
            properties: [
                "master_volume": property("number", "0...2."),
                "normalize": property("boolean", "Normalize on export."),
                "assemble_crossfade_frames": property("integer", "Crossfade at cuts."),
            ],
            destructive: true
        ),
        tool(
            "studio_2d_audio_export_wav",
            "Mix every audible track to a WAV file and report peak and loudness.",
            properties: ["path": property("string", "Absolute output .wav path."), "overwrite": overwrite],
            required: ["path"], destructive: true
        ),
        tool(
            "studio_2d_references_remove",
            "Remove a production reference from the scene's library.",
            properties: ["reference": property("string", "Reference name or UUID.")],
            required: ["reference"], destructive: true
        ),
        tool(
            "studio_2d_assemble_episode",
            "Render saved .toon2d scenes, in order, into one MP4 with their audio mixed at the cuts. Works with no scene open. Long episodes take minutes.",
            properties: [
                "scenes": arrayProperty("Absolute .toon2d paths in story order."),
                "path": property("string", "Absolute output .mp4 path."),
                "width": property("integer", "Even width (default 1280)."),
                "height": property("integer", "Even height (default 720)."),
                "fps": property("number", "Default: the first scene's rate."),
                "crossfade_frames": property("integer", "Audio crossfade at cuts (default 12)."),
                "master_volume": property("number", "0...2 (default 1)."),
                "normalize": property("boolean", "Default true."),
                "loudness_target": enumeration(TwoDAudioLoudnessTarget.allCases.map(\.rawValue)),
                "audio_path": property("string", "Finished mix to use instead of the scenes' audio."),
                "overwrite": overwrite,
            ],
            required: ["scenes", "path"], destructive: true
        ),
        tool("studio_2d_undo", "Undo the last 2D change.", destructive: true),
        tool("studio_2d_redo", "Redo the last undone 2D change.", destructive: true),
        tool(
            "studio_2d_transport",
            "Play, stop or move the playhead in the running app. status only reads.",
            properties: [
                "action": enumeration(["status", "play", "stop", "seek"]),
                "frame": property("integer", "Frame for seek."),
            ],
            required: ["action"], destructive: true
        ),
    ]

    // MARK: Puppets

    private static let puppetTools: [Tool] = [
        tool("studio_2d_puppet_list", "List puppets with their bones, IK chains, face rig, saved poses and pose keys."),
        tool(
            "studio_2d_puppet_create",
            "Build a puppet from the scene's character part layers. Bones are matched by layer name (Head, Torso, Upper Arm L, ...).",
            properties: ["name": property("string", "Puppet name (default Puppet).")],
            destructive: true
        ),
        tool(
            "studio_2d_puppet_pose",
            "Pose a puppet at a frame, starting from a saved pose or the current one, and key it. Bake to see it in renders.",
            properties: [
                "puppet": puppet,
                "frame": property("integer", "Frame (default start)."),
                "pose": property("string", "Saved pose to start from."),
                "bones": objectProperty("{\"Bone\": degrees} or {\"Bone\": {rotation, offset: [x, y]}}."),
                "root_offset": arrayProperty("[x, y] move for the whole puppet."),
                "mouth": enumeration(TwoDPuppetFaceRig.visemes + ["none"]),
                "blink": property("boolean", "Close the eyes."),
                "brow_raise": property("number", "Brow height."),
                "head_turn": property("number", "Head turn."),
                "save_as": property("string", "Also save to the pose library."),
                "key": property("boolean", "Set false to skip the pose key (default true)."),
                "bake": property("boolean", "Also bake this frame to layer keys."),
                "interpolation": interpolation,
            ],
            destructive: true
        ),
        tool(
            "studio_2d_puppet_ik",
            "Reach a hand or foot to a stage point with two-bone IK and key it.",
            properties: [
                "puppet": puppet,
                "chain": property("string", "IK chain name or UUID."),
                "target": arrayProperty("[x, y] in stage pixels."),
                "frame": property("integer", "Frame (default start)."),
                "key": property("boolean", "Default true."),
                "bake": property("boolean", "Also bake this frame to layer keys."),
                "interpolation": interpolation,
            ],
            required: ["target"], destructive: true
        ),
        tool(
            "studio_2d_puppet_walk",
            "Generate an in-place walk or run cycle. Move the character with layer keys.",
            properties: [
                "puppet": puppet,
                "style": enumeration(["walk", "run"]),
                "start_frame": property("integer", "First frame."),
                "frames": property("integer", "Length (default one cycle: 24 walk, 16 run)."),
                "bake": property("boolean", "Bake the range to layer keys."),
                "step": property("integer", "Bake every N frames (default 2)."),
            ],
            destructive: true
        ),
        tool(
            "studio_2d_puppet_bake",
            "Turn pose keys into layer keys (or editable cels) so renders and exports show them.",
            properties: [
                "puppet": puppet,
                "from_frame": property("integer", "Default start."),
                "to_frame": property("integer", "Default end."),
                "step": property("integer", "Every N frames (default 2)."),
                "convert_to_cels": property("boolean", "Make hand-editable cels instead."),
            ],
            destructive: true
        ),
        tool(
            "studio_2d_puppet_edit",
            "Change a puppet: settings, bones, face rig, saved poses, pose keys, or delete it (its layers stay).",
            properties: [
                "action": enumeration(["update", "update_bone", "flip_ik", "set_face", "blend_poses", "delete_pose", "delete_key", "delete"]),
                "puppet": puppet,
                "name": property("string", "New puppet or bone name."),
                "secondary_enabled": property("boolean", "Springy hair and clothes."),
                "idle_enabled": property("boolean", "Idle breathing and blinks."),
                "bone": property("string", "Bone name or UUID."),
                "role": enumeration(TwoDPuppetPartRole.allCases.map(\.rawValue)),
                "rest_pivot": arrayProperty("[x, y] joint."),
                "rest_end": arrayProperty("[x, y] bone end."),
                "bend_amount": property("number", "0...1."),
                "spring_stiffness": property("number", "Spring strength."),
                "spring_damping": property("number", "Spring damping."),
                "is_secondary": property("boolean", "Bone follows with a spring."),
                "layer": property("string", "Layer the bone moves, or \"none\"."),
                "parent": property("string", "Parent bone, or \"none\"."),
                "chain": property("string", "IK chain for flip_ik."),
                "mouth_layer": property("string", "Mouth switch layer, or \"none\"."),
                "blink_layer": property("string", "Eye switch layer, or \"none\"."),
                "visemes": objectProperty("{closed, half, open, wide, round} to child layer names."),
                "blink_states": objectProperty("{open, closed} to child layer names."),
                "head_bone": property("string", "Head bone."),
                "brow_bone": property("string", "Brow bone."),
                "pose": property("string", "Saved pose name."),
                "other_pose": property("string", "Second pose for blend_poses."),
                "amount": property("number", "Blend 0...1 (default 0.5)."),
                "save_as": property("string", "Save the blend under this name."),
                "frame": property("integer", "Frame to key, or the key to delete."),
                "interpolation": interpolation,
                "confirm": confirm,
            ],
            required: ["action"], destructive: true
        ),
        tool(
            "studio_2d_puppet_library",
            "Export a puppet to a .toonpuppet file, import one, or add a ready-made sample character.",
            properties: [
                "action": enumeration(["export", "import", "add_sample"]),
                "puppet": puppet,
                "path": property("string", "Absolute .toonpuppet path for export/import."),
                "sample": enumeration(["kai", "mara"]),
                "overwrite": overwrite,
            ],
            required: ["action"], destructive: true
        ),
    ]
}
