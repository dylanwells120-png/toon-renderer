#if os(macOS)
import AppKit

/// Timeline strip canvas: frame ruler, keyframe diamonds, play head.
/// Click or drag to move the play head.
@MainActor
final class TimelineView: NSView {
    var startFrame = 0 { didSet { if oldValue != startFrame { needsDisplay = true } } }
    var endFrame = 23 { didSet { if oldValue != endFrame { needsDisplay = true } } }
    var currentFrame = 0 { didSet { if oldValue != currentFrame { needsDisplay = true } } }
    /// The frame whose pose is shown (on-twos holds this behind the play head).
    var steppedFrame = 0 { didSet { if oldValue != steppedFrame { needsDisplay = true } } }
    var keyFrames: [Int] = [] { didSet { if oldValue != keyFrames { needsDisplay = true } } }
    var onSeek: ((Int) -> Void)?

    private let horizontalMargin: CGFloat = 16

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    private var usableWidth: CGFloat {
        max(bounds.width - horizontalMargin * 2, 1)
    }

    private func x(forFrame frame: Int) -> CGFloat {
        let span = max(endFrame - startFrame, 1)
        let t = CGFloat(frame - startFrame) / CGFloat(span)
        return horizontalMargin + min(max(t, 0), 1) * usableWidth
    }

    private func frame(atX x: CGFloat) -> Int {
        let t = min(max((x - horizontalMargin) / usableWidth, 0), 1)
        let raw = Double(startFrame) + Double(t) * Double(max(endFrame - startFrame, 0))
        return Int(raw.rounded())
    }

    private func majorStep(for frameCount: Int) -> Int {
        let maxLabels = max(2, Int(usableWidth / 64))
        let raw = Double(max(frameCount, 1)) / Double(maxLabels)
        let choices = [1, 2, 5, 10, 12, 15, 20, 24, 30, 48, 50, 60, 100, 120, 150, 240, 300, 480, 600, 1000, 1200, 2400, 3000, 6000]
        for choice in choices where Double(choice) >= raw {
            return choice
        }
        return choices.last ?? 6000
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()

        // Background
        NSColor(calibratedWhite: 0.12, alpha: 1).setFill()
        bounds.fill()

        // Frame range bar
        let barRect = NSRect(
            x: horizontalMargin,
            y: 30,
            width: usableWidth,
            height: 8
        )
        NSColor(calibratedWhite: 0.24, alpha: 1).setFill()
        NSBezierPath(roundedRect: barRect, xRadius: 4, yRadius: 4).fill()

        // Ruler ticks and labels
        let frameCount = max(endFrame - startFrame, 0)
        let major = majorStep(for: frameCount)
        let minor = max(1, major / 4)
        let tickColor = NSColor(calibratedWhite: 0.45, alpha: 1)
        let labelAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]

        var frame = startFrame
        while frame <= endFrame {
            let tickX = x(forFrame: frame).rounded()
            let isMajor = (frame - startFrame) % major == 0
            let isMinor = (frame - startFrame) % minor == 0
            if isMajor {
                tickColor.setStroke()
                let tick = NSBezierPath()
                tick.move(to: NSPoint(x: tickX, y: 18))
                tick.line(to: NSPoint(x: tickX, y: 26))
                tick.lineWidth = 1
                tick.stroke()
                let text = "\(frame)" as NSString
                let size = text.size(withAttributes: labelAttributes)
                let textX = min(max(tickX - size.width / 2, 2), bounds.width - size.width - 2)
                text.draw(at: NSPoint(x: textX, y: 3), withAttributes: labelAttributes)
            } else if isMinor && frameCount <= 2000 {
                NSColor(calibratedWhite: 0.32, alpha: 1).setStroke()
                let tick = NSBezierPath()
                tick.move(to: NSPoint(x: tickX, y: 21))
                tick.line(to: NSPoint(x: tickX, y: 26))
                tick.lineWidth = 1
                tick.stroke()
            }
            if frame == endFrame && frameCount > 0 && (frame - startFrame) % major != 0 {
                // Always label the last frame.
                tickColor.setStroke()
                let tick = NSBezierPath()
                tick.move(to: NSPoint(x: tickX, y: 18))
                tick.line(to: NSPoint(x: tickX, y: 26))
                tick.lineWidth = 1
                tick.stroke()
                let text = "\(frame)" as NSString
                let size = text.size(withAttributes: labelAttributes)
                let textX = min(max(tickX - size.width / 2, 2), bounds.width - size.width - 2)
                text.draw(at: NSPoint(x: textX, y: 3), withAttributes: labelAttributes)
            }
            frame += 1
        }

        // Keyframe diamonds
        let diamondY: CGFloat = 54
        let diamondHalf: CGFloat = 5
        for keyFrame in keyFrames {
            guard keyFrame >= startFrame, keyFrame <= endFrame else { continue }
            let centerX = x(forFrame: keyFrame)
            let diamond = NSBezierPath()
            diamond.move(to: NSPoint(x: centerX, y: diamondY - diamondHalf))
            diamond.line(to: NSPoint(x: centerX + diamondHalf, y: diamondY))
            diamond.line(to: NSPoint(x: centerX, y: diamondY + diamondHalf))
            diamond.line(to: NSPoint(x: centerX - diamondHalf, y: diamondY))
            diamond.close()
            NSColor.systemOrange.setFill()
            diamond.fill()
            NSColor(calibratedWhite: 0.1, alpha: 0.8).setStroke()
            diamond.lineWidth = 1
            diamond.stroke()
        }

        // Stepped pose marker (when it differs from the play head)
        if steppedFrame != currentFrame, steppedFrame >= startFrame, steppedFrame <= endFrame {
            let steppedX = x(forFrame: steppedFrame).rounded()
            let steppedLine = NSBezierPath()
            steppedLine.move(to: NSPoint(x: steppedX, y: 28))
            steppedLine.line(to: NSPoint(x: steppedX, y: bounds.height - 6))
            NSColor.systemTeal.withAlphaComponent(0.7).setStroke()
            steppedLine.lineWidth = 1
            steppedLine.stroke()
        }

        // Play head
        if currentFrame >= startFrame, currentFrame <= endFrame {
            let playX = x(forFrame: currentFrame).rounded()
            let line = NSBezierPath()
            line.move(to: NSPoint(x: playX, y: 16))
            line.line(to: NSPoint(x: playX, y: bounds.height - 4))
            NSColor.systemYellow.setStroke()
            line.lineWidth = 2
            line.stroke()

            let handle = NSBezierPath()
            handle.move(to: NSPoint(x: playX - 5, y: 14))
            handle.line(to: NSPoint(x: playX + 5, y: 14))
            handle.line(to: NSPoint(x: playX, y: 22))
            handle.close()
            NSColor.systemYellow.setFill()
            handle.fill()
        }

        context.restoreGState()
    }

    override func mouseDown(with event: NSEvent) {
        seek(from: event)
    }

    override func mouseDragged(with event: NSEvent) {
        seek(from: event)
    }

    private func seek(from event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        onSeek?(frame(atX: point.x))
    }
}
#endif
