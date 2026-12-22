#if os(macOS)
import AppKit

/// Toon Studio's design system: one dark, professional look for every window.
///
/// Palette: deep charcoal panels, slightly raised surfaces, hairline
/// separators, and a single warm-amber accent (the Glass Lung sodium light)
/// reserved for primary actions, selection, and the playhead. Everything is
/// laid out on an 8pt grid with consistent control heights so the studio
/// reads as one product instead of a pile of default AppKit bezels.
@MainActor
enum StudioTheme {
    // MARK: Palette

    /// Window / canvas surround — the darkest tone, so artwork pops.
    static let background = NSColor(srgbRed: 0.086, green: 0.090, blue: 0.106, alpha: 1) // #16171B
    /// Toolbar and side-panel surface.
    static let panel = NSColor(srgbRed: 0.118, green: 0.122, blue: 0.141, alpha: 1) // #1E1F24
    /// Cards and raised controls sitting on a panel.
    static let raised = NSColor(srgbRed: 0.161, green: 0.169, blue: 0.192, alpha: 1) // #292B31
    /// Raised surface under the pointer.
    static let raisedHover = NSColor(srgbRed: 0.196, green: 0.204, blue: 0.231, alpha: 1) // #32343B
    /// Hairline borders and separators.
    static let hairline = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.09)
    /// The one accent: sodium amber. Primary actions, selection, playhead.
    static let accent = NSColor(srgbRed: 0.910, green: 0.639, blue: 0.239, alpha: 1) // #E8A33D
    /// Accent at low alpha, for selected-tool fills and playhead washes.
    static let accentSoft = accent.withAlphaComponent(0.22)
    /// Text on top of the accent.
    static let onAccent = NSColor(srgbRed: 0.129, green: 0.090, blue: 0.031, alpha: 1)

    static let textPrimary = NSColor(srgbRed: 0.929, green: 0.933, blue: 0.945, alpha: 1)
    static let textSecondary = NSColor(srgbRed: 0.639, green: 0.651, blue: 0.686, alpha: 1)
    static let textTertiary = NSColor(srgbRed: 0.451, green: 0.463, blue: 0.502, alpha: 1)

    // MARK: Metrics (8pt grid)

    static let spacingXS: CGFloat = 4
    static let spacingS: CGFloat = 8
    static let spacingM: CGFloat = 12
    static let spacingL: CGFloat = 16
    static let cornerRadius: CGFloat = 8
    static let controlHeight: CGFloat = 28
    static let toolbarHeight: CGFloat = 32

    // MARK: Typography

    static let sectionFont = NSFont.systemFont(ofSize: 11, weight: .semibold)
    static let bodyFont = NSFont.systemFont(ofSize: 12)
    static let smallFont = NSFont.systemFont(ofSize: 11)
    static let monoFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)

    /// Force the dark studio appearance on a window (and its sheets/menus).
    static func apply(to window: NSWindow) {
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = background
        window.titlebarAppearsTransparent = false
    }

    /// Force dark appearance app-wide; call once at launch.
    static func applyToApp() {
        NSApp.appearance = NSAppearance(named: .darkAqua)
    }

    // MARK: Buttons

    enum ButtonKind {
        case primary   // accent-filled: Play, New Project, the one main action
        case secondary // raised surface + hairline: everyday actions
        case icon      // square icon-only toolbar button
        case tool      // toggle tool button with a clear selected state
    }

    /// Paint a button in the theme without adding layout constraints
    /// (for frame-based windows). `style` adds the standard heights.
    static func paint(_ button: NSButton, as kind: ButtonKind) {
        button.isBordered = false
        button.bezelStyle = .rounded
        button.controlSize = .regular
        button.wantsLayer = true
        button.layer?.cornerRadius = cornerRadius - 2
        button.layer?.borderWidth = 1
        if let themed = button as? ThemedButton {
            themed.kind = kind
            themed.refresh()
        } else {
            refresh(button, as: kind, selected: button.state == .on, hovering: false)
        }
    }

    static func style(_ button: NSButton, as kind: ButtonKind) {
        paint(button, as: kind)
        // Icon-only buttons (empty title) are always square toolbar buttons,
        // including amber primaries like New Project and Play.
        let iconOnly = kind == .icon || button.title.isEmpty
        button.heightAnchor.constraint(
            equalToConstant: iconOnly ? toolbarHeight : controlHeight
        ).isActive = true
        if iconOnly {
            button.widthAnchor.constraint(equalToConstant: toolbarHeight).isActive = true
        }
    }

    /// SF Symbol image at a consistent toolbar size.
    static func symbolImage(_ name: String, accessibilityDescription: String) -> NSImage? {
        let image = NSImage(systemSymbolName: name, accessibilityDescription: accessibilityDescription)
        return image?.withSymbolConfiguration(
            NSImage.SymbolConfiguration(pointSize: 15, weight: .medium))
    }

    /// Make a toolbar button icon-only: no text label, the action is named
    /// by the hover tooltip (and the accessibility label, for VoiceOver).
    /// Call once, before the button is laid out; adds the square size.
    static func configureIconOnly(
        _ button: NSButton, symbol: String, toolTip: String, as kind: ButtonKind = .icon
    ) {
        button.title = ""
        button.attributedTitle = NSAttributedString(string: "")
        button.image = symbolImage(symbol, accessibilityDescription: toolTip)
        button.imagePosition = .imageOnly
        button.toolTip = toolTip
        button.setAccessibilityLabel(toolTip)
        if let themed = button as? ThemedButton {
            themed.hoverText = toolTip
        }
        style(button, as: kind)
    }

    /// Repaint a button for its kind/state. `ThemedButton` calls this on
    /// hover; callers call it (via `setSelected`) when toggle state changes.
    static func refresh(_ button: NSButton, as kind: ButtonKind, selected: Bool, hovering: Bool) {
        let fill: NSColor
        let border: NSColor
        let foreground: NSColor
        switch kind {
        case .primary:
            fill = hovering ? accent.withAlphaComponent(0.88) : accent
            border = .clear
            foreground = onAccent
        case .secondary, .icon:
            fill = selected ? accentSoft : (hovering ? raisedHover : raised)
            border = selected ? accent.withAlphaComponent(0.65) : hairline
            foreground = selected ? accent : textPrimary
        case .tool:
            fill = selected ? accent : (hovering ? raisedHover : raised)
            border = selected ? .clear : hairline
            foreground = selected ? onAccent : textPrimary
        }
        button.font = kind == .primary
            ? NSFont.systemFont(ofSize: 12, weight: .semibold)
            : NSFont.systemFont(ofSize: 12, weight: .medium)
        button.layer?.backgroundColor = fill.cgColor
        button.layer?.borderColor = border.cgColor
        button.contentTintColor = foreground
        setTitle(button.title, on: button, color: foreground)
        button.alphaValue = button.isEnabled ? 1 : 0.45
    }

    /// Set a button title with theme typography/color. Use instead of
    /// `button.title =` so Play/Pause-style swaps keep their styling.
    static func setTitle(_ title: String, on button: NSButton, color: NSColor? = nil) {
        guard !title.isEmpty else {
            button.attributedTitle = NSAttributedString(string: "")
            return
        }
        let font = button.font ?? bodyFont
        button.attributedTitle = NSAttributedString(
            string: title,
            attributes: [.font: font, .foregroundColor: color ?? textPrimary]
        )
    }

    /// Mark a toggle/tool button selected or not and repaint it.
    static func setSelected(_ selected: Bool, on button: NSButton) {
        button.state = selected ? .on : .off
        if let themed = button as? ThemedButton {
            themed.refresh()
        }
    }

    // MARK: Labels

    /// Uppercase, tracked section header ("DRAWING TOOLS").
    static func sectionHeader(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: "")
        label.attributedStringValue = NSAttributedString(
            string: text.uppercased(),
            attributes: [
                .font: sectionFont,
                .foregroundColor: textSecondary,
                .kern: 0.8,
            ]
        )
        return label
    }

    static func fieldLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = smallFont
        label.textColor = textSecondary
        return label
    }

    static func caption(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = NSFont.systemFont(ofSize: 10)
        label.textColor = textTertiary
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return label
    }

    // MARK: Containers

    /// A rounded panel/card surface. Add content with your own constraints,
    /// or use `card(wrapping:padding:)`.
    static func panelView(cornerRadius radius: CGFloat = cornerRadius) -> NSView {
        let view = NSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = panel.cgColor
        view.layer?.borderColor = hairline.cgColor
        view.layer?.borderWidth = 1
        view.layer?.cornerRadius = radius
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }

    /// Wrap a view in a padded card.
    static func card(wrapping content: NSView, padding: CGFloat = spacingM) -> NSView {
        let card = panelView()
        content.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: padding),
            content.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -padding),
            content.topAnchor.constraint(equalTo: card.topAnchor, constant: padding),
            content.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -padding),
        ])
        return card
    }

    /// A titled section card: header on top, content below.
    static func sectionCard(title: String, content: NSView) -> NSView {
        let stack = NSStackView(views: [sectionHeader(title), content])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = spacingS
        return card(wrapping: stack)
    }

    /// Vertical hairline for grouping toolbar controls.
    static func toolbarSeparator() -> NSView {
        let line = NSView()
        line.wantsLayer = true
        line.layer?.backgroundColor = hairline.cgColor
        line.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            line.widthAnchor.constraint(equalToConstant: 1),
            line.heightAnchor.constraint(equalToConstant: 20),
        ])
        return line
    }

    /// Horizontal hairline.
    static func hairlineView() -> NSView {
        let line = NSView()
        line.wantsLayer = true
        line.layer?.backgroundColor = hairline.cgColor
        line.translatesAutoresizingMaskIntoConstraints = false
        line.heightAnchor.constraint(equalToConstant: 1).isActive = true
        return line
    }

    /// A horizontal control row on the spacing grid.
    static func row(_ views: [NSView], spacing: CGFloat = spacingS) -> NSStackView {
        let row = NSStackView(views: views)
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = spacing
        row.translatesAutoresizingMaskIntoConstraints = false
        return row
    }

    // MARK: Other controls

    static func styleField(_ field: NSTextField) {
        field.controlSize = .regular
        field.font = monoFont
        field.alignment = .center
        field.textColor = textPrimary
        field.backgroundColor = raised
        field.drawsBackground = true
        field.isBordered = true
        field.bezelStyle = .roundedBezel
        field.focusRingType = .none
        field.wantsLayer = true
        field.layer?.cornerRadius = 6
        field.layer?.borderColor = hairline.cgColor
        field.layer?.borderWidth = 1
        field.heightAnchor.constraint(equalToConstant: controlHeight).isActive = true
    }

    static func stylePopup(_ popup: NSPopUpButton) {
        popup.controlSize = .regular
        popup.font = smallFont
        popup.heightAnchor.constraint(equalToConstant: controlHeight).isActive = true
    }

    static func styleSegmented(_ control: NSSegmentedControl) {
        control.controlSize = .regular
        control.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        control.segmentStyle = .rounded
        control.selectedSegmentBezelColor = accentSoft
        control.heightAnchor.constraint(equalToConstant: toolbarHeight).isActive = true
    }

    static func styleSlider(_ slider: NSSlider) {
        slider.controlSize = .regular
        slider.trackFillColor = accent
    }

    static func styleCheckbox(_ checkbox: NSButton) {
        checkbox.controlSize = .regular
        checkbox.font = bodyFont
        checkbox.contentTintColor = accent
        // The system title color can come out black on the dark panels.
        checkbox.attributedTitle = NSAttributedString(
            string: checkbox.title,
            attributes: [.font: bodyFont, .foregroundColor: textPrimary])
    }

    static func styleTable(_ table: NSTableView, in scroll: NSScrollView) {
        table.backgroundColor = .clear
        table.gridColor = hairline
        table.rowHeight = 26
        table.selectionHighlightStyle = .regular
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
    }
}

