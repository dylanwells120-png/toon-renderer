import AVFoundation
import CoreGraphics
import CoreImage
import CoreText
import Foundation
import ImageIO
import ToonCore
import UniformTypeIdentifiers

// MARK: - Glass Lung look pipeline (macOS media side)
//
// Core (ToonCore) owns the plans and math: which frames to pull from a
// clip, how a production sheet slices, camera/parallax transforms, and
// deterministic grain/weave/grade. This file is the macOS execution:
// AVFoundation frame extraction, sheet panel cropping, offscreen
// CoreGraphics rendering of a 2D document (raster cels, true fills,
// camera, film look), PNG sequence + MP4 export. Both the live app and
// the headless MCP executor call this, so headless import/export really
// renders — it does not need AppKit.

public enum TwoDLookMediaError: Error, LocalizedError {
    case invalidVideo(URL)
    case invalidImage(URL)
    case extractionFailed(String)
    case renderFailed(String)
    case outputExists(URL)

    public var errorDescription: String? {
        switch self {
        case .invalidVideo(let url): "Could not read a video track from \(url.path)"
        case .invalidImage(let url): "Could not read an image from \(url.path)"
        case .extractionFailed(let message): "Frame extraction failed: \(message)"
        case .renderFailed(let message): "Movie render failed: \(message)"
        case .outputExists(let url): "Output already exists: \(url.path) (pass overwrite=true)"
        }
    }
}

public enum TwoDLookMedia {

    // MARK: Video-to-cel extraction

    public struct VideoExtraction {
        public var plan: TwoDVideoImportPlan
        public var frameURLs: [URL]
    }

    /// Extracts drawings-on-twos PNGs from a clip into `directory`
    /// (created if needed), following the core import plan.
    public static func extractVideoFrames(
        videoURL: URL,
        into directory: URL,
        baseName: String,
        timelineFPS: Double,
        drawingFPS: Double = 12,
        startFrame: Int = 0
    ) async throws -> VideoExtraction {
        let asset = AVURLAsset(url: videoURL)
        let duration = try await asset.load(.duration)
        let seconds = CMTimeGetSeconds(duration)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        guard let track = tracks.first, seconds.isFinite, seconds > 0 else {
            throw TwoDLookMediaError.invalidVideo(videoURL)
        }
        let nominalFPS = Double(try await track.load(.nominalFrameRate))
        guard let plan = TwoDVideoImportPlan.plan(
            sourceDurationSeconds: seconds,
            sourceFPS: nominalFPS > 0 ? nominalFPS : 24,
            timelineFPS: timelineFPS,
            drawingFPS: drawingFPS,
            startFrame: startFrame,
            baseName: baseName
        ) else {
            throw TwoDLookMediaError.extractionFailed(
                "duration \(seconds)s at drawing_fps \(drawingFPS) makes no plan")
        }
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        // Half a source frame of tolerance: exact seeking is slow and can
        // fail on inter-frame codecs; the plan already samples mid-slice.
        let tolerance = CMTime(seconds: 0.5 / max(nominalFPS, 1), preferredTimescale: 60_000)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance
        var urls: [URL] = []
        for drawing in plan.drawings {
            let time = CMTime(
                seconds: drawing.sourceTimeSeconds, preferredTimescale: 60_000)
            let image: CGImage
            do {
                image = try await generator.image(at: time).image
            } catch {
                throw TwoDLookMediaError.extractionFailed(
                    "frame \(drawing.index) at \(drawing.sourceTimeSeconds)s: \(error.localizedDescription)")
            }
            let url = directory.appendingPathComponent(drawing.fileName)
            try writePNG(image, to: url)
            urls.append(url)
        }
        return VideoExtraction(plan: plan, frameURLs: urls)
    }

    // MARK: Production-sheet slicing

    /// Crops a production sheet into panel PNGs in reading order.
    public static func sliceSheet(
        imageURL: URL,
        into directory: URL,
        baseName: String,
        slicing: TwoDSheetSlicing
    ) throws -> [URL] {
        guard slicing.isValid else {
            throw TwoDLookMediaError.extractionFailed("sheet slicing geometry is invalid")
        }
        guard let source = CGImageSourceCreateWithURL(imageURL as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw TwoDLookMediaError.invalidImage(imageURL)
        }
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        let names = slicing.panelFileNames(baseName: baseName)
        var urls: [URL] = []
        for (panel, name) in zip(slicing.panels(), names) {
            let rect = panel.pixelRect(imageWidth: image.width, imageHeight: image.height)
            let cropRect = CGRect(
                x: rect.x, y: rect.y, width: rect.width, height: rect.height)
            guard let cropped = image.cropping(to: cropRect) else {
                throw TwoDLookMediaError.extractionFailed(
                    "panel \(panel.index + 1) crop failed")
            }
            let url = directory.appendingPathComponent(name)
            try writePNG(cropped, to: url)
            urls.append(url)
        }
        return urls
    }

