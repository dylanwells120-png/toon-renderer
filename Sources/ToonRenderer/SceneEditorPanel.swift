#if os(macOS)
import AppKit
import ToonCore

/// Flipped stack so scroll views start at the top.
final class FlippedStackView: NSStackView {
    override var isFlipped: Bool { true }
}

/// Left sidebar of the studio window: object list, transform inspector, and
/// clay look / material controls.
@MainActor
final class SceneEditorPanel: NSView, NSTableViewDataSource, NSTableViewDelegate {
    enum Row: Equatable {
        case object(UUID)
        case light(UUID)
        case camera(UUID)
    }

    /// The scene being edited. Setting it reloads all controls.
    var document: SceneDocument? {
        didSet { reloadAll() }
    }

    /// Called after an edit. `cameraAffected` is true when the active camera
    /// or its transform / lens changed.
    var onChange: ((SceneDocument, Bool) -> Void)?

    /// Called when the list selection changes.
    var onSelectionChanged: ((Row?) -> Void)?

    /// Currently selected row, if any.
    var currentSelection: Row? { selectedRow }

    private var rows: [Row] = []
    private var selectedRow: Row?
    private var selectedMaterialIndex = 0
    private var isUpdatingUI = false

    private var fields: [String: NSTextField] = [:]

    private let tabView = NSTabView()
    private let tableView = NSTableView()
    private let tableScroll = NSScrollView()

    // Inspector controls
    private let selectionLabel = NSTextField(labelWithString: "No selection")
    private var posRow: NSView?
    private var rotRow: NSView?
    private var scaleRow: NSView?
    private var dirRow: NSView?
    private var lightRow: NSView?
    private var fovRow: NSView?
    private var visibleRow: NSView?
    private var keyButtonRow: NSView?
    private var activeCameraRow: NSView?
    private let visibleCheckbox = NSButton(checkboxWithTitle: "Visible", target: nil, action: nil)
    private let lightColorWell = NSColorWell()
    private let keyLightButton = NSButton(title: "Set as Key Light", target: nil, action: nil)
    private let activeCameraButton = NSButton(title: "Set Active Camera", target: nil, action: nil)

    // Clay look controls
    private let stylePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let materialPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let materialColorWell = NSColorWell()

