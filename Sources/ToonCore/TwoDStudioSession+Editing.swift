import Foundation

// MARK: - Editing tools for the 2D MCP session
//
// Tools that change or remove what is already in the scene (layers, cels,
// FX, audio, puppets, references), plus the on-device checks. They match
// actions in the 2D window, so an AI can finish and correct a scene
// without the mouse. Same rules as the rest of the session: work on a copy,
// validate, then store, so a failed tool changes nothing.

extension TwoDStudioSession {
    static let editingToolNames: Set<String> = [
        "studio_2d_update_document", "studio_2d_update_layer",
        "studio_2d_delete_layer", "studio_2d_edit_cel",
        "studio_2d_erase", "studio_2d_update_fx",
        "studio_2d_lip_sync", "studio_2d_blend_inbetween",
        "studio_2d_palette_cleanup", "studio_2d_smudge",
        "studio_2d_director_check",
        "studio_2d_copilot_prepare_request",
        "studio_2d_audio_edit_clip", "studio_2d_audio_edit_track",
        "studio_2d_audio_edit_marker", "studio_2d_audio_set_master",
        "studio_2d_audio_export_wav",
        "studio_2d_references_remove",
        "studio_2d_puppet_edit", "studio_2d_puppet_library",
        "studio_2d_assemble_episode",
    ]

    /// Tools handled by whoever owns the session (the app window or the
    /// headless server) because they need its undo history or playhead.
    public static let hostToolNames: Set<String> = [
        "studio_2d_undo", "studio_2d_redo", "studio_2d_transport",
    ]

    /// Tools that decode or encode media. The macOS runner handles these;
    /// the core session cannot.
    public static let mediaOnlyToolNames: Set<String> = [
        "studio_2d_lip_sync", "studio_2d_blend_inbetween",
        "studio_2d_palette_cleanup", "studio_2d_smudge",
        "studio_2d_audio_export_wav", "studio_2d_assemble_episode",
    ]

    /// Tools that work with no 2D document open.
    public static let documentFreeToolNames: Set<String> = [
        "studio_2d_copilot_list_requests", "studio_2d_copilot_get_request",
        "studio_2d_assemble_episode",
    ]

    mutating func executeEditing(tool: String, arguments: [String: Any]) throws -> Any {
        switch tool {
        case "studio_2d_update_document": return try updateDocument(arguments)
        case "studio_2d_update_layer": return try updateLayer(arguments)
        case "studio_2d_delete_layer": return try deleteLayer(arguments)
        case "studio_2d_edit_cel": return try editCel(arguments)
        case "studio_2d_erase": return try erase(arguments)
        case "studio_2d_update_fx": return try updateFX(arguments)
        case "studio_2d_director_check": return try directorCheck()
        case "studio_2d_copilot_prepare_request": return try copilotPrepareRequest(arguments)
        case "studio_2d_audio_edit_clip": return try audioEditClip(arguments)
        case "studio_2d_audio_edit_track": return try audioEditTrack(arguments)
        case "studio_2d_audio_edit_marker": return try audioEditMarker(arguments)
        case "studio_2d_audio_set_master": return try audioSetMaster(arguments)
        case "studio_2d_references_remove": return try referencesRemove(arguments)
        case "studio_2d_puppet_edit": return try puppetEdit(arguments)
        case "studio_2d_puppet_library": return try puppetLibrary(arguments)
        default:
            if Self.mediaOnlyToolNames.contains(tool) {
                throw invalid("\(tool) needs the macOS media runner")
            }
            throw invalid("unknown 2D studio tool: \(tool)")
        }
    }

    // MARK: Shared helpers

    private func invalid(_ message: String) -> TwoDSceneBuilderError {
        .invalid(message)
    }

    private mutating func commit(_ document: TwoDAnimationDocument) throws {
        try document.validate()
        self.document = document
        isDirty = true
    }

    private func requireAction(
        _ arguments: [String: Any], _ allowed: [String]
    ) throws -> String {
        let action = try Self.requiredString(arguments, "action").lowercased()
        guard allowed.contains(action) else {
            throw invalid("action must be \(allowed.joined(separator: ", "))")
        }
        return action
    }

    private func requireChange(_ changed: Bool, _ fields: String) throws {
        guard changed else { throw invalid("nothing to change; pass \(fields)") }
    }

    private static func float(_ arguments: [String: Any], _ key: String) -> Float? {
        double(arguments, key).map(Float.init)
    }

    /// nil = not passed, .some(nil) = cleared with null / "none".
    private static func clearable(
        _ arguments: [String: Any], _ key: String
    ) -> String?? {
        guard let value = arguments[key] else { return nil }
        if value is NSNull { return .some(nil) }
        guard let text = value as? String else { return nil }
        return text.isEmpty || text.lowercased() == "none" ? .some(nil) : .some(text)
    }

    private static func interpolation(
        _ arguments: [String: Any]
    ) throws -> KeyInterpolation {
        guard let name = string(arguments, "interpolation") else { return .easeInOut }
        guard let value = KeyInterpolation.named(name) else {
            throw TwoDSceneBuilderError.invalid(
                "interpolation must be hold, linear, ease_in, ease_out or ease_in_out")
        }
        return value
    }

    // MARK: Document and layers

    private mutating func updateDocument(_ arguments: [String: Any]) throws -> [String: Any] {
        var document = try documentRequired()
        var changed = false
        if let name = Self.string(arguments, "name") {
            document.name = name
            changed = true
        }
        if let color = arguments["background_color"] {
            document.backgroundColor = try Self.decodeColor(color, palette: document.palette)
            changed = true
        }
        if let width = Self.int(arguments, "width") { document.width = width; changed = true }
        if let height = Self.int(arguments, "height") { document.height = height; changed = true }
        if let amount = Self.float(arguments, "paper_grain") {
            document.paper.amount = amount
            changed = true
        }
        try requireChange(changed, "name, background_color, width, height or paper_grain")
        try commit(document)
        var result = compactState()
        result["paper_grain"] = Double(document.paper.amount)
        return result
    }

