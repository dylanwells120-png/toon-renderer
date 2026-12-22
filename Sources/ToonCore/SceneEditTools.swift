import Foundation

// MARK: - 3D editing tools shared by the live app and the headless server
//
// Pure edits on a SceneDocument / EpisodeProject, so both executors behave
// the same and the logic is tested on Linux. Callers work on copies and
// store the result only when nothing throws.

public struct SceneEditError: LocalizedError, Equatable {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public enum SceneEditTools {
    /// Tools that read or edit the active 3D scene document.
    public static let sceneToolNames: Set<String> = [
        "studio_list_scene", "studio_edit_object", "studio_edit_light",
        "studio_edit_camera", "studio_edit_material",
        "studio_set_render_settings", "studio_set_keyframe", "studio_rig",
    ]

    /// Every tool in this file, for hosts that dispatch by name.
    public static let toolNames: Set<String> = sceneToolNames.union([
        "studio_movie_timeline", "studio_list_library", "studio_list_textures", "studio_guide",
    ])

    /// Tools that only read. They must not mark the scene changed.
    public static func isReadOnly(tool: String, arguments: [String: Any]) -> Bool {
        let action = string(arguments, "action") ?? "get"
        return tool == "studio_list_scene"
            || (["studio_rig", "studio_movie_timeline"].contains(tool) && action == "get")
    }

    /// Runs one tool. `frame` is the current pose frame; an explicit
    /// `frame` argument overrides it. An edit that would leave a document
    /// the app cannot load again throws.
    public static func execute(
        tool: String,
        arguments: [String: Any],
        document: inout SceneDocument,
        base: Scene,
        frame currentFrame: Int
    ) throws -> [String: Any] {
        var edited = document
        let result = try perform(
            tool: tool, arguments: arguments, document: &edited, base: base, frame: currentFrame)
        if edited != document {
            _ = try SceneDocument.decode(JSONEncoder().encode(edited))
            document = edited
        }
        return result
    }

    private static func perform(
        tool: String,
        arguments: [String: Any],
        document: inout SceneDocument,
        base: Scene,
        frame currentFrame: Int
    ) throws -> [String: Any] {
        let frame = int(arguments, "frame") ?? currentFrame
        switch tool {
        case "studio_list_scene":
            return listScene(document.evaluated(atFrame: frame), base: base, frame: frame)
        case "studio_edit_object":
            return try editObject(arguments, &document, frame)
        case "studio_edit_light":
            return try editLight(arguments, &document, frame)
        case "studio_edit_camera":
            return try editCamera(arguments, &document, frame)
        case "studio_edit_material":
            return try editMaterial(arguments, &document)
        case "studio_set_render_settings":
            return try setRenderSettings(arguments, &document)
        case "studio_set_keyframe":
            return try setKeyframe(arguments, &document, frame)
        case "studio_rig":
            return try editRig(arguments, &document, base, frame)
        default:
            throw SceneEditError("Unknown scene tool: \(tool)")
        }
    }

    // MARK: Reading

    private static func listScene(
        _ document: SceneDocument, base: Scene, frame: Int
    ) -> [String: Any] {
        [
            "frame": frame,
            "objects": document.objects.map { objectDictionary($0, document) },
            "characters": document.sceneCharacters.map { characterDictionary($0, document, base) },
            "lights": document.lights.map { lightDictionary($0, document) },
            "cameras": document.cameras.map { cameraDictionary($0, document) },
            "materials": document.materials.enumerated().map { materialDictionary($1, index: $0) },
            "render_settings": settingsDictionary(document),
            "key_frames": document.allKeyframeFrames(),
        ]
    }

    private static func objectDictionary(
        _ object: SceneObject, _ document: SceneDocument
    ) -> [String: Any] {
        [
            "id": object.id.uuidString, "name": object.name, "type": "object",
            "position": array(object.position), "rotation": array(object.rotationDegrees),
            "scale": array(object.scale), "visible": object.isVisible,
            "rigged": object.rigging != nil,
            "key_frames": document.allKeyframeFrames(targetID: object.id),
        ]
    }

    private static func characterDictionary(
        _ character: RigCharacter, _ document: SceneDocument, _ base: Scene? = nil
    ) -> [String: Any] {
        var result: [String: Any] = [
            "id": character.id.uuidString, "name": character.name, "type": "character",
            "position": array(character.position), "rotation": array(character.rotationDegrees),
            "scale": array(character.scale), "visible": character.isVisible,
            "key_frames": document.allKeyframeFrames(targetID: character.id),
        ]
        if let base, base.skeletons.indices.contains(character.skeletonIndex) {
            result["joints"] = base.skeletons[character.skeletonIndex].jointNames
        }
        return result
    }

    private static func lightDictionary(
        _ light: StudioLight, _ document: SceneDocument
    ) -> [String: Any] {
        [
            "id": light.id.uuidString, "name": light.name, "kind": light.kind.rawValue,
            "color": array(light.color), "intensity": number(light.intensity),
            "position": array(light.position), "direction": array(light.direction),
            "enabled": light.enabled,
            "key_light": light.id == document.activeKeyLight?.id,
            "key_frames": document.allKeyframeFrames(targetID: light.id),
        ]
    }

    private static func cameraDictionary(
        _ camera: StudioCamera, _ document: SceneDocument
    ) -> [String: Any] {
        [
            "id": camera.id.uuidString, "name": camera.name,
            "position": array(camera.position), "rotation": array(camera.rotationDegrees),
            "fov": number(camera.yfovDegrees), "near": number(camera.znear), "far": number(camera.zfar),
            "active": camera.id == document.activeCamera?.id,
            "key_frames": document.allKeyframeFrames(targetID: camera.id),
        ]
    }

    private static func materialDictionary(_ material: Material, index: Int) -> [String: Any] {
        let color = material.baseColor
        return [
            "index": index, "name": material.name,
            "color": [number(color.x), number(color.y), number(color.z), number(color.w)],
            "roughness": number(material.roughness), "emissive": array(material.emissive),
            "metallic": number(material.metallic ?? 0),
            "texture": material.texture ?? "model",
            "texture_scale": number(material.textureScale ?? 1),
            "effect": material.effect?.rawValue ?? "none",
            "effect_amount": number(material.effectAmount ?? 0.6),
        ]
    }

