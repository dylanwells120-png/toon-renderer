import Foundation

public struct TwoDPoint: Codable, Equatable, Sendable {
    public var x: Float
    public var y: Float

    public init(_ x: Float = 0, _ y: Float = 0) {
        self.x = x
        self.y = y
    }

    public static let zero = TwoDPoint()
}

public struct TwoDStroke: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var points: [TwoDPoint]
    public var color: Vec4
    public var width: Float
    /// Per-point pen pressure 0...1, parallel to `points`. Empty when
    /// drawn with a mouse / by shapes (renderers assume full pressure,
    /// with end taper for ink and grease pencil).
    public var pressures: [Float]
    /// Brush that drew this stroke. Nil = legacy plain path stroke.
    /// When set, `width` mirrors `brush.size`.
    public var brush: TwoDBrushSettings?
    /// Optional stage-space polygon that clips this stroke (shape masking).
    public var clipPoints: [TwoDPoint]?
    /// Paint step inside the cel (see `TwoDCel.paintGroups`). Nil = the
    /// first step, which is how every older file was drawn.
    public var paintGroup: Int?

    public init(
        id: UUID = UUID(),
        points: [TwoDPoint],
        color: Vec4 = Vec4(0, 0, 0, 1),
        width: Float = 4,
        pressures: [Float] = [],
        brush: TwoDBrushSettings? = nil,
        clipPoints: [TwoDPoint]? = nil
    ) {
        self.id = id
        self.points = points
        self.color = color
        self.width = brush?.size ?? width
        self.pressures = pressures
        self.brush = brush
        self.clipPoints = clipPoints
    }

    private enum CodingKeys: String, CodingKey {
        case id, points, color, width, pressures, brush, clipPoints, paintGroup
    }

    // Custom decoding so `.toon2d` files written before brush tools
    // (no pressures/brush/clip keys) still load.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        points = try container.decode([TwoDPoint].self, forKey: .points)
        color = try container.decode(Vec4.self, forKey: .color)
        width = try container.decodeIfPresent(Float.self, forKey: .width) ?? 4
        pressures = try container.decodeIfPresent([Float].self, forKey: .pressures) ?? []
        brush = try container.decodeIfPresent(TwoDBrushSettings.self, forKey: .brush)
        clipPoints = try container.decodeIfPresent([TwoDPoint].self, forKey: .clipPoints)
        paintGroup = try container.decodeIfPresent(Int.self, forKey: .paintGroup)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(points, forKey: .points)
        try container.encode(color, forKey: .color)
        try container.encode(width, forKey: .width)
        if !pressures.isEmpty {
            try container.encode(pressures, forKey: .pressures)
        }
        try container.encodeIfPresent(brush, forKey: .brush)
        try container.encodeIfPresent(clipPoints, forKey: .clipPoints)
        try container.encodeIfPresent(paintGroup, forKey: .paintGroup)
    }

    public var isValid: Bool {
        width.isFinite && width > 0
            && (0...1).contains(color.x) && (0...1).contains(color.y)
            && (0...1).contains(color.z) && (0...1).contains(color.w)
            && points.allSatisfy { $0.x.isFinite && $0.y.isFinite }
            && (pressures.isEmpty || pressures.count == points.count)
            && pressures.allSatisfy { $0.isFinite && (0...1).contains($0) }
            && (brush?.isValid ?? true)
            && (clipPoints.map { clip in
                clip.count >= 3 && clip.allSatisfy { $0.x.isFinite && $0.y.isFinite }
            } ?? true)
    }
}

/// A raster image placed on a cel: a production sheet, a generated frame, or
/// a scanned drawing. The document stores a file reference (relative to the
/// `.toon2d` file when possible) plus placement in stage coordinates, so the
/// image itself stays an ordinary PNG/JPEG next to the project.
public struct TwoDRasterImage: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    /// Path to the image file, relative to the document or absolute.
    public var filePath: String
    /// Top-left corner in stage coordinates.
    public var position: TwoDPoint
    /// Display size in stage coordinates.
    public var size: TwoDPoint
    public var opacity: Float
    /// Sculpt mesh warp over this image (0.14.0). Nil = unwarped;
    /// absent in older files.
    public var warp: TwoDRasterWarp?

    public init(
        id: UUID = UUID(),
        filePath: String,
        position: TwoDPoint = .zero,
        size: TwoDPoint = TwoDPoint(1920, 1080),
        opacity: Float = 1,
        warp: TwoDRasterWarp? = nil
    ) {
        self.id = id
        self.filePath = filePath
        self.position = position
        self.size = size
        self.opacity = opacity
        self.warp = warp
    }

    private enum CodingKeys: String, CodingKey {
        case id, filePath, position, size, opacity, warp
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        filePath = try container.decode(String.self, forKey: .filePath)
        position = try container.decode(TwoDPoint.self, forKey: .position)
        size = try container.decode(TwoDPoint.self, forKey: .size)
        opacity = try container.decodeIfPresent(Float.self, forKey: .opacity) ?? 1
        warp = try container.decodeIfPresent(TwoDRasterWarp.self, forKey: .warp)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(filePath, forKey: .filePath)
        try container.encode(position, forKey: .position)
        try container.encode(size, forKey: .size)
        try container.encode(opacity, forKey: .opacity)
        try container.encodeIfPresent(warp, forKey: .warp)
    }

    public var isValid: Bool {
        !filePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && position.x.isFinite && position.y.isFinite
            && size.x.isFinite && size.y.isFinite && size.x > 0 && size.y > 0
            && opacity.isFinite && (0...1).contains(opacity)
            && (warp?.isValid ?? true)
    }
}

/// A drawing exposure begins at `frame` and holds until the next cel.
public struct TwoDCel: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var frame: Int
    public var strokes: [TwoDStroke]
    /// Imported raster images shown under this cel's strokes.
    public var images: [TwoDRasterImage]
    /// True filled paint regions, drawn over raster images, under strokes.
    public var fills: [TwoDFill]
    /// Flood-fill regions (bucket inside ink outlines), over images,
    /// under strokes.
    public var maskFills: [TwoDMaskFill]
    /// Baked RGBA patches (smudge results), over mask fills, under strokes.
    public var patches: [TwoDRasterPatch]
    /// Dope-sheet pose mark (key / breakdown / inbetween). Nil = unmarked.
    public var role: TwoDCelRole?

    public init(
        id: UUID = UUID(),
        frame: Int,
        strokes: [TwoDStroke] = [],
        images: [TwoDRasterImage] = [],
        fills: [TwoDFill] = [],
        maskFills: [TwoDMaskFill] = [],
        patches: [TwoDRasterPatch] = [],
        role: TwoDCelRole? = nil
    ) {
        self.id = id
        self.frame = frame
        self.strokes = strokes
        self.images = images
        self.fills = fills
        self.maskFills = maskFills
        self.patches = patches
        self.role = role
    }

    private enum CodingKeys: String, CodingKey { case id, frame, strokes, images, fills, maskFills, patches, role }

    // Custom decoding so `.toon2d` files written before raster import
    // (no `images` key) or pose marks (no `role` key) still load.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        frame = try container.decode(Int.self, forKey: .frame)
        strokes = try container.decodeIfPresent([TwoDStroke].self, forKey: .strokes) ?? []
        images = try container.decodeIfPresent([TwoDRasterImage].self, forKey: .images) ?? []
        fills = try container.decodeIfPresent([TwoDFill].self, forKey: .fills) ?? []
        maskFills = try container.decodeIfPresent([TwoDMaskFill].self, forKey: .maskFills) ?? []
        patches = try container.decodeIfPresent([TwoDRasterPatch].self, forKey: .patches) ?? []
        role = try container.decodeIfPresent(TwoDCelRole.self, forKey: .role)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(frame, forKey: .frame)
        try container.encode(strokes, forKey: .strokes)
        try container.encode(images, forKey: .images)
        try container.encode(fills, forKey: .fills)
        if !maskFills.isEmpty { try container.encode(maskFills, forKey: .maskFills) }
        if !patches.isEmpty { try container.encode(patches, forKey: .patches) }
        if let role { try container.encode(role, forKey: .role) }
    }
}

