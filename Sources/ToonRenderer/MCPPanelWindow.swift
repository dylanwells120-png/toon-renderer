#if os(macOS)
import AppKit
import StudioMCPBridge

/// Built-in MCP control panel (App menu, Help menu, 2D toolbar). Shows
/// whether the live bridge is running, where its socket and bundled
/// `ToonStudioMCP` binary are, and copies a ready client config.
@MainActor
final class MCPPanelWindow: NSObject, NSWindowDelegate {
    static let shared = MCPPanelWindow()

    private var window: NSWindow?
    private var statusDot: NSTextField?
    private var statusLabel: NSTextField?
    private var toggleButton: NSButton?
    private var configView: NSTextView?
    private var feedbackLabel: NSTextField?

    var isRunningProvider: (() -> Bool)?
    var startAction: (() -> Void)?
    var stopAction: (() -> Void)?

    func show() {
        if let window {
            refresh()
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 660, height: 500),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "MCP Server"
        StudioTheme.apply(to: window)
        window.isReleasedWhenClosed = false
        window.delegate = self
        self.window = window

        let heading = NSTextField(labelWithString: "MCP Server")
        heading.font = NSFont.systemFont(ofSize: 22, weight: .bold)
        heading.textColor = StudioTheme.textPrimary

        let intro = NSTextField(wrappingLabelWithString:
            "An AI assistant can drive Toon Studio through MCP. The live "
            + "bridge is built into this app and starts with it. Add the "
            + "client config below to your MCP client, or click Copy Client "
            + "Config and paste it in.")
        intro.font = StudioTheme.bodyFont
        intro.textColor = StudioTheme.textSecondary

        let dot = NSTextField(labelWithString: "●")
        dot.font = NSFont.systemFont(ofSize: 13, weight: .bold)
        statusDot = dot
        let status = NSTextField(labelWithString: "")
        status.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        status.textColor = StudioTheme.textPrimary
        statusLabel = status
        let statusRow = NSStackView(views: [dot, status])
        statusRow.orientation = .horizontal
        statusRow.alignment = .centerY
        statusRow.spacing = StudioTheme.spacingS

        let socketLabel = Self.pathLabel(StudioBridgePaths.socket.path)
        let commandLabel = Self.pathLabel(Self.serverCommandPath())
        let details = NSStackView(views: [
            Self.captionRow("Socket", socketLabel),
            Self.captionRow("Server command", commandLabel),
        ])
        details.orientation = .vertical
        details.alignment = .leading
        details.spacing = StudioTheme.spacingS

        let configCaption = StudioTheme.fieldLabel("MCP CLIENT CONFIG")
        let configView = NSTextView(frame: NSRect(x: 0, y: 0, width: 580, height: 120))
        configView.isEditable = false
        configView.isSelectable = true
        configView.isRichText = false
        configView.drawsBackground = true
        configView.backgroundColor = StudioTheme.raised
        configView.textColor = StudioTheme.textPrimary
        configView.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        configView.textContainerInset = NSSize(width: 10, height: 10)
        configView.isVerticallyResizable = true
        configView.isHorizontallyResizable = false
        configView.autoresizingMask = [.width]
        configView.textContainer?.widthTracksTextView = true
        self.configView = configView
        let configScroll = NSScrollView()
        configScroll.documentView = configView
        configScroll.hasVerticalScroller = true
        configScroll.borderType = .noBorder
        configScroll.drawsBackground = true
        configScroll.backgroundColor = StudioTheme.raised
        configScroll.wantsLayer = true
        configScroll.layer?.cornerRadius = 8
        configScroll.layer?.masksToBounds = true
        configScroll.translatesAutoresizingMaskIntoConstraints = false
        configScroll.heightAnchor.constraint(equalToConstant: 132).isActive = true
        configScroll.widthAnchor.constraint(equalToConstant: 600).isActive = true

        let note = NSTextField(wrappingLabelWithString:
            "For headless mode (no app window), add \"--headless\" to args. "
            + "Tools cover 2D drawing, layers, audio, camera, look, sculpt, "
            + "flood fill, FX, Copilot requests, 3D scenes, projects and "
            + "renders. Only local processes can reach the socket.")
        note.font = StudioTheme.smallFont
        note.textColor = StudioTheme.textSecondary

        let feedback = NSTextField(labelWithString: "")
        feedback.font = StudioTheme.smallFont
        feedback.textColor = StudioTheme.accent
        feedbackLabel = feedback

        let copyButton = makeButton(
            "Copy Client Config", symbol: "doc.on.doc", #selector(copyConfig), primary: true)
        let revealButton = makeButton(
            "Reveal MCP Folder", symbol: "folder", #selector(revealFolder))
        let toggle = makeButton("Stop Server", symbol: "stop.circle", #selector(toggleServer))
        toggleButton = toggle
        let closeButton = makeButton("Close", symbol: "xmark", #selector(closePanel))
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        spacer.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        let buttonRow = NSStackView(views: [copyButton, revealButton, toggle, spacer, closeButton])
        buttonRow.orientation = .horizontal
        buttonRow.alignment = .centerY
        buttonRow.spacing = StudioTheme.spacingS
        buttonRow.translatesAutoresizingMaskIntoConstraints = false
        buttonRow.widthAnchor.constraint(equalToConstant: 600).isActive = true

        let stack = NSStackView(views: [
            heading, intro, statusRow, details, configCaption, configScroll, note, feedback, buttonRow,
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = StudioTheme.spacingM
        stack.translatesAutoresizingMaskIntoConstraints = false

        let content = NSView(frame: NSRect(x: 0, y: 0, width: 660, height: 500))
        content.addSubview(stack)
        window.contentView = content
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -20),
        ])
        for view in [heading, intro, statusRow, details, configCaption, configScroll, note, feedback, buttonRow] {
            view.widthAnchor.constraint(equalToConstant: 600).isActive = true
        }
        for view in [socketLabel, commandLabel] {
            view.widthAnchor.constraint(lessThanOrEqualToConstant: 470).isActive = true
        }

        refresh()
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
    }

    // MARK: Actions

    @objc private func copyConfig() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(Self.clientConfig(), forType: .string)
        feedbackLabel?.stringValue = "Client config copied to the clipboard."
    }

    @objc private func revealFolder() {
        let folder = StudioBridgePaths.directory
        try? FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        NSWorkspace.shared.open(folder)
    }

    @objc private func toggleServer() {
        let running = isRunningProvider?() ?? false
        if running {
            stopAction?()
        } else {
            startAction?()
        }
        refresh()
    }

    @objc private func closePanel() {
        window?.close()
    }

    // MARK: State

    private func refresh() {
        let running = isRunningProvider?() ?? false
        statusDot?.textColor = running ? .systemGreen : StudioTheme.textTertiary
        statusLabel?.stringValue = running
            ? "Running — listening for MCP clients"
            : "Stopped — start it to let an AI connect"
        if let toggleButton {
            let title = running ? "Stop Server" : "Start Server"
            StudioTheme.setTitle(title, on: toggleButton)
            toggleButton.image = StudioTheme.symbolImage(
                running ? "stop.circle" : "play.circle", accessibilityDescription: title)
            toggleButton.toolTip = title
            toggleButton.setAccessibilityLabel(title)
        }
        let wasEditable = configView?.isEditable
        configView?.string = Self.clientConfig()
        configView?.isEditable = wasEditable ?? false
    }

    // MARK: Helpers

    nonisolated static func clientConfig(command: String = serverCommandPath()) -> String {
        let config: [String: Any] = [
            "mcpServers": [
                "toon-studio": [
                    "command": command,
                    "args": [],
                ],
            ],
        ]
        if let data = try? JSONSerialization.data(
            withJSONObject: config,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
           let text = String(data: data, encoding: .utf8) {
            return text
        }
        return "{\"mcpServers\":{\"toon-studio\":{\"command\":\"\(command)\",\"args\":[]}}}"
    }

    /// Prefer the helper bundled in the app; fall back to a local repo build
    /// when the app runs from source or an older bundle lacks the helper.
    nonisolated static func serverCommandPath() -> String {
        let fileManager = FileManager.default
        if let resource = Bundle.main.resourceURL {
            let bundled = resource.appendingPathComponent("ToonStudioMCP")
            if fileManager.isExecutableFile(atPath: bundled.path) {
                return bundled.path
            }
        }
        let home = fileManager.homeDirectoryForCurrentUser
        let cwd = URL(fileURLWithPath: fileManager.currentDirectoryPath)
        let candidates = [
            cwd.appendingPathComponent(".build/release/ToonStudioMCP"),
            cwd.appendingPathComponent(".build/debug/ToonStudioMCP"),
            home.appendingPathComponent("Developer/toon-renderer/.build/release/ToonStudioMCP"),
            home.appendingPathComponent("Developer/toon-renderer/.build/debug/ToonStudioMCP"),
        ]
        if let found = candidates.first(where: {
            fileManager.isExecutableFile(atPath: $0.path)
        }) {
            return found.path
        }
        if let resource = Bundle.main.resourceURL {
            return resource.appendingPathComponent("ToonStudioMCP").path
        }
        return "ToonStudioMCP"
    }

    private static func pathLabel(_ path: String) -> NSTextField {
        let label = NSTextField(labelWithString: path)
        label.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        label.textColor = StudioTheme.textPrimary
        label.isSelectable = true
        label.lineBreakMode = .byTruncatingMiddle
        label.toolTip = path
        return label
    }

    private static func captionRow(_ title: String, _ value: NSTextField) -> NSStackView {
        let label = StudioTheme.fieldLabel(title)
        label.widthAnchor.constraint(equalToConstant: 110).isActive = true
        let row = NSStackView(views: [label, value])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = StudioTheme.spacingS
        return row
    }

    private func makeButton(
        _ title: String, symbol: String, _ action: Selector, primary: Bool = false
    ) -> NSButton {
        let button = ThemedButton(title: title, target: self, action: action)
        button.image = StudioTheme.symbolImage(symbol, accessibilityDescription: title)
        button.imagePosition = .imageLeading
        button.toolTip = title
        button.setAccessibilityLabel(title)
        StudioTheme.style(button, as: primary ? .primary : .secondary)
        return button
    }
}
#endif
