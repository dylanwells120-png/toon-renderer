#if os(macOS)
import AppKit
import ToonCore

/// A hue ring with a saturation/value square inside it. Drag on the ring to
/// pick a hue, drag in the square to pick saturation (left = white) and value
/// (bottom = black). Reports the new HSV on every drag step.
@MainActor
final class ColorWheelDialView: NSView {
    var hsv = ColorWheelHSV(hue: 0, saturation: 0, value: 0) { didSet { needsDisplay = true } }
    var onChanged: ((ColorWheelHSV) -> Void)?

    private enum DragTarget { case ring, square }
    private var dragTarget: DragTarget?

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: 208, height: 208) }
    override var acceptsFirstResponder: Bool { true }

    private var center: NSPoint { NSPoint(x: bounds.midX, y: bounds.midY) }
    private var outerRadius: CGFloat { min(bounds.width, bounds.height) * 0.48 }
    private var innerRadius: CGFloat { outerRadius * 0.74 }
    private var bandWidth: CGFloat { max(outerRadius - innerRadius, 1) }
    private var squareRect: NSRect {
        let half = innerRadius * 0.66
        return NSRect(x: center.x - half, y: center.y - half, width: half * 2, height: half * 2)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        drawRingImage()
        drawSquare()
        drawMarkers()
    }

    private func drawRingImage() {
        // Draw the hue ring directly in this view's coordinates so it
        // always matches the marker and hit-test geometry.
        let outer = outerRadius
        let inner = innerRadius
        let step = 2
        let width = max(outer - inner, 1) + CGFloat(step) * .pi * outer / 180 + 1
        for degree in stride(from: 0, to: 360, by: step) {
            let point = ColorWheelGeometry.ringPoint(
                hue: Float(degree), radius: 1)
            let direction = CGPoint(x: CGFloat(point.x), y: CGFloat(point.y))
            let path = NSBezierPath()
            path.move(to: NSPoint(
                x: center.x + direction.x * (inner - 1),
                y: center.y + direction.y * (inner - 1)))
            path.line(to: NSPoint(
                x: center.x + direction.x * (outer + 1),
                y: center.y + direction.y * (outer + 1)))
            path.lineWidth = width
            path.lineCapStyle = .butt
            let color = ColorWheelHSV(
                hue: Float(degree), saturation: 1, value: 1)
            Self.nsColor(color.rgba).setStroke()
            path.stroke()
        }
    }

    private func drawSquare() {
        let rect = squareRect
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: rect).addClip()
        let hueColor = Self.nsColor(
            ColorWheelHSV(hue: hsv.hue, saturation: 1, value: 1).rgba)
        hueColor.setFill()
        rect.fill()
        // Saturation: white at the left edge to clear at the right.
        NSGradient(starting: .white, ending: NSColor.white.withAlphaComponent(0))?
            .draw(
                from: NSPoint(x: rect.minX, y: rect.midY),
                to: NSPoint(x: rect.maxX, y: rect.midY),
                options: [])
        // Value: clear at the top to black at the bottom.
        NSGradient(
            starting: NSColor.black.withAlphaComponent(0),
            ending: .black)?
            .draw(
                from: NSPoint(x: rect.midX, y: rect.minY),
                to: NSPoint(x: rect.midX, y: rect.maxY),
                options: [])
        NSGraphicsContext.restoreGraphicsState()
        StudioTheme.hairline.setStroke()
        let border = NSBezierPath(rect: rect.insetBy(dx: 0.5, dy: 0.5))
        border.lineWidth = 1
        border.stroke()
    }

    private func drawMarkers() {
        let ringRadius = (innerRadius + outerRadius) / 2
        let ringPoint = ColorWheelGeometry.ringPoint(
            hue: hsv.hue, radius: Float(ringRadius))
        let ringMarker = NSPoint(
            x: center.x + CGFloat(ringPoint.x),
            y: center.y + CGFloat(ringPoint.y))
        drawMarker(at: ringMarker, radius: 7)

        let rect = squareRect
        let squareMarker = NSPoint(
            x: rect.minX + CGFloat(hsv.saturation) * rect.width,
            y: rect.minY + CGFloat(1 - hsv.value) * rect.height)
        drawMarker(at: squareMarker, radius: 6)
    }

    private func drawMarker(at point: NSPoint, radius: CGFloat) {
        let halo = NSBezierPath(ovalIn: NSRect(
            x: point.x - radius - 1.5, y: point.y - radius - 1.5,
            width: (radius + 1.5) * 2, height: (radius + 1.5) * 2))
        NSColor.black.withAlphaComponent(0.7).setStroke()
        halo.lineWidth = 3
        halo.stroke()
        let mark = NSBezierPath(ovalIn: NSRect(
            x: point.x - radius, y: point.y - radius,
            width: radius * 2, height: radius * 2))
        NSColor.white.setStroke()
        mark.lineWidth = 2
        mark.stroke()
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let dx = Float(point.x - center.x), dy = Float(point.y - center.y)
        let radius = sqrt(dx * dx + dy * dy)
        if squareRect.insetBy(dx: -4, dy: -4).contains(point) {
            dragTarget = .square
        } else if radius >= Float(innerRadius) - 3,
                  radius <= Float(outerRadius) + 3 {
            dragTarget = .ring
        } else {
            dragTarget = nil
            return
        }
        update(with: point)
    }

    override func mouseDragged(with event: NSEvent) {
        guard dragTarget != nil else { return }
        update(with: convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        dragTarget = nil
    }

    private func update(with point: NSPoint) {
        guard let dragTarget else { return }
        switch dragTarget {
        case .ring:
            let dx = Float(point.x - center.x)
            let dy = Float(point.y - center.y)
            let hue = ColorWheelGeometry.hue(
                forAngleDegrees: ColorWheelGeometry.angleDegrees(x: dx, y: dy))
            hsv = ColorWheelHSV(
                hue: hue, saturation: hsv.saturation,
                value: hsv.value, alpha: hsv.alpha)
        case .square:
            let rect = squareRect
            let nx = Float((point.x - rect.minX) / max(rect.width, 1))
            let ny = Float((point.y - rect.minY) / max(rect.height, 1))
            let sv = ColorWheelGeometry.saturationValue(x: nx, y: ny)
            hsv = ColorWheelHSV(
                hue: hsv.hue, saturation: sv.saturation,
                value: sv.value, alpha: hsv.alpha)
        }
        onChanged?(hsv)
    }

    private static func nsColor(_ color: Vec4) -> NSColor {
        NSColor(
            srgbRed: CGFloat(color.x), green: CGFloat(color.y),
            blue: CGFloat(color.z), alpha: CGFloat(color.w))
    }
}