/// Instant hover label for icon-only buttons. Native AppKit tooltips
/// wait ~2 seconds (and can be suppressed entirely), which made the
/// icon toolbar unreadable — Dylan hovered and saw nothing. This shows
/// a themed floating label after a short 0.35s hover, next to the
/// button, and hides on exit/click. It never takes mouse events, so it
/// cannot interfere with clicking. Native `toolTip` stays set as the
/// accessibility/fallback text.
@MainActor
final class HoverTooltip {
    static let shared = HoverTooltip()
    private var panel: NSPanel?
    private var label: NSTextField?
    private var timer: Timer?
    private weak var pendingButton: NSButton?

    func schedule(for button: NSButton, text: String) {
        cancelPending()
        guard !text.isEmpty else { return }
        pendingButton = button
        timer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let button = self.pendingButton,
                      button.window != nil else { return }
                self.show(text: text, near: button)
            }
        }
    }

    func hide() {
        cancelPending()
        panel?.orderOut(nil)
    }

    private func cancelPending() {
        timer?.invalidate()
        timer = nil
        pendingButton = nil
    }

    private func show(text: String, near button: NSButton) {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        guard let label else { return }
        label.stringValue = text
        label.sizeToFit()
        let padding = NSSize(width: 16, height: 8)
        let size = NSSize(
            width: label.frame.width + padding.width,
            height: label.frame.height + padding.height)
        label.frame = NSRect(
            x: padding.width / 2, y: padding.height / 2,
            width: label.frame.width, height: label.frame.height)
        panel.setContentSize(size)

        // Below the button, centered, clamped to the screen; above when
        // there is no room below (bottom transport bars).
        guard let window = button.window else { return }
        let buttonRect = window.convertToScreen(
            button.convert(button.bounds, to: nil))
        let screen = window.screen?.visibleFrame
            ?? NSScreen.main?.visibleFrame ?? buttonRect
        var origin = NSPoint(
            x: buttonRect.midX - size.width / 2,
            y: buttonRect.minY - size.height - 6)
        if origin.y < screen.minY {
            origin.y = buttonRect.maxY + 6
        }
        origin.x = min(max(origin.x, screen.minX + 4),
                       screen.maxX - size.width - 4)
        panel.setFrameOrigin(origin)
        panel.orderFrontRegardless()
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.ignoresMouseEvents = true
        panel.hasShadow = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.appearance = NSAppearance(named: .darkAqua)
        let content = NSView()
        content.wantsLayer = true
        content.layer?.backgroundColor = StudioTheme.raised.cgColor
        content.layer?.borderColor = StudioTheme.hairline.cgColor
        content.layer?.borderWidth = 1
        content.layer?.cornerRadius = 6
        let label = NSTextField(labelWithString: "")
        label.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        label.textColor = StudioTheme.textPrimary
        content.addSubview(label)
        panel.contentView = content
        self.label = label
        return panel
    }
}

/// NSButton with hover feedback and a theme-driven selected state.
/// Create buttons as `ThemedButton` wherever `StudioTheme.style` is used.
/// Icon-only buttons (and any button with a toolTip) get the instant
/// HoverTooltip label on hover.
@MainActor
final class ThemedButton: NSButton {
    var kind: StudioTheme.ButtonKind = .secondary
    /// Text for the instant hover label; defaults to the native toolTip.
    var hoverText: String?
    private var hovering = false

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        ))
    }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        refresh()
        let text = hoverText ?? toolTip ?? ""
        // Only label buttons whose meaning isn't already readable:
        // icon-only buttons, plus any button given explicit hover text.
        if !text.isEmpty, title.isEmpty || hoverText != nil {
            HoverTooltip.shared.schedule(for: self, text: text)
        }
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        refresh()
        HoverTooltip.shared.hide()
    }

    override func mouseDown(with event: NSEvent) {
        HoverTooltip.shared.hide()
        super.mouseDown(with: event)
    }

    func refresh() {
        StudioTheme.refresh(self, as: kind, selected: state == .on, hovering: hovering)
    }
}
#endif
