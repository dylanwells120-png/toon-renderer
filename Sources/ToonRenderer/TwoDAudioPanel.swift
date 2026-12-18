#if os(macOS)
import AppKit
import ToonCore

/// The audio timeline strip under the exposure sheet: one row per
/// track (Dialogue/Music/SFX/Ambience + custom), clips drawn with
/// waveforms, markers/cues on the top ruler, and the playhead in
/// sync with the exposure sheet (same frame-area geometry).
///
/// Interactions: click a clip to select, drag to move (vertically
/// changes track), drag clip edges to trim, click/drag empty space
/// to seek + scrub-hear, click M/S in a track header to mute/solo,
/// drag the header volume bar. Keyboard (strip focused): M marker,
/// K split at playhead, Delete clip, Shift+←/→ prev/next cue,
/// R record toggle.
@MainActor
final class TwoDAudioStripView: NSView {
    var document = TwoDAnimationDocument() {
        didSet { if document != oldValue { needsDisplay = true } }
    }
    var currentFrame = 0 { didSet { needsDisplay = true } }
    var selectedTrackID: UUID? { didSet { needsDisplay = true } }
    var selectedClipID: UUID? { didSet { needsDisplay = true } }
    /// Waveform peaks per clip id (loaded by the window, cached in
    /// the media layer).
    var peaks: [UUID: [TwoDAudioPeak]] = [:] {
        didSet { needsDisplay = true }
    }
    /// Live recording level 0...1, drawn on the Dialogue row.
    var recordingLevel: Float = 0 { didSet { needsDisplay = true } }
    var isRecording = false { didSet { needsDisplay = true } }
    /// Spectrogram for one clip (spectral view toggle, 0.25.0):
    /// columns of dB bins, drawn inside the clip instead of the
    /// waveform.
    var spectrogram: (clipID: UUID, columns: [[Float]])? {
        didSet { needsDisplay = true }
    }

    var onSelectTrack: ((UUID) -> Void)?
    var onSelectClip: ((UUID?) -> Void)?
    var onSeek: ((Int) -> Void)?
    var onEditBegan: (() -> Void)?
    var onEditEnded: (() -> Void)?
    /// Cumulative drag from the clip's original position.
    var onMoveClip: ((UUID, Int, UUID) -> Void)?
    var onTrimClip: ((UUID, TwoDAudioTimeline.ClipEdge, Int) -> Void)?
    var onToggleMute: ((UUID) -> Void)?
    var onToggleSolo: ((UUID) -> Void)?
    var onTrackVolume: ((UUID, Float) -> Void)?
    var onAddMarkerKey: (() -> Void)?
    var onSplitKey: (() -> Void)?
    var onDeleteClipKey: (() -> Void)?
    var onPreviousCueKey: (() -> Void)?
    var onNextCueKey: (() -> Void)?
    var onRecordKey: (() -> Void)?

    // Same frame-area geometry as the exposure sheet so playheads align.
    private let headerWidth: CGFloat = 124
    private let frameInset: CGFloat = 10
    private let markerHeight: CGFloat = 18
    private let rowHeight: CGFloat = 34

    private enum DragMode {
        case scrub
        case move(clipID: UUID, startFrame: Int)
        case trim(clipID: UUID, edge: TwoDAudioTimeline.ClipEdge)
        case trackVolume(trackID: UUID)
    }
    private var dragMode: DragMode?
    private var dragStartPoint = NSPoint.zero
    private var dragMoved = false

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    private var frameCount: Int {
        max(document.endFrame - document.startFrame + 1, 1)
    }
    private func frameAreaMinX() -> CGFloat { headerWidth + frameInset }
    private func frameAreaWidth() -> CGFloat {
        max(bounds.width - frameAreaMinX() - frameInset, 1)
    }
    private func slotWidth() -> CGFloat {
        frameAreaWidth() / CGFloat(frameCount)
    }
    private func x(forFrame frame: Int) -> CGFloat {
        frameAreaMinX() + CGFloat(frame - document.startFrame) * slotWidth()
    }
    private func frame(atX x: CGFloat) -> Int {
        let raw = document.startFrame
            + Int(floor((x - frameAreaMinX()) / max(slotWidth(), 0.001)))
        return min(max(raw, document.startFrame), document.endFrame)
    }
    private func rowY(_ row: Int) -> CGFloat {
        markerHeight + CGFloat(row) * rowHeight
    }

