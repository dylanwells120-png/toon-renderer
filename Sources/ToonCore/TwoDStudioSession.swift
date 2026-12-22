import Foundation

// MARK: - 2D studio session (shared by headless + live MCP)
//
// All `studio_2d_*` tool logic lives here in ToonCore, operating on plain
// JSON-ready argument dictionaries, so the headless MCP executor and the
// live app bridge run identical code and the behavior is unit-tested on
// Linux. Coordinates are stage pixels, origin top-left, y down. Layers are
// addressed by exact name or UUID string. Frames are timeline frames;
// drawings on twos hold 2 frames at 24 fps.

public struct TwoDStudioSession: Sendable {
    public internal(set) var document: TwoDAnimationDocument?
    public internal(set) var documentURL: URL?
    public internal(set) var isDirty: Bool
    /// Decoded raster-cel images injected by the platform runner
    /// (ImageIO on macOS) so headless flood fill sees imported cels.
    /// Keyed by `TwoDRasterImage.id`.
    public var rasterImageBuffers: [UUID: TwoDRGBABuffer] = [:]
    /// Performance settings for pixel work in this session.
    public var performance: TwoDPerformanceSettings = .standard

    public init(
        document: TwoDAnimationDocument? = nil,
        documentURL: URL? = nil,
        isDirty: Bool = false
    ) {
        self.document = document
        self.documentURL = documentURL
        self.isDirty = isDirty
    }

    public static let toolNames: Set<String> = Set([
        "studio_2d_create", "studio_2d_get_state", "studio_2d_get_document",
        "studio_2d_get_palette", "studio_2d_set_palette", "studio_2d_audit_palette",
        "studio_2d_open", "studio_2d_save", "studio_2d_add_layer",
        "studio_2d_draw", "studio_2d_import_raster", "studio_2d_add_mirror_lag",
        "studio_2d_set_switch", "studio_2d_set_timing", "studio_2d_export_celpack", "studio_2d_build_scene",
        "studio_2d_import_video", "studio_2d_import_sheet",
        "studio_2d_set_camera", "studio_2d_set_look", "studio_2d_export_movie",
        "studio_2d_copilot_list_requests", "studio_2d_copilot_get_request",
        "studio_2d_copilot_fulfill",
        "studio_2d_sculpt", "studio_2d_flood_fill",
        "studio_2d_add_fx", "studio_2d_set_transform_key",
        "studio_2d_audio_list", "studio_2d_audio_add_clip",
        "studio_2d_audio_add_marker",
        "studio_2d_audio_fx", "studio_2d_audio_automation",
        "studio_2d_render_preview", "studio_2d_continuity_check",
        "studio_2d_references_list", "studio_2d_references_add",
        "studio_2d_render_passes", "studio_2d_set_layer_mask",
        "studio_2d_shaders_get", "studio_2d_shader_add",
        "studio_2d_shader_update", "studio_2d_shader_remove",
        "studio_2d_shaders_clear",
        "studio_2d_add_text", "studio_2d_define_symbol",
        "studio_2d_puppet_list", "studio_2d_puppet_create",
        "studio_2d_puppet_pose", "studio_2d_puppet_ik",
        "studio_2d_puppet_walk", "studio_2d_puppet_bake",
    ] as [String]).union(editingToolNames)

    /// Adopts a document produced by a platform media step (video/sheet
    /// extraction in the macOS executors) as the session document.
    public mutating func adopt(
        document: TwoDAnimationDocument, url: URL?, isDirty: Bool
    ) {
        self.document = document
        documentURL = url
        self.isDirty = isDirty
    }

    /// Executes one 2D tool. Returns a JSON-ready value (dictionary, array
    /// or string) and throws with a caller-actionable message on failure.
    public mutating func execute(tool: String, arguments: [String: Any]) throws -> Any {
        switch tool {
        case "studio_2d_get_state":
            return state()
        case "studio_2d_get_document":
            let document = try documentRequired()
            return try Self.jsonObject(document)
        case "studio_2d_get_palette":
            return Self.paletteDictionary(try documentRequired().palette)
        case "studio_2d_set_palette":
            return try setPalette(arguments)
        case "studio_2d_audit_palette":
            return try auditPalette(documentRequired())
        case "studio_2d_create":
            try create(arguments)
            return compactState()
        case "studio_2d_open":
            try open(arguments)
            return compactState()
        case "studio_2d_save":
            return try save(arguments)
        case "studio_2d_add_layer":
            return try addLayer(arguments)
        case "studio_2d_draw":
            return try draw(arguments)
        case "studio_2d_define_symbol":
            return try defineSymbol(arguments)
        case "studio_2d_import_raster":
            return try importRaster(arguments)
        case "studio_2d_add_mirror_lag":
            return try addMirrorLag(arguments)
        case "studio_2d_set_switch":
            return try setSwitch(arguments)
        case "studio_2d_set_timing":
            try setTiming(arguments)
            return compactState()
        case "studio_2d_export_celpack":
            return try exportCelpack(arguments)
        case "studio_2d_build_scene":
            try buildScene(arguments)
            return compactState()
        case "studio_2d_set_camera":
            return try setCamera(arguments)
        case "studio_2d_set_look":
            return try setLook(arguments)
        case "studio_2d_import_video":
            return try importVideo(arguments)
        case "studio_2d_import_sheet":
            return try importSheet(arguments)
        case "studio_2d_export_movie":
            return try exportMoviePlan(arguments)
        case "studio_2d_copilot_list_requests":
            return try copilotListRequests(arguments)
        case "studio_2d_copilot_get_request":
            return try copilotGetRequest(arguments)
        case "studio_2d_copilot_fulfill":
            return try copilotFulfill(arguments)
        case "studio_2d_sculpt":
            return try sculpt(arguments)
        case "studio_2d_flood_fill":
            return try floodFill(arguments)
        case "studio_2d_add_fx":
            return try addFX(arguments)
        case "studio_2d_set_transform_key":
            return try setTransformKey(arguments)
        case "studio_2d_audio_list":
            return try audioList()
        case "studio_2d_audio_add_clip":
            return try audioAddClip(arguments)
        case "studio_2d_audio_add_marker":
            return try audioAddMarker(arguments)
        case "studio_2d_audio_fx":
            return try audioFX(arguments)
        case "studio_2d_audio_automation":
            return try audioAutomation(arguments)
        case "studio_2d_render_preview":
            return try renderPreviewPlan(arguments)
        case "studio_2d_continuity_check":
            return try continuityPlan(arguments)
        case "studio_2d_references_list":
            return try referencesList(arguments)
        case "studio_2d_references_add":
            return try referencesAdd(arguments)
        case "studio_2d_render_passes":
            return try renderPassesPlan(arguments)
        case "studio_2d_set_layer_mask":
            return try setLayerMask(arguments)
        case "studio_2d_shaders_get":
            return try shadersGet(arguments)
        case "studio_2d_shader_add":
            return try shaderAdd(arguments)
        case "studio_2d_shader_update":
            return try shaderUpdate(arguments)
        case "studio_2d_shader_remove":
            return try shaderRemove(arguments)
        case "studio_2d_shaders_clear":
            return try shadersClear(arguments)
        case "studio_2d_puppet_list":
            return try puppetList()
        case "studio_2d_puppet_create":
            return try puppetCreate(arguments)
        case "studio_2d_puppet_pose":
            return try puppetPose(arguments)
        case "studio_2d_puppet_ik":
            return try puppetIK(arguments)
        case "studio_2d_puppet_walk":
            return try puppetWalk(arguments)
        case "studio_2d_puppet_bake":
            return try puppetBake(arguments)
        default:
            return try executeEditing(tool: tool, arguments: arguments)
        }
    }

    // MARK: State

    /// Short reply for tools that change the whole document (create, open,
    /// build_scene, set_timing): enough to keep drawing without the full
    /// audio/palette/shader/reference dump. studio_2d_get_state has it all.
    public func compactState() -> [String: Any] {
        guard let document else { return ["mode_2d": true, "open": false] }
        return [
            "open": true,
            "name": document.name,
            "path": documentURL?.path as Any? ?? NSNull(),
            "width": document.width,
            "height": document.height,
            "fps": document.fps,
            "start_frame": document.startFrame,
            "end_frame": document.endFrame,
            "layers": document.layers.map {
                ["name": $0.name, "kind": $0.kind.rawValue, "cels": $0.cels.count] as [String: Any]
            },
            "symbols": document.symbols.map(\.name),
            "note": "Full details: studio_2d_get_state.",
        ]
    }

    public func state() -> [String: Any] {
        guard let document else {
            return ["mode_2d": true, "open": false]
        }
        let layers: [[String: Any]] = document.flattenedLayers.map { entry in
            let layer = entry.layer
            var summary: [String: Any] = [
                "id": layer.id.uuidString,
                "name": layer.name,
                "kind": layer.kind.rawValue,
                "depth": entry.depth,
                "parent_id": layer.parentID?.uuidString as Any? ?? NSNull(),
                "visible": layer.isVisible,
                "opacity": Double(layer.opacity),
                "parallax": Double(layer.parallaxFactor),
                "shaders": Self.shaderStackDictionary(layer.shaders),
                "cels": layer.cels.sorted { $0.frame < $1.frame }.map { cel in
                    [
                        "frame": cel.frame,
                        "hold_frames": document.exposureLength(
                            forLayer: layer.id, atFrame: cel.frame
                        ) ?? 1,
                        "stroke_count": cel.strokes.count,
                        "fill_count": cel.fills.count,
                        "image_files": cel.images.map(\.filePath),
                    ] as [String: Any]
                },
            ]
            if let follow = layer.follow {
                summary["follow"] = [
                    "source_layer_id": follow.sourceLayerID.uuidString,
                    "source_layer_name": document.layers
                        .first { $0.id == follow.sourceLayerID }?.name as Any? ?? NSNull(),
                    "delay_frames": follow.delayFrames,
                ]
            }
            if let maskID = layer.maskSourceLayerID {
                summary["mask"] = [
                    "source_layer_id": maskID.uuidString,
                    "source_layer_name": document.layers.first { $0.id == maskID }?.name as Any? ?? NSNull(),
                    "invert": layer.maskInvert,
                ] as [String: Any]
            }
            if layer.kind == .fx, let fx = layer.fx {
                summary["fx"] = [
                    "kind": fx.kind.rawValue,
                    "amount": Double(fx.amount),
                    "speed": Double(fx.speed),
                    "amount_keys": fx.amountKeyframes.map {
                        ["frame": $0.frame, "amount": Double($0.amount),
                         "interpolation": $0.interpolation.rawValue]
                    },
                ] as [String: Any]
            }
            if !layer.transformKeyframes.isEmpty {
                summary["transform_keys"] = layer.transformKeyframes
                    .sorted { $0.frame < $1.frame }
                    .map { key in
                        ["frame": key.frame,
                         "position": [Double(key.transform.position.x),
                                      Double(key.transform.position.y)],
                         "rotation": Double(key.transform.rotationDegrees),
                         "interpolation": key.interpolation.rawValue] as [String: Any]
                    }
            }
            if layer.kind == .switchGroup {
                let children = document.switchChildren(of: layer.id)
                summary["switch_children"] = children.map {
                    ["id": $0.id.uuidString, "name": $0.name]
                }
                summary["switch_keys"] = layer.switchKeyframes
                    .sorted { $0.frame < $1.frame }
                    .map { key in
                        [
                            "frame": key.frame,
                            "child_layer_id": key.childLayerID.uuidString,
                            "child_layer_name": document.layers
                                .first { $0.id == key.childLayerID }?.name as Any? ?? NSNull(),
                        ] as [String: Any]
                    }
                summary["switch_child_at_start"] = document
                    .switchChildID(forSwitch: layer.id, atFrame: document.startFrame)
                    .flatMap { id in document.layers.first { $0.id == id }?.name }
                    as Any? ?? NSNull()
            }
            return summary
        }
        return [
            "mode_2d": true,
            "open": true,
            "name": document.name,
            "path": documentURL?.path as Any? ?? NSNull(),
            "dirty": isDirty,
            "width": document.width,
            "height": document.height,
            "fps": document.fps,
            "start_frame": document.startFrame,
            "end_frame": document.endFrame,
            "coordinate_space": "stage pixels, origin top-left, x right, y down",
            "camera_keyframes": document.cameraKeyframes.map { key in
                [
                    "frame": key.frame,
                    "center": [Double(key.center.x), Double(key.center.y)],
                    "zoom": Double(key.zoom),
                    "rotation": Double(key.rotationDegrees),
                    "interpolation": key.interpolation.rawValue,
                ] as [String: Any]
            },
            "look": Self.lookDictionary(document.look),
            "shaders": Self.shaderStacksDictionary(document),
            "palette": Self.paletteDictionary(document.palette),
            "audio": audioDictionary(document),
            "references": document.references.map { Self.referenceDictionary($0) },
            "symbols": document.symbols.map(\.name),
            "layers": layers,
        ]
    }

    // MARK: Document lifecycle

    private mutating func create(_ arguments: [String: Any]) throws {
        try requireReplaceConfirmation(arguments, action: "Creating a 2D document")
        let name = Self.string(arguments, "name") ?? "Untitled 2D Animation"
        var document: TwoDAnimationDocument
        if Self.bool(arguments, "template") ?? true {
            document = .celAnimationTemplate(name: name)
        } else {
            document = TwoDAnimationDocument(name: name)
        }
        if let paletteValue = arguments["palette"] {
            if let templateName = paletteValue as? String {
                guard let palette = TwoDPalette.template(named: templateName) else {
                    throw TwoDSceneBuilderError.invalid(
                        "unknown palette template \"\(templateName)\"; use Glass Lung, Classic Anime or Monochrome")
                }
                document.palette = palette
            } else {
                document.palette = try Self.decode(
                    TwoDPalette.self, fromJSONObject: paletteValue, field: "palette")
            }
        }
        if let width = Self.int(arguments, "width") { document.width = width }
        if let height = Self.int(arguments, "height") { document.height = height }
        if let background = arguments["background_color"] {
            document.backgroundColor = try Self.decodeColor(background, palette: document.palette)
        }
        let fps = Self.double(arguments, "fps") ?? document.fps
        let start = Self.int(arguments, "start_frame") ?? document.startFrame
        let end = Self.int(arguments, "end_frame") ?? document.endFrame
        guard document.setTiming(fps: fps, startFrame: start, endFrame: end) else {
            throw TwoDSceneBuilderError.invalid(
                "fps/start_frame/end_frame are invalid for a new document"
            )
        }
        try document.validate()
        self.document = document
        documentURL = nil
        isDirty = true
        if let path = Self.string(arguments, "path") {
            _ = try saveTo(path: path, overwrite: Self.bool(arguments, "overwrite") ?? false)
        }
    }

    private mutating func open(_ arguments: [String: Any]) throws {
        try requireReplaceConfirmation(arguments, action: "Opening a 2D document")
        let url = try Self.absoluteURL(Self.requiredString(arguments, "path"))
        document = try TwoDAnimationDocument.load(from: url)
        documentURL = url
        isDirty = false
    }

    private mutating func save(_ arguments: [String: Any]) throws -> [String: Any] {
        _ = try documentRequired()
        if let path = Self.string(arguments, "path") {
            return try saveTo(
                path: path, overwrite: Self.bool(arguments, "overwrite") ?? false
            )
        }
        guard let documentURL else {
            throw TwoDSceneBuilderError.invalid(
                "no current .toon2d path; pass path to save"
            )
        }
        var document = try documentRequired()
        let report = try document.saveRebasingAssets(
            to: documentURL, previousDocumentURL: documentURL)
        self.document = document
        isDirty = false
        return ["saved": documentURL.path,
                "assets_copied": report.copiedFiles.count,
                "paths_rebased": report.rewrittenPaths]
    }

    private mutating func saveTo(path: String, overwrite: Bool) throws -> [String: Any] {
        let url = try Self.absoluteURL(path)
        guard url.pathExtension.lowercased() == "toon2d" else {
            throw TwoDSceneBuilderError.invalid("2D document path must end in .toon2d")
        }
        if FileManager.default.fileExists(atPath: url.path),
           url != documentURL, !overwrite {
            throw TwoDSceneBuilderError.invalid(
                "destination already exists; pass overwrite=true to replace it"
            )
        }
        var document = try documentRequired()
        // Rebase imported assets (absolute paths from a pre-save
        // import, relative paths from the old folder) so the saved
        // document stays portable wherever it now lives.
        let report = try document.saveRebasingAssets(
            to: url, previousDocumentURL: documentURL)
        self.document = document
        documentURL = url
        isDirty = false
        return ["saved": url.path,
                "assets_copied": report.copiedFiles.count,
                "paths_rebased": report.rewrittenPaths]
    }

