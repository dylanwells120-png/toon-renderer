import Foundation

// MARK: - Resolved exposures (mirror / lag layers)

extension TwoDAnimationDocument {
    /// The cel actually shown for a layer at `frame`. Ordinary layers expose
    /// their own cel; a lag-follow layer exposes its source layer's cel from
    /// `delayFrames` earlier — the identical drawing and expression, only the
    /// timing lags (the Glass Lung mirror rule). Returns nil before the
    /// source's first cel, so a reflection never appears early.
    public func resolvedCel(forLayer id: UUID, atFrame frame: Int) -> TwoDCel? {
        resolvedCel(forLayer: id, atFrame: frame, visited: [])
    }

    private func resolvedCel(forLayer id: UUID, atFrame frame: Int, visited: Set<UUID>) -> TwoDCel? {
        guard !visited.contains(id),
              let layer = layers.first(where: { $0.id == id }) else { return nil }
        guard let follow = layer.follow else {
            return layer.exposedCel(atFrame: frame)
        }
        return resolvedCel(
            forLayer: follow.sourceLayerID,
            atFrame: frame - follow.delayFrames,
            visited: visited.union([id])
        )
    }

    /// Adds (or updates) a mirror layer that follows `sourceID` delayed by
    /// `delayFrames`. Returns the mirror layer's id, or nil when the source
    /// is missing or the delay is invalid.
    @discardableResult
    public mutating func addLagFollowLayer(
        name: String = "Mirror",
        following sourceID: UUID,
        delayFrames: Int = 3,
        opacity: Float = 1
    ) -> UUID? {
        let follow = TwoDLagFollow(sourceLayerID: sourceID, delayFrames: delayFrames)
        guard follow.isValid, (0...1).contains(opacity),
              layers.contains(where: { $0.id == sourceID }) else { return nil }
        let layer = TwoDLayer(
            name: name, kind: .drawing, opacity: opacity, follow: follow
        )
        layers.append(layer)
        return layer.id
    }

    /// Changes the delay of an existing lag-follow layer.
    @discardableResult
    public mutating func setLagDelay(_ delayFrames: Int, forLayer id: UUID) -> Bool {
        guard let index = layers.firstIndex(where: { $0.id == id }),
              var follow = layers[index].follow else { return false }
        follow.delayFrames = delayFrames
        guard follow.isValid else { return false }
        layers[index].follow = follow
        return true
    }
}

// MARK: - Raster import

extension TwoDAnimationDocument {
    /// Places an imported image on the cel exposed/starting at `frame` on a
    /// layer, creating that cel when needed. Existing strokes are kept.
    @discardableResult
    public mutating func importRasterImage(
        _ image: TwoDRasterImage,
        toLayer id: UUID,
        atFrame frame: Int
    ) -> Bool {
        guard image.isValid, (startFrame...endFrame).contains(frame),
              let layerIndex = layers.firstIndex(where: { $0.id == id }),
              layers[layerIndex].kind != .switchGroup,
              layers[layerIndex].kind != .fx,
              layers[layerIndex].follow == nil else {
            return false
        }
        if let celIndex = layers[layerIndex].cels.firstIndex(where: { $0.frame == frame }) {
            layers[layerIndex].cels[celIndex].images.append(image)
        } else {
            layers[layerIndex].cels.append(TwoDCel(frame: frame, images: [image]))
            layers[layerIndex].cels.sort { $0.frame < $1.frame }
        }
        return true
    }

    /// The layer imports use when none is named: "Cels" when the scene has
    /// one, otherwise the topmost layer that can hold imported pictures.
    public var defaultImportLayer: TwoDLayer? {
        let usable = layers.filter {
            $0.kind != .switchGroup && $0.kind != .fx && $0.follow == nil
        }
        return usable.first { $0.name == "Cels" } ?? usable.last
    }

