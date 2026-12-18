import Foundation

// MARK: - Dope-sheet pose marks (The Fundamentals of Animation)
//
// Arril Johnson's dope sheet chapter marks the main drawings with "X"
// (keys) and the linking drawings with "(" (inbetweens); a breakdown is
// the drawing that decides how the character moves between two keys
// (walk-cycle chapter). These methods let an animator mark each cel the
// same way, and give the Director Check / shot checklist real marks to
// read.

/// The role a drawing plays in the action.
public enum TwoDCelRole: String, Codable, Sendable, CaseIterable {
    /// A key pose ("X" on a dope sheet): where the action goes.
    case key
    /// A breakdown ("B"): how the character gets between two keys.
    case breakdown
    /// An inbetween ("("): a linking drawing between keys/breakdowns.
    case inbetween

    /// Dope-sheet mark drawn on the exposure sheet.
    public var symbol: String {
        switch self {
        case .key: return "X"
        case .breakdown: return "B"
        case .inbetween: return "("
        }
    }

    public var displayName: String {
        switch self {
        case .key: return "Key (X)"
        case .breakdown: return "Breakdown (B)"
        case .inbetween: return "Inbetween (("
        }
    }

    /// Long name used in menus.
    public var menuTitle: String {
        switch self {
        case .key: return "Mark as Key (X)"
        case .breakdown: return "Mark as Breakdown (B)"
        case .inbetween: return "Mark as Inbetween (("
        }
    }
}

public extension TwoDAnimationDocument {
    /// Sets or clears the pose mark on the cel that starts exactly at
    /// `frame`. Returns false when there is no cel at that frame.
    @discardableResult
    mutating func setCelRole(
        _ role: TwoDCelRole?,
        forLayer id: UUID,
        atFrame frame: Int
    ) -> Bool {
        guard let layerIndex = layers.firstIndex(where: { $0.id == id }),
              let celIndex = layers[layerIndex].cels.firstIndex(where: { $0.frame == frame })
        else { return false }
        layers[layerIndex].cels[celIndex].role = role
        return true
    }

    /// The pose mark on the cel that starts exactly at `frame`.
    func celRole(forLayer id: UUID, atFrame frame: Int) -> TwoDCelRole? {
        layers.first(where: { $0.id == id })?
            .cels.first(where: { $0.frame == frame })?.role
    }

    /// Every marked cel on a layer, in frame order.
    func markedCels(forLayer id: UUID) -> [(frame: Int, role: TwoDCelRole)] {
        guard let layer = layers.first(where: { $0.id == id }) else { return [] }
        return layer.cels
            .compactMap { cel in cel.role.map { (cel.frame, $0) } }
            .sorted { $0.frame < $1.frame }
    }

    /// True when any drawing layer has at least one pose mark.
    var hasPoseMarks: Bool {
        layers.contains { layer in layer.cels.contains { $0.role != nil } }
    }
}

// MARK: - Timing charts (spacing between keys)

/// Traditional timing-chart spacing patterns. "Slow in" starts with
/// close drawings and opens out (the action starts slowly); "slow out"
/// is the reverse (the action settles into a key).
public enum TwoDTimingPattern: String, Codable, Sendable, CaseIterable {
    case even
    case slowIn = "slow_in"
    case slowOut = "slow_out"
    case slowInOut = "slow_in_out"

    public var displayName: String {
        switch self {
        case .even: return "Even spacing"
        case .slowIn: return "Slow in"
        case .slowOut: return "Slow out"
        case .slowInOut: return "Slow in-out"
        }
    }

    /// Normalized position (0...1) for the i-th of `count` inbetweens,
    /// strictly between the two keys.
    func positions(inbetweenCount count: Int) -> [Double] {
        guard count > 0 else { return [] }
        return (1...count).map { index in
            let u = Double(index) / Double(count + 1)
            switch self {
            case .even:
                return u
            case .slowIn:
                return pow(u, 1.7)
            case .slowOut:
                return 1 - pow(1 - u, 1.7)
            case .slowInOut:
                return u * u * (3 - 2 * u)
            }
        }
    }
}