    private mutating func buildScene(_ arguments: [String: Any]) throws {
        try requireReplaceConfirmation(arguments, action: "Building a 2D scene")
        let spec: TwoDSceneSpec
        if let scene = arguments["scene"] {
            spec = try Self.decode(TwoDSceneSpec.self, fromJSONObject: scene, field: "scene")
        } else if let json = Self.string(arguments, "scene_json") {
            do {
                spec = try JSONDecoder().decode(TwoDSceneSpec.self, from: Data(json.utf8))
            } catch {
                throw TwoDSceneBuilderError.invalid(
                    "scene_json could not be decoded: \(error.localizedDescription)"
                )
            }
        } else {
            throw TwoDSceneBuilderError.invalid(
                "pass scene (object) or scene_json (string) describing the scene"
            )
        }
        document = try TwoDSceneBuilder.build(spec)
        documentURL = nil
        isDirty = true
        if let path = Self.string(arguments, "path") {
            _ = try saveTo(path: path, overwrite: Self.bool(arguments, "overwrite") ?? false)
        }
    }

    // MARK: Editing

    private mutating func addLayer(_ arguments: [String: Any]) throws -> [String: Any] {
        var document = try documentRequired()
        let name = try Self.requiredString(arguments, "name")
        guard !document.layers.contains(where: { $0.name == name }) else {
            throw TwoDSceneBuilderError.invalid(
                "a layer named \"\(name)\" already exists; layer names must be unique for MCP addressing"
            )
        }
        let kindName = Self.string(arguments, "kind") ?? "drawing"
        guard let kind = TwoDLayerKind(rawValue: kindName) else {
            throw TwoDSceneBuilderError.invalid("kind must be \"drawing\", \"cutout\", \"switch\" or \"fx\" (use studio_2d_add_fx for effect settings)")
        }
        var parentID: UUID?
        if let parent = Self.string(arguments, "parent") {
            parentID = try document.layerID(namedOrID: parent)
        }
        let opacity = Self.double(arguments, "opacity").map(Float.init) ?? 1
        guard (0...1).contains(opacity) else {
            throw TwoDSceneBuilderError.invalid("opacity must be 0...1")
        }
        guard let id = document.addLayer(name: name, kind: kind, parentID: parentID) else {
            throw TwoDSceneBuilderError.invalid("could not add layer; check the parent layer")
        }
        if let index = document.layers.firstIndex(where: { $0.id == id }) {
            document.layers[index].opacity = opacity
            document.layers[index].isVisible = Self.bool(arguments, "visible") ?? true
            if let parallax = Self.double(arguments, "parallax") {
                guard (0...2).contains(parallax) else {
                    throw TwoDSceneBuilderError.invalid("parallax must be 0...2")
                }
                document.layers[index].parallaxFactor = Float(parallax)
            }
            if kind == .switchGroup {
                document.layers[index].cels = []
            } else if kind == .fx {
                document.layers[index].cels = []
                let fxKind = Self.string(arguments, "fx_kind")
                    .flatMap(TwoDFXKind.named) ?? .rain
                document.layers[index].fx = TwoDFXSettings(kind: fxKind)
            } else if Self.bool(arguments, "with_cel") ?? true {
                document.layers[index].cels = [TwoDCel(frame: document.startFrame)]
            }
        }
        try document.validate()
        self.document = document
        isDirty = true
        return ["layer_id": id.uuidString, "name": name, "kind": kind.rawValue]
    }

    /// Keys a switch layer (Moho-style alternatives): pass one `child` at
    /// `frame` (default start_frame), or `keys: [{frame, child}]` to replace
    /// the whole track, or `clear: true` to fall back to the first child.
    private mutating func setSwitch(_ arguments: [String: Any]) throws -> [String: Any] {
        var document = try documentRequired()
        let reference = Self.string(arguments, "layer")
            ?? Self.string(arguments, "layer_id")
        guard let reference else {
            throw TwoDSceneBuilderError.invalid(
                "pass layer (exact switch layer name) or layer_id"
            )
        }
        let switchID = try document.layerID(namedOrID: reference)
        guard let switchLayer = document.layers.first(where: { $0.id == switchID }),
              switchLayer.kind == .switchGroup else {
            throw TwoDSceneBuilderError.invalid(
                "layer \"\(reference)\" is not a switch layer; add one with kind \"switch\""
            )
        }
        let children = document.switchChildren(of: switchID)
        guard !children.isEmpty else {
            throw TwoDSceneBuilderError.invalid(
                "switch layer \"\(switchLayer.name)\" has no child layers; add child layers with parent \"\(switchLayer.name)\""
            )
        }
        if Self.bool(arguments, "clear") == true {
            _ = document.clearSwitchKeys(forSwitch: switchID)
        } else if let keysValue = arguments["keys"] {
            let specs = try Self.decode(
                [TwoDSwitchKeySpec].self, fromJSONObject: keysValue, field: "keys"
            )
            var keys: [TwoDSwitchKeyframe] = []
            for spec in specs {
                let childID = try document.layerID(namedOrID: spec.child)
                guard children.contains(where: { $0.id == childID }) else {
                    throw TwoDSceneBuilderError.invalid(
                        "\"\(spec.child)\" is not a child of switch layer \"\(switchLayer.name)\""
                    )
                }
                keys.append(TwoDSwitchKeyframe(frame: spec.frame, childLayerID: childID))
            }
            guard document.replaceSwitchKeys(keys, forSwitch: switchID) else {
                throw TwoDSceneBuilderError.invalid(
                    "switch keys need unique frames inside the document range and child layers of \"\(switchLayer.name)\""
                )
            }
        } else if let childReference = Self.string(arguments, "child") {
            let childID = try document.layerID(namedOrID: childReference)
            guard children.contains(where: { $0.id == childID }) else {
                throw TwoDSceneBuilderError.invalid(
                    "\"\(childReference)\" is not a child of switch layer \"\(switchLayer.name)\""
                )
            }
            let frame = Self.int(arguments, "frame") ?? document.startFrame
            guard document.setSwitchKey(frame: frame, childLayerID: childID, forSwitch: switchID) else {
                throw TwoDSceneBuilderError.invalid(
                    "could not key switch layer \"\(switchLayer.name)\" at frame \(frame); check the frame range"
                )
            }
        } else {
            throw TwoDSceneBuilderError.invalid("pass child (+ optional frame), keys, or clear=true")
        }
        try document.validate()
        self.document = document
        isDirty = true
        let updated = try documentRequired()
        return [
            "layer_id": switchID.uuidString,
            "layer": switchLayer.name,
            "switch_keys": updated.layers.first { $0.id == switchID }?
                .switchKeyframes.sorted { $0.frame < $1.frame }
                .map { key in
                    [
                        "frame": key.frame,
                        "child_layer_id": key.childLayerID.uuidString,
                        "child_layer_name": updated.layers
                            .first { $0.id == key.childLayerID }?.name as Any? ?? NSNull(),
                    ] as [String: Any]
                } ?? [],
        ]
    }