    /// Imports a sequence of image files as consecutive drawings, each held
    /// for `holdFrames` timeline frames (2 = on twos at 24 fps). The document
    /// end frame grows when the sequence runs past it. All-or-nothing: on
    /// failure the document is unchanged.
    @discardableResult
    public mutating func importRasterSequence(
        filePaths: [String],
        toLayer id: UUID,
        startingAtFrame start: Int,
        holdFrames: Int = 2,
        imageSize: TwoDPoint? = nil
    ) -> Bool {
        guard !filePaths.isEmpty, holdFrames >= 1,
              start >= startFrame,
              layers.contains(where: {
                  $0.id == id && $0.kind != .switchGroup && $0.kind != .fx && $0.follow == nil
              }) else { return false }
        let size = imageSize ?? TwoDPoint(Float(width), Float(height))
        let images = filePaths.map { TwoDRasterImage(filePath: $0, size: size) }
        guard images.allSatisfy(\.isValid) else { return false }
        let (frameOffset, frameOverflow) = holdFrames.multipliedReportingOverflow(by: filePaths.count - 1)
        let (lastFrame, lastOverflow) = start.addingReportingOverflow(frameOffset)
        guard !frameOverflow, !lastOverflow, lastFrame <= Self.maximumFrame,
              lastFrame - startFrame <= 1_000_000 else { return false }

        var copy = self
        if lastFrame > copy.endFrame { copy.endFrame = lastFrame }
        for (offset, image) in images.enumerated() {
            guard copy.importRasterImage(
                image, toLayer: id, atFrame: start + offset * holdFrames
            ) else { return false }
        }
        self = copy
        return true
    }
}

// MARK: - Import timing (drawings on twos)

/// How a source clip/sheet sequence maps onto the timeline. Glass Lung is
/// drawn at 12 fps on a 24 fps timeline, so each drawing holds 2 frames.
public struct TwoDImportTiming: Codable, Equatable, Sendable {
    public var timelineFPS: Double
    public var drawingFPS: Double

    public init(timelineFPS: Double = 24, drawingFPS: Double = 12) {
        self.timelineFPS = timelineFPS
        self.drawingFPS = drawingFPS
    }

    public var isValid: Bool {
        timelineFPS.isFinite && drawingFPS.isFinite
            && timelineFPS > 0 && drawingFPS > 0 && drawingFPS <= timelineFPS
    }

    /// Timeline frames each drawing holds (2 for 12-on-24).
    public var holdFrames: Int {
        guard isValid else { return 1 }
        return max(1, Int((timelineFPS / drawingFPS).rounded()))
    }

    public struct Exposure: Codable, Equatable, Sendable {
        /// Index of the drawing in the source sequence.
        public var drawingIndex: Int
        /// Frame in the source clip to extract for this drawing.
        public var sourceFrame: Int
        /// Timeline frame the drawing starts on.
        public var startFrame: Int
        /// Timeline frames it holds.
        public var holdFrames: Int
    }

    /// Extraction plan for a source clip: which source frame becomes each
    /// drawing, and where it lands on the timeline.
    public func plan(
        sourceFrameCount: Int,
        sourceFPS: Double,
        startingAtFrame start: Int = 0
    ) -> [Exposure] {
        guard isValid, sourceFrameCount > 0, sourceFPS > 0, sourceFPS.isFinite else {
            return []
        }
        let drawingCount = max(
            1, Int((Double(sourceFrameCount) / sourceFPS * drawingFPS).rounded())
        )
        return (0..<drawingCount).map { index in
            let sourceFrame = min(
                sourceFrameCount - 1,
                Int((Double(index) / drawingFPS * sourceFPS).rounded())
            )
            return Exposure(
                drawingIndex: index,
                sourceFrame: sourceFrame,
                startFrame: start + index * holdFrames,
                holdFrames: holdFrames
            )
        }
    }

    /// Timeline frame for each of `count` imported drawings.
    public func celFrames(count: Int, startingAtFrame start: Int = 0) -> [Int] {
        guard count > 0 else { return [] }
        return (0..<count).map { start + $0 * holdFrames }
    }
}

// MARK: - Episode / scene library

public enum EpisodeSceneStatus: String, Codable, Sendable, CaseIterable {
    case done
    /// Real cel artwork in the studio (generated keys/inbetweens as
    /// raster cels in a .toon2d scene); no rendered clip yet.
    case cels
    /// Drawn as a shape/blocking .toon2d scene in the studio (timing
    /// reference only); no cel artwork or rendered clip yet.
    case drawn
    case blocked
    case notStarted = "not-started"
}

