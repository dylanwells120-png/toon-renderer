import CoreGraphics
import Foundation
import ToonCore

// MARK: - Editing tools that decode or encode media
//
// The macOS half of the editing tools in ToonCore: they need audio decoding,
// image files or the CoreGraphics renderer, so the core session cannot run
// them. Same rule as the session: a failed tool leaves the scene unchanged.

extension TwoDLookToolRunner {
    /// Every tool `run` can handle. Import/export tools without a `path`
    /// return nil from `run`; the core session then answers with a plan.
    public static let toolNames: Set<String> = TwoDStudioSession.mediaOnlyToolNames.union([
        "studio_2d_import_video", "studio_2d_import_sheet",
        "studio_2d_export_movie", "studio_2d_render_preview",
        "studio_2d_continuity_check", "studio_2d_render_passes",
        "studio_2d_flood_fill", "studio_2d_add_text",
    ])

    static func runEditing(
        tool: String, arguments: [String: Any], session: inout TwoDStudioSession
    ) throws -> Any? {
        switch tool {
        case "studio_2d_lip_sync": return try lipSync(arguments, &session)
        case "studio_2d_blend_inbetween": return try blendInbetween(arguments, &session)
        case "studio_2d_palette_cleanup": return try paletteCleanup(arguments, &session)
        case "studio_2d_smudge": return try smudge(arguments, &session)
        case "studio_2d_audio_export_wav": return try exportWAV(arguments, &session)
        case "studio_2d_assemble_episode": return try assembleEpisode(arguments)
        default: return nil
        }
    }

    // MARK: Shared helpers

    private static func openDocument(
        _ session: TwoDStudioSession
    ) throws -> TwoDAnimationDocument {
        guard let document = session.document else {
            throw TwoDSceneBuilderError.invalid("no 2D document is open")
        }
        return document
    }

    private static func layer(
        _ arguments: [String: Any], in document: TwoDAnimationDocument
    ) throws -> TwoDLayer {
        guard let reference = string(arguments, "layer") ?? string(arguments, "layer_id") else {
            throw TwoDSceneBuilderError.invalid("pass layer (exact name) or layer_id")
        }
        let id = try document.layerID(namedOrID: reference)
        guard let layer = document.layers.first(where: { $0.id == id }) else {
            throw TwoDSceneBuilderError.invalid("layer not found")
        }
        return layer
    }

    private static func rasterBuffer(
        _ cel: TwoDCel, directory: URL?, cache: TwoDImageCache
    ) throws -> (image: TwoDRasterImage, buffer: TwoDRGBABuffer) {
        guard let image = cel.images.first else {
            throw TwoDSceneBuilderError.invalid(
                "the cel at frame \(cel.frame) has no imported image; this tool works on raster cels")
        }
        guard let buffer = cache.decodedBuffer(
            path: image.filePath, documentDirectory: directory) else {
            throw TwoDSceneBuilderError.invalid("could not read the image \(image.filePath)")
        }
        return (image, buffer)
    }

    /// Writes a new file under <scene>/copilot-output/. The name is always
    /// unique: cels keep pointing at the images of earlier runs.
    private static func writeOutput(
        _ buffer: TwoDRGBABuffer, name: String, session: TwoDStudioSession
    ) throws -> URL {
        guard let documentURL = session.documentURL else {
            throw TwoDSceneBuilderError.invalid(
                "save the scene first with studio_2d_save; the new image is stored next to it")
        }
        guard let image = TwoDLookMedia.cgImage(from: buffer) else {
            throw TwoDLookMediaError.renderFailed("the image could not be created")
        }
        let url = documentURL.deletingLastPathComponent()
            .appendingPathComponent("copilot-output", isDirectory: true)
            .appendingPathComponent("\(name)_\(UUID().uuidString.prefix(8)).png")
        try TwoDLookMedia.writePNG(image, to: url)
        return url
    }

    private static func store(
        _ document: TwoDAnimationDocument, in session: inout TwoDStudioSession
    ) throws {
        try document.validate()
        session.adopt(document: document, url: session.documentURL, isDirty: true)
    }

    // MARK: Tools