    private mutating func updateLayer(_ arguments: [String: Any]) throws -> [String: Any] {
        var document = try documentRequired()
        let id = try layerIDArgument(arguments, in: document)
        guard var index = document.layers.firstIndex(where: { $0.id == id }) else {
            throw invalid("layer not found")
        }
        var changed = false
        if let name = Self.string(arguments, "name") {
            guard !document.layers.contains(where: { $0.name == name && $0.id != id }) else {
                throw invalid("a layer named \"\(name)\" already exists; layer names must be unique")
            }
            document.layers[index].name = name
            changed = true
        }
        if let visible = Self.bool(arguments, "visible") {
            document.layers[index].isVisible = visible
            changed = true
        }
        if let opacity = Self.float(arguments, "opacity") {
            document.layers[index].opacity = opacity
            changed = true
        }
        if let parallax = Self.float(arguments, "parallax") {
            document.layers[index].parallaxFactor = parallax
            changed = true
        }
        if let delay = Self.int(arguments, "delay_frames") {
            guard document.setLagDelay(delay, forLayer: id) else {
                throw invalid("delay_frames applies only to mirror layers and must be 0...10000")
            }
            changed = true
        }
        if let parent = Self.clearable(arguments, "parent") {
            let parentID = try parent.map { try document.layerID(namedOrID: $0) }
            if document.layers[index].parentID != parentID {
                // A switch key cannot point at a layer that left the switch.
                for other in document.layers.indices {
                    document.layers[other].switchKeyframes.removeAll { $0.childLayerID == id }
                }
                document.layers[index].parentID = parentID
            }
            changed = true
        }
        if let order = Self.string(arguments, "order")?.lowercased() {
            let target: Int
            switch order {
            case "front": target = document.layers.count - 1
            case "back": target = 0
            case "forward": target = min(index + 1, document.layers.count - 1)
            case "backward": target = max(index - 1, 0)
            default: throw invalid("order must be front, back, forward or backward")
            }
            document.layers.insert(document.layers.remove(at: index), at: target)
            changed = true
        }
        for (key, offset) in [("above", 1), ("below", 0)] {
            guard let reference = Self.string(arguments, key) else { continue }
            let otherID = try document.layerID(namedOrID: reference)
            guard otherID != id else { throw invalid("\(key) must name a different layer") }
            index = document.layers.firstIndex { $0.id == id } ?? index
            let layer = document.layers.remove(at: index)
            guard let other = document.layers.firstIndex(where: { $0.id == otherID }) else {
                throw invalid("layer not found")
            }
            document.layers.insert(layer, at: other + offset)
            changed = true
        }
        try requireChange(
            changed, "name, visible, opacity, parallax, parent, delay_frames, order, above or below")
        try commit(document)
        guard let layer = document.layers.first(where: { $0.id == id }) else {
            throw invalid("layer not found")
        }
        return [
            "layer_id": id.uuidString, "name": layer.name,
            "visible": layer.isVisible, "opacity": Double(layer.opacity),
            "parallax": Double(layer.parallaxFactor),
            "parent_id": layer.parentID?.uuidString as Any? ?? NSNull(),
            "layer_order_back_to_front": document.layers.map(\.name),
        ]
    }

    private mutating func deleteLayer(_ arguments: [String: Any]) throws -> [String: Any] {
        var document = try documentRequired()
        let id = try layerIDArgument(arguments, in: document)
        guard Self.bool(arguments, "confirm") == true else {
            throw invalid("deleting a layer requires confirm=true")
        }
        // Children and mirrors first, so every removal is a leaf removal.
        var doomed = [id]
        var cursor = 0
        while cursor < doomed.count {
            let current = doomed[cursor]
            doomed += document.layers
                .filter { $0.parentID == current || $0.follow?.sourceLayerID == current }
                .map(\.id).filter { !doomed.contains($0) }
            cursor += 1
        }
        let names = doomed.map { id in
            document.layers.first { $0.id == id }?.name ?? id.uuidString
        }
        if doomed.count > 1, Self.bool(arguments, "include_children") != true {
            throw invalid(
                "that layer has children or mirrors (\(names.dropFirst().joined(separator: ", "))); pass include_children=true to delete them too, or reparent them with studio_2d_update_layer")
        }
        var remaining = doomed
        while !remaining.isEmpty {
            guard let leaf = remaining.lastIndex(where: { document.removeLeafLayer($0) }) else {
                throw invalid("the layer could not be deleted")
            }
            remaining.remove(at: leaf)
        }
        try commit(document)
        return ["deleted": names, "layers": document.layers.map(\.name)]
    }

    // MARK: Cels