/// One scene in an episode library: its production sheet, finished clip (if
/// any), and production status, in story order.
public struct EpisodeScene: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var sheetFile: String?
    public var clipFile: String?
    /// Drawn .toon2d scene in the studio samples, when one exists.
    public var sampleFile: String?
    public var status: EpisodeSceneStatus
    public var durationSeconds: Double?
    public var notes: String?

    public init(
        id: String,
        title: String,
        sheetFile: String? = nil,
        clipFile: String? = nil,
        sampleFile: String? = nil,
        status: EpisodeSceneStatus = .notStarted,
        durationSeconds: Double? = nil,
        notes: String? = nil
    ) {
        self.id = id
        self.title = title
        self.sheetFile = sheetFile
        self.clipFile = clipFile
        self.sampleFile = sampleFile
        self.status = status
        self.durationSeconds = durationSeconds
        self.notes = notes
    }
}

/// A loadable episode manifest: the scene library for one episode, with the
/// character locks that must not drift between scenes.
public struct EpisodeManifest: Codable, Equatable, Sendable {
    public var project: String
    public var episode: String
    public var fps: Double
    public var drawingRate: Double
    public var characterLocks: [String]
    public var scenes: [EpisodeScene]

    public init(
        project: String,
        episode: String,
        fps: Double = 24,
        drawingRate: Double = 12,
        characterLocks: [String] = [],
        scenes: [EpisodeScene] = []
    ) {
        self.project = project
        self.episode = episode
        self.fps = fps
        self.drawingRate = drawingRate
        self.characterLocks = characterLocks
        self.scenes = scenes
    }

    public func scenes(withStatus status: EpisodeSceneStatus) -> [EpisodeScene] {
        scenes.filter { $0.status == status }
    }

    /// Total runtime of finished clips, in seconds.
    public var finishedDurationSeconds: Double {
        scenes(withStatus: .done).compactMap(\.durationSeconds).reduce(0, +)
    }

    public func validate() throws {
        guard !project.isEmpty, !episode.isEmpty else {
            throw TwoDAnimationDocumentError.invalidDocument("episode manifest needs a project and episode")
        }
        guard fps > 0, drawingRate > 0, drawingRate <= fps else {
            throw TwoDAnimationDocumentError.invalidDocument("episode manifest frame rates are invalid")
        }
        guard Set(scenes.map(\.id)).count == scenes.count else {
            throw TwoDAnimationDocumentError.invalidDocument("episode scene ids must be unique")
        }
        guard scenes.allSatisfy({ ($0.durationSeconds ?? 0) >= 0 }) else {
            throw TwoDAnimationDocumentError.invalidDocument("episode scene durations cannot be negative")
        }
    }