    public static func writePNG(_ image: CGImage, to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw TwoDLookMediaError.renderFailed("could not create \(url.path)")
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw TwoDLookMediaError.renderFailed("could not write \(url.path)")
        }
    }

    // MARK: Offscreen frame rendering

    /// Renders one timeline frame: background, flattened visible layers
    /// (mirror/lag resolved), raster cels, true fills with two-tone
    /// shade, strokes, camera + parallax, then the film look (weave,
    /// halation glow, grade tint, vignette, grain).
    public static func renderFrame(
        document: TwoDAnimationDocument,
        frame: Int,
        width: Int,
        height: Int,
        documentDirectory: URL?,
        imageCache: inout [String: CGImage]
    ) -> CGImage? {
        let cache = TwoDImageCache()
        return renderFrame(
            document: document, frame: frame, width: width, height: height,
            documentDirectory: documentDirectory, cache: cache,
            performance: cache.performance)
    }

    /// Render options for preview/passes: layer solo, transparent
    /// background (alpha passes), film look on/off, onion skin.
    public struct RenderOptions: Sendable {
        public var soloLayerID: UUID?
        public var transparentBackground = false
        public var applyLook = true
        public var onionSkin = false
        public init() {}
    }

    /// Full render with options + mask-from-alpha compositing.
    /// Masked layers render in segments (below / masked / above) so
    /// stacking order is preserved; the mask layer's alpha cuts the
    /// masked layer. Canvas uses the same rule via destinationIn.
    public static func renderFrame(
        document: TwoDAnimationDocument,
        frame: Int,
        width: Int,
        height: Int,
        documentDirectory: URL?,
        cache: TwoDImageCache,
        performance: TwoDPerformanceSettings,
        options: RenderOptions = RenderOptions()
    ) -> CGImage? {
        var doc = document
        if !options.applyLook { doc.look = .none }
        if options.transparentBackground {
            doc.backgroundColor = Vec4(0, 0, 0, 0)
            if options.applyLook { /* grade wash would dirty alpha */ doc.look = .none }
            doc.paper = .none
        }
        if let solo = options.soloLayerID {
            let keep = Set(doc.layers.filter {
                $0.id == solo || $0.parentID == solo
                    || $0.id == doc.layers.first(where: { $0.id == solo })?.maskSourceLayerID
            }.map(\.id))
            doc.layers = doc.layers.filter { keep.contains($0.id) }
        }
        let masked = doc.flattenedLayers.map(\.layer).filter {
            $0.maskSourceLayerID != nil
                && doc.isLayerVisible($0.id, atFrame: frame)
        }
        var image: CGImage?
        if masked.isEmpty {
            image = renderFrameRaw(
                document: doc, frame: frame, width: width, height: height,
                documentDirectory: documentDirectory, cache: cache,
                performance: performance)
        } else {
            // Segment composite in buffer domain.
            var canvas = TwoDRGBABuffer(
                width: width, height: height,
                pixels: [UInt8](repeating: 0, count: width * height * 4))
            let order = doc.flattenedLayers.map(\.layer)
            var segment: [TwoDLayer] = []
            var firstSegment = true
            func flushSegment() {
                guard !segment.isEmpty else { return }
                var segDoc = doc
                segDoc.layers = segment
                segDoc.look = .none
                segDoc.shaders = []
                if !firstSegment { segDoc.backgroundColor = Vec4(0, 0, 0, 0) }
                if let segImage = renderFrameRaw(
                    document: segDoc, frame: frame, width: width, height: height,
                    documentDirectory: documentDirectory, cache: cache,
                    performance: performance),
                   let segBuffer = rgbaBuffer(from: segImage),
                   let merged = canvas.compositedOver(segBuffer) {
                    canvas = merged
                }
                segment = []
                firstSegment = false
            }
            for layer in order {
                if let maskID = layer.maskSourceLayerID,
                   doc.isLayerVisible(layer.id, atFrame: frame) {
                    flushSegment()
                    var layerDoc = doc
                    layerDoc.layers = doc.layers.filter {
                        $0.id == layer.id || $0.parentID == layer.id
                    }
                    layerDoc.look = .none
                    layerDoc.shaders = []
                    layerDoc.backgroundColor = Vec4(0, 0, 0, 0)
                    var maskDoc = doc
                    maskDoc.layers = doc.layers.filter {
                        $0.id == maskID || $0.parentID == maskID
                    }
                    // Mask renders even if hidden in the stack.
                    for i in maskDoc.layers.indices { maskDoc.layers[i].isVisible = true }
                    maskDoc.look = .none
                    maskDoc.shaders = []
                    maskDoc.backgroundColor = Vec4(0, 0, 0, 0)
                    if let layerImage = renderFrameRaw(
                        document: layerDoc, frame: frame, width: width, height: height,
                        documentDirectory: documentDirectory, cache: cache,
                        performance: performance),
                       let maskImage = renderFrameRaw(
                        document: maskDoc, frame: frame, width: width, height: height,
                        documentDirectory: documentDirectory, cache: cache,
                        performance: performance),
                       let layerBuffer = rgbaBuffer(from: layerImage),
                       let maskBuffer = rgbaBuffer(from: maskImage),
                       let cut = layerBuffer.applyingAlphaMask(
                        maskBuffer, invert: layer.maskInvert),
                       let merged = canvas.compositedOver(cut) {
                        canvas = merged
                    }
                    firstSegment = false
                } else if !order.contains(where: { $0.maskSourceLayerID == layer.id }) {
                    segment.append(layer)
                }
            }
            flushSegment()
            image = cgImageUpright(from: canvas).map {
                guard options.applyLook && !options.transparentBackground else { return $0 }
                let looked = applyLook(
                    $0, look: doc.look, frame: frame, width: width, height: height)
                return TwoDShaderPipeline.applyShaderStack(
                    doc.shaders, to: looked, frame: frame, fps: doc.fps)
            }
        }
        guard let base = image else { return nil }
        guard options.onionSkin else { return base }
        // Onion: previous/next drawings ghosted under/over at 30%.
        guard var buffer = rgbaBuffer(from: base) else { return base }
        for (neighbor, under) in [(frame - 2, true), (frame + 2, false)]
        where neighbor >= doc.startFrame && neighbor <= doc.endFrame {
            var ghostOptions = options
            ghostOptions.onionSkin = false
            ghostOptions.transparentBackground = true
            guard let ghost = renderFrame(
                document: document, frame: neighbor, width: width, height: height,
                documentDirectory: documentDirectory, cache: cache,
                performance: performance, options: ghostOptions),
                  var ghostBuffer = rgbaBuffer(from: ghost) else { continue }
            for i in ghostBuffer.pixels.indices {
                ghostBuffer.pixels[i] = UInt8(Double(ghostBuffer.pixels[i]) * 0.3)
            }
            if under {
                buffer = ghostBuffer.compositedOver(buffer) ?? buffer
            } else {
                buffer = buffer.compositedOver(ghostBuffer) ?? buffer
            }
        }
        return cgImageUpright(from: buffer) ?? base
    }

    /// Parallel-safe render: shared thread-safe cel cache (LRU, ~4GB
    /// default), sculpt-warped raster cels, true halation for Glow FX.
    static func renderFrameRaw(
        document: TwoDAnimationDocument,
        frame: Int,
        width: Int,
        height: Int,
        documentDirectory: URL?,
        cache: TwoDImageCache,
        performance: TwoDPerformanceSettings,
        onlyLayerIDs: Set<UUID>? = nil,
        skipLookPass: Bool = false
    ) -> CGImage? {
        guard width > 0, height > 0,
              let context = CGContext(
                data: nil, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        let look = document.look
        let scaleX = Double(width) / Double(max(document.width, 1))
        let scaleY = Double(height) / Double(max(document.height, 1))
        let weave = look.weaveOffset(frame: frame)

        // Stage point (y down) -> output point (CG y up), with weave.
        func output(_ stage: TwoDPoint) -> CGPoint {
            CGPoint(
                x: (Double(stage.x) + Double(weave.x)) * scaleX,
                y: Double(height) - (Double(stage.y) + Double(weave.y)) * scaleY
            )
        }

        let background = look.graded(document.backgroundColor)
        context.setFillColor(red: CGFloat(background.x), green: CGFloat(background.y),
                             blue: CGFloat(background.z),
                             alpha: CGFloat(document.backgroundColor.w))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setLineCap(.round)
        context.setLineJoin(.round)

        let maskSourceIDs = Set(document.layers.compactMap(\.maskSourceLayerID))
        for entry in document.flattenedLayers where document.isLayerVisible(entry.layer.id, atFrame: frame) {
            let layer = entry.layer
            if maskSourceIDs.contains(layer.id) { continue } // mask only, not drawn
            if let onlyLayerIDs, !onlyLayerIDs.contains(layer.id) { continue }
            let layerShaders = layer.shaders.filter(\.isEnabled)
            if !layerShaders.isEmpty {
                // Layer shader stack: render this layer alone on
                // transparency, run the Metal stack, then composite
                // the shaded result in stacking order.
                var soloDoc = document
                soloDoc.shaders = []
                soloDoc.backgroundColor = Vec4(0, 0, 0, 0)
                if let index = soloDoc.layers.firstIndex(where: { $0.id == layer.id }) {
                    soloDoc.layers[index].shaders = []
                }
                if let soloImage = renderFrameRaw(
                    document: soloDoc, frame: frame, width: width, height: height,
                    documentDirectory: documentDirectory, cache: cache,
                    performance: performance,
                    onlyLayerIDs: Set([layer.id] + document.layers
                        .filter { $0.parentID == layer.id }.map(\.id)),
                    skipLookPass: true) {
                    let shaded = TwoDShaderPipeline.applyShaderStack(
                        layerShaders, to: soloImage, frame: frame, fps: document.fps)
                    context.draw(shaded, in: CGRect(
                        x: 0, y: 0, width: width, height: height))
                    continue
                }
            }
            if layer.kind == .fx, let fx = layer.fx {
                if fx.kind == .glow {
                    // True halation: bloom the bright areas of
                    // everything below this layer (threshold + blur +
                    // screen), same core math as the canvas.
                    let pulse = 0.9 + 0.1 * sin(Float(frame) * fx.speed * 0.11)
                    let amount = fx.amount(atFrame: frame) * layer.opacity * pulse
                    if amount > 0.001,
                       let snapshot = context.makeImage(),
                       let sceneBuffer = rgbaBuffer(from: snapshot),
                       let glow = TwoDHalation.glowLayer(
                           from: sceneBuffer, amount: amount, tint: fx.color,
                           radius: max(6, width / 128),
                           threads: performance.resolvedThreads()),
                       let glowImage = cgImageUpright(from: glow) {
                        context.saveGState()
                        context.setBlendMode(.screen)
                        context.draw(glowImage, in: CGRect(
                            x: 0, y: 0, width: width, height: height))
                        context.restoreGState()
                    }
                    continue
                }
                drawFX(
                    fx, frame: frame, layer: layer, document: document,
                    output: output, context: context)
                continue
            }
            guard let cel = document.resolvedCel(forLayer: layer.id, atFrame: frame)
            else { continue }
            // Full point mapping for this layer: local -> world (cutout
            // parents) -> camera with parallax -> output pixels.
            func map(_ point: TwoDPoint) -> CGPoint {
                let world = document.worldPoint(point, onLayer: layer.id, atFrame: frame)
                    ?? point
                let camera = document.cameraPoint(
                    world, parallaxFactor: layer.parallaxFactor, atFrame: frame)
                return output(camera)
            }
            let unit = hypot(
                map(TwoDPoint(1, 0)).x - map(.zero).x,
                map(TwoDPoint(1, 0)).y - map(.zero).y
            )
            let opacity = CGFloat(layer.opacity)

            // Each cel composites in its own transparency layer so
            // eraser dabs (destination-out) erase this cel's paint,
            // not the background or layers below.
            context.beginTransparencyLayer(auxiliaryInfo: nil)

            // Raster cels under paint.
            for raster in cel.images {
                guard let image = cache.warpedImage(
                    raster, documentDirectory: documentDirectory
                ) else { continue }
                // Affine from stage coords to output, derived from the
                // point mapping (camera/layer transforms are affine).
                let origin = map(.zero)
                let xAxis = map(TwoDPoint(1, 0))
                let yAxis = map(TwoDPoint(0, 1))
                let affine = CGAffineTransform(
                    a: xAxis.x - origin.x, b: xAxis.y - origin.y,
                    c: yAxis.x - origin.x, d: yAxis.y - origin.y,
                    tx: origin.x, ty: origin.y
                )
                context.saveGState()
                context.concatenate(affine)
                context.setAlpha(opacity * CGFloat(raster.opacity))
                // Local flip so the image is upright in y-down stage space.
                context.translateBy(
                    x: CGFloat(raster.position.x),
                    y: CGFloat(raster.position.y + raster.size.y))
                context.scaleBy(x: 1, y: -1)
                context.draw(image, in: CGRect(
                    x: 0, y: 0,
                    width: CGFloat(raster.size.x), height: CGFloat(raster.size.y)))
                context.restoreGState()
            }

            // True paint fills: main fill (solid colour or gradient), then
            // the cel shadow painted INSIDE the shape: the part of the
            // shape not covered by a copy shifted toward the light
            // (-shadeOffset). Everything respects clipPoints.
            for paint in cel.paintGroups {
                for fill in paint.fills {
                    if let gradient = fill.gradient {
                        drawGradient(
                            points: fill.points, gradient: gradient, opacity: opacity,
                            clip: fill.clipPoints, look: look, map: map, context: context)
                    } else {
                        drawPolygon(
                            fill.points, color: look.graded(fill.color),
                            opacity: opacity, clip: fill.clipPoints,
                            map: map, context: context)
                    }
                    if let shade = fill.shadeColor {
                        let lit = fill.points.map {
                            TwoDPoint($0.x - fill.shadeOffset.x,
                                      $0.y - fill.shadeOffset.y)
                        }
                        context.saveGState()
                        // One path holding both rings (addPolygonPath begins a
                        // new path), so even-odd leaves shape minus lit copy.
                        context.beginPath()
                        for ring in [fill.points, lit] {
                            guard let first = ring.first else { continue }
                            context.move(to: map(first))
                            for point in ring.dropFirst() { context.addLine(to: map(point)) }
                            context.closePath()
                        }
                        context.clip(using: .evenOdd)
                        drawPolygon(
                            fill.points, color: look.graded(shade), opacity: opacity,
                            clip: fill.clipPoints, map: map, context: context)
                        context.restoreGState()
                    }
                }

                // Flood-fill mask regions (bucket): shade colour over the whole
                // region, then the main colour shifted toward the light and
                // clipped to the region, leaving a shadow rim inside it.
                for maskFill in paint.maskFills {
                    guard let shade = maskFill.shadeColor else {
                        drawMaskFill(maskFill, offset: .zero,
                                     color: look.graded(maskFill.color), opacity: opacity,
                                     map: map, context: context)
                        continue
                    }
                    drawMaskFill(maskFill, offset: .zero,
                                 color: look.graded(shade), opacity: opacity,
                                 map: map, context: context)
                    context.saveGState()
                    context.beginPath()
                    for rect in maskFill.rects(offset: .zero) {
                        context.move(to: map(TwoDPoint(rect.x, rect.y)))
                        context.addLine(to: map(TwoDPoint(rect.x + rect.width, rect.y)))
                        context.addLine(to: map(TwoDPoint(rect.x + rect.width, rect.y + rect.height)))
                        context.addLine(to: map(TwoDPoint(rect.x, rect.y + rect.height)))
                        context.closePath()
                    }
                    context.clip()
                    drawMaskFill(maskFill,
                                 offset: TwoDPoint(-maskFill.shadeOffset.x, -maskFill.shadeOffset.y),
                                 color: look.graded(maskFill.color), opacity: opacity,
                                 map: map, context: context)
                    context.restoreGState()
                }

                // Smudge patches over fills, under ink.
                for patch in paint.patches {
                    drawPatch(patch, opacity: opacity, map: map, context: context)
                }

                // Ink strokes on top. Brush strokes stamp the same dabs
                // the canvas draws (shared core math in TwoDBrush.swift).
                // Plain strokes with per-point pressures become tapered
                // ribbon polygons. Stroke clipPoints clips every stroke type.
                for stroke in paint.strokes where !stroke.points.isEmpty {
                    let color = look.graded(stroke.color)
                    context.saveGState()
                    if let clip = stroke.clipPoints {
                        addPolygonPath(clip, map: map, context: context)
                        context.clip()
                    }
                    if stroke.brush != nil {
                        if stroke.isEraser {
                            context.setBlendMode(.destinationOut)
                        }
                        for dab in stroke.brushDabs() {
                            let center = map(dab.center)
                            let radius = max(CGFloat(dab.radius) * unit, 0.4)
                            let alpha = CGFloat(dab.alpha * color.w) * opacity
                            let rings: [(CGFloat, CGFloat)] = dab.hardness > 0.85
                                ? [(1, 1)]
                                : [(1, (1 - CGFloat(dab.hardness)) * 0.45),
                                   (0.7, 0.75), (0.42, 1)]
                            for (ringScale, ringAlpha) in rings {
                                let r = radius * ringScale
                                context.setFillColor(
                                    red: CGFloat(color.x), green: CGFloat(color.y),
                                    blue: CGFloat(color.z),
                                    alpha: alpha * ringAlpha)
                                context.fillEllipse(in: CGRect(
                                    x: center.x - r, y: center.y - r,
                                    width: r * 2, height: r * 2))
                            }
                        }
                        context.restoreGState()
                        continue
                    }
                    if let ribbon = stroke.variableWidthPolygon() {
                        context.setFillColor(
                            red: CGFloat(color.x), green: CGFloat(color.y),
                            blue: CGFloat(color.z),
                            alpha: CGFloat(color.w) * opacity)
                        addPolygonPath(ribbon, map: map, context: context)
                        context.fillPath()
                        context.restoreGState()
                        continue
                    }
                    context.setStrokeColor(
                        red: CGFloat(color.x), green: CGFloat(color.y),
                        blue: CGFloat(color.z),
                        alpha: CGFloat(color.w) * opacity)
                    context.setLineWidth(max(CGFloat(stroke.width) * unit, 0.5))
                    context.beginPath()
                    context.move(to: map(stroke.points[0]))
                    if stroke.points.count == 1 {
                        context.addLine(to: map(stroke.points[0]))
                    } else {
                        for point in stroke.points.dropFirst() {
                            context.addLine(to: map(point))
                        }
                    }
                    context.strokePath()
                    context.restoreGState()
                }
            }
            context.endTransparencyLayer()
        }

        guard let scene = context.makeImage() else { return nil }
        if skipLookPass { return scene }
        let looked = applyLook(scene, look: look, frame: frame, width: width, height: height)
        let papered = applyPaper(looked, paper: document.paper, width: width, height: height)
        return TwoDShaderPipeline.applyShaderStack(
            document.shaders, to: papered, frame: frame, fps: document.fps)
    }

    /// Draws the document's optional paper grain over a rendered frame
    /// (same deterministic grain math as the canvas preview).
    private static func applyPaper(
        _ scene: CGImage, paper: TwoDPaperTexture, width: Int, height: Int
    ) -> CGImage {
        guard paper.isValid, paper.isEnabled,
              let context = CGContext(
                data: nil, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return scene }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        context.draw(scene, in: rect)
        if let grain = paperGrainImage(
            paper: paper, width: min(width, 480), height: min(height, 270)) {
            context.saveGState()
            context.setBlendMode(.normal)
            context.setAlpha(CGFloat(paper.amount) * 0.55)
            context.interpolationQuality = .none
            context.draw(grain, in: rect)
            context.restoreGState()
        }
        return context.makeImage() ?? scene
    }

    /// Premultiplied fiber texture: dark and light specks on transparent
    /// so paper grain appears on both white and painted areas.
    private static func paperGrainImage(
        paper: TwoDPaperTexture, width: Int, height: Int
    ) -> CGImage? {
        guard width > 0, height > 0 else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let step = max(paper.scale, 0.1) * 2
        for y in 0..<height {
            for x in 0..<width {
                let grain = TwoDBrushEngine.paperGrain(
                    x: Float(x) * step, y: Float(y) * step, seed: paper.seed)
                let delta = (grain - 0.5) * 2
                let alpha = UInt8(min(abs(delta) * 1.25, 1) * 255)
                let index = (y * width + x) * 4
                let light = delta > 0
                let premultiplied: UInt8 = light ? alpha : 0
                pixels[index] = premultiplied
                pixels[index + 1] = premultiplied
                pixels[index + 2] = premultiplied
                pixels[index + 3] = alpha
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else {
            return nil
        }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false,
            intent: .defaultIntent)
    }

    /// Affine transform from stage coordinates to output pixels, derived
    /// from the point mapping (camera/layer transforms are affine).
    private static func affineTransform(
        for map: (TwoDPoint) -> CGPoint
    ) -> CGAffineTransform {
        let origin = map(.zero)
        let xAxis = map(TwoDPoint(1, 0))
        let yAxis = map(TwoDPoint(0, 1))
        return CGAffineTransform(
            a: xAxis.x - origin.x, b: xAxis.y - origin.y,
            c: yAxis.x - origin.x, d: yAxis.y - origin.y,
            tx: origin.x, ty: origin.y)
    }

    private static func fillQuad(
        _ p0: TwoDPoint, _ p1: TwoDPoint, _ p2: TwoDPoint, _ p3: TwoDPoint,
        map: (TwoDPoint) -> CGPoint, context: CGContext
    ) {
        context.beginPath()
        context.move(to: map(p0))
        context.addLine(to: map(p1))
        context.addLine(to: map(p2))
        context.addLine(to: map(p3))
        context.closePath()
        context.fillPath()
    }

    private static func drawMaskFill(
        _ fill: TwoDMaskFill, offset: TwoDPoint, color: Vec4,
        opacity: CGFloat, map: (TwoDPoint) -> CGPoint, context: CGContext
    ) {
        context.setFillColor(
            red: CGFloat(color.x), green: CGFloat(color.y),
            blue: CGFloat(color.z), alpha: CGFloat(color.w) * opacity)
        for rect in fill.rects(offset: offset) {
            // Map all four corners so rotated/scaled layers keep the
            // rect's true shape, not an axis-aligned bounding box.
            fillQuad(
                TwoDPoint(rect.x, rect.y),
                TwoDPoint(rect.x + rect.width, rect.y),
                TwoDPoint(rect.x + rect.width, rect.y + rect.height),
                TwoDPoint(rect.x, rect.y + rect.height),
                map: map, context: context)
        }
    }

    private static func drawPatch(
        _ patch: TwoDRasterPatch, opacity: CGFloat,
        map: (TwoDPoint) -> CGPoint, context: CGContext
    ) {
        guard let image = cgImage(from: patch.buffer) else { return }
        let affine = affineTransform(for: map)
        context.saveGState()
        context.concatenate(affine)
        context.setAlpha(opacity)
        context.translateBy(
            x: CGFloat(patch.x),
            y: CGFloat(patch.y + Float(patch.height) * patch.scale))
        context.scaleBy(x: CGFloat(patch.scale), y: -CGFloat(patch.scale))
        context.draw(image, in: CGRect(
            x: 0, y: 0, width: CGFloat(patch.width), height: CGFloat(patch.height)))
        context.restoreGState()
    }

    public static func cgImage(from buffer: TwoDRGBABuffer) -> CGImage? {
        guard buffer.isValid,
              let provider = CGDataProvider(data: Data(buffer.pixels) as CFData)
        else { return nil }
        return CGImage(
            width: buffer.width, height: buffer.height,
            bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: buffer.width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(
                rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true,
            intent: .defaultIntent)
    }

    /// Converts a bottom-first buffer (the layout `rgbaBuffer(from:)`,
    /// alpha masking, compositing and the halation blur use) into an
    /// upright CGImage. The plain `cgImage(from:)` expects row 0 at the
    /// top, as `topDownBuffer(from:)` returns it.
    public static func cgImageUpright(from buffer: TwoDRGBABuffer) -> CGImage? {
        guard buffer.isValid else { return nil }
        return cgImage(from: flippedRows(buffer))
    }

    /// Renders one layer's exposed cel alone on transparency, in
    /// cel-local stage coordinates (row 0 at the top) — the bucket/smudge
    /// working image.
    public static func renderCelBuffer(
        document: TwoDAnimationDocument, layerID: UUID, frame: Int,
        scale: Float = 1, documentDirectory: URL?
    ) -> TwoDRGBABuffer? {
        guard let layer = document.layers.first(where: { $0.id == layerID })
        else { return nil }
        var solo = document
        var soloLayer = layer
        soloLayer.parentID = nil
        soloLayer.transformKeyframes = []
        soloLayer.parallaxFactor = 1
        soloLayer.opacity = 1
        solo.layers = [soloLayer]
        solo.cameraKeyframes = []
        solo.look = .none
        solo.paper = .none
        solo.backgroundColor = Vec4(0, 0, 0, 0)
        let width = max(Int(Float(document.width) * scale), 1)
        let height = max(Int(Float(document.height) * scale), 1)
        var cache: [String: CGImage] = [:]
        guard let image = renderFrame(
            document: solo, frame: frame, width: width, height: height,
            documentDirectory: documentDirectory, imageCache: &cache)
        else { return nil }
        return topDownBuffer(from: image)
    }

    /// Pixels with row 0 at the TOP of the picture, matching y-down stage
    /// coordinates. Flood fill, smudge, sculpt and raster patches need
    /// this order; `cgImage(from:)` turns it back into an upright image.
    public static func topDownBuffer(from image: CGImage) -> TwoDRGBABuffer? {
        rgbaBuffer(from: image).map(flippedRows)
    }

    private static func flippedRows(_ buffer: TwoDRGBABuffer) -> TwoDRGBABuffer {
        let rowBytes = buffer.width * 4
        var flipped = [UInt8]()
        flipped.reserveCapacity(buffer.pixels.count)
        for row in (0..<buffer.height).reversed() {
            flipped.append(contentsOf: buffer.pixels[(row * rowBytes)..<((row + 1) * rowBytes)])
        }
        return TwoDRGBABuffer(width: buffer.width, height: buffer.height, pixels: flipped)
    }

    /// Pixels with row 0 at the BOTTOM of the picture; see `topDownBuffer`
    /// for anything addressed by stage coordinates.
    public static func rgbaBuffer(from image: CGImage) -> TwoDRGBABuffer? {
        let width = image.width, height = image.height
        guard width > 0, height > 0,
              let context = CGContext(
                data: nil, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        // CG y-up vs buffer y-down: flip while drawing.
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = context.data else { return nil }
        let bytes = data.bindMemory(to: UInt8.self, capacity: width * height * 4)
        return TwoDRGBABuffer(
            width: width, height: height,
            pixels: Array(UnsafeBufferPointer(start: bytes, count: width * height * 4)))
    }

    private static func drawFX(
        _ fx: TwoDFXSettings, frame: Int, layer: TwoDLayer,
        document: TwoDAnimationDocument,
        output: (TwoDPoint) -> CGPoint, context: CGContext
    ) {
        func map(_ point: TwoDPoint) -> CGPoint {
            let world = document.worldPoint(point, onLayer: layer.id, atFrame: frame)
                ?? point
            let camera = document.cameraPoint(
                world, parallaxFactor: layer.parallaxFactor, atFrame: frame)
            return output(camera)
        }
        let unit = hypot(map(TwoDPoint(1, 0)).x - map(.zero).x,
                         map(TwoDPoint(1, 0)).y - map(.zero).y)
        let opacity = CGFloat(layer.opacity)
        for primitive in TwoDFXGenerator.primitives(
            settings: fx, frame: frame,
            stageWidth: document.width, stageHeight: document.height) {
            drawFXPrimitive(
                primitive, map: map, unit: unit, opacity: opacity,
                color: document.look.graded(primitive.color), context: context)
        }
    }

    /// Draws one FX primitive under a stage-to-pixel point map. Rect and
    /// ellipse shapes keep their rotation/scale because the map is affine.
    static func drawFXPrimitive(
        _ primitive: TwoDFXPrimitive,
        map: (TwoDPoint) -> CGPoint,
        unit: CGFloat,
        opacity: CGFloat,
        color: Vec4,
        context: CGContext
    ) {
        context.saveGState()
        if primitive.screenBlend { context.setBlendMode(.screen) }
        let alpha = CGFloat(primitive.alpha * color.w) * opacity
        context.setFillColor(
            red: CGFloat(color.x), green: CGFloat(color.y),
            blue: CGFloat(color.z), alpha: alpha)
        context.setStrokeColor(
            red: CGFloat(color.x), green: CGFloat(color.y),
            blue: CGFloat(color.z), alpha: alpha)
        switch primitive.shape {
        case .line(let from, let to, let width):
            context.setLineWidth(max(CGFloat(width) * unit, 0.5))
            context.beginPath()
            context.move(to: map(from))
            context.addLine(to: map(to))
            context.strokePath()
        case .ellipse(let center, let radiusX, let radiusY):
            guard radiusX > 0, radiusY > 0 else { break }
            context.saveGState()
            context.concatenate(affineTransform(for: map))
            context.translateBy(x: CGFloat(center.x), y: CGFloat(center.y))
            context.scaleBy(x: CGFloat(radiusX), y: CGFloat(radiusY))
            context.fillEllipse(in: CGRect(x: -1, y: -1, width: 2, height: 2))
            context.restoreGState()
        case .rect(let x, let y, let width, let height):
            fillQuad(
                TwoDPoint(x, y), TwoDPoint(x + width, y),
                TwoDPoint(x + width, y + height), TwoDPoint(x, y + height),
                map: map, context: context)
        case .polygon(let points):
            guard points.count >= 3 else { break }
            context.beginPath()
            context.move(to: map(points[0]))
            for point in points.dropFirst() { context.addLine(to: map(point)) }
            context.closePath()
            context.fillPath()
        }
        context.restoreGState()
    }

    private static func addPolygonPath(
        _ points: [TwoDPoint],
        map: (TwoDPoint) -> CGPoint,
        context: CGContext
    ) {
        guard let first = points.first else { return }
        context.beginPath()
        context.move(to: map(first))
        for point in points.dropFirst() { context.addLine(to: map(point)) }
        context.closePath()
    }

    private static func drawPolygon(
        _ points: [TwoDPoint],
        color: Vec4,
        opacity: CGFloat,
        clip: [TwoDPoint]? = nil,
        map: (TwoDPoint) -> CGPoint,
        context: CGContext
    ) {
        guard points.count >= 3 else { return }
        context.saveGState()
        if let clip {
            addPolygonPath(clip, map: map, context: context)
            context.clip()
        }
        context.setFillColor(
            red: CGFloat(color.x), green: CGFloat(color.y),
            blue: CGFloat(color.z), alpha: CGFloat(color.w) * opacity)
        addPolygonPath(points, map: map, context: context)
        context.fillPath()
        context.restoreGState()
    }

    private static func drawGradient(
        points: [TwoDPoint],
        gradient: TwoDFillGradient,
        opacity: CGFloat,
        clip: [TwoDPoint]?,
        look: TwoDFilmLook,
        map: (TwoDPoint) -> CGPoint,
        context: CGContext
    ) {
        guard points.count >= 3, gradient.stops.count >= 2 else { return }
        let stops = gradient.stops.map { (offset: CGFloat($0.offset), color: look.graded($0.color)) }
        let colors = stops.map {
            CGColor(
                red: CGFloat($0.color.x), green: CGFloat($0.color.y),
                blue: CGFloat($0.color.z), alpha: CGFloat($0.color.w) * opacity)
        }
        guard let gradientRef = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: colors as CFArray,
            locations: stops.map(\.offset)
        ) else { return }
        context.saveGState()
        if let clip {
            addPolygonPath(clip, map: map, context: context)
            context.clip()
        }
        addPolygonPath(points, map: map, context: context)
        context.clip()
        switch gradient.kind {
        case .linear:
            context.drawLinearGradient(
                gradientRef, start: map(gradient.start), end: map(gradient.end),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        case .radial:
            let center = map(gradient.start)
            let rimPoint = TwoDPoint(
                gradient.start.x + gradient.radius, gradient.start.y)
            let rim = map(rimPoint)
            let radius = max(hypot(rim.x - center.x, rim.y - center.y), 0.5)
            context.drawRadialGradient(
                gradientRef, startCenter: center, startRadius: 0,
                endCenter: center, endRadius: radius,
                options: [.drawsAfterEndLocation])
        }
        context.restoreGState()
    }

    private static func loadImage(
        path: String,
        documentDirectory: URL?,
        cache: inout [String: CGImage]
    ) -> CGImage? {
        if let cached = cache[path] { return cached }
        let url: URL
        if path.hasPrefix("/") {
            url = URL(fileURLWithPath: path)
        } else if let documentDirectory {
            url = documentDirectory.appendingPathComponent(path)
        } else {
            return nil
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }
        cache[path] = image
        return image
    }

    /// Halation (blurred screen-blend glow), teal/amber grade tint,
    /// vignette, and deterministic grain over the rendered scene.
    private static func applyLook(
        _ scene: CGImage,
        look: TwoDFilmLook,
        frame: Int,
        width: Int,
        height: Int
    ) -> CGImage {
        guard look.isEnabled,
              let context = CGContext(
                data: nil, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return scene }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        context.draw(scene, in: rect)

        if look.halationAmount > 0 {
            let ciContext = CIContext(options: [.useSoftwareRenderer: false])
            let input = CIImage(cgImage: scene)
            if let blur = CIFilter(name: "CIGaussianBlur") {
                blur.setValue(input, forKey: kCIInputImageKey)
                blur.setValue(max(Double(width) / 240, 2), forKey: kCIInputRadiusKey)
                if let output = blur.outputImage,
                   let glow = ciContext.createCGImage(
                       output, from: CGRect(x: 0, y: 0, width: width, height: height)) {
                    context.saveGState()
                    context.setBlendMode(.screen)
                    context.setAlpha(CGFloat(look.halationAmount) * 0.45)
                    context.draw(glow, in: rect)
                    context.restoreGState()
                }
            }
        }

        if look.gradeAmount > 0 {
            // Split-tone approximation over the per-color core grade:
            // teal wash in soft-light + a whisper of sodium amber.
            context.saveGState()
            context.setBlendMode(.softLight)
            let teal = GlassLungPalette.color(named: "teal-grey")?.vec4
                ?? Vec4(0.18, 0.35, 0.37, 1)
            context.setFillColor(
                red: CGFloat(teal.x), green: CGFloat(teal.y), blue: CGFloat(teal.z),
                alpha: CGFloat(look.gradeAmount) * 0.55)
            context.fill(rect)
            let amber = GlassLungPalette.color(named: "sodium-amber")?.vec4
                ?? Vec4(0.85, 0.6, 0.24, 1)
            context.setFillColor(
                red: CGFloat(amber.x), green: CGFloat(amber.y), blue: CGFloat(amber.z),
                alpha: CGFloat(look.gradeAmount) * 0.22)
            context.fill(rect)
            context.restoreGState()
        }

        if look.vignetteAmount > 0 {
            let colors = [
                CGColor(red: 0, green: 0, blue: 0, alpha: 0),
                CGColor(red: 0, green: 0, blue: 0,
                        alpha: CGFloat(look.vignetteAmount) * 0.85),
            ] as CFArray
            if let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: colors, locations: [0.55, 1]) {
                context.drawRadialGradient(
                    gradient,
                    startCenter: CGPoint(x: width / 2, y: height / 2), startRadius: 0,
                    endCenter: CGPoint(x: width / 2, y: height / 2),
                    endRadius: CGFloat(max(width, height)) * 0.72,
                    options: [.drawsAfterEndLocation])
            }
        }

        if look.grainAmount > 0, let grain = grainImage(
            look: look, frame: frame, width: min(width, 640), height: min(height, 360)) {
            context.saveGState()
            context.setBlendMode(.overlay)
            context.setAlpha(CGFloat(look.grainAmount) * 0.6)
            context.interpolationQuality = .none
            context.draw(grain, in: rect)
            context.restoreGState()
        }

        return context.makeImage() ?? scene
    }

    private static func grainImage(
        look: TwoDFilmLook, frame: Int, width: Int, height: Int
    ) -> CGImage? {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let value = UInt8(max(0, min(255,
                    Int((0.5 + look.grainValue(frame: frame, x: x, y: y) * 0.5) * 255))))
                let index = (y * width + x) * 4
                pixels[index] = value
                pixels[index + 1] = value
                pixels[index + 2] = value
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else {
            return nil
        }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false,
            intent: .defaultIntent)
    }

    // MARK: Movie export (PNG sequence + MP4)

    public struct MovieExport {
        public var plan: TwoDMovieExportPlan
        public var movieURL: URL
        public var frameURLs: [URL]
        /// Real audio outcome (soundtrack muxed, silent, or missing).
        public var audio: TwoDMovieAudioStatus
    }

    /// Renders every planned frame to PNGs in `framesDirectory`, then
    /// encodes an H.264 MP4 at `movieURL`. Every audible audio-track
    /// clip is mixed (volume/pan/fades/loop/master/normalize) into
    /// an AAC track; with no audible clips the MP4 is silent and the
    /// returned status says so.
    ///
    /// Streaming + atomic: frames render in bounded batches (parallel
    /// within a batch, PNGs written as they render, batch released
    /// before the next) and the writer appends incrementally with
    /// backpressure, so a multi-thousand-frame export holds only one
    /// batch of frames in memory. The movie is encoded to a temporary
    /// file beside the destination and replaces it only after success,
    /// so a failed overwrite keeps the previous movie.
    public static func exportMovie(
        document: TwoDAnimationDocument,
        plan: TwoDMovieExportPlan,
        movieURL: URL,
        framesDirectory: URL,
        documentDirectory: URL?,
        overwrite: Bool = false,
        progress: ((Int, Int) -> Void)? = nil
    ) throws -> MovieExport {
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: movieURL.path), !overwrite {
            throw TwoDLookMediaError.outputExists(movieURL)
        }
        try fileManager.createDirectory(
            at: framesDirectory, withIntermediateDirectories: true)
        try fileManager.createDirectory(
            at: movieURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        let audio = TwoDMovieAudioStatus.resolve(
            document: document, documentDirectory: documentDirectory)

        let performance = TwoDPerformanceStore.settings
        let cache = TwoDImageCache(performance: performance)
        let batchSize = TwoDExportBatching.batchSize(
            threads: performance.resolvedThreads(),
            width: plan.width, height: plan.height)
        var frameURLs: [URL] = []
        frameURLs.reserveCapacity(plan.frameNumbers.count)
        var batchStart = 0
        var batch: [CGImage?] = []
        var batchError: String?

        // The writer pulls frames in order; each pull renders the
        // bounded batch containing that frame across all cores first.
        func frame(at index: Int) -> CGImage? {
            if index < batchStart || index >= batchStart + batch.count {
                batchStart = index
                let count = min(batchSize, plan.frameNumbers.count - index)
                let rendered: [(CGImage?, URL, String?)] = TwoDParallel.map(
                    count: count, threads: performance.resolvedThreads()
                ) { offset in
                    let frame = plan.frameNumbers[index + offset]
                    let url = framesDirectory.appendingPathComponent(
                        plan.fileName(forFrame: frame))
                    guard let image = renderFrame(
                        document: document, frame: frame,
                        width: plan.width, height: plan.height,
                        documentDirectory: documentDirectory,
                        cache: cache, performance: performance
                    ) else { return (nil, url, nil) }
                    do {
                        try writePNG(image, to: url)
                        return (image, url, nil)
                    } catch {
                        return (image, url, error.localizedDescription)
                    }
                }
                batch = rendered.map(\.0)
                for entry in rendered {
                    frameURLs.append(entry.1)
                    if batchError == nil { batchError = entry.2 }
                }
            }
            progress?(index + 1, plan.frameNumbers.count)
            return batch[index - batchStart]
        }

        let finalTempURL = TwoDAtomicReplace.temporaryURL(for: movieURL)
        let silentTempURL = audio.hasAudio
            ? TwoDAtomicReplace.temporaryURL(for: movieURL)
            : finalTempURL
        // Rendered mixdown WAV beside the destination, removed after
        // the mux (success or failure).
        let mixdownURL = movieURL.deletingLastPathComponent()
            .appendingPathComponent(
                ".\(movieURL.deletingPathExtension().lastPathComponent)"
                    + ".toon-mix-\(UUID().uuidString).wav")
        do {
            try writeMP4(
                frameCount: plan.frameNumbers.count, fps: plan.fps,
                width: plan.width, height: plan.height, to: silentTempURL
            ) { index in frame(at: index) }
            if let batchError {
                throw TwoDLookMediaError.renderFailed(batchError)
            }
            if audio.hasAudio {
                _ = try TwoDAudioMedia.renderMixdown(
                    document: document,
                    documentDirectory: documentDirectory,
                    startFrame: plan.frameNumbers.first ?? document.startFrame,
                    frameCount: plan.frameNumbers.count,
                    to: mixdownURL)
                try muxAudio(
                    videoURL: silentTempURL, audioURL: mixdownURL,
                    durationSeconds: Double(plan.frameNumbers.count) / plan.fps,
                    outputURL: finalTempURL)
                TwoDAtomicReplace.discard(silentTempURL)
                TwoDAtomicReplace.discard(mixdownURL)
            }
            try TwoDAtomicReplace.replace(
                temporary: finalTempURL, destination: movieURL)
        } catch {
            TwoDAtomicReplace.discard(finalTempURL)
            TwoDAtomicReplace.discard(mixdownURL)
            if silentTempURL != finalTempURL {
                TwoDAtomicReplace.discard(silentTempURL)
            }
            throw error
        }
        return MovieExport(
            plan: plan, movieURL: movieURL,
            frameURLs: frameURLs, audio: audio)
    }

    /// One scene in an episode assembly render.
    public struct EpisodeSceneRender {
        public var document: TwoDAnimationDocument
        public var documentDirectory: URL?
        public init(document: TwoDAnimationDocument, documentDirectory: URL?) {
            self.document = document
            self.documentDirectory = documentDirectory
        }
    }

    public struct EpisodeExport {
        public var movieURL: URL
        public var sceneCount: Int
        public var frameCount: Int
        public var audio: TwoDMovieAudioStatus
    }

    /// Assemble Episode: render every scene in order into one MP4
    /// (1280x720 default for speed), streaming frames so a whole
    /// episode never sits in memory. Each scene's audio tracks mix
    /// in at its cut (crossfade/master/normalize options); an
    /// explicit `audioURL` final mix overrides per-scene audio.
    @discardableResult
    public static func exportEpisode(
        scenes: [EpisodeSceneRender],
        movieURL: URL,
        width: Int = 1280,
        height: Int = 720,
        fps: Double = 24,
        audioURL: URL? = nil,
        crossfadeFrames: Int = 12,
        masterVolume: Float = 1,
        normalize: Bool = false,
        loudnessTarget: TwoDAudioLoudnessTarget = .none,
        overwrite: Bool = false,
        progress: ((Int, Int) -> Void)? = nil
    ) throws -> EpisodeExport {
        guard !scenes.isEmpty else {
            throw TwoDLookMediaError.renderFailed("no scenes to assemble")
        }
        if FileManager.default.fileExists(atPath: movieURL.path), !overwrite {
            throw TwoDLookMediaError.outputExists(movieURL)
        }
        try FileManager.default.createDirectory(
            at: movieURL.deletingLastPathComponent(),
            withIntermediateDirectories: true)
        // Flatten to (scene, frame) work items.
        var work: [(Int, Int)] = []
        for (index, scene) in scenes.enumerated() {
            for frame in scene.document.startFrame...scene.document.endFrame {
                work.append((index, frame))
            }
        }
        // Per-scene audio plan (offsets + cut crossfades). A final
        // mix file, when given, replaces per-scene audio entirely.
        let plan = TwoDAudioAssemblePlan.plan(
            sceneFrameCounts: scenes.map {
                $0.document.endFrame - $0.document.startFrame + 1
            },
            crossfadeFrames: crossfadeFrames,
            masterVolume: masterVolume, normalize: normalize,
            loudnessTarget: loudnessTarget)
        let anySceneAudio = audioURL != nil || scenes.contains {
            TwoDMovieAudioStatus.resolve(
                document: $0.document,
                documentDirectory: $0.documentDirectory).hasAudio
        }
        // Encode beside the destination, replace only on success:
        // a failed assembly must not destroy the previous episode.
        let finalTempURL = TwoDAtomicReplace.temporaryURL(for: movieURL)
        let silentURL = anySceneAudio
            ? TwoDAtomicReplace.temporaryURL(for: movieURL)
            : finalTempURL
        let mixdownURL = movieURL.deletingLastPathComponent()
            .appendingPathComponent(
                ".\(movieURL.deletingPathExtension().lastPathComponent)"
                    + ".toon-episode-mix-\(UUID().uuidString).wav")
        var audioStatus = TwoDMovieAudioStatus(
            hasAudio: false, fileName: nil,
            message: "none (no scene has audible audio; episode is silent)")
        // Batch-parallel rendering (0.13.0): the writer pulls frames in
        // order; each batch renders across all cores first, so memory
        // stays bounded (~4 batches of frames) on long episodes.
        let performance = TwoDPerformanceStore.settings
        let cache = TwoDImageCache(performance: performance)
        let batchSize = TwoDExportBatching.batchSize(
            threads: performance.resolvedThreads(), width: width, height: height)
        var batchStart = 0
        var batch: [CGImage?] = []
        do {
            try writeMP4(frameCount: work.count, fps: fps, width: width, height: height, to: silentURL) { index in
            if index < batchStart || index >= batchStart + batch.count {
                batchStart = index
                let count = min(batchSize, work.count - index)
                batch = TwoDParallel.map(
                    count: count, threads: performance.resolvedThreads()
                ) { offset in
                    let (sceneIndex, frame) = work[index + offset]
                    let scene = scenes[sceneIndex]
                    return renderFrame(
                        document: scene.document, frame: frame,
                        width: width, height: height,
                        documentDirectory: scene.documentDirectory,
                        cache: cache, performance: performance)
                }
            }
            progress?(index + 1, work.count)
            return batch[index - batchStart]
        }
            if let audioURL {
                try muxAudio(
                    videoURL: silentURL, audioURL: audioURL,
                    durationSeconds: Double(work.count) / fps,
                    outputURL: finalTempURL)
                TwoDAtomicReplace.discard(silentURL)
                audioStatus = TwoDMovieAudioStatus(
                    hasAudio: true,
                    fileName: audioURL.lastPathComponent,
                    message: "final mix muxed in "
                        + "(\(audioURL.lastPathComponent))")
            } else if anySceneAudio {
                let mix = try TwoDAudioMedia.renderEpisodeMixdown(
                    scenes: scenes.map {
                        (document: $0.document,
                         directory: $0.documentDirectory)
                    },
                    plan: plan, fps: fps, to: mixdownURL)
                audioStatus = mix.status
                try muxAudio(
                    videoURL: silentURL, audioURL: mixdownURL,
                    durationSeconds: Double(work.count) / fps,
                    outputURL: finalTempURL)
                TwoDAtomicReplace.discard(silentURL)
                TwoDAtomicReplace.discard(mixdownURL)
            }
            try TwoDAtomicReplace.replace(
                temporary: finalTempURL, destination: movieURL)
        } catch {
            TwoDAtomicReplace.discard(finalTempURL)
            TwoDAtomicReplace.discard(mixdownURL)
            if silentURL != finalTempURL {
                TwoDAtomicReplace.discard(silentURL)
            }
            throw error
        }
        return EpisodeExport(
            movieURL: movieURL, sceneCount: scenes.count,
            frameCount: work.count, audio: audioStatus)
    }

    /// Mix an audio file over a silent MP4 (trimmed/padded to the movie
    /// duration by the composition range). Synchronous wrapper around
    /// AVAssetExportSession, like the rest of this exporter.
    public static func muxAudio(
        videoURL: URL, audioURL: URL,
        durationSeconds: Double, outputURL: URL
    ) throws {
        let semaphore = DispatchSemaphore(value: 0)
        var failure: Error?
        Task {
            do {
                try await muxAudioAsync(
                    videoURL: videoURL, audioURL: audioURL,
                    durationSeconds: durationSeconds, outputURL: outputURL)
            } catch {
                failure = error
            }
            semaphore.signal()
        }
        semaphore.wait()
        if let failure { throw failure }
    }

    private static func muxAudioAsync(
        videoURL: URL, audioURL: URL,
        durationSeconds: Double, outputURL: URL
    ) async throws {
        let videoAsset = AVURLAsset(url: videoURL)
        guard let videoTrack = try await videoAsset
            .loadTracks(withMediaType: .video).first else {
            throw TwoDLookMediaError.renderFailed("assembled movie has no video track")
        }
        let audioAsset = AVURLAsset(url: audioURL)
        guard let audioTrack = try await audioAsset
            .loadTracks(withMediaType: .audio).first else {
            throw TwoDLookMediaError.renderFailed(
                "audio file has no readable audio track: \(audioURL.path)")
        }
        let composition = AVMutableComposition()
        guard let compVideo = composition.addMutableTrack(
                withMediaType: .video,
                preferredTrackID: kCMPersistentTrackID_Invalid),
              let compAudio = composition.addMutableTrack(
                withMediaType: .audio,
                preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw TwoDLookMediaError.renderFailed("could not create composition tracks")
        }
        let duration = CMTime(seconds: durationSeconds, preferredTimescale: 60_000)
        try compVideo.insertTimeRange(
            CMTimeRange(start: .zero, duration: duration), of: videoTrack, at: .zero)
        let audioDuration = try await audioAsset.load(.duration)
        let audioRange = CMTimeRange(
            start: .zero, duration: CMTimeMinimum(duration, audioDuration))
        if audioRange.duration > .zero {
            try compAudio.insertTimeRange(audioRange, of: audioTrack, at: .zero)
        }
        guard let exporter = AVAssetExportSession(
            asset: composition, presetName: AVAssetExportPresetHighestQuality
        ) else {
            throw TwoDLookMediaError.renderFailed("could not create export session")
        }
        exporter.outputURL = outputURL
        exporter.outputFileType = .mp4
        exporter.shouldOptimizeForNetworkUse = true
        await exporter.export()
        guard exporter.status == .completed else {
            throw TwoDLookMediaError.renderFailed(
                exporter.error?.localizedDescription ?? "audio mux failed")
        }
    }

    private static func writeMP4(
        images: [CGImage], fps: Double, width: Int, height: Int, to url: URL
    ) throws {
        try writeMP4(frameCount: images.count, fps: fps, width: width,
                     height: height, to: url) { images[$0] }
    }

    private static func writeMP4(
        frameCount: Int, fps: Double, width: Int, height: Int, to url: URL,
        frameProvider: (Int) -> CGImage?
    ) throws {
        let writer: AVAssetWriter
        do {
            writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        } catch {
            throw TwoDLookMediaError.renderFailed(error.localizedDescription)
        }
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: max(
                    MovieExporter.bitRate(width: width, height: height, frameRate: Double(fps)), 1_000_000),
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            ],
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferCGImageCompatibilityKey as String: true,
                kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
            ])
        guard writer.canAdd(input) else {
            throw TwoDLookMediaError.renderFailed("video input is not supported")
        }
        writer.add(input)
        guard writer.startWriting() else {
            throw TwoDLookMediaError.renderFailed(
                writer.error?.localizedDescription ?? "writer start failed")
        }
        writer.startSession(atSourceTime: .zero)
        for index in 0..<frameCount {
            guard let image = frameProvider(index) else {
                throw TwoDLookMediaError.renderFailed("frame \(index) did not render")
            }
            while !input.isReadyForMoreMediaData {
                if writer.status == .failed {
                    throw TwoDLookMediaError.renderFailed(
                        writer.error?.localizedDescription ?? "writer failed")
                }
                Thread.sleep(forTimeInterval: 0.002)
            }
            guard let pool = adaptor.pixelBufferPool else {
                throw TwoDLookMediaError.renderFailed("no pixel buffer pool")
            }
            var buffer: CVPixelBuffer?
            guard CVPixelBufferPoolCreatePixelBuffer(
                kCFAllocatorDefault, pool, &buffer) == kCVReturnSuccess,
                  let buffer else {
                throw TwoDLookMediaError.renderFailed("pixel buffer creation failed")
            }
            CVPixelBufferLockBaseAddress(buffer, [])
            let context = CGContext(
                data: CVPixelBufferGetBaseAddress(buffer),
                width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue
                    | CGImageAlphaInfo.premultipliedFirst.rawValue)
            context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            CVPixelBufferUnlockBaseAddress(buffer, [])
            let time = CMTime(seconds: Double(index) / fps, preferredTimescale: 60_000)
            guard adaptor.append(buffer, withPresentationTime: time) else {
                throw TwoDLookMediaError.renderFailed(
                    writer.error?.localizedDescription ?? "frame append failed")
            }
        }
        input.markAsFinished()
        let semaphore = DispatchSemaphore(value: 0)
        writer.finishWriting { semaphore.signal() }
        semaphore.wait()
        guard writer.status == .completed else {
            throw TwoDLookMediaError.renderFailed(
                writer.error?.localizedDescription ?? "movie finalization failed")
        }
    }
}