    private mutating func editCel(_ arguments: [String: Any]) throws -> [String: Any] {
        var document = try documentRequired()
        let action = try requireAction(arguments, [
            "new", "duplicate", "move", "delete", "clear", "mark", "merge_paint",
        ])
        let id = try layerIDArgument(arguments, in: document)
        guard let layerIndex = document.layers.firstIndex(where: { $0.id == id }) else {
            throw invalid("layer not found")
        }
        let frame = Self.int(arguments, "frame") ?? document.startFrame
        func requireCel() throws -> Int {
            guard let index = document.layers[layerIndex].cels
                .firstIndex(where: { $0.frame == frame }) else {
                let frames = document.layers[layerIndex].cels.map(\.frame).sorted()
                throw invalid("no cel starts at frame \(frame) on that layer; cels start at \(frames)")
            }
            return index
        }
        func destination() throws -> Int {
            guard let to = Self.int(arguments, "to_frame") else {
                throw invalid("\(action) needs to_frame")
            }
            guard (document.startFrame...document.endFrame).contains(to) else {
                throw invalid("to_frame \(to) is outside \(document.startFrame)...\(document.endFrame); extend it with studio_2d_set_timing")
            }
            guard !document.layers[layerIndex].cels.contains(where: { $0.frame == to }) else {
                throw invalid("a cel already starts at frame \(to)")
            }
            return to
        }
        var result: [String: Any] = [
            "action": action, "layer_id": id.uuidString, "frame": frame,
        ]
        switch action {
        case "new":
            guard !document.layers[layerIndex].cels.contains(where: { $0.frame == frame }) else {
                throw invalid("a cel already starts at frame \(frame)")
            }
            guard document.setCel(TwoDCel(frame: frame), forLayer: id) else {
                throw invalid("could not add a cel; the layer must be a drawing or cutout layer and the frame inside the document range")
            }
        case "duplicate":
            _ = try requireCel()
            let to = try destination()
            guard document.duplicateCel(forLayer: id, fromFrame: frame, toFrame: to) else {
                throw invalid("the cel could not be duplicated")
            }
            result["to_frame"] = to
        case "move":
            let celIndex = try requireCel()
            let to = try destination()
            document.layers[layerIndex].cels[celIndex].frame = to
            document.layers[layerIndex].cels.sort { $0.frame < $1.frame }
            result["to_frame"] = to
        case "delete":
            _ = try requireCel()
            document.removeCel(forLayer: id, atFrame: frame)
        case "clear":
            let celIndex = try requireCel()
            let old = document.layers[layerIndex].cels[celIndex]
            document.layers[layerIndex].cels[celIndex] = TwoDCel(
                id: old.id, frame: old.frame, role: old.role)
        case "mark":
            _ = try requireCel()
            let role: TwoDCelRole?
            switch Self.clearable(arguments, "role") {
            case .some(.some(let name)):
                guard let named = TwoDCelRole(rawValue: name.lowercased()) else {
                    throw invalid("role must be key, breakdown, inbetween or none")
                }
                role = named
            case .some(.none): role = nil
            case .none: throw invalid("mark needs role: key, breakdown, inbetween or none")
            }
            document.setCelRole(role, forLayer: id, atFrame: frame)
            result["role"] = role?.rawValue as Any? ?? NSNull()
        default: // merge_paint
            _ = try requireCel()
            result["merged_patches"] = document.mergePatches(onLayer: id, atFrame: frame)
        }
        try commit(document)
        result["cel_frames"] = document.layers[layerIndex].cels.map(\.frame).sorted()
        return result
    }

    /// Option+Eraser: removes whole strokes/fills the path touches.
    private mutating func erase(_ arguments: [String: Any]) throws -> [String: Any] {
        var document = try documentRequired()
        let id = try layerIDArgument(arguments, in: document)
        let frame = Self.int(arguments, "frame") ?? document.startFrame
        let points = ((arguments["points"] as? [Any]) ?? []).compactMap { Self.puppetPoint($0) }
        guard !points.isEmpty, points.count == (arguments["points"] as? [Any])?.count else {
            throw invalid("points must be [[x, y], ...] in stage pixels")
        }
        let size = Self.float(arguments, "size") ?? 24
        guard size.isFinite, size > 0 else { throw invalid("size must be greater than 0") }
        let path = points.count == 1 ? [points[0], points[0]] : points
        let eraser = TwoDStroke(points: path, color: Vec4(0, 0, 0, 1), width: size)
        guard let removed = document.eraseItems(
            intersecting: eraser, onLayer: id, atFrame: frame) else {
            throw invalid("no cel starts at frame \(frame) on that layer")
        }
        if removed > 0 { try commit(document) }
        return ["layer_id": id.uuidString, "frame": frame, "removed_items": removed]
    }

    // MARK: FX

    private mutating func updateFX(_ arguments: [String: Any]) throws -> [String: Any] {
        var document = try documentRequired()
        let id = try layerIDArgument(arguments, in: document)
        guard var fx = document.layers.first(where: { $0.id == id })?.fx else {
            throw invalid("that layer is not an FX layer")
        }
        func keys(_ name: String, _ valueKey: String) throws -> [TwoDFXAmountKeyframe]? {
            guard let raw = arguments[name] else { return nil }
            guard let list = raw as? [Any] else { throw invalid("\(name) must be a list") }
            let parsed = try list.map { entry -> TwoDFXAmountKeyframe in
                guard let dict = entry as? [String: Any],
                      let frame = Self.int(dict, "frame"),
                      let value = Self.float(dict, valueKey) ?? Self.float(dict, "amount") else {
                    throw invalid("\(name) entries need frame and \(valueKey)")
                }
                return TwoDFXAmountKeyframe(
                    frame: frame, amount: value, interpolation: try Self.interpolation(dict))
            }
            guard Set(parsed.map(\.frame)).count == parsed.count else {
                throw invalid("\(name) has two keys on the same frame")
            }
            return parsed.sorted { $0.frame < $1.frame }
        }
        var changed = false
        if let amount = Self.float(arguments, "amount") { fx.amount = amount; changed = true }
        if let speed = Self.float(arguments, "speed") { fx.speed = speed; changed = true }
        if let color = arguments["color"] {
            fx.color = try Self.decodeColor(color, palette: document.palette)
            changed = true
        }
        if let cycle = Self.int(arguments, "cycle_frames") { fx.cycleFrames = cycle; changed = true }
        if let list = try keys("amount_keys", "amount") { fx.amountKeyframes = list; changed = true }
        if let list = try keys("position_keys", "position") { fx.positionKeyframes = list; changed = true }
        try requireChange(
            changed, "amount, speed, color, cycle_frames, amount_keys or position_keys")
        guard document.setFXSettings(fx, forLayer: id) else {
            throw invalid("invalid FX settings; check amount 0...1, speed, cycle_frames and that keys are inside the frame range")
        }
        try commit(document)
        return [
            "layer_id": id.uuidString, "fx_kind": fx.kind.rawValue,
            "amount": Double(fx.amount), "speed": Double(fx.speed),
            "cycle_frames": fx.cycleFrames,
            "amount_key_frames": fx.amountKeyframes.map(\.frame),
            "position_key_frames": fx.positionKeyframes.map(\.frame),
        ]
    }