    public func save(to url: URL) throws {
        try validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try encoder.encode(self).write(to: url, options: .atomic)
        } catch let error as TwoDAnimationDocumentError {
            throw error
        } catch {
            throw TwoDAnimationDocumentError.writeFailed(error.localizedDescription)
        }
    }

    public static func load(from url: URL) throws -> EpisodeManifest {
        do {
            let manifest = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
            try manifest.validate()
            return manifest
        } catch let error as TwoDAnimationDocumentError {
            throw error
        } catch {
            throw TwoDAnimationDocumentError.readFailed(error.localizedDescription)
        }
    }

    /// The Glass Lung Ep01 library: 7 finished clips (the 1:42
    /// cut-so-far), each ALSO set up as an editable cel scene extracted
    /// from the clip; cel artwork generated cel by cel for the catwalk
    /// and Sheets 10-19 (keys + inbetweens throughout; the catwalk
    /// rendered video still blocked on the video limit), and Sheets
    /// 20-27 not yet started. Sheet filenames
    /// match Dylan's production-sheet export; clip filenames match the
    /// finished renders; sample filenames match samples/*.toon2d.
    public static func glassLungEp01() -> EpisodeManifest {
        let done: [(String, String, String, String, Double)] = [
            ("cold-open", "Cold Open", "01_sheet_the_awakening.png", "glass-lung-ep01-cold-open.mp4", 15),
            ("mirror-anomaly", "Mirror Anomaly", "04_sheet_the_mirror_anomaly.png", "glass-lung-ep01-mirror-anomaly.mp4", 12),
            ("transit", "Transit", "07_sheet_transit_subway_delay.png", "glass-lung-ep01-transit.mp4", 15),
            ("plant-7", "Plant 7", "00_concept_board_60min.png", "glass-lung-ep01-plant7.mp4", 15),
            ("glass-slide", "Glass Slide Discovery", "00_concept_board_60min.png", "glass-lung-ep01-glass-slide-discovery.mp4", 15),
            ("archive", "Archive Discovery", "05_sheet_the_archive_discovery.png", "glass-lung-ep01-archive-discovery.mp4", 15),
            ("tearing-wall", "Tearing Wall", "08_sheet_the_tearing_wall.png", "glass-lung-ep01-tearing-wall.mp4", 15),
        ]
        var scenes = done.map {
            EpisodeScene(
                id: $0.0, title: $0.1, sheetFile: $0.2, clipFile: $0.3,
                sampleFile: "glass-lung-\($0.0)-cels.toon2d",
                status: .done, durationSeconds: $0.4,
                notes: "Finished clip, also set up from scratch as an editable cel scene: frames extracted at 4 drawings/sec with 6-frame holds in samples/glass-lung-\($0.0)-cels.toon2d (images in samples/glass-lung-cels/\($0.0)/), Paint / fixes layer on top, Glass Lung Look on. Open it to study or retime how the finished scene is built."
            )
        }
        scenes.append(EpisodeScene(
            id: "catwalk-discovery", title: "Catwalk Discovery",
            sheetFile: "09_sheet_the_catwalk_discovery.png",
            sampleFile: "glass-lung-catwalk-cels.toon2d", status: .cels,
            notes: "Cel artwork complete: 4 keys + 3 inbetweens + reaction breakdown as raster cels in samples/glass-lung-catwalk-cels.toon2d (images in samples/glass-lung-cels/catwalk/). Shape sample glass-lung-catwalk.toon2d is timing reference only; rendered video still blocked on the 7-day video generation limit, refs and brief saved for an exact retry."
        ))
        let celScenes: [(String, String, String, String, String)] = [
            ("approaching-shadow", "The Approaching Shadow", "10_sheet_the_approaching_shadow.png",
             "glass-lung-sheet10-cels.toon2d",
             "Cel artwork complete: 4 keys + 3 inbetweens + exhale breakdown in samples/glass-lung-sheet10-cels.toon2d (images in samples/glass-lung-cels/sheet10-approaching-shadow/). Shape sample glass-lung-approaching-shadow.toon2d is timing reference only. No rendered clip yet."),
            ("inspection", "The Inspection", "11_sheet_the_inspection.png",
             "glass-lung-sheet11-cels.toon2d",
             "Cel artwork complete: 4 keys + 4 inbetweens in samples/glass-lung-sheet11-cels.toon2d (images in samples/glass-lung-cels/sheet11-inspection/): masked guard arrives, raises his flashlight, leans in to inspect the glass sleeping compartment, radios Sector 26 clear, walks away while Kai hides. Shape sample glass-lung-inspection.toon2d is timing reference only. No rendered clip yet."),
            ("escape-attempt", "The Escape Attempt", "12_sheet_the_escape_attempt.png",
             "glass-lung-sheet12-cels.toon2d",
             "Cel artwork complete: 4 keys + 4 inbetweens in samples/glass-lung-sheet12-cels.toon2d (images in samples/glass-lung-cels/sheet12-escape-attempt/): Kai crawls to the ACCESS 404-SUB door, strains on the latch until the door cracks open, squeezes through the gap into warm light. Shape sample glass-lung-escape-attempt.toon2d is timing reference only. No rendered clip yet."),
            ("stairwell-flight", "The Stairwell Flight", "13_sheet_the_stairwell_flight.png",
             "glass-lung-sheet13-cels.toon2d",
             "Cel artwork complete: 4 keys + 3 inbetweens + creep-step breakdown in samples/glass-lung-sheet13-cels.toon2d (images in samples/glass-lung-cels/sheet13-stairwell-flight/): Kai runs the stairs gripping the railing, pivots on the wet grate, stops at a whirring sound. Shape sample glass-lung-stairwell-flight.toon2d is timing reference only. No rendered clip yet."),
            ("lower-hatch", "The Lower Hatch", "14_sheet_the_lower_hatch.png",
             "glass-lung-sheet14-cels.toon2d",
             "Cel artwork complete: 4 keys + 4 inbetweens in samples/glass-lung-sheet14-cels.toon2d (images in samples/glass-lung-cels/sheet14/): Kai reaches the oval SUB-UTILITY hatch, strains on the wheel until it gives in a burst of steam, climbs through, and the hatch swings shut sealing him inside. Shape sample glass-lung-lower-hatch.toon2d is timing reference only. No rendered clip yet."),
            ("utility-crawl", "The Utility Crawl", "15_sheet_the_utility_crawl.png",
             "glass-lung-sheet15-cels.toon2d",
             "Cel artwork complete: 4 keys + 4 inbetweens in samples/glass-lung-sheet15-cels.toon2d (images in samples/glass-lung-cels/sheet15/): Kai low-crawls the round steam tunnel, passes the red steam valve, squeezes under the cable trunk, emerges to the ladder and climbs into the warm light shaft. Shape sample glass-lung-utility-crawl.toon2d is timing reference only. No rendered clip yet."),
            ("vertical-climb", "The Vertical Climb", "16_sheet_vertical_climb.png",
             "glass-lung-sheet16-cels.toon2d",
             "Cel artwork complete: 4 keys + 4 inbetweens in samples/glass-lung-sheet16-cels.toon2d (images in samples/glass-lung-cels/sheet16/): Kai grips the first rung and climbs the vertical shaft, boots creaking on metal, looks up to the grate, reaches the rim, pushes through the hatch and scans half-out. No rendered clip yet."),
            ("upper-mezzanine", "The Upper Mezzanine", "17_sheet_the_upper_mezzanine.png",
             "glass-lung-sheet17-cels.toon2d",
             "Cel artwork complete: 4 keys + 4 inbetweens in samples/glass-lung-sheet17-cels.toon2d (images in samples/glass-lung-cels/sheet17/): Kai emerges from the hatch onto the upper mezzanine, closes it behind him, wipes his face, low-crawls the corridor and peers prone through the louvers. No rendered clip yet."),
            ("louvers", "Peering Through the Louvers", "18_sheet_peering_through_the_louvers.png",
             "glass-lung-sheet18-cels.toon2d",
             "Cel artwork complete: 4 keys + 4 inbetweens in samples/glass-lung-sheet18-cels.toon2d (images in samples/glass-lung-cels/sheet18/): Kai peers through the rusty louvers into the control room, sees duplicate monitors of himself asleep in Hab-Unit beds and a SUBJECT 404B - ITERATION 14 readout, operators react to the red anomaly alarm, and a final ping snaps his eyes wide. No rendered clip yet."),
            ("overheard-command", "The Overheard Command", "19_sheet_the_overheard_command.png",
             "glass-lung-sheet19-cels.toon2d",
             "Cel artwork complete: 4 keys + 4 inbetweens in samples/glass-lung-sheet19-cels.toon2d (images in samples/glass-lung-cels/sheet19/): Kai freezes behind the louvers as a technician calls to check feed fourteen and a CRT flashes SUBJECT 404B: STATUS UNVERIFIED; Mara enters and orders security to check access hatch 404-SUB ('we have a sync break'), a sweat drop falls, the tracking screen pinpoints GRID 26-E, and Kai pulls back from terror to desperate resolve. No rendered clip yet."),
        ]
        scenes += celScenes.map {
            EpisodeScene(id: $0.0, title: $0.1, sheetFile: $0.2, sampleFile: $0.3,
                         status: .cels, notes: $0.4)
        }
        // No shape-only scenes left: Sheets 10-19 all have cel artwork.
        let drawn: [(String, String, String, String, String)] = []
        scenes += drawn.map {
            EpisodeScene(id: $0.0, title: $0.1, sheetFile: $0.2, sampleFile: $0.3,
                         status: .drawn, notes: $0.4)
        }
        let upcoming: [(String, String, String)] = [
            ("discovery-recoil", "The Discovery Recoil", "20_sheet_the_discovery_recoil.png"),
            ("system-core", "Into the System Core", "21_sheet_into_the_system_core.png"),
            ("central-core", "Reaching the Central Core", "22_sheet_reaching_the_central_core.png"),
            ("confrontation", "The Confrontation", "23_sheet_the_confrontation.png"),
            ("iteration-14", "Iteration 14", "24_sheet_iteration_14.png"),
            ("final-stand", "The Final Stand", "25_sheet_the_final_stand.png"),
            ("circuit-smash", "The Circuit Smash", "26_sheet_the_circuit_smash.png"),
            ("reset", "The Reset", "27_sheet_the_reset.png"),
        ]
        scenes += upcoming.map {
            EpisodeScene(id: $0.0, title: $0.1, sheetFile: $0.2, status: .notStarted)
        }
        return EpisodeManifest(
            project: "GLASS LUNG",
            episode: "EP01 - The Second Shadow",
            fps: 24,
            drawingRate: 12,
            characterLocks: [
                "Kai: short messy dark black hair like the color concept board; never white/silver/platinum. Olive/khaki work jacket, blue work pants.",
                "Mara: short dark bob, maroon/burgundy suit.",
                "Mirror rule: reflection only lags in timing; exact same facial expression as Kai, no independent smile.",
            ],
            scenes: scenes
        )
    }
}