/// A layer that shows another layer's exposed cel delayed by a fixed number
/// of frames — the Glass Lung mirror rule: the reflection is the *same*
/// drawing and expression, only its timing lags. It never draws its own cels.
public struct TwoDLagFollow: Codable, Equatable, Sendable {
    public var sourceLayerID: UUID
    public var delayFrames: Int

    public init(sourceLayerID: UUID, delayFrames: Int = 3) {
        self.sourceLayerID = sourceLayerID
        self.delayFrames = delayFrames
    }

    public var isValid: Bool { (0...10_000).contains(delayFrames) }
}

public enum TwoDLayerKind: String, Codable, Sendable, CaseIterable {
    case drawing
    case cutout
    /// A Moho-style switch layer: its child layers are alternatives and
    /// only the child chosen by a switch key shows at a frame.
    case switchGroup = "switch"
    /// Procedural effects (rain, steam, flicker, glow, shadow wipe).
    /// Rendered from `fx` settings every frame; no cels of its own.
    case fx

    public var displayName: String {
        switch self {
        case .drawing: "Drawing"
        case .cutout: "Cutout"
        case .switchGroup: "Switch"
        case .fx: "FX"
        }
    }
}

/// A switch-selection key. From `frame` until the next key, the switch layer
/// shows the child layer `childLayerID` (Moho-style switch data).
public struct TwoDSwitchKeyframe: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var frame: Int
    public var childLayerID: UUID

    public init(id: UUID = UUID(), frame: Int, childLayerID: UUID) {
        self.id = id
        self.frame = frame
        self.childLayerID = childLayerID
    }
}

public struct TwoDTransform: Codable, Equatable, Sendable {
    public var position: TwoDPoint
    public var rotationDegrees: Float
    public var scale: TwoDPoint
    public var pivot: TwoDPoint

    public init(
        position: TwoDPoint = .zero,
        rotationDegrees: Float = 0,
        scale: TwoDPoint = TwoDPoint(1, 1),
        pivot: TwoDPoint = .zero
    ) {
        self.position = position
        self.rotationDegrees = rotationDegrees
        self.scale = scale
        self.pivot = pivot
    }

    public static let identity = TwoDTransform()

    public func applying(to point: TwoDPoint) -> TwoDPoint {
        let dx = (point.x - pivot.x) * scale.x
        let dy = (point.y - pivot.y) * scale.y
        let radians = rotationDegrees * .pi / 180
        return TwoDPoint(
            dx * cos(radians) - dy * sin(radians) + pivot.x + position.x,
            dx * sin(radians) + dy * cos(radians) + pivot.y + position.y
        )
    }

    public func removing(from point: TwoDPoint) -> TwoDPoint? {
        guard scale.x.isFinite, scale.y.isFinite, abs(scale.x) > 1e-6, abs(scale.y) > 1e-6 else {
            return nil
        }
        let translatedX = point.x - position.x - pivot.x
        let translatedY = point.y - position.y - pivot.y
        let radians = -rotationDegrees * .pi / 180
        let rotatedX = translatedX * cos(radians) - translatedY * sin(radians)
        let rotatedY = translatedX * sin(radians) + translatedY * cos(radians)
        return TwoDPoint(rotatedX / scale.x + pivot.x, rotatedY / scale.y + pivot.y)
    }
}

public struct TwoDTransformKeyframe: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var frame: Int
    public var interpolation: KeyInterpolation
    public var transform: TwoDTransform

    public init(
        id: UUID = UUID(),
        frame: Int,
        interpolation: KeyInterpolation = .constant,
        transform: TwoDTransform
    ) {
        self.id = id
        self.frame = frame
        self.interpolation = interpolation
        self.transform = transform
    }
}