    // MARK: Lip sync (analysis is core; the media runner decodes the file)

    /// Where the lip-sync audio comes from and which frames it covers.
    public struct LipSyncSource: Sendable {
        public var path: String
        public var startFrame: Int
        public var endFrame: Int
        public var trimSeconds: Double
    }

    /// Resolves clip_id, path, or the first Dialogue clip.
    public func lipSyncSource(_ arguments: [String: Any]) throws -> LipSyncSource {
        let document = try documentRequired()
        if let path = Self.string(arguments, "path") {
            let start = Self.int(arguments, "start_frame") ?? document.startFrame
            return LipSyncSource(
                path: path, startFrame: start,
                endFrame: min(Self.int(arguments, "end_frame") ?? document.endFrame, document.endFrame),
                trimSeconds: 0)
        }
        let clip: TwoDAudioClip
        if Self.string(arguments, "clip_id") != nil {
            clip = try audioClip(arguments, in: document).clip
        } else if let first = document.audioTimeline.tracks
            .first(where: { $0.kind == .dialogue })?.clips.first {
            clip = first
        } else {
            throw invalid("no Dialogue clip in the scene; add one with studio_2d_audio_add_clip or pass path")
        }
        return LipSyncSource(
            path: clip.path, startFrame: clip.startFrame,
            endFrame: min(clip.endFrame - 1, document.endFrame),
            trimSeconds: Double(clip.trimInFrames) / document.fps)
    }

    /// Keys a mouth switch layer from decoded voice samples.
    public mutating func applyLipSync(
        _ arguments: [String: Any], source: LipSyncSource,
        samples: [Float], sampleRate: Double
    ) throws -> [String: Any] {
        var document = try documentRequired()
        let id = try layerIDArgument(arguments, in: document)
        guard let layer = document.layers.first(where: { $0.id == id }),
              layer.kind == .switchGroup else {
            throw invalid("layer must be a switch layer whose children are mouth shapes ordered closed, half, open, wide, round")
        }
        let children = document.switchChildren(of: id)
        guard !children.isEmpty else { throw invalid("the switch layer has no child drawings") }
        guard source.startFrame >= document.startFrame, source.endFrame >= source.startFrame else {
            throw invalid("the voice clip does not overlap the scene frame range")
        }
        let hold = Self.int(arguments, "hold") ?? 2
        let sensitivity = Self.float(arguments, "sensitivity") ?? 0.5
        guard hold >= 1, (0...1).contains(sensitivity) else {
            throw invalid("hold must be at least 1 and sensitivity 0...1")
        }
        let trim = min(Int(source.trimSeconds * sampleRate), samples.count)
        let preview = TwoDSwitchLipSync.preview(
            samples: Array(samples.dropFirst(trim)), sampleRate: sampleRate,
            fps: document.fps, startFrame: source.startFrame, endFrame: source.endFrame,
            childLayerIDs: children.map(\.id), holdFrames: hold, sensitivity: sensitivity)
        let previewOnly = Self.bool(arguments, "preview_only") ?? false
        if !previewOnly {
            let kept = layer.switchKeyframes.filter {
                $0.frame < source.startFrame || $0.frame > source.endFrame
            }
            guard document.replaceSwitchKeys(kept + preview.keys, forSwitch: id) else {
                throw invalid("the mouth keys could not be placed on that switch layer")
            }
            try commit(document)
        }
        return [
            "applied": !previewOnly, "layer_id": id.uuidString,
            "start_frame": source.startFrame, "end_frame": source.endFrame,
            "key_count": preview.keys.count, "summary": preview.summary,
            "mouth_children": children.map(\.name),
        ]
    }

    // MARK: Director check and Copilot requests

    private func directorCheck() throws -> [String: Any] {
        let document = try documentRequired()
        return [
            "suggestions": DirectorCheck.analyze(document).map {
                ["id": $0.id, "severity": $0.severity.rawValue,
                 "title": $0.title, "detail": $0.detail]
            },
            "shot_checklist": ShotChecklist.review(document).map {
                ["id": $0.id, "category": $0.category, "title": $0.title,
                 "detail": $0.detail, "status": $0.status.rawValue]
            },
            "note": "Rules only; studio_2d_continuity_check compares the rendered images.",
        ]
    }