    private static func settingsDictionary(_ document: SceneDocument) -> [String: Any] {
        [
            "style": document.style.rawValue,
            "width": document.width, "height": document.height,
            "dof_enabled": document.dofEnabled, "fstop": number(document.fstop),
            "animation_enabled": document.animationEnabled,
            "clay": styleDictionary(document.clay), "toon": styleDictionary(document.toon),
            "sky": styleDictionary(document.sky ?? SkyStyle()),
            "shaders": TwoDStudioSession.shaderStackDictionary(document.shaders ?? []),
        ]
    }

    // MARK: Objects and characters

    private static func editObject(
        _ arguments: [String: Any], _ document: inout SceneDocument, _ frame: Int
    ) throws -> [String: Any] {
        let action = try action(arguments, ["update", "duplicate", "delete"])
        let id = try findID(arguments, "object", in: document.objects.map { ($0.id, $0.name) }
            + document.sceneCharacters.map { ($0.id, $0.name) }, noun: "object or character")
        let isCharacter = document.characterIndex(id) != nil
        switch action {
        case "delete":
            _ = isCharacter ? document.deleteCharacter(id) : document.deleteObject(id)
            return ["deleted": id.uuidString]
        case "duplicate":
            let copyID = isCharacter
                ? document.duplicateCharacter(id)?.id : document.duplicateObject(id)?.id
            guard let copyID else { throw SceneEditError("The item could not be duplicated.") }
            try updateObject(arguments, copyID, &document, frame)
            return try objectResult(copyID, document, frame)
        default:
            let changed = try updateObject(arguments, id, &document, frame)
            try requireChange(changed, "name, position, rotation, scale or visible")
            return try objectResult(id, document, frame)
        }
    }

    private static func objectResult(
        _ id: UUID, _ document: SceneDocument, _ frame: Int
    ) throws -> [String: Any] {
        let evaluated = document.evaluated(atFrame: frame)
        if let object = evaluated.objects.first(where: { $0.id == id }) {
            return objectDictionary(object, evaluated)
        }
        guard let character = evaluated.sceneCharacters.first(where: { $0.id == id }) else {
            throw SceneEditError("The item is unavailable.")
        }
        return characterDictionary(character, evaluated)
    }

    @discardableResult
    private static func updateObject(
        _ arguments: [String: Any], _ id: UUID, _ document: inout SceneDocument, _ frame: Int
    ) throws -> Bool {
        var changed = false
        let position = try vector(arguments, "position")
        let rotation = try vector(arguments, "rotation")
        let scale = try scaleVector(arguments)
        if let index = document.characterIndex(id) {
            if let name = string(arguments, "name") { document.renameCharacter(id, to: name); changed = true }
            if let position { document.sceneCharacters[index].position = position; changed = true }
            if let rotation { document.sceneCharacters[index].rotationDegrees = rotation; changed = true }
            if let scale { document.sceneCharacters[index].scale = scale; changed = true }
            if let visible = bool(arguments, "visible") {
                document.sceneCharacters[index].isVisible = visible
                changed = true
            }
            if bool(arguments, "key") == true {
                throw SceneEditError(
                    "Character placement cannot be keyed; key joint poses with studio_rig action=capture_pose.")
            }
            return changed
        }
        guard let index = document.objects.firstIndex(where: { $0.id == id }) else {
            throw SceneEditError("The object is unavailable.")
        }
        if let name = string(arguments, "name") { document.renameObject(id, to: name); changed = true }
        if let visible = bool(arguments, "visible") {
            document.objects[index].isVisible = visible
            changed = true
        }
        for (channel, value) in [
            (AnimationChannel.position, position), (.rotation, rotation), (.scale, scale),
        ] {
            guard let value else { continue }
            try setChannel(channel, value, id, arguments, &document, frame)
            changed = true
        }
        return changed
    }

    // MARK: Lights

    private static func editLight(
        _ arguments: [String: Any], _ document: inout SceneDocument, _ frame: Int
    ) throws -> [String: Any] {
        let action = try action(arguments, ["add", "update", "duplicate", "delete"])
        var id: UUID
        if action == "add" {
            id = document.addLight(
                name: string(arguments, "name"), kind: try lightKind(arguments) ?? .directional).id
        } else {
            id = try findID(
                arguments, "light", in: document.lights.map { ($0.id, $0.name) }, noun: "light")
            if action == "delete" {
                document.deleteLight(id)
                return ["deleted": id.uuidString]
            }
            if action == "duplicate" {
                guard let copy = document.duplicateLight(id) else {
                    throw SceneEditError("The light could not be duplicated.")
                }
                id = copy.id
            }
        }
        guard let index = document.lights.firstIndex(where: { $0.id == id }) else {
            throw SceneEditError("The light is unavailable.")
        }
        var changed = action != "update"
        if let name = string(arguments, "name") { document.renameLight(id, to: name); changed = true }
        if let kind = try lightKind(arguments) { document.lights[index].kind = kind; changed = true }
        if let position = try vector(arguments, "position") {
            document.lights[index].position = position; changed = true
        }
        if let direction = try vector(arguments, "direction") {
            guard direction.length > 1e-6 else { throw SceneEditError("direction must not be zero.") }
            document.lights[index].direction = direction.normalized(); changed = true
        }
        if let enabled = bool(arguments, "enabled") {
            document.lights[index].enabled = enabled; changed = true
        }
        if let color = try color(arguments, "color") {
            try setChannel(.color, Vec3(color.x, color.y, color.z), id, arguments, &document, frame)
            changed = true
        }
        if let intensity = try float(arguments, "intensity", in: 0...10_000) {
            try setChannel(.intensity, Vec3(intensity, 0, 0), id, arguments, &document, frame)
            changed = true
        }
        if bool(arguments, "key_light") == true {
            guard document.lights[index].kind == .directional else {
                throw SceneEditError("Only a directional light can be the key light.")
            }
            document.selectKeyLight(id)
            changed = true
        }
        try requireChange(
            changed, "name, kind, color, intensity, position, direction, enabled or key_light")
        let evaluated = document.evaluated(atFrame: frame)
        return lightDictionary(evaluated.lights[index], evaluated)
    }