public struct TwoDLayer: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var kind: TwoDLayerKind
    public var parentID: UUID?
    public var isVisible: Bool
    public var opacity: Float
    public var cels: [TwoDCel]
    public var transformKeyframes: [TwoDTransformKeyframe]
    /// When set, this layer mirrors the source layer's cel `delayFrames`
    /// later instead of exposing its own cels (see `TwoDLagFollow`).
    public var follow: TwoDLagFollow?
    /// Multiplane depth: 1 moves with the camera, 0.5 (background) moves
    /// half as much, 0 is locked to the frame.
    public var parallaxFactor: Float
    /// Switch-selection keys for a `.switchGroup` layer. Empty for other kinds.
    public var switchKeyframes: [TwoDSwitchKeyframe]
    /// Effect settings for an `.fx` layer. Nil for other kinds.
    public var fx: TwoDFXSettings?
    /// Mask-from-alpha: this layer only shows where the mask layer's
    /// alpha is opaque (invert flips it). The mask layer itself is
    /// not drawn. Nil = unmasked.
    public var maskSourceLayerID: UUID?
    public var maskInvert: Bool
    /// 2D shader stack applied to this layer's pixels (in order).
    public var shaders: [TwoDShaderEntry]

    public init(
        id: UUID = UUID(),
        name: String,
        kind: TwoDLayerKind,
        parentID: UUID? = nil,
        isVisible: Bool = true,
        opacity: Float = 1,
        cels: [TwoDCel] = [],
        transformKeyframes: [TwoDTransformKeyframe] = [],
        follow: TwoDLagFollow? = nil,
        parallaxFactor: Float = 1,
        switchKeyframes: [TwoDSwitchKeyframe] = [],
        fx: TwoDFXSettings? = nil,
        maskSourceLayerID: UUID? = nil,
        maskInvert: Bool = false,
        shaders: [TwoDShaderEntry] = []
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.parentID = parentID
        self.isVisible = isVisible
        self.opacity = opacity
        self.cels = cels
        self.transformKeyframes = transformKeyframes
        self.follow = follow
        self.parallaxFactor = parallaxFactor
        self.switchKeyframes = switchKeyframes
        self.fx = fx
        self.maskSourceLayerID = maskSourceLayerID
        self.maskInvert = maskInvert
        self.shaders = shaders
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, kind, parentID, isVisible, opacity, cels, transformKeyframes, follow, parallaxFactor
        case switchKeyframes, fx, maskSourceLayerID, maskInvert, shaders
    }

    // Custom decoding so `.toon2d` files written before lag-follow layers
    // (no `follow` key) still load.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        kind = try container.decode(TwoDLayerKind.self, forKey: .kind)
        parentID = try container.decodeIfPresent(UUID.self, forKey: .parentID)
        isVisible = try container.decodeIfPresent(Bool.self, forKey: .isVisible) ?? true
        opacity = try container.decodeIfPresent(Float.self, forKey: .opacity) ?? 1
        cels = try container.decodeIfPresent([TwoDCel].self, forKey: .cels) ?? []
        transformKeyframes = try container.decodeIfPresent(
            [TwoDTransformKeyframe].self, forKey: .transformKeyframes
        ) ?? []
        follow = try container.decodeIfPresent(TwoDLagFollow.self, forKey: .follow)
        parallaxFactor = try container.decodeIfPresent(Float.self, forKey: .parallaxFactor) ?? 1
        switchKeyframes = try container.decodeIfPresent(
            [TwoDSwitchKeyframe].self, forKey: .switchKeyframes
        ) ?? []
        fx = try container.decodeIfPresent(TwoDFXSettings.self, forKey: .fx)
        maskSourceLayerID = try container.decodeIfPresent(UUID.self, forKey: .maskSourceLayerID)
        maskInvert = try container.decodeIfPresent(Bool.self, forKey: .maskInvert) ?? false
        shaders = try container.decodeIfPresent([TwoDShaderEntry].self, forKey: .shaders) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(kind, forKey: .kind)
        try container.encodeIfPresent(parentID, forKey: .parentID)
        try container.encode(isVisible, forKey: .isVisible)
        try container.encode(opacity, forKey: .opacity)
        try container.encode(cels, forKey: .cels)
        try container.encode(transformKeyframes, forKey: .transformKeyframes)
        try container.encodeIfPresent(follow, forKey: .follow)
        try container.encode(parallaxFactor, forKey: .parallaxFactor)
        if !switchKeyframes.isEmpty {
            try container.encode(switchKeyframes, forKey: .switchKeyframes)
        }
        try container.encodeIfPresent(fx, forKey: .fx)
        try container.encodeIfPresent(maskSourceLayerID, forKey: .maskSourceLayerID)
        if maskInvert { try container.encode(maskInvert, forKey: .maskInvert) }
        if !shaders.isEmpty { try container.encode(shaders, forKey: .shaders) }
    }

    public func exposedCel(atFrame frame: Int) -> TwoDCel? {
        cels.filter { $0.frame <= frame }.max { $0.frame < $1.frame }
    }

    public func cel(exactlyAtFrame frame: Int) -> TwoDCel? {
        cels.first { $0.frame == frame }
    }

    public func transform(atFrame frame: Int) -> TwoDTransform {
        let keys = transformKeyframes.sorted { $0.frame < $1.frame }
        guard let first = keys.first, let last = keys.last else { return .identity }
        if frame <= first.frame { return first.transform }
        if frame >= last.frame { return last.transform }

        for index in 0..<(keys.count - 1) {
            let start = keys[index]
            let end = keys[index + 1]
            guard frame >= start.frame, frame <= end.frame else { continue }
            if frame == end.frame || end.frame == start.frame { return end.transform }
            let t = Float(frame - start.frame) / Float(end.frame - start.frame)
            let amount = start.interpolation.amount(at: t)
            return TwoDTransform(
                position: TwoDPoint(
                    start.transform.position.x + (end.transform.position.x - start.transform.position.x) * amount,
                    start.transform.position.y + (end.transform.position.y - start.transform.position.y) * amount
                ),
                rotationDegrees: start.transform.rotationDegrees
                    + (end.transform.rotationDegrees - start.transform.rotationDegrees) * amount,
                scale: TwoDPoint(
                    start.transform.scale.x + (end.transform.scale.x - start.transform.scale.x) * amount,
                    start.transform.scale.y + (end.transform.scale.y - start.transform.scale.y) * amount
                ),
                pivot: TwoDPoint(
                    start.transform.pivot.x + (end.transform.pivot.x - start.transform.pivot.x) * amount,
                    start.transform.pivot.y + (end.transform.pivot.y - start.transform.pivot.y) * amount
                )
            )
        }
        return last.transform
    }
}

public enum TwoDAnimationDocumentError: Error, Equatable, LocalizedError {
    case invalidDocument(String)
    case readFailed(String)
    case writeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidDocument(let reason): "Invalid 2D animation document: \(reason)"
        case .readFailed(let reason): "Could not read 2D animation document: \(reason)"
        case .writeFailed(let reason): "Could not write 2D animation document: \(reason)"
        }
    }
}