/// Timing-chart maths and spacing read-outs used by the exposure sheet
/// overlay and the Director Check.
public enum TwoDTimingChart {
    /// Inbetween frame numbers between `start` and `end`, spaced by
    /// `pattern`. Duplicates from rounding and frames that land on a key
    /// are dropped, so the result is always sorted and strictly inside
    /// the key range.
    public static func inbetweenFrames(
        from start: Int,
        to end: Int,
        inbetweenCount: Int,
        pattern: TwoDTimingPattern
    ) -> [Int] {
        guard end - start >= 2, inbetweenCount > 0 else { return [] }
        let span = end - start
        let unique = Set(pattern.positions(inbetweenCount: inbetweenCount).map { position in
            start + Int((Double(span) * position).rounded())
        })
        return unique.filter { $0 > start && $0 < end }.sorted()
    }

    /// Hold lengths (gaps in frames) between consecutive drawings.
    /// Example: frames [0, 2, 4, 12] -> [2, 2, 8].
    public static func gaps(frames: [Int]) -> [Int] {
        let sorted = Array(Set(frames)).sorted()
        guard sorted.count >= 2 else { return [] }
        return (0..<(sorted.count - 1)).map { sorted[$0 + 1] - sorted[$0] }
    }

    /// Compact spacing read-out for the exposure sheet: "2·2·4".
    public static func spacingText(frames: [Int]) -> String? {
        let gaps = gaps(frames: frames)
        guard !gaps.isEmpty else { return nil }
        return gaps.map(String.init).joined(separator: "·")
    }

    /// Names the closest classic pattern for a run of drawing gaps, or
    /// nil when there are fewer than two gaps.
    public static func patternName(forGaps gaps: [Int]) -> String? {
        guard gaps.count >= 2 else { return nil }
        if Set(gaps).count == 1 { return "Even spacing" }
        let first = gaps.first ?? 0, last = gaps.last ?? 0
        let low = min(first, last), high = max(first, last)
        let middle = gaps.dropFirst().dropLast()
        if high - low >= 2,
           middle.allSatisfy({ ($0 > low && $0 < high) || $0 == low + 1 || $0 == high - 1 }) {
            return first < last ? "Slow in" : "Slow out"
        }
        return "Custom spacing"
    }
}

// MARK: - Staging guides (composition, rule of thirds, safe areas)

/// Which framing guides to draw over the stage.
public struct StagingGuideOptions: OptionSet, Equatable, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    /// Rule-of-thirds lines: two vertical and two horizontal.
    public static let thirds = StagingGuideOptions(rawValue: 1 << 0)
    /// Centre cross.
    public static let center = StagingGuideOptions(rawValue: 1 << 1)
    /// Action-safe area (90% of the frame, 5% inset).
    public static let actionSafe = StagingGuideOptions(rawValue: 1 << 2)
    /// Title-safe area (80% of the frame, 10% inset).
    public static let titleSafe = StagingGuideOptions(rawValue: 1 << 3)

    /// Everything a staging pass usually needs.
    public static let all: StagingGuideOptions = [.thirds, .center, .actionSafe, .titleSafe]
}

/// One guide line in stage pixels (origin top-left, like the canvas).
public struct StagingGuideLine: Equatable, Sendable {
    public enum Kind: Sendable {
        case third, center, actionSafe, titleSafe, horizon
    }

    public var kind: Kind
    public var start: TwoDPoint
    public var end: TwoDPoint
    public var isDashed: Bool

    public init(kind: Kind, start: TwoDPoint, end: TwoDPoint, isDashed: Bool) {
        self.kind = kind
        self.start = start
        self.end = end
        self.isDashed = isDashed
    }
}

public enum StagingGuides {
    /// Guide segments for a stage of `width` × `height`.
    public static func lines(
        width: Int,
        height: Int,
        options: StagingGuideOptions
    ) -> [StagingGuideLine] {
        guard width > 0, height > 0, !options.isEmpty else { return [] }
        let w = Float(width), h = Float(height)
        var result: [StagingGuideLine] = []

        if options.contains(.thirds) {
            for fraction in [Float(1) / 3, Float(2) / 3] {
                result.append(StagingGuideLine(
                    kind: .third,
                    start: TwoDPoint(w * fraction, 0),
                    end: TwoDPoint(w * fraction, h),
                    isDashed: false))
                result.append(StagingGuideLine(
                    kind: .third,
                    start: TwoDPoint(0, h * fraction),
                    end: TwoDPoint(w, h * fraction),
                    isDashed: false))
            }
        }
        if options.contains(.center) {
            result.append(StagingGuideLine(
                kind: .center,
                start: TwoDPoint(w / 2, 0),
                end: TwoDPoint(w / 2, h),
                isDashed: true))
            result.append(StagingGuideLine(
                kind: .center,
                start: TwoDPoint(0, h / 2),
                end: TwoDPoint(w, h / 2),
                isDashed: true))
        }
        if options.contains(.actionSafe) {
            result += rectangle(kind: .actionSafe, width: w, height: h, inset: 0.05)
        }
        if options.contains(.titleSafe) {
            result += rectangle(kind: .titleSafe, width: w, height: h, inset: 0.10)
        }
        return result
    }