    private static func lightKind(_ arguments: [String: Any]) throws -> StudioLightKind? {
        guard let raw = string(arguments, "kind") else { return nil }
        guard let kind = StudioLightKind(rawValue: raw.lowercased()) else {
            throw SceneEditError("kind must be directional or point.")
        }
        return kind
    }

    // MARK: Cameras

    private static func editCamera(
        _ arguments: [String: Any], _ document: inout SceneDocument, _ frame: Int
    ) throws -> [String: Any] {
        let action = try action(arguments, ["add", "update", "duplicate", "delete"])
        var id: UUID
        if action == "add" {
            let active = document.activeCameraID
            id = document.addCamera(name: string(arguments, "name")).id
            if bool(arguments, "active") == false { document.activeCameraID = active }
        } else {
            if string(arguments, "camera") == nil, let active = document.activeCamera {
                id = active.id
            } else {
                id = try findID(
                    arguments, "camera", in: document.cameras.map { ($0.id, $0.name) }, noun: "camera")
            }
            if action == "delete" {
                guard document.cameras.count > 1 else {
                    throw SceneEditError("The scene needs at least one camera.")
                }
                document.deleteCamera(id)
                return ["deleted": id.uuidString]
            }
            if action == "duplicate" {
                guard let copy = document.duplicateCamera(id) else {
                    throw SceneEditError("The camera could not be duplicated.")
                }
                id = copy.id
            }
        }
        guard let index = document.cameras.firstIndex(where: { $0.id == id }) else {
            throw SceneEditError("The camera is unavailable.")
        }
        var changed = action != "update"
        if let name = string(arguments, "name") { document.renameCamera(id, to: name); changed = true }
        if let position = try vector(arguments, "position") {
            try setChannel(.position, position, id, arguments, &document, frame)
            changed = true
        }
        if let target = try vector(arguments, "look_at") {
            guard arguments["rotation"] == nil else {
                throw SceneEditError("Pass look_at or rotation, not both.")
            }
            let eye = document.evaluated(atFrame: frame).cameras[index].position
            let position = try vector(arguments, "position") ?? eye
            try setChannel(
                .rotation, try rotation(from: position, to: target), id, arguments, &document, frame)
            changed = true
        }
        if let rotation = try vector(arguments, "rotation") {
            try setChannel(.rotation, rotation, id, arguments, &document, frame)
            changed = true
        }
        if let fov = try float(arguments, "fov", in: 1...170) {
            try setChannel(.fov, Vec3(fov, 0, 0), id, arguments, &document, frame)
            changed = true
        }
        if let near = try float(arguments, "near", in: 0.0001...100_000) {
            document.cameras[index].znear = near; changed = true
        }
        if let far = try float(arguments, "far", in: 0.0001...1_000_000) {
            document.cameras[index].zfar = far; changed = true
        }
        guard document.cameras[index].zfar > document.cameras[index].znear else {
            throw SceneEditError("far must be greater than near.")
        }
        if bool(arguments, "active") == true { document.selectActiveCamera(id); changed = true }
        try requireChange(
            changed, "name, position, rotation, look_at, fov, near, far or active")
        let evaluated = document.evaluated(atFrame: frame)
        return cameraDictionary(evaluated.cameras[index], evaluated)
    }

    /// Euler angles for a camera (looks down -Z) at `eye` facing `target`.
    static func rotation(from eye: Vec3, to target: Vec3) throws -> Vec3 {
        let offset = target - eye
        guard offset.length > 1e-6 else {
            throw SceneEditError("look_at must differ from the camera position.")
        }
        let forward = offset.normalized()
        let degrees = Float(180 / Double.pi)
        let pitch = asin(min(max(forward.y, -1), 1))
        let yaw = atan2(-forward.x, -forward.z)
        // The document applies X then Y, which is exactly pitch then yaw.
        return Vec3(pitch * degrees, yaw * degrees, 0)
    }

    // MARK: Materials and render settings

    /// `studio_list_textures`; needs no open scene.
    public static func listTextures(_ arguments: [String: Any]) -> [String: Any] {
        let filter = string(arguments, "category")?.lowercased() ?? ""
        return ["textures": TextureLibrary.shared.textures
            .filter { filter.isEmpty || $0.category.lowercased().contains(filter) }
            .map { ["id": $0.id, "name": $0.name, "category": $0.category, "tile_size": number($0.tileSize)] as [String: Any] }]
    }

    private static func editMaterial(
        _ arguments: [String: Any], _ document: inout SceneDocument
    ) throws -> [String: Any] {
        let index: Int
        if let raw = int(arguments, "index") {
            index = raw
        } else {
            let name = try requiredString(arguments, "material")
            let matches = document.materials.indices.filter {
                document.materials[$0].name.caseInsensitiveCompare(name) == .orderedSame
            }
            guard matches.count == 1 else {
                throw SceneEditError(matches.isEmpty
                    ? "No material named \"\(name)\". Materials: \(document.materials.map(\.name).joined(separator: ", "))"
                    : "\(matches.count) materials are named \"\(name)\"; pass index (\(matches)).")
            }
            index = matches[0]
        }
        guard document.materials.indices.contains(index) else {
            throw SceneEditError("Material index \(index) is out of range.")
        }
        var material = document.materials[index]
        var changed = false
        if let name = string(arguments, "name") { material.name = name; changed = true }
        // The texture comes first: it sets a color and roughness that the
        // other arguments may override.
        if let raw = string(arguments, "texture") {
            switch raw.lowercased() {
            case "model": material.removeLibraryTexture(showingModelPictures: true)
            case Material.noTexture: material.removeLibraryTexture(showingModelPictures: false)
            default:
                guard let texture = TextureLibrary.shared.texture(named: raw) else {
                    throw SceneEditError(
                        "No library texture named \"\(raw)\". studio_list_textures lists them; \"model\" shows the model's own pictures and \"none\" shows none.")
                }
                material.apply(texture)
            }
            changed = true
        }
        if let color = try color(arguments, "color") {
            let alpha = (arguments["color"] as? [Any])?.count == 4 ? color.w : material.baseColor.w
            material.baseColor = Vec4(color.x, color.y, color.z, alpha)
            changed = true
        }
        if let roughness = try float(arguments, "roughness", in: 0...1) {
            material.roughness = roughness; changed = true
        }
        if let emissive = try color(arguments, "emissive") {
            material.emissive = Vec3(emissive.x, emissive.y, emissive.z); changed = true
        }
        if let metallic = try float(arguments, "metallic", in: 0...1) {
            material.metallic = metallic; changed = true
        }
        if let scale = try float(arguments, "texture_scale", in: 0.01...100) {
            material.textureScale = scale; changed = true
        }
        if let raw = string(arguments, "effect") {
            guard raw.lowercased() == "none" || SurfaceEffect(rawValue: raw.lowercased()) != nil else {
                throw SceneEditError("effect must be none, snow or water.")
            }
            material.effect = SurfaceEffect(rawValue: raw.lowercased()); changed = true
        }
        if let amount = try float(arguments, "effect_amount", in: 0...1) {
            material.effectAmount = amount; changed = true
        }
        try requireChange(
            changed,
            "name, color, roughness, metallic, emissive, texture, texture_scale, effect or effect_amount")
        document.materials[index] = material
        return materialDictionary(material, index: index)
    }