    /// studio_2d_define_symbol: store (or delete) a reusable part.
    private mutating func defineSymbol(_ arguments: [String: Any]) throws -> [String: Any] {
        var document = try documentRequired()
        guard let name = Self.string(arguments, "name")?
            .trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
            throw TwoDSceneBuilderError.invalid("pass name")
        }
        if Self.bool(arguments, "delete") == true {
            document.symbols.removeAll { $0.name == name }
            self.document = document
            isDirty = true
            return ["deleted": name, "symbols": document.symbols.map(\.name)]
        }
        guard let shapesValue = arguments["shapes"] as? [Any], !shapesValue.isEmpty else {
            throw TwoDSceneBuilderError.invalid("pass shapes: the part's shapes in its own coordinates, pivot at [0,0]")
        }
        var others = document.symbols
        others.removeAll { $0.name == name }
        // Validate now (nested symbols must exist, shapes must decode).
        let expanded = try TwoDSymbolExpander.expand(shapesValue, symbols: others)
        _ = try Self.decode([TwoDShapeSpec].self, fromJSONObject: expanded, field: "shapes")
        let data = try JSONSerialization.data(withJSONObject: shapesValue, options: [.sortedKeys])
        let symbol = TwoDSymbol(name: name, shapesJSON: String(decoding: data, as: UTF8.self))
        let replaced = document.symbols.contains { $0.name == name }
        others.append(symbol)
        document.symbols = others
        self.document = document
        isDirty = true
        return ["symbol": name, "replaced": replaced, "shape_count": shapesValue.count,
                "symbols": document.symbols.map(\.name)]
    }

    private mutating func draw(_ arguments: [String: Any]) throws -> [String: Any] {
        var document = try documentRequired()
        let layerReference = Self.string(arguments, "layer")
            ?? Self.string(arguments, "layer_id")
        guard let layerReference else {
            throw TwoDSceneBuilderError.invalid(
                "pass layer (exact name) or layer_id (UUID from studio_2d_get_state)"
            )
        }
        let layerID = try document.layerID(namedOrID: layerReference)
        guard let shapesValue = arguments["shapes"] else {
            throw TwoDSceneBuilderError.invalid(
                "pass shapes: an array of shape objects (line/polyline/polygon/rectangle/ellipse/circle)"
            )
        }
        let shapes = try Self.decode(
            [TwoDShapeSpec].self,
            fromJSONObject: try TwoDSymbolExpander.expand(shapesValue, symbols: document.symbols),
            field: "shapes"
        )
        let frame = Self.int(arguments, "frame") ?? document.startFrame
        let hold = Self.int(arguments, "hold") ?? 2
        let modeName = Self.string(arguments, "mode") ?? "append"
        guard let mode = TwoDAnimationDocument.DrawMode(rawValue: modeName) else {
            throw TwoDSceneBuilderError.invalid(
                "mode must be append, replace_strokes or replace_cel"
            )
        }
        let added = try document.drawShapes(
            shapes, onLayer: layerID, atFrame: frame, hold: hold, mode: mode
        )
        self.document = document
        isDirty = true
        return [
            "layer_id": layerID.uuidString,
            "layer": document.layers.first { $0.id == layerID }?.name ?? layerReference,
            "frame": frame,
            "hold_frames": document.exposureLength(forLayer: layerID, atFrame: frame) ?? hold,
            "strokes_added": added,
            "artwork_added": added,
            "end_frame": document.endFrame,
        ]
    }

    private mutating func importRaster(_ arguments: [String: Any]) throws -> [String: Any] {
        var document = try documentRequired()
        let layerReference = Self.string(arguments, "layer")
            ?? Self.string(arguments, "layer_id")
        guard let layerReference else {
            throw TwoDSceneBuilderError.invalid("pass layer (exact name) or layer_id")
        }
        let layerID = try document.layerID(namedOrID: layerReference)
        var paths: [String] = []
        if let list = arguments["paths"] as? [Any] {
            paths = list.compactMap { $0 as? String }
            guard paths.count == list.count else {
                throw TwoDSceneBuilderError.invalid("paths must be an array of absolute path strings")
            }
        } else if let path = Self.string(arguments, "path") {
            paths = [path]
        }
        guard !paths.isEmpty else {
            throw TwoDSceneBuilderError.invalid(
                "pass path (one image) or paths (image sequence, held on twos)"
            )
        }
        let urls = try paths.map { try Self.absoluteURL($0) }
        let frame = Self.int(arguments, "frame") ?? document.startFrame
        let hold = Self.int(arguments, "hold") ?? 2
        guard hold >= 1 else {
            throw TwoDSceneBuilderError.invalid("hold must be at least 1 frame")
        }
        let storedPaths = urls.map { storedPath(for: $0) }
        let size = TwoDPoint(
            Self.double(arguments, "width").map(Float.init) ?? Float(document.width),
            Self.double(arguments, "height").map(Float.init) ?? Float(document.height)
        )
        let position = TwoDPoint(
            Self.double(arguments, "x").map(Float.init) ?? 0,
            Self.double(arguments, "y").map(Float.init) ?? 0
        )
        let opacity = Self.double(arguments, "opacity").map(Float.init) ?? 1

        if urls.count == 1 {
            var copy = document
            guard frame >= copy.startFrame,
                  frame <= TwoDAnimationDocument.maximumFrame,
                  hold - 1 <= TwoDAnimationDocument.maximumFrame - frame else {
                throw TwoDSceneBuilderError.invalid(
                    "frame and hold must stay inside the maximum timeline"
                )
            }
            copy.endFrame = max(copy.endFrame, frame + hold - 1)
            let image = TwoDRasterImage(
                filePath: storedPaths[0], position: position, size: size, opacity: opacity
            )
            guard copy.importRasterImage(image, toLayer: layerID, atFrame: frame) else {
                throw TwoDSceneBuilderError.invalid(
                    "could not import image at frame \(frame); check frame, size and opacity"
                )
            }
            document = copy
        } else {
            guard position == .zero, opacity == 1 else {
                throw TwoDSceneBuilderError.invalid(
                    "x/y/opacity placement applies to single-image import; sequences fill the stage"
                )
            }
            guard document.importRasterSequence(
                filePaths: storedPaths,
                toLayer: layerID,
                startingAtFrame: frame,
                holdFrames: hold,
                imageSize: size
            ) else {
                throw TwoDSceneBuilderError.invalid(
                    "could not import image sequence at frame \(frame)"
                )
            }
        }
        try document.validate()
        self.document = document
        isDirty = true
        return [
            "layer_id": layerID.uuidString,
            "imported": urls.count,
            "frame": frame,
            "hold_frames": hold,
            "stored_paths": storedPaths,
            "end_frame": document.endFrame,
        ]
    }

    private mutating func addMirrorLag(_ arguments: [String: Any]) throws -> [String: Any] {
        var document = try documentRequired()
        let sourceReference = Self.string(arguments, "source_layer")
            ?? Self.string(arguments, "source")
            ?? Self.string(arguments, "source_layer_id")
        guard let sourceReference else {
            throw TwoDSceneBuilderError.invalid(
                "pass source_layer (exact name or UUID) for the mirror to follow"
            )
        }
        let sourceID = try document.layerID(namedOrID: sourceReference)
        let name = Self.string(arguments, "name") ?? "Mirror"
        let delay = Self.int(arguments, "delay_frames") ?? 3
        let opacity = Self.double(arguments, "opacity").map(Float.init) ?? 1

        // Re-pressing on an existing mirror of the same source updates its
        // delay, matching the 2D window's Add Mirror Lag button.
        if let existing = document.layers.first(where: {
            $0.name == name && $0.follow?.sourceLayerID == sourceID
        }) {
            guard document.setLagDelay(delay, forLayer: existing.id) else {
                throw TwoDSceneBuilderError.invalid("delay_frames must be 0...10000")
            }
            self.document = document
            isDirty = true
            return [
                "layer_id": existing.id.uuidString, "name": name,
                "source_layer_id": sourceID.uuidString, "delay_frames": delay,
                "updated_existing": true,
            ]
        }
        guard !document.layers.contains(where: { $0.name == name }) else {
            throw TwoDSceneBuilderError.invalid(
                "a layer named \"\(name)\" already exists; pass a different name"
            )
        }
        guard let id = document.addLagFollowLayer(
            name: name, following: sourceID, delayFrames: delay, opacity: opacity
        ) else {
            throw TwoDSceneBuilderError.invalid(
                "could not add mirror layer; check source layer, delay_frames and opacity"
            )
        }
        try document.validate()
        self.document = document
        isDirty = true
        return [
            "layer_id": id.uuidString, "name": name,
            "source_layer_id": sourceID.uuidString, "delay_frames": delay,
            "updated_existing": false,
        ]
    }

    private mutating func setTiming(_ arguments: [String: Any]) throws {
        var document = try documentRequired()
        var changed = false
        if arguments["fps"] != nil || arguments["start_frame"] != nil
            || arguments["end_frame"] != nil {
            let fps = Self.double(arguments, "fps") ?? document.fps
            let start = Self.int(arguments, "start_frame") ?? document.startFrame
            let end = Self.int(arguments, "end_frame") ?? document.endFrame
            guard document.setTiming(fps: fps, startFrame: start, endFrame: end) else {
                throw TwoDSceneBuilderError.invalid(
                    "timing rejected: fps must be 0...120 and every cel/key must stay inside start_frame...end_frame"
                )
            }
            changed = true
        }
        if let hold = Self.int(arguments, "hold_frames") {
            let layerReference = Self.string(arguments, "layer")
                ?? Self.string(arguments, "layer_id")
            guard let layerReference, let frame = Self.int(arguments, "frame") else {
                throw TwoDSceneBuilderError.invalid(
                    "hold_frames needs layer and frame (the cel whose hold changes)"
                )
            }
            guard hold >= 1 else {
                throw TwoDSceneBuilderError.invalid("hold_frames must be at least 1")
            }
            let layerID = try document.layerID(namedOrID: layerReference)
            guard let current = document.exposureLength(forLayer: layerID, atFrame: frame),
                  document.layers.first(where: { $0.id == layerID })?
                      .cel(exactlyAtFrame: frame) != nil else {
                throw TwoDSceneBuilderError.invalid(
                    "no cel starts at frame \(frame) on layer \"\(layerReference)\""
                )
            }
            let delta = hold - current
            if delta != 0 {
                guard document.adjustExposure(ofLayer: layerID, atFrame: frame, delta: delta) else {
                    throw TwoDSceneBuilderError.invalid(
                        "could not set hold to \(hold) frames (later cels or keys would leave the timeline)"
                    )
                }
            }
            changed = true
        }
        guard changed else {
            throw TwoDSceneBuilderError.invalid(
                "pass fps/start_frame/end_frame, or layer + frame + hold_frames"
            )
        }
        try document.validate()
        self.document = document
        isDirty = true
    }

    private mutating func setCamera(_ arguments: [String: Any]) throws -> [String: Any] {
        var document = try documentRequired()
        if Self.bool(arguments, "clear") == true {
            document.cameraKeyframes = []
        } else {
            guard let keysValue = arguments["keys"] ?? arguments["camera"] else {
                throw TwoDSceneBuilderError.invalid(
                    "pass keys: [{frame, center:[x,y], zoom, rotation, interpolation}] or clear=true")
            }
            let specs = try Self.decode(
                [TwoDCameraKeySpec].self, fromJSONObject: keysValue, field: "keys")
            // Grow the timeline to cover the move, like draw holds do.
            if let last = specs.map(\.frame).max(), last > document.endFrame {
                guard last <= TwoDAnimationDocument.maximumFrame else {
                    throw TwoDSceneBuilderError.invalid("camera key frame is too large")
                }
                document.endFrame = last
            }
            let keys = try specs.map {
                try $0.keyframe(stageWidth: document.width, stageHeight: document.height)
            }
            guard document.setCameraKeyframes(keys) else {
                throw TwoDSceneBuilderError.invalid(
                    "camera keys must be unique-framed, valid, and inside the timeline")
            }
        }
        if let parallax = arguments["layer_parallax"] as? [String: Any] {
            for (reference, value) in parallax {
                guard let number = (value as? NSNumber)?.doubleValue,
                      (0...2).contains(number) else {
                    throw TwoDSceneBuilderError.invalid(
                        "layer_parallax values must be 0...2 (1 = with camera, 0.5 = background)")
                }
                let id = try document.layerID(namedOrID: reference)
                if let index = document.layers.firstIndex(where: { $0.id == id }) {
                    document.layers[index].parallaxFactor = Float(number)
                }
            }
        }
        try document.validate()
        self.document = document
        isDirty = true
        return state()
    }

    private mutating func setLook(_ arguments: [String: Any]) throws -> [String: Any] {
        var document = try documentRequired()
        let look: TwoDFilmLook
        // A named preset replaces the whole look. A settings object or flat
        // fields change only the settings they name, so a partial update
        // keeps gate weave, seed and the other existing values.
        if let value = arguments["look"] {
            let spec = try Self.decode(TwoDLookSpec.self, fromJSONObject: value, field: "look")
            switch spec {
            case .preset:
                look = try spec.look()
            case .settings(let settings):
                look = try document.look.applying(settings: settings)
            }
        } else if let preset = Self.string(arguments, "preset") {
            look = try TwoDLookSpec.preset(preset).look()
        } else {
            // Flat settings object: {grain: 0.35, halation: 0.45, ...}
            var settings: [String: Double] = [:]
            for key in ["grain", "gate_weave", "halation", "vignette",
                        "grade", "saturation", "contrast", "seed"] {
                if let value = Self.double(arguments, key) { settings[key] = value }
            }
            guard !settings.isEmpty else {
                throw TwoDSceneBuilderError.invalid(
                    "pass look: \"glass-lung\" / \"none\" / {grain, gate_weave, halation, vignette, grade, saturation, contrast}")
            }
            look = try document.look.applying(settings: settings)
        }
        document.look = look
        try document.validate()
        self.document = document
        isDirty = true
        return ["look": Self.lookDictionary(look)]
    }

    static func lookDictionary(_ look: TwoDFilmLook) -> [String: Any] {
        [
            "enabled": look.isEnabled,
            "grain": Double(look.grainAmount),
            "seed": Int(look.grainSeed),
            "gate_weave": Double(look.gateWeavePixels),
            "halation": Double(look.halationAmount),
            "vignette": Double(look.vignetteAmount),
            "grade": Double(look.gradeAmount),
            "saturation": Double(look.saturation),
            "contrast": Double(look.contrast),
        ]
    }

    /// Core import-video: with `extracted_paths` (PNGs already extracted
    /// by the macOS executor) it imports them as cels on twos; without
    /// them it returns the extraction plan only. The MCP executors on
    /// macOS extract frames with AVFoundation, then call this.
    private mutating func importVideo(_ arguments: [String: Any]) throws -> [String: Any] {
        var document = try documentRequired()
        let layerReference = Self.string(arguments, "layer")
            ?? Self.string(arguments, "layer_id")
        guard let layerReference else {
            throw TwoDSceneBuilderError.invalid("pass layer (exact name) or layer_id")
        }
        let layerID = try document.layerID(namedOrID: layerReference)
        let frame = Self.int(arguments, "frame") ?? document.startFrame
        let drawingFPS = Self.double(arguments, "drawing_fps") ?? 12
        let duration = Self.double(arguments, "duration_seconds")
        let sourceFPS = Self.double(arguments, "source_fps") ?? 24
        let baseName = Self.string(arguments, "base_name") ?? "frame"
        var plan: TwoDVideoImportPlan?
        if let duration {
            plan = TwoDVideoImportPlan.plan(
                sourceDurationSeconds: duration, sourceFPS: sourceFPS,
                timelineFPS: document.fps, drawingFPS: drawingFPS,
                startFrame: frame, baseName: baseName)
            guard plan != nil else {
                throw TwoDSceneBuilderError.invalid(
                    "duration_seconds/source_fps/drawing_fps are invalid for a video import plan")
            }
        }
        guard let paths = (arguments["extracted_paths"] as? [Any])?
            .compactMap({ $0 as? String }), !paths.isEmpty else {
            guard let plan else {
                throw TwoDSceneBuilderError.invalid(
                    "pass path to a video file (macOS executor extracts it), or duration_seconds + source_fps for a plan, or extracted_paths")
            }
            return [
                "status": "plan_only",
                "note": "Frame extraction runs in the macOS app/headless executor (AVFoundation); this core session returned the plan only and imported nothing.",
                "drawings": plan.drawings.count,
                "hold_frames": plan.holdFrames,
                "end_frame": plan.endFrame,
                "plan": try Self.jsonObject(plan),
            ]
        }
        let urls = try paths.map { try Self.absoluteURL($0) }
        let stored = urls.map { storedPath(for: $0) }
        let hold = plan?.holdFrames
            ?? TwoDImportTiming(timelineFPS: document.fps, drawingFPS: drawingFPS).holdFrames
        guard document.importRasterSequence(
            filePaths: stored, toLayer: layerID,
            startingAtFrame: frame, holdFrames: hold
        ) else {
            throw TwoDSceneBuilderError.invalid("could not import extracted video frames")
        }
        try document.validate()
        self.document = document
        isDirty = true
        return [
            "status": "imported",
            "layer_id": layerID.uuidString,
            "drawings": urls.count,
            "hold_frames": hold,
            "frame": frame,
            "end_frame": document.endFrame,
            "stored_paths": stored,
        ]
    }

    /// Core import-sheet: same contract as import-video — extracted panel
    /// PNGs import as cels on twos; otherwise returns slicing geometry.
    private mutating func importSheet(_ arguments: [String: Any]) throws -> [String: Any] {
        var document = try documentRequired()
        let layerReference = Self.string(arguments, "layer")
            ?? Self.string(arguments, "layer_id")
        guard let layerReference else {
            throw TwoDSceneBuilderError.invalid("pass layer (exact name) or layer_id")
        }
        let layerID = try document.layerID(namedOrID: layerReference)
        let frame = Self.int(arguments, "frame") ?? document.startFrame
        let hold = Self.int(arguments, "hold") ?? 2
        guard hold >= 1 else {
            throw TwoDSceneBuilderError.invalid("hold must be at least 1 frame")
        }
        let slicing = TwoDSheetSlicing(
            columns: Self.int(arguments, "columns") ?? 4,
            rows: Self.int(arguments, "rows") ?? 3,
            marginX: Self.double(arguments, "margin_x") ?? 0.02,
            marginY: Self.double(arguments, "margin_y") ?? 0.02,
            headerFraction: Self.double(arguments, "header_fraction") ?? 0.09,
            labelFraction: Self.double(arguments, "label_fraction") ?? 0.16,
            gutterFraction: Self.double(arguments, "gutter_fraction") ?? 0.04
        )
        guard slicing.isValid else {
            throw TwoDSceneBuilderError.invalid("sheet slicing geometry is invalid")
        }
        guard let paths = (arguments["extracted_paths"] as? [Any])?
            .compactMap({ $0 as? String }), !paths.isEmpty else {
            return [
                "status": "plan_only",
                "note": "Panel cropping runs in the macOS app/headless executor; this core session returned slicing geometry only and imported nothing.",
                "panels": slicing.panelCount,
                "hold_frames": hold,
                "panel_rects": try Self.jsonObject(slicing.panels()),
                "file_names": slicing.panelFileNames(
                    baseName: Self.string(arguments, "base_name") ?? "panel"),
            ]
        }
        let urls = try paths.map { try Self.absoluteURL($0) }
        let stored = urls.map { storedPath(for: $0) }
        guard document.importRasterSequence(
            filePaths: stored, toLayer: layerID,
            startingAtFrame: frame, holdFrames: hold
        ) else {
            throw TwoDSceneBuilderError.invalid("could not import sheet panels")
        }
        try document.validate()
        self.document = document
        isDirty = true
        return [
            "status": "imported",
            "layer_id": layerID.uuidString,
            "panels": urls.count,
            "hold_frames": hold,
            "frame": frame,
            "end_frame": document.endFrame,
            "stored_paths": stored,
        ]
    }

    /// Core export-movie: returns the render plan. Actual PNG/MP4
    /// rendering needs AppKit/CoreGraphics, so the macOS executors
    /// intercept this tool and render; core never fakes a movie file.
    private func exportMoviePlan(_ arguments: [String: Any]) throws -> [String: Any] {
        let document = try documentRequired()
        guard let plan = TwoDMovieExportPlan.plan(
            document: document,
            startFrame: Self.int(arguments, "start_frame"),
            endFrame: Self.int(arguments, "end_frame"),
            width: Self.int(arguments, "width"),
            height: Self.int(arguments, "height")
        ) else {
            throw TwoDSceneBuilderError.invalid(
                "movie export range/size is invalid for this document")
        }
        return [
            "status": "plan_only",
            "note": "Movie rendering runs in the macOS app/headless executor; this core session returned the plan only and wrote no movie.",
            "frames": plan.frameNumbers.count,
            "fps": plan.fps,
            "width": plan.width,
            "height": plan.height,
            "duration_seconds": plan.durationSeconds,
            "first_file": plan.frameNumbers.first.map { plan.fileName(forFrame: $0) } ?? "",
            "look": Self.lookDictionary(document.look),
            "camera_keyframes": document.cameraKeyframes.count,
            "has_audio": TwoDMovieAudioStatus.resolve(
                document: document,
                documentDirectory: documentURL?.deletingLastPathComponent()
            ).hasAudio,
            "audio": TwoDMovieAudioStatus.resolve(
                document: document,
                documentDirectory: documentURL?.deletingLastPathComponent()
            ).message,
            "audio_tracks": TwoDMovieAudioStatus.resolve(
                document: document,
                documentDirectory: documentURL?.deletingLastPathComponent()
            ).trackCount,
            "audio_clips": document.audioTimeline.clipCount,
            "audio_audible_clips": TwoDMovieAudioStatus.resolve(
                document: document,
                documentDirectory: documentURL?.deletingLastPathComponent()
            ).audibleClipCount,
            "audio_markers": document.audioTimeline.markers.count,
            "audio_master_volume": Double(document.audioTimeline.masterVolume),
            "audio_normalize": document.audioTimeline.normalizeOnExport,
        ]
    }

    private func exportCelpack(_ arguments: [String: Any]) throws -> [String: Any] {
        let document = try documentRequired()
        let url = try Self.absoluteURL(Self.requiredString(arguments, "path"))
        if FileManager.default.fileExists(atPath: url.path),
           Self.bool(arguments, "overwrite") != true {
            throw TwoDSceneBuilderError.invalid(
                "destination already exists; pass overwrite=true to replace it"
            )
        }
        try document.saveCelpack(to: url)
        return [
            "exported": url.path,
            "asset_files": document.celpackManifest().assetFiles,
        ]
    }

    // MARK: AI Copilot requests
    //
    // The Copilot panel writes request packages (brief.md + request.json
    // + references/) under <project>/copilot-requests/. An external AI
    // lists/gets them here, generates images into results/, then
    // fulfills: the results import as cels on twos. No image generation
    // happens in the studio — these tools are the hand-off loop.

    private func copilotProjectFolder(_ arguments: [String: Any]) throws -> URL {
        if let path = Self.string(arguments, "project_directory")
            ?? Self.string(arguments, "directory") {
            return try Self.absoluteURL(path)
        }
        if let documentURL {
            return documentURL.deletingLastPathComponent()
        }
        throw TwoDSceneBuilderError.invalid(
            "pass project_directory (the folder containing copilot-requests/), "
                + "or open a 2D document saved in the project folder first")
    }

    private func copilotRequestSummary(
        _ summary: CopilotPackage.Summary
    ) -> [String: Any] {
        let request = summary.request
        return [
            "request_path": summary.folder.path,
            "id": request.id.uuidString,
            "created_at": request.createdAt,
            "scene_name": request.sceneName,
            "document_path": request.documentPath as Any? ?? NSNull(),
            "action": request.action.rawValue,
            "description": request.description,
            "character": request.character.rawValue,
            "style": request.style.rawValue,
            "cel_count": request.celCount,
            "hold_frames": request.holdFrames,
            "target_layer": request.targetLayerName as Any? ?? NSNull(),
            "target_frame": request.targetFrame,
            "reference_files": request.referenceFiles,
            "status": request.status.rawValue,
            "results_waiting": summary.resultCount,
        ]
    }

    private func copilotListRequests(_ arguments: [String: Any]) throws -> [String: Any] {
        let folder = try copilotProjectFolder(arguments)
        let summaries = CopilotPackage.list(inProjectFolder: folder)
        return [
            "project_directory": folder.path,
            "requests": summaries.map { copilotRequestSummary($0) },
        ]
    }

    private func copilotGetRequest(_ arguments: [String: Any]) throws -> [String: Any] {
        let path = try Self.absoluteURL(Self.requiredString(arguments, "request_path"))
        let folder = path.lastPathComponent == CopilotPackage.requestFileName
            ? path.deletingLastPathComponent() : path
        let request = try CopilotPackage.load(at: folder)
        let summary = CopilotPackage.Summary(
            folder: folder, request: request,
            resultCount: CopilotPackage.resultImages(inPackage: folder).count)
        var result = copilotRequestSummary(summary)
        result["brief"] = request.briefMarkdown()
        result["brief_path"] = folder
            .appendingPathComponent(CopilotPackage.briefFileName).path
        result["references_directory"] = folder
            .appendingPathComponent(CopilotPackage.referencesFolderName).path
        result["results_directory"] = folder
            .appendingPathComponent(CopilotPackage.resultsFolderName).path
        result["result_files"] = CopilotPackage.resultImages(inPackage: folder)
            .map(\.path)
        return result
    }

    /// Imports generated result images as cels on twos. Works live (into
    /// the open document) and headless: with no document open, the
    /// request's document_path (or scene_path) is opened, fulfilled and
    /// saved back unless save=false.
    private mutating func copilotFulfill(_ arguments: [String: Any]) throws -> [String: Any] {
        var request: CopilotRequest?
        var packageFolder: URL?
        if let rawPath = Self.string(arguments, "request_path") {
            let path = try Self.absoluteURL(rawPath)
            packageFolder = path.lastPathComponent == CopilotPackage.requestFileName
                ? path.deletingLastPathComponent() : path
            request = try CopilotPackage.load(at: packageFolder!)
        }

        // Result images: explicit paths, a results folder, or the
        // package's results/ folder.
        var resultURLs: [URL] = []
        if let list = arguments["result_paths"] as? [Any] {
            let paths = list.compactMap { $0 as? String }
            guard paths.count == list.count else {
                throw TwoDSceneBuilderError.invalid(
                    "result_paths must be an array of absolute path strings")
            }
            resultURLs = try paths.map { try Self.absoluteURL($0) }
        } else if let rawDir = Self.string(arguments, "results_directory") {
            resultURLs = CopilotPackage.resultImages(
                inPackage: try Self.absoluteURL(rawDir))
        } else if let packageFolder {
            resultURLs = CopilotPackage.resultImages(inPackage: packageFolder)
        }
        guard !resultURLs.isEmpty else {
            throw TwoDSceneBuilderError.invalid(
                "no result images found; generate cels into the package's "
                    + "results/ folder (cel_001, cel_002, …) or pass result_paths")
        }
        for url in resultURLs
        where !FileManager.default.fileExists(atPath: url.path) {
            throw TwoDSceneBuilderError.invalid("result image not found: \(url.path)")
        }

        // Document: the open one, else the request's scene file.
        var openedFromFile = false
        if document == nil {
            let scenePath = Self.string(arguments, "scene_path")
                ?? request?.documentPath
            guard let scenePath else {
                throw TwoDSceneBuilderError.invalid(
                    "no 2D document is open and the request names no "
                        + "document_path; pass scene_path or open the scene first")
            }
            let url = try Self.absoluteURL(scenePath)
            document = try TwoDAnimationDocument.load(from: url)
            documentURL = url
            openedFromFile = true
        }
        var document = try documentRequired()

        let layerReference = Self.string(arguments, "layer")
            ?? Self.string(arguments, "layer_id")
            // A request can outlive its layer, or name the usual "Cels"
            // layer in a scene without one.
            ?? request?.targetLayerName.flatMap { name in
                document.layers.contains { $0.name == name } ? name : nil
            }
        let layerID: UUID
        if let layerReference {
            layerID = try document.layerID(namedOrID: layerReference)
        } else if let top = document.defaultImportLayer {
            layerID = top.id
        } else {
            throw TwoDSceneBuilderError.invalid("document has no layer to import onto")
        }
        let frame = Self.int(arguments, "frame") ?? request?.targetFrame
            ?? document.startFrame
        let hold = Self.int(arguments, "hold") ?? request?.holdFrames ?? 2
        guard hold >= 1 else {
            throw TwoDSceneBuilderError.invalid("hold must be at least 1 frame")
        }
        let storedPaths = resultURLs.map { storedPath(for: $0) }
        guard document.importRasterSequence(
            filePaths: storedPaths, toLayer: layerID,
            startingAtFrame: frame, holdFrames: hold
        ) else {
            throw TwoDSceneBuilderError.invalid(
                "could not import \(resultURLs.count) result cels at frame \(frame)")
        }
        try document.validate()
        self.document = document
        isDirty = true

        // Mark the package fulfilled so the panel/status stays honest.
        if var request, let packageFolder {
            request.status = .fulfilled
            request.resultFiles = resultURLs.map(\.lastPathComponent)
            try? CopilotPackage.save(request, inPackage: packageFolder)
        }

        var savedPath: String?
        let shouldSave = Self.bool(arguments, "save") ?? openedFromFile
        if shouldSave, let documentURL {
            try document.saveRebasingAssets(
                to: documentURL, previousDocumentURL: documentURL)
            self.document = document
            isDirty = false
            savedPath = documentURL.path
        }
        return [
            "fulfilled": true,
            "imported": resultURLs.count,
            "layer": document.layers.first { $0.id == layerID }?.name ?? "",
            "frame": frame,
            "hold_frames": hold,
            "stored_paths": storedPaths,
            "end_frame": document.endFrame,
            "saved": savedPath as Any? ?? NSNull(),
            "request_path": packageFolder?.path as Any? ?? NSNull(),
        ]
    }

    // MARK: Pro animation (sculpt / flood fill / FX / easing keys)

    func layerIDArgument(
        _ arguments: [String: Any], in document: TwoDAnimationDocument
    ) throws -> UUID {
        guard let reference = Self.string(arguments, "layer")
            ?? Self.string(arguments, "layer_id") else {
            throw TwoDSceneBuilderError.invalid(
                "pass layer (exact name) or layer_id")
        }
        return try document.layerID(namedOrID: reference)
    }

    static func pointArgument(
        _ arguments: [String: Any], _ key: String
    ) -> TwoDPoint? {
        guard let values = arguments[key] as? [Any], values.count == 2,
              let x = (values[0] as? NSNumber)?.doubleValue,
              let y = (values[1] as? NSNumber)?.doubleValue,
              x.isFinite, y.isFinite else { return nil }
        return TwoDPoint(Float(x), Float(y))
    }

    private mutating func sculpt(_ arguments: [String: Any]) throws -> [String: Any] {
        var document = try documentRequired()
        let layerID = try layerIDArgument(arguments, in: document)
        guard let center = Self.pointArgument(arguments, "center") else {
            throw TwoDSceneBuilderError.invalid("pass center: [x, y] in stage pixels")
        }
        let delta = Self.pointArgument(arguments, "delta") ?? .zero
        let mode = Self.string(arguments, "mode")
            .flatMap(TwoDSculptMode.named) ?? .push
        let frame = Self.int(arguments, "frame") ?? document.startFrame
        guard let moved = document.sculpt(
            onLayer: layerID, atFrame: frame, center: center, delta: delta,
            radius: Self.double(arguments, "radius").map(Float.init) ?? 80,
            strength: Self.double(arguments, "strength").map(Float.init) ?? 1,
            mode: mode) else {
            throw TwoDSceneBuilderError.invalid(
                "could not sculpt; check layer (not switch/fx/mirror) and frame")
        }
        try document.validate()
        self.document = document
        isDirty = true
        return ["layer_id": layerID.uuidString, "frame": frame,
                "mode": mode.rawValue, "points_moved": moved]
    }

    private mutating func floodFill(_ arguments: [String: Any]) throws -> [String: Any] {
        var document = try documentRequired()
        let layerID = try layerIDArgument(arguments, in: document)
        guard let point = Self.pointArgument(arguments, "point") else {
            throw TwoDSceneBuilderError.invalid("pass point: [x, y] inside the outline")
        }
        guard let colorValue = arguments["color"] else {
            throw TwoDSceneBuilderError.invalid(
                "pass color (hex, palette name, or [r,g,b,a])")
        }
        let color = try Self.decodeColor(colorValue, palette: document.palette)
        let frame = Self.int(arguments, "frame") ?? document.startFrame
        guard let layer = document.layers.first(where: { $0.id == layerID }),
              let cel = layer.exposedCel(atFrame: frame) else {
            throw TwoDSceneBuilderError.invalid(
                "no cel exposed at frame \(frame) on that layer")
        }
        // Full stage resolution (0.13.0), tile-parallel.
        let scale: Float = 1
        let buffer = cel.rasterBuffer(
            stageWidth: document.width, stageHeight: document.height, scale: scale,
            imageBuffers: rasterImageBuffers,
            threads: performance.resolvedThreads())
        guard let region = TwoDFloodFill.region(
            in: buffer,
            seedX: Int(point.x * scale), seedY: Int(point.y * scale),
            tolerance: Self.int(arguments, "tolerance") ?? 40,
            gapClose: Self.int(arguments, "gap_close") ?? 4,
            threads: performance.resolvedThreads()),
              let maskFill = TwoDMaskFill.fromMask(
                region, width: buffer.width, height: buffer.height,
                originX: 0, originY: 0, scale: 1 / scale, color: color)
        else {
            throw TwoDSceneBuilderError.invalid(
                "flood fill found no region at that point")
        }
        guard document.addMaskFill(
            maskFill, onLayer: layerID, atFrame: frame, seed: point)
        else {
            throw TwoDSceneBuilderError.invalid("could not add the fill to the cel")
        }
        try document.validate()
        self.document = document
        isDirty = true
        return ["layer_id": layerID.uuidString, "frame": frame,
                "filled_pixels": maskFill.pixelCount]
    }

    private mutating func addFX(_ arguments: [String: Any]) throws -> [String: Any] {
        var document = try documentRequired()
        let kindName = Self.string(arguments, "kind") ?? "rain"
        guard let kind = TwoDFXKind.named(kindName) else {
            throw TwoDSceneBuilderError.invalid(
                "kind must be rain, steam, flicker, glow or shadow_wipe")
        }
        let name = Self.string(arguments, "name") ?? "\(kind.displayName) FX"
        guard !document.layers.contains(where: { $0.name == name }) else {
            throw TwoDSceneBuilderError.invalid(
                "a layer named \"\(name)\" already exists")
        }
        var color: Vec4?
        if let colorValue = arguments["color"] {
            color = try Self.decodeColor(colorValue, palette: document.palette)
        }
        var settings = TwoDFXSettings(
            kind: kind,
            amount: Self.double(arguments, "amount").map(Float.init) ?? 0.6,
            speed: Self.double(arguments, "speed").map(Float.init) ?? 1,
            color: color)
        if let keysValue = arguments["amount_keys"] as? [Any] {
            for entry in keysValue {
                guard let dict = entry as? [String: Any],
                      let frame = Self.int(dict, "frame"),
                      let amount = Self.double(dict, "amount") else {
                    throw TwoDSceneBuilderError.invalid(
                        "amount_keys entries need frame and amount")
                }
                settings.amountKeyframes.append(TwoDFXAmountKeyframe(
                    frame: frame, amount: Float(amount),
                    interpolation: Self.string(dict, "interpolation")
                        .flatMap(KeyInterpolation.named) ?? .easeInOut))
            }
        }
        if let cycle = Self.int(arguments, "cycle_frames") {
            settings.cycleFrames = cycle
        }
        if let keysValue = arguments["position_keys"] as? [Any] {
            for entry in keysValue {
                guard let dict = entry as? [String: Any],
                      let frame = Self.int(dict, "frame"),
                      let position = Self.double(dict, "position")
                        ?? Self.double(dict, "amount") else {
                    throw TwoDSceneBuilderError.invalid(
                        "position_keys entries need frame and position")
                }
                settings.positionKeyframes.append(TwoDFXAmountKeyframe(
                    frame: frame, amount: Float(position),
                    interpolation: Self.string(dict, "interpolation")
                        .flatMap(KeyInterpolation.named) ?? .easeInOut))
            }
        }
        var parentID: UUID?
        if let parent = Self.string(arguments, "parent") {
            parentID = try document.layerID(namedOrID: parent)
        }
        guard let id = document.addFXLayer(
            name: name, settings: settings, parentID: parentID) else {
            throw TwoDSceneBuilderError.invalid(
                "could not add FX layer; check amount 0...1, speed, parent")
        }
        try document.validate()
        self.document = document
        isDirty = true
        return ["layer_id": id.uuidString, "name": name, "kind": "fx",
                "fx_kind": kind.rawValue]
    }

    private mutating func setTransformKey(
        _ arguments: [String: Any]
    ) throws -> [String: Any] {
        var document = try documentRequired()
        let layerID = try layerIDArgument(arguments, in: document)
        let frame = Self.int(arguments, "frame") ?? document.startFrame
        if Self.bool(arguments, "delete") == true {
            guard document.removeTransformKey(forLayer: layerID, atFrame: frame)
            else {
                throw TwoDSceneBuilderError.invalid(
                    "no transform key at frame \(frame) on that layer")
            }
            self.document = document
            isDirty = true
            return ["layer_id": layerID.uuidString, "frame": frame, "deleted": true]
        }
        guard let layer = document.layers.first(where: { $0.id == layerID })
        else {
            throw TwoDSceneBuilderError.invalid("layer not found")
        }
        var transform = layer.transform(atFrame: frame)
        if let position = Self.pointArgument(arguments, "position") {
            transform.position = position
        }
        if let rotation = Self.double(arguments, "rotation") {
            transform.rotationDegrees = Float(rotation)
        }
        if let scale = Self.pointArgument(arguments, "scale") {
            transform.scale = scale
        }
        if let pivot = Self.pointArgument(arguments, "pivot") {
            transform.pivot = pivot
        }
        let interpolation = Self.string(arguments, "interpolation")
            .flatMap(KeyInterpolation.named) ?? .easeInOut
        guard document.setTransformKey(
            transform, forLayer: layerID, atFrame: frame,
            interpolation: interpolation) else {
            throw TwoDSceneBuilderError.invalid(
                "could not set transform key; check frame and values")
        }
        try document.validate()
        self.document = document
        isDirty = true
        return ["layer_id": layerID.uuidString, "frame": frame,
                "interpolation": interpolation.rawValue,
                "position": [Double(transform.position.x),
                             Double(transform.position.y)],
                "rotation": Double(transform.rotationDegrees),
                "scale": [Double(transform.scale.x), Double(transform.scale.y)],
                "pivot": [Double(transform.pivot.x), Double(transform.pivot.y)]]
    }


    // MARK: Audio timeline tools

    /// Mix status shared by get_state and studio_2d_audio_list.
    func audioDictionary(_ document: TwoDAnimationDocument) -> [String: Any] {
        let timeline = document.audioTimeline
        let status = TwoDMovieAudioStatus.resolve(
            document: document,
            documentDirectory: documentURL?.deletingLastPathComponent())
        return [
            "has_audio": status.hasAudio,
            "status": status.message,
            "track_count": status.trackCount,
            "clip_count": timeline.clipCount,
            "audible_clip_count": status.audibleClipCount,
            "missing_clip_count": status.missingClipCount,
            "master_volume": Double(timeline.masterVolume),
            "normalize_on_export": timeline.normalizeOnExport,
            "loudness_target": timeline.loudnessTarget.rawValue,
            "master_effects": timeline.masterEffects.map {
                Self.effectDictionary($0)
            },
            "punch_in_frame": timeline.punchInFrame as Any,
            "punch_out_frame": timeline.punchOutFrame as Any,
            "loop_record": timeline.loopRecord,
            "assemble_crossfade_frames": timeline.assembleCrossfadeFrames,
            "peak_gain_estimate": Double(TwoDAudioMix.maxPeakGainEstimate(
                timeline: timeline,
                startFrame: document.startFrame,
                endFrame: document.endFrame)),
            "tracks": timeline.tracks.map { track in
                [
                    "id": track.id.uuidString,
                    "name": track.name,
                    "kind": track.kind.rawValue,
                    "volume": Double(track.volume),
                    "pan": Double(track.pan),
                    "muted": track.isMuted,
                    "solo": track.isSolo,
                    "effects": track.effects.map {
                        Self.effectDictionary($0)
                    },
                    "automation": Self.automationDictionary(track.automation),
                    "ducking_enabled": track.ducking.isEnabled,
                    "ducking_amount_db": Double(track.ducking.amountDB),
                    "clips": track.clips.map { clip in
                        [
                            "id": clip.id.uuidString,
                            "name": clip.name,
                            "path": clip.path,
                            "start_frame": clip.startFrame,
                            "end_frame": clip.endFrame,
                            "duration_frames": clip.durationFrames,
                            "trim_in_frames": clip.trimInFrames,
                            "trim_out_frames": clip.trimOutFrames,
                            "source_duration_frames": clip.sourceDurationFrames,
                            "volume": Double(clip.volume),
                            "pan": Double(clip.pan),
                            "fade_in_frames": clip.fadeInFrames,
                            "fade_out_frames": clip.fadeOutFrames,
                            "muted": clip.isMuted,
                            "loop": clip.loop,
                            "playback_rate": Double(clip.playbackRate),
                            "pitch_semitones": Double(clip.pitchSemitones),
                            "effects": clip.effects.map {
                                Self.effectDictionary($0)
                            },
                            "automation": Self.automationDictionary(
                                clip.automation),
                            "takes": clip.takes.map {
                                ["id": $0.id.uuidString, "name": $0.name,
                                 "path": $0.path] as [String: Any]
                            },
                            "comp_segments": clip.compSegments.count,
                        ] as [String: Any]
                    },
                ] as [String: Any]
            },
            "markers": timeline.sortedMarkers.map { marker in
                [
                    "id": marker.id.uuidString,
                    "name": marker.name,
                    "frame": marker.frame,
                    "note": marker.note,
                ] as [String: Any]
            },
        ]
    }

    private func audioList() throws -> [String: Any] {
        audioDictionary(try documentRequired())
    }

    /// Add a clip to a track (by name, kind, or track_id; a new
    /// custom track is created when `track` names none of the
    /// existing ones and create_track is not false). Path may be
    /// absolute (stored relative when portable) or document-relative.
    private mutating func audioAddClip(
        _ arguments: [String: Any]
    ) throws -> [String: Any] {
        var document = try documentRequired()
        let rawPath = try Self.requiredString(arguments, "path")
        let stored = rawPath.hasPrefix("/")
            ? storedPath(for: URL(fileURLWithPath: rawPath))
            : rawPath
        let rawTrack = Self.string(arguments, "track")
        let rawTrackID = Self.string(arguments, "track_id").flatMap(UUID.init(uuidString:))
        let trackName = rawTrack ?? "Music"
        var track: TwoDAudioTrack?
        if let rawTrackID, let byID = document.audioTimeline.track(id: rawTrackID) {
            track = byID
        } else if let rawTrack {
            track = document.audioTimeline.track(named: rawTrack)
        } else if Self.string(arguments, "track_id") != nil {
            throw TwoDSceneBuilderError.invalid("no audio track with that track_id")
        } else {
            track = document.audioTimeline.track(named: trackName)
        }
        if track == nil {
            guard Self.bool(arguments, "create_track") != false,
                  let id = document.audioTimeline.addTrack(name: trackName)
            else {
                throw TwoDSceneBuilderError.invalid(
                    "no audio track named \"\(trackName)\"")
            }
            track = document.audioTimeline.track(id: id)
        }
        guard let track else {
            throw TwoDSceneBuilderError.invalid("audio track not found")
        }
        let duration = Self.int(arguments, "duration_frames")
            ?? Self.int(arguments, "source_duration_frames")
            ?? (document.endFrame - document.startFrame + 1)
        let clip = TwoDAudioClip(
            name: Self.string(arguments, "name") ?? "",
            path: stored,
            startFrame: Self.int(arguments, "start_frame")
                ?? Self.int(arguments, "frame") ?? document.startFrame,
            trimInFrames: Self.int(arguments, "trim_in_frames") ?? 0,
            trimOutFrames: Self.int(arguments, "trim_out_frames") ?? 0,
            sourceDurationFrames: Self.int(
                arguments, "source_duration_frames") ?? 0,
            durationFrames: duration,
            volume: Self.double(arguments, "volume").map(Float.init) ?? 1,
            pan: Self.double(arguments, "pan").map(Float.init) ?? 0,
            fadeInFrames: Self.int(arguments, "fade_in_frames") ?? 0,
            fadeOutFrames: Self.int(arguments, "fade_out_frames") ?? 0,
            isMuted: Self.bool(arguments, "muted") ?? false,
            loop: Self.bool(arguments, "loop") ?? false)
        guard clip.isValid else {
            throw TwoDSceneBuilderError.invalid(
                "audio clip settings are invalid (volume 0...2, pan "
                    + "-1...1, duration >= 1, trims inside the source)")
        }
        guard document.audioTimeline.addClip(clip, toTrack: track.id) else {
            throw TwoDSceneBuilderError.invalid("could not add audio clip")
        }
        if let master = Self.double(arguments, "master_volume") {
            guard (0...2).contains(master) else {
                throw TwoDSceneBuilderError.invalid(
                    "master_volume must be 0...2")
            }
            document.audioTimeline.masterVolume = Float(master)
        }
        if let normalize = Self.bool(arguments, "normalize") {
            document.audioTimeline.normalizeOnExport = normalize
        }
        document.syncLegacyAudioPath()
        try document.validate()
        self.document = document
        isDirty = true
        var result = audioDictionary(document)
        result["added_clip_id"] = clip.id.uuidString
        result["track"] = track.name
        return result
    }

    private mutating func audioAddMarker(
        _ arguments: [String: Any]
    ) throws -> [String: Any] {
        var document = try documentRequired()
        let name = try Self.requiredString(arguments, "name")
        let frame = Self.int(arguments, "frame")
            ?? Self.int(arguments, "start_frame") ?? document.startFrame
        guard (document.startFrame...document.endFrame).contains(frame) else {
            throw TwoDSceneBuilderError.invalid(
                "marker frame \(frame) is outside the scene range "
                    + "\(document.startFrame)...\(document.endFrame)")
        }
        guard let id = document.audioTimeline.addMarker(
            name: name, frame: frame,
            note: Self.string(arguments, "note") ?? "") else {
            throw TwoDSceneBuilderError.invalid("marker is invalid")
        }
        try document.validate()
        self.document = document
        isDirty = true
        var result = audioDictionary(document)
        result["added_marker_id"] = id.uuidString
        return result
    }


    static func effectDictionary(_ effect: TwoDAudioEffect) -> [String: Any] {
        [
            "id": effect.id.uuidString,
            "kind": effect.kind.rawValue,
            "name": effect.name,
            "bypassed": effect.isBypassed,
            "params": effect.params.mapValues { Double($0) },
            "has_noise_print": !effect.noisePrint.isEmpty,
        ]
    }

    static func automationDictionary(
        _ lanes: [TwoDAudioAutomationLane]
    ) -> [[String: Any]] {
        lanes.map { lane in
            [
                "parameter": lane.parameter.rawValue,
                "points": lane.points.map {
                    ["frame": $0.frame, "value": Double($0.value),
                     "easing": $0.easing.rawValue] as [String: Any]
                },
            ] as [String: Any]
        }
    }

    /// studio_2d_audio_fx: insert-chain editing. Arguments:
    /// target ("clip"|"track"|"master", default track), track/clip_id
    /// selectors, action ("add"|"preset"|"clear"|"remove"|"bypass"|
    /// "set_param"|"move"), kind, preset, effect_id/index, param,
    /// value, params object, direction.
    private mutating func audioFX(
        _ arguments: [String: Any]
    ) throws -> [String: Any] {
        var document = try documentRequired()
        let target = Self.string(arguments, "target") ?? "track"
        let action = Self.string(arguments, "action") ?? "add"

        func chain() -> [TwoDAudioEffect]? {
            switch target {
            case "master": return document.audioTimeline.masterEffects
            case "clip":
                if let raw = Self.string(arguments, "clip_id"),
                   let id = UUID(uuidString: raw) {
                    return document.audioTimeline.clip(id: id)?.clip.effects
                }
                return document.audioTimeline.tracks.lazy
                    .flatMap(\.clips).first?.effects
            default:
                let name = Self.string(arguments, "track") ?? "Dialogue"
                return document.audioTimeline.track(named: name)?.effects
            }
        }
        func store(_ newChain: [TwoDAudioEffect]) -> Bool {
            switch target {
            case "master":
                document.audioTimeline.masterEffects = newChain
                return true
            case "clip":
                var clip: TwoDAudioClip?
                if let raw = Self.string(arguments, "clip_id"),
                   let id = UUID(uuidString: raw) {
                    clip = document.audioTimeline.clip(id: id)?.clip
                } else {
                    clip = document.audioTimeline.tracks.lazy
                        .flatMap(\.clips).first
                }
                guard var found = clip else { return false }
                found.effects = newChain
                return document.audioTimeline.updateClip(found)
            default:
                let name = Self.string(arguments, "track") ?? "Dialogue"
                guard let track = document.audioTimeline.track(named: name),
                      let index = document.audioTimeline.tracks
                        .firstIndex(where: { $0.id == track.id })
                else { return false }
                document.audioTimeline.tracks[index].effects = newChain
                return true
            }
        }
        guard var current = chain() else {
            throw TwoDSceneBuilderError.invalid(
                "audio fx target not found (target=\(target))")
        }
        switch action {
        case "add":
            guard let raw = Self.string(arguments, "kind"),
                  let kind = TwoDAudioEffectKind(rawValue: raw) else {
                throw TwoDSceneBuilderError.invalid(
                    "kind must be one of: "
                        + TwoDAudioEffectKind.allCases
                            .map(\.rawValue).joined(separator: ", "))
            }
            var effect = TwoDAudioEffect(kind: kind)
            if let params = arguments["params"] as? [String: Any] {
                for (key, value) in params {
                    if let number = value as? NSNumber {
                        effect.setParam(key, number.floatValue)
                    }
                }
            }
            current.append(effect)
        case "preset":
            guard let raw = Self.string(arguments, "preset"),
                  let preset = TwoDAudioPresets.preset(id: raw) else {
                throw TwoDSceneBuilderError.invalid(
                    "preset must be one of: "
                        + TwoDAudioPresets.all.map(\.id)
                            .joined(separator: ", "))
            }
            current = TwoDAudioPresets.instantiate(preset)
        case "clear":
            current = []
        case "remove", "bypass", "set_param", "move":
            let index: Int?
            if let raw = Self.string(arguments, "effect_id"),
               let id = UUID(uuidString: raw) {
                index = current.firstIndex { $0.id == id }
            } else {
                index = Self.int(arguments, "index")
                    ?? (current.isEmpty ? nil : current.count - 1)
            }
            guard let index, current.indices.contains(index) else {
                throw TwoDSceneBuilderError.invalid("effect not found")
            }
            switch action {
            case "remove": current.remove(at: index)
            case "bypass":
                current[index].isBypassed =
                    Self.bool(arguments, "bypassed")
                    ?? !current[index].isBypassed
            case "set_param":
                guard let param = Self.string(arguments, "param"),
                      let value = Self.double(arguments, "value") else {
                    throw TwoDSceneBuilderError.invalid(
                        "set_param needs param and value")
                }
                current[index].setParam(param, Float(value))
            default: // move
                let direction = Self.int(arguments, "direction") ?? -1
                let destination = index + direction
                guard current.indices.contains(destination) else {
                    throw TwoDSceneBuilderError.invalid(
                        "cannot move effect that way")
                }
                current.swapAt(index, destination)
            }
        default:
            throw TwoDSceneBuilderError.invalid(
                "unknown audio fx action: \(action)")
        }
        guard current.isValidEffectChain, store(current) else {
            throw TwoDSceneBuilderError.invalid(
                "could not store effect chain")
        }
        try document.validate()
        self.document = document
        isDirty = true
        var result = audioDictionary(document)
        result["fx_target"] = target
        result["fx_chain"] = current.map { Self.effectDictionary($0) }
        return result
    }

    /// studio_2d_audio_automation: volume/pan keys, ducking,
    /// loudness target, clip rate/pitch.
    private mutating func audioAutomation(
        _ arguments: [String: Any]
    ) throws -> [String: Any] {
        var document = try documentRequired()
        if let raw = Self.string(arguments, "loudness_target") {
            guard let target = TwoDAudioLoudnessTarget(rawValue: raw) else {
                throw TwoDSceneBuilderError.invalid(
                    "loudness_target must be none|youtube|film|podcast|broadcast")
            }
            document.audioTimeline.loudnessTarget = target
        }
        let target = Self.string(arguments, "target") ?? "track"
        if let parameterRaw = Self.string(arguments, "parameter") {
            guard let parameter = TwoDAudioAutomationParameter(
                    rawValue: parameterRaw),
                  let frame = Self.int(arguments, "frame"),
                  let value = Self.double(arguments, "value") else {
                throw TwoDSceneBuilderError.invalid(
                    "automation needs parameter (volume|pan), frame, value")
            }
            let easing = Self.string(arguments, "easing")
                .flatMap(KeyInterpolation.init(rawValue:)) ?? .easeInOut
            if target == "clip" {
                var clip: TwoDAudioClip?
                if let raw = Self.string(arguments, "clip_id"),
                   let id = UUID(uuidString: raw) {
                    clip = document.audioTimeline.clip(id: id)?.clip
                } else {
                    clip = document.audioTimeline.tracks.lazy
                        .flatMap(\.clips).first
                }
                guard var found = clip else {
                    throw TwoDSceneBuilderError.invalid("clip not found")
                }
                found.automation.setAutomationPoint(
                    parameter, frame: frame, value: Float(value),
                    easing: easing)
                guard document.audioTimeline.updateClip(found) else {
                    throw TwoDSceneBuilderError.invalid(
                        "automation value out of range")
                }
            } else {
                let name = Self.string(arguments, "track") ?? "Music"
                guard let track = document.audioTimeline.track(named: name),
                      let index = document.audioTimeline.tracks
                        .firstIndex(where: { $0.id == track.id }) else {
                    throw TwoDSceneBuilderError.invalid("track not found")
                }
                document.audioTimeline.tracks[index].automation
                    .setAutomationPoint(parameter, frame: frame,
                                        value: Float(value), easing: easing)
            }
        }
        if Self.bool(arguments, "ducking") != nil
            || Self.double(arguments, "ducking_amount_db") != nil {
            let name = Self.string(arguments, "track") ?? "Music"
            guard let track = document.audioTimeline.track(named: name),
                  let index = document.audioTimeline.tracks
                    .firstIndex(where: { $0.id == track.id }) else {
                throw TwoDSceneBuilderError.invalid("track not found")
            }
            if let enabled = Self.bool(arguments, "ducking") {
                document.audioTimeline.tracks[index].ducking.isEnabled = enabled
            }
            if let amount = Self.double(arguments, "ducking_amount_db") {
                document.audioTimeline.tracks[index].ducking.amountDB =
                    Float(amount)
            }
        }
        if Self.double(arguments, "playback_rate") != nil
            || Self.double(arguments, "pitch_semitones") != nil {
            var clip: TwoDAudioClip?
            if let raw = Self.string(arguments, "clip_id"),
               let id = UUID(uuidString: raw) {
                clip = document.audioTimeline.clip(id: id)?.clip
            } else {
                clip = document.audioTimeline.tracks.lazy
                    .flatMap(\.clips).first
            }
            guard var found = clip else {
                throw TwoDSceneBuilderError.invalid("clip not found")
            }
            if let rate = Self.double(arguments, "playback_rate") {
                found.playbackRate = Float(rate)
            }
            if let pitch = Self.double(arguments, "pitch_semitones") {
                found.pitchSemitones = Float(pitch)
            }
            guard found.isValid,
                  document.audioTimeline.updateClip(found) else {
                throw TwoDSceneBuilderError.invalid(
                    "playback_rate must be 0.25...4, pitch -12...12")
            }
        }
        try document.validate()
        self.document = document
        isDirty = true
        return audioDictionary(document)
    }

    private func renderPassesPlan(_ arguments: [String: Any]) throws -> [String: Any] {
        let document = try documentRequired()
        let frame = Self.int(arguments, "frame") ?? document.startFrame
        let only = Self.string(arguments, "layer") ?? Self.string(arguments, "layer_id")
        let layers = document.flattenedLayers.map(\.layer).filter {
            only == nil || $0.name == only || $0.id.uuidString == only
        }
        return ["status": "plan", "frame": frame,
                "passes": layers.map {
                    ["layer": $0.name, "layer_id": $0.id.uuidString,
                     "file": TwoDLayerPassPlan.fileName(layerName: $0.name, frame: frame)]
                }]
    }

    private mutating func setLayerMask(_ arguments: [String: Any]) throws -> [String: Any] {
        var document = try documentRequired()
        let layerName = Self.string(arguments, "layer") ?? Self.string(arguments, "layer_id")
        guard let layerName else {
            throw TwoDSceneBuilderError.invalid("layer (name or UUID) is required")
        }
        let layerID = try document.layerID(namedOrID: layerName)
        guard let index = document.layers.firstIndex(where: { $0.id == layerID })
        else { throw TwoDSceneBuilderError.invalid("layer not found") }
        if Self.bool(arguments, "clear") == true {
            document.layers[index].maskSourceLayerID = nil
            document.layers[index].maskInvert = false
        } else {
            let maskName = Self.string(arguments, "mask_layer")
                ?? Self.string(arguments, "mask_layer_id")
            guard let maskName else {
                throw TwoDSceneBuilderError.invalid("mask_layer (name or UUID) is required, or clear=true")
            }
            let maskID = try document.layerID(namedOrID: maskName)
            guard maskID != layerID else {
                throw TwoDSceneBuilderError.invalid("a layer cannot mask itself")
            }
            document.layers[index].maskSourceLayerID = maskID
            document.layers[index].maskInvert = Self.bool(arguments, "invert") ?? false
        }
        try document.validate()
        self.document = document
        isDirty = true
        return state()
    }

    // MARK: 2D shader stack

    /// Compiles custom shader code and returns what is wrong with it. The
    /// Mac app and server set this; other platforms cannot compile Metal.
    public nonisolated(unsafe) static var shaderChecker: (@Sendable (_ source: String, _ is3D: Bool) -> String?)?

    static func shaderEntryDictionary(_ entry: TwoDShaderEntry) -> [String: Any] {
        var result = shaderSettingsDictionary(entry)
        if entry.kind == .custom {
            result["source"] = entry.source
            result["texture"] = entry.texture ?? "none"
        }
        return result
    }

    private static func shaderSettingsDictionary(_ entry: TwoDShaderEntry) -> [String: Any] {
        [
            "id": entry.id.uuidString,
            "kind": entry.kind.rawValue,
            "name": entry.displayName,
            "enabled": entry.isEnabled,
            "strength": Double(entry.parameters.strength),
            "threshold": Double(entry.parameters.threshold),
            "density": Double(entry.parameters.density),
            "direction": Double(entry.parameters.direction),
            "color": [Double(entry.parameters.color.x),
                      Double(entry.parameters.color.y),
                      Double(entry.parameters.color.z),
                      Double(entry.parameters.color.w)],
        ]
    }

    static func shaderStackDictionary(_ stack: [TwoDShaderEntry]) -> [[String: Any]] {
        stack.map { shaderEntryDictionary($0) }
    }

    static func shaderStacksDictionary(_ document: TwoDAnimationDocument) -> [String: Any] {
        [
            "frame": shaderStackDictionary(document.shaders),
            "layers": document.flattenedLayers.map { entry in
                [
                    "layer": entry.layer.name,
                    "layer_id": entry.layer.id.uuidString,
                    "shaders": shaderStackDictionary(entry.layer.shaders),
                ] as [String: Any]
            },
        ]
    }

    /// Returns nil for the frame stack or the UUID of the target layer.
    private func shaderTargetLayer(
        _ arguments: [String: Any], document: TwoDAnimationDocument
    ) throws -> UUID? {
        let target = (Self.string(arguments, "target")
            ?? Self.string(arguments, "scope")
            ?? Self.string(arguments, "apply_to") ?? "frame")
            .lowercased()
            .replacingOccurrences(of: "-", with: "_")
            .replacingOccurrences(of: " ", with: "_")
        let layerRef = Self.string(arguments, "layer")
            ?? Self.string(arguments, "layer_id")
        if ["frame", "whole_frame", "whole", "document", "all"].contains(target) {
            return nil
        }
        if ["layer", "selected_layer", "selected"].contains(target) {
            guard let layerRef else {
                throw TwoDSceneBuilderError.invalid(
                    "layer (name or UUID) is required when target is layer")
            }
            return try document.layerID(namedOrID: layerRef)
        }
        if let layerRef { return try document.layerID(namedOrID: layerRef) }
        throw TwoDSceneBuilderError.invalid(
            "target must be \"frame\" or \"layer\" (with layer/layer_id)")
    }

    private static func shaderParameters(
        from arguments: [String: Any],
        base: TwoDShaderParameters,
        palette: TwoDPalette
    ) throws -> TwoDShaderParameters {
        var params = base
        var source = arguments
        if let nested = arguments["parameters"] as? [String: Any] {
            source = nested
        }
        if let raw = Self.double(source, "strength") ?? Self.double(source, "amount") {
            params.strength = Float(raw)
        }
        if let raw = Self.double(source, "threshold") ?? Self.double(source, "cutoff") {
            params.threshold = Float(raw)
        }
        if let raw = Self.double(source, "density") {
            params.density = Float(raw)
        }
        if let raw = Self.double(source, "direction") ?? Self.double(source, "angle") {
            params.direction = Float(raw)
        }
        if let colorValue = source["color"] ?? source["ink"] {
            params.color = try Self.decodeColor(colorValue, palette: palette)
        }
        guard params.isValid else {
            throw TwoDSceneBuilderError.invalid(
                "shader settings out of range (strength/threshold/density 0...1, direction -180...180 degrees, color components 0...1)")
        }
        return params
    }

    private func shaderResult(
        _ document: TwoDAnimationDocument, layerID: UUID?
    ) -> [String: Any] {
        [
            "stack": Self.shaderStackDictionary(document.shaderStack(forLayer: layerID)),
            "target": layerID == nil ? "frame" : "layer",
            "layer_id": layerID?.uuidString as Any? ?? NSNull(),
            "shaders": Self.shaderStacksDictionary(document),
        ]
    }

    /// Resolves an entry by id or 0-based index in the target stack.
    private func shaderEntryID(
        _ arguments: [String: Any], stack: [TwoDShaderEntry]
    ) throws -> UUID {
        if let raw = Self.string(arguments, "id") ?? Self.string(arguments, "shader_id") {
            guard let id = UUID(uuidString: raw),
                  stack.contains(where: { $0.id == id }) else {
                throw TwoDSceneBuilderError.invalid("shader id \"\(raw)\" is not in this stack")
            }
            return id
        }
        guard let index = Self.int(arguments, "index") else {
            throw TwoDSceneBuilderError.invalid("pass id or index to address a shader in the stack")
        }
        guard stack.indices.contains(index) else {
            throw TwoDSceneBuilderError.invalid(
                "shader index \(index) is out of range (stack has \(stack.count) entries)")
        }
        return stack[index].id
    }

    private func shadersGet(_ arguments: [String: Any]) throws -> [String: Any] {
        let document = try documentRequired()
        let target = try shaderTargetLayer(arguments, document: document)
        var result = shaderResult(document, layerID: target)
        result["available_kinds"] = TwoDShaderKind.builtIn.map { kind in
            ["kind": kind.rawValue, "name": kind.displayName,
             "summary": kind.summary,
             "defaults": Self.shaderEntryDictionary(
                TwoDShaderEntry(kind: kind))] as [String: Any]
        } + TwoDShaderTemplate.all.map { template in
            ["kind": template.id, "name": template.name, "summary": template.summary,
             "defaults": Self.shaderEntryDictionary(template.makeEntry())] as [String: Any]
        }
        result["custom_shader_reference"] = TwoDShaderTemplate.reference
        return result
    }

    static let shaderKindNames = TwoDShaderKind.builtIn.map(\.rawValue) + TwoDShaderTemplate.all.map(\.id)

    /// Applies name, source and texture. Code that does not compile is
    /// refused with the compiler's message.
    private static func setCustomShader(
        _ arguments: [String: Any], _ entry: inout TwoDShaderEntry, is3D: Bool = false
    ) throws {
        let name = Self.string(arguments, "name")
        let source = Self.string(arguments, "source")
        let texture = Self.string(arguments, "texture")
        guard name != nil || source != nil || texture != nil else { return }
        guard entry.kind == .custom else {
            throw TwoDSceneBuilderError.invalid(
                "name, source and texture are for custom shaders; \(entry.kind.rawValue) is a fixed effect")
        }
        if let name { entry.name = String(name.prefix(200)) }
        if let source {
            if let problem = TwoDShaderEntry.sourceProblem(source) ?? Self.shaderChecker?(source, is3D) {
                throw TwoDSceneBuilderError.invalid(
                    "the shader does not compile, so nothing changed: \(problem)")
            }
            entry.source = source
        }
        if let texture {
            if texture.lowercased() == "none" {
                entry.setTexture("")
            } else {
                guard let found = TextureLibrary.shared.texture(named: texture) else {
                    throw TwoDSceneBuilderError.invalid(
                        "no library texture named \"\(texture)\" (studio_list_textures lists them)")
                }
                entry.setTexture(found.id)
            }
        }
    }

    private static func newShader(_ arguments: [String: Any]) throws -> TwoDShaderEntry {
        guard let rawKind = string(arguments, "kind") ?? string(arguments, "shader") else {
            throw TwoDSceneBuilderError.invalid(
                "kind is required (\(shaderKindNames.joined(separator: ", ")))")
        }
        guard let entry = TwoDShaderTemplate.named(rawKind)?.makeEntry()
            ?? TwoDShaderKind.named(rawKind).map({ TwoDShaderEntry(kind: $0) }) else {
            throw TwoDSceneBuilderError.invalid(
                "unknown shader kind \"\(rawKind)\" (use \(shaderKindNames.joined(separator: ", ")))")
        }
        return entry
    }

    /// A 3D scene's whole stack from AI tool input. An item with the id of a
    /// current shader changes that one; the others need a kind.
    static func sceneShaders(
        from items: [[String: Any]], current: [TwoDShaderEntry]
    ) throws -> [TwoDShaderEntry] {
        let stack = try items.map { item in
            var entry: TwoDShaderEntry
            if let id = string(item, "id") {
                guard let known = current.first(where: { $0.id.uuidString == id.uppercased() }) else {
                    throw TwoDSceneBuilderError.invalid("shader id \"\(id)\" is not in this scene")
                }
                entry = known
            } else {
                entry = try newShader(item)
            }
            try setCustomShader(item, &entry, is3D: true)
            entry.parameters = try shaderParameters(
                from: item, base: entry.parameters, palette: .glassLung)
            entry.isEnabled = bool(item, "enabled") ?? entry.isEnabled
            return entry
        }
        guard TwoDShaderEntry.isValidStack(stack) else {
            throw TwoDSceneBuilderError.invalid(
                "shaders need unique ids and at most \(TwoDShaderEntry.maximumStackCount) entries")
        }
        return stack
    }

    private mutating func shaderAdd(_ arguments: [String: Any]) throws -> [String: Any] {
        var document = try documentRequired()
        var entry = try Self.newShader(arguments)
        let layerID = try shaderTargetLayer(arguments, document: document)
        try Self.setCustomShader(arguments, &entry)
        entry.parameters = try Self.shaderParameters(
            from: arguments, base: entry.parameters, palette: document.palette)
        entry.isEnabled = Self.bool(arguments, "enabled") ?? true
        guard let id = document.addShader(entry, forLayer: layerID) else {
            throw TwoDSceneBuilderError.invalid(
                "could not add shader (stack is limited to \(TwoDAnimationDocument.maximumShaderCount) entries, layer must exist)")
        }
        try document.validate()
        self.document = document
        isDirty = true
        var result = shaderResult(document, layerID: layerID)
        result["added_id"] = id.uuidString
        return result
    }

    private mutating func shaderUpdate(_ arguments: [String: Any]) throws -> [String: Any] {
        var document = try documentRequired()
        var layerID = try shaderTargetLayer(arguments, document: document)
        var stack = document.shaderStack(forLayer: layerID)
        // A layer shader id is found on its own layer when the caller does
        // not name a target and the frame stack does not hold that id.
        let explicitTarget = Self.string(arguments, "target")
            ?? Self.string(arguments, "scope")
            ?? Self.string(arguments, "apply_to")
        if layerID == nil, explicitTarget == nil,
           let raw = Self.string(arguments, "id") ?? Self.string(arguments, "shader_id"),
           let id = UUID(uuidString: raw),
           !stack.contains(where: { $0.id == id }),
           let owner = document.flattenedLayers.first(where: {
               $0.layer.shaders.contains { $0.id == id }
           }) {
            layerID = owner.layer.id
            stack = owner.layer.shaders
        }
        let id = try shaderEntryID(arguments, stack: stack)
        guard var entry = stack.first(where: { $0.id == id }) else {
            throw TwoDSceneBuilderError.invalid("shader not found")
        }
        if let enabled = Self.bool(arguments, "enabled") {
            entry.isEnabled = enabled
        }
        try Self.setCustomShader(arguments, &entry)
        entry.parameters = try Self.shaderParameters(
            from: arguments, base: entry.parameters, palette: document.palette)
        guard document.updateShader(id: id, forLayer: layerID, { $0 = entry }) else {
            throw TwoDSceneBuilderError.invalid("shader settings are invalid")
        }
        if let target = Self.int(arguments, "move_to") ?? Self.int(arguments, "index_to") {
            guard document.moveShader(id: id, toIndex: target, forLayer: layerID) else {
                throw TwoDSceneBuilderError.invalid("could not reorder shader")
            }
        }
        try document.validate()
        self.document = document
        isDirty = true
        return shaderResult(document, layerID: layerID)
    }

    private mutating func shaderRemove(_ arguments: [String: Any]) throws -> [String: Any] {
        var document = try documentRequired()
        let layerID = try shaderTargetLayer(arguments, document: document)
        let stack = document.shaderStack(forLayer: layerID)
        let id: UUID
        if Self.string(arguments, "id") == nil,
           Self.string(arguments, "shader_id") == nil,
           Self.int(arguments, "index") == nil,
           Self.bool(arguments, "clear") == true {
            guard document.setShaderStack([], forLayer: layerID) else {
                throw TwoDSceneBuilderError.invalid("could not clear shader stack")
            }
            try document.validate()
            self.document = document
            isDirty = true
            return shaderResult(document, layerID: layerID)
        }
        id = try shaderEntryID(arguments, stack: stack)
        guard document.removeShader(id: id, forLayer: layerID) else {
            throw TwoDSceneBuilderError.invalid("shader not found")
        }
        try document.validate()
        self.document = document
        isDirty = true
        return shaderResult(document, layerID: layerID)
    }

    private mutating func shadersClear(_ arguments: [String: Any]) throws -> [String: Any] {
        var document = try documentRequired()
        let layerID = try shaderTargetLayer(arguments, document: document)
        guard document.setShaderStack([], forLayer: layerID) else {
            throw TwoDSceneBuilderError.invalid("could not clear shader stack")
        }
        try document.validate()
        self.document = document
        isDirty = true
        return shaderResult(document, layerID: layerID)
    }

    // MARK: Puppet rigging (bones / IK / poses / walk / bake)
    //
    // A puppet is a bone rig built from the document's character
    // layers. Puppets, bones and IK chains are addressed by exact
    // name or UUID (`puppet`/`puppet_id`, bone name/id inside
    // `bones`, `chain`/`chain_id`); with a single puppet (or chain)
    // the reference may be omitted. Posing starts from the pose
    // evaluated at `frame` (on twos unless `on_twos: false`), keys
    // the result at that frame unless `key: false`, and bakes that
    // frame to layer keys when `bake: true`.

    func puppetIndex(
        _ arguments: [String: Any], in document: TwoDAnimationDocument
    ) throws -> Int {
        guard !document.puppets.isEmpty else {
            throw TwoDSceneBuilderError.invalid(
                "no puppet exists yet; call studio_2d_puppet_create to build one from the character layers")
        }
        guard let reference = Self.string(arguments, "puppet")
            ?? Self.string(arguments, "puppet_id") else {
            guard document.puppets.count == 1 else {
                throw TwoDSceneBuilderError.invalid(
                    "pass puppet (exact name) or puppet_id; puppets: \(document.puppets.map(\.name).joined(separator: ", "))")
            }
            return 0
        }
        if let id = UUID(uuidString: reference),
           let index = document.puppets.firstIndex(where: { $0.id == id }) {
            return index
        }
        if let index = document.puppets.firstIndex(where: { $0.name == reference }) {
            return index
        }
        let folded = document.puppets.indices.filter {
            document.puppets[$0].name.lowercased() == reference.lowercased()
        }
        if folded.count == 1 { return folded[0] }
        throw TwoDSceneBuilderError.invalid(
            "no puppet named \"\(reference)\"; puppets: \(document.puppets.map(\.name).joined(separator: ", "))")
    }

    func puppetBone(
        _ reference: String, in puppet: TwoDPuppet
    ) throws -> TwoDPuppetBone {
        if let id = UUID(uuidString: reference), let bone = puppet.bone(id: id) {
            return bone
        }
        if let bone = puppet.bones.first(where: { $0.name == reference }) {
            return bone
        }
        let folded = puppet.bones.filter {
            $0.name.lowercased() == reference.lowercased()
        }
        if folded.count == 1 { return folded[0] }
        throw TwoDSceneBuilderError.invalid(
            "no bone \"\(reference)\" on puppet \"\(puppet.name)\"; bones: \(puppet.bones.map(\.name).joined(separator: ", "))")
    }

    func puppetChain(
        _ arguments: [String: Any], in puppet: TwoDPuppet
    ) throws -> TwoDPuppetIKChain {
        guard !puppet.ikChains.isEmpty else {
            throw TwoDSceneBuilderError.invalid(
                "puppet \"\(puppet.name)\" has no IK chains; chains are wired from arm/leg layers by studio_2d_puppet_create")
        }
        guard let reference = Self.string(arguments, "chain")
            ?? Self.string(arguments, "chain_id") else {
            guard puppet.ikChains.count == 1 else {
                throw TwoDSceneBuilderError.invalid(
                    "pass chain (exact name) or chain_id; chains: \(puppet.ikChains.map(\.name).joined(separator: ", "))")
            }
            return puppet.ikChains[0]
        }
        if let id = UUID(uuidString: reference),
           let chain = puppet.ikChains.first(where: { $0.id == id }) {
            return chain
        }
        if let chain = puppet.ikChains.first(where: { $0.name == reference }) {
            return chain
        }
        let folded = puppet.ikChains.filter {
            $0.name.lowercased() == reference.lowercased()
        }
        if folded.count == 1 { return folded[0] }
        throw TwoDSceneBuilderError.invalid(
            "no IK chain \"\(reference)\" on puppet \"\(puppet.name)\"; chains: \(puppet.ikChains.map(\.name).joined(separator: ", "))")
    }

    static func puppetPoint(_ value: Any?) -> TwoDPoint? {
        guard let values = value as? [Any], values.count == 2,
              let x = (values[0] as? NSNumber)?.doubleValue,
              let y = (values[1] as? NSNumber)?.doubleValue,
              x.isFinite, y.isFinite else { return nil }
        return TwoDPoint(Float(x), Float(y))
    }

    func requirePuppetFrame(
        _ frame: Int, in document: TwoDAnimationDocument
    ) throws {
        guard (document.startFrame...document.endFrame).contains(frame) else {
            throw TwoDSceneBuilderError.invalid(
                "frame \(frame) is outside the document range \(document.startFrame)...\(document.endFrame); extend it with studio_2d_set_timing")
        }
    }

    static func puppetPoseDictionary(
        _ pose: TwoDPuppetPose, puppet: TwoDPuppet
    ) -> [String: Any] {
        [
            "name": pose.name,
            "root_offset": [Double(pose.rootOffset.x),
                            Double(pose.rootOffset.y)],
            "mouth_viseme": pose.mouthViseme as Any? ?? NSNull(),
            "blink": pose.blink,
            "brow_raise": Double(pose.browRaise),
            "head_turn": Double(pose.headTurn),
            "bones": pose.entries.map { entry in
                [
                    "bone_id": entry.boneID.uuidString,
                    "bone": puppet.bone(id: entry.boneID)?.name
                        as Any? ?? NSNull(),
                    "rotation": Double(entry.rotationDegrees),
                    "offset": [Double(entry.offset.x),
                               Double(entry.offset.y)],
                ] as [String: Any]
            },
        ]
    }

    static func puppetDictionary(
        _ puppet: TwoDPuppet, document: TwoDAnimationDocument
    ) -> [String: Any] {
        func layerName(_ id: UUID?) -> Any {
            id.flatMap { layerID in
                document.layers.first { $0.id == layerID }?.name
            } as Any? ?? NSNull()
        }
        func boneName(_ id: UUID?) -> Any {
            id.flatMap { puppet.bone(id: $0)?.name } as Any? ?? NSNull()
        }
        return [
            "id": puppet.id.uuidString,
            "name": puppet.name,
            "secondary_enabled": puppet.secondaryEnabled,
            "idle_enabled": puppet.idleEnabled,
            "bones": puppet.bones.map { bone in
                [
                    "id": bone.id.uuidString,
                    "name": bone.name,
                    "parent_id": bone.parentID?.uuidString
                        as Any? ?? NSNull(),
                    "parent": boneName(bone.parentID),
                    "layer_id": bone.layerID?.uuidString
                        as Any? ?? NSNull(),
                    "layer": layerName(bone.layerID),
                    "role": bone.role.rawValue,
                    "rest_pivot": [Double(bone.restPivot.x),
                                   Double(bone.restPivot.y)],
                    "rest_end": [Double(bone.restEnd.x),
                                 Double(bone.restEnd.y)],
                    "bend_amount": Double(bone.bendAmount),
                    "is_secondary": bone.isSecondary,
                ] as [String: Any]
            },
            "ik_chains": puppet.ikChains.map { chain in
                [
                    "id": chain.id.uuidString,
                    "name": chain.name,
                    "root_bone_id": chain.rootBoneID.uuidString,
                    "root_bone": boneName(chain.rootBoneID),
                    "mid_bone_id": chain.midBoneID.uuidString,
                    "mid_bone": boneName(chain.midBoneID),
                    "end_bone_id": chain.endBoneID.uuidString,
                    "end_bone": boneName(chain.endBoneID),
                    "pole_direction": Double(chain.poleDirection),
                ] as [String: Any]
            },
            "face_rig": [
                "mouth_switch_layer_id":
                    puppet.faceRig.mouthSwitchLayerID?.uuidString
                    as Any? ?? NSNull(),
                "mouth_switch_layer": layerName(
                    puppet.faceRig.mouthSwitchLayerID),
                "mouth_visemes": puppet.faceRig.mouthChildByViseme
                    .keys.sorted(),
                "blink_switch_layer_id":
                    puppet.faceRig.blinkSwitchLayerID?.uuidString
                    as Any? ?? NSNull(),
                "blink_switch_layer": layerName(
                    puppet.faceRig.blinkSwitchLayerID),
                "blink_states": puppet.faceRig.blinkChildByState
                    .keys.sorted(),
                "head_bone": boneName(puppet.faceRig.headBoneID),
                "brow_bone": boneName(puppet.faceRig.browBoneID),
            ] as [String: Any],
            "poses": puppet.poses.map {
                puppetPoseDictionary($0, puppet: puppet)
            },
            "pose_keys": puppet.poseKeyframes
                .sorted { $0.frame < $1.frame }
                .map { key in
                    [
                        "frame": key.frame,
                        "interpolation": key.interpolation.rawValue,
                        "pose_name": key.pose.name,
                        "root_offset": [Double(key.pose.rootOffset.x),
                                        Double(key.pose.rootOffset.y)],
                        "mouth_viseme": key.pose.mouthViseme
                            as Any? ?? NSNull(),
                        "blink": key.pose.blink,
                        "brow_raise": Double(key.pose.browRaise),
                        "head_turn": Double(key.pose.headTurn),
                    ] as [String: Any]
                },
        ]
    }

    /// studio_2d_puppet_list: every puppet with its bones, IK
    /// chains, face rig, saved poses and pose keys.
    private func puppetList() throws -> [String: Any] {
        let document = try documentRequired()
        var result: [String: Any] = [
            "count": document.puppets.count,
            "puppets": document.puppets.map {
                Self.puppetDictionary($0, document: document)
            },
        ]
        if document.puppets.isEmpty {
            result["note"] = "no puppets yet; call studio_2d_puppet_create to build one from the character layers"
        }
        return result
    }

    /// studio_2d_puppet_create: build a puppet from the document's
    /// cutout/drawing layers. Optional `name` (default "Puppet",
    /// uniquified when taken).
    private mutating func puppetCreate(
        _ arguments: [String: Any]
    ) throws -> [String: Any] {
        var document = try documentRequired()
        var name = Self.string(arguments, "name") ?? "Puppet"
        if Self.string(arguments, "name") != nil,
           document.puppets.contains(where: { $0.name == name }) {
            throw TwoDSceneBuilderError.invalid(
                "a puppet named \"\(name)\" already exists; puppet names must be unique for MCP addressing")
        }
        if document.puppets.contains(where: { $0.name == name }) {
            var suffix = 2
            while document.puppets.contains(
                where: { $0.name == "\(name) \(suffix)" }) {
                suffix += 1
            }
            name = "\(name) \(suffix)"
        }
        guard let created = document.addPuppetFromLayers(name: name) else {
            throw TwoDSceneBuilderError.invalid(
                "could not build a puppet from the layers; the document needs cutout/drawing character part layers (head, torso, arms, legs...)")
        }
        try document.validate()
        self.document = document
        isDirty = true
        let puppet = document.puppets.first { $0.id == created.id } ?? created
        return [
            "created": true,
            "puppet_id": puppet.id.uuidString,
            "name": puppet.name,
            "puppet": Self.puppetDictionary(puppet, document: document),
        ]
    }

    /// Keys `pose` on the puppet at `frame` (unless `key` is false)
    /// and bakes that single frame to layer keys when `bake` is true.
    private func keyAndMaybeBakePuppetPose(
        _ pose: TwoDPuppetPose, puppetIndex index: Int,
        frame: Int, key: Bool, bake: Bool,
        interpolation: KeyInterpolation,
        in document: inout TwoDAnimationDocument
    ) throws {
        if key {
            document.puppets[index].keyPose(
                pose, atFrame: frame, interpolation: interpolation)
        }
        if bake {
            guard document.bakePuppet(
                id: document.puppets[index].id,
                fromFrame: frame, toFrame: frame, step: 1) else {
                throw TwoDSceneBuilderError.invalid(
                    "could not bake puppet \"\(document.puppets[index].name)\" at frame \(frame)")
            }
        }
    }

    /// studio_2d_puppet_pose: set bone rotations (degrees) by bone
    /// name or id — `bones: {bone: degrees}` or
    /// `bones: [{bone, rotation, offset: [x, y]}]`, also
    /// `rotations: {bone: degrees}`, `offsets: {bone: [x, y]}` or a
    /// single `bone` + `rotation` — plus `root_offset: [x, y]`,
    /// `mouth`/`mouth_viseme` (null or "none" clears), `blink`,
    /// `brow_raise` (or `brow`), `head_turn`, and the
    /// `secondary_enabled`/`idle_enabled` flags. Starts from the
    /// saved pose named by `pose`/`from_pose`, else the pose
    /// evaluated at `frame` (default start_frame). Keys at `frame`
    /// unless `key: false`; `bake: true` (or `bake_frame: true`)
    /// also bakes that frame; `save_as` stores the result in the
    /// pose library; `interpolation` names the key easing.
    private mutating func puppetPose(
        _ arguments: [String: Any]
    ) throws -> [String: Any] {
        var document = try documentRequired()
        let index = try puppetIndex(arguments, in: document)
        var puppet = document.puppets[index]
        let frame = Self.int(arguments, "frame") ?? document.startFrame
        try requirePuppetFrame(frame, in: document)
        let onTwos = Self.bool(arguments, "on_twos") ?? true

        var pose: TwoDPuppetPose
        if let poseName = Self.string(arguments, "pose")
            ?? Self.string(arguments, "from_pose") {
            guard let saved = puppet.poses.first(
                where: { $0.name == poseName })
                ?? puppet.poses.first(
                    where: { $0.name.lowercased() == poseName.lowercased() })
            else {
                throw TwoDSceneBuilderError.invalid(
                    "no saved pose \"\(poseName)\" on puppet \"\(puppet.name)\"; poses: \(puppet.poses.map(\.name).joined(separator: ", "))")
            }
            pose = saved
        } else {
            pose = puppet.pose(atFrame: frame, onTwos: onTwos)
        }

        var edits: [(bone: TwoDPuppetBone, degrees: Double?,
                     offset: TwoDPoint?)] = []
        func collect(_ reference: String, _ value: Any) throws {
            let bone = try puppetBone(reference, in: puppet)
            if let number = value as? NSNumber {
                guard number.doubleValue.isFinite else {
                    throw TwoDSceneBuilderError.invalid(
                        "rotation for bone \"\(reference)\" must be finite degrees")
                }
                edits.append((bone, number.doubleValue, nil))
            } else if let dict = value as? [String: Any] {
                let degrees = Self.double(dict, "rotation")
                    ?? Self.double(dict, "degrees")
                    ?? Self.double(dict, "rotation_degrees")
                let offset = Self.puppetPoint(dict["offset"])
                guard degrees != nil || offset != nil else {
                    throw TwoDSceneBuilderError.invalid(
                        "bone \"\(reference)\" needs rotation (degrees) and/or offset [x, y]")
                }
                edits.append((bone, degrees, offset))
            } else {
                throw TwoDSceneBuilderError.invalid(
                    "bones entries must be degrees or {rotation, offset}; got an invalid value for \"\(reference)\"")
            }
        }
        if let bones = arguments["bones"] as? [String: Any] {
            for reference in bones.keys.sorted() {
                if let value = bones[reference] { try collect(reference, value) }
            }
        } else if let bones = arguments["bones"] as? [Any] {
            for entry in bones {
                guard let dict = entry as? [String: Any],
                      let reference = Self.string(dict, "bone")
                        ?? Self.string(dict, "name")
                        ?? Self.string(dict, "bone_id")
                        ?? Self.string(dict, "id") else {
                    throw TwoDSceneBuilderError.invalid(
                        "bones list entries need bone (name or id) plus rotation and/or offset")
                }
                try collect(reference, dict)
            }
        } else if arguments["bones"] != nil {
            throw TwoDSceneBuilderError.invalid(
                "bones must be {bone: degrees} or [{bone, rotation, offset}]")
        }
        if let rotations = arguments["rotations"] as? [String: Any] {
            for reference in rotations.keys.sorted() {
                if let value = rotations[reference] { try collect(reference, value) }
            }
        }
        if let offsets = arguments["offsets"] as? [String: Any] {
            for reference in offsets.keys.sorted() {
                guard let offset = Self.puppetPoint(offsets[reference]) else {
                    throw TwoDSceneBuilderError.invalid(
                        "offsets[\"\(reference)\"] must be [x, y] in stage pixels")
                }
                edits.append((try puppetBone(reference, in: puppet),
                              nil, offset))
            }
        }
        if let reference = Self.string(arguments, "bone") {
            guard let degrees = Self.double(arguments, "rotation")
                ?? Self.double(arguments, "degrees") else {
                throw TwoDSceneBuilderError.invalid(
                    "pass rotation (degrees) with bone, or use bones: {bone: degrees}")
            }
            edits.append((try puppetBone(reference, in: puppet),
                          degrees, Self.puppetPoint(arguments["offset"])))
        }
        for edit in edits {
            if let degrees = edit.degrees {
                pose.setRotation(Float(degrees), for: edit.bone.id)
            }
            if let offset = edit.offset {
                pose.setOffset(offset, for: edit.bone.id)
            }
        }

        if let rootOffset = Self.puppetPoint(arguments["root_offset"]) {
            pose.rootOffset = rootOffset
        } else if arguments["root_offset"] != nil {
            throw TwoDSceneBuilderError.invalid(
                "root_offset must be [x, y] in stage pixels")
        }
        if arguments["mouth"] is NSNull
            || arguments["mouth_viseme"] is NSNull {
            pose.mouthViseme = nil
        } else if let mouth = Self.string(arguments, "mouth")
            ?? Self.string(arguments, "mouth_viseme") {
            pose.mouthViseme = mouth.lowercased() == "none" ? nil : mouth
        }
        if let blink = Self.bool(arguments, "blink") {
            pose.blink = blink
        }
        if let brow = Self.double(arguments, "brow_raise")
            ?? Self.double(arguments, "brow") {
            pose.browRaise = Float(brow)
        }
        if let headTurn = Self.double(arguments, "head_turn") {
            pose.headTurn = Float(headTurn)
        }
        if let secondary = Self.bool(arguments, "secondary_enabled") {
            puppet.secondaryEnabled = secondary
        }
        if let idle = Self.bool(arguments, "idle_enabled") {
            puppet.idleEnabled = idle
        }

        var savedAs: String?
        if let name = Self.string(arguments, "save_as") {
            puppet.savePose(pose, named: name)
            savedAs = name
        }
        document.puppets[index] = puppet

        let key = Self.bool(arguments, "key") ?? true
        let bake = Self.bool(arguments, "bake")
            ?? Self.bool(arguments, "bake_frame") ?? false
        let interpolation = Self.string(arguments, "interpolation")
            .flatMap(KeyInterpolation.named) ?? .easeInOut
        try keyAndMaybeBakePuppetPose(
            pose, puppetIndex: index, frame: frame, key: key, bake: bake,
            interpolation: interpolation, in: &document)
        try document.validate()
        self.document = document
        isDirty = true
        let updated = document.puppets[index]
        return [
            "puppet_id": updated.id.uuidString,
            "puppet": updated.name,
            "frame": frame,
            "keyed": key,
            "baked": bake,
            "saved_as": savedAs as Any? ?? NSNull(),
            "interpolation": interpolation.rawValue,
            "pose": Self.puppetPoseDictionary(pose, puppet: updated),
            "pose_key_frames": updated.poseKeyframes
                .map(\.frame).sorted(),
        ]
    }

    /// studio_2d_puppet_ik: solve a two-bone IK chain toward
    /// `target: [x, y]` (or `x`/`y`) in stage pixels, starting from
    /// the pose at `frame` (default start_frame). Keys at `frame`
    /// unless `key: false`; `bake: true` also bakes that frame.
    private mutating func puppetIK(
        _ arguments: [String: Any]
    ) throws -> [String: Any] {
        var document = try documentRequired()
        let index = try puppetIndex(arguments, in: document)
        let puppet = document.puppets[index]
        let chain = try puppetChain(arguments, in: puppet)
        let target: TwoDPoint
        if let point = Self.puppetPoint(arguments["target"]) {
            target = point
        } else if let x = Self.double(arguments, "x"),
                  let y = Self.double(arguments, "y"),
                  x.isFinite, y.isFinite {
            target = TwoDPoint(Float(x), Float(y))
        } else {
            throw TwoDSceneBuilderError.invalid(
                "pass target: [x, y] in stage pixels (or x and y)")
        }
        let frame = Self.int(arguments, "frame") ?? document.startFrame
        try requirePuppetFrame(frame, in: document)
        let onTwos = Self.bool(arguments, "on_twos") ?? true
        let pose = puppet.solvingIK(
            chainID: chain.id, target: target,
            pose: puppet.pose(atFrame: frame, onTwos: onTwos))
        let key = Self.bool(arguments, "key") ?? true
        let bake = Self.bool(arguments, "bake")
            ?? Self.bool(arguments, "bake_frame") ?? false
        let interpolation = Self.string(arguments, "interpolation")
            .flatMap(KeyInterpolation.named) ?? .easeInOut
        try keyAndMaybeBakePuppetPose(
            pose, puppetIndex: index, frame: frame, key: key, bake: bake,
            interpolation: interpolation, in: &document)
        try document.validate()
        self.document = document
        isDirty = true
        let updated = document.puppets[index]
        return [
            "puppet_id": updated.id.uuidString,
            "puppet": updated.name,
            "chain_id": chain.id.uuidString,
            "chain": chain.name,
            "target": [Double(target.x), Double(target.y)],
            "frame": frame,
            "keyed": key,
            "baked": bake,
            "interpolation": interpolation.rawValue,
            "pose": Self.puppetPoseDictionary(pose, puppet: updated),
            "pose_key_frames": updated.poseKeyframes
                .map(\.frame).sorted(),
        ]
    }

    /// studio_2d_puppet_walk: generate a walk/run cycle as pose
    /// keys. `style` is "walk" (default) or "run"; `start_frame`
    /// (or `start`) defaults to start_frame; `frames` defaults to
    /// one cycle (24 walk / 16 run) and keys run through
    /// start_frame + frames. `bake: true` bakes the range with
    /// `step` (default 2, on twos).
    private mutating func puppetWalk(
        _ arguments: [String: Any]
    ) throws -> [String: Any] {
        var document = try documentRequired()
        let index = try puppetIndex(arguments, in: document)
        let styleName = (Self.string(arguments, "style") ?? "walk")
            .lowercased()
        let style: TwoDPuppetWalkStyle
        switch styleName {
        case "walk": style = .walk
        case "run": style = .run
        default:
            throw TwoDSceneBuilderError.invalid(
                "style must be \"walk\" or \"run\"")
        }
        let start = Self.int(arguments, "start_frame")
            ?? Self.int(arguments, "start") ?? document.startFrame
        let frames = Self.int(arguments, "frames") ?? style.cycleFrames
        guard frames > 0 else {
            throw TwoDSceneBuilderError.invalid("frames must be at least 1")
        }
        try requirePuppetFrame(start, in: document)
        try requirePuppetFrame(start + frames, in: document)
        document.puppets[index].generateWalk(
            startFrame: start, frames: frames, style: style)
        let bake = Self.bool(arguments, "bake") ?? false
        let step = Self.int(arguments, "step") ?? 2
        guard step >= 1 else {
            throw TwoDSceneBuilderError.invalid("step must be at least 1")
        }
        if bake {
            guard document.bakePuppet(
                id: document.puppets[index].id,
                fromFrame: start, toFrame: start + frames, step: step)
            else {
                throw TwoDSceneBuilderError.invalid(
                    "could not bake the \(styleName) cycle at frames \(start)...\(start + frames)")
            }
        }
        try document.validate()
        self.document = document
        isDirty = true
        let updated = document.puppets[index]
        return [
            "puppet_id": updated.id.uuidString,
            "puppet": updated.name,
            "style": style.rawValue,
            "start_frame": start,
            "frames": frames,
            "end_frame": start + frames,
            "baked": bake,
            "step": bake ? step as Any : NSNull() as Any,
            "pose_key_frames": updated.poseKeyframes
                .map(\.frame)
                .filter { (start...(start + frames)).contains($0) }
                .sorted(),
        ]
    }

    /// studio_2d_puppet_bake: bake pose keys to layer transform /
    /// switch keys from `from_frame` (or `from`, default start_frame)
    /// to `to_frame` (or `to`, default end_frame) every `step`
    /// frames (default 2, on twos). With `convert_to_cels: true`
    /// the range instead becomes hand-editable cels on twos.
    private mutating func puppetBake(
        _ arguments: [String: Any]
    ) throws -> [String: Any] {
        var document = try documentRequired()
        let index = try puppetIndex(arguments, in: document)
        let puppet = document.puppets[index]
        let from = Self.int(arguments, "from_frame")
            ?? Self.int(arguments, "from") ?? document.startFrame
        let to = Self.int(arguments, "to_frame")
            ?? Self.int(arguments, "to") ?? document.endFrame
        let step = Self.int(arguments, "step") ?? 2
        guard from <= to else {
            throw TwoDSceneBuilderError.invalid(
                "from_frame \(from) must not be after to_frame \(to)")
        }
        guard step >= 1 else {
            throw TwoDSceneBuilderError.invalid("step must be at least 1")
        }
        try requirePuppetFrame(from, in: document)
        try requirePuppetFrame(to, in: document)
        let convert = Self.bool(arguments, "convert_to_cels")
            ?? Self.bool(arguments, "convert") ?? false
        let done: Bool
        if convert {
            done = document.convertPuppetToCels(
                id: puppet.id, fromFrame: from, toFrame: to)
        } else {
            done = document.bakePuppet(
                id: puppet.id, fromFrame: from, toFrame: to, step: step)
        }
        guard done else {
            throw TwoDSceneBuilderError.invalid(
                "could not \(convert ? "convert puppet \"\(puppet.name)\" to cels" : "bake puppet \"\(puppet.name)\"") at frames \(from)...\(to)")
        }
        try document.validate()
        self.document = document
        isDirty = true
        let updated = document.puppets.first { $0.id == puppet.id }
            ?? puppet
        return [
            "puppet_id": puppet.id.uuidString,
            "puppet": puppet.name,
            "from_frame": from,
            "to_frame": to,
            "step": convert ? NSNull() as Any : step as Any,
            "baked": !convert,
            "converted_to_cels": convert,
            "pose_key_frames": updated.poseKeyframes
                .map(\.frame).sorted(),
        ]
    }

    // MARK: Visual feedback / references / passes / masks

    static func referenceDictionary(_ ref: ProductionReference) -> [String: Any] {
        ["id": ref.id.uuidString, "name": ref.name, "kind": ref.kind.rawValue,
         "tags": ref.tags, "lock_note": ref.lockNote,
         "file_path": ref.filePath as Any? ?? NSNull()]
    }

    private func renderPreviewPlan(_ arguments: [String: Any]) throws -> [String: Any] {
        let document = try documentRequired()
        let frames = TwoDPreviewPlan.frames(
            document: document, frame: Self.int(arguments, "frame"),
            startFrame: Self.int(arguments, "start_frame"),
            endFrame: Self.int(arguments, "end_frame"),
            every: Self.int(arguments, "every"))
        let grid = TwoDPreviewPlan.grid(
            count: frames.count, columns: Self.int(arguments, "columns"))
        return ["status": "plan", "frames": frames,
                "contact_sheet": frames.count > 1,
                "columns": grid.columns, "rows": grid.rows,
                "note": "Rendered image is returned by the live/headless media runner; this is the core plan."]
    }

    private func continuityPlan(_ arguments: [String: Any]) throws -> [String: Any] {
        let document = try documentRequired()
        let frames = TwoDPreviewPlan.frames(
            document: document, frame: nil,
            startFrame: Self.int(arguments, "start_frame"),
            endFrame: Self.int(arguments, "end_frame"),
            every: Self.int(arguments, "every") ?? 2)
        return ["status": "plan", "frames": frames,
                "checks": ["palette-drift", "luminance-flicker", "silhouette-jump",
                           "framing-jump", "background-change"],
                "note": "Image-aware analysis runs in the media runner."]
    }

    private func referencesList(_ arguments: [String: Any]) throws -> [String: Any] {
        let document = try documentRequired()
        let terms = (arguments["tags"] as? [Any])?.compactMap { $0 as? String } ?? []
        let refs = terms.isEmpty ? document.references
            : document.references.matching(terms: terms)
        return ["references": refs.map { Self.referenceDictionary($0) },
                "count": refs.count]
    }

    private mutating func referencesAdd(_ arguments: [String: Any]) throws -> [String: Any] {
        var document = try documentRequired()
        if Self.bool(arguments, "seed_glass_lung") == true {
            for ref in ProductionReference.glassLungDefaults
            where !document.references.contains(where: { $0.name == ref.name }) {
                document.references.append(ref)
            }
        } else {
            let name = try Self.requiredString(arguments, "name")
            let kind = Self.string(arguments, "kind")
                .flatMap(ProductionReferenceKind.init(rawValue:)) ?? .turnaround
            let tags = (arguments["tags"] as? [Any])?.compactMap { $0 as? String } ?? []
            var filePath = Self.string(arguments, "path")
            if let path = filePath, path.hasPrefix("/") {
                filePath = storedPath(for: URL(fileURLWithPath: path))
            }
            document.references.append(ProductionReference(
                name: name, kind: kind, tags: tags,
                lockNote: Self.string(arguments, "lock_note") ?? "",
                filePath: filePath))
        }
        try document.validate()
        self.document = document
        isDirty = true
        return ["references": document.references.map { Self.referenceDictionary($0) },
                "count": document.references.count]
    }

    // MARK: Project palette

    private mutating func setPalette(_ arguments: [String: Any]) throws -> [String: Any] {
        var document = try documentRequired()
        var palette = document.palette
        var changed = false
        if let templateName = Self.string(arguments, "template") {
            guard let template = TwoDPalette.template(named: templateName) else {
                throw TwoDSceneBuilderError.invalid(
                    "unknown palette template \"\(templateName)\"; use Glass Lung, Classic Anime or Monochrome")
            }
            palette = template
            changed = true
        }
        if let name = Self.string(arguments, "name") {
            palette.name = name
            changed = true
        }
        if let colorsValue = arguments["colors"] {
            palette.colors = try Self.decode(
                [TwoDPaletteColor].self, fromJSONObject: colorsValue, field: "colors")
            changed = true
        }
        if let colorValue = arguments["color"] {
            let color = try Self.decode(
                TwoDPaletteColor.self, fromJSONObject: colorValue, field: "color")
            if let index = palette.colors.firstIndex(where: {
                TwoDPalette.normalizedName($0.name) == TwoDPalette.normalizedName(color.name)
            }) {
                palette.colors[index] = color
            } else {
                palette.colors.append(color)
            }
            changed = true
        }
        if let removeName = Self.string(arguments, "remove_color") {
            let count = palette.colors.count
            palette.colors.removeAll {
                TwoDPalette.normalizedName($0.name) == TwoDPalette.normalizedName(removeName)
            }
            guard palette.colors.count != count else {
                throw TwoDSceneBuilderError.invalid("no palette color named \"\(removeName)\"")
            }
            changed = true
        }
        guard changed else {
            throw TwoDSceneBuilderError.invalid(
                "pass template, name, colors, color {name, hex}, or remove_color")
        }
        guard palette.isValid else {
            throw TwoDSceneBuilderError.invalid(
                "palette needs a name and 1...128 colors with unique names and #RRGGBB/#RRGGBBAA hex values")
        }
        document.palette = palette
        try document.validate()
        self.document = document
        isDirty = true
        return Self.paletteDictionary(palette)
    }

    private func auditPalette(_ document: TwoDAnimationDocument) throws -> [String: Any] {
        var counts: [String: Int] = [:]
        func include(_ color: Vec4) {
            counts[Self.rgbaHex(color), default: 0] += 1
        }
        for layer in document.layers {
            if let color = layer.fx?.color { include(color) }
            for cel in layer.cels {
                cel.strokes.forEach { include($0.color) }
                for fill in cel.fills {
                    include(fill.color)
                    if let shade = fill.shadeColor { include(shade) }
                    fill.gradient?.stops.forEach { include($0.color) }
                }
                for fill in cel.maskFills {
                    include(fill.color)
                    if let shade = fill.shadeColor { include(shade) }
                }
            }
        }
        let paletteColors = Set(document.palette.colors.map { Self.rgbaHex($0.vec4) })
        let unmatched = counts.keys.filter { !paletteColors.contains($0) }.sorted().map {
            ["hex": $0, "uses": counts[$0] ?? 0] as [String: Any]
        }
        return [
            "palette": Self.paletteDictionary(document.palette),
            "artwork_color_uses": counts.values.reduce(0, +),
            "unique_artwork_colors": counts.count,
            "unmatched_colors": unmatched,
            "unmatched_color_count": unmatched.count,
            "note": "Audit compares stored vector colors to exact palette swatches; raster image pixels are not scanned.",
        ]
    }

    private static func paletteDictionary(_ palette: TwoDPalette) -> [String: Any] {
        ["name": palette.name,
         "colors": palette.colors.map { ["name": $0.name, "hex": $0.hex] }]
    }

    private static func rgbaHex(_ color: Vec4) -> String {
        let components = [color.x, color.y, color.z, color.w].map {
            UInt8(min(max(($0 * 255).rounded(), 0), 255))
        }
        return String(format: "#%02X%02X%02X%02X",
                       components[0], components[1], components[2], components[3])
    }

    // MARK: Helpers

    func documentRequired() throws -> TwoDAnimationDocument {
        guard let document else {
            throw TwoDSceneBuilderError.invalid(
                "no 2D document is open; call studio_2d_create, studio_2d_open or studio_2d_build_scene first"
            )
        }
        return document
    }

    private func requireReplaceConfirmation(
        _ arguments: [String: Any],
        action: String
    ) throws {
        if document != nil, Self.bool(arguments, "confirm_discard") != true {
            throw TwoDSceneBuilderError.invalid(
                "\(action) will replace the current 2D document. Pass confirm_discard=true to continue."
            )
        }
    }

    /// Stores an imported image relative to the document when it lives in
    /// the same folder or in a sibling `Assets/` folder (for example
    /// `../Assets/cel.png`), so a studio folder stays portable.
    public func storedPath(for url: URL) -> String {
        guard let documentURL else { return url.path }
        let folder = documentURL.deletingLastPathComponent().standardizedFileURL
        let target = url.standardizedFileURL
        let folderPath = folder.path
        let targetPath = target.path
        if targetPath.hasPrefix(folderPath + "/") {
            return String(targetPath.dropFirst(folderPath.count + 1))
        }
        let workspaceRoot = folder.deletingLastPathComponent()
        let assetsPath = workspaceRoot.appendingPathComponent("Assets").path
        if targetPath.hasPrefix(assetsPath + "/") {
            return "../" + String(targetPath.dropFirst(workspaceRoot.path.count + 1))
        }
        return targetPath
    }

    static func string(_ arguments: [String: Any], _ key: String) -> String? {
        (arguments[key] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    static func requiredString(_ arguments: [String: Any], _ key: String) throws -> String {
        guard let value = string(arguments, key) else {
            throw TwoDSceneBuilderError.invalid("missing required string argument '\(key)'")
        }
        return value
    }

    static func bool(_ arguments: [String: Any], _ key: String) -> Bool? {
        if let value = arguments[key] as? Bool { return value }
        if let number = arguments[key] as? NSNumber { return number.boolValue }
        return nil
    }

    static func int(_ arguments: [String: Any], _ key: String) -> Int? {
        if let number = arguments[key] as? NSNumber { return number.intValue }
        if let value = arguments[key] as? Int { return value }
        return nil
    }

    static func double(_ arguments: [String: Any], _ key: String) -> Double? {
        if let number = arguments[key] as? NSNumber { return number.doubleValue }
        if let value = arguments[key] as? Double { return value }
        return nil
    }

    static func absoluteURL(_ path: String) throws -> URL {
        guard path.hasPrefix("/") else {
            throw TwoDSceneBuilderError.invalid("file paths must be absolute: \(path)")
        }
        return URL(fileURLWithPath: path).standardizedFileURL
    }

    static func decode<T: Decodable>(
        _ type: T.Type,
        fromJSONObject object: Any,
        field: String
    ) throws -> T {
        do {
            // JSONSerialization requires a top-level array/object; wrap
            // fragments (e.g. look: "glass-lung") so they decode too.
            let wrapped: Any = (object is [Any] || object is [String: Any])
                ? object : [object]
            var data = try JSONSerialization.data(withJSONObject: wrapped)
            if !(object is [Any] || object is [String: Any]) {
                data = Data(data.dropFirst().dropLast())
            }
            return try JSONDecoder().decode(type, from: data)
        } catch let error as DecodingError {
            throw TwoDSceneBuilderError.invalid(
                "\(field) could not be decoded: \(Self.describeDecodingError(error))"
            )
        } catch {
            throw TwoDSceneBuilderError.invalid(
                "\(field) could not be decoded: \(error.localizedDescription)"
            )
        }
    }

    /// Names the bad key path and reason for a decode failure so an AI
    /// caller can fix the JSON instead of seeing only "data is missing".
    private static func describeDecodingError(_ error: DecodingError) -> String {
        func path(_ codingPath: [CodingKey]) -> String {
            let keys = codingPath.map(\.stringValue)
            return keys.isEmpty ? "(root)" : keys.joined(separator: ".")
        }
        switch error {
        case .keyNotFound(let key, let context):
            return "missing key \"\(key.stringValue)\" at \(path(context.codingPath))"
        case .typeMismatch(let type, let context):
            return "wrong type (expected \(type)) at \(path(context.codingPath)): \(context.debugDescription)"
        case .valueNotFound(let type, let context):
            return "missing value (expected \(type)) at \(path(context.codingPath))"
        case .dataCorrupted(let context):
            return "\(context.debugDescription) at \(path(context.codingPath))"
        @unknown default:
            return error.localizedDescription
        }
    }

    static func decodeColor(
        _ object: Any, palette: TwoDPalette = .glassLung
    ) throws -> Vec4 {
        try decode(TwoDColorValue.self, fromJSONObject: object, field: "color")
            .vec4(palette: palette)
    }

    static func jsonObject<T: Encodable>(_ value: T) throws -> Any {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try JSONSerialization.jsonObject(with: encoder.encode(value))
    }
}
