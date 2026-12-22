#if os(macOS)
import AppKit
import ToonCore

/// Flipped stack so scroll views start at the top.
final class FlippedStackView: NSStackView {
    override var isFlipped: Bool { true }
}

/// Left sidebar of the studio window: scene objects, lighting, look controls,
/// and the prop library.
@MainActor
final class SceneEditorPanel: NSView, NSTableViewDataSource, NSTableViewDelegate {
    enum Row: Equatable {
        case character(UUID)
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

    /// Currently selected joint of the selected character, if any.
    var currentJointIndex: Int? { selectedJointIndex }

    /// Skeletons of the loaded base scene; used to show the joint tree.
    var skeletons: [Skeleton] = [] {
        didSet { reloadAll() }
    }
    var baseScene: Scene?

    /// Called when the Capture Pose button is pressed for a character.
    var onCapturePose: ((UUID) -> Void)?
    var onCaptureObjectRigPose: ((UUID) -> Void)?
    var onCreateRig: ((UUID) -> Void)?
    var onError: ((String) -> Void)?
    /// Library tab callbacks.
    var onAddPropLibraryItem: ((URL) -> Void)?
    var onImportGLBRequested: (() -> Void)?
    var onRefreshLibrary: (() -> Void)?

    private var rows: [Row] = []
    private var selectedRow: Row?
    private var selectedMaterialIndex = 0
    private var isUpdatingUI = false

    // Joint tree
    private var selectedJointIndex: Int?
    private var jointRows: [(index: Int, depth: Int)] = []
    private let jointTable = NSTableView()
    private let jointScroll = NSScrollView()
    private let jointTitleLabel = NSTextField(labelWithString: "Joints")
    private let capturePoseButton = NSButton(title: "Capture Pose", target: nil, action: nil)
    private var jointRotationRow: NSView?
    private var boneNameRow: NSView?
    private var boneParentRow: NSView?
    private var boneRestPositionRow: NSView?
    private var boneRestRotationRow: NSView?
    private var rigBoneActionsRow: NSView?
    private var createRigRow: NSView?
    private var jointScrollRow: NSView?
    private var captureRow: NSView?
    private let createRigButton = NSButton(title: "Create Rig (Auto Weights)", target: nil, action: nil)
    private let addRigBoneButton = NSButton(title: "Add Child", target: nil, action: nil)
    private let removeRigBoneButton = NSButton(title: "Delete Leaf", target: nil, action: nil)
    private let rebindRigButton = NSButton(title: "Rebind Weights", target: nil, action: nil)
    private let boneParentPopup = NSPopUpButton()

    // Library tab
    private var libraryItems: [PropLibraryItem] = []
    private let libraryTable = NSTableView()
    private let libraryScroll = NSScrollView()
    private let libraryHintLabel = NSTextField(wrappingLabelWithString: "")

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
    private var lightEnabledRow: NSView?
    private var keyButtonRow: NSView?
    private var activeCameraRow: NSView?
    private let visibleCheckbox = NSButton(checkboxWithTitle: "Visible", target: nil, action: nil)
    private let lightEnabledCheckbox = NSButton(checkboxWithTitle: "Light Enabled", target: nil, action: nil)
    private let lightColorWell = NSColorWell()
    private let keyLightButton = NSButton(title: "Set as Key Light", target: nil, action: nil)
    private let activeCameraButton = NSButton(title: "Set Active Camera", target: nil, action: nil)

    // Clay look controls
    private let stylePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let materialPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let materialColorWell = NSColorWell()
    private let texturePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let effectPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let skyCheckbox = NSButton(checkboxWithTitle: "Show sky", target: nil, action: nil)
    private let skyColorWell = NSColorWell()
    private let groundColorWell = NSColorWell()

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
        wantsLayer = true
        layer?.backgroundColor = StudioTheme.panel.cgColor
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

        let lightingItem = NSTabViewItem(identifier: "lighting")
        lightingItem.label = "Lighting"
        lightingItem.view = buildLightingTab()
        tabView.addTabViewItem(lightingItem)

        let clayItem = NSTabViewItem(identifier: "clay")
        clayItem.label = "Clay Look"
        clayItem.view = buildClayTab()
        tabView.addTabViewItem(clayItem)

        let libraryItem = NSTabViewItem(identifier: "library")
        libraryItem.label = "Library"
        libraryItem.view = buildLibraryTab()
        tabView.addTabViewItem(libraryItem)
    }