    private static func lipSync(
        _ arguments: [String: Any], _ session: inout TwoDStudioSession
    ) throws -> Any {
        let source = try session.lipSyncSource(arguments)
        guard let url = TwoDAudioMedia.resolveURL(
            path: source.path,
            documentDirectory: session.documentURL?.deletingLastPathComponent()),
              FileManager.default.fileExists(atPath: url.path) else {
            throw TwoDSceneBuilderError.invalid("voice file not found: \(source.path)")
        }
        let audio = try TwoDAudioMedia.readMonoSamples(from: url)
        return try session.applyLipSync(
            arguments, source: source,
            samples: audio.samples, sampleRate: audio.sampleRate)
    }

    private static func blendInbetween(
        _ arguments: [String: Any], _ session: inout TwoDStudioSession
    ) throws -> Any {
        var document = try openDocument(session)
        let layer = try layer(arguments, in: document)
        let frame = int(arguments, "frame") ?? document.startFrame
        let amount = double(arguments, "amount") ?? 0.5
        guard (0...1).contains(amount) else {
            throw TwoDSceneBuilderError.invalid("amount must be 0...1")
        }
        let cels = layer.cels.sorted { $0.frame < $1.frame }
        guard let before = cels.last(where: { $0.frame <= frame }),
              let after = cels.first(where: { $0.frame > frame }) else {
            throw TwoDSceneBuilderError.invalid(
                "blend needs a cel at or before frame \(frame) and one after it; cels start at \(cels.map(\.frame))")
        }
        let performance = TwoDPerformanceStore.settings
        let directory = session.documentURL?.deletingLastPathComponent()
        let cache = TwoDImageCache(performance: performance)
        let first = try rasterBuffer(before, directory: directory, cache: cache)
        let second = try rasterBuffer(after, directory: directory, cache: cache)
        guard let blended = first.buffer.blendedParallel(
            with: second.buffer, t: amount, threads: performance.resolvedThreads()) else {
            throw TwoDSceneBuilderError.invalid(
                "the two images must be the same pixel size (\(first.buffer.width)x\(first.buffer.height) and \(second.buffer.width)x\(second.buffer.height))")
        }
        let output = try writeOutput(
            blended, name: "blend_\(before.frame)_\(after.frame)", session: session)
        let stored = session.storedPath(for: output)
        guard let inserted = document.insertRasterCelBetween(
            filePath: stored, layerID: layer.id,
            firstFrame: before.frame, secondFrame: after.frame) else {
            throw TwoDSceneBuilderError.invalid("the blended cel could not be inserted")
        }
        // Keep the source placement; the insert helper assumes full stage.
        if let layerIndex = document.layers.firstIndex(where: { $0.id == layer.id }),
           let celIndex = document.layers[layerIndex].cels.firstIndex(where: { $0.frame == inserted }),
           let imageIndex = document.layers[layerIndex].cels[celIndex].images
            .firstIndex(where: { $0.filePath == stored }) {
            document.layers[layerIndex].cels[celIndex].images[imageIndex].position = first.image.position
            document.layers[layerIndex].cels[celIndex].images[imageIndex].size = first.image.size
        }
        try store(document, in: &session)
        return [
            "layer_id": layer.id.uuidString, "inserted_frame": inserted,
            "blended_frames": [before.frame, after.frame],
            "image_path": output.path, "end_frame": document.endFrame,
            "note": "This is a crossfade, not a drawn inbetween; draw over it for real motion.",
        ] as [String: Any]
    }