// MARK: - MCP media-tool runner (shared by live app + headless executor)

/// Intercepts the look-pipeline tools that need real media work.
/// Returns nil when the tool is not a media tool, or when no file path
/// was given (the core session then returns its plan-only result).
public enum TwoDLookToolRunner {
    public static func run(
        tool: String,
        arguments: [String: Any],
        session: inout TwoDStudioSession
    ) async throws -> Any? {
        switch tool {
        case "studio_2d_import_video":
            guard let path = string(arguments, "path") else { return nil }
            return try await importVideo(path: path, arguments: arguments, session: &session)
        case "studio_2d_import_sheet":
            guard let path = string(arguments, "path") else { return nil }
            return try importSheet(path: path, arguments: arguments, session: &session)
        case "studio_2d_export_movie":
            guard let path = string(arguments, "path") else { return nil }
            return try exportMovie(path: path, arguments: arguments, session: &session)
        case "studio_2d_render_preview":
            return try renderPreview(arguments: arguments, session: &session)
        case "studio_2d_continuity_check":
            return try continuityCheck(arguments: arguments, session: &session)
        case "studio_2d_render_passes":
            return try renderPasses(arguments: arguments, session: &session)
        case "studio_2d_add_text":
            return try addText(arguments: arguments, session: &session)
        case "studio_2d_flood_fill":
            // Decode the cel's raster images (JPEG/PNG via ImageIO) so
            // headless flood fill works on imported cels at full stage
            // resolution, then run the core session tool.
            prepareFloodFill(arguments: arguments, session: &session)
            return try session.execute(tool: tool, arguments: arguments)
        default:
            return try runEditing(tool: tool, arguments: arguments, session: &session)
        }
    }