    private func copilotPrepareRequest(_ arguments: [String: Any]) throws -> [String: Any] {
        let document = try documentRequired()
        let description = try Self.requiredString(arguments, "description")
        func choice<T: RawRepresentable & CaseIterable>(
            _ key: String, _ fallback: T
        ) throws -> T where T.RawValue == String {
            guard let raw = Self.string(arguments, key) else { return fallback }
            guard let value = T(rawValue: raw) else {
                throw invalid("\(key) must be \(T.allCases.map(\.rawValue).joined(separator: ", "))")
            }
            return value
        }
        let action = try choice("request_action", CopilotAction.keyCels)
        let character = try choice("character", CopilotCharacter.kai)
        let style = try choice("style", CopilotStyle.glassLung)
        let folder: URL
        if let path = Self.string(arguments, "project_directory") {
            folder = try Self.absoluteURL(path)
        } else if let documentURL {
            folder = documentURL.deletingLastPathComponent()
        } else {
            throw invalid("save the scene first or pass project_directory")
        }
        let frame = Self.int(arguments, "frame") ?? document.startFrame
        var layer: TwoDLayer?
        if Self.string(arguments, "layer") != nil || Self.string(arguments, "layer_id") != nil {
            let id = try layerIDArgument(arguments, in: document)
            layer = document.layers.first { $0.id == id }
        }

        func read(_ path: String) -> (URL, Data)? {
            let url = path.hasPrefix("/")
                ? URL(fileURLWithPath: path)
                : documentURL?.deletingLastPathComponent().appendingPathComponent(path)
            guard let url, let data = try? Data(contentsOf: url) else { return nil }
            return (url, data)
        }
        // Reference images: the key cels around the target frame, then
        // the production library entries whose tags match.
        var references: [(fileName: String, data: Data)] = []
        if let layer {
            let sorted = layer.cels.sorted { $0.frame < $1.frame }
            var chosen: [(String, TwoDCel)] = []
            if action == .inbetweens {
                if let before = sorted.last(where: { $0.frame <= frame }) {
                    chosen.append(("key_before_frame_\(before.frame)", before))
                }
                if let after = sorted.first(where: { $0.frame > frame }) {
                    chosen.append(("key_after_frame_\(after.frame)", after))
                }
            } else if let current = layer.exposedCel(atFrame: frame) {
                chosen.append(("reference_frame_\(current.frame)", current))
            }
            for (name, cel) in chosen {
                guard let path = cel.images.first?.filePath, let (url, data) = read(path) else { continue }
                references.append(("\(name).\(url.pathExtension.isEmpty ? "png" : url.pathExtension)", data))
            }
        }
        let terms = [character.rawValue, action.rawValue]
            + description.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
        let library = document.references.isEmpty
            ? ProductionReference.glassLungDefaults : document.references
        let matched = library.matching(terms: terms)
        for reference in matched {
            guard let path = reference.filePath, let (url, data) = read(path) else { continue }
            references.append((url.lastPathComponent, data))
        }
        let request = CopilotRequest(
            sceneName: document.name, documentPath: documentURL?.path,
            description: description, action: action, character: character,
            customLock: Self.string(arguments, "custom_lock"), style: style,
            celCount: Self.int(arguments, "cel_count") ?? 4,
            holdFrames: Self.int(arguments, "hold") ?? 2,
            targetLayerName: layer?.name ?? document.defaultImportLayer?.name ?? "Cels", targetFrame: frame,
            referenceFiles: references.map(\.fileName),
            productionReferences: matched, palette: document.palette)
        let package = try CopilotPackage.write(
            request, inProjectFolder: folder, references: references)
        return [
            "request_path": package.path,
            "results_folder": package
                .appendingPathComponent(CopilotPackage.resultsFolderName).path,
            "reference_count": references.count,
            "next": "studio_2d_copilot_generate, or write cel_001.png... into results_folder and call studio_2d_copilot_fulfill",
        ]
    }

    // MARK: Audio

    private func audioClip(
        _ arguments: [String: Any], in document: TwoDAnimationDocument
    ) throws -> (track: TwoDAudioTrack, clip: TwoDAudioClip) {
        let raw = try Self.requiredString(arguments, "clip_id")
        guard let id = UUID(uuidString: raw), let found = document.audioTimeline.clip(id: id) else {
            throw invalid("no audio clip with id \(raw); read ids from studio_2d_audio_list")
        }
        return found
    }

    private func audioTrack(
        _ reference: String, in document: TwoDAnimationDocument
    ) throws -> TwoDAudioTrack {
        let timeline = document.audioTimeline
        if let id = UUID(uuidString: reference), let track = timeline.track(id: id) { return track }
        if let track = timeline.tracks.first(where: {
            $0.name.caseInsensitiveCompare(reference) == .orderedSame
        }) ?? timeline.tracks.first(where: { $0.kind.rawValue == reference.lowercased() }) {
            return track
        }
        throw invalid("no audio track \"\(reference)\"; tracks: \(timeline.tracks.map(\.name).joined(separator: ", "))")
    }