    private static func paletteCleanup(
        _ arguments: [String: Any], _ session: inout TwoDStudioSession
    ) throws -> Any {
        var document = try openDocument(session)
        let layer = try layer(arguments, in: document)
        let frame = int(arguments, "frame") ?? document.startFrame
        guard let cel = layer.exposedCel(atFrame: frame) else {
            throw TwoDSceneBuilderError.invalid("no cel shows at frame \(frame) on that layer")
        }
        let performance = TwoDPerformanceStore.settings
        let source = try rasterBuffer(
            cel, directory: session.documentURL?.deletingLastPathComponent(),
            cache: TwoDImageCache(performance: performance))
        guard let cleaned = source.buffer.paletteCleanedParallel(
            palette: document.palette.colors,
            threads: performance.resolvedThreads()) else {
            throw TwoDSceneBuilderError.invalid("the scene palette is empty")
        }
        let output = try writeOutput(cleaned, name: "cleanup_\(cel.frame)", session: session)
        var name = "Cleanup"
        var suffix = 2
        while document.layers.contains(where: { $0.name == name }) {
            name = "Cleanup \(suffix)"
            suffix += 1
        }
        let cleanup = TwoDLayer(name: name, kind: .drawing)
        document.layers.append(cleanup)
        guard document.importRasterImage(
            TwoDRasterImage(
                filePath: session.storedPath(for: output),
                position: source.image.position, size: source.image.size),
            toLayer: cleanup.id, atFrame: cel.frame) else {
            throw TwoDSceneBuilderError.invalid("the cleaned cel could not be placed")
        }
        try store(document, in: &session)
        return [
            "layer": name, "layer_id": cleanup.id.uuidString,
            "frame": cel.frame, "image_path": output.path,
            "note": "The original cel is untouched; hide or delete the new layer to compare.",
        ] as [String: Any]
    }

    private static func smudge(
        _ arguments: [String: Any], _ session: inout TwoDStudioSession
    ) throws -> Any {
        var document = try openDocument(session)
        let layer = try layer(arguments, in: document)
        let frame = int(arguments, "frame") ?? document.startFrame
        guard let raw = arguments["points"] as? [[Any]], raw.count >= 2 else {
            throw TwoDSceneBuilderError.invalid("points must be at least two [x, y] stage pixels")
        }
        let points = try raw.map { pair -> TwoDPoint in
            guard pair.count == 2,
                  let x = (pair[0] as? NSNumber)?.floatValue,
                  let y = (pair[1] as? NSNumber)?.floatValue, x.isFinite, y.isFinite else {
                throw TwoDSceneBuilderError.invalid("points must be [x, y] stage pixels")
            }
            return TwoDPoint(x, y)
        }
        let size = double(arguments, "size") ?? 40
        let strength = double(arguments, "strength") ?? 0.6
        guard (2...500).contains(size), strength > 0, strength <= 1 else {
            throw TwoDSceneBuilderError.invalid("size must be 2...500 and strength above 0, up to 1")
        }
        guard let patch = TwoDLookMedia.smudgePatch(
            document: document, layerID: layer.id, frame: frame, path: points,
            radius: Float(size), strength: Float(strength),
            documentDirectory: session.documentURL?.deletingLastPathComponent()) else {
            throw TwoDSceneBuilderError.invalid("the path does not touch the stage")
        }
        guard document.addPatch(patch, onLayer: layer.id, atFrame: frame) else {
            throw TwoDSceneBuilderError.invalid(
                "that layer cannot hold paint; use a drawing or cutout layer and a frame inside the scene")
        }
        try store(document, in: &session)
        return [
            "layer_id": layer.id.uuidString, "frame": frame,
            "patch": ["x": Double(patch.x), "y": Double(patch.y),
                      "width": patch.width, "height": patch.height] as [String: Any],
        ] as [String: Any]
    }

    private static func exportWAV(
        _ arguments: [String: Any], _ session: inout TwoDStudioSession
    ) throws -> Any {
        let document = try openDocument(session)
        guard let path = string(arguments, "path") else {
            throw TwoDSceneBuilderError.invalid("path is required")
        }
        let url = try absoluteURL(path)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let mix = try TwoDAudioMedia.exportWAVMixdown(
            document: document,
            documentDirectory: session.documentURL?.deletingLastPathComponent(),
            to: url, overwrite: bool(arguments, "overwrite") ?? false)
        return [
            "path": mix.url.path, "duration_seconds": mix.durationSeconds,
            "peak": Double(mix.peak), "clipped_samples": mix.clippedSamples,
            "has_audio": mix.status.hasAudio, "audio": mix.status.message,
            "missing_clips": mix.status.missingClipCount,
            "loudness": mix.loudness?.summary as Any? ?? NSNull(),
        ] as [String: Any]
    }