    // MARK: Text / title cards

    /// studio_2d_add_text: renders styled text (font, size, fill, outline,
    /// drop shadow, tracking, rotation) with CoreText to a transparent PNG
    /// under <scene>/generated/ and imports it as a raster cel on the named
    /// layer, so titles and captions ride the normal raster/camera/export
    /// pipeline and appear identically in the app and headless render.
    private static func addText(
        arguments: [String: Any], session: inout TwoDStudioSession
    ) throws -> Any {
        guard let document = session.document else {
            throw TwoDSceneBuilderError.invalid(
                "no 2D document is open; create or open a scene before adding text")
        }
        guard let text = string(arguments, "text"),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw TwoDSceneBuilderError.invalid("text is required")
        }
        let layerName = string(arguments, "layer") ?? "Text"
        let frame = int(arguments, "frame") ?? document.startFrame
        let hold = int(arguments, "hold") ?? 12
        guard hold >= 1 else {
            throw TwoDSceneBuilderError.invalid("hold must be at least 1 frame")
        }
        let fontSize = max(4, double(arguments, "size") ?? 120)
        let requestedFont = string(arguments, "font") ?? "AvenirNext-HeavyItalic"
        let tracking = double(arguments, "tracking") ?? 0
        let rotation = double(arguments, "rotation") ?? 0
        let outlineWidth = max(0, double(arguments, "outline_width") ?? 0)
        let opacity = double(arguments, "opacity") ?? 1
        guard (0...1).contains(opacity) else {
            throw TwoDSceneBuilderError.invalid("opacity must be 0...1")
        }
        let fill = try textColor(
            arguments["color"], fallback: "#FFFFFF", palette: document.palette)
        let outline = try textColor(
            arguments["outline_color"], fallback: "#0B1114", palette: document.palette)
        let shadow: CGColor?
        if arguments["shadow_color"] != nil {
            shadow = try textColor(
                arguments["shadow_color"], fallback: "#000000CC", palette: document.palette)
        } else { shadow = nil }
        let shadowOffset: CGSize
        if arguments["shadow_offset"] != nil {
            let offset = try pointArgument(arguments, "shadow_offset")
            shadowOffset = CGSize(width: offset.x, height: offset.y)
        } else {
            shadowOffset = .zero
        }
        let rendered = try renderTextImage(
            text: text, fontName: requestedFont, fontSize: CGFloat(fontSize),
            fill: fill, outline: outlineWidth > 0 ? outline : nil,
            outlineWidth: CGFloat(outlineWidth),
            shadow: shadow, shadowOffset: shadowOffset,
            tracking: CGFloat(tracking), rotationDegrees: CGFloat(rotation))
        let directory: URL
        if let output = string(arguments, "output_directory") {
            directory = try absoluteURL(output)
        } else if let documentURL = session.documentURL {
            directory = documentURL.deletingLastPathComponent()
                .appendingPathComponent("generated", isDirectory: true)
        } else {
            directory = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
                .appendingPathComponent("ToonStudioText", isDirectory: true)
        }
        let slug = String(text.lowercased().map {
            $0.isLetter || $0.isNumber ? $0 : "-"
        }).split(separator: "-").joined(separator: "-").prefix(28)
        let tag = String(UInt32(truncatingIfNeeded: abs(
            text.hashValue ^ Int(fontSize) ^ frame.hashValue ^ Int(tracking * 10))), radix: 16)
        let fileName = "text-\(slug.isEmpty ? "title" : String(slug))-f\(String(format: "%04d", frame))-\(tag).png"
        let fileURL = directory.appendingPathComponent(fileName)
        try TwoDLookMedia.writePNG(rendered.image, to: fileURL)