    private mutating func audioEditClip(_ arguments: [String: Any]) throws -> [String: Any] {
        var document = try documentRequired()
        let action = try requireAction(arguments, ["update", "split", "delete"])
        let found = try audioClip(arguments, in: document)
        var clip = found.clip
        var result: [String: Any] = ["action": action, "clip_id": clip.id.uuidString]
        switch action {
        case "delete":
            document.audioTimeline.removeClip(id: clip.id)
        case "split":
            guard let frame = Self.int(arguments, "frame") else { throw invalid("split needs frame") }
            guard let tail = document.audioTimeline.splitClip(id: clip.id, atFrame: frame) else {
                throw invalid("frame \(frame) is not inside the clip (\(clip.startFrame)...\(clip.endFrame - 1))")
            }
            result["new_clip_id"] = tail.uuidString
        default:
            var changed = false
            func set<T>(_ value: T?, _ path: WritableKeyPath<TwoDAudioClip, T>) {
                guard let value else { return }
                clip[keyPath: path] = value
                changed = true
            }
            set(Self.string(arguments, "name"), \.name)
            set(Self.int(arguments, "start_frame"), \.startFrame)
            set(Self.int(arguments, "duration_frames"), \.durationFrames)
            set(Self.int(arguments, "trim_in_frames"), \.trimInFrames)
            set(Self.int(arguments, "trim_out_frames"), \.trimOutFrames)
            set(Self.float(arguments, "volume"), \.volume)
            set(Self.float(arguments, "pan"), \.pan)
            set(Self.int(arguments, "fade_in_frames"), \.fadeInFrames)
            set(Self.int(arguments, "fade_out_frames"), \.fadeOutFrames)
            set(Self.bool(arguments, "muted"), \.isMuted)
            set(Self.bool(arguments, "loop"), \.loop)
            if let take = Self.string(arguments, "active_take_id") {
                guard let id = UUID(uuidString: take), clip.takes.contains(where: { $0.id == id }) else {
                    throw invalid("no take with id \(take) on that clip")
                }
                clip.activeTakeID = id
                changed = true
            }
            let destination = try Self.string(arguments, "track")
                .map { try audioTrack($0, in: document) }
            try requireChange(changed || destination != nil, "track or clip settings")
            guard document.audioTimeline.updateClip(clip) else {
                throw invalid("invalid clip settings; check volume 0...2, pan -1...1, and that trims, fades and duration are not negative or longer than the clip")
            }
            if let destination, destination.id != found.track.id {
                guard document.audioTimeline.moveClip(
                    id: clip.id, toStartFrame: clip.startFrame, toTrack: destination.id) else {
                    throw invalid("the clip could not be moved to \(destination.name)")
                }
            }
        }
        try commit(document)
        result["audio"] = audioDictionary(document)
        return result
    }

    private mutating func audioEditTrack(_ arguments: [String: Any]) throws -> [String: Any] {
        var document = try documentRequired()
        let action = try requireAction(arguments, ["add", "update", "move", "delete"])
        if action == "add" {
            let name = try Self.requiredString(arguments, "name")
            guard document.audioTimeline.addTrack(name: name) != nil else {
                throw invalid("a track named \"\(name)\" already exists")
            }
        } else {
            let track = try audioTrack(try Self.requiredString(arguments, "track"), in: document)
            guard let index = document.audioTimeline.tracks.firstIndex(where: { $0.id == track.id }) else {
                throw invalid("track not found")
            }
            switch action {
            case "delete":
                guard track.clips.isEmpty || Self.bool(arguments, "confirm") == true else {
                    throw invalid("\(track.name) holds \(track.clips.count) clip(s); pass confirm=true to delete them with the track")
                }
                guard document.audioTimeline.removeTrack(id: track.id) else {
                    throw invalid("the last track cannot be deleted")
                }
            case "move":
                guard let direction = Self.int(arguments, "direction"), direction != 0,
                      document.audioTimeline.moveTrack(id: track.id, by: direction) else {
                    throw invalid("move needs direction -1 (up) or 1 (down) and room to move")
                }
            default:
                var changed = false
                if let name = Self.string(arguments, "name") {
                    guard document.audioTimeline.renameTrack(id: track.id, to: name) else {
                        throw invalid("a track named \"\(name)\" already exists")
                    }
                    changed = true
                }
                if let volume = Self.float(arguments, "volume") {
                    document.audioTimeline.tracks[index].volume = volume; changed = true
                }
                if let pan = Self.float(arguments, "pan") {
                    document.audioTimeline.tracks[index].pan = pan; changed = true
                }
                if let muted = Self.bool(arguments, "muted") {
                    document.audioTimeline.tracks[index].isMuted = muted; changed = true
                }
                if let solo = Self.bool(arguments, "solo") {
                    document.audioTimeline.tracks[index].isSolo = solo; changed = true
                }
                try requireChange(changed, "name, volume, pan, muted or solo")
            }
        }
        try commit(document)
        return ["action": action, "audio": audioDictionary(document)]
    }

    private mutating func audioEditMarker(_ arguments: [String: Any]) throws -> [String: Any] {
        var document = try documentRequired()
        let action = try requireAction(arguments, ["update", "delete"])
        let reference = try Self.requiredString(arguments, "marker")
        let matches = document.audioTimeline.markers.filter {
            $0.id.uuidString == reference.uppercased() || $0.name == reference
        }
        guard matches.count == 1, let marker = matches.first,
              let index = document.audioTimeline.markers.firstIndex(where: { $0.id == marker.id }) else {
            throw invalid(matches.isEmpty
                ? "no marker \"\(reference)\"" : "marker name \"\(reference)\" is used more than once; pass its id")
        }
        if action == "delete" {
            document.audioTimeline.removeMarker(id: marker.id)
        } else {
            var edited = marker
            if let name = Self.string(arguments, "name") { edited.name = name }
            if let frame = Self.int(arguments, "frame") { edited.frame = frame }
            if let note = arguments["note"] as? String { edited.note = note }
            try requireChange(edited != marker, "a different name, frame or note")
            document.audioTimeline.markers[index] = edited
            document.audioTimeline.markers.sort { $0.frame < $1.frame }
        }
        try commit(document)
        return [
            "action": action,
            "markers": document.audioTimeline.sortedMarkers.map {
                ["id": $0.id.uuidString, "name": $0.name, "frame": $0.frame, "note": $0.note]
                    as [String: Any]
            },
        ]
    }