    private static func setRenderSettings(
        _ arguments: [String: Any], _ document: inout SceneDocument
    ) throws -> [String: Any] {
        var changed = false
        if let raw = string(arguments, "style") {
            guard let style = RenderStyle(rawValue: raw.lowercased()) else {
                throw SceneEditError("style must be clay, toon, realistic or film.")
            }
            document.style = style; changed = true
        }
        for (key, path) in [("width", \SceneDocument.width), ("height", \SceneDocument.height)] {
            guard let value = int(arguments, key) else { continue }
            guard (1...8192).contains(value) else { throw SceneEditError("\(key) must be 1...8192.") }
            document[keyPath: path] = value
            changed = true
        }
        if let value = bool(arguments, "dof_enabled") { document.dofEnabled = value; changed = true }
        if let value = bool(arguments, "animation_enabled") { document.animationEnabled = value; changed = true }
        if let value = try float(arguments, "fstop", in: 0.1...128) { document.fstop = value; changed = true }
        if let clay = arguments["clay"] {
            document.clay = try merging(clay, into: document.clay, field: "clay"); changed = true
        }
        if let toon = arguments["toon"] {
            document.toon = try merging(toon, into: document.toon, field: "toon"); changed = true
        }
        if let sky = arguments["sky"] {
            document.sky = try merging(sky, into: document.sky ?? SkyStyle(), field: "sky"); changed = true
        }
        if let raw = arguments["shaders"] {
            guard let items = raw as? [[String: Any]] else {
                throw SceneEditError("shaders must be a list of objects, each with a kind or an id.")
            }
            do {
                let stack = try TwoDStudioSession.sceneShaders(from: items, current: document.shaders ?? [])
                document.setShaderStack(stack, forLayer: nil)
            } catch TwoDSceneBuilderError.invalid(let reason) {
                throw SceneEditError("shaders: \(reason).")
            }
            changed = true
        }
        try requireChange(
            changed, "style, width, height, dof_enabled, fstop, animation_enabled, clay, toon, sky or shaders")
        return settingsDictionary(document)
    }

    /// Style settings with snake_case names, e.g. `key_intensity`.
    private static func styleDictionary<T: Encodable>(_ style: T) -> [String: Any] {
        guard let raw = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(style)) as? [String: Any]
        else { return [:] }
        var result: [String: Any] = [:]
        for (key, value) in raw {
            if let vector = value as? [String: Any] {
                result[snake(key)] = ["x", "y", "z"].compactMap { vector[$0] }
            } else {
                result[snake(key)] = value
            }
        }
        return result
    }