    private static func assembleEpisode(_ arguments: [String: Any]) throws -> Any {
        guard let path = string(arguments, "path") else {
            throw TwoDSceneBuilderError.invalid("path (the output .mp4) is required")
        }
        guard let scenePaths = arguments["scenes"] as? [String], !scenePaths.isEmpty else {
            throw TwoDSceneBuilderError.invalid("scenes must list absolute .toon2d paths in story order")
        }
        let scenes = try scenePaths.map { path -> TwoDLookMedia.EpisodeSceneRender in
            let url = try absoluteURL(path)
            return .init(
                document: try TwoDAnimationDocument.load(from: url),
                documentDirectory: url.deletingLastPathComponent())
        }
        let width = int(arguments, "width") ?? 1280
        let height = int(arguments, "height") ?? 720
        guard (16...7680).contains(width), (16...7680).contains(height),
              width.isMultiple(of: 2), height.isMultiple(of: 2) else {
            throw TwoDSceneBuilderError.invalid("width and height must be even and 16...7680")
        }
        let fps = double(arguments, "fps") ?? scenes[0].document.fps
        guard (1...120).contains(fps) else {
            throw TwoDSceneBuilderError.invalid("fps must be 1...120")
        }
        let target: TwoDAudioLoudnessTarget
        if let raw = string(arguments, "loudness_target") {
            guard let named = TwoDAudioLoudnessTarget(rawValue: raw.lowercased()) else {
                throw TwoDSceneBuilderError.invalid(
                    "loudness_target must be \(TwoDAudioLoudnessTarget.allCases.map(\.rawValue).joined(separator: ", "))")
            }
            target = named
        } else {
            target = .none
        }
        let volume = double(arguments, "master_volume") ?? 1
        let crossfade = int(arguments, "crossfade_frames") ?? 12
        guard (0...2).contains(volume), (0...240).contains(crossfade) else {
            throw TwoDSceneBuilderError.invalid("master_volume must be 0...2 and crossfade_frames 0...240")
        }
        let movie = try TwoDLookMedia.exportEpisode(
            scenes: scenes, movieURL: try absoluteURL(path),
            width: width, height: height, fps: fps,
            audioURL: try string(arguments, "audio_path").map { try absoluteURL($0) },
            crossfadeFrames: crossfade, masterVolume: Float(volume),
            normalize: bool(arguments, "normalize") ?? true,
            loudnessTarget: target,
            overwrite: bool(arguments, "overwrite") ?? false)
        return [
            "movie_path": movie.movieURL.path, "scene_count": movie.sceneCount,
            "frame_count": movie.frameCount,
            "duration_seconds": Double(movie.frameCount) / fps,
            "has_audio": movie.audio.hasAudio, "audio": movie.audio.message,
        ] as [String: Any]
    }
}

extension TwoDLookMedia {
    /// Smears the cel's paint along `path` (stage pixels) and returns the
    /// changed area as a patch. Nil when nothing was touched.
    public static func smudgePatch(
        document: TwoDAnimationDocument, layerID: UUID, frame: Int,
        path: [TwoDPoint], radius: Float, strength: Float,
        documentDirectory: URL?
    ) -> TwoDRasterPatch? {
        guard var buffer = renderCelBuffer(
            document: document, layerID: layerID, frame: frame,
            documentDirectory: documentDirectory),
              TwoDSmudge.apply(
                to: &buffer, path: path, radius: max(radius, 2), strength: strength) > 0
        else { return nil }
        // Crop to the path bounds + radius so the patch stays small.
        let xs = path.map(\.x), ys = path.map(\.y)
        let minX = max(Int((xs.min() ?? 0) - radius - 2), 0)
        let minY = max(Int((ys.min() ?? 0) - radius - 2), 0)
        let maxX = min(Int((xs.max() ?? 0) + radius + 2), buffer.width - 1)
        let maxY = min(Int((ys.max() ?? 0) + radius + 2), buffer.height - 1)
        guard maxX >= minX, maxY >= minY else { return nil }
        let width = maxX - minX + 1
        var pixels: [UInt8] = []
        pixels.reserveCapacity(width * (maxY - minY + 1) * 4)
        for y in minY...maxY {
            let start = (y * buffer.width + minX) * 4
            pixels.append(contentsOf: buffer.pixels[start..<(start + width * 4)])
        }
        return TwoDRasterPatch(
            x: Float(minX), y: Float(minY), scale: 1,
            width: width, height: maxY - minY + 1, pixels: Data(pixels))
    }
}