    private mutating func audioSetMaster(_ arguments: [String: Any]) throws -> [String: Any] {
        var document = try documentRequired()
        var changed = false
        if let volume = Self.float(arguments, "master_volume") {
            document.audioTimeline.masterVolume = volume; changed = true
        }
        if let normalize = Self.bool(arguments, "normalize") {
            document.audioTimeline.normalizeOnExport = normalize; changed = true
        }
        if let crossfade = Self.int(arguments, "assemble_crossfade_frames") {
            document.audioTimeline.assembleCrossfadeFrames = crossfade; changed = true
        }
        try requireChange(changed, "master_volume, normalize or assemble_crossfade_frames")
        try commit(document)
        return ["audio": audioDictionary(document)]
    }

    // MARK: References

    private mutating func referencesRemove(_ arguments: [String: Any]) throws -> [String: Any] {
        var document = try documentRequired()
        let reference = try Self.requiredString(arguments, "reference")
        let before = document.references.count
        document.references.removeAll {
            $0.id.uuidString == reference.uppercased() || $0.name == reference
        }
        guard document.references.count < before else {
            throw invalid("no reference \"\(reference)\" in the library")
        }
        try commit(document)
        return ["removed": before - document.references.count,
                "references": document.references.map { Self.referenceDictionary($0) }]
    }

    // MARK: Puppets

    private mutating func puppetEdit(_ arguments: [String: Any]) throws -> [String: Any] {
        var document = try documentRequired()
        let action = try requireAction(arguments, [
            "update", "update_bone", "flip_ik", "set_face", "blend_poses",
            "delete_pose", "delete_key", "delete",
        ])
        let index = try puppetIndex(arguments, in: document)
        var puppet = document.puppets[index]
        func pose(_ key: String) throws -> TwoDPuppetPose {
            let name = try Self.requiredString(arguments, key)
            guard let pose = puppet.poses.first(where: { $0.name.lowercased() == name.lowercased() }) else {
                throw invalid("no saved pose \"\(name)\"; poses: \(puppet.poses.map(\.name).joined(separator: ", "))")
            }
            return pose
        }
        switch action {
        case "delete":
            guard Self.bool(arguments, "confirm") == true else {
                throw invalid("deleting a puppet requires confirm=true (its layers stay)")
            }
            document.puppets.remove(at: index)
            try commit(document)
            return ["deleted": puppet.name, "puppets": document.puppets.map(\.name)]
        case "update":
            var changed = false
            if let name = Self.string(arguments, "name") {
                guard !document.puppets.contains(where: { $0.name == name && $0.id != puppet.id }) else {
                    throw invalid("a puppet named \"\(name)\" already exists")
                }
                puppet.name = name; changed = true
            }
            if let on = Self.bool(arguments, "secondary_enabled") { puppet.secondaryEnabled = on; changed = true }
            if let on = Self.bool(arguments, "idle_enabled") { puppet.idleEnabled = on; changed = true }
            try requireChange(changed, "name, secondary_enabled or idle_enabled")
        case "update_bone":
            let id = try puppetBone(try Self.requiredString(arguments, "bone"), in: puppet).id
            guard let boneIndex = puppet.bones.firstIndex(where: { $0.id == id }) else {
                throw invalid("bone not found")
            }
            var bone = puppet.bones[boneIndex]
            if let name = Self.string(arguments, "name") { bone.name = name }
            if let raw = Self.string(arguments, "role") {
                guard let role = TwoDPuppetPartRole(rawValue: raw) else {
                    throw invalid("role must be \(TwoDPuppetPartRole.allCases.map(\.rawValue).joined(separator: ", "))")
                }
                bone.role = role
            }
            if let pivot = Self.puppetPoint(arguments["rest_pivot"]) { bone.restPivot = pivot }
            if let end = Self.puppetPoint(arguments["rest_end"]) { bone.restEnd = end }
            if let value = Self.float(arguments, "bend_amount") { bone.bendAmount = value }
            if let value = Self.float(arguments, "spring_stiffness") { bone.springStiffness = value }
            if let value = Self.float(arguments, "spring_damping") { bone.springDamping = value }
            if let value = Self.bool(arguments, "is_secondary") { bone.isSecondary = value }
            if let layer = Self.clearable(arguments, "layer") {
                bone.layerID = try layer.map { try document.layerID(namedOrID: $0) }
            }
            if let parent = Self.clearable(arguments, "parent") {
                bone.parentID = try parent.map { try puppetBone($0, in: puppet).id }
                var ancestor = bone.parentID
                var steps = 0
                while let current = ancestor {
                    steps += 1
                    guard current != bone.id, steps <= puppet.bones.count else {
                        throw invalid("that parent would make a loop in the bone tree")
                    }
                    ancestor = puppet.bone(id: current)?.parentID
                }
            }
            try requireChange(
                bone != puppet.bones[boneIndex],
                "a different name, role, rest_pivot, rest_end, bend_amount, spring_stiffness, spring_damping, is_secondary, layer or parent")
            puppet.bones[boneIndex] = bone
        case "flip_ik":
            let chain = try puppetChain(arguments, in: puppet)
            guard let chainIndex = puppet.ikChains.firstIndex(where: { $0.id == chain.id }) else {
                throw invalid("IK chain not found")
            }
            puppet.ikChains[chainIndex].poleDirection *= -1
        case "set_face":
            let before = puppet.faceRig
            func switchLayer(_ key: String) throws -> UUID?? {
                guard let value = Self.clearable(arguments, key) else { return nil }
                guard let name = value else { return .some(nil) }
                let id = try document.layerID(namedOrID: name)
                guard document.layers.first(where: { $0.id == id })?.kind == .switchGroup else {
                    throw invalid("\(key) must be a switch layer")
                }
                return .some(id)
            }
            func children(_ key: String, allowed: [String], of parent: UUID?) throws -> [String: UUID]? {
                guard let map = arguments[key] as? [String: Any] else { return nil }
                var result: [String: UUID] = [:]
                for (state, value) in map {
                    guard allowed.contains(state), let name = value as? String else {
                        throw invalid("\(key) maps \(allowed.joined(separator: ", ")) to child layer names")
                    }
                    let id = try document.layerID(namedOrID: name)
                    guard document.layers.first(where: { $0.id == id })?.parentID == parent, parent != nil else {
                        throw invalid("\"\(name)\" is not a child of that switch layer")
                    }
                    result[state] = id
                }
                return result
            }
            if let id = try switchLayer("mouth_layer") { puppet.faceRig.mouthSwitchLayerID = id }
            if let id = try switchLayer("blink_layer") { puppet.faceRig.blinkSwitchLayerID = id }
            if let map = try children("visemes", allowed: TwoDPuppetFaceRig.visemes,
                                      of: puppet.faceRig.mouthSwitchLayerID) {
                puppet.faceRig.mouthChildByViseme = map
            }
            if let map = try children("blink_states", allowed: ["open", "closed"],
                                      of: puppet.faceRig.blinkSwitchLayerID) {
                puppet.faceRig.blinkChildByState = map
            }
            if let bone = Self.string(arguments, "head_bone") {
                puppet.faceRig.headBoneID = try puppetBone(bone, in: puppet).id
            }
            if let bone = Self.string(arguments, "brow_bone") {
                puppet.faceRig.browBoneID = try puppetBone(bone, in: puppet).id
            }
            try requireChange(
                puppet.faceRig != before,
                "a different mouth_layer, blink_layer, visemes, blink_states, head_bone or brow_bone")
        case "blend_poses":
            let amount = Self.float(arguments, "amount") ?? 0.5
            guard (0...1).contains(amount) else { throw invalid("amount must be 0...1") }
            let blended = puppet.blendedPose(try pose("pose"), try pose("other_pose"), amount: amount)
            let frame = Self.int(arguments, "frame")
            let name = Self.string(arguments, "save_as")
            guard frame != nil || name != nil else { throw invalid("blend_poses needs frame and/or save_as") }
            if let name { puppet.savePose(blended, named: name) }
            if let frame {
                try requirePuppetFrame(frame, in: document)
                puppet.keyPose(blended, atFrame: frame, interpolation: try Self.interpolation(arguments))
            }
        case "delete_pose":
            let doomed = try pose("pose")
            puppet.poses.removeAll { $0.id == doomed.id }
        default: // delete_key
            guard let frame = Self.int(arguments, "frame"),
                  puppet.poseKeyframes.contains(where: { $0.frame == frame }) else {
                throw invalid("no pose key on that frame; pose keys: \(puppet.poseKeyframes.map(\.frame))")
            }
            puppet.poseKeyframes.removeAll { $0.frame == frame }
        }
        guard puppet.isValid else {
            throw invalid("that would make the puppet invalid; bones need a name, a length above 0 and bend_amount 0...1")
        }
        document.puppets[index] = puppet
        try commit(document)
        return ["action": action, "puppet": Self.puppetDictionary(puppet, document: document)]
    }