    private func makeScrollView(documentView: NSView) -> NSView {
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
        // NSTabView sizes its item views through their autoresizing mask. A
        // scroll view laid out only with Auto Layout does not resize after a
        // tab switch and can keep a zero height, so wrap it in a container
        // that NSTabView can resize.
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 340, height: 600))
        container.autoresizingMask = [.width, .height]
        container.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: container.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        return container
    }

    private func makeStack() -> FlippedStackView {
        let stack = FlippedStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = StudioTheme.spacingS
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 16, bottom: 20, right: 16)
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
        tableView.backgroundColor = StudioTheme.raised

        tableScroll.translatesAutoresizingMaskIntoConstraints = false
        tableScroll.hasVerticalScroller = true
        tableScroll.autohidesScrollers = true
        tableScroll.borderType = .noBorder
        tableScroll.documentView = tableView
        tableScroll.heightAnchor.constraint(equalToConstant: 180).isActive = true
        stack.addArrangedSubview(tableScroll)
        tableScroll.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -24).isActive = true

        let addRow = NSStackView()
        addRow.orientation = .horizontal
        addRow.spacing = 5
        addRow.alignment = .centerY
        addRow.addArrangedSubview(actionButton("+ Light", #selector(addLightAction)))
        addRow.addArrangedSubview(actionButton("+ Point", #selector(addPointLightAction)))
        addRow.addArrangedSubview(actionButton("+ Camera", #selector(addCameraAction)))
        stack.addArrangedSubview(addRow)

        let editRow = NSStackView()
        editRow.orientation = .horizontal
        editRow.spacing = 5
        editRow.alignment = .centerY
        editRow.addArrangedSubview(actionButton("Rename", #selector(renameSelectedAction)))
        editRow.addArrangedSubview(actionButton("Duplicate", #selector(duplicateSelectedAction)))
        editRow.addArrangedSubview(actionButton("Delete", #selector(deleteSelectedAction)))
        stack.addArrangedSubview(editRow)

        stack.addArrangedSubview(sectionLabel("Inspector"))
        selectionLabel.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        selectionLabel.lineBreakMode = .byTruncatingTail
        selectionLabel.maximumNumberOfLines = 2
        stack.addArrangedSubview(selectionLabel)

        jointTitleLabel.font = NSFont.systemFont(ofSize: 10, weight: .semibold)
        jointTitleLabel.textColor = .secondaryLabelColor
        stack.addArrangedSubview(jointTitleLabel)
        jointScrollRow = jointTitleLabel

        let jointColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("joints"))
        jointColumn.width = 290
        jointColumn.resizingMask = .autoresizingMask
        jointTable.addTableColumn(jointColumn)
        jointTable.headerView = nil
        jointTable.delegate = self
        jointTable.dataSource = self
        jointTable.rowHeight = 20
        jointTable.allowsMultipleSelection = false
        jointTable.allowsEmptySelection = true
        jointTable.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        jointTable.backgroundColor = StudioTheme.raised
        jointScroll.translatesAutoresizingMaskIntoConstraints = false
        jointScroll.hasVerticalScroller = true
        jointScroll.autohidesScrollers = true
        jointScroll.borderType = .noBorder
        jointScroll.documentView = jointTable
        jointScroll.heightAnchor.constraint(equalToConstant: 150).isActive = true
        stack.addArrangedSubview(jointScroll)
        jointScroll.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -24).isActive = true

        let jointRotation = makeVecRow("Joint Rotation°", keyPrefix: "joint.rot")
        jointRotationRow = jointRotation
        stack.addArrangedSubview(jointRotation)

        let boneName = NSStackView()
        boneName.orientation = .horizontal
        boneName.spacing = 6
        boneName.alignment = .centerY
        let boneNameLabel = fieldLabel("Bone Name")
        boneNameLabel.widthAnchor.constraint(equalToConstant: 78).isActive = true
        let boneNameField = makeField("joint.name", width: 150)
        boneNameField.alignment = .left
        boneName.addArrangedSubview(boneNameLabel)
        boneName.addArrangedSubview(boneNameField)
        boneNameRow = boneName
        stack.addArrangedSubview(boneName)

        let boneParent = NSStackView()
        boneParent.orientation = .horizontal
        boneParent.spacing = 6
        boneParent.alignment = .centerY
        let boneParentLabel = fieldLabel("Parent")
        boneParentLabel.widthAnchor.constraint(equalToConstant: 78).isActive = true
        boneParentPopup.controlSize = .small
        boneParentPopup.font = NSFont.systemFont(ofSize: 11)
        boneParentPopup.target = self
        boneParentPopup.action = #selector(changeRigBoneParentAction)
        boneParent.addArrangedSubview(boneParentLabel)
        boneParent.addArrangedSubview(boneParentPopup)
        boneParentRow = boneParent
        stack.addArrangedSubview(boneParent)

        let boneRestPosition = makeVecRow("Rest Position", keyPrefix: "joint.rest.pos")
        boneRestPositionRow = boneRestPosition
        stack.addArrangedSubview(boneRestPosition)
        let boneRestRotation = makeVecRow("Rest Rotation°", keyPrefix: "joint.rest.rot")
        boneRestRotationRow = boneRestRotation
        stack.addArrangedSubview(boneRestRotation)

        styleButton(capturePoseButton)
        capturePoseButton.target = self
        capturePoseButton.action = #selector(capturePoseAction)
        captureRow = capturePoseButton
        stack.addArrangedSubview(capturePoseButton)

        styleButton(createRigButton)
        createRigButton.target = self
        createRigButton.action = #selector(createRigAction)
        createRigRow = createRigButton
        stack.addArrangedSubview(createRigButton)

        let rigBoneActions = NSStackView()
        rigBoneActions.orientation = .horizontal
        rigBoneActions.spacing = 5
        rigBoneActions.alignment = .centerY
        for (button, action) in [
            (addRigBoneButton, #selector(addRigBoneAction)),
            (removeRigBoneButton, #selector(removeRigBoneAction)),
            (rebindRigButton, #selector(rebindRigAction)),
        ] {
            styleButton(button)
            button.target = self
            button.action = action
            rigBoneActions.addArrangedSubview(button)
        }
        rigBoneActionsRow = rigBoneActions
        stack.addArrangedSubview(rigBoneActions)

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
        lightRowStack.spacing = 5
        lightRowStack.alignment = .centerY
        let colorLabel = fieldLabel("Color")
        colorLabel.widthAnchor.constraint(equalToConstant: 78).isActive = true
        lightColorWell.translatesAutoresizingMaskIntoConstraints = false
        lightColorWell.widthAnchor.constraint(equalToConstant: 36).isActive = true
        lightColorWell.heightAnchor.constraint(equalToConstant: 18).isActive = true
        styleColorWell(lightColorWell)
        lightColorWell.target = self
        lightColorWell.action = #selector(colorWellAction(_:))
        let intensityLabel = NSTextField(labelWithString: "Intensity")
        intensityLabel.font = NSFont.systemFont(ofSize: 11)
        intensityLabel.textColor = .secondaryLabelColor
        lightRowStack.addArrangedSubview(colorLabel)
        lightRowStack.addArrangedSubview(lightColorWell)
        lightRowStack.addArrangedSubview(intensityLabel)
        lightRowStack.addArrangedSubview(makeField("insp.light.intensity", width: 54))
        lightRow = lightRowStack
        stack.addArrangedSubview(lightRowStack)

        styleCheckbox(lightEnabledCheckbox)
        lightEnabledCheckbox.target = self
        lightEnabledCheckbox.action = #selector(lightEnabledChanged(_:))
        lightEnabledRow = lightEnabledCheckbox
        stack.addArrangedSubview(lightEnabledCheckbox)

        let fov = makeSingleRow("FOV°", key: "insp.camera.fov")
        fovRow = fov
        stack.addArrangedSubview(fov)

        styleCheckbox(visibleCheckbox)
        visibleCheckbox.target = self
        visibleCheckbox.action = #selector(visibleChanged(_:))
        visibleRow = visibleCheckbox
        stack.addArrangedSubview(visibleCheckbox)

        styleButton(keyLightButton)
        keyLightButton.target = self
        keyLightButton.action = #selector(setKeyLightAction)
        keyButtonRow = keyLightButton
        stack.addArrangedSubview(keyLightButton)

        styleButton(activeCameraButton)
        activeCameraButton.target = self
        activeCameraButton.action = #selector(setActiveCameraAction)
        activeCameraRow = activeCameraButton
        stack.addArrangedSubview(activeCameraButton)

        let hint = NSTextField(wrappingLabelWithString: "Pick a mesh, light, camera or character above. Edits apply when you press Return or leave a field. Changed channels get a key at the current frame (Constant/Hold by default).")
        hint.font = NSFont.systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        stack.addArrangedSubview(hint)

        return makeScrollView(documentView: stack)
    }

    private func buildLightingTab() -> NSView {
        let stack = makeStack()
        stack.addArrangedSubview(sectionLabel("Environment Fill"))
        stack.addArrangedSubview(makeColorRow("Sky Fill", colorWell: skyColorWell))
        stack.addArrangedSubview(makeColorRow("Ground Bounce", colorWell: groundColorWell))
        stack.addArrangedSubview(makeSingleRow("Ambient Strength", key: "clay.ambient"))

        stack.addArrangedSubview(sectionLabel("Key Light Shadows"))
        stack.addArrangedSubview(makeSingleRow("Shadow Strength", key: "clay.shadowStrength"))
        stack.addArrangedSubview(makeSingleRow("Shadow Softness", key: "clay.shadowSoftness"))

        let pointLightHint = NSTextField(
            wrappingLabelWithString: "Select a light in the Scene tab to edit its color, intensity and position or direction. Enable/disable it there too. Up to four point lights affect every style; the active directional light drives Toon shading, the Clay and Film key and the Realistic sun."
        )
        pointLightHint.font = NSFont.systemFont(ofSize: 11)
        pointLightHint.textColor = .secondaryLabelColor
        stack.addArrangedSubview(pointLightHint)

        let modeHint = NSTextField(
            wrappingLabelWithString: "Soft shadows and the ambient amount are used by the Clay, Realistic and Film styles; the sky and ground colors by Clay and Film. In Film, a higher Shadow Softness makes the key light larger. Toon uses the active directional light without shadows."
        )
        modeHint.font = NSFont.systemFont(ofSize: 11)
        modeHint.textColor = .secondaryLabelColor
        stack.addArrangedSubview(modeHint)
        return makeScrollView(documentView: stack)
    }

    private func buildClayTab() -> NSView {
        let stack = makeStack()

        stack.addArrangedSubview(sectionLabel("Style"))
        stylePopup.controlSize = .small
        stylePopup.font = NSFont.systemFont(ofSize: 11)
        stylePopup.addItems(withTitles: ["Clay (claymation)", "Toon (cel + outlines)", "Realistic (sun and sky)", "Film (animated feature)"])
        stylePopup.target = self
        stylePopup.action = #selector(styleChanged(_:))
        stylePopup.widthAnchor.constraint(equalToConstant: 220).isActive = true
        stack.addArrangedSubview(stylePopup)

        stack.addArrangedSubview(sectionLabel("Material"))
        materialPopup.controlSize = .small
        materialPopup.font = NSFont.systemFont(ofSize: 11)
        materialPopup.target = self
        materialPopup.action = #selector(materialChanged(_:))
        materialPopup.widthAnchor.constraint(equalToConstant: 220).isActive = true
        stack.addArrangedSubview(materialPopup)

        let colorRow = NSStackView()
        colorRow.orientation = .horizontal
        colorRow.spacing = 5
        colorRow.alignment = .centerY
        let colorLabel = fieldLabel("Base Color")
        colorLabel.widthAnchor.constraint(equalToConstant: 78).isActive = true
        materialColorWell.translatesAutoresizingMaskIntoConstraints = false
        materialColorWell.widthAnchor.constraint(equalToConstant: 36).isActive = true
        materialColorWell.heightAnchor.constraint(equalToConstant: 18).isActive = true
        styleColorWell(materialColorWell)
        materialColorWell.target = self
        materialColorWell.action = #selector(colorWellAction(_:))
        colorRow.addArrangedSubview(colorLabel)
        colorRow.addArrangedSubview(materialColorWell)
        stack.addArrangedSubview(colorRow)

        stack.addArrangedSubview(makeSingleRow("Roughness", key: "mat.roughness"))
        stack.addArrangedSubview(makeSingleRow("Metal", key: "mat.metallic"))

        TextureMenu.fill(texturePopup, leading: [("Model's own", ""), ("None", Material.noTexture)])
        effectPopup.addItems(withTitles: ["None", "Snow", "Water"])
        for (title, popup, action) in [
            ("Texture", texturePopup, #selector(textureChanged(_:))),
            ("Effect", effectPopup, #selector(effectChanged(_:))),
        ] {
            popup.controlSize = .small
            popup.font = NSFont.systemFont(ofSize: 11)
            popup.target = self
            popup.action = action
            popup.setAccessibilityLabel(title)
            stack.addArrangedSubview(fieldLabel(title))
            popup.widthAnchor.constraint(equalToConstant: 220).isActive = true
            stack.addArrangedSubview(popup)
            stack.addArrangedSubview(title == "Texture"
                ? makeSingleRow("Texture Size", key: "mat.scale")
                : makeSingleRow("Effect Amount", key: "mat.effectAmount"))
        }

        stack.addArrangedSubview(sectionLabel("Realistic Sky"))
        skyCheckbox.controlSize = .small
        skyCheckbox.font = NSFont.systemFont(ofSize: 11)
        skyCheckbox.target = self
        skyCheckbox.action = #selector(skyChanged(_:))
        stack.addArrangedSubview(skyCheckbox)
        stack.addArrangedSubview(makeSingleRow("Clouds", key: "sky.clouds"))
        stack.addArrangedSubview(makeSingleRow("Cloud Speed", key: "sky.speed"))
        stack.addArrangedSubview(makeSingleRow("Haze", key: "sky.haze"))

        stack.addArrangedSubview(sectionLabel("Clay Look"))
        let clayRows: [(String, String)] = [
            ("Subsurface", "clay.subsurface"),
            ("Specular", "clay.specular"),
            ("Bump", "clay.bump"),
            ("Fingerprint Scale", "clay.fingerprint"),
            ("Tool Mark Scale", "clay.toolmark"),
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

    private func buildLibraryTab() -> NSView {
        let stack = makeStack()
        stack.addArrangedSubview(sectionLabel("Prop Library"))

        libraryHintLabel.font = NSFont.systemFont(ofSize: 11)
        libraryHintLabel.textColor = .secondaryLabelColor
        libraryHintLabel.stringValue = "Models are .glb files from the library folder and the folder next to the scene file."
        stack.addArrangedSubview(libraryHintLabel)

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("library"))
        column.width = 290
        column.resizingMask = .autoresizingMask
        libraryTable.addTableColumn(column)
        libraryTable.headerView = nil
        libraryTable.delegate = self
        libraryTable.dataSource = self
        libraryTable.rowHeight = 22
        libraryTable.allowsMultipleSelection = false
        libraryTable.allowsEmptySelection = true
        libraryTable.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        libraryTable.backgroundColor = StudioTheme.raised
        libraryTable.target = self
        libraryTable.doubleAction = #selector(addSelectedPropLibraryItem)

        libraryScroll.translatesAutoresizingMaskIntoConstraints = false
        libraryScroll.hasVerticalScroller = true
        libraryScroll.autohidesScrollers = true
        libraryScroll.borderType = .noBorder
        libraryScroll.documentView = libraryTable
        libraryScroll.heightAnchor.constraint(equalToConstant: 260).isActive = true
        stack.addArrangedSubview(libraryScroll)
        libraryScroll.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -24).isActive = true

        let buttonRow = NSStackView()
        buttonRow.orientation = .horizontal
        buttonRow.spacing = 5
        buttonRow.alignment = .centerY
        buttonRow.addArrangedSubview(actionButton("Add to Scene", #selector(addSelectedPropLibraryItem)))
        buttonRow.addArrangedSubview(actionButton("Import GLB…", #selector(importGLBAction)))
        buttonRow.addArrangedSubview(actionButton("Refresh", #selector(refreshLibraryAction)))
        stack.addArrangedSubview(buttonRow)

        let note = NSTextField(wrappingLabelWithString: "Add places the model at the camera target. Rigged .glb files become characters with a joint tree; other .glb files become props.")
        note.font = NSFont.systemFont(ofSize: 11)
        note.textColor = .secondaryLabelColor
        stack.addArrangedSubview(note)

        return makeScrollView(documentView: stack)
    }

    /// Replaces the library list shown in the Library tab.
    func setPropLibraryItems(_ items: [PropLibraryItem]) {
        libraryItems = items
        libraryTable.reloadData()
        libraryTable.deselectAll(nil)
        if items.isEmpty {
            libraryHintLabel.stringValue = "No .glb files found. Put models in ~/Developer/toon-renderer/library or next to the scene file."
        } else {
            libraryHintLabel.stringValue = "\(items.count) model(s) in the library folders."
        }
    }

    /// Selects a row in the object list and refreshes the inspector.
    func select(row: Row?) {
        let wasUpdating = isUpdatingUI
        isUpdatingUI = true
        selectedRow = row
        if let row = row, let index = rows.firstIndex(of: row) {
            tableView.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        } else {
            tableView.deselectAll(nil)
        }
        updateInspectorControls()
        isUpdatingUI = wasUpdating
        onSelectionChanged?(selectedRow)
    }

    private func sectionLabel(_ text: String) -> NSTextField {
        StudioTheme.sectionHeader(text)
    }

    private func fieldLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = StudioTheme.smallFont
        label.textColor = StudioTheme.textSecondary
        label.alignment = .right
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }

    private func styleButton(_ button: NSButton) {
        StudioTheme.style(button, as: .secondary)
    }

    private func actionButton(_ title: String, _ action: Selector) -> NSButton {
        let button = ThemedButton(title: title, target: self, action: action)
        styleButton(button)
        return button
    }

    private func styleCheckbox(_ checkbox: NSButton) {
        StudioTheme.styleCheckbox(checkbox)
    }

    private func styleColorWell(_ well: NSColorWell) {
        well.colorWellStyle = .minimal
        well.controlSize = .small
    }

    private func makeField(_ key: String, width: CGFloat = 52) -> NSTextField {
        let field = NSTextField(string: "")
        field.identifier = NSUserInterfaceItemIdentifier(key)
        StudioTheme.styleField(field)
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
        row.spacing = StudioTheme.spacingXS
        row.alignment = .centerY
        let label = fieldLabel(title)
        label.widthAnchor.constraint(equalToConstant: 78).isActive = true
        row.addArrangedSubview(label)
        for axis in ["x", "y", "z"] {
            let field = makeField("\(keyPrefix).\(axis)", width: 42)
            field.placeholderString = axis.uppercased()
            row.addArrangedSubview(field)
        }
        return row
    }

    private func makeSingleRow(_ title: String, key: String) -> NSStackView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = StudioTheme.spacingS
        row.alignment = .centerY
        let label = fieldLabel(title)
        label.widthAnchor.constraint(equalToConstant: 116).isActive = true
        row.addArrangedSubview(label)
        row.addArrangedSubview(makeField(key, width: 64))
        return row
    }

    private func makeColorRow(_ title: String, colorWell: NSColorWell) -> NSStackView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = StudioTheme.spacingS
        row.alignment = .centerY
        let label = fieldLabel(title)
        label.widthAnchor.constraint(equalToConstant: 116).isActive = true
        colorWell.translatesAutoresizingMaskIntoConstraints = false
        colorWell.widthAnchor.constraint(equalToConstant: 36).isActive = true
        colorWell.heightAnchor.constraint(equalToConstant: 18).isActive = true
        styleColorWell(colorWell)
        colorWell.target = self
        colorWell.action = #selector(colorWellAction(_:))
        row.addArrangedSubview(label)
        row.addArrangedSubview(colorWell)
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
        rows = doc.sceneCharacters.map { .character($0.id) }
            + doc.objects.map { .object($0.id) }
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
        case .character(let id):
            if let character = doc.sceneCharacters.first(where: { $0.id == id }) {
                return "Character: \(character.name) (\(jointCount(for: character)) joints)"
            }
            return "Character"
        case .object(let id):
            if let object = doc.objects.first(where: { $0.id == id }) {
                return "Mesh: \(object.name)\(object.isVisible ? "" : " (hidden)")"
            }
            return "Mesh"
        case .light(let id):
            if let light = doc.lights.first(where: { $0.id == id }) {
                let kind = light.kind == .point ? " (point)" : ""
                let key = doc.activeKeyLight?.id == id ? "  [key]" : ""
                let disabled = light.enabled ? "" : " (disabled)"
                return "Light: \(light.name)\(kind)\(key)\(disabled)"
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

    private func jointCount(for character: RigCharacter) -> Int {
        if character.skeletonIndex >= 0, character.skeletonIndex < skeletons.count {
            return skeletons[character.skeletonIndex].jointCount
        }
        return character.jointRotations.count
    }

    private func reloadJointRows(for character: RigCharacter) {
        if character.skeletonIndex >= 0, character.skeletonIndex < skeletons.count {
            let skeleton = skeletons[character.skeletonIndex]
            reloadJointRows(parentIndices: skeleton.parentIndices, count: skeleton.jointCount)
        } else {
            reloadJointRows(parentIndices: [], count: character.jointRotations.count)
        }
    }

    private func reloadJointRows(for rigging: RigDefinition) {
        reloadJointRows(parentIndices: rigging.bones.map(\.parentIndex), count: rigging.bones.count)
    }

    private func reloadJointRows(parentIndices: [Int?], count: Int) {
        jointRows = []
        var children = [[Int]](repeating: [], count: count)
        var roots: [Int] = []
        for index in 0..<count {
            let parent = parentIndices.indices.contains(index) ? parentIndices[index] : nil
            if let parent, parent >= 0, parent < count, parent != index {
                children[parent].append(index)
            } else {
                roots.append(index)
            }
        }
        var visited = Set<Int>()
        func walk(_ index: Int, _ depth: Int) {
            guard !visited.contains(index), depth < 128 else { return }
            visited.insert(index)
            jointRows.append((index: index, depth: depth))
            for child in children[index] {
                walk(child, depth + 1)
            }
        }
        for root in roots { walk(root, 0) }
        for index in 0..<count where !visited.contains(index) { walk(index, 0) }
        jointTable.reloadData()
        if let selected = selectedJointIndex,
           let rowIndex = jointRows.firstIndex(where: { $0.index == selected }) {
            jointTable.selectRowIndexes(IndexSet(integer: rowIndex), byExtendingSelection: false)
        } else {
            jointTable.deselectAll(nil)
        }
    }

    private func jointName(for index: Int) -> String {
        switch selectedRow {
        case .character(let id)?:
            guard let character = document?.sceneCharacters.first(where: { $0.id == id }),
                  character.skeletonIndex >= 0,
                  character.skeletonIndex < skeletons.count else {
                return "Joint \(index)"
            }
            let skeleton = skeletons[character.skeletonIndex]
            return skeleton.jointNames.indices.contains(index) ? skeleton.jointNames[index] : "Joint \(index)"
        case .object(let id)?:
            guard let rigging = document?.objects.first(where: { $0.id == id })?.rigging,
                  rigging.bones.indices.contains(index) else {
                return "Joint \(index)"
            }
            return rigging.bones[index].name
        default:
            return "Joint \(index)"
        }
    }

    private func updateRigBoneParentPopup(_ rigging: RigDefinition, selectedIndex: Int) {
        boneParentPopup.removeAllItems()
        boneParentPopup.addItem(withTitle: "No Parent")
        boneParentPopup.lastItem?.tag = -1
        for index in rigging.bones.indices {
            guard index != selectedIndex else { continue }
            var ancestor: Int? = index
            var createsCycle = false
            while let current = ancestor {
                if current == selectedIndex {
                    createsCycle = true
                    break
                }
                ancestor = rigging.bones[current].parentIndex
            }
            guard !createsCycle else { continue }
            boneParentPopup.addItem(withTitle: rigging.bones[index].name)
            boneParentPopup.lastItem?.tag = index
        }
        let parent = rigging.bones[selectedIndex].parentIndex ?? -1
        boneParentPopup.selectItem(withTag: parent)
    }

    private func updateInspectorControls() {
        let inspectorRows: [NSView?] = [
            jointTitleLabel, jointScroll, jointRotationRow, captureRow,
            boneNameRow, boneParentRow, boneRestPositionRow, boneRestRotationRow,
            rigBoneActionsRow, createRigRow,
            posRow, rotRow, scaleRow, dirRow, lightRow, fovRow,
            visibleRow, lightEnabledRow, keyButtonRow, activeCameraRow,
        ]
        for view in inspectorRows {
            view?.isHidden = true
        }
        guard let doc = document, let row = selectedRow else {
            selectionLabel.stringValue = "No selection"
            return
        }

        switch row {
        case .character(let id):
            guard let character = doc.sceneCharacters.first(where: { $0.id == id }) else {
                selectionLabel.stringValue = "No selection"
                return
            }
            let totalJoints = jointCount(for: character)
            selectionLabel.stringValue = "Character: \(character.name) (\(totalJoints) joints)"
            jointTitleLabel.stringValue = "Joints"
            posRow?.isHidden = false
            rotRow?.isHidden = false
            scaleRow?.isHidden = false
            visibleRow?.isHidden = false
            setVec("insp.pos", character.position)
            setVec("insp.rot", character.rotationDegrees)
            setVec("insp.scale", character.scale)
            visibleCheckbox.state = character.isVisible ? .on : .off

            jointTitleLabel.isHidden = false
            jointScroll.isHidden = false
            captureRow?.isHidden = false
            if let selectedJointIndex, !(0..<totalJoints).contains(selectedJointIndex) {
                self.selectedJointIndex = nil
            }
            if selectedJointIndex == nil {
                reloadJointRows(for: character)
                selectedJointIndex = jointRows.first?.index
            } else {
                reloadJointRows(for: character)
            }
            if let joint = selectedJointIndex {
                let existing = character.jointRotations.indices.contains(joint) ? character.jointRotations[joint] : .zero
                setVec("joint.rot", existing)
                jointRotationRow?.isHidden = false
            } else {
                jointRotationRow?.isHidden = true
            }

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
            if let rigging = object.rigging {
                selectionLabel.stringValue = "Mesh: \(object.name) (rigged)"
                jointTitleLabel.stringValue = "Rig Bones"
                jointTitleLabel.isHidden = false
                jointScroll.isHidden = false
                if let selectedJointIndex,
                   !rigging.bones.indices.contains(selectedJointIndex) {
                    self.selectedJointIndex = nil
                }
                if selectedJointIndex == nil {
                    selectedJointIndex = rigging.bones.indices.first
                }
                reloadJointRows(for: rigging)
                rigBoneActionsRow?.isHidden = false
                addRigBoneButton.isEnabled = selectedJointIndex.map {
                    rigging.bones.indices.contains($0)
                } ?? false
                removeRigBoneButton.isEnabled = selectedJointIndex.map { selectedIndex in
                    rigging.bones.indices.contains(selectedIndex)
                        && rigging.bones.count > 1
                        && !rigging.bones.contains(where: { $0.parentIndex == selectedIndex })
                } ?? false
                createRigRow?.isHidden = true
                captureRow?.isHidden = false
                if let joint = selectedJointIndex, rigging.bones.indices.contains(joint) {
                    jointRotationRow?.isHidden = false
                    boneNameRow?.isHidden = false
                    boneParentRow?.isHidden = false
                    boneRestPositionRow?.isHidden = false
                    boneRestRotationRow?.isHidden = false
                    fields["joint.name"]?.stringValue = rigging.bones[joint].name
                    setVec("joint.rot", rigging.jointRotations.indices.contains(joint)
                        ? rigging.jointRotations[joint]
                        : .zero)
                    setVec("joint.rest.pos", rigging.bones[joint].restTranslation)
                    setVec("joint.rest.rot", rigging.bones[joint].restRotationDegrees)
                    updateRigBoneParentPopup(rigging, selectedIndex: joint)
                }
            } else {
                createRigRow?.isHidden = false
                selectedJointIndex = nil
            }

        case .light(let id):
            guard let light = doc.lights.first(where: { $0.id == id }) else {
                selectionLabel.stringValue = "No selection"
                return
            }
            let isKey = doc.activeKeyLight?.id == id
            selectionLabel.stringValue = "Light: \(light.name)\(isKey ? " (key)" : "")"
            lightRow?.isHidden = false
            lightEnabledRow?.isHidden = false
            keyButtonRow?.isHidden = false
            if light.kind == .directional {
                dirRow?.isHidden = false
                setVec("insp.dir", light.direction)
            } else {
                posRow?.isHidden = false
                setVec("insp.pos", light.position)
            }
            lightColorWell.color = nsColor(fromLinear: light.color)
            lightEnabledCheckbox.state = light.enabled ? .on : .off
            fields["insp.light.intensity"]?.stringValue = format(light.intensity)
            keyLightButton.isEnabled = light.kind == .directional && light.enabled && !isKey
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
        stylePopup.selectItem(at: Self.styles.firstIndex(of: doc.style) ?? 0)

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
            showMaterial(doc.materials[selectedMaterialIndex])
        }

        let sky = doc.sky ?? SkyStyle()
        skyCheckbox.state = sky.isVisible ? .on : .off
        fields["sky.clouds"]?.stringValue = format(sky.cloudCoverage)
        fields["sky.speed"]?.stringValue = format(sky.cloudSpeed)
        fields["sky.haze"]?.stringValue = format(sky.haze)

        let clay = doc.clay
        fields["clay.subsurface"]?.stringValue = format(clay.subsurfaceWeight)
        fields["clay.specular"]?.stringValue = format(clay.specular)
        fields["clay.bump"]?.stringValue = format(clay.bumpStrength)
        fields["clay.fingerprint"]?.stringValue = format(clay.fingerprintScale)
        fields["clay.toolmark"]?.stringValue = format(clay.toolMarkScale)
        fields["clay.shadowStrength"]?.stringValue = format(clay.shadowStrength)
        fields["clay.shadowSoftness"]?.stringValue = format(clay.shadowSoftness)
        fields["clay.ambient"]?.stringValue = format(clay.ambientIntensity)
        skyColorWell.color = nsColor(fromLinear: clay.skyColor)
        groundColorWell.color = nsColor(fromLinear: clay.groundColor)
        fields["clay.exposure"]?.stringValue = format(clay.exposure)
        fields["clay.warmTint"]?.stringValue = format(clay.warmTint)
        fields["clay.vignette"]?.stringValue = format(clay.vignette)
        fields["clay.dof"]?.stringValue = format(clay.dofMaxRadius)
    }

    private static let styles: [RenderStyle] = [.clay, .toon, .realistic, .film]

    private func showMaterial(_ material: Material) {
        materialColorWell.color = nsColor(fromLinear: material.baseColor.xyz)
        fields["mat.roughness"]?.stringValue = format(material.roughness)
        fields["mat.metallic"]?.stringValue = format(material.metallic ?? 0)
        fields["mat.scale"]?.stringValue = format(material.textureScale ?? 1)
        fields["mat.effectAmount"]?.stringValue = format(material.effectAmount ?? 0.6)
        TextureMenu.select(material.texture ?? "", in: texturePopup)
        effectPopup.selectItem(at: material.effect == .snow ? 1 : material.effect == .water ? 2 : 0)
    }

    /// Changes the selected material as one undo step.
    private func editMaterial(_ change: (inout Material) -> Void) {
        guard !isUpdatingUI, var doc = document,
              doc.materials.indices.contains(selectedMaterialIndex) else { return }
        change(&doc.materials[selectedMaterialIndex])
        guard doc != document else { return }
        commit(doc, cameraAffected: false)
    }

    @objc private func textureChanged(_ sender: Any?) {
        guard let id = TextureMenu.selection(in: texturePopup) else { return }
        editMaterial { material in
            if let texture = TextureLibrary.shared.texture(named: id) {
                material.apply(texture)
            } else {
                material.removeLibraryTexture(showingModelPictures: id.isEmpty)
            }
        }
    }

    @objc private func effectChanged(_ sender: Any?) {
        editMaterial { $0.effect = [nil, .snow, .water][max(effectPopup.indexOfSelectedItem, 0)] }
    }

    @objc private func skyChanged(_ sender: Any?) {
        guard !isUpdatingUI, var doc = document else { return }
        var sky = doc.sky ?? SkyStyle()
        sky.isVisible = skyCheckbox.state == .on
        doc.sky = sky
        commit(doc, cameraAffected: false)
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
        } else if id.hasPrefix("joint.") {
            applyJointEdits()
        } else {
            applyClayEdits()
        }
    }

    @objc private func textDidEndEditing(_ notification: Notification) {
        guard !isUpdatingUI, let field = notification.object as? NSTextField,
              let id = field.identifier?.rawValue else { return }
        if id.hasPrefix("insp.") {
            applyInspectorEdits()
        } else if id.hasPrefix("joint.") {
            applyJointEdits()
        } else if ["mat.", "clay.", "sky."].contains(where: id.hasPrefix) {
            applyClayEdits()
        }
    }

    private func applyInspectorEdits() {
        guard !isUpdatingUI, var doc = document, let row = selectedRow else { return }
        switch row {
        case .character(let id):
            guard let index = doc.characterIndex(id) else { return }
            let old = doc.characters![index]
            var updated = old
            updated.position = readVec("insp.pos", old: old.position)
            updated.rotationDegrees = readVec("insp.rot", old: old.rotationDegrees)
            updated.scale = readScale("insp.scale", old: old.scale)
            updated.isVisible = visibleCheckbox.state == .on
            guard updated != old else { return }
            doc.characters![index] = updated
            commit(doc, cameraAffected: false)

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

    private func applyJointEdits() {
        guard !isUpdatingUI, var doc = document, let joint = selectedJointIndex else { return }
        switch selectedRow {
        case .character(let id)?:
            guard let characterIndex = doc.characterIndex(id) else { return }
            let old = doc.characters![characterIndex].jointRotations.indices.contains(joint)
                ? doc.characters![characterIndex].jointRotations[joint]
                : .zero
            let value = readVec("joint.rot", old: old)
            guard value != old else { return }
            doc.setCharacterJointRotation(characterID: id, jointIndex: joint, rotationDegrees: value)
            commit(doc, cameraAffected: false)

        case .object(let id)?:
            guard let objectIndex = doc.objects.firstIndex(where: { $0.id == id }),
                  var rigging = doc.objects[objectIndex].rigging,
                  rigging.bones.indices.contains(joint) else { return }
            let oldBone = rigging.bones[joint]
            let oldRotation = rigging.jointRotations.indices.contains(joint)
                ? rigging.jointRotations[joint]
                : .zero
            let rotation = readVec("joint.rot", old: oldRotation)
            let name = fields["joint.name"]?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                ?? oldBone.name
            if name.isEmpty {
                onError?("Bone names cannot be empty.")
                return
            }
            while rigging.jointRotations.count < rigging.bones.count {
                rigging.jointRotations.append(.zero)
            }
            rigging.jointRotations[joint] = rotation
            _ = rigging.renameBone(at: joint, to: name)
            rigging.bones[joint].restTranslation = readVec("joint.rest.pos", old: oldBone.restTranslation)
            rigging.bones[joint].restRotationDegrees = readVec("joint.rest.rot", old: oldBone.restRotationDegrees)
            guard rigging != doc.objects[objectIndex].rigging else { return }
            if rigging.bones != doc.objects[objectIndex].rigging?.bones {
                let meshIndex = doc.objects[objectIndex].meshIndex
                guard let baseScene,
                      baseScene.meshes.indices.contains(meshIndex) else {
                    onError?("The selected object's source mesh is unavailable for weight binding.")
                    return
                }
                do {
                    try rigging.rebindWeights(to: baseScene.meshes[meshIndex])
                } catch {
                    onError?(error.localizedDescription)
                    return
                }
            }
            doc.objects[objectIndex].rigging = rigging
            commit(doc, cameraAffected: false)

        default:
            return
        }
    }

    @objc private func lightEnabledChanged(_ sender: Any?) {
        guard !isUpdatingUI, var doc = document,
              case .light(let id)? = selectedRow,
              let index = doc.lights.firstIndex(where: { $0.id == id }) else {
            return
        }
        let isEnabled = lightEnabledCheckbox.state == .on
        guard doc.lights[index].enabled != isEnabled else { return }
        doc.lights[index].enabled = isEnabled
        commit(doc, cameraAffected: false)
    }

    @objc private func capturePoseAction() {
        switch selectedRow {
        case .character(let id)?:
            onCapturePose?(id)
        case .object(let id)?:
            onCaptureObjectRigPose?(id)
        default:
            NSSound.beep()
        }
    }

    @objc private func createRigAction() {
        guard case .object(let id)? = selectedRow else { return }
        onCreateRig?(id)
    }

    @objc private func addRigBoneAction() {
        guard let parentIndex = selectedJointIndex else { return }
        updateSelectedRig { rigging in
            guard let newIndex = rigging.addChildBone(to: parentIndex) else { return false }
            self.selectedJointIndex = newIndex
            return true
        }
    }

    @objc private func removeRigBoneAction() {
        guard let index = selectedJointIndex else { return }
        updateSelectedRig { rigging in
            guard rigging.removeLeafBone(at: index) else { return false }
            self.selectedJointIndex = min(index, rigging.bones.count - 1)
            return true
        }
    }

    @objc private func rebindRigAction() {
        updateSelectedRig { _ in true }
    }

    @objc private func changeRigBoneParentAction() {
        guard !isUpdatingUI,
              let index = selectedJointIndex,
              let parentTag = boneParentPopup.selectedItem?.tag else { return }
        let parentIndex = parentTag >= 0 ? parentTag : nil
        var changed = false
        updateSelectedRig { rigging in
            changed = rigging.setParent(of: index, to: parentIndex)
            return changed
        }
        if !changed {
            onError?("The selected bone cannot be parented there.")
        }
    }

    private func updateSelectedRig(_ update: (inout RigDefinition) -> Bool) {
        guard var doc = document,
              case .object(let id)? = selectedRow,
              let objectIndex = doc.objects.firstIndex(where: { $0.id == id }),
              var rigging = doc.objects[objectIndex].rigging,
              update(&rigging) else {
            return
        }
        let meshIndex = doc.objects[objectIndex].meshIndex
        guard let baseScene,
              baseScene.meshes.indices.contains(meshIndex) else {
            onError?("The selected object's source mesh is unavailable for weight binding.")
            return
        }
        do {
            try rigging.rebindWeights(to: baseScene.meshes[meshIndex])
        } catch {
            onError?(error.localizedDescription)
            return
        }
        doc.objects[objectIndex].rigging = rigging
        commit(doc, cameraAffected: false)
    }

    @objc private func addSelectedPropLibraryItem() {
        let row = libraryTable.selectedRow
        guard row >= 0, row < libraryItems.count else { return }
        onAddPropLibraryItem?(libraryItems[row].url)
    }

    @objc private func importGLBAction() {
        onImportGLBRequested?()
    }

    @objc private func refreshLibraryAction() {
        onRefreshLibrary?()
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
            let metallic = min(max(readFloat("mat.metallic", old: old.metallic ?? 0), 0), 1)
            if metallic != old.metallic ?? 0 { material.metallic = metallic }
            let scale = min(max(readFloat("mat.scale", old: old.textureScale ?? 1), 0.01), 100)
            if scale != old.textureScale ?? 1 { material.textureScale = scale }
            let amount = min(max(readFloat("mat.effectAmount", old: old.effectAmount ?? 0.6), 0), 1)
            if amount != old.effectAmount ?? 0.6 { material.effectAmount = amount }
            if material != old {
                doc.materials[index] = material
                changed = true
            }
        }

        let oldSky = doc.sky ?? SkyStyle()
        var sky = oldSky
        sky.cloudCoverage = min(max(readFloat("sky.clouds", old: sky.cloudCoverage), 0), 1)
        sky.cloudSpeed = min(max(readFloat("sky.speed", old: sky.cloudSpeed), 0), 0.5)
        sky.haze = min(max(readFloat("sky.haze", old: sky.haze), 1), 10)
        if sky != oldSky {
            doc.sky = sky
            changed = true
        }

        let oldClay = doc.clay
        var clay = oldClay
        clay.subsurfaceWeight = readFloat("clay.subsurface", old: clay.subsurfaceWeight)
        clay.specular = readFloat("clay.specular", old: clay.specular)
        clay.bumpStrength = readFloat("clay.bump", old: clay.bumpStrength)
        clay.fingerprintScale = readFloat("clay.fingerprint", old: clay.fingerprintScale)
        clay.toolMarkScale = readFloat("clay.toolmark", old: clay.toolMarkScale)
        clay.shadowStrength = min(
            max(readFloat("clay.shadowStrength", old: clay.shadowStrength), 0),
            1
        )
        clay.shadowSoftness = min(
            max(readFloat("clay.shadowSoftness", old: clay.shadowSoftness), 0.5),
            12
        )
        clay.ambientIntensity = min(
            max(readFloat("clay.ambient", old: clay.ambientIntensity), 0),
            4
        )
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
        guard !isUpdatingUI, var doc = document, let row = selectedRow else { return }
        let visible = visibleCheckbox.state == .on
        switch row {
        case .object(let id):
            guard let index = doc.objects.firstIndex(where: { $0.id == id }),
                  doc.objects[index].isVisible != visible else { return }
            doc.objects[index].isVisible = visible
        case .character(let id):
            guard let index = doc.characterIndex(id),
                  doc.characters![index].isVisible != visible else { return }
            doc.characters![index].isVisible = visible
        default:
            return
        }
        commit(doc, cameraAffected: false)
    }

    @objc private func colorWellAction(_ sender: NSColorWell) {
        guard !isUpdatingUI, var doc = document else { return }
        if sender === skyColorWell {
            let color = linearVec(from: sender.color)
            guard doc.clay.skyColor != color else { return }
            doc.clay.skyColor = color
            commit(doc, cameraAffected: false)
        } else if sender === groundColorWell {
            let color = linearVec(from: sender.color)
            guard doc.clay.groundColor != color else { return }
            doc.clay.groundColor = color
            commit(doc, cameraAffected: false)
        } else if let row = selectedRow, sender === lightColorWell {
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
        let style = Self.styles[max(stylePopup.indexOfSelectedItem, 0)]
        guard doc.style != style else { return }
        doc.style = style
        commit(doc, cameraAffected: false)
    }

    @objc private func materialChanged(_ sender: Any?) {
        guard !isUpdatingUI, let doc = document, !doc.materials.isEmpty else { return }
        selectedMaterialIndex = min(max(materialPopup.indexOfSelectedItem, 0), doc.materials.count - 1)
        isUpdatingUI = true
        showMaterial(doc.materials[selectedMaterialIndex])
        isUpdatingUI = false
    }

    @objc private func addLightAction() {
        guard var doc = document else { return }
        let light = doc.addLight(kind: .directional)
        selectedRow = .light(light.id)
        commit(doc, cameraAffected: false)
    }

    @objc private func addPointLightAction() {
        guard var doc = document else { return }
        let light = doc.addLight(kind: .point)
        selectedRow = .light(light.id)
        commit(doc, cameraAffected: false)
    }

    @objc private func renameSelectedAction() {
        guard let doc = document, let row = selectedRow else {
            NSSound.beep()
            return
        }
        let currentName: String
        switch row {
        case .character(let id):
            currentName = doc.sceneCharacters.first(where: { $0.id == id })?.name ?? ""
        case .object(let id):
            currentName = doc.objects.first(where: { $0.id == id })?.name ?? ""
        case .light(let id):
            currentName = doc.lights.first(where: { $0.id == id })?.name ?? ""
        case .camera(let id):
            currentName = doc.cameras.first(where: { $0.id == id })?.name ?? ""
        }
        let alert = NSAlert()
        alert.messageText = "Rename"
        alert.informativeText = "Enter a new name."
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = currentName
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        var updated = doc
        let ok: Bool
        switch row {
        case .character(let id): ok = updated.renameCharacter(id, to: field.stringValue)
        case .object(let id): ok = updated.renameObject(id, to: field.stringValue)
        case .light(let id): ok = updated.renameLight(id, to: field.stringValue)
        case .camera(let id): ok = updated.renameCamera(id, to: field.stringValue)
        }
        guard ok else { return }
        commit(updated, cameraAffected: false)
    }

    @objc private func duplicateSelectedAction() {
        guard var doc = document, let row = selectedRow else {
            NSSound.beep()
            return
        }
        switch row {
        case .character(let id):
            guard let copy = doc.duplicateCharacter(id) else { return }
            selectedRow = .character(copy.id)
        case .object(let id):
            guard let copy = doc.duplicateObject(id) else { return }
            selectedRow = .object(copy.id)
        case .light(let id):
            guard let copy = doc.duplicateLight(id) else { return }
            selectedRow = .light(copy.id)
        case .camera(let id):
            guard let copy = doc.duplicateCamera(id) else { return }
            selectedRow = .camera(copy.id)
        }
        commit(doc, cameraAffected: false)
    }

    /// Deletes the selected object, character, light or camera.
    func deleteCurrentSelection() {
        deleteSelectedAction()
    }

    @objc private func deleteSelectedAction() {
        guard var doc = document, let row = selectedRow else {
            NSSound.beep()
            return
        }
        var cameraAffected = false
        switch row {
        case .character(let id):
            _ = doc.deleteCharacter(id)
        case .object(let id):
            _ = doc.deleteObject(id)
        case .light(let id):
            _ = doc.deleteLight(id)
        case .camera(let id):
            cameraAffected = doc.activeCameraID == id
            _ = doc.deleteCamera(id)
        }
        commit(doc, cameraAffected: cameraAffected)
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
        if tableView === jointTable { return jointRows.count }
        if tableView === libraryTable { return libraryItems.count }
        return rows.count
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
            text.font = NSFont.systemFont(ofSize: 11)
            cell.addSubview(text)
            cell.textField = text
            NSLayoutConstraint.activate([
                text.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
                text.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
                text.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
        }

        if tableView === jointTable {
            if row >= 0, row < jointRows.count {
                let joint = jointRows[row]
                let name = jointName(for: joint.index)
                cell.textField?.stringValue = String(repeating: "  ", count: joint.depth) + name
            }
        } else if tableView === libraryTable {
            if row >= 0, row < libraryItems.count {
                cell.textField?.stringValue = libraryItems[row].name
            }
        } else if row >= 0, row < rows.count {
            cell.textField?.stringValue = rowTitle(rows[row])
        }
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isUpdatingUI, let changedTable = notification.object as? NSTableView else { return }
        if changedTable === jointTable {
            let row = jointTable.selectedRow
            selectedJointIndex = (row >= 0 && row < jointRows.count) ? jointRows[row].index : nil
            isUpdatingUI = true
            switch selectedRow {
            case .character(let id)?:
                if let character = document?.sceneCharacters.first(where: { $0.id == id }),
                   let joint = selectedJointIndex {
                    let existing = character.jointRotations.indices.contains(joint)
                        ? character.jointRotations[joint]
                        : .zero
                    setVec("joint.rot", existing)
                    jointRotationRow?.isHidden = false
                } else {
                    jointRotationRow?.isHidden = true
                }
                boneNameRow?.isHidden = true
                boneParentRow?.isHidden = true
                boneRestPositionRow?.isHidden = true
                boneRestRotationRow?.isHidden = true
                rigBoneActionsRow?.isHidden = true

            case .object(let id)?:
                if let rigging = document?.objects.first(where: { $0.id == id })?.rigging,
                   let joint = selectedJointIndex,
                   rigging.bones.indices.contains(joint) {
                    let rotation = rigging.jointRotations.indices.contains(joint)
                        ? rigging.jointRotations[joint]
                        : .zero
                    setVec("joint.rot", rotation)
                    fields["joint.name"]?.stringValue = rigging.bones[joint].name
                    setVec("joint.rest.pos", rigging.bones[joint].restTranslation)
                    setVec("joint.rest.rot", rigging.bones[joint].restRotationDegrees)
                    jointRotationRow?.isHidden = false
                    boneNameRow?.isHidden = false
                    boneParentRow?.isHidden = false
                    boneRestPositionRow?.isHidden = false
                    boneRestRotationRow?.isHidden = false
                    updateRigBoneParentPopup(rigging, selectedIndex: joint)
                    addRigBoneButton.isEnabled = true
                    removeRigBoneButton.isEnabled = rigging.bones.count > 1
                        && !rigging.bones.contains(where: { $0.parentIndex == joint })
                } else {
                    jointRotationRow?.isHidden = true
                    boneNameRow?.isHidden = true
                    boneParentRow?.isHidden = true
                    boneRestPositionRow?.isHidden = true
                    boneRestRotationRow?.isHidden = true
                    addRigBoneButton.isEnabled = false
                    removeRigBoneButton.isEnabled = false
                }

            default:
                jointRotationRow?.isHidden = true
                boneNameRow?.isHidden = true
                boneParentRow?.isHidden = true
                boneRestPositionRow?.isHidden = true
                boneRestRotationRow?.isHidden = true
            }
            isUpdatingUI = false
            return
        }
        if changedTable === libraryTable {
            return
        }
        let row = changedTable.selectedRow
        selectedRow = (row >= 0 && row < rows.count) ? rows[row] : nil
        selectedJointIndex = nil
        isUpdatingUI = true
        updateInspectorControls()
        isUpdatingUI = false
        onSelectionChanged?(selectedRow)
    }
}
#endif
