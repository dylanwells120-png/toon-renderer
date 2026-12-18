import Foundation

// MARK: - 2D studio session (shared by headless + live MCP)
//
// All `studio_2d_*` tool logic lives here in ToonCore, operating on plain
// JSON-ready argument dictionaries, so the headless MCP executor and the
// live app bridge run identical code and the behavior is unit-tested on
// Linux. Coordinates are stage pixels, origin top-left, y down. Layers are
// addressed by exact name or UUID string. Frames are timeline frames;
// drawings on twos hold 2 frames at 24 fps.

public struct TwoDStudioSession {
    public private(set) var document: TwoDAnimationDocument?
    public private(set) var documentURL: URL?
    public private(set) var isDirty: Bool

    public init(
        document: TwoDAnimationDocument? = nil,
        documentURL: URL? = nil,
        isDirty: Bool = false
    ) {
        self.document = document
        self.documentURL = documentURL
        self.isDirty = isDirty
    }

    public static let toolNames: Set<String> = [
        "studio_2d_create", "studio_2d_get_state", "studio_2d_get_document",
        "studio_2d_open", "studio_2d_save", "studio_2d_add_layer",
        "studio_2d_draw", "studio_2d_import_raster", "studio_2d_add_mirror_lag",
        "studio_2d_set_timing", "studio_2d_export_celpack", "studio_2d_build_scene",
    ]

    /// Executes one 2D tool. Returns a JSON-ready value (dictionary, array
    /// or string) and throws with a caller-actionable message on failure.
    public mutating func execute(tool: String, arguments: [String: Any]) throws -> Any {
        switch tool {
        case "studio_2d_get_state":
            return state()
        case "studio_2d_get_document":
            let document = try documentRequired()
            return try Self.jsonObject(document)
        case "studio_2d_create":
            try create(arguments)
            return state()
        case "studio_2d_open":
            try open(arguments)
            return state()
        case "studio_2d_save":
            return try save(arguments)
        case "studio_2d_add_layer":
            return try addLayer(arguments)
        case "studio_2d_draw":
            return try draw(arguments)
        case "studio_2d_import_raster":
            return try importRaster(arguments)
        case "studio_2d_add_mirror_lag":
            return try addMirrorLag(arguments)
        case "studio_2d_set_timing":
            try setTiming(arguments)
            return state()
        case "studio_2d_export_celpack":
            return try exportCelpack(arguments)
        case "studio_2d_build_scene":
            try buildScene(arguments)
            return state()
        default:
            throw TwoDSceneBuilderError.invalid("unknown 2D studio tool: \(tool)")
        }
    }

    // MARK: State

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
                "cels": layer.cels.sorted { $0.frame < $1.frame }.map { cel in
                    [
                        "frame": cel.frame,
                        "hold_frames": document.exposureLength(
                            forLayer: layer.id, atFrame: cel.frame
                        ) ?? 1,
                        "stroke_count": cel.strokes.count,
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
        if let width = Self.int(arguments, "width") { document.width = width }
        if let height = Self.int(arguments, "height") { document.height = height }
        if let background = arguments["background_color"] {
            document.backgroundColor = try Self.decodeColor(background)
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
        try documentRequired().save(to: documentURL)
        isDirty = false
        return ["saved": documentURL.path]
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
        try documentRequired().save(to: url)
        documentURL = url
        isDirty = false
        return ["saved": url.path]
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
            throw TwoDSceneBuilderError.invalid("kind must be \"drawing\" or \"cutout\"")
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
            if Self.bool(arguments, "with_cel") ?? true {
                document.layers[index].cels = [TwoDCel(frame: document.startFrame)]
            }
        }
        try document.validate()
        self.document = document
        isDirty = true
        return ["layer_id": id.uuidString, "name": name, "kind": kind.rawValue]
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
            [TwoDShapeSpec].self, fromJSONObject: shapesValue, field: "shapes"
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
            let isLastCel = document.layers
                .first(where: { $0.id == layerID })?
                .cels.map(\.frame).max() == frame
            if isLastCel {
                // The last cel holds through the document end; a longer
                // hold grows the timeline, a shorter one cannot shrink it
                // past other layers' content.
                document.endFrame = max(document.endFrame, frame + hold - 1)
            } else if delta != 0 {
                guard document.adjustExposure(ofLayer: layerID, atFrame: frame, delta: delta) else {
                    throw TwoDSceneBuilderError.invalid(
                        "could not set hold to \(hold) frames (later cels would leave the timeline)"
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

    // MARK: Helpers

    private func documentRequired() throws -> TwoDAnimationDocument {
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
    /// the same folder, so the project folder stays portable.
    private func storedPath(for url: URL) -> String {
        guard let documentURL else { return url.path }
        let folder = documentURL.deletingLastPathComponent().path
        if url.deletingLastPathComponent().path == folder {
            return url.lastPathComponent
        }
        return url.path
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
            let data = try JSONSerialization.data(withJSONObject: object)
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw TwoDSceneBuilderError.invalid(
                "\(field) could not be decoded: \(error.localizedDescription)"
            )
        }
    }

    static func decodeColor(_ object: Any) throws -> Vec4 {
        try decode(TwoDColorValue.self, fromJSONObject: object, field: "background_color")
            .vec4()
    }

    static func jsonObject<T: Encodable>(_ value: T) throws -> Any {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try JSONSerialization.jsonObject(with: encoder.encode(value))
    }
}