    private func trackColor(_ kind: TwoDAudioTrackKind) -> NSColor {
        switch kind {
        case .dialogue: NSColor.systemTeal
        case .music: StudioTheme.accent
        case .sfx: NSColor.systemPurple
        case .ambience: NSColor.systemGreen
        case .custom: NSColor.systemBlue
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        StudioTheme.panel.setFill()
        bounds.fill()
        let timeline = document.audioTimeline
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail

        // Marker ruler.
        StudioTheme.raised.setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: markerHeight).fill()
        ("Audio" as NSString).draw(
            at: NSPoint(x: 8, y: 3),
            withAttributes: [
                .font: NSFont.systemFont(ofSize: 10, weight: .semibold),
                .foregroundColor: StudioTheme.textSecondary,
            ])
        for marker in timeline.sortedMarkers {
            let markerX = x(forFrame: marker.frame)
            NSColor.systemYellow.setStroke()
            let line = NSBezierPath()
            line.move(to: NSPoint(x: markerX, y: 2))
            line.line(to: NSPoint(x: markerX, y: bounds.height))
            line.lineWidth = 1
            line.stroke()
            NSColor.systemYellow.setFill()
            let flag = NSBezierPath()
            flag.move(to: NSPoint(x: markerX, y: 2))
            flag.line(to: NSPoint(x: markerX + 7, y: 5))
            flag.line(to: NSPoint(x: markerX, y: 8))
            flag.close()
            flag.fill()
            (marker.name as NSString).draw(
                at: NSPoint(x: markerX + 9, y: 2),
                withAttributes: [
                    .font: NSFont.systemFont(ofSize: 9, weight: .medium),
                    .foregroundColor: NSColor.systemYellow,
                ])
        }

        // Track rows.
        for (row, track) in timeline.tracks.enumerated() {
            let y = rowY(row)
            guard y < bounds.height else { break }
            let audible = timeline.isTrackAudible(track)
            if track.id == selectedTrackID {
                StudioTheme.accentSoft.setFill()
                NSRect(x: 0, y: y, width: bounds.width, height: rowHeight).fill()
            }
            StudioTheme.hairline.setFill()
            NSRect(x: 0, y: y + rowHeight - 1, width: bounds.width, height: 1).fill()
            NSRect(x: headerWidth, y: y, width: 1, height: rowHeight).fill()

            // Header: name, M/S boxes, volume bar.
            (track.name as NSString).draw(
                in: NSRect(x: 6, y: y + 3, width: 74, height: 14),
                withAttributes: [
                    .font: NSFont.systemFont(
                        ofSize: 10,
                        weight: track.id == selectedTrackID ? .semibold : .regular),
                    .foregroundColor: audible
                        ? StudioTheme.textPrimary : StudioTheme.textTertiary,
                    .paragraphStyle: paragraph,
                ])
            drawHeaderBox(
                label: "M", at: NSPoint(x: 84, y: y + 3),
                active: track.isMuted, color: NSColor.systemRed)
            drawHeaderBox(
                label: "S", at: NSPoint(x: 102, y: y + 3),
                active: track.isSolo, color: NSColor.systemYellow)
            // Volume bar (draggable), 0...2 mapped across 104pt.
            let barRect = NSRect(x: 6, y: y + 22, width: 104, height: 5)
            StudioTheme.raised.setFill()
            NSBezierPath(roundedRect: barRect, xRadius: 2, yRadius: 2).fill()
            let fillWidth = barRect.width * CGFloat(min(track.volume, 2) / 2)
            trackColor(track.kind).withAlphaComponent(0.85).setFill()
            NSBezierPath(
                roundedRect: NSRect(
                    x: barRect.minX, y: barRect.minY,
                    width: fillWidth, height: barRect.height),
                xRadius: 2, yRadius: 2).fill()
            // Unity tick.
            StudioTheme.textTertiary.setFill()
            NSRect(x: barRect.minX + barRect.width / 2, y: barRect.minY - 1,
                   width: 1, height: barRect.height + 2).fill()
            if isRecording, track.kind == .dialogue {
                NSColor.systemRed.setFill()
                NSBezierPath(ovalIn: NSRect(
                    x: 112, y: y + 20, width: 8, height: 8)).fill()
                let levelWidth = 104 * CGFloat(recordingLevel)
                NSColor.systemRed.withAlphaComponent(0.5).setFill()
                NSRect(x: 6, y: y + 29, width: levelWidth, height: 3).fill()
            }

            // Clips with waveforms.
            for clip in track.clips {
                let clipX = x(forFrame: clip.startFrame)
                let clipEndX = x(forFrame: clip.endFrame)
                let rect = NSRect(
                    x: clipX + 1, y: y + 4,
                    width: max(clipEndX - clipX - 2, 3), height: rowHeight - 9)
                let dimmed = !audible || clip.isMuted
                let base = trackColor(track.kind)
                base.withAlphaComponent(dimmed ? 0.18 : 0.38).setFill()
                let path = NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4)
                path.fill()
                (clip.id == selectedClipID
                    ? StudioTheme.accent : base.withAlphaComponent(0.8)).setStroke()
                path.lineWidth = clip.id == selectedClipID ? 2 : 1
                path.stroke()

                // Spectral view replaces the waveform for one clip.
                if let spectrogram, spectrogram.clipID == clip.id,
                   !spectrogram.columns.isEmpty, rect.width > 8 {
                    let columns = spectrogram.columns
                    let columnWidth = rect.width / CGFloat(columns.count)
                    for (columnIndex, column) in columns.enumerated() {
                        let binHeight = (rect.height - 12) / CGFloat(max(column.count, 1))
                        for (bin, db) in column.enumerated() {
                            let intensity = CGFloat(min(max((db + 80) / 70, 0), 1))
                            guard intensity > 0.04 else { continue }
                            NSColor(calibratedHue: 0.62 - intensity * 0.55,
                                    saturation: 0.85,
                                    brightness: 0.25 + intensity * 0.75,
                                    alpha: 0.9).setFill()
                            NSRect(
                                x: rect.minX + CGFloat(columnIndex) * columnWidth,
                                y: rect.maxY - 2 - CGFloat(bin + 1) * binHeight,
                                width: max(columnWidth, 1), height: binHeight + 0.5).fill()
                        }
                    }
                }
                // Waveform.
                if spectrogram?.clipID != clip.id,
                   let sourcePeaks = peaks[clip.id], !sourcePeaks.isEmpty,
                   rect.width > 8 {
                    let buckets = max(Int(rect.width / 3), 1)
                    let clipPeaks = TwoDAudioPeaks.clipPeaks(
                        clip: clip, sourcePeaks: sourcePeaks,
                        bucketCount: buckets)
                    base.withAlphaComponent(dimmed ? 0.35 : 0.9).setStroke()
                    let wave = NSBezierPath()
                    wave.lineWidth = 1
                    let midY = rect.midY + 3
                    let amplitude = (rect.height - 12) / 2
                    for (index, peak) in clipPeaks.enumerated() {
                        let px = rect.minX + 2
                            + CGFloat(index) * (rect.width - 4)
                            / CGFloat(max(buckets, 1))
                        wave.move(to: NSPoint(
                            x: px, y: midY - CGFloat(peak.maximum) * amplitude))
                        wave.line(to: NSPoint(
                            x: px, y: midY - CGFloat(peak.minimum) * amplitude))
                    }
                    wave.stroke()
                }
                // Fade wedges.
                StudioTheme.panel.withAlphaComponent(0.55).setFill()
                if clip.fadeInFrames > 0 {
                    let fadeWidth = CGFloat(clip.fadeInFrames) * slotWidth()
                    let wedge = NSBezierPath()
                    wedge.move(to: NSPoint(x: rect.minX, y: rect.minY))
                    wedge.line(to: NSPoint(
                        x: min(rect.minX + fadeWidth, rect.maxX), y: rect.minY))
                    wedge.line(to: NSPoint(x: rect.minX, y: rect.maxY))
                    wedge.close()
                    wedge.fill()
                }
                if clip.fadeOutFrames > 0 {
                    let fadeWidth = CGFloat(clip.fadeOutFrames) * slotWidth()
                    let wedge = NSBezierPath()
                    wedge.move(to: NSPoint(x: rect.maxX, y: rect.minY))
                    wedge.line(to: NSPoint(
                        x: max(rect.maxX - fadeWidth, rect.minX), y: rect.minY))
                    wedge.line(to: NSPoint(x: rect.maxX, y: rect.maxY))
                    wedge.close()
                    wedge.fill()
                }
                let label = clip.name
                    + (clip.loop ? " ⟳" : "")
                    + (clip.isMuted ? " (muted)" : "")
                (label as NSString).draw(
                    in: NSRect(
                        x: rect.minX + 4, y: rect.minY + 1,
                        width: max(rect.width - 8, 0), height: 12),
                    withAttributes: [
                        .font: NSFont.systemFont(ofSize: 9, weight: .semibold),
                        .foregroundColor: dimmed
                            ? StudioTheme.textTertiary : StudioTheme.textPrimary,
                        .paragraphStyle: paragraph,
                    ])
            }
        }