/// Full 2D drawing color picker: hue-ring dial, hex / RGB / HSV entry,
/// opacity slider, and a row of saved swatches with an add button. The active
/// color and swatches persist in preferences.
@MainActor
final class ColorWheelView: NSView {
    /// Called whenever the user picks a different color (not on external sync).
    var onColorChanged: ((Vec4) -> Void)?

    private(set) var rgba: Vec4
    private var hsv: ColorWheelHSV
    private var preferences: ColorWheelPreferences

    private let dial = ColorWheelDialView()
    private let preview = NSView()
    private let hexField = NSTextField(string: "")
    private let rField = NSTextField(string: "")
    private let gField = NSTextField(string: "")
    private let bField = NSTextField(string: "")
    private let hField = NSTextField(string: "")
    private let sField = NSTextField(string: "")
    private let vField = NSTextField(string: "")
    private let alphaSlider = NSSlider(value: 100, minValue: 0, maxValue: 100, target: nil, action: nil)
    private let alphaValueLabel = NSTextField(labelWithString: "100%")
    private let swatchRow = NSStackView()
    private let swatchHint = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        let loaded = ColorWheelPreferences.load()
        preferences = loaded
        let initial = ColorWheelHSV(rgba: loaded.activeColor)
        hsv = initial
        rgba = initial.rgba
        super.init(frame: frameRect)
        build()
    }

    required init?(coder: NSCoder) {
        let loaded = ColorWheelPreferences.load()
        preferences = loaded
        let initial = ColorWheelHSV(rgba: loaded.activeColor)
        hsv = initial
        rgba = initial.rgba
        super.init(coder: coder)
        build()
    }

    /// Sets the active color from outside the picker (palette swatch,
    /// eyedropper, startup). Does not call `onColorChanged`.
    func setColor(_ color: Vec4) {
        var next = ColorWheelHSV(rgba: color)
        // Keep the current hue when the new color is gray/black so the ring
        // marker does not jump to red.
        if next.saturation < 0.0001 && hsv.saturation > 0.0001 {
            next.hue = hsv.hue
        }
        hsv = next
        rgba = next.rgba
        preferences.setActive(rgba)
        preferences.save()
        refreshControls()
        dial.hsv = hsv
    }

    // MARK: Build

    private func build() {
        dial.translatesAutoresizingMaskIntoConstraints = false
        dial.widthAnchor.constraint(equalToConstant: 208).isActive = true
        dial.heightAnchor.constraint(equalToConstant: 208).isActive = true
        dial.setAccessibilityLabel("Hue wheel and saturation-value square")
        dial.onChanged = { [weak self] newValue in
            guard let self else { return }
            self.hsv = ColorWheelHSV(
                hue: newValue.hue, saturation: newValue.saturation,
                value: newValue.value, alpha: self.hsv.alpha)
            self.commitHSV()
        }

        preview.wantsLayer = true
        preview.layer?.cornerRadius = 6
        preview.layer?.borderColor = StudioTheme.hairline.cgColor
        preview.layer?.borderWidth = 1
        preview.translatesAutoresizingMaskIntoConstraints = false
        preview.widthAnchor.constraint(equalToConstant: 40).isActive = true
        preview.heightAnchor.constraint(equalToConstant: 28).isActive = true

        configureField(hexField, label: "Hex color")
        hexField.widthAnchor.constraint(equalToConstant: 104).isActive = true
        hexField.toolTip = "Hex color (#RRGGBB or #RRGGBBAA)"
        hexField.setAccessibilityLabel("Hex color")

        let addButton = ThemedButton(title: "", target: self, action: #selector(addSwatchAction))
        StudioTheme.configureIconOnly(
            addButton, symbol: "plus",
            toolTip: "Add current color to swatches", as: .secondary)
        addButton.widthAnchor.constraint(equalToConstant: 28).isActive = true
        addButton.heightAnchor.constraint(equalToConstant: 28).isActive = true

        let hexRow = NSStackView(views: [preview, hexField, addButton])
        hexRow.orientation = .horizontal
        hexRow.alignment = .centerY
        hexRow.spacing = StudioTheme.spacingS

        for (field, label) in [
            (rField, "Red (0-255)"), (gField, "Green (0-255)"), (bField, "Blue (0-255)"),
            (hField, "Hue (0-360)"), (sField, "Saturation (0-100)"), (vField, "Value (0-100)"),
        ] {
            configureField(field, label: label)
            field.widthAnchor.constraint(equalToConstant: 64).isActive = true
            field.setAccessibilityLabel(label)
        }
        let rgbGrid = makeChannelGrid(headers: ["R", "G", "B"], fields: [rField, gField, bField])
        let hsvGrid = makeChannelGrid(headers: ["H", "S", "V"], fields: [hField, sField, vField])

        alphaSlider.target = self
        alphaSlider.action = #selector(alphaChanged(_:))
        alphaSlider.isContinuous = true
        StudioTheme.styleSlider(alphaSlider)
        alphaSlider.widthAnchor.constraint(equalToConstant: 116).isActive = true
        alphaSlider.toolTip = "Opacity of the drawing color"
        alphaSlider.setAccessibilityLabel("Opacity")
        alphaValueLabel.font = StudioTheme.monoFont
        alphaValueLabel.textColor = StudioTheme.textPrimary
        alphaValueLabel.alignment = .right
        alphaValueLabel.widthAnchor.constraint(equalToConstant: 40).isActive = true
        let opacityLabel = StudioTheme.fieldLabel("Opacity")
        opacityLabel.widthAnchor.constraint(equalToConstant: 46).isActive = true
        let alphaRow = NSStackView(views: [opacityLabel, alphaSlider, alphaValueLabel])
        alphaRow.orientation = .horizontal
        alphaRow.alignment = .centerY
        alphaRow.spacing = StudioTheme.spacingXS

        swatchRow.orientation = .horizontal
        swatchRow.alignment = .centerY
        swatchRow.spacing = StudioTheme.spacingXS
        swatchHint.textColor = StudioTheme.textSecondary
        swatchHint.font = StudioTheme.smallFont
        swatchHint.alignment = .center

        let stack = NSStackView(views: [
            dial, hexRow, rgbGrid, hsvGrid, alphaRow, swatchHint, swatchRow,
        ])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = StudioTheme.spacingS
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        rebuildSwatches()
        refreshControls()
        dial.hsv = hsv
    }

    private func configureField(_ field: NSTextField, label: String) {
        StudioTheme.styleField(field)
        field.target = self
        field.action = #selector(fieldCommitted(_:))
        field.toolTip = label
    }

    private func makeChannelGrid(headers: [String], fields: [NSTextField]) -> NSGridView {
        let labels: [NSView] = headers.map { text in
            let label = NSTextField(labelWithString: text)
            label.font = StudioTheme.smallFont
            label.textColor = StudioTheme.textSecondary
            label.alignment = .center
            return label
        }
        let grid = NSGridView(views: [labels, fields])
        grid.rowSpacing = 2
        grid.columnSpacing = StudioTheme.spacingS
        for column in 0..<grid.numberOfColumns {
            grid.column(at: column).xPlacement = .fill
        }
        return grid
    }

    // MARK: Updates

    private func commitHSV() {
        rgba = hsv.rgba
        preferences.setActive(rgba)
        preferences.save()
        refreshControls()
        dial.hsv = hsv
        onColorChanged?(rgba)
    }

    private func refreshControls() {
        hexField.stringValue = hsv.hexString
        rField.stringValue = String(ColorWheelFormat.byte(fromUnit: hsv.rgba.x))
        gField.stringValue = String(ColorWheelFormat.byte(fromUnit: hsv.rgba.y))
        bField.stringValue = String(ColorWheelFormat.byte(fromUnit: hsv.rgba.z))
        hField.stringValue = String(Int(hsv.hue.rounded()) % 360)
        sField.stringValue = String(Int((hsv.saturation * 100).rounded()))
        vField.stringValue = String(Int((hsv.value * 100).rounded()))
        alphaSlider.doubleValue = Double(hsv.alpha * 100)
        alphaValueLabel.stringValue = "\(Int((hsv.alpha * 100).rounded()))%"
        preview.layer?.backgroundColor = Self.nsColor(rgba).cgColor
    }

    private func rebuildSwatches() {
        for view in swatchRow.arrangedSubviews {
            swatchRow.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        let colors = preferences.swatchColors
        if colors.isEmpty {
            swatchHint.stringValue = "Swatches — press + to save the current color"
            swatchRow.isHidden = true
            return
        }
        swatchHint.stringValue = "Swatches — click to restore"
        swatchRow.isHidden = false
        for (index, color) in colors.enumerated() {
            let button = ThemedButton(
                title: "", target: self, action: #selector(swatchPressed(_:)))
            button.tag = index
            button.isBordered = false
            button.wantsLayer = true
            button.layer?.backgroundColor = Self.nsColor(color).cgColor
            button.layer?.cornerRadius = 5
            button.layer?.borderColor = StudioTheme.hairline.cgColor
            button.layer?.borderWidth = 1
            button.translatesAutoresizingMaskIntoConstraints = false
            button.widthAnchor.constraint(equalToConstant: 23).isActive = true
            button.heightAnchor.constraint(equalToConstant: 23).isActive = true
            let hex = ColorWheelFormat.hex(color, includeAlpha: false)
            button.toolTip = "Use \(hex)"
            button.hoverText = hex
            button.setAccessibilityLabel("Swatch \(hex)")
            swatchRow.addArrangedSubview(button)
        }
    }

    // MARK: Actions

    @objc private func addSwatchAction() {
        preferences.addSwatch(rgba)
        preferences.save()
        rebuildSwatches()
    }

    @objc private func swatchPressed(_ sender: NSButton) {
        let colors = preferences.swatchColors
        guard colors.indices.contains(sender.tag) else { return }
        setColor(colors[sender.tag])
        onColorChanged?(rgba)
    }

    @objc private func alphaChanged(_ sender: NSSlider) {
        hsv = ColorWheelHSV(
            hue: hsv.hue, saturation: hsv.saturation,
            value: hsv.value, alpha: Float(sender.doubleValue) / 100)
        commitHSV()
    }

    @objc private func fieldCommitted(_ sender: NSTextField) {
        if sender === hexField {
            let trimmed = sender.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let digits = trimmed.hasPrefix("#") ? trimmed.dropFirst() : Substring(trimmed)
            if let parsed = ColorWheelFormat.parseHex(trimmed) {
                let alpha = digits.count == 8 ? parsed.w : hsv.alpha
                applyRGB(
                    Vec4(parsed.x, parsed.y, parsed.z, alpha))
            } else {
                refreshControls()
            }
            return
        }
        if sender === rField || sender === gField || sender === bField {
            guard let r = ColorWheelFormat.unit(fromByteText: rField.stringValue),
                  let g = ColorWheelFormat.unit(fromByteText: gField.stringValue),
                  let b = ColorWheelFormat.unit(fromByteText: bField.stringValue)
            else {
                refreshControls()
                return
            }
            applyRGB(Vec4(r, g, b, hsv.alpha))
            return
        }
        var next = hsv
        if sender === hField {
            guard let value = Int(hField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)),
                  (0...360).contains(value) else {
                refreshControls()
                return
            }
            next.hue = ColorWheelHSV.normalizedHue(Float(value))
        } else if sender === sField {
            guard let value = Int(sField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)),
                  (0...100).contains(value) else {
                refreshControls()
                return
            }
            next.saturation = Float(value) / 100
        } else if sender === vField {
            guard let value = Int(vField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)),
                  (0...100).contains(value) else {
                refreshControls()
                return
            }
            next.value = Float(value) / 100
        } else {
            return
        }
        hsv = ColorWheelHSV(
            hue: next.hue, saturation: next.saturation,
            value: next.value, alpha: next.alpha)
        commitHSV()
    }

    private func applyRGB(_ color: Vec4) {
        var next = ColorWheelHSV(rgba: color)
        if next.saturation < 0.0001 && hsv.saturation > 0.0001 {
            next.hue = hsv.hue
        }
        hsv = next
        commitHSV()
    }

    private static func nsColor(_ color: Vec4) -> NSColor {
        NSColor(
            srgbRed: CGFloat(color.x), green: CGFloat(color.y),
            blue: CGFloat(color.z), alpha: CGFloat(color.w))
    }
}
#endif