    private static func rectangle(
        kind: StagingGuideLine.Kind,
        width: Float,
        height: Float,
        inset: Float
    ) -> [StagingGuideLine] {
        let left = width * inset
        let right = width * (1 - inset)
        let top = height * inset
        let bottom = height * (1 - inset)
        return [
            StagingGuideLine(kind: kind, start: TwoDPoint(left, top), end: TwoDPoint(right, top), isDashed: true),
            StagingGuideLine(kind: kind, start: TwoDPoint(right, top), end: TwoDPoint(right, bottom), isDashed: true),
            StagingGuideLine(kind: kind, start: TwoDPoint(right, bottom), end: TwoDPoint(left, bottom), isDashed: true),
            StagingGuideLine(kind: kind, start: TwoDPoint(left, bottom), end: TwoDPoint(left, top), isDashed: true),
        ]
    }

    /// Normalized safe-area rectangle (0...1 stage units) for tests and
    /// compositing checks, e.g. inset 0.1 -> (0.1, 0.1, 0.8, 0.8).
    public static func safeRect(inset: Float) -> (x: Float, y: Float, width: Float, height: Float) {
        let clamped = min(max(inset, 0), 0.5)
        return (clamped, clamped, 1 - clamped * 2, 1 - clamped * 2)
    }
}

// MARK: - Shot checklist (The Fundamentals of Animation)

/// The working method checklist a director runs before a shot leaves the
/// studio, drawn from the book's chapters on story, performance, dope
/// sheets, editing and stop-motion. Automatic checks read the scene;
/// manual questions stay as prompts for the animator to look at.
public enum ShotChecklist {
    public struct Item: Equatable, Sendable, Identifiable {
        public var id: String
        public var category: String
        public var question: String
        public init(id: String, category: String, question: String) {
            self.id = id
            self.category = category
            self.question = question
        }
    }

    public enum Status: String, Sendable {
        case pass
        case look
        case todo

        public var marker: String {
            switch self {
            case .pass: return "✓"
            case .look: return "•"
            case .todo: return "☐"
            }
        }
    }

    public struct Review: Equatable, Sendable, Identifiable {
        public var id: String
        public var category: String
        public var title: String
        public var detail: String
        public var status: Status
        public init(id: String, category: String, title: String, detail: String, status: Status) {
            self.id = id
            self.category = category
            self.title = title
            self.detail = detail
            self.status = status
        }
    }

    /// The manual questions from the book, one simple gesture at a time.
    public static let items: [Item] = [
        Item(id: "story", category: "Story", question: "Is the beat clear without dialogue? Show, don't tell."),
        Item(id: "staging", category: "Staging", question: "Is the main action staged clearly — one simple gesture, readable silhouette, on a thirds line or safe area?"),
        Item(id: "anticipation", category: "Performance", question: "Does the character anticipate before the main action, and think before speaking?"),
        Item(id: "pose-marks", category: "Dope sheet", question: "Are key poses (X), breakdowns (B) and inbetweens (() marked on the exposure sheet?"),
        Item(id: "timing", category: "Timing", question: "Do holds vary (pauses, slow-in/slow-out) instead of dividing the frames equally?"),
        Item(id: "arcs", category: "Motion", question: "Do moving parts travel in arcs via motion paths, not straight lines?"),
        Item(id: "follow-through", category: "Performance", question: "Do overlapping parts (cloth, ears, props) arrive late and settle?"),
        Item(id: "stop-motion", category: "Stop-motion", question: "Is the shot on twos (ones for impact) with consistent step offset between characters?"),
        Item(id: "sound", category: "Sound", question: "Does body language lead the dialogue, with cue markers on the exposure sheet?"),
        Item(id: "edit", category: "Editing", question: "Does every cut have a story motivation — start scenes late, end them early?"),
        Item(id: "finish", category: "Finish", question: "Film look on, palette consistent, and the export watched once at full speed?"),
    ]