        if timeline.tracks.isEmpty {
            ("No audio tracks — Add Track to begin" as NSString).draw(
                at: NSPoint(x: frameAreaMinX(), y: markerHeight + 8),
                withAttributes: [
                    .font: NSFont.systemFont(ofSize: 10),
                    .foregroundColor: StudioTheme.textTertiary,
                ])
        }

        // Punch region shading (loop recording).
        if let punchIn = timeline.punchInFrame,
           let punchOut = timeline.punchOutFrame, punchOut > punchIn {
            NSColor.systemRed.withAlphaComponent(0.10).setFill()
            NSRect(x: x(forFrame: punchIn), y: markerHeight,
                   width: x(forFrame: punchOut) - x(forFrame: punchIn),
                   height: bounds.height - markerHeight).fill()
            NSColor.systemRed.withAlphaComponent(0.7).setFill()
            NSRect(x: x(forFrame: punchIn), y: markerHeight, width: 1.5,
                   height: bounds.height - markerHeight).fill()
            NSRect(x: x(forFrame: punchOut), y: markerHeight, width: 1.5,
                   height: bounds.height - markerHeight).fill()
        }

        // Automation overlays: track volume (amber) / pan (cyan
        // dashed) across the row; selected clip lanes inside the clip.
        for (row, track) in timeline.tracks.enumerated() {
            let y = rowY(row)
            guard y < bounds.height else { break }
            drawAutomation(
                lanes: track.automation,
                rect: NSRect(x: frameAreaMinX(), y: y + 3,
                             width: frameAreaWidth(), height: rowHeight - 6),
                clipStart: nil)
            if let clip = track.clips.first(where: { $0.id == selectedClipID }) {
                let clipRect = NSRect(
                    x: x(forFrame: clip.startFrame) + 1, y: y + 4,
                    width: max(x(forFrame: clip.endFrame)
                        - x(forFrame: clip.startFrame) - 2, 3),
                    height: rowHeight - 9)
                drawAutomation(lanes: clip.automation, rect: clipRect,
                               clipStart: clip.startFrame)
            }
        }