/// A standalone 2D stage. Drawing layers hold hand-drawn cels; cutout layers
/// use the same artwork data with hierarchical transform keyframes.
public struct TwoDAnimationDocument: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    public static let maximumFrame = 10_000_000

    public var version: Int
    public var name: String
    public var width: Int
    public var height: Int
    public var fps: Double
    public var startFrame: Int
    public var endFrame: Int
    public var backgroundColor: Vec4
    /// Project-scoped swatches and named color roles for new artwork.
    /// Existing strokes/fills store resolved RGBA values and are unchanged.
    public var palette: TwoDPalette
    public var layers: [TwoDLayer]
    /// Camera move (push-ins/pans). Empty = full stage.
    public var cameraKeyframes: [TwoDCameraKeyframe]
    /// Film finish (grain/weave/halation/vignette/grade).
    public var look: TwoDFilmLook
    /// Whole-frame 2D shader stack (outline, cel posterize, bloom, ...).
    public var shaders: [TwoDShaderEntry]
    /// Optional paper texture drawn over the stage (off by default).
    public var paper: TwoDPaperTexture
    /// Legacy single soundtrack path (pre-0.22). Kept as a mirror of
    /// the first Music-track clip so older builds still play sound;
    /// setting it migrates the file onto the Music track. New code
    /// should edit `audioTimeline` instead.
    public var audioFilePath: String? {
        didSet {
            guard let path = audioFilePath, !path.isEmpty,
                  !audioTimeline.tracks.contains(where: { track in
                      track.clips.contains { $0.path == path }
                  }) else { return }
            audioTimeline.setLegacySoundtrack(
                path: path, startFrame: startFrame,
                durationFrames: max(endFrame - startFrame + 1, 1))
        }
    }
    /// Multi-track audio timeline (Dialogue/Music/SFX/Ambience +
    /// custom tracks, clips, markers, master). See TwoDAudio.swift.
    public var audioTimeline: TwoDAudioTimeline
    /// Production reference library (turnarounds, expressions, poses,
    /// costume/environment locks) auto-included in Copilot packages.
    public var references: [ProductionReference]
    /// 2D puppets: bone rigs bound to cutout layers (0.37.0).
    public var puppets: [TwoDPuppet]
    /// Reusable drawn parts placed by studio_2d_draw (see TwoDSymbols.swift).
    public var symbols: [TwoDSymbol] = []

    public init(
        version: Int = TwoDAnimationDocument.currentVersion,
        name: String = "Untitled 2D Animation",
        width: Int = 1920,
        height: Int = 1080,
        fps: Double = 24,
        startFrame: Int = 0,
        endFrame: Int = 47,
        backgroundColor: Vec4 = Vec4(1, 1, 1, 1),
        layers: [TwoDLayer] = [],
        cameraKeyframes: [TwoDCameraKeyframe] = [],
        look: TwoDFilmLook = .none,
        shaders: [TwoDShaderEntry] = [],
        paper: TwoDPaperTexture = .none,
        audioFilePath: String? = nil,
        audioTimeline: TwoDAudioTimeline? = nil,
        palette: TwoDPalette = .glassLung,
        references: [ProductionReference] = [],
        puppets: [TwoDPuppet] = []
    ) {
        self.version = version
        self.name = name
        self.width = width
        self.height = height
        self.fps = fps
        self.startFrame = startFrame
        self.endFrame = endFrame
        self.backgroundColor = backgroundColor
        self.palette = palette
        self.layers = layers
        self.cameraKeyframes = cameraKeyframes
        self.look = look
        self.shaders = shaders
        self.paper = paper
        self.audioFilePath = audioFilePath
        if let audioTimeline {
            self.audioTimeline = audioTimeline
        } else if let audioFilePath, !audioFilePath.isEmpty {
            self.audioTimeline = TwoDAudioTimeline.migrated(
                legacyPath: audioFilePath,
                startFrame: startFrame, endFrame: endFrame)
        } else {
            self.audioTimeline = .standard
        }
        self.references = references
        self.puppets = puppets
    }

    private enum CodingKeys: String, CodingKey {
        case version, name, width, height, fps, startFrame, endFrame
        case backgroundColor, palette, layers, cameraKeyframes, look, shaders, paper, audioFilePath
        case audioTimeline, references, puppets, symbols
    }

    // Custom decoding so `.toon2d` files written before camera/look
    // (no cameraKeyframes/look keys) still load.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(Int.self, forKey: .version)
        name = try container.decode(String.self, forKey: .name)
        width = try container.decode(Int.self, forKey: .width)
        height = try container.decode(Int.self, forKey: .height)
        fps = try container.decode(Double.self, forKey: .fps)
        startFrame = try container.decode(Int.self, forKey: .startFrame)
        endFrame = try container.decode(Int.self, forKey: .endFrame)
        backgroundColor = try container.decode(Vec4.self, forKey: .backgroundColor)
        palette = try container.decodeIfPresent(TwoDPalette.self, forKey: .palette) ?? .glassLung
        layers = try container.decodeIfPresent([TwoDLayer].self, forKey: .layers) ?? []
        cameraKeyframes = try container.decodeIfPresent(
            [TwoDCameraKeyframe].self, forKey: .cameraKeyframes
        ) ?? []
        look = try container.decodeIfPresent(TwoDFilmLook.self, forKey: .look) ?? .none
        shaders = try container.decodeIfPresent([TwoDShaderEntry].self, forKey: .shaders) ?? []
        paper = try container.decodeIfPresent(TwoDPaperTexture.self, forKey: .paper) ?? .none
        audioFilePath = try container.decodeIfPresent(String.self, forKey: .audioFilePath)
        if let timeline = try container.decodeIfPresent(
            TwoDAudioTimeline.self, forKey: .audioTimeline) {
            audioTimeline = timeline
        } else if let audioFilePath, !audioFilePath.isEmpty {
            // Pre-0.22 file: the single soundtrack becomes a Music clip.
            audioTimeline = TwoDAudioTimeline.migrated(
                legacyPath: audioFilePath,
                startFrame: startFrame, endFrame: endFrame)
        } else {
            audioTimeline = .standard
        }
        references = try container.decodeIfPresent(
            [ProductionReference].self, forKey: .references) ?? []
        puppets = try container.decodeIfPresent(
            [TwoDPuppet].self, forKey: .puppets) ?? []
        symbols = try container.decodeIfPresent(
            [TwoDSymbol].self, forKey: .symbols) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(version, forKey: .version)
        try container.encode(name, forKey: .name)
        try container.encode(width, forKey: .width)
        try container.encode(height, forKey: .height)
        try container.encode(fps, forKey: .fps)
        try container.encode(startFrame, forKey: .startFrame)
        try container.encode(endFrame, forKey: .endFrame)
        try container.encode(backgroundColor, forKey: .backgroundColor)
        try container.encode(palette, forKey: .palette)
        try container.encode(layers, forKey: .layers)
        try container.encode(cameraKeyframes, forKey: .cameraKeyframes)
        try container.encode(look, forKey: .look)
        if !shaders.isEmpty { try container.encode(shaders, forKey: .shaders) }
        if paper.isEnabled {
            try container.encode(paper, forKey: .paper)
        }
        // Legacy mirror for older builds: first Music clip (or first
        // clip of any track). Nil when the timeline is empty, so
        // deleting every clip really silences the scene everywhere.
        try container.encodeIfPresent(
            audioTimeline.legacySoundtrackPath, forKey: .audioFilePath)
        try container.encode(audioTimeline, forKey: .audioTimeline)
        if !references.isEmpty {
            try container.encode(references, forKey: .references)
        }
        if !puppets.isEmpty {
            try container.encode(puppets, forKey: .puppets)
        }
        if !symbols.isEmpty {
            try container.encode(symbols, forKey: .symbols)
        }
    }

    /// A starter document for traditional cel animation: a 1920×1080, 24 fps,
    /// 48-frame stage with Background and Character drawing layers and a cel
    /// on the first frame of each layer.
    public static func celAnimationTemplate(
        name: String = "Untitled 2D Animation"
    ) -> TwoDAnimationDocument {
        var document = TwoDAnimationDocument(name: name)
        let firstFrame = document.startFrame
        document.layers = [
            TwoDLayer(name: "Background", kind: .drawing, cels: [TwoDCel(frame: firstFrame)]),
            TwoDLayer(name: "Character", kind: .drawing, cels: [TwoDCel(frame: firstFrame)]),
        ]
        return document
    }

    /// Updates frame rate and frame range together. Fails without changing the
    /// document when a value is invalid or a cel or key would fall outside
    /// the new range.
    @discardableResult
    public mutating func setTiming(fps: Double, startFrame: Int, endFrame: Int) -> Bool {
        guard fps.isFinite, fps > 0, fps <= 120,
              startFrame >= 0, endFrame >= startFrame,
              endFrame <= Self.maximumFrame,
              endFrame - startFrame <= 1_000_000 else {
            return false
        }
        let range = startFrame...endFrame
        guard audioTimeline.markers.allSatisfy({ range.contains($0.frame) }),
              cameraKeyframes.allSatisfy({ range.contains($0.frame) }),
              layers.allSatisfy({ layer in
            layer.cels.allSatisfy { range.contains($0.frame) }
                && layer.transformKeyframes.allSatisfy { range.contains($0.frame) }
                && layer.switchKeyframes.allSatisfy { range.contains($0.frame) }
                && (layer.fx?.amountKeyframes.allSatisfy { range.contains($0.frame) } ?? true)
                && (layer.fx?.positionKeyframes.allSatisfy { range.contains($0.frame) } ?? true)
        }) else {
            return false
        }
        self.fps = fps
        self.startFrame = startFrame
        self.endFrame = endFrame
        return true
    }

    public mutating func addLayer(
        name: String,
        kind: TwoDLayerKind,
        parentID: UUID? = nil
    ) -> UUID? {
        guard parentID == nil || layers.contains(where: { $0.id == parentID }) else { return nil }
        let layer = TwoDLayer(name: name, kind: kind, parentID: parentID)
        layers.append(layer)
        return layer.id
    }

    @discardableResult
    public mutating func removeLeafLayer(_ id: UUID) -> Bool {
        guard let index = layers.firstIndex(where: { $0.id == id }),
              !layers.contains(where: { $0.parentID == id }),
              !layers.contains(where: { $0.follow?.sourceLayerID == id }) else {
            return false
        }
        layers.remove(at: index)
        // Switch keys that pointed at the removed child fall back to the
        // first remaining child.
        for layerIndex in layers.indices {
            layers[layerIndex].switchKeyframes.removeAll { $0.childLayerID == id }
            if layers[layerIndex].maskSourceLayerID == id {
                layers[layerIndex].maskSourceLayerID = nil
                layers[layerIndex].maskInvert = false
            }
        }
        // Puppets keep their bones but stop driving the removed layer.
        for index in puppets.indices {
            for boneIndex in puppets[index].bones.indices
            where puppets[index].bones[boneIndex].layerID == id {
                puppets[index].bones[boneIndex].layerID = nil
            }
            if puppets[index].faceRig.mouthSwitchLayerID == id {
                puppets[index].faceRig.mouthSwitchLayerID = nil
            }
            if puppets[index].faceRig.blinkSwitchLayerID == id {
                puppets[index].faceRig.blinkSwitchLayerID = nil
            }
            puppets[index].faceRig.mouthChildByViseme =
                puppets[index].faceRig.mouthChildByViseme.filter { $0.value != id }
            puppets[index].faceRig.blinkChildByState =
                puppets[index].faceRig.blinkChildByState.filter { $0.value != id }
        }
        return true
    }

    // MARK: Switch layers (Moho-style alternatives)

    /// Adds a switch layer with child drawing alternatives, in order. The
    /// first alternative shows by default until a switch key picks another.
    /// Each child starts with a blank cel at the document start frame.
    @discardableResult
    public mutating func addSwitchLayer(
        name: String,
        alternativeNames: [String]
    ) -> UUID? {
        guard !alternativeNames.isEmpty,
              alternativeNames.allSatisfy({
                  !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
              }) else { return nil }
        let group = TwoDLayer(name: name, kind: .switchGroup)
        layers.append(group)
        for alternative in alternativeNames {
            layers.append(TwoDLayer(
                name: alternative,
                kind: .drawing,
                parentID: group.id,
                cels: [TwoDCel(frame: startFrame)]
            ))
        }
        return group.id
    }

    /// Direct child layers of a switch layer, in document order.
    public func switchChildren(of id: UUID) -> [TwoDLayer] {
        layers.filter { $0.parentID == id }
    }

    /// The child layer a switch layer shows at `frame`: the last switch key
    /// at or before the frame, else the first child.
    public func switchChildID(forSwitch id: UUID, atFrame frame: Int) -> UUID? {
        guard let layer = layers.first(where: { $0.id == id }),
              layer.kind == .switchGroup else { return nil }
        let children = layers.filter { $0.parentID == id }
        guard let firstChild = children.first else { return nil }
        let childIDs = Set(children.map(\.id))
        let key = layer.switchKeyframes
            .filter { $0.frame <= frame && childIDs.contains($0.childLayerID) }
            .max { $0.frame < $1.frame }
        return key?.childLayerID ?? firstChild.id
    }

    /// Keys the switch layer to show `childLayerID` from `frame`. Replaces a
    /// key already on that frame. Fails for non-switch layers, frames outside
    /// the document, and layers that are not direct children of the switch.
    @discardableResult
    public mutating func setSwitchKey(
        frame: Int,
        childLayerID: UUID,
        forSwitch id: UUID
    ) -> Bool {
        guard (startFrame...endFrame).contains(frame),
              let index = layers.firstIndex(where: { $0.id == id }),
              layers[index].kind == .switchGroup,
              layers.contains(where: { $0.id == childLayerID && $0.parentID == id }) else {
            return false
        }
        let key = TwoDSwitchKeyframe(frame: frame, childLayerID: childLayerID)
        if let keyIndex = layers[index].switchKeyframes.firstIndex(where: { $0.frame == frame }) {
            layers[index].switchKeyframes[keyIndex] = key
        } else {
            layers[index].switchKeyframes.append(key)
            layers[index].switchKeyframes.sort { $0.frame < $1.frame }
        }
        return true
    }

    @discardableResult
    public mutating func removeSwitchKey(forSwitch id: UUID, atFrame frame: Int) -> Bool {
        guard let index = layers.firstIndex(where: { $0.id == id }) else { return false }
        let before = layers[index].switchKeyframes.count
        layers[index].switchKeyframes.removeAll { $0.frame == frame }
        return layers[index].switchKeyframes.count != before
    }

    /// Replaces the whole switch track. All keys must be in range, unique by
    /// frame, and point at direct children of the switch layer.
    @discardableResult
    public mutating func replaceSwitchKeys(
        _ keys: [TwoDSwitchKeyframe],
        forSwitch id: UUID
    ) -> Bool {
        guard let index = layers.firstIndex(where: { $0.id == id }),
              layers[index].kind == .switchGroup else { return false }
        let childIDs = Set(layers.filter { $0.parentID == id }.map(\.id))
        let range = startFrame...endFrame
        guard keys.allSatisfy({ range.contains($0.frame) && childIDs.contains($0.childLayerID) }),
              Set(keys.map(\.frame)).count == keys.count else { return false }
        layers[index].switchKeyframes = keys.sorted { $0.frame < $1.frame }
        return true
    }

    /// Clears the switch track so the first child shows again.
    @discardableResult
    public mutating func clearSwitchKeys(forSwitch id: UUID) -> Bool {
        guard let index = layers.firstIndex(where: { $0.id == id }),
              layers[index].kind == .switchGroup else { return false }
        layers[index].switchKeyframes.removeAll()
        return true
    }

    /// Whether a layer is shown at `frame`: it must be visible itself, every
    /// parent must be visible, and when a parent is a switch layer the layer
    /// must be the child selected at that frame.
    public func isLayerVisible(_ id: UUID, atFrame frame: Int) -> Bool {
        var currentID: UUID? = id
        var visited = Set<UUID>()
        while let current = currentID {
            guard visited.insert(current).inserted,
                  let layer = layers.first(where: { $0.id == current }),
                  layer.isVisible else { return false }
            guard let parentID = layer.parentID else { return true }
            if let parent = layers.first(where: { $0.id == parentID }),
               parent.kind == .switchGroup,
               switchChildID(forSwitch: parentID, atFrame: frame) != current {
                return false
            }
            currentID = parentID
        }
        return false
    }

    public mutating func setCel(_ cel: TwoDCel, forLayer id: UUID) -> Bool {
        guard (startFrame...endFrame).contains(cel.frame),
              let layerIndex = layers.firstIndex(where: { $0.id == id }),
              layers[layerIndex].kind != .switchGroup,
              layers[layerIndex].kind != .fx,
              layers[layerIndex].follow == nil,
              cel.strokes.allSatisfy(\.isValid),
              cel.images.allSatisfy(\.isValid),
              cel.fills.allSatisfy(\.isValid),
              cel.maskFills.allSatisfy(\.isValid),
              cel.patches.allSatisfy(\.isValid) else {
            return false
        }
        if let index = layers[layerIndex].cels.firstIndex(where: { $0.frame == cel.frame }) {
            layers[layerIndex].cels[index] = cel
        } else {
            layers[layerIndex].cels.append(cel)
        }
        layers[layerIndex].cels.sort { $0.frame < $1.frame }
        return true
    }

    public mutating func appendStroke(
        _ stroke: TwoDStroke,
        toLayer id: UUID,
        atFrame frame: Int
    ) -> Bool {
        guard stroke.isValid, (startFrame...endFrame).contains(frame),
              let layerIndex = layers.firstIndex(where: { $0.id == id }),
              layers[layerIndex].kind != .switchGroup,
              layers[layerIndex].kind != .fx,
              layers[layerIndex].follow == nil else {
            return false
        }
        if let celIndex = layers[layerIndex].cels.firstIndex(where: { $0.frame == frame }) {
            // A new line goes on top of everything already drawn.
            var stroke = stroke
            stroke.paintGroup = layers[layerIndex].cels[celIndex].topPaintGroup
            layers[layerIndex].cels[celIndex].strokes.append(stroke)
        } else {
            layers[layerIndex].cels.append(TwoDCel(frame: frame, strokes: [stroke]))
            layers[layerIndex].cels.sort { $0.frame < $1.frame }
        }
        return true
    }

    /// Paint bucket on the cel exposed at `frame` (creating a cel there
    /// when the layer has none at that exact frame). See
    /// `TwoDCel.bucketFill`.
    @discardableResult
    public mutating func bucketFill(
        at point: TwoDPoint, color: Vec4,
        onLayer id: UUID, atFrame frame: Int
    ) -> TwoDCel.BucketResult? {
        guard (startFrame...endFrame).contains(frame),
              let layerIndex = layers.firstIndex(where: { $0.id == id }),
              layers[layerIndex].kind != .switchGroup,
              layers[layerIndex].kind != .fx,
              layers[layerIndex].follow == nil
        else { return nil }
        if !layers[layerIndex].cels.contains(where: { $0.frame == frame }) {
            // Start from the exposed drawing so bucketing a held cel
            // does not blank the artwork.
            let exposed = layers[layerIndex].exposedCel(atFrame: frame)
            layers[layerIndex].cels.append(TwoDCel(
                frame: frame,
                strokes: exposed?.strokes ?? [],
                images: exposed?.images ?? [],
                fills: exposed?.fills ?? [],
                maskFills: exposed?.maskFills ?? [],
                patches: exposed?.patches ?? []))
            layers[layerIndex].cels.sort { $0.frame < $1.frame }
        }
        guard let celIndex = layers[layerIndex].cels.firstIndex(
            where: { $0.frame == frame }) else { return nil }
        return layers[layerIndex].cels[celIndex].bucketFill(
            at: point, color: color, stageWidth: width, stageHeight: height)
    }

    /// Whole-stroke erase on the cel at `frame`. Returns items removed,
    /// or nil when there is no cel at that exact frame.
    @discardableResult
    public mutating func eraseItems(
        intersecting eraser: TwoDStroke, onLayer id: UUID, atFrame frame: Int
    ) -> Int? {
        guard let layerIndex = layers.firstIndex(where: { $0.id == id }),
              let celIndex = layers[layerIndex].cels.firstIndex(
                where: { $0.frame == frame }) else { return nil }
        return layers[layerIndex].cels[celIndex].eraseItems(intersecting: eraser)
    }

    /// Eyedropper on the cel exposed at `frame`; falls back to the
    /// document background color.
    public func colorAt(
        _ point: TwoDPoint, onLayer id: UUID, atFrame frame: Int
    ) -> Vec4 {
        guard let layer = layers.first(where: { $0.id == id }),
              let cel = layer.exposedCel(atFrame: frame),
              let color = cel.colorAt(point) else {
            return backgroundColor
        }
        return color
    }

    /// Number of frames the drawing exposed at `frame` stays on screen. The
    /// last drawing holds through the end of the document.
    public func exposureLength(forLayer id: UUID, atFrame frame: Int) -> Int? {
        guard let layer = layers.first(where: { $0.id == id }),
              let exposed = layer.exposedCel(atFrame: frame) else {
            return nil
        }
        if let nextFrame = layer.cels
            .map(\.frame)
            .filter({ $0 > exposed.frame })
            .min() {
            return nextFrame - exposed.frame
        }
        return endFrame - exposed.frame + 1
    }

    @discardableResult
    public mutating func removeCel(forLayer id: UUID, atFrame frame: Int) -> Bool {
        guard let layerIndex = layers.firstIndex(where: { $0.id == id }),
              let celIndex = layers[layerIndex].cels.firstIndex(where: { $0.frame == frame }) else {
            return false
        }
        layers[layerIndex].cels.remove(at: celIndex)
        return true
    }

    /// Copies the cel at `sourceFrame` to `targetFrame`. Fails when the source
    /// cel is missing, the target frame already starts a cel, or the target
    /// frame is outside the document range.
    @discardableResult
    public mutating func duplicateCel(
        forLayer id: UUID,
        fromFrame sourceFrame: Int,
        toFrame targetFrame: Int
    ) -> Bool {
        guard (startFrame...endFrame).contains(targetFrame),
              let layerIndex = layers.firstIndex(where: { $0.id == id }),
              let source = layers[layerIndex].cels.first(where: { $0.frame == sourceFrame }),
              !layers[layerIndex].cels.contains(where: { $0.frame == targetFrame }) else {
            return false
        }
        layers[layerIndex].cels.append(
            TwoDCel(frame: targetFrame, strokes: source.strokes, images: source.images, fills: source.fills, maskFills: source.maskFills, patches: source.patches, role: source.role)
        )
        layers[layerIndex].cels.sort { $0.frame < $1.frame }
        return true
    }

    /// Changes how long the cel at `frame` holds. For a drawing followed by
    /// another cel, the next cel and every later cel on the layer move by
    /// `delta` frames. For the last drawing on the layer, the document end
    /// frame changes by `delta` so the hold still runs through the end. The
    /// hold must stay at least one frame and no cel may leave the document
    /// range.
    @discardableResult
    public mutating func adjustExposure(
        ofLayer id: UUID,
        atFrame frame: Int,
        delta: Int
    ) -> Bool {
        guard delta != 0, let layerIndex = layers.firstIndex(where: { $0.id == id }) else {
            return false
        }
        layers[layerIndex].cels.sort { $0.frame < $1.frame }
        let cels = layers[layerIndex].cels
        guard let celIndex = cels.firstIndex(where: { $0.frame == frame }) else {
            return false
        }
        if celIndex + 1 == cels.count {
            if delta < 0 {
                let maxContentFrame = layers.reduce(startFrame) { current, layer in
                    let celMax = layer.cels.map(\.frame).max() ?? current
                    let keyMax = layer.transformKeyframes.map(\.frame).max() ?? current
                    let switchMax = layer.switchKeyframes.map(\.frame).max() ?? current
                    let amountMax = layer.fx?.amountKeyframes.map(\.frame).max() ?? startFrame
                    let positionMax = layer.fx?.positionKeyframes.map(\.frame).max() ?? startFrame
                    return max(current, celMax, keyMax, switchMax, amountMax, positionMax)
                }
                let maxFrame = max(
                    maxContentFrame,
                    cameraKeyframes.map(\.frame).max() ?? startFrame,
                    audioTimeline.markers.map(\.frame).max() ?? startFrame
                )
                guard delta > -(endFrame - frame + 1),
                      endFrame + delta >= maxFrame else { return false }
            } else {
                guard delta <= min(
                    1_000_000 - (endFrame - startFrame),
                    Self.maximumFrame - endFrame
                ) else { return false }
            }
            endFrame += delta
            return true
        }
        let exposure = cels[celIndex + 1].frame - frame
        guard let lastFrame = cels.last?.frame else { return false }
        if delta < 0 {
            guard delta > -exposure else { return false }
        } else {
            guard delta <= endFrame - lastFrame else { return false }
        }
        for index in (celIndex + 1)..<cels.count {
            layers[layerIndex].cels[index].frame += delta
        }
        return true
    }

    public mutating func setTransformKey(
        _ transform: TwoDTransform,
        forLayer id: UUID,
        atFrame frame: Int,
        interpolation: KeyInterpolation = .constant
    ) -> Bool {
        guard (startFrame...endFrame).contains(frame),
              let layerIndex = layers.firstIndex(where: { $0.id == id }),
              Self.isValid(transform) else {
            return false
        }
        let key = TwoDTransformKeyframe(frame: frame, interpolation: interpolation, transform: transform)
        if let keyIndex = layers[layerIndex].transformKeyframes.firstIndex(where: { $0.frame == frame }) {
            layers[layerIndex].transformKeyframes[keyIndex] = key
        } else {
            layers[layerIndex].transformKeyframes.append(key)
        }
        layers[layerIndex].transformKeyframes.sort { $0.frame < $1.frame }
        return true
    }

    public func worldPoint(
        _ point: TwoDPoint,
        onLayer id: UUID,
        atFrame frame: Int
    ) -> TwoDPoint? {
        guard let layer = layers.first(where: { $0.id == id }) else { return nil }
        let transformed = layer.transform(atFrame: frame).applying(to: point)
        guard let parentID = layer.parentID else { return transformed }
        return worldPoint(transformed, onLayer: parentID, atFrame: frame)
    }

    public func localPoint(
        _ point: TwoDPoint,
        fromLayer id: UUID,
        atFrame frame: Int
    ) -> TwoDPoint? {
        guard let layer = layers.first(where: { $0.id == id }) else { return nil }
        let parentSpacePoint: TwoDPoint
        if let parentID = layer.parentID {
            guard let parentPoint = localPoint(point, fromLayer: parentID, atFrame: frame) else { return nil }
            parentSpacePoint = parentPoint
        } else {
            parentSpacePoint = point
        }
        return layer.transform(atFrame: frame).removing(from: parentSpacePoint)
    }

    public var flattenedLayers: [(layer: TwoDLayer, depth: Int)] {
        var result: [(layer: TwoDLayer, depth: Int)] = []
        var visited = Set<UUID>()
        func appendChildren(of parentID: UUID?, depth: Int) {
            for layer in layers where layer.parentID == parentID && !visited.contains(layer.id) {
                visited.insert(layer.id)
                result.append((layer, depth))
                appendChildren(of: layer.id, depth: depth + 1)
            }
        }
        appendChildren(of: nil, depth: 0)
        for layer in layers where !visited.contains(layer.id) {
            result.append((layer, 0))
        }
        return result
    }

    public func validate() throws {
        guard version == Self.currentVersion else {
            throw TwoDAnimationDocumentError.invalidDocument("unsupported version \(version)")
        }
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw TwoDAnimationDocumentError.invalidDocument("name cannot be empty")
        }
        guard (1...16_384).contains(width), (1...16_384).contains(height) else {
            throw TwoDAnimationDocumentError.invalidDocument("canvas dimensions must be between 1 and 16384")
        }
        guard fps.isFinite, fps > 0, fps <= 120 else {
            throw TwoDAnimationDocumentError.invalidDocument("fps must be greater than 0 and no greater than 120")
        }
        guard startFrame >= 0, endFrame >= startFrame,
              endFrame <= Self.maximumFrame,
              endFrame - startFrame <= 1_000_000 else {
            throw TwoDAnimationDocumentError.invalidDocument("frame range is invalid")
        }
        guard (0...1).contains(backgroundColor.x), (0...1).contains(backgroundColor.y),
              (0...1).contains(backgroundColor.z), (0...1).contains(backgroundColor.w) else {
            throw TwoDAnimationDocumentError.invalidDocument("background color components must be between 0 and 1")
        }
        guard palette.isValid else {
            throw TwoDAnimationDocumentError.invalidDocument("project palette is invalid")
        }
        guard look.isValid else {
            throw TwoDAnimationDocumentError.invalidDocument("film look settings are invalid")
        }
        guard shaders.count <= Self.maximumShaderCount,
              shaders.allSatisfy(\.isValid),
              Set(shaders.map(\.id)).count == shaders.count else {
            throw TwoDAnimationDocumentError.invalidDocument(
                "frame shader stack is invalid (max \(Self.maximumShaderCount), valid ranges, unique ids)")
        }
        guard paper.isValid else {
            throw TwoDAnimationDocumentError.invalidDocument("paper texture settings are invalid")
        }
        guard audioTimeline.isValid else {
            throw TwoDAnimationDocumentError.invalidDocument(
                "audio timeline is invalid (track/clip/marker settings)")
        }
        guard audioTimeline.markers.allSatisfy({
            (startFrame...endFrame).contains($0.frame)
        }) else {
            throw TwoDAnimationDocumentError.invalidDocument(
                "audio markers must be inside the frame range")
        }
        guard Set(cameraKeyframes.map(\.frame)).count == cameraKeyframes.count,
              cameraKeyframes.allSatisfy({
                  $0.isValid && (startFrame...endFrame).contains($0.frame)
              }) else {
            throw TwoDAnimationDocumentError.invalidDocument("camera keyframes are invalid")
        }
        guard Set(layers.map(\.id)).count == layers.count else {
            throw TwoDAnimationDocumentError.invalidDocument("layer IDs must be unique")
        }
        let ids = Set(layers.map(\.id))
        for layer in layers {
            guard layer.parentID.map(ids.contains) ?? true, layer.parentID != layer.id else {
                throw TwoDAnimationDocumentError.invalidDocument("layer parent is missing or self-referential")
            }
            guard layer.parallaxFactor.isFinite, (0...2).contains(layer.parallaxFactor) else {
                throw TwoDAnimationDocumentError.invalidDocument("layer parallax factor must be 0...2")
            }
            guard layer.opacity.isFinite, (0...1).contains(layer.opacity) else {
                throw TwoDAnimationDocumentError.invalidDocument("layer opacity must be between 0 and 1")
            }
            guard layer.shaders.count <= Self.maximumShaderCount,
                  layer.shaders.allSatisfy(\.isValid),
                  Set(layer.shaders.map(\.id)).count == layer.shaders.count else {
                throw TwoDAnimationDocumentError.invalidDocument(
                    "layer shader stack is invalid (max \(Self.maximumShaderCount), valid ranges, unique ids)")
            }
            guard Set(layer.cels.map(\.frame)).count == layer.cels.count,
                  layer.cels.allSatisfy({ (startFrame...endFrame).contains($0.frame) }),
                  layer.cels.allSatisfy({ $0.strokes.allSatisfy(\.isValid) }),
                  layer.cels.allSatisfy({ $0.images.allSatisfy(\.isValid) }),
                  layer.cels.allSatisfy({ $0.fills.allSatisfy(\.isValid) }),
                  layer.cels.allSatisfy({ $0.maskFills.allSatisfy(\.isValid) }),
                  layer.cels.allSatisfy({ $0.patches.allSatisfy(\.isValid) }) else {
                throw TwoDAnimationDocumentError.invalidDocument("layer cels contain invalid frames, strokes or images")
            }
            if layer.kind == .switchGroup {
                guard layer.cels.isEmpty, layer.follow == nil else {
                    throw TwoDAnimationDocumentError.invalidDocument(
                        "switch layer must not have cels or a follow source")
                }
            }
            // FX layers carry no cels; only .fx layers may keep effect settings.
            if layer.kind == .fx {
                guard layer.cels.isEmpty, layer.follow == nil,
                      layer.fx?.isValid == true,
                      layer.fx?.amountKeyframes.allSatisfy({
                          (startFrame...endFrame).contains($0.frame)
                      }) == true,
                      layer.fx?.positionKeyframes.allSatisfy({
                          (startFrame...endFrame).contains($0.frame)
                      }) == true else {
                    throw TwoDAnimationDocumentError.invalidDocument(
                        "fx layer needs valid effect settings and no cels")
                }
            } else {
                guard layer.fx == nil else {
                    throw TwoDAnimationDocumentError.invalidDocument(
                        "only fx layers can have effect settings")
                }
            }
            guard layer.switchKeyframes.isEmpty || layer.kind == .switchGroup else {
                throw TwoDAnimationDocumentError.invalidDocument(
                    "only switch layers can have switch keys")
            }
            guard Set(layer.switchKeyframes.map(\.frame)).count == layer.switchKeyframes.count,
                  layer.switchKeyframes.allSatisfy({ key in
                      (startFrame...endFrame).contains(key.frame)
                          && layers.contains { child in
                              child.parentID == layer.id && child.id == key.childLayerID
                          }
                  }) else {
                throw TwoDAnimationDocumentError.invalidDocument(
                    "layer switch keys must be unique-framed and select direct child layers")
            }
            if let follow = layer.follow {
                guard follow.isValid, follow.sourceLayerID != layer.id,
                      ids.contains(follow.sourceLayerID) else {
                    throw TwoDAnimationDocumentError.invalidDocument("layer follow source is missing, self-referential or has an invalid delay")
                }
                var seen = Set<UUID>([layer.id])
                var next: UUID? = follow.sourceLayerID
                while let id = next {
                    guard seen.insert(id).inserted,
                          let source = layers.first(where: { $0.id == id }) else {
                        throw TwoDAnimationDocumentError.invalidDocument("layer follow chain contains a cycle")
                    }
                    next = source.follow?.sourceLayerID
                }
            }
            guard Set(layer.transformKeyframes.map(\.frame)).count == layer.transformKeyframes.count,
                  layer.transformKeyframes.allSatisfy({ (startFrame...endFrame).contains($0.frame) }),
                  layer.transformKeyframes.allSatisfy({ Self.isValid($0.transform) }) else {
                throw TwoDAnimationDocumentError.invalidDocument("layer transform keys are invalid")
            }
            var ancestor = layer.parentID
            var seen = Set<UUID>([layer.id])
            while let id = ancestor {
                guard seen.insert(id).inserted,
                      let parent = layers.first(where: { $0.id == id }) else {
                    throw TwoDAnimationDocumentError.invalidDocument("layer hierarchy contains a cycle")
                }
                ancestor = parent.parentID
            }
        }
    }

    /// Write the document JSON. Absolute asset paths are rebased first
    /// (copied beside the document, rewritten relative) so importing
    /// before the first save can never leave a non-portable document
    /// on disk; relative paths are assumed destination-relative here.
    /// Callers that know the document's previous home should use
    /// `saveRebasingAssets(to:previousDocumentURL:)` so relative paths
    /// from the old folder are rebased too.
    public func save(to url: URL) throws {
        let (rebased, _) = try rebasingAssets(forSaveTo: url)
        try rebased.writeJSON(to: url)
    }

    public static func load(from url: URL) throws -> TwoDAnimationDocument {
        do {
            let document = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
            try document.validate()
            return document
        } catch let error as TwoDAnimationDocumentError {
            throw error
        } catch {
            throw TwoDAnimationDocumentError.readFailed(error.localizedDescription)
        }
    }

    private static func isValid(_ transform: TwoDTransform) -> Bool {
        transform.position.x.isFinite && transform.position.y.isFinite
            && transform.rotationDegrees.isFinite
            && transform.scale.x.isFinite && transform.scale.y.isFinite
            && abs(transform.scale.x) > 1e-6 && abs(transform.scale.y) > 1e-6
            && transform.pivot.x.isFinite && transform.pivot.y.isFinite
    }
}
