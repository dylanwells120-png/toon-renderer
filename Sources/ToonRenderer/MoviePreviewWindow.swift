import AVKit
import AppKit

@MainActor
final class MoviePreviewWindow: NSObject, NSWindowDelegate {
    private let window: NSWindow
    private let player: AVPlayer
    private let temporaryDirectory: URL
    private let onClose: (String?) -> Void

    init(url: URL, temporaryDirectory: URL, title: String, onClose: @escaping (String?) -> Void) {
        self.temporaryDirectory = temporaryDirectory
        self.onClose = onClose
        player = AVPlayer(url: url)
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        super.init()

        window.title = title
        StudioTheme.apply(to: window)
        window.minSize = NSSize(width: 480, height: 320)
        window.isReleasedWhenClosed = false
        window.delegate = self

        let playerView = AVPlayerView(frame: window.contentView?.bounds ?? .zero)
        playerView.autoresizingMask = [.width, .height]
        playerView.controlsStyle = .inline
        playerView.videoGravity = .resizeAspect
        playerView.player = player
        window.contentView?.addSubview(playerView)
    }

    func show() {
        window.center()
        window.makeKeyAndOrderFront(nil)
        player.play()
    }

    func close() {
        window.close()
    }

    func windowWillClose(_ notification: Notification) {
        player.pause()
        var cleanupError: String?
        if FileManager.default.fileExists(atPath: temporaryDirectory.path) {
            do {
                try FileManager.default.removeItem(at: temporaryDirectory)
            } catch {
                cleanupError = "Could not remove temporary movie preview at \(temporaryDirectory.path): \(error.localizedDescription)"
            }
        }
        onClose(cleanupError)
    }
}
