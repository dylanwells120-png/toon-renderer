#if os(macOS)
import AppKit
import MetalKit

/// Metal view with simple mouse controls: drag to orbit, scroll to zoom.
final class RenderView: MTKView {
    var onOrbit: (@MainActor (_ deltaX: Float, _ deltaY: Float) -> Void)?
    var onZoom: (@MainActor (_ delta: Float) -> Void)?

    private var lastMousePoint: NSPoint?

    override var acceptsFirstResponder: Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        lastMousePoint = convert(event.locationInWindow, from: nil)
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let last = lastMousePoint {
            onOrbit?(Float(point.x - last.x), Float(point.y - last.y))
        }
        lastMousePoint = point
    }

    override func mouseUp(with event: NSEvent) {
        lastMousePoint = nil
    }

    override func scrollWheel(with event: NSEvent) {
        onZoom?(Float(event.scrollingDeltaY))
    }
}
#endif