        // Playhead.
        let clamped = min(max(currentFrame, document.startFrame), document.endFrame)
        let playheadX = x(forFrame: clamped) + slotWidth() / 2
        StudioTheme.accent.setStroke()
        let playhead = NSBezierPath()
        playhead.move(to: NSPoint(x: playheadX, y: 0))
        playhead.line(to: NSPoint(x: playheadX, y: bounds.height))
        playhead.lineWidth = 1.5
        playhead.stroke()
    }

    private func drawAutomation(
        lanes: [TwoDAudioAutomationLane], rect: NSRect, clipStart: Int?
    ) {
        for lane in lanes where lane.points.count >= 1 {
            let isVolume = lane.parameter == .volume
            (isVolume ? NSColor.systemOrange : NSColor.systemCyan).setStroke()
            (isVolume ? NSColor.systemOrange : NSColor.systemCyan).setFill()
            let path = NSBezierPath()
            path.lineWidth = 1.5
            if !isVolume { path.setLineDash([4, 3], count: 2, phase: 0) }
            func point(frame: Int, value: Float) -> NSPoint {
                let px: CGFloat
                if let clipStart {
                    px = rect.minX + CGFloat(frame - clipStart) * slotWidth()
                } else {
                    px = x(forFrame: frame)
                }
                let normalized: CGFloat = isVolume
                    ? CGFloat(min(max(value, 0), 2) / 2)
                    : CGFloat((value + 1) / 2)
                return NSPoint(x: px, y: rect.maxY - normalized * rect.height)
            }
            // Sample the lane across the visible frames.
            let startFrame = clipStart ?? document.startFrame
            let endFrame = clipStart.map {
                $0 + Int(rect.width / max(slotWidth(), 0.001))
            } ?? document.endFrame
            var first = true
            for frame in stride(from: startFrame, through: endFrame,
                                by: max((endFrame - startFrame) / 120, 1)) {
                guard let value = lane.value(atFrame: frame) else { continue }
                let pt = point(frame: frame, value: value)
                if first { path.move(to: pt); first = false }
                else { path.line(to: pt) }
            }
            path.stroke()
            for automationPoint in lane.points {
                let pt = point(frame: automationPoint.frame,
                               value: automationPoint.value)
                NSBezierPath(ovalIn: NSRect(
                    x: pt.x - 3, y: pt.y - 3, width: 6, height: 6)).fill()
            }
        }
    }

    private func drawHeaderBox(
        label: String, at origin: NSPoint, active: Bool, color: NSColor
    ) {
        let rect = NSRect(x: origin.x, y: origin.y, width: 16, height: 14)
        (active ? color : StudioTheme.raised).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3).fill()
        (label as NSString).draw(
            in: NSRect(x: rect.minX + 4, y: rect.minY + 1, width: 10, height: 12),
            withAttributes: [
                .font: NSFont.systemFont(ofSize: 9, weight: .bold),
                .foregroundColor: active
                    ? NSColor.black : StudioTheme.textSecondary,
            ])
    }

    // MARK: Mouse

    private func hitClip(at point: NSPoint)
        -> (track: TwoDAudioTrack, clip: TwoDAudioClip, edge: TwoDAudioTimeline.ClipEdge?)?
    {
        let row = Int((point.y - markerHeight) / rowHeight)
        guard document.audioTimeline.tracks.indices.contains(row),
              point.x >= frameAreaMinX() else { return nil }
        let track = document.audioTimeline.tracks[row]
        // Topmost (last drawn) clip wins.
        for clip in track.clips.reversed() {
            let clipX = x(forFrame: clip.startFrame)
            let clipEndX = x(forFrame: clip.endFrame)
            guard point.x >= clipX, point.x <= clipEndX else { continue }
            let edge: TwoDAudioTimeline.ClipEdge?
            if point.x - clipX <= 6 {
                edge = .leading
            } else if clipEndX - point.x <= 6 {
                edge = .trailing
            } else {
                edge = nil
            }
            return (track, clip, edge)
        }
        return nil
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        dragStartPoint = point
        dragMoved = false
        let timeline = document.audioTimeline

        // Header interactions.
        if point.x < headerWidth, point.y >= markerHeight {
            let row = Int((point.y - markerHeight) / rowHeight)
            guard timeline.tracks.indices.contains(row) else { return }
            let track = timeline.tracks[row]
            onSelectTrack?(track.id)
            let y = rowY(row)
            if NSRect(x: 84, y: y + 3, width: 16, height: 14).contains(point) {
                onToggleMute?(track.id)
                return
            }
            if NSRect(x: 102, y: y + 3, width: 16, height: 14).contains(point) {
                onToggleSolo?(track.id)
                return
            }
            if point.y >= y + 19, point.y <= y + 30 {
                dragMode = .trackVolume(trackID: track.id)
                onEditBegan?()
                updateTrackVolume(trackID: track.id, atX: point.x)
                return
            }
            return
        }

        if let hit = hitClip(at: point) {
            onSelectTrack?(hit.track.id)
            onSelectClip?(hit.clip.id)
            onEditBegan?()
            if let edge = hit.edge {
                dragMode = .trim(clipID: hit.clip.id, edge: edge)
            } else {
                dragMode = .move(
                    clipID: hit.clip.id, startFrame: hit.clip.startFrame)
            }
            return
        }

        // Empty space / marker ruler: seek + scrub.
        if point.y >= markerHeight {
            let row = Int((point.y - markerHeight) / rowHeight)
            if timeline.tracks.indices.contains(row) {
                onSelectTrack?(timeline.tracks[row].id)
            }
            onSelectClip?(nil)
        }
        dragMode = .scrub
        onSeek?(frame(atX: point.x))
    }

    override func mouseDragged(with event: NSEvent) {
        guard let dragMode else { return }
        let point = convert(event.locationInWindow, from: nil)
        if abs(point.x - dragStartPoint.x) > 2
            || abs(point.y - dragStartPoint.y) > 2 {
            dragMoved = true
        }
        let deltaFrames = Int(
            ((point.x - dragStartPoint.x) / max(slotWidth(), 0.001)).rounded())
        switch dragMode {
        case .scrub:
            onSeek?(frame(atX: point.x))
        case .move(let clipID, let startFrame):
            let row = Int((point.y - markerHeight) / rowHeight)
            let tracks = document.audioTimeline.tracks
            let targetRow = min(max(row, 0), max(tracks.count - 1, 0))
            guard tracks.indices.contains(targetRow) else { return }
            onMoveClip?(
                clipID, max(startFrame + deltaFrames, 0), tracks[targetRow].id)
        case .trim(let clipID, let edge):
            onTrimClip?(clipID, edge, deltaFrames)
        case .trackVolume(let trackID):
            updateTrackVolume(trackID: trackID, atX: point.x)
        }
    }

    override func mouseUp(with event: NSEvent) {
        if dragMode != nil {
            switch dragMode {
            case .move, .trim, .trackVolume:
                onEditEnded?()
            case .scrub, nil:
                break
            }
        }
        dragMode = nil
        dragMoved = false
    }

    private func updateTrackVolume(trackID: UUID, atX x: CGFloat) {
        let fraction = min(max((x - 6) / 104, 0), 1)
        onTrackVolume?(trackID, Float(fraction) * 2)
    }

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags
        switch event.keyCode {
        case 51, 117: // Delete
            onDeleteClipKey?()
        case 123 where modifiers.contains(.shift): // ←
            onPreviousCueKey?()
        case 124 where modifiers.contains(.shift): // →
            onNextCueKey?()
        default:
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "m": onAddMarkerKey?()
            case "k": onSplitKey?()
            case "r": onRecordKey?()
            default: super.keyDown(with: event)
            }
        }
    }
}

/// Small horizontal level meter for recording.
@MainActor
final class TwoDAudioLevelMeterView: NSView {
    var level: Float = 0 { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        StudioTheme.raised.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 3, yRadius: 3).fill()
        let width = bounds.width * CGFloat(min(max(level, 0), 1))
        (level > 0.85 ? NSColor.systemRed : NSColor.systemGreen).setFill()
        NSBezierPath(
            roundedRect: NSRect(
                x: 0, y: 0, width: width, height: bounds.height),
            xRadius: 3, yRadius: 3).fill()
    }
}
#endif