        let exists = (try? document.layerID(namedOrID: layerName)) != nil
        if !exists {
            var layerArgs: [String: Any] = [
                "name": layerName, "kind": "drawing", "with_cel": false,
            ]
            if let parallax = double(arguments, "parallax") {
                layerArgs["parallax"] = parallax
            }
            _ = try session.execute(tool: "studio_2d_add_layer", arguments: layerArgs)
        }
        let width = Double(rendered.image.width)
        let height = Double(rendered.image.height)
        let x = double(arguments, "x") ?? ((Double(document.width) - width) / 2).rounded()
        let y = double(arguments, "y") ?? ((Double(document.height) - height) / 2).rounded()
        let imported = try session.execute(
            tool: "studio_2d_import_raster",
            arguments: [
                "layer": layerName, "path": fileURL.path, "frame": frame,
                "hold": hold, "x": x, "y": y,
                "width": width, "height": height, "opacity": opacity,
            ]) as? [String: Any] ?? [:]
        return [
            "text": text,
            "layer": layerName,
            "layer_created": !exists,
            "image_path": fileURL.path,
            "stored_path": imported["stored_paths"] ?? NSNull(),
            "frame": frame,
            "hold_frames": hold,
            "x": x,
            "y": y,
            "width": width,
            "height": height,
            "font": rendered.fontName,
            "rotation": rotation,
            "opacity": opacity,
            "end_frame": imported["end_frame"] ?? document.endFrame,
        ] as [String: Any]
    }

    private struct RenderedText {
        var image: CGImage
        var fontName: String
    }

    private static func renderTextImage(
        text: String, fontName: String, fontSize: CGFloat,
        fill: CGColor, outline: CGColor?, outlineWidth: CGFloat,
        shadow: CGColor?, shadowOffset: CGSize,
        tracking: CGFloat, rotationDegrees: CGFloat
    ) throws -> RenderedText {
        let font = CTFontCreateWithName(fontName as CFString, fontSize, nil)
        let resolvedName = CTFontCopyPostScriptName(font) as String
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): fill,
            NSAttributedString.Key(kCTKernAttributeName as String): tracking,
        ]
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(string: text, attributes: attributes))
        let glyphBounds = CTLineGetBoundsWithOptions(line, [.useGlyphPathBounds])
        guard glyphBounds.width > 0, glyphBounds.height > 0 else {
            throw TwoDSceneBuilderError.invalid("text \"\(text)\" has no drawable glyphs")
        }
        let pad = ceil(outlineWidth + max(abs(shadowOffset.width), abs(shadowOffset.height)) + 10)
        let baseWidth = Int(ceil(glyphBounds.width + pad * 2))
        let baseHeight = Int(ceil(glyphBounds.height + pad * 2))
        guard let context = CGContext(
            data: nil, width: baseWidth, height: baseHeight,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw TwoDLookMediaError.renderFailed("text context failed") }
        let baseline = CGPoint(
            x: pad - glyphBounds.origin.x, y: pad - glyphBounds.origin.y)
        if let shadow {
            context.saveGState()
            // Stage y points down; CG y points up.
            context.setShadow(
                offset: CGSize(width: shadowOffset.width, height: -shadowOffset.height),
                blur: max(2, outlineWidth), color: shadow)
            context.setFillColor(fill)
            context.textPosition = baseline
            CTLineDraw(line, context)
            context.restoreGState()
        }
        if let outline, outlineWidth > 0 {
            // Stroke pass first, then fill on top: a thick outline must
            // frame the glyph, not eat the fill of thin small text.
            context.setStrokeColor(outline)
            context.setLineWidth(outlineWidth * 2)
            context.setLineJoin(.round)
            context.setLineCap(.round)
            context.setTextDrawingMode(.stroke)
            context.textPosition = baseline
            CTLineDraw(line, context)
        }
        context.setFillColor(fill)
        context.setTextDrawingMode(.fill)
        context.textPosition = baseline
        CTLineDraw(line, context)
        guard let base = context.makeImage() else {
            throw TwoDLookMediaError.renderFailed("text image failed")
        }
        guard abs(rotationDegrees) > 0.01 else {
            return RenderedText(image: base, fontName: resolvedName)
        }
        // Rotate clockwise (stage convention) into a box that fits the turn.
        let radians = rotationDegrees * .pi / 180
        let w = CGFloat(baseWidth), h = CGFloat(baseHeight)
        let outW = Int(ceil(abs(w * cos(radians)) + abs(h * sin(radians))))
        let outH = Int(ceil(abs(w * sin(radians)) + abs(h * cos(radians))))
        guard let rotated = CGContext(
            data: nil, width: outW, height: outH,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw TwoDLookMediaError.renderFailed("rotated text context failed") }
        rotated.translateBy(x: CGFloat(outW) / 2, y: CGFloat(outH) / 2)
        rotated.rotate(by: -radians)
        rotated.draw(base, in: CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
        guard let out = rotated.makeImage() else {
            throw TwoDLookMediaError.renderFailed("rotated text image failed")
        }
        return RenderedText(image: out, fontName: resolvedName)
    }

    private static func textColor(
        _ value: Any?, fallback hex: String, palette: TwoDPalette
    ) throws -> CGColor {
        if value == nil {
            return try textColor(hex, palette: palette)
        }
        if let string = value as? String {
            if let named = palette.color(named: string) {
                return try textColor(named.hex, palette: palette)
            }
            return try textColor(string, palette: palette)
        }
        if let numbers = value as? [Any], numbers.count == 3 || numbers.count == 4 {
            let components = numbers.compactMap { ($0 as? NSNumber)?.doubleValue }
            guard components.count == numbers.count,
                  components.allSatisfy({ (0...1).contains($0) }) else {
                throw TwoDSceneBuilderError.invalid(
                    "text color arrays must be [r, g, b] or [r, g, b, a] with components 0...1")
            }
            return CGColor(
                srgbRed: components[0], green: components[1], blue: components[2],
                alpha: components.count == 4 ? components[3] : 1)
        }
        throw TwoDSceneBuilderError.invalid(
            "text color must be #RRGGBB / #RRGGBBAA, a palette name, or [r, g, b, a]")
    }

    private static func textColor(_ hex: String, palette: TwoDPalette) throws -> CGColor {
        var text = hex.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6 || text.count == 8,
              let value = UInt64(text, radix: 16) else {
            throw TwoDSceneBuilderError.invalid(
                "text color \"\(hex)\" is not #RRGGBB or #RRGGBBAA hex or a palette name")
        }
        let r, g, b, a: Double
        if text.count == 8 {
            r = Double((value >> 24) & 0xFF) / 255
            g = Double((value >> 16) & 0xFF) / 255
            b = Double((value >> 8) & 0xFF) / 255
            a = Double(value & 0xFF) / 255
        } else {
            r = Double((value >> 16) & 0xFF) / 255
            g = Double((value >> 8) & 0xFF) / 255
            b = Double(value & 0xFF) / 255
            a = 1
        }
        return CGColor(srgbRed: r, green: g, blue: b, alpha: a)
    }

    private static func pointArgument(
        _ arguments: [String: Any], _ key: String
    ) throws -> (x: Double, y: Double) {
        guard let raw = arguments[key] else {
            throw TwoDSceneBuilderError.invalid("missing \(key)")
        }
        if let numbers = raw as? [Any], numbers.count == 2,
           let x = (numbers[0] as? NSNumber)?.doubleValue,
           let y = (numbers[1] as? NSNumber)?.doubleValue {
            return (x, y)
        }
        throw TwoDSceneBuilderError.invalid("\(key) must be [x, y]")
    }

    // MARK: Visual feedback tools

    private static func previewOptions(
        _ arguments: [String: Any], document: TwoDAnimationDocument
    ) throws -> TwoDLookMedia.RenderOptions {
        var options = TwoDLookMedia.RenderOptions()
        options.applyLook = bool(arguments, "look") ?? true
        options.transparentBackground = bool(arguments, "transparent") ?? false
        options.onionSkin = bool(arguments, "onion") ?? false
        if let solo = string(arguments, "solo_layer") ?? string(arguments, "solo_layer_id") {
            options.soloLayerID = try document.layerID(namedOrID: solo)
        }
        return options
    }

    private static func encodeImage(
        _ image: CGImage, format: String
    ) -> (data: Data, mime: String)? {
        let data = NSMutableData()
        let type = format == "jpeg" ? UTType.jpeg : UTType.png
        guard let dest = CGImageDestinationCreateWithData(
            data, type.identifier as CFString, 1, nil) else { return nil }
        let props: [CFString: Any] = format == "jpeg"
            ? [kCGImageDestinationLossyCompressionQuality: 0.85] : [:]
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return (data as Data, format == "jpeg" ? "image/jpeg" : "image/png")
    }

    /// studio_2d_render_preview: one frame or a contact sheet with
    /// frame numbers, returned as base64 image content + file path
    /// so an agent can inspect, revise, and re-render.
    private static func renderPreview(
        arguments: [String: Any], session: inout TwoDStudioSession
    ) throws -> Any {
        guard let document = session.document else {
            throw TwoDSceneBuilderError.invalid("no 2D document is open")
        }
        let frames = TwoDPreviewPlan.frames(
            document: document, frame: int(arguments, "frame"),
            startFrame: int(arguments, "start_frame"),
            endFrame: int(arguments, "end_frame"),
            every: int(arguments, "every"))
        let scale = min(2, max(0.1, double(arguments, "scale") ?? 0.5))
        let cellW = max(16, Int(Double(document.width) * scale))
        let cellH = max(16, Int(Double(document.height) * scale))
        let options = try previewOptions(arguments, document: document)
        let directory = session.documentURL?.deletingLastPathComponent()
        let cache = TwoDImageCache(performance: session.performance)
        var cells: [(frame: Int, image: CGImage)] = []
        for frame in frames {
            guard let image = TwoDLookMedia.renderFrame(
                document: document, frame: frame, width: cellW, height: cellH,
                documentDirectory: directory, cache: cache,
                performance: session.performance, options: options)
            else {
                throw TwoDLookMediaError.renderFailed("preview frame \(frame) failed")
            }
            cells.append((frame, gridSpacing(arguments).flatMap {
                gridOverlay(image, document: document, frame: frame, spacing: $0)
            } ?? image))
        }
        let format = (string(arguments, "format") ?? "png").lowercased()
        let output: CGImage
        if cells.count == 1 {
            output = cells[0].image
        } else {
            let grid = TwoDPreviewPlan.grid(
                count: cells.count, columns: int(arguments, "columns"))
            let labelH = 28, pad = 6
            let sheetW = grid.columns * cellW + (grid.columns + 1) * pad
            let sheetH = grid.rows * (cellH + labelH) + (grid.rows + 1) * pad
            guard let context = CGContext(
                data: nil, width: sheetW, height: sheetH,
                bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { throw TwoDLookMediaError.renderFailed("contact sheet context failed") }
            context.setFillColor(red: 0.08, green: 0.09, blue: 0.11, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: sheetW, height: sheetH))
            for (index, cell) in cells.enumerated() {
                let col = index % grid.columns, row = index / grid.columns
                let x = pad + col * (cellW + pad)
                // CG y-up: first row at top.
                let yTop = sheetH - pad - row * (cellH + labelH + pad)
                context.draw(cell.image, in: CGRect(
                    x: x, y: yTop - cellH, width: cellW, height: cellH))
                drawFrameLabel(
                    "f\(cell.frame)", context: context,
                    x: x + 4, y: yTop - cellH - labelH + 8)
            }
            guard let sheet = context.makeImage() else {
                throw TwoDLookMediaError.renderFailed("contact sheet failed")
            }
            output = sheet
        }
        guard let encoded = encodeImage(output, format: format) else {
            throw TwoDLookMediaError.renderFailed("preview encode failed")
        }
        var result: [String: Any] = [
            "status": "rendered",
            "frames": frames,
            "contact_sheet": cells.count > 1,
            "width": output.width, "height": output.height,
            "mime_type": encoded.mime,
            "image_base64": encoded.data.base64EncodedString(),
        ]
        if let path = string(arguments, "output_path") {
            let url = try absoluteURL(path)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try encoded.data.write(to: url, options: .atomic)
            result["path"] = url.path
        }
        return result
    }

    /// `grid`: true (100 px) or a stage-pixel spacing (>= 20).
    private static func gridSpacing(_ arguments: [String: Any]) -> Double? {
        if let flag = arguments["grid"] as? Bool { return flag ? 100 : nil }
        guard let value = double(arguments, "grid"), value > 0 else { return nil }
        return max(20, value)
    }

    /// Draws stage-pixel grid lines (through the frame's camera) with
    /// coordinate labels every other line, so an agent can read where
    /// things sit and which numbers to change.
    static func gridOverlay(
        _ image: CGImage, document: TwoDAnimationDocument, frame: Int, spacing: Double
    ) -> CGImage? {
        let w = image.width, h = image.height
        guard let context = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let sx = Double(w) / Double(document.width)
        let sy = Double(h) / Double(document.height)
        func pixel(_ x: Double, _ y: Double) -> CGPoint {
            let cam = document.cameraPoint(
                TwoDPoint(Float(x), Float(y)), parallaxFactor: 1, atFrame: frame)
            return CGPoint(x: Double(cam.x) * sx, y: Double(h) - Double(cam.y) * sy)
        }
        // Cover the whole visible area even when the camera has panned.
        let pad = Double(max(document.width, document.height))
        let lo = -pad, hiX = Double(document.width) + pad, hiY = Double(document.height) + pad
        var lines: [(a: CGPoint, b: CGPoint, major: Bool, value: Int, vertical: Bool)] = []
        var v = (lo / spacing).rounded(.down) * spacing
        while v <= max(hiX, hiY) {
            let major = Int((v / spacing).rounded()) % 2 == 0
            if v <= hiX { lines.append((pixel(v, lo), pixel(v, hiY), major, Int(v), true)) }
            if v <= hiY { lines.append((pixel(lo, v), pixel(hiX, v), major, Int(v), false)) }
            v += spacing
        }
        context.setLineWidth(1)
        for line in lines {
            context.setStrokeColor(
                red: 1, green: 0.2, blue: 0.75, alpha: line.major ? 0.55 : 0.28)
            context.move(to: line.a)
            context.addLine(to: line.b)
            context.strokePath()
        }
        // Labels along the top (x) and left (y) edges of the image.
        for line in lines where line.major && line.value >= 0 {
            let text = "\(line.value)"
            let labelW = text.count * 12 + 4
            let point: CGPoint
            if line.vertical {
                let x = line.a.x + (line.b.x - line.a.x) * (Double(h) - 4 - line.a.y) / max(1e-6, line.b.y - line.a.y)
                point = CGPoint(x: x + 2, y: Double(h) - 22)
            } else {
                let y = line.a.y + (line.b.y - line.a.y) * (2 - line.a.x) / max(1e-6, line.b.x - line.a.x)
                point = CGPoint(x: 2, y: y - 18)
            }
            guard point.x >= 0, point.x < Double(w) - Double(labelW),
                  point.y >= 0, point.y < Double(h) - 18 else { continue }
            context.setFillColor(red: 0, green: 0, blue: 0, alpha: 0.6)
            context.fill(CGRect(x: point.x - 2, y: point.y - 2, width: Double(labelW), height: 19))
            drawFrameLabel(text, context: context, x: Int(point.x), y: Int(point.y))
        }
        return context.makeImage()
    }

    /// Tiny 3x5 bitmap digits for contact-sheet frame labels
    /// (no AppKit/CoreText dependency in the media runner).
    private static func drawFrameLabel(
        _ text: String, context: CGContext, x: Int, y: Int
    ) {
        let glyphs: [Character: [String]] = [
            "f": ["011", "100", "110", "100", "100"],
            "0": ["111", "101", "101", "101", "111"],
            "1": ["010", "110", "010", "010", "111"],
            "2": ["111", "001", "111", "100", "111"],
            "3": ["111", "001", "011", "001", "111"],
            "4": ["101", "101", "111", "001", "001"],
            "5": ["111", "100", "111", "001", "111"],
            "6": ["111", "100", "111", "101", "111"],
            "7": ["111", "001", "010", "010", "010"],
            "8": ["111", "101", "111", "101", "111"],
            "9": ["111", "101", "111", "001", "111"],
        ]
        context.setFillColor(red: 0.95, green: 0.75, blue: 0.35, alpha: 1)
        var cursorX = x
        let px = 3
        for char in text {
            guard let glyph = glyphs[char] else { cursorX += 4 * px; continue }
            for (row, line) in glyph.enumerated() {
                for (col, bit) in line.enumerated() where bit == "1" {
                    context.fill(CGRect(
                        x: cursorX + col * px,
                        y: y + (4 - row) * px, width: px, height: px))
                }
            }
            cursorX += 4 * px
        }
    }

    /// studio_2d_continuity_check: renders sampled frames small and
    /// runs image-aware stats (palette/luminance/silhouette/framing/
    /// background) between consecutive drawings.
    private static func continuityCheck(
        arguments: [String: Any], session: inout TwoDStudioSession
    ) throws -> Any {
        guard let document = session.document else {
            throw TwoDSceneBuilderError.invalid("no 2D document is open")
        }
        let frames = TwoDPreviewPlan.frames(
            document: document, frame: nil,
            startFrame: int(arguments, "start_frame"),
            endFrame: int(arguments, "end_frame"),
            every: int(arguments, "every") ?? 2)
        let directory = session.documentURL?.deletingLastPathComponent()
        let cache = TwoDImageCache(performance: session.performance)
        var options = TwoDLookMedia.RenderOptions()
        options.applyLook = bool(arguments, "look") ?? false
        var stats: [TwoDFrameStats] = []
        for frame in frames {
            guard let image = TwoDLookMedia.renderFrame(
                document: document, frame: frame, width: 320, height: 180,
                documentDirectory: directory, cache: cache,
                performance: session.performance, options: options),
                  let buffer = TwoDLookMedia.rgbaBuffer(from: image),
                  let stat = TwoDFrameStats.measure(frame: frame, buffer: buffer)
            else { continue }
            stats.append(stat)
        }
        var thresholds = TwoDContinuityCheck.Thresholds()
        if let v = double(arguments, "palette_threshold") { thresholds.paletteDistance = v }
        if let v = double(arguments, "luminance_threshold") { thresholds.luminanceJump = v }
        let warnings = TwoDContinuityCheck.analyze(stats, thresholds: thresholds)
        return [
            "status": "checked",
            "frames_checked": stats.map(\.frame),
            "warning_count": warnings.count,
            "warnings": warnings.map {
                ["kind": $0.kind, "from_frame": $0.fromFrame,
                 "to_frame": $0.toFrame, "message": $0.message,
                 "value": $0.value] as [String: Any]
            },
            "director_suggestions": TwoDContinuityCheck.suggestions(warnings).map {
                ["id": $0.id, "severity": $0.severity.rawValue,
                 "title": $0.title, "detail": $0.detail] as [String: Any]
            },
        ] as [String: Any]
    }

    /// studio_2d_render_passes: transparent PNG per layer/group so
    /// one element can be revised without regenerating the frame.
    private static func renderPasses(
        arguments: [String: Any], session: inout TwoDStudioSession
    ) throws -> Any {
        guard let document = session.document else {
            throw TwoDSceneBuilderError.invalid("no 2D document is open")
        }
        let frame = int(arguments, "frame") ?? document.startFrame
        let scale = min(2, max(0.1, double(arguments, "scale") ?? 1))
        let width = max(16, Int(Double(document.width) * scale))
        let height = max(16, Int(Double(document.height) * scale))
        let outDir: URL
        if let path = string(arguments, "output_directory") {
            outDir = try absoluteURL(path)
        } else if let docURL = session.documentURL {
            outDir = docURL.deletingLastPathComponent()
                .appendingPathComponent("passes", isDirectory: true)
        } else {
            throw TwoDSceneBuilderError.invalid(
                "output_directory is required when the scene is unsaved")
        }
        try FileManager.default.createDirectory(
            at: outDir, withIntermediateDirectories: true)
        let only = string(arguments, "layer") ?? string(arguments, "layer_id")
        let directory = session.documentURL?.deletingLastPathComponent()
        let cache = TwoDImageCache(performance: session.performance)
        var passes: [[String: Any]] = []
        for layer in document.flattenedLayers.map(\.layer)
        where only == nil || layer.name == only || layer.id.uuidString == only {
            var options = TwoDLookMedia.RenderOptions()
            options.soloLayerID = layer.id
            options.transparentBackground = true
            options.applyLook = bool(arguments, "look") ?? false
            guard let image = TwoDLookMedia.renderFrame(
                document: document, frame: frame, width: width, height: height,
                documentDirectory: directory, cache: cache,
                performance: session.performance, options: options)
            else { continue }
            let name = TwoDLayerPassPlan.fileName(layerName: layer.name, frame: frame)
            let url = outDir.appendingPathComponent(name)
            try TwoDLookMedia.writePNG(image, to: url)
            let coverage = TwoDLookMedia.rgbaBuffer(from: image)?.alphaCoverage ?? 0
            passes.append([
                "layer": layer.name, "layer_id": layer.id.uuidString,
                "path": url.path, "alpha_coverage": coverage,
            ])
        }
        return ["status": "rendered", "frame": frame,
                "output_directory": outDir.path, "passes": passes] as [String: Any]
    }

    private static func prepareFloodFill(
        arguments: [String: Any], session: inout TwoDStudioSession
    ) {
        session.performance = TwoDPerformanceStore.settings
        guard let document = session.document else { return }
        let frame = int(arguments, "frame") ?? document.startFrame
        let layerName = string(arguments, "layer") ?? string(arguments, "layer_id")
        let layer = layerName.flatMap { name in
            document.layers.first { $0.name == name || $0.id.uuidString == name }
        } ?? document.layers.last
        guard let layer,
              let cel = document.resolvedCel(forLayer: layer.id, atFrame: frame)
        else { return }
        let directory = session.documentURL?.deletingLastPathComponent()
        let cache = TwoDImageCache(performance: session.performance)
        var buffers: [UUID: TwoDRGBABuffer] = [:]
        for image in cel.images {
            if let buffer = cache.decodedBuffer(
                path: image.filePath, documentDirectory: directory) {
                buffers[image.id] = buffer
            }
        }
        session.rasterImageBuffers = buffers
    }

    private static func importVideo(
        path: String, arguments: [String: Any], session: inout TwoDStudioSession
    ) async throws -> Any {
        guard let document = session.document else {
            throw TwoDSceneBuilderError.invalid("no 2D document is open")
        }
        let videoURL = try absoluteURL(path)
        let baseName = string(arguments, "base_name")
            ?? videoURL.deletingPathExtension().lastPathComponent
        let directory = try outputDirectory(arguments, session: session, fallback: videoURL)
        let extraction = try await TwoDLookMedia.extractVideoFrames(
            videoURL: videoURL,
            into: directory,
            baseName: baseName,
            timelineFPS: document.fps,
            drawingFPS: double(arguments, "drawing_fps") ?? 12,
            startFrame: int(arguments, "frame") ?? document.startFrame
        )
        var forwarded = arguments
        forwarded["extracted_paths"] = extraction.frameURLs.map(\.path)
        forwarded["duration_seconds"] = extraction.plan.sourceDurationSeconds
        forwarded["source_fps"] = extraction.plan.sourceFPS
        forwarded["base_name"] = baseName
        if forwarded["layer"] == nil, forwarded["layer_id"] == nil {
            forwarded["layer_id"] = document.defaultImportLayer?.id.uuidString
        }
        var result = try session.execute(
            tool: "studio_2d_import_video", arguments: forwarded) as? [String: Any] ?? [:]
        result["video_path"] = videoURL.path
        result["frames_directory"] = directory.path
        result["source_duration_seconds"] = extraction.plan.sourceDurationSeconds
        return result
    }

    private static func importSheet(
        path: String, arguments: [String: Any], session: inout TwoDStudioSession
    ) throws -> Any {
        guard let document = session.document else {
            throw TwoDSceneBuilderError.invalid("no 2D document is open")
        }
        let imageURL = try absoluteURL(path)
        let baseName = string(arguments, "base_name")
            ?? imageURL.deletingPathExtension().lastPathComponent
        let directory = try outputDirectory(arguments, session: session, fallback: imageURL)
        let slicing = TwoDSheetSlicing(
            columns: int(arguments, "columns") ?? 4,
            rows: int(arguments, "rows") ?? 3,
            marginX: double(arguments, "margin_x") ?? 0.02,
            marginY: double(arguments, "margin_y") ?? 0.02,
            headerFraction: double(arguments, "header_fraction") ?? 0.09,
            labelFraction: double(arguments, "label_fraction") ?? 0.16,
            gutterFraction: double(arguments, "gutter_fraction") ?? 0.04
        )
        let panelURLs = try TwoDLookMedia.sliceSheet(
            imageURL: imageURL, into: directory,
            baseName: baseName, slicing: slicing)
        var forwarded = arguments
        forwarded["extracted_paths"] = panelURLs.map(\.path)
        if forwarded["layer"] == nil, forwarded["layer_id"] == nil {
            forwarded["layer_id"] = document.defaultImportLayer?.id.uuidString
        }
        var result = try session.execute(
            tool: "studio_2d_import_sheet", arguments: forwarded) as? [String: Any] ?? [:]
        result["sheet_path"] = imageURL.path
        result["panels_directory"] = directory.path
        return result
    }

    private static func exportMovie(
        path: String, arguments: [String: Any], session: inout TwoDStudioSession
    ) throws -> Any {
        guard let document = session.document else {
            throw TwoDSceneBuilderError.invalid("no 2D document is open")
        }
        let movieURL = try absoluteURL(path)
        guard let plan = TwoDMovieExportPlan.plan(
            document: document,
            startFrame: int(arguments, "start_frame"),
            endFrame: int(arguments, "end_frame"),
            width: int(arguments, "width"),
            height: int(arguments, "height")
        ) else {
            throw TwoDSceneBuilderError.invalid(
                "movie export range/size is invalid (width/height must be even)")
        }
        let framesDirectory: URL
        if let framesPath = string(arguments, "frames_directory") {
            framesDirectory = try absoluteURL(framesPath)
        } else {
            framesDirectory = movieURL.deletingLastPathComponent()
                .appendingPathComponent(
                    movieURL.deletingPathExtension().lastPathComponent + "-frames")
        }
        let assetDirectory: URL?
        if let directory = string(arguments, "asset_directory") {
            assetDirectory = URL(fileURLWithPath: directory, isDirectory: true).standardizedFileURL
        } else {
            assetDirectory = session.documentURL?.deletingLastPathComponent()
        }
        let export = try TwoDLookMedia.exportMovie(
            document: document, plan: plan, movieURL: movieURL,
            framesDirectory: framesDirectory,
            documentDirectory: assetDirectory,
            overwrite: bool(arguments, "overwrite") ?? false
        )
        return [
            "status": "exported",
            "movie_path": export.movieURL.path,
            "frames_directory": framesDirectory.path,
            "frames": export.frameURLs.count,
            "fps": plan.fps,
            "width": plan.width,
            "height": plan.height,
            "duration_seconds": plan.durationSeconds,
            "has_audio": export.audio.hasAudio,
            "audio_file": export.audio.fileName as Any? ?? NSNull(),
            "audio": export.audio.message,
            "audio_tracks": export.audio.trackCount,
            "audio_clips": export.audio.clipCount,
            "audio_audible_clips": export.audio.audibleClipCount,
            "audio_missing_clips": export.audio.missingClipCount,
            "audio_markers": document.audioTimeline.markers.count,
            "audio_master_volume": Double(document.audioTimeline.masterVolume),
            "audio_normalize": document.audioTimeline.normalizeOnExport,
        ] as [String: Any]
    }

    /// Extracted PNGs land beside the .toon2d (stored by filename in the
    /// document) unless output_directory says otherwise.
    private static func outputDirectory(
        _ arguments: [String: Any], session: TwoDStudioSession, fallback: URL
    ) throws -> URL {
        if let path = string(arguments, "output_directory") {
            return try absoluteURL(path)
        }
        if let documentURL = session.documentURL {
            return documentURL.deletingLastPathComponent()
        }
        return fallback.deletingLastPathComponent()
    }

    static func absoluteURL(_ path: String) throws -> URL {
        guard path.hasPrefix("/") else {
            throw TwoDSceneBuilderError.invalid("file paths must be absolute: \(path)")
        }
        return URL(fileURLWithPath: path).standardizedFileURL
    }

    static func string(_ arguments: [String: Any], _ key: String) -> String? {
        (arguments[key] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    static func int(_ arguments: [String: Any], _ key: String) -> Int? {
        (arguments[key] as? NSNumber)?.intValue
    }

    static func double(_ arguments: [String: Any], _ key: String) -> Double? {
        (arguments[key] as? NSNumber)?.doubleValue
    }

    static func bool(_ arguments: [String: Any], _ key: String) -> Bool? {
        arguments[key] as? Bool
    }
}
