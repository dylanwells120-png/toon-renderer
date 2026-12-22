import AVFoundation
import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import ToonCore

public struct MovieAudioSource: Sendable {
    public var url: URL
    public var timelineStartFrame: Int
    public var sourceStartSeconds: Double
    public var sourceEndSeconds: Double?
    public var volume: Float

    public init(
        url: URL,
        timelineStartFrame: Int,
        sourceStartSeconds: Double,
        sourceEndSeconds: Double?,
        volume: Float
    ) {
        self.url = url
        self.timelineStartFrame = timelineStartFrame
        self.sourceStartSeconds = sourceStartSeconds
        self.sourceEndSeconds = sourceEndSeconds
        self.volume = volume
    }
}

public enum MovieExporterError: Error, LocalizedError {
    case invalidSettings
    case outputExists(URL)
    case noFrames
    case frameReadFailed(URL)
    case pixelBufferFailed
    case writerFailed(String)
    case missingVideoTrack
    case missingAudioTrack(URL)
    case invalidAudioRange(URL)
    case exportFailed(String)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .invalidSettings:
            "Movie export settings are invalid."
        case .outputExists(let url):
            "The movie already exists: \(url.path)"
        case .noFrames:
            "The movie has no rendered frames."
        case .frameReadFailed(let url):
            "Could not read rendered frame: \(url.path)"
        case .pixelBufferFailed:
            "Could not create a movie frame buffer."
        case .writerFailed(let message):
            "Could not write the movie: \(message)"
        case .missingVideoTrack:
            "The intermediate movie has no video track."
        case .missingAudioTrack(let url):
            "The audio file has no readable audio track: \(url.path)"
        case .invalidAudioRange(let url):
            "The requested audio range is outside the file: \(url.path)"
        case .exportFailed(let message):
            "Could not finish movie export: \(message)"
        case .cancelled:
            "Movie export was cancelled."
        }
    }
}

public enum MovieExporter {
    public static func export(
        frames: [URL],
        frameRate: Double,
        width: Int,
        height: Int,
        audio: [MovieAudioSource],
        to outputURL: URL,
        overwrite: Bool = false,
        isCancelled: @escaping @Sendable () -> Bool = { false },
        progress: @Sendable (Int, Int) -> Void = { _, _ in }
    ) async throws {
        guard !frames.isEmpty else { throw MovieExporterError.noFrames }
        guard frameRate.isFinite,
              frameRate > 0,
              width > 0,
              height > 0,
              width.isMultiple(of: 2),
              height.isMultiple(of: 2),
              audio.allSatisfy({ source in
                  source.timelineStartFrame >= 0
                      && source.sourceStartSeconds.isFinite
                      && source.sourceStartSeconds >= 0
                      && (source.sourceEndSeconds.map { $0.isFinite && $0 > source.sourceStartSeconds } ?? true)
                      && source.volume.isFinite
                      && (0...1).contains(source.volume)
              }) else {
            throw MovieExporterError.invalidSettings
        }
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: outputURL.path), !overwrite {
            throw MovieExporterError.outputExists(outputURL)
        }
        try fileManager.createDirectory(
            at: outputURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        // Encode to temporaries beside the destination and replace it
        // only after success, so a failed/cancelled overwrite keeps
        // the previous movie.
        let finalTempURL = TwoDAtomicReplace.temporaryURL(for: outputURL)
        let videoURL = audio.isEmpty
            ? finalTempURL
            : outputURL.deletingLastPathComponent()
                .appendingPathComponent(".toon-movie-\(UUID().uuidString).mov")

        do {
            try writeVideo(
                frames: frames,
                frameRate: frameRate,
                width: width,
                height: height,
                to: videoURL,
                isCancelled: isCancelled,
                progress: progress
            )
            guard !isCancelled() else { throw MovieExporterError.cancelled }
            if !audio.isEmpty {
                try await addAudio(
                    audio,
                    frameCount: frames.count,
                    frameRate: frameRate,
                    videoURL: videoURL,
                    outputURL: finalTempURL,
                    isCancelled: isCancelled
                )
            }
            guard !isCancelled() else { throw MovieExporterError.cancelled }
            try TwoDAtomicReplace.replace(
                temporary: finalTempURL, destination: outputURL)
        } catch let exportError {
            var cleanupFailures: [String] = []
            let cleanupURLs = videoURL == finalTempURL
                ? [finalTempURL] : [finalTempURL, videoURL]
            for url in cleanupURLs where fileManager.fileExists(atPath: url.path) {
                do {
                    try fileManager.removeItem(at: url)
                } catch {
                    cleanupFailures.append("\(url.path): \(error.localizedDescription)")
                }
            }
            if !cleanupFailures.isEmpty {
                throw MovieExporterError.exportFailed(
                    "\(exportError.localizedDescription); partial files could not be removed: \(cleanupFailures.joined(separator: ", "))"
                )
            }
            throw exportError
        }
        if videoURL != finalTempURL, fileManager.fileExists(atPath: videoURL.path) {
            do {
                try fileManager.removeItem(at: videoURL)
            } catch {
                throw MovieExporterError.exportFailed(
                    "Movie exported to \(outputURL.path), but temporary video cleanup failed: \(error.localizedDescription)"
                )
            }
        }
    }