    /// Automatic checks plus the manual questions, in a stable order.
    public static func review(_ document: TwoDAnimationDocument) -> [Review] {
        var reviews: [Review] = []
        let drawingLayers = document.layers.filter { $0.kind != .switchGroup }
        let marked = drawingLayers.flatMap { layer in
            layer.cels.compactMap { cel in cel.role.map { (layer: layer, cel: cel, role: $0) } }
        }
        let hasKeys = marked.contains { $0.role == .key }
        let hasLinks = marked.contains { $0.role == .breakdown || $0.role == .inbetween }

        // Dope-sheet marks.
        if marked.isEmpty {
            reviews.append(Review(
                id: "pose-marks", category: "Dope sheet",
                title: "No pose marks on the exposure sheet",
                detail: "Right-click a cel and mark it Key (X), Breakdown (B) or Inbetween ((). Marks are saved in the .toon2d file and feed the Director Check.",
                status: .todo))
        } else if hasKeys, !hasLinks {
            reviews.append(Review(
                id: "pose-marks", category: "Dope sheet",
                title: "Keys marked, but no breakdowns or inbetweens",
                detail: "Breakdowns decide how the character moves between keys. Mark (or draw) a breakdown between far-apart keys.",
                status: .todo))
        } else if !hasKeys {
            reviews.append(Review(
                id: "pose-marks", category: "Dope sheet",
                title: "Linking drawings marked, but no key poses",
                detail: "Mark the main storytelling drawings as Key (X) so timing and spacing can be checked against them.",
                status: .todo))
        } else {
            reviews.append(Review(
                id: "pose-marks", category: "Dope sheet",
                title: "Pose marks present",
                detail: "\(marked.filter { $0.role == .key }.count) key(s), \(marked.filter { $0.role == .breakdown }.count) breakdown(s), \(marked.filter { $0.role == .inbetween }.count) inbetween(s).",
                status: .pass))
        }

        // Holds variety and readability on the busiest drawing layer.
        let holds = drawingLayers.flatMap { layer in
            layer.cels.compactMap { document.exposureLength(forLayer: layer.id, atFrame: $0.frame) }
        }
        if holds.isEmpty {
            reviews.append(Review(
                id: "timing", category: "Timing",
                title: "No drawings to time yet",
                detail: "Draw or import cels, then set holds on the exposure sheet.",
                status: .todo))
        } else {
            let distinct = Set(holds).count
            let longest = holds.max() ?? 0
            let oneFrame = holds.filter { $0 == 1 }.count
            if distinct <= 1, holds.count >= 3 {
                reviews.append(Review(
                    id: "timing", category: "Timing",
                    title: "Every drawing holds for the same length",
                    detail: "Varying holds creates rhythm and pauses. Hold keys longer and let actions move faster through the inbetweens.",
                    status: .todo))
            } else if longest > 48 || oneFrame >= 4 {
                reviews.append(Review(
                    id: "timing", category: "Timing",
                    title: "Check the longest hold and 1-frame holds",
                    detail: "Longest hold is \(longest) frames and \(oneFrame) drawing(s) hold a single frame. Keep long holds for reactions and 1-frame holds for impact frames.",
                    status: .todo))
            } else {
                reviews.append(Review(
                    id: "timing", category: "Timing",
                    title: "Hold lengths vary and read cleanly",
                    detail: "Longest hold is \(longest) frames; holds range across \(distinct) length(s).",
                    status: .pass))
            }
        }

        // Film look.
        reviews.append(Review(
            id: "finish", category: "Finish",
            title: document.look == .none ? "Film look is off" : "Film look is on",
            detail: document.look == .none
                ? "Turn on the Glass Lung Look before the final export so the grade matches the rest of the show."
                : "The scene carries the show's film finish.",
            status: document.look == .none ? .todo : .pass))

        // The manual prompts from the book.
        for item in items where !["pose-marks", "timing", "finish"].contains(item.id) {
            reviews.append(Review(
                id: item.id, category: item.category,
                title: item.question,
                detail: "", status: .look))
        }
        return reviews
    }
}