// MARK: - .celpack export

/// A portable JSON description of a 2D document for other tools: layers,
/// cels, holds, lag-follow links, and every referenced asset file.
public struct CelpackManifest: Codable, Equatable, Sendable {
    public struct Cel: Codable, Equatable, Sendable {
        public var frame: Int
        public var holdFrames: Int
        public var strokeCount: Int
        public var fillCount: Int
        public var imageFiles: [String]
    }

    public struct Layer: Codable, Equatable, Sendable {
        public var id: UUID
        public var name: String
        public var kind: TwoDLayerKind
        public var parentID: UUID?
        public var isVisible: Bool
        public var opacity: Float
        public var followSourceLayerID: UUID?
        public var followDelayFrames: Int?
        public var parallaxFactor: Float
        public var cels: [Cel]
        /// Switch-selection keys for a switch layer (empty for other kinds).
        public var switchKeyframes: [TwoDSwitchKeyframe] = []
    }

    public var format: String
    public var version: Int
    public var documentName: String
    public var width: Int
    public var height: Int
    public var fps: Double
    public var startFrame: Int
    public var endFrame: Int
    public var cameraKeyframes: [TwoDCameraKeyframe]
    public var look: TwoDFilmLook
    public var layers: [Layer]
    /// Every raster + audio asset referenced by the document, sorted
    /// and de-duplicated.
    public var assetFiles: [String]
    /// Multi-track audio timeline (tracks/clips/markers/master).
    public var audioTimeline: TwoDAudioTimeline
}