    private static func merging<T: Codable>(
        _ changes: Any, into style: T, field: String
    ) throws -> T {
        guard let changes = changes as? [String: Any], !changes.isEmpty else {
            throw SceneEditError("\(field) must be an object of settings.")
        }
        guard var raw = try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(style)) as? [String: Any] else {
            throw SceneEditError("\(field) settings are unavailable.")
        }
        for (name, value) in changes {
            guard let key = raw.keys.first(where: { $0 == name || snake($0) == name }) else {
                throw SceneEditError(
                    "Unknown \(field) setting \"\(name)\". Settings: \(raw.keys.map(snake).sorted().joined(separator: ", "))")
            }
            if raw[key] is [String: Any] {
                let vector: Vec3
                if key.lowercased().contains("color") {
                    guard let parsed = try color(changes, name) else {
                        throw SceneEditError("\(name) must be a color.")
                    }
                    vector = Vec3(parsed.x, parsed.y, parsed.z)
                } else {
                    guard let parsed = try self.vector(changes, name), parsed.length > 1e-6 else {
                        throw SceneEditError("\(name) must be a non-zero [x, y, z].")
                    }
                    vector = parsed.normalized()
                }
                raw[key] = ["x": Double(vector.x), "y": Double(vector.y), "z": Double(vector.z)]
            } else if style is SkyStyle, key == "isVisible" {
                guard let flag = bool(changes, name) else {
                    throw SceneEditError("\(name) must be true or false.")
                }
                raw[key] = flag
            } else {
                guard let number = try float(changes, name, in: 0...100_000) else {
                    throw SceneEditError("\(name) must be a number.")
                }
                if style is SkyStyle {
                    let range: ClosedRange<Float> = key == "haze" ? 1...10 : key == "cloudSpeed" ? 0...0.5 : 0...1
                    guard range.contains(number) else {
                        throw SceneEditError("\(name) must be from \(range.lowerBound) to \(range.upperBound).")
                    }
                }
                raw[key] = Double(number)
            }
        }
        return try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: raw))
    }

    private static func snake(_ name: String) -> String {
        name.reduce(into: "") { result, character in
            if character.isUppercase { result += "_" + character.lowercased() } else { result.append(character) }
        }
    }

    // MARK: Keyframes

    private static func setKeyframe(
        _ arguments: [String: Any], _ document: inout SceneDocument, _ frame: Int
    ) throws -> [String: Any] {
        let action = try action(arguments, ["set", "delete", "set_interpolation", "clear"])
        if action == "clear", string(arguments, "target") == nil {
            guard bool(arguments, "confirm") == true else {
                throw SceneEditError("Clearing every key in the scene requires confirm=true.")
            }
            document.clearTimeline()
            return ["key_frames": document.allKeyframeFrames()]
        }
        let targets = document.objects.map { ($0.id, $0.name) }
            + document.sceneCharacters.map { ($0.id, $0.name) }
            + document.lights.map { ($0.id, $0.name) }
            + document.cameras.map { ($0.id, $0.name) }
        if action == "set_interpolation", string(arguments, "target") == nil {
            guard let interpolation = try interpolation(arguments) else {
                throw SceneEditError("set_interpolation needs interpolation.")
            }
            guard document.allKeyframeFrames().contains(frame) else {
                throw SceneEditError("There is no key at frame \(frame).")
            }
            document.setInterpolationForKeys(frame: frame, interpolation: interpolation)
            return ["key_frames": document.allKeyframeFrames()]
        }
        let id = try findID(arguments, "target", in: targets, noun: "object, character, light or camera")
        let channels = document.channels(forTarget: id)
        let channel = try string(arguments, "channel").map { raw -> AnimationChannel in
            guard let channel = AnimationChannel(rawValue: raw.lowercased()), channels.contains(channel) else {
                throw SceneEditError(channels.isEmpty
                    ? "Characters have pose keys only; use studio_rig action=capture_pose."
                    : "channel must be \(channels.map(\.rawValue).joined(separator: ", ")) for that item.")
            }
            return channel
        }
        switch action {
        case "set":
            guard (document.startFrame...document.endFrame).contains(frame) else {
                throw SceneEditError("Frame \(frame) is outside \(document.startFrame)...\(document.endFrame); extend it with studio_set_timeline.")
            }
            guard !channels.isEmpty else {
                throw SceneEditError("Characters have pose keys only; use studio_rig action=capture_pose.")
            }
            if arguments["value"] != nil, channel == nil {
                throw SceneEditError("value needs channel.")
            }
            let evaluated = document.evaluated(atFrame: frame)
            for each in channel.map({ [$0] }) ?? channels {
                guard var value = evaluated.animationValue(targetID: id, channel: each) else { continue }
                if arguments["value"] != nil {
                    switch each {
                    case .fov: value = Vec3(try float(arguments, "value", in: 1...170) ?? value.x, 0, 0)
                    case .intensity: value = Vec3(try float(arguments, "value", in: 0...10_000) ?? value.x, 0, 0)
                    case .color:
                        if let color = try color(arguments, "value") { value = Vec3(color.x, color.y, color.z) }
                    default: value = try vector(arguments, "value") ?? value
                    }
                }
                document.setKeyframe(
                    targetID: id, channel: each, frame: frame, value: value,
                    interpolation: try interpolation(arguments)
                        ?? document.interpolation(targetID: id, channel: each, frame: frame) ?? .constant)
            }
        case "delete":
            guard document.allKeyframeFrames(targetID: id).contains(frame) else {
                throw SceneEditError("That item has no key at frame \(frame); its keys are at \(document.allKeyframeFrames(targetID: id)).")
            }
            if let channel {
                document.removeKeyframe(targetID: id, channel: channel, frame: frame)
            } else {
                document.removeKeyframes(targetID: id, frame: frame)
            }
        case "set_interpolation":
            guard let interpolation = try interpolation(arguments) else {
                throw SceneEditError("set_interpolation needs interpolation.")
            }
            guard document.allKeyframeFrames(targetID: id).contains(frame) else {
                throw SceneEditError("That item has no key at frame \(frame).")
            }
            document.setInterpolationForKeys(targetID: id, frame: frame, interpolation: interpolation)
        default:
            document.removeAllKeyframes(targetID: id)
        }
        return [
            "target": id.uuidString,
            "tracks": document.animationTracks.filter { $0.targetID == id }.map { track in
                ["channel": track.channel.rawValue, "keys": track.sortedKeyframes.map {
                    ["frame": $0.frame, "value": array($0.value),
                     "interpolation": $0.interpolation.rawValue] as [String: Any]
                }] as [String: Any]
            },
            "key_frames": document.allKeyframeFrames(targetID: id),
        ]
    }

    // MARK: Rigs

    private static func editRig(
        _ arguments: [String: Any], _ document: inout SceneDocument, _ base: Scene, _ frame: Int
    ) throws -> [String: Any] {
        let action = try action(arguments, [
            "get", "create", "add_bone", "update_bone", "remove_bone", "rebind",
            "pose", "capture_pose", "delete",
        ])
        let id = try findID(arguments, "object", in: document.objects.map { ($0.id, $0.name) }
            + document.sceneCharacters.map { ($0.id, $0.name) }, noun: "object or character")

        // Characters bring their skeleton from the GLB: pose keys only.
        if let index = document.characterIndex(id) {
            let character = document.sceneCharacters[index]
            guard base.skeletons.indices.contains(character.skeletonIndex) else {
                throw SceneEditError("The character's skeleton is unavailable.")
            }
            let joints = base.skeletons[character.skeletonIndex].jointNames
            switch action {
            case "get": break
            case "pose", "capture_pose":
                let pose = document.evaluated(atFrame: frame).sceneCharacters[index].jointRotations
                document.sceneCharacters[index].jointRotations = try posed(
                    pose, joints: joints, arguments, required: action == "pose")
                if action == "capture_pose" || !(character.poseKeyframes ?? []).isEmpty {
                    document.captureCharacterPose(
                        characterID: id, frame: frame, interpolation: try interpolation(arguments))
                }
            default:
                throw SceneEditError("A character's bones come from its GLB file; only get, pose and capture_pose apply.")
            }
            let evaluated = document.evaluated(atFrame: frame).sceneCharacters[index]
            return [
                "object": id.uuidString, "type": "character",
                "bones": joints.enumerated().map { joint, name in
                    ["index": joint, "name": name,
                     "rotation": array(evaluated.jointRotations.indices.contains(joint)
                        ? evaluated.jointRotations[joint] : .zero)] as [String: Any]
                },
                "pose_key_frames": (document.sceneCharacters[index].poseKeyframes ?? []).map(\.frame),
            ]
        }

        guard let index = document.objects.firstIndex(where: { $0.id == id }) else {
            throw SceneEditError("The object is unavailable.")
        }
        guard base.meshes.indices.contains(document.objects[index].meshIndex) else {
            throw SceneEditError("The object's source mesh is unavailable.")
        }
        let mesh = base.meshes[document.objects[index].meshIndex]
        if action == "create" {
            guard document.objects[index].rigging == nil else {
                throw SceneEditError("This object already has a rig.")
            }
            document.objects[index].rigging = try RigDefinition.automaticRig(
                for: mesh, name: "\(document.objects[index].name) Rig")
        }
        guard var rig = document.objects[index].rigging else {
            throw SceneEditError("This object has no rig; call studio_rig action=create first.")
        }
        func bone(_ key: String) throws -> Int {
            let name = try requiredString(arguments, key)
            let matches = rig.bones.indices.filter {
                rig.bones[$0].name.caseInsensitiveCompare(name) == .orderedSame
                    || rig.bones[$0].id.uuidString == name.uppercased()
            }
            guard matches.count == 1 else {
                throw SceneEditError(matches.isEmpty
                    ? "No bone \"\(name)\". Bones: \(rig.bones.map(\.name).joined(separator: ", "))"
                    : "More than one bone is named \"\(name)\"; pass its id.")
            }
            return matches[0]
        }
        switch action {
        case "delete":
            guard bool(arguments, "confirm") == true else {
                throw SceneEditError("Deleting a rig and its poses requires confirm=true.")
            }
            document.objects[index].rigging = nil
            return ["object": id.uuidString, "deleted_rig": rig.name]
        case "add_bone":
            let parent = try string(arguments, "parent") == nil ? 0 : bone("parent")
            guard let added = rig.addChildBone(to: parent, name: string(arguments, "name")) else {
                throw SceneEditError("The bone could not be added.")
            }
            if let position = try vector(arguments, "position") { rig.bones[added].restTranslation = position }
            try rig.rebindWeights(to: mesh)
        case "update_bone":
            let target = try bone("bone")
            var changed = false
            if let name = string(arguments, "name") { _ = rig.renameBone(at: target, to: name); changed = true }
            if let raw = string(arguments, "parent") {
                let parent = raw.lowercased() == "none" ? nil : try bone("parent")
                guard rig.setParent(of: target, to: parent) else {
                    throw SceneEditError("That parent would make a loop in the bone tree.")
                }
                changed = true
            }
            if let position = try vector(arguments, "position") {
                rig.bones[target].restTranslation = position
                changed = true
            }
            try requireChange(changed, "name, parent or position")
            try rig.rebindWeights(to: mesh)
        case "remove_bone":
            guard rig.removeLeafBone(at: try bone("bone")) else {
                throw SceneEditError("Only a bone without children can be removed, and one bone must stay.")
            }
            try rig.rebindWeights(to: mesh)
        case "rebind":
            try rig.rebindWeights(to: mesh)
        case "pose", "capture_pose":
            if let pose = rig.interpolatedPose(atFrame: frame) { rig.jointRotations = pose }
            rig.jointRotations = try posed(
                rig.jointRotations, joints: rig.bones.map(\.name), arguments, required: action == "pose")
            if action == "capture_pose" || !(rig.poseKeyframes ?? []).isEmpty {
                let existing = rig.poseKeyframes?.first { $0.frame == frame }?.interpolation
                rig.capturePose(
                    atFrame: frame, interpolation: try interpolation(arguments) ?? existing ?? .constant)
            }
        default: break
        }
        if action != "get" { document.objects[index].rigging = rig }
        let pose = rig.interpolatedPose(atFrame: frame) ?? rig.jointRotations
        return [
            "object": id.uuidString, "type": "object", "rig": rig.name,
            "bones": rig.bones.enumerated().map { joint, bone in
                ["index": joint, "id": bone.id.uuidString, "name": bone.name,
                 "parent": bone.parentIndex.map { rig.bones[$0].name } as Any? ?? NSNull(),
                 "position": array(bone.restTranslation),
                 "rotation": array(pose.indices.contains(joint) ? pose[joint] : .zero)] as [String: Any]
            },
            "pose_key_frames": (rig.poseKeyframes ?? []).map(\.frame),
        ]
    }

    /// Applies `rotations`: {"Bone name": [x, y, z]} in degrees.
    private static func posed(
        _ current: [Vec3], joints: [String], _ arguments: [String: Any], required: Bool
    ) throws -> [Vec3] {
        var pose = current
        while pose.count < joints.count { pose.append(.zero) }
        guard let rotations = arguments["rotations"] as? [String: Any], !rotations.isEmpty else {
            if required || arguments["rotations"] != nil {
                throw SceneEditError("rotations must map bone names to [x, y, z] degrees.")
            }
            return pose
        }
        for name in rotations.keys.sorted() {
            guard let joint = joints.firstIndex(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) else {
                throw SceneEditError("No bone \"\(name)\". Bones: \(joints.joined(separator: ", "))")
            }
            pose[joint] = try vector(rotations, name) ?? .zero
        }
        return pose
    }

    // MARK: Movie timeline

    public static func movieTimeline(
        _ arguments: [String: Any], project: inout EpisodeProject
    ) throws -> [String: Any] {
        let action = try action(arguments, [
            "get", "reset", "set_frame_rate", "add_clip", "trim_clip", "move_clip", "remove_clip",
            "add_audio", "update_audio", "remove_audio",
        ])
        var timeline = project.movieTimeline ?? MovieTimeline(project: project)
        func clipIndex() throws -> Int {
            guard let id = UUID(uuidString: try requiredString(arguments, "clip_id")),
                  let index = timeline.clips.firstIndex(where: { $0.id == id }) else {
                throw SceneEditError("No movie clip has that clip_id.")
            }
            return index
        }
        func trim(_ index: Int) throws {
            var clip = timeline.clips[index]
            guard let shot = project.shots.first(where: { $0.id == clip.shotID }) else {
                throw SceneEditError("The clip's shot no longer exists.")
            }
            clip.inFrame = int(arguments, "in_frame") ?? clip.inFrame
            clip.outFrame = int(arguments, "out_frame") ?? clip.outFrame
            let range = shot.sceneDocument
            guard clip.inFrame >= range.startFrame, clip.outFrame <= range.endFrame,
                  clip.inFrame <= clip.outFrame else {
                throw SceneEditError("in_frame and out_frame must be inside \(range.startFrame)...\(range.endFrame) for \(shot.name).")
            }
            timeline.clips[index] = clip
        }
        func editAudio(_ clip: inout MovieAudioClip) throws {
            if let value = int(arguments, "start_frame") { clip.timelineStartFrame = value }
            if let value = double(arguments, "source_start_seconds") { clip.sourceStartSeconds = value }
            if let value = double(arguments, "source_end_seconds") { clip.sourceEndSeconds = value }
            if let value = try float(arguments, "volume", in: 0...1) { clip.volume = value }
            guard clip.timelineStartFrame >= 0, clip.sourceStartSeconds >= 0,
                  clip.sourceEndSeconds.map({ $0 > clip.sourceStartSeconds }) ?? true else {
                throw SceneEditError("Audio needs start_frame ≥ 0 and source_end_seconds after source_start_seconds.")
            }
        }
        switch action {
        case "get": break
        case "reset":
            guard bool(arguments, "confirm") == true else {
                throw SceneEditError("Resetting the cut to every shot in order requires confirm=true.")
            }
            timeline = MovieTimeline(project: project)
        case "set_frame_rate":
            guard let rate = double(arguments, "frame_rate"), (1...120).contains(rate) else {
                throw SceneEditError("frame_rate must be 1...120.")
            }
            timeline.frameRate = rate
        case "add_clip":
            guard let id = UUID(uuidString: try requiredString(arguments, "shot_id")),
                  let shot = project.shots.first(where: { $0.id == id }) else {
                throw SceneEditError("No shot has that shot_id.")
            }
            timeline.addClip(for: shot)
            try trim(timeline.clips.count - 1)
        case "trim_clip": try trim(try clipIndex())
        case "move_clip":
            let clip = timeline.clips.remove(at: try clipIndex())
            guard let position = int(arguments, "position"), (1...timeline.clips.count + 1).contains(position) else {
                throw SceneEditError("position must be 1...\(timeline.clips.count + 1).")
            }
            timeline.clips.insert(clip, at: position - 1)
        case "remove_clip": timeline.clips.remove(at: try clipIndex())
        case "add_audio":
            let path = try requiredString(arguments, "path")
            guard path.hasPrefix("/"), FileManager.default.fileExists(atPath: path) else {
                throw SceneEditError("path must be an absolute path to an existing audio file.")
            }
            var clip = MovieAudioClip(path: path)
            try editAudio(&clip)
            timeline.audioClips.append(clip)
        default:
            guard let id = UUID(uuidString: try requiredString(arguments, "audio_id")),
                  let index = timeline.audioClips.firstIndex(where: { $0.id == id }) else {
                throw SceneEditError("No movie audio has that audio_id.")
            }
            if action == "remove_audio" {
                timeline.audioClips.remove(at: index)
            } else {
                try editAudio(&timeline.audioClips[index])
            }
        }
        if action != "get" { project.movieTimeline = timeline }
        return [
            "frame_rate": timeline.frameRate,
            "total_frames": timeline.clips.compactMap(\.frameCount).reduce(0, +),
            "clips": timeline.clips.enumerated().map { index, clip in
                ["clip_id": clip.id.uuidString, "position": index + 1,
                 "shot_id": clip.shotID.uuidString,
                 "shot_name": project.shots.first { $0.id == clip.shotID }?.name as Any? ?? NSNull(),
                 "in_frame": clip.inFrame, "out_frame": clip.outFrame] as [String: Any]
            },
            "audio": timeline.audioClips.map {
                ["audio_id": $0.id.uuidString, "path": $0.path, "start_frame": $0.timelineStartFrame,
                 "source_start_seconds": $0.sourceStartSeconds,
                 "source_end_seconds": $0.sourceEndSeconds as Any? ?? NSNull(),
                 "volume": number($0.volume)] as [String: Any]
            },
        ]
    }

    // MARK: Library and guide

    public static func library(folders: [URL], query: String?) -> [String: Any] {
        let items = PropLibrary.scan(folders: folders).filter { item in
            query.map { item.name.localizedCaseInsensitiveContains($0) } ?? true
        }
        return [
            "folders": folders.map(\.path),
            "items": items.map { ["name": $0.name, "path": $0.url.path] },
            "next": "studio_import_asset with an item's path",
        ]
    }

    public static func guide(topic: String?) throws -> [String: Any] {
        guard let topic else {
            return ["topics": StudioGuide.sections.map(\.title)]
        }
        let matches = StudioGuide.sections.filter { $0.title.localizedCaseInsensitiveContains(topic) }
        guard !matches.isEmpty else {
            throw SceneEditError("No guide topic matches \"\(topic)\". Topics: \(StudioGuide.sections.map(\.title).joined(separator: ", "))")
        }
        return ["sections": matches.map { ["title": $0.title, "body": $0.body] }]
    }

    // MARK: Helpers

    /// Keyed channels (or key=true) get a key at `frame`, as in the app;
    /// otherwise the resting value changes for the whole shot.
    private static func setChannel(
        _ channel: AnimationChannel, _ value: Vec3, _ id: UUID,
        _ arguments: [String: Any], _ document: inout SceneDocument, _ frame: Int
    ) throws {
        let isKeyed = document.hasKeyframes(targetID: id, channel: channel)
        guard bool(arguments, "key") ?? isKeyed else {
            guard !isKeyed else {
                throw SceneEditError("\(channel.rawValue) is keyframed, so key=false would have no effect; delete its keys first.")
            }
            document.setAnimationValue(value, targetID: id, channel: channel)
            return
        }
        guard (document.startFrame...document.endFrame).contains(frame) else {
            throw SceneEditError("Frame \(frame) is outside \(document.startFrame)...\(document.endFrame).")
        }
        document.setKeyframe(
            targetID: id, channel: channel, frame: frame, value: value,
            interpolation: try interpolation(arguments)
                ?? document.interpolation(targetID: id, channel: channel, frame: frame) ?? .constant)
    }

    private static func interpolation(_ arguments: [String: Any]) throws -> KeyInterpolation? {
        guard let raw = string(arguments, "interpolation") else { return nil }
        guard let value = KeyInterpolation.named(raw) else {
            throw SceneEditError("interpolation must be hold, linear, ease_in, ease_out or ease_in_out.")
        }
        return value
    }

    private static func findID(
        _ arguments: [String: Any], _ key: String, in items: [(UUID, String)], noun: String
    ) throws -> UUID {
        let reference = try requiredString(arguments, key)
        if let id = UUID(uuidString: reference), items.contains(where: { $0.0 == id }) { return id }
        let matches = items.filter { $0.1.caseInsensitiveCompare(reference) == .orderedSame }
        guard matches.count == 1 else {
            throw SceneEditError(matches.isEmpty
                ? "No \(noun) \"\(reference)\". Available: \(items.map(\.1).joined(separator: ", "))"
                : "\(matches.count) items are named \"\(reference)\"; pass the id from studio_list_scene.")
        }
        return matches[0].0
    }

    private static func action(_ arguments: [String: Any], _ allowed: [String]) throws -> String {
        let action = string(arguments, "action")?.lowercased() ?? allowed[0]
        guard allowed.contains(action) else {
            throw SceneEditError("action must be \(allowed.joined(separator: ", ")).")
        }
        return action
    }

    private static func requireChange(_ changed: Bool, _ fields: String) throws {
        guard changed else { throw SceneEditError("Nothing to change; pass \(fields).") }
    }

    private static func string(_ arguments: [String: Any], _ key: String) -> String? {
        TwoDStudioSession.string(arguments, key)
    }

    private static func requiredString(_ arguments: [String: Any], _ key: String) throws -> String {
        guard let value = string(arguments, key) else {
            throw SceneEditError("Missing required string argument '\(key)'.")
        }
        return value
    }

    private static func int(_ arguments: [String: Any], _ key: String) -> Int? {
        TwoDStudioSession.int(arguments, key)
    }

    private static func bool(_ arguments: [String: Any], _ key: String) -> Bool? {
        TwoDStudioSession.bool(arguments, key)
    }

    private static func double(_ arguments: [String: Any], _ key: String) -> Double? {
        TwoDStudioSession.double(arguments, key)
    }

    private static func float(
        _ arguments: [String: Any], _ key: String, in range: ClosedRange<Float>
    ) throws -> Float? {
        guard let raw = arguments[key], !(raw is NSNull) else { return nil }
        guard let value = double(arguments, key).map(Float.init), range.contains(value) else {
            throw SceneEditError("\(key) must be a number from \(range.lowerBound) to \(range.upperBound).")
        }
        return value
    }

    private static func vector(_ arguments: [String: Any], _ key: String) throws -> Vec3? {
        guard let raw = arguments[key], !(raw is NSNull) else { return nil }
        guard let values = (raw as? [Any])?.compactMap({ ($0 as? NSNumber)?.floatValue }),
              values.count == 3, (raw as? [Any])?.count == 3,
              values.allSatisfy({ $0.isFinite && abs($0) <= 1_000_000 }) else {
            throw SceneEditError("\(key) must be [x, y, z] numbers.")
        }
        return Vec3(values[0], values[1], values[2])
    }

    /// Scale accepts one number for a uniform scale.
    private static func scaleVector(_ arguments: [String: Any]) throws -> Vec3? {
        let scale = arguments["scale"] is NSNumber
            ? double(arguments, "scale").map { Vec3(Float($0), Float($0), Float($0)) }
            : try vector(arguments, "scale")
        guard let scale else { return nil }
        guard [scale.x, scale.y, scale.z].allSatisfy({ $0.isFinite && abs($0) > 1e-6 && abs($0) <= 1_000_000 }) else {
            throw SceneEditError("scale must not be zero.")
        }
        return scale
    }

    /// "#RRGGBB" (as seen on screen, sRGB) or linear [r, g, b] / [r, g, b, a].
    private static func color(_ arguments: [String: Any], _ key: String) throws -> Vec4? {
        guard let raw = arguments[key], !(raw is NSNull) else { return nil }
        if let hex = raw as? String {
            let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
            guard digits.count == 6, let value = UInt32(digits, radix: 16) else {
                throw SceneEditError("\(key) must be \"#RRGGBB\" or [r, g, b].")
            }
            func linear(_ shift: UInt32) -> Float {
                let x = Float((value >> shift) & 0xFF) / 255
                return x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
            }
            return Vec4(linear(16), linear(8), linear(0), 1)
        }
        guard let list = raw as? [Any], list.count == 3 || list.count == 4 else {
            throw SceneEditError("\(key) must be \"#RRGGBB\" or [r, g, b].")
        }
        let values = list.compactMap { ($0 as? NSNumber)?.floatValue }
        guard values.count == list.count, values.allSatisfy({ (0...1).contains($0) }) else {
            throw SceneEditError("\(key) values must be 0...1.")
        }
        return Vec4(values[0], values[1], values[2], values.count == 4 ? values[3] : 1)
    }

    /// Rounded so JSON shows 0.35 rather than 0.3499999940395355.
    private static func number(_ value: Float) -> Double {
        (Double(value) * 10_000).rounded() / 10_000
    }

    private static func array(_ value: Vec3) -> [Double] {
        [number(value.x), number(value.y), number(value.z)]
    }
}