    private static func writeVideo(
        frames: [URL],
        frameRate: Double,
        width: Int,
        height: Int,
        to url: URL,
        isCancelled: @Sendable () -> Bool,
        progress: @Sendable (Int, Int) -> Void
    ) throws {
        let writer: AVAssetWriter
        do {
            writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        } catch {
            throw MovieExporterError.writerFailed(error.localizedDescription)
        }
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitRate(width: width, height: height, frameRate: frameRate),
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
                kCVPixelBufferIOSurfacePropertiesKey as String: [:],
            ]
        )
        guard writer.canAdd(input) else {
            throw MovieExporterError.writerFailed("The video input is not supported.")
        }
        writer.add(input)
        guard writer.startWriting() else {
            throw MovieExporterError.writerFailed(writer.error?.localizedDescription ?? "start failed")
        }
        writer.startSession(atSourceTime: .zero)

        for (index, frameURL) in frames.enumerated() {
            guard !isCancelled() else {
                writer.cancelWriting()
                throw MovieExporterError.cancelled
            }
            while !input.isReadyForMoreMediaData {
                guard !isCancelled() else {
                    writer.cancelWriting()
                    throw MovieExporterError.cancelled
                }
                if writer.status == .failed {
                    throw MovieExporterError.writerFailed(writer.error?.localizedDescription ?? "writer failed")
                }
                Thread.sleep(forTimeInterval: 0.002)
            }
            guard let image = readImage(at: frameURL) else {
                writer.cancelWriting()
                throw MovieExporterError.frameReadFailed(frameURL)
            }
            guard let pixelBuffer = makePixelBuffer(
                from: image,
                width: width,
                height: height,
                pool: adaptor.pixelBufferPool
            ) else {
                writer.cancelWriting()
                throw MovieExporterError.pixelBufferFailed
            }
            let presentationTime = CMTime(seconds: Double(index) / frameRate, preferredTimescale: 60_000)
            guard adaptor.append(pixelBuffer, withPresentationTime: presentationTime) else {
                writer.cancelWriting()
                throw MovieExporterError.writerFailed(writer.error?.localizedDescription ?? "frame append failed")
            }
            progress(index + 1, frames.count)
        }

        input.markAsFinished()
        let semaphore = DispatchSemaphore(value: 0)
        writer.finishWriting { semaphore.signal() }
        semaphore.wait()
        guard writer.status == .completed else {
            throw MovieExporterError.writerFailed(writer.error?.localizedDescription ?? "finalization failed")
        }
    }

    /// 0.08 bits per pixel. Never zero: AVFoundation stops the app for that.
    static func bitRate(width: Int, height: Int, frameRate: Double) -> Int {
        max(200_000, Int(Double(width * height) * frameRate * 0.08))
    }

    private static func readImage(at url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private static func makePixelBuffer(
        from image: CGImage,
        width: Int,
        height: Int,
        pool: CVPixelBufferPool?
    ) -> CVPixelBuffer? {
        var pixelBuffer: CVPixelBuffer?
        if let pool {
            guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pixelBuffer) == kCVReturnSuccess else {
                return nil
            }
        } else {
            let attributes: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferCGImageCompatibilityKey as String: true,
                kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
            ]
            guard CVPixelBufferCreate(
                kCFAllocatorDefault,
                width,
                height,
                kCVPixelFormatType_32BGRA,
                attributes as CFDictionary,
                &pixelBuffer
            ) == kCVReturnSuccess else {
                return nil
            }
        }
        guard let pixelBuffer else { return nil }
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }
        guard let context = CGContext(
            data: CVPixelBufferGetBaseAddress(pixelBuffer),
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue
                | CGImageAlphaInfo.premultipliedFirst.rawValue
        ) else {
            return nil
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return pixelBuffer
    }

    private static func addAudio(
        _ audio: [MovieAudioSource],
        frameCount: Int,
        frameRate: Double,
        videoURL: URL,
        outputURL: URL,
        isCancelled: @escaping @Sendable () -> Bool
    ) async throws {
        let videoAsset = AVURLAsset(url: videoURL)
        let videoTracks = try await videoAsset.loadTracks(withMediaType: .video)
        guard let sourceVideoTrack = videoTracks.first else {
            throw MovieExporterError.missingVideoTrack
        }
        let composition = AVMutableComposition()
        guard let compositionVideoTrack = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            throw MovieExporterError.exportFailed("Could not create the composition video track.")
        }
        let movieDuration = CMTime(
            seconds: Double(frameCount) / frameRate,
            preferredTimescale: 60_000
        )
        let movieRange = CMTimeRange(start: .zero, duration: movieDuration)
        try compositionVideoTrack.insertTimeRange(movieRange, of: sourceVideoTrack, at: .zero)

        var mixParameters: [AVMutableAudioMixInputParameters] = []
        for source in audio {
            guard !isCancelled() else { throw MovieExporterError.cancelled }
            let asset = AVURLAsset(url: source.url)
            let tracks = try await asset.loadTracks(withMediaType: .audio)
            guard let sourceTrack = tracks.first else {
                throw MovieExporterError.missingAudioTrack(source.url)
            }
            let assetDuration = try await asset.load(.duration)
            let sourceStart = CMTime(seconds: source.sourceStartSeconds, preferredTimescale: 60_000)
            let requestedEnd = source.sourceEndSeconds.map {
                CMTime(seconds: $0, preferredTimescale: 60_000)
            } ?? assetDuration
            let sourceEnd = CMTimeMinimum(requestedEnd, assetDuration)
            let remainingMovie = CMTimeSubtract(
                movieDuration,
                CMTime(seconds: Double(source.timelineStartFrame) / frameRate, preferredTimescale: 60_000)
            )
            let duration = CMTimeMinimum(CMTimeSubtract(sourceEnd, sourceStart), remainingMovie)
            guard sourceStart >= .zero,
                  duration > .zero,
                  CMTimeAdd(sourceStart, duration) <= assetDuration,
                  source.timelineStartFrame >= 0 else {
                throw MovieExporterError.invalidAudioRange(source.url)
            }
            guard let compositionAudioTrack = composition.addMutableTrack(
                withMediaType: .audio,
                preferredTrackID: kCMPersistentTrackID_Invalid
            ) else {
                throw MovieExporterError.exportFailed("Could not create an audio track.")
            }
            let range = CMTimeRange(start: sourceStart, duration: duration)
            let insertionTime = CMTime(
                seconds: Double(source.timelineStartFrame) / frameRate,
                preferredTimescale: 60_000
            )
            try compositionAudioTrack.insertTimeRange(range, of: sourceTrack, at: insertionTime)
            let parameters = AVMutableAudioMixInputParameters(track: compositionAudioTrack)
            parameters.setVolume(source.volume, at: insertionTime)
            mixParameters.append(parameters)
        }

        guard let exporter = AVAssetExportSession(
            asset: composition,
            presetName: AVAssetExportPresetHighestQuality
        ) else {
            throw MovieExporterError.exportFailed("Could not create an export session.")
        }
        exporter.outputURL = outputURL
        exporter.outputFileType = .mov
        exporter.shouldOptimizeForNetworkUse = true
        if !mixParameters.isEmpty {
            let mix = AVMutableAudioMix()
            mix.inputParameters = mixParameters
            exporter.audioMix = mix
        }
        let exportSession = ExportSessionHolder(exporter)
        let completionTask = Task.detached {
            await withCheckedContinuation { continuation in
                exportSession.session.exportAsynchronously {
                    continuation.resume()
                }
            }
        }
        let cancellationTask = Task.detached {
            while true {
                switch exportSession.session.status {
                case .completed, .failed, .cancelled:
                    return
                default:
                    break
                }
                if isCancelled() {
                    exportSession.session.cancelExport()
                    return
                }
                do {
                    try await Task.sleep(for: .milliseconds(50))
                } catch {
                    return
                }
            }
        }
        await completionTask.value
        cancellationTask.cancel()
        let status = exportSession.session.status
        guard status == .completed else {
            if isCancelled() {
                exportSession.session.cancelExport()
                throw MovieExporterError.cancelled
            }
            throw MovieExporterError.exportFailed(
                exportSession.session.error?.localizedDescription ?? "export failed"
            )
        }
    }
}

private final class ExportSessionHolder: @unchecked Sendable {
    let session: AVAssetExportSession

    init(_ session: AVAssetExportSession) {
        self.session = session
    }
}