extension TwoDAnimationDocument {
    public func celpackManifest() -> CelpackManifest {
        let layers = flattenedLayers.map { entry -> CelpackManifest.Layer in
            let layer = entry.layer
            let sorted = layer.cels.sorted { $0.frame < $1.frame }
            let cels = sorted.enumerated().map { index, cel -> CelpackManifest.Cel in
                let hold = index + 1 < sorted.count
                    ? sorted[index + 1].frame - cel.frame
                    : endFrame - cel.frame + 1
                return CelpackManifest.Cel(
                    frame: cel.frame,
                    holdFrames: max(hold, 1),
                    strokeCount: cel.strokes.count,
                    fillCount: cel.fills.count,
                    imageFiles: cel.images.map(\.filePath)
                )
            }
            return CelpackManifest.Layer(
                id: layer.id,
                name: layer.name,
                kind: layer.kind,
                parentID: layer.parentID,
                isVisible: layer.isVisible,
                opacity: layer.opacity,
                followSourceLayerID: layer.follow?.sourceLayerID,
                followDelayFrames: layer.follow?.delayFrames,
                parallaxFactor: layer.parallaxFactor,
                cels: cels,
                switchKeyframes: layer.switchKeyframes.sorted { $0.frame < $1.frame }
            )
        }
        let assets = Set(
            layers.flatMap { $0.cels.flatMap(\.imageFiles) }
                + audioTimeline.tracks.flatMap(\.clips).map(\.path)
        ).sorted()
        return CelpackManifest(
            format: "celpack",
            version: 1,
            documentName: name,
            width: width,
            height: height,
            fps: fps,
            startFrame: startFrame,
            endFrame: endFrame,
            cameraKeyframes: cameraKeyframes,
            look: look,
            layers: layers,
            assetFiles: assets,
            audioTimeline: audioTimeline
        )
    }

    public func celpackJSONData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(celpackManifest())
    }

    /// Writes the `.celpack` manifest JSON. Asset files are referenced, not
    /// copied; keep them next to the manifest (see `assetFiles`).
    public func saveCelpack(to url: URL) throws {
        try validate()
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try celpackJSONData().write(to: url, options: .atomic)
        } catch let error as TwoDAnimationDocumentError {
            throw error
        } catch {
            throw TwoDAnimationDocumentError.writeFailed(error.localizedDescription)
        }
    }
}
