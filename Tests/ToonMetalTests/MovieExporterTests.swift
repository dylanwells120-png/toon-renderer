import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import ToonMetal

final class MovieExporterTests: XCTestCase {
    func testLowFrameRatesStillGetABitRate() {
        XCTAssertGreaterThan(MovieExporter.bitRate(width: 640, height: 360, frameRate: 1), 0)
        XCTAssertEqual(MovieExporter.bitRate(width: 1920, height: 1080, frameRate: 12), 1_990_656)
    }

    func testExportsRenderedFramesToPlayableQuickTimeMovie() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("toon-movie-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let frameURLs = [
            directory.appendingPathComponent("frame_0000.png"),
            directory.appendingPathComponent("frame_0001.png"),
        ]
        try makePNG(at: frameURLs[0], color: CGColor(red: 0.8, green: 0.2, blue: 0.1, alpha: 1))
        try makePNG(at: frameURLs[1], color: CGColor(red: 0.1, green: 0.3, blue: 0.9, alpha: 1))
        let outputURL = directory.appendingPathComponent("episode.mov")

        try await MovieExporter.export(
            frames: frameURLs,
            frameRate: 24,
            width: 64,
            height: 64,
            audio: [],
            to: outputURL
        )

        XCTAssertTrue(FileManager.default.fileExists(atPath: outputURL.path))
        let asset = AVURLAsset(url: outputURL)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let duration = try await asset.load(.duration)
        XCTAssertEqual(tracks.count, 1)
        XCTAssertEqual(CMTimeGetSeconds(duration), 2.0 / 24.0, accuracy: 0.02)
    }

    func testMuxesAudioTrackIntoMovie() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("toon-movie-audio-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let frameURL = directory.appendingPathComponent("frame_0000.png")
        try makePNG(at: frameURL, color: CGColor(red: 0.3, green: 0.6, blue: 0.2, alpha: 1))
        let audioURL = directory.appendingPathComponent("silence.wav")
        try makeSilentWAV(at: audioURL)
        let outputURL = directory.appendingPathComponent("episode-with-audio.mov")

        try await MovieExporter.export(
            frames: [frameURL],
            frameRate: 24,
            width: 64,
            height: 64,
            audio: [
                MovieAudioSource(
                    url: audioURL,
                    timelineStartFrame: 0,
                    sourceStartSeconds: 0,
                    sourceEndSeconds: nil,
                    volume: 0.8
                ),
            ],
            to: outputURL
        )

        let asset = AVURLAsset(url: outputURL)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(audioTracks.count, 1)
    }

    private func makePNG(at url: URL, color: CGColor) throws {
        guard let context = CGContext(
            data: nil,
            width: 64,
            height: 64,
            bitsPerComponent: 8,
            bytesPerRow: 64 * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ),
        let destination = CGImageDestinationCreateWithURL(
            url as CFURL,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw MovieExporterTestError.couldNotCreateFrame
        }
        context.setFillColor(color)
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        guard let coloredImage = context.makeImage() else {
            throw MovieExporterTestError.couldNotCreateFrame
        }
        CGImageDestinationAddImage(destination, coloredImage, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw MovieExporterTestError.couldNotWriteFrame
        }
    }

    private func makeSilentWAV(at url: URL) throws {
        let sampleRate: UInt32 = 44_100
        let sampleCount = Int(sampleRate / 2)
        let dataSize = UInt32(sampleCount * 2)
        var data = Data()
        data.append(contentsOf: "RIFF".utf8)
        data.appendLittleEndian(36 + dataSize)
        data.append(contentsOf: "WAVEfmt ".utf8)
        data.appendLittleEndian(UInt32(16))
        data.appendLittleEndian(UInt16(1))
        data.appendLittleEndian(UInt16(1))
        data.appendLittleEndian(sampleRate)
        data.appendLittleEndian(sampleRate * 2)
        data.appendLittleEndian(UInt16(2))
        data.appendLittleEndian(UInt16(16))
        data.append(contentsOf: "data".utf8)
        data.appendLittleEndian(dataSize)
        data.append(Data(repeating: 0, count: Int(dataSize)))
        try data.write(to: url)
    }
}

private extension Data {
    mutating func appendLittleEndian<T: FixedWidthInteger>(_ value: T) {
        var littleEndian = value.littleEndian
        Swift.withUnsafeBytes(of: &littleEndian) { append(contentsOf: $0) }
    }
}

private enum MovieExporterTestError: Error {
    case couldNotCreateFrame
    case couldNotWriteFrame
}
