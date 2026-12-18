#if os(macOS)
import AppKit
import ToonCore

/// The in-app how-to guide, opened by the Help button at the top of the
/// main and 2D windows (and Help menu). Content is `StudioGuide` in
/// ToonCore; this is just a scrollable, styled text window — no browser.
@MainActor
final class HelpGuideWindow: NSObject, NSWindowDelegate {
    static let shared = HelpGuideWindow()

    private var window: NSWindow?

    func show() {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 820),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = StudioGuide.title
        StudioTheme.apply(to: window)
        window.minSize = NSSize(width: 480, height: 420)
        window.delegate = self
        window.isReleasedWhenClosed = false

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false

        let textView = NSTextView()
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = true
        textView.backgroundColor = StudioTheme.panel
        textView.textContainerInset = NSSize(width: 28, height: 24)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textStorage?.setAttributedString(Self.attributedGuide())

        scroll.documentView = textView
        window.contentView = scroll
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: window.contentView!.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: window.contentView!.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: window.contentView!.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: window.contentView!.bottomAnchor),
        ])

        self.window = window
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        // Start at the top, not wherever the text view lands.
        textView.scrollToBeginningOfDocument(nil)
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
    }

    /// Headings bold/large, body regular, "- " lines as bullets with a
    /// hanging indent. Deliberately simple — no markdown engine.
    private static func attributedGuide() -> NSAttributedString {
        let result = NSMutableAttributedString()
        let titleStyle = NSMutableParagraphStyle()
        titleStyle.paragraphSpacing = 14
        result.append(NSAttributedString(
            string: StudioGuide.title + "\n",
            attributes: [
                .font: NSFont.systemFont(ofSize: 24, weight: .bold),
                .foregroundColor: StudioTheme.textPrimary,
                .paragraphStyle: titleStyle,
            ]
        ))
        for section in StudioGuide.sections {
            let headingStyle = NSMutableParagraphStyle()
            headingStyle.paragraphSpacingBefore = 18
            headingStyle.paragraphSpacing = 6
            result.append(NSAttributedString(
                string: section.title + "\n",
                attributes: [
                    .font: NSFont.systemFont(ofSize: 16, weight: .semibold),
                    .foregroundColor: StudioTheme.accent,
                    .paragraphStyle: headingStyle,
                ]
            ))
            for rawLine in section.body.split(separator: "\n", omittingEmptySubsequences: false) {
                let line = String(rawLine)
                if line.isEmpty {
                    result.append(NSAttributedString(string: "\n"))
                    continue
                }
                let style = NSMutableParagraphStyle()
                style.lineSpacing = 3
                style.paragraphSpacing = 4
                var text = line
                if line.hasPrefix("- ") {
                    text = "•  " + line.dropFirst(2)
                    style.firstLineHeadIndent = 14
                    style.headIndent = 30
                }
                result.append(NSAttributedString(
                    string: text + "\n",
                    attributes: [
                        .font: NSFont.systemFont(ofSize: 13),
                        .foregroundColor: StudioTheme.textPrimary,
                        .paragraphStyle: style,
                    ]
                ))
            }
        }
        return result
    }
}
#endif
