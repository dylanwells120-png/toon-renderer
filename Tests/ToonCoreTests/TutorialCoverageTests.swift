import XCTest
@testable import ToonCore

/// The tutorial guarantee: every registered studio feature is taught
/// by at least one Glass Lung course lesson, and every practice scene
/// the course opens actually exists and validates.
final class TutorialCoverageTests: XCTestCase {
    func testEveryFeatureIsTaughtByALesson() {
        XCTAssertEqual(
            StudioFeatureRegistry.uncovered.map(\.id), [],
            "Features with no tutorial lesson: "
                + StudioFeatureRegistry.uncovered.map(\.id).joined(separator: ", ")
                + " — add a lesson (or extend one) and map it in StudioFeatureRegistry.")
        XCTAssertEqual(StudioFeatureRegistry.coveragePercent, 100)
        XCTAssertGreaterThanOrEqual(StudioFeatureRegistry.all.count, 70)
    }

    func testRegistryIDsUniqueAndLessonsExist() {
        let ids = StudioFeatureRegistry.all.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count, "duplicate feature ids")
        let lessonIDs = Set(GlassLungTemplate.lessons.map(\.id))
        for feature in StudioFeatureRegistry.required {
            XCTAssertFalse(feature.lessonIDs.isEmpty, feature.id)
            for id in feature.lessonIDs {
                XCTAssertTrue(lessonIDs.contains(id),
                              "\(feature.id) -> missing lesson \(id)")
            }
        }
        // Every lesson teaches at least one registered feature.
        for lesson in GlassLungTemplate.lessons {
            XCTAssertFalse(lesson.features.isEmpty,
                           "lesson \(lesson.id) teaches no registered feature")
            XCTAssertFalse(lesson.tryIt.isEmpty,
                           "lesson \(lesson.id) has no try-it checklist")
            XCTAssertFalse(lesson.module.isEmpty)
        }
    }

    func testCopilotAndMCPIntentionallyExcluded() {
        let excluded = StudioFeatureRegistry.excludedFeatures
        XCTAssertFalse(excluded.isEmpty)
        XCTAssertTrue(excluded.allSatisfy {
            $0.id.hasPrefix("copilot-") || $0.id.hasPrefix("mcp-")
                || $0.id == "au-plugins"
        })
        XCTAssertTrue(excluded.allSatisfy { $0.excludedReason != nil })
        // No lesson teaches copilot/MCP.
        for lesson in GlassLungTemplate.lessons {
            XCTAssertFalse(lesson.title.contains("Copilot"), lesson.title)
            XCTAssertFalse(lesson.title.contains("MCP"), lesson.title)
        }
    }

    func testCourseShape() {
        let lessons = GlassLungTemplate.lessons
        XCTAssertEqual(lessons.map(\.id), Array(1...lessons.count))
        XCTAssertGreaterThanOrEqual(lessons.count, 20)
        XCTAssertEqual(GlassLungTemplate.workflowSteps.count, lessons.count)
    }

    func testPracticeScenesValidateAndMatchLessons() throws {
        XCTAssertEqual(TutorialPracticeScenes.all.count, 7)
        for practice in TutorialPracticeScenes.all {
            try practice.document.validate()
            XCTAssertEqual(practice.document.look, .glassLung, practice.id)
            let lesson = GlassLungTemplate.lessons.first { $0.id == practice.lessonID }
            XCTAssertNotNil(lesson, practice.id)
            // The owning lesson (or another) opens this file.
            XCTAssertTrue(
                GlassLungTemplate.lessons.contains { $0.allExampleFiles.contains(practice.sampleFile) },
                "\(practice.sampleFile) not opened by any lesson")
            // Round-trips through .toon2d encoding unchanged.
            let data = try JSONEncoder().encode(practice.document)
            XCTAssertEqual(
                try JSONDecoder().decode(TwoDAnimationDocument.self, from: data),
                practice.document, practice.id)
        }
        // Feature-specific structure.
        let fx = TutorialPracticeScenes.fxPractice.document
        XCTAssertEqual(
            Set(fx.layers.compactMap { $0.fx?.kind }),
            Set(TwoDFXKind.allCases), "FX practice must show every preset")
        let mirror = TutorialPracticeScenes.mirrorLagPractice.document
        XCTAssertTrue(mirror.layers.contains { $0.follow?.delayFrames == 3 })
        let cutout = TutorialPracticeScenes.cutoutRigPractice.document
        XCTAssertTrue(cutout.layers.contains { $0.kind == .cutout && $0.parentID != nil })
        let switchDoc = TutorialPracticeScenes.switchLipSyncPractice.document
        XCTAssertTrue(switchDoc.layers.contains {
            $0.kind == .switchGroup && $0.switchKeyframes.count >= 8
        })
        let audio = TutorialPracticeScenes.audioMixPractice.document
        XCTAssertEqual(audio.audioTimeline.tracks.count, 4)
        XCTAssertEqual(audio.audioTimeline.markers.count, 3)
        XCTAssertTrue(audio.audioTimeline.normalizeOnExport)
        XCTAssertTrue(audio.layers.contains {
            $0.kind == .switchGroup
                && audio.switchChildren(of: $0.id).count == 5
        })
        let camera = TutorialPracticeScenes.cameraParallaxPractice.document
        XCTAssertEqual(camera.cameraKeyframes.count, 2)
        XCTAssertTrue(camera.layers.contains { $0.parallaxFactor < 0.5 })
        // Practice scenes never join Assemble Episode.
        for practice in TutorialPracticeScenes.all {
            XCTAssertFalse(GlassLungTemplate.assemblyScenes.contains {
                $0.sampleFile == practice.sampleFile
            })
        }
    }

    /// Regenerate committed practice samples:
    /// TOON_WRITE_TUTORIAL_SAMPLES=1 swift test --filter TutorialCoverage
    func testWriteTutorialSamples() throws {
        guard ProcessInfo.processInfo.environment["TOON_WRITE_TUTORIAL_SAMPLES"] != nil
        else { return }
        let samples = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("samples")
        for practice in TutorialPracticeScenes.all {
            try practice.document.save(
                to: samples.appendingPathComponent(practice.sampleFile))
        }
    }

    /// Committed practice files match the builders (no drift).
    func testCommittedPracticeSamplesMatchBuilders() throws {
        let samples = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("samples")
        for practice in TutorialPracticeScenes.all {
            let url = samples.appendingPathComponent(practice.sampleFile)
            guard FileManager.default.fileExists(atPath: url.path) else {
                XCTFail("missing samples/\(practice.sampleFile) — run "
                    + "TOON_WRITE_TUTORIAL_SAMPLES=1 swift test")
                continue
            }
            XCTAssertEqual(
                try TwoDAnimationDocument.load(from: url), practice.document,
                practice.sampleFile)
        }
    }
}
