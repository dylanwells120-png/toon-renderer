import Darwin
import Foundation
import ToonCore
import XCTest
@testable import ToonMetal

/// Exports must not keep the pixels of frames they already wrote: a full
/// episode at 1080p once grew to 17 GB and filled the disk with swap.
final class TwoDExportMemoryTests: XCTestCase {
    private func footprint() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return status == KERN_SUCCESS ? Int(info.phys_footprint) : 0
    }

    func testEpisodeExportReleasesWrittenFrames() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("export-memory-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let document = TwoDAnimationDocument(
            name: "Export Memory", width: 1280, height: 720, endFrame: 199,
            backgroundColor: Vec4(1, 1, 1, 1))
        let scene = TwoDLookMedia.EpisodeSceneRender(
            document: document, documentDirectory: nil)

        // Skip the first frames, so renderer and encoder setup don't count.
        var early = 0
        var late = 0
        let export = try TwoDLookMedia.exportEpisode(
            scenes: [scene, scene],
            movieURL: directory.appendingPathComponent("episode.mp4"),
            width: 1280, height: 720
        ) { done, total in
            if done == 100 { early = self.footprint() }
            if done == total { late = self.footprint() }
        }

        XCTAssertEqual(export.frameCount, 400)
        XCTAssertGreaterThan(early, 0)
        // Keeping the 300 frames in between would add about 1 GB.
        XCTAssertLessThan((late - early) / 1_048_576, 300, "MB kept after 300 more frames")
    }
}
