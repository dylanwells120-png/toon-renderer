#if os(macOS)
import AppKit
import MetalKit

/// Metal view with mouse controls. The app decides what a drag does: orbit
/// the free view, move or rotate the selection, or click to select a mesh.
final class RenderView: MTKView {
    var onPointerDown: (@MainActor (_ point: NSPoint) -> Void)?
    var onPointerDrag: (@MainActor (_ point: NSPoint, _ deltaX: Float, _ deltaY: Float) -> Void)?
    var onPointerUp: (@MainActor (_ point: NSPoint) -> Void)?
    var onZoom: (@MainActor (_ delta: Float) -> Void)?

    private var lastMousePoint: NSPoint?

    override var acceptsFirstResponder: Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        lastMousePoint = point
        onPointerDown?(point)
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let last = lastMousePoint {
            onPointerDrag?(point, Float(point.x - last.x), Float(point.y - last.y))
        }
        lastMousePoint = point
    }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        lastMousePoint = nil
        onPointerUp?(point)
    }

    override func scrollWheel(with event: NSEvent) {
        onZoom?(Float(event.scrollingDeltaY))
    }
}
#endif