    // MARK: - Init

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        buildUI()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(textDidEndEditing(_:)),
            name: NSControl.textDidEndEditingNotification,
            object: nil
        )
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    // MARK: - UI construction

    private func buildUI() {
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(greaterThanOrEqualToConstant: 320).isActive = true

        tabView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(tabView)
        NSLayoutConstraint.activate([
            tabView.leadingAnchor.constraint(equalTo: leadingAnchor),
            tabView.trailingAnchor.constraint(equalTo: trailingAnchor),
            tabView.topAnchor.constraint(equalTo: topAnchor),
            tabView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        let sceneItem = NSTabViewItem(identifier: "scene")
        sceneItem.label = "Scene"
        sceneItem.view = buildSceneTab()
        tabView.addTabViewItem(sceneItem)

        let clayItem = NSTabViewItem(identifier: "clay")
        clayItem.label = "Clay Look"
        clayItem.view = buildClayTab()
        tabView.addTabViewItem(clayItem)
    }

    private func makeScrollView(documentView: NSView) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.documentView = documentView
        NSLayoutConstraint.activate([
            documentView.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            documentView.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            documentView.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
        ])
        return scroll
    }

    private func makeStack() -> FlippedStackView {
        let stack = FlippedStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 12, bottom: 16, right: 12)
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }

    private func buildSceneTab() -> NSView {
        let stack = makeStack()

        let objectsTitle = sectionLabel("Objects")
        stack.addArrangedSubview(objectsTitle)

        // Object list table
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("main"))
        column.width = 290
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.delegate = self
        tableView.dataSource = self
        tableView.rowHeight = 22
        tableView.allowsMultipleSelection = false
        tableView.allowsEmptySelection = true
        tableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        tableView.usesAlternatingRowBackgroundColors = false
        tableView.backgroundColor = .controlBackgroundColor

        tableScroll.translatesAutoresizingMaskIntoConstraints = false
        tableScroll.hasVerticalScroller = true
        tableScroll.autohidesScrollers = true
        tableScroll.borderType = .bezelBorder
        tableScroll.documentView = tableView
        tableScroll.heightAnchor.constraint(equalToConstant: 180).isActive = true
        stack.addArrangedSubview(tableScroll)
        tableScroll.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -24).isActive = true

        let addRow = NSStackView()
        addRow.orientation = .horizontal
        addRow.spacing = 6
        addRow.alignment = .centerY
        let addLight = NSButton(title: "+ Light", target: self, action: #selector(addLightAction))
        addLight.bezelStyle = .rounded
        let addCamera = NSButton(title: "+ Camera", target: self, action: #selector(addCameraAction))
        addCamera.bezelStyle = .rounded
        addRow.addArrangedSubview(addLight)
        addRow.addArrangedSubview(addCamera)
        stack.addArrangedSubview(addRow)

        stack.addArrangedSubview(sectionLabel("Inspector"))
        selectionLabel.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        selectionLabel.lineBreakMode = .byTruncatingTail
        selectionLabel.maximumNumberOfLines = 2
        stack.addArrangedSubview(selectionLabel)

        let pos = makeVecRow("Position", keyPrefix: "insp.pos")
        let rot = makeVecRow("Rotation°", keyPrefix: "insp.rot")
        let scale = makeVecRow("Scale", keyPrefix: "insp.scale")
        let dir = makeVecRow("Direction", keyPrefix: "insp.dir")
        posRow = pos
        rotRow = rot
        scaleRow = scale
        dirRow = dir
        stack.addArrangedSubview(pos)
        stack.addArrangedSubview(rot)
        stack.addArrangedSubview(scale)
        stack.addArrangedSubview(dir)

        let lightRowStack = NSStackView()
        lightRowStack.orientation = .horizontal
        lightRowStack.spacing = 6
        lightRowStack.alignment = .centerY
        let colorLabel = NSTextField(labelWithString: "Color")
        colorLabel.alignment = .right
        colorLabel.translatesAutoresizingMaskIntoConstraints = false
        colorLabel.widthAnchor.constraint(equalToConstant: 86).isActive = true
        lightColorWell.translatesAutoresizingMaskIntoConstraints = false
        lightColorWell.widthAnchor.constraint(equalToConstant: 44).isActive = true
        lightColorWell.heightAnchor.constraint(equalToConstant: 22).isActive = true
        lightColorWell.target = self
        lightColorWell.action = #selector(colorWellAction(_:))
        lightRowStack.addArrangedSubview(colorLabel)
        lightRowStack.addArrangedSubview(lightColorWell)
        lightRowStack.addArrangedSubview(NSTextField(labelWithString: "Intensity"))
        lightRowStack.addArrangedSubview(makeField("insp.light.intensity", width: 54))
        lightRow = lightRowStack
        stack.addArrangedSubview(lightRowStack)

        let fov = makeSingleRow("FOV°", key: "insp.camera.fov")
        fovRow = fov
        stack.addArrangedSubview(fov)

        visibleCheckbox.target = self
        visibleCheckbox.action = #selector(visibleChanged(_:))
        visibleRow = visibleCheckbox
        stack.addArrangedSubview(visibleCheckbox)

        keyLightButton.bezelStyle = .rounded
        keyLightButton.target = self
        keyLightButton.action = #selector(setKeyLightAction)
        keyButtonRow = keyLightButton
        stack.addArrangedSubview(keyLightButton)

        activeCameraButton.bezelStyle = .rounded
        activeCameraButton.target = self
        activeCameraButton.action = #selector(setActiveCameraAction)
        activeCameraRow = activeCameraButton
        stack.addArrangedSubview(activeCameraButton)

        let hint = NSTextField(wrappingLabelWithString: "Pick a mesh, light or camera above. Edits apply when you press Return or leave a field.")
        hint.font = NSFont.systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        stack.addArrangedSubview(hint)

        return makeScrollView(documentView: stack)
    }

    private func buildClayTab() -> NSView {
        let stack = makeStack()

        stack.addArrangedSubview(sectionLabel("Style"))
        stylePopup.addItems(withTitles: ["Clay (claymation)", "Toon (cel + outlines)"])
        stylePopup.target = self
        stylePopup.action = #selector(styleChanged(_:))
        stylePopup.widthAnchor.constraint(equalToConstant: 240).isActive = true
        stack.addArrangedSubview(stylePopup)

        stack.addArrangedSubview(sectionLabel("Material"))
        materialPopup.target = self
        materialPopup.action = #selector(materialChanged(_:))
        materialPopup.widthAnchor.constraint(equalToConstant: 240).isActive = true
        stack.addArrangedSubview(materialPopup)

        let colorRow = NSStackView()
        colorRow.orientation = .horizontal
        colorRow.spacing = 6
        colorRow.alignment = .centerY
        let colorLabel = NSTextField(labelWithString: "Base Color")
        colorLabel.alignment = .right
        colorLabel.translatesAutoresizingMaskIntoConstraints = false
        colorLabel.widthAnchor.constraint(equalToConstant: 100).isActive = true
        materialColorWell.translatesAutoresizingMaskIntoConstraints = false
        materialColorWell.widthAnchor.constraint(equalToConstant: 44).isActive = true
        materialColorWell.heightAnchor.constraint(equalToConstant: 22).isActive = true
        materialColorWell.target = self
        materialColorWell.action = #selector(colorWellAction(_:))
        colorRow.addArrangedSubview(colorLabel)
        colorRow.addArrangedSubview(materialColorWell)
        stack.addArrangedSubview(colorRow)

        stack.addArrangedSubview(makeSingleRow("Roughness", key: "mat.roughness"))

        stack.addArrangedSubview(sectionLabel("Clay Look"))
        let clayRows: [(String, String)] = [
            ("Subsurface", "clay.subsurface"),
            ("Specular", "clay.specular"),
            ("Bump", "clay.bump"),
            ("Fingerprint Scale", "clay.fingerprint"),
            ("Tool Mark Scale", "clay.toolmark"),
            ("Shadow Strength", "clay.shadowStrength"),
            ("Shadow Softness", "clay.shadowSoftness"),
            ("Ambient", "clay.ambient"),
            ("Exposure", "clay.exposure"),
            ("Warm Tint", "clay.warmTint"),
            ("Vignette", "clay.vignette"),
            ("DOF Blur", "clay.dof"),
        ]
        for (title, key) in clayRows {
            stack.addArrangedSubview(makeSingleRow(title, key: key))
        }

        let hint = NSTextField(wrappingLabelWithString: "Key light color, intensity and direction live on the light in the Scene tab.")
        hint.font = NSFont.systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        stack.addArrangedSubview(hint)

        return makeScrollView(documentView: stack)
    }

    private func sectionLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = NSFont.boldSystemFont(ofSize: 12)
        label.textColor = .secondaryLabelColor
        return label
    }

    private func makeField(_ key: String, width: CGFloat = 52) -> NSTextField {
        let field = NSTextField(string: "")
        field.identifier = NSUserInterfaceItemIdentifier(key)
        field.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        field.alignment = .right
        field.translatesAutoresizingMaskIntoConstraints = false
        field.widthAnchor.constraint(equalToConstant: width).isActive = true
        field.target = self
        field.action = #selector(fieldAction(_:))
        fields[key] = field
        return field
    }

    private func makeVecRow(_ title: String, keyPrefix: String) -> NSStackView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = 4
        row.alignment = .centerY
        let label = NSTextField(labelWithString: title)
        label.alignment = .right
        label.translatesAutoresizingMaskIntoConstraints = false
        label.widthAnchor.constraint(equalToConstant: 86).isActive = true
        row.addArrangedSubview(label)
        for axis in ["x", "y", "z"] {
            let field = makeField("\(keyPrefix).\(axis)", width: 48)
            field.placeholderString = axis.uppercased()
            row.addArrangedSubview(field)
        }
        return row
    }

    private func makeSingleRow(_ title: String, key: String) -> NSStackView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = 6
        row.alignment = .centerY
        let label = NSTextField(labelWithString: title)
        label.alignment = .right
        label.translatesAutoresizingMaskIntoConstraints = false
        label.widthAnchor.constraint(equalToConstant: 118).isActive = true
        row.addArrangedSubview(label)
        row.addArrangedSubview(makeField(key, width: 70))
        return row
    }

    // MARK: - Reload

    private func reloadAll() {
        let wasUpdating = isUpdatingUI
        isUpdatingUI = true
        defer { isUpdatingUI = wasUpdating }
        guard let doc = document else {
            rows = []
            selectedRow = nil
            tableView.reloadData()
            updateInspectorControls()
            return
        }
        rows = doc.objects.map { .object($0.id) }
            + doc.lights.map { .light($0.id) }
            + doc.cameras.map { .camera($0.id) }
        if let selected = selectedRow, !rows.contains(selected) {
            selectedRow = rows.first
        }
        tableView.reloadData()
        if let selected = selectedRow, let index = rows.firstIndex(of: selected) {
            tableView.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        }
        updateInspectorControls()
        updateClayControls()
    }

    private func rowTitle(_ row: Row) -> String {
        guard let doc = document else { return "" }
        switch row {
        case .object(let id):
            if let object = doc.objects.first(where: { $0.id == id }) {
                return "Mesh: \(object.name)\(object.isVisible ? "" : " (hidden)")"
            }
            return "Mesh"
        case .light(let id):
            if let light = doc.lights.first(where: { $0.id == id }) {
                let kind = light.kind == .point ? " (point)" : ""
                let key = doc.activeKeyLight?.id == id ? "  [key]" : ""
                return "Light: \(light.name)\(kind)\(key)"
            }
            return "Light"
        case .camera(let id):
            if let camera = doc.cameras.first(where: { $0.id == id }) {
                let active = doc.activeCamera?.id == id ? "  [active]" : ""
                return "Camera: \(camera.name)\(active)"
            }
            return "Camera"
        }
    }

    // MARK: - Inspector

    private func updateInspectorControls() {
        let inspectorRows: [NSView?] = [posRow, rotRow, scaleRow, dirRow, lightRow, fovRow, visibleRow, keyButtonRow, activeCameraRow]
        for view in inspectorRows {
            view?.isHidden = true
        }
        guard let doc = document, let row = selectedRow else {
            selectionLabel.stringValue = "No selection"
            return
        }

        switch row {
        case .object(let id):
            guard let object = doc.objects.first(where: { $0.id == id }) else {
                selectionLabel.stringValue = "No selection"
                return
            }
            selectionLabel.stringValue = "Mesh: \(object.name)"
            posRow?.isHidden = false
            rotRow?.isHidden = false
            scaleRow?.isHidden = false
            visibleRow?.isHidden = false
            setVec("insp.pos", object.position)
            setVec("insp.rot", object.rotationDegrees)
            setVec("insp.scale", object.scale)
            visibleCheckbox.state = object.isVisible ? .on : .off

        case .light(let id):
            guard let light = doc.lights.first(where: { $0.id == id }) else {
                selectionLabel.stringValue = "No selection"
                return
            }
            let isKey = doc.activeKeyLight?.id == id
            selectionLabel.stringValue = "Light: \(light.name)\(isKey ? " (key)" : "")"
            lightRow?.isHidden = false
            keyButtonRow?.isHidden = false
            if light.kind == .directional {
                dirRow?.isHidden = false
                setVec("insp.dir", light.direction)
            } else {
                posRow?.isHidden = false
                setVec("insp.pos", light.position)
            }
            lightColorWell.color = nsColor(fromLinear: light.color)
            fields["insp.light.intensity"]?.stringValue = format(light.intensity)
            keyLightButton.isEnabled = light.kind == .directional && !isKey
            keyLightButton.title = isKey ? "Key Light (active)" : "Set as Key Light"

        case .camera(let id):
            guard let camera = doc.cameras.first(where: { $0.id == id }) else {
                selectionLabel.stringValue = "No selection"
                return
            }
            let isActive = doc.activeCamera?.id == id
            selectionLabel.stringValue = "Camera: \(camera.name)\(isActive ? " (active)" : "")"
            posRow?.isHidden = false
            rotRow?.isHidden = false
            fovRow?.isHidden = false
            activeCameraRow?.isHidden = false
            setVec("insp.pos", camera.position)
            setVec("insp.rot", camera.rotationDegrees)
            fields["insp.camera.fov"]?.stringValue = format(camera.yfovDegrees)
            activeCameraButton.isEnabled = !isActive
            activeCameraButton.title = isActive ? "Active Camera" : "Set Active Camera"
        }
    }

    private func updateClayControls() {
        guard let doc = document else { return }
        stylePopup.selectItem(at: doc.style == .clay ? 0 : 1)

        materialPopup.removeAllItems()
        if doc.materials.isEmpty {
            materialPopup.addItem(withTitle: "(no materials)")
            materialPopup.isEnabled = false
        } else {
            materialPopup.isEnabled = true
            for (index, material) in doc.materials.enumerated() {
                materialPopup.addItem(withTitle: "\(index + 1). \(material.name)")
            }
            selectedMaterialIndex = min(max(selectedMaterialIndex, 0), doc.materials.count - 1)
            materialPopup.selectItem(at: selectedMaterialIndex)
            let material = doc.materials[selectedMaterialIndex]
            materialColorWell.color = nsColor(fromLinear: material.baseColor.xyz)
            fields["mat.roughness"]?.stringValue = format(material.roughness)
        }

        let clay = doc.clay
        fields["clay.subsurface"]?.stringValue = format(clay.subsurfaceWeight)
        fields["clay.specular"]?.stringValue = format(clay.specular)
        fields["clay.bump"]?.stringValue = format(clay.bumpStrength)
        fields["clay.fingerprint"]?.stringValue = format(clay.fingerprintScale)
        fields["clay.toolmark"]?.stringValue = format(clay.toolMarkScale)
        fields["clay.shadowStrength"]?.stringValue = format(clay.shadowStrength)
        fields["clay.shadowSoftness"]?.stringValue = format(clay.shadowSoftness)
        fields["clay.ambient"]?.stringValue = format(clay.ambientIntensity)
        fields["clay.exposure"]?.stringValue = format(clay.exposure)
        fields["clay.warmTint"]?.stringValue = format(clay.warmTint)
        fields["clay.vignette"]?.stringValue = format(clay.vignette)
        fields["clay.dof"]?.stringValue = format(clay.dofMaxRadius)
    }

    // MARK: - Number helpers

    private func setVec(_ prefix: String, _ value: Vec3) {
        fields["\(prefix).x"]?.stringValue = format(value.x)
        fields["\(prefix).y"]?.stringValue = format(value.y)
        fields["\(prefix).z"]?.stringValue = format(value.z)
    }

    private func format(_ value: Float) -> String {
        if !value.isFinite { return "0" }
        let rounded = (Double(value) * 1000).rounded() / 1000
        if rounded == rounded.rounded() {
            return String(format: "%.0f", rounded)
        }
        return String(format: "%.3f", rounded)
    }

    private func readFloat(_ key: String, old: Float) -> Float {
        guard let field = fields[key] else { return old }
        let text = field.stringValue.trimmingCharacters(in: .whitespaces)
        guard let value = Float(text), value.isFinite else {
            field.stringValue = format(old)
            return old
        }
        return value
    }

    private func readVec(_ prefix: String, old: Vec3) -> Vec3 {
        Vec3(
            readFloat("\(prefix).x", old: old.x),
            readFloat("\(prefix).y", old: old.y),
            readFloat("\(prefix).z", old: old.z)
        )
    }

    private func readScale(_ prefix: String, old: Vec3) -> Vec3 {
        let raw = readVec(prefix, old: old)
        func clamp(_ value: Float) -> Float {
            let magnitude = max(abs(value), 0.001)
            return value < 0 ? -magnitude : magnitude
        }
        return Vec3(clamp(raw.x), clamp(raw.y), clamp(raw.z))
    }

    // MARK: - Color helpers (linear RGB <-> sRGB NSColor)

    private func nsColor(fromLinear color: Vec3) -> NSColor {
        func toSRGB(_ value: Float) -> CGFloat {
            let x = Double(max(0, min(1, value)))
            let converted = x <= 0.0031308 ? 12.92 * x : 1.055 * pow(x, 1 / 2.4) - 0.055
            return CGFloat(min(max(converted, 0), 1))
        }
        return NSColor(srgbRed: toSRGB(color.x), green: toSRGB(color.y), blue: toSRGB(color.z), alpha: 1)
    }

    private func linearVec(from color: NSColor) -> Vec3 {
        guard let converted = color.usingColorSpace(.sRGB) else { return .zero }
        func toLinear(_ value: CGFloat) -> Float {
            let x = Float(value)
            let linear = x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
            return min(max(linear, 0), 1)
        }
        return Vec3(
            toLinear(converted.redComponent),
            toLinear(converted.greenComponent),
            toLinear(converted.blueComponent)
        )
    }

    // MARK: - Commit

    private func commit(_ newDocument: SceneDocument, cameraAffected: Bool) {
        document = newDocument
        onChange?(newDocument, cameraAffected)
    }

    // MARK: - Actions

    @objc private func fieldAction(_ sender: Any?) {
        guard let field = sender as? NSTextField, let id = field.identifier?.rawValue else { return }
        if id.hasPrefix("insp.") {
            applyInspectorEdits()
        } else {
            applyClayEdits()
        }
    }

    @objc private func textDidEndEditing(_ notification: Notification) {
        guard !isUpdatingUI, let field = notification.object as? NSTextField,
              let id = field.identifier?.rawValue else { return }
        if id.hasPrefix("insp.") {
            applyInspectorEdits()
        } else if id.hasPrefix("mat.") || id.hasPrefix("clay.") {
            applyClayEdits()
        }
    }

    private func applyInspectorEdits() {
        guard !isUpdatingUI, var doc = document, let row = selectedRow else { return }
        switch row {
        case .object(let id):
            guard let index = doc.objects.firstIndex(where: { $0.id == id }) else { return }
            let old = doc.objects[index]
            var updated = old
            updated.position = readVec("insp.pos", old: old.position)
            updated.rotationDegrees = readVec("insp.rot", old: old.rotationDegrees)
            updated.scale = readScale("insp.scale", old: old.scale)
            updated.isVisible = visibleCheckbox.state == .on
            guard updated != old else { return }
            doc.objects[index] = updated
            commit(doc, cameraAffected: false)

        case .light(let id):
            guard let index = doc.lights.firstIndex(where: { $0.id == id }) else { return }
            let old = doc.lights[index]
            var updated = old
            if updated.kind == .directional {
                let raw = readVec("insp.dir", old: old.direction)
                let normalized = raw.normalized()
                if normalized.lengthSquared > 1e-8 {
                    updated.direction = normalized
                } else {
                    setVec("insp.dir", old.direction)
                }
            } else {
                updated.position = readVec("insp.pos", old: old.position)
            }
            updated.intensity = max(0, readFloat("insp.light.intensity", old: old.intensity))
            updated.color = linearVec(from: lightColorWell.color)
            guard updated != old else { return }
            doc.lights[index] = updated
            commit(doc, cameraAffected: false)

        case .camera(let id):
            guard let index = doc.cameras.firstIndex(where: { $0.id == id }) else { return }
            let old = doc.cameras[index]
            var updated = old
            updated.position = readVec("insp.pos", old: old.position)
            updated.rotationDegrees = readVec("insp.rot", old: old.rotationDegrees)
            updated.yfovDegrees = min(max(readFloat("insp.camera.fov", old: old.yfovDegrees), 1), 170)
            guard updated != old else { return }
            doc.cameras[index] = updated
            commit(doc, cameraAffected: true)
        }
    }

    private func applyClayEdits() {
        guard !isUpdatingUI, var doc = document else { return }
        var changed = false

        if !doc.materials.isEmpty {
            let index = min(max(selectedMaterialIndex, 0), doc.materials.count - 1)
            let old = doc.materials[index]
            var material = old
            material.baseColor = Vec4(linearVec(from: materialColorWell.color), old.baseColor.w)
            material.roughness = min(max(readFloat("mat.roughness", old: old.roughness), 0), 1)
            if material != old {
                doc.materials[index] = material
                changed = true
            }
        }

        let oldClay = doc.clay
        var clay = oldClay
        clay.subsurfaceWeight = readFloat("clay.subsurface", old: clay.subsurfaceWeight)
        clay.specular = readFloat("clay.specular", old: clay.specular)
        clay.bumpStrength = readFloat("clay.bump", old: clay.bumpStrength)
        clay.fingerprintScale = readFloat("clay.fingerprint", old: clay.fingerprintScale)
        clay.toolMarkScale = readFloat("clay.toolmark", old: clay.toolMarkScale)
        clay.shadowStrength = readFloat("clay.shadowStrength", old: clay.shadowStrength)
        clay.shadowSoftness = readFloat("clay.shadowSoftness", old: clay.shadowSoftness)
        clay.ambientIntensity = readFloat("clay.ambient", old: clay.ambientIntensity)
        clay.exposure = readFloat("clay.exposure", old: clay.exposure)
        clay.warmTint = readFloat("clay.warmTint", old: clay.warmTint)
        clay.vignette = readFloat("clay.vignette", old: clay.vignette)
        clay.dofMaxRadius = readFloat("clay.dof", old: clay.dofMaxRadius)
        if clay != oldClay {
            doc.clay = clay
            changed = true
        }

        guard changed else { return }
        commit(doc, cameraAffected: false)
    }

    @objc private func visibleChanged(_ sender: Any?) {
        guard !isUpdatingUI, var doc = document, case .object(let id)? = selectedRow,
              let index = doc.objects.firstIndex(where: { $0.id == id }) else { return }
        let visible = visibleCheckbox.state == .on
        guard doc.objects[index].isVisible != visible else { return }
        doc.objects[index].isVisible = visible
        commit(doc, cameraAffected: false)
    }

    @objc private func colorWellAction(_ sender: NSColorWell) {
        guard !isUpdatingUI, var doc = document else { return }
        guard let row = selectedRow else { return }
        if sender === lightColorWell {
            guard case .light(let id) = row,
                  let index = doc.lights.firstIndex(where: { $0.id == id }) else { return }
            let color = linearVec(from: sender.color)
            guard doc.lights[index].color != color else { return }
            doc.lights[index].color = color
            commit(doc, cameraAffected: false)
        } else if sender === materialColorWell {
            guard !doc.materials.isEmpty else { return }
            let index = min(max(selectedMaterialIndex, 0), doc.materials.count - 1)
            let color = linearVec(from: sender.color)
            let newColor = Vec4(color, doc.materials[index].baseColor.w)
            guard doc.materials[index].baseColor != newColor else { return }
            doc.materials[index].baseColor = newColor
            commit(doc, cameraAffected: false)
        }
    }

    @objc private func styleChanged(_ sender: Any?) {
        guard !isUpdatingUI, var doc = document else { return }
        let style: RenderStyle = stylePopup.indexOfSelectedItem == 1 ? .toon : .clay
        guard doc.style != style else { return }
        doc.style = style
        commit(doc, cameraAffected: false)
    }

    @objc private func materialChanged(_ sender: Any?) {
        guard !isUpdatingUI, let doc = document, !doc.materials.isEmpty else { return }
        selectedMaterialIndex = min(max(materialPopup.indexOfSelectedItem, 0), doc.materials.count - 1)
        isUpdatingUI = true
        let material = doc.materials[selectedMaterialIndex]
        materialColorWell.color = nsColor(fromLinear: material.baseColor.xyz)
        fields["mat.roughness"]?.stringValue = format(material.roughness)
        isUpdatingUI = false
    }

    @objc private func addLightAction() {
        guard var doc = document else { return }
        let light = doc.addLight(kind: .directional)
        selectedRow = .light(light.id)
        commit(doc, cameraAffected: false)
    }

    @objc private func addCameraAction() {
        guard var doc = document else { return }
        let camera = doc.addCamera()
        selectedRow = .camera(camera.id)
        commit(doc, cameraAffected: true)
    }

    @objc private func setKeyLightAction() {
        guard var doc = document, case .light(let id)? = selectedRow else { return }
        guard doc.activeKeyLight?.id != id else { return }
        doc.selectKeyLight(id)
        commit(doc, cameraAffected: false)
    }

    @objc private func setActiveCameraAction() {
        guard var doc = document, case .camera(let id)? = selectedRow else { return }
        guard doc.activeCamera?.id != id else { return }
        doc.selectActiveCamera(id)
        commit(doc, cameraAffected: true)
    }

    // MARK: - NSTableViewDataSource / Delegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        rows.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let identifier = NSUserInterfaceItemIdentifier("RowCell")
        let cell: NSTableCellView
        if let reused = tableView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView {
            cell = reused
        } else {
            cell = NSTableCellView()
            cell.identifier = identifier
            let text = NSTextField(labelWithString: "")
            text.translatesAutoresizingMaskIntoConstraints = false
            text.lineBreakMode = .byTruncatingTail
            text.font = NSFont.systemFont(ofSize: 12)
            cell.addSubview(text)
            cell.textField = text
            NSLayoutConstraint.activate([
                text.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
                text.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
                text.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
        }
        if row >= 0, row < rows.count {
            cell.textField?.stringValue = rowTitle(rows[row])
        }
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isUpdatingUI else { return }
        let row = tableView.selectedRow
        selectedRow = (row >= 0 && row < rows.count) ? rows[row] : nil
        isUpdatingUI = true
        updateInspectorControls()
        isUpdatingUI = false
        onSelectionChanged?(selectedRow)
    }
}
#endif