    private mutating func puppetLibrary(_ arguments: [String: Any]) throws -> [String: Any] {
        var document = try documentRequired()
        let action = try requireAction(arguments, ["export", "import", "add_sample"])
        if action == "export" {
            let puppet = document.puppets[try puppetIndex(arguments, in: document)]
            let url = try Self.absoluteURL(try Self.requiredString(arguments, "path"))
            guard Self.bool(arguments, "overwrite") == true
                    || !FileManager.default.fileExists(atPath: url.path) else {
                throw invalid("\(url.path) already exists; pass overwrite=true to replace it")
            }
            guard let data = document.puppetLibraryData(id: puppet.id) else {
                throw invalid("the puppet could not be exported")
            }
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            return ["action": action, "path": url.path, "puppet": puppet.name]
        }
        let data: Data
        if action == "import" {
            data = try Data(contentsOf: try Self.absoluteURL(try Self.requiredString(arguments, "path")))
        } else {
            let sample: TwoDAnimationDocument
            switch Self.string(arguments, "sample")?.lowercased() {
            case "kai": sample = TwoDPuppetSample.kaiDocument()
            case "mara": sample = TwoDPuppetSample.maraDocument()
            default: throw invalid("sample must be kai or mara")
            }
            guard let id = sample.puppets.first?.id, let encoded = sample.puppetLibraryData(id: id) else {
                throw invalid("the sample puppet is unavailable")
            }
            data = encoded
        }
        let layerCount = document.layers.count
        guard document.importPuppetLibrary(data: data), var puppet = document.puppets.last else {
            throw invalid("that file is not a valid .toonpuppet")
        }
        // Layers and puppets are addressed by name, so keep names unique.
        func unique(_ name: String, _ taken: (String) -> Bool) -> String {
            guard taken(name) else { return name }
            var suffix = 2
            while taken("\(name) \(suffix)") { suffix += 1 }
            return "\(name) \(suffix)"
        }
        for index in layerCount..<document.layers.count {
            let name = document.layers[index].name
            document.layers[index].name = unique(name) { candidate in
                document.layers[..<index].contains { $0.name == candidate }
            }
        }
        puppet.name = unique(puppet.name) { candidate in
            document.puppets.dropLast().contains { $0.name == candidate }
        }
        document.puppets[document.puppets.count - 1] = puppet
        try commit(document)
        return [
            "action": action, "puppet_id": puppet.id.uuidString, "name": puppet.name,
            "added_layers": document.layers[layerCount...].map(\.name),
        ]
    }
}
