#if os(macOS)
import AppKit
import UniformTypeIdentifiers
import ToonCore

/// Dedicated Puppet Rigging window: build a 2D cutout puppet from the
/// scene's layers, pose its bones (FK sliders, two-bone IK, face rig),
/// save/blend poses, key poses on the playhead, generate walk cycles,
/// and bake the result back into layer transforms or plain cels.
///
/// Pose edits are live: changing a rotation/face/IK control writes a
/// pose keyframe at the playhead and bakes that single frame, so the
/// canvas shows the pose immediately. Slider drags coalesce into one
/// undo step, exactly like the Shaders window.
@MainActor
final class PuppetWindow: NSObject, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
    struct Context {
        var document: TwoDAnimationDocument
        var documentURL: URL?
        var selectedLayerID: UUID?
        var currentFrame: Int
    }

    /// Reads the open 2D document and selection from the main window.
    var contextProvider: (() -> Context?)?
    /// Applies an edited document. `undoBase` non-nil records one undo
    /// step; nil means "same gesture as the previous change".
    var applyDocument: ((TwoDAnimationDocument, TwoDAnimationDocument?) -> Void)?

    private var window: NSWindow?

    // Puppet section
    private let puppetPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let puppetSummaryLabel = NSTextField(wrappingLabelWithString: "")
    private let newPuppetNameField = NSTextField(string: "")
    private var createPuppetButton: NSButton?
    private var kaiSampleButton: NSButton?

    // Bones section
    private let boneTable = NSTableView()
    private let boneScroll = NSScrollView()
    private let boneEmptyLabel = NSTextField(
        labelWithString: "No bones yet. Create a puppet from layers or load the Kai sample.")
    private let rolePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let pivotXField = NSTextField(string: "")
    private let pivotYField = NSTextField(string: "")
    private let bendSlider = NSSlider(value: 0.35, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let bendValue = NSTextField(labelWithString: "")
    private let secondaryCheckbox = NSButton(
        checkboxWithTitle: "Secondary (spring) bone", target: nil, action: nil)
    private let stiffnessSlider = NSSlider(value: 0.18, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let stiffnessValue = NSTextField(labelWithString: "")
    private let dampingSlider = NSSlider(value: 0.72, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let dampingValue = NSTextField(labelWithString: "")

    // Pose section
    private let rotationSlider = NSSlider(value: 0, minValue: -180, maxValue: 180, target: nil, action: nil)
    private let rotationValue = NSTextField(labelWithString: "")
    private let rootXSlider = NSSlider(value: 0, minValue: -500, maxValue: 500, target: nil, action: nil)
    private let rootXValue = NSTextField(labelWithString: "")
    private let rootYSlider = NSSlider(value: 0, minValue: -500, maxValue: 500, target: nil, action: nil)
    private let rootYValue = NSTextField(labelWithString: "")

    // IK section
    private let chainPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let ikTargetXSlider = NSSlider(value: 0, minValue: 0, maxValue: 1920, target: nil, action: nil)
    private let ikTargetXValue = NSTextField(labelWithString: "")
    private let ikTargetYSlider = NSSlider(value: 0, minValue: 0, maxValue: 1080, target: nil, action: nil)
    private let ikTargetYValue = NSTextField(labelWithString: "")
    private var solveIKButton: NSButton?
    private var poleFlipButton: NSButton?

    // Face section
    private let visemePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let blinkCheckbox = NSButton(checkboxWithTitle: "Blink", target: nil, action: nil)
    private let browSlider = NSSlider(value: 0, minValue: -1, maxValue: 1, target: nil, action: nil)
    private let browValue = NSTextField(labelWithString: "")
    private let headTurnSlider = NSSlider(value: 0, minValue: -1, maxValue: 1, target: nil, action: nil)
    private let headTurnValue = NSTextField(labelWithString: "")

    // Pose library section
    private let posePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let poseNameField = NSTextField(string: "")
    private var savePoseButton: NSButton?
    private var applyPoseButton: NSButton?
    private let blendSlider = NSSlider(value: 0.5, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let blendValue = NSTextField(labelWithString: "")
    private var blendPoseButton: NSButton?

    // Animation section
    private let interpolationPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private var keyPoseButton: NSButton?
    private let walkFramesField = NSTextField(string: "24")
    private var walkButton: NSButton?
    private var runButton: NSButton?
    private let idleCheckbox = NSButton(
        checkboxWithTitle: "Idle motion (breathing / sway)", target: nil, action: nil)
    private let secondaryMotionCheckbox = NSButton(
        checkboxWithTitle: "Secondary motion (springs)", target: nil, action: nil)

    // Bake section
    private let bakeFromField = NSTextField(string: "")
    private let bakeToField = NSTextField(string: "")
    private let bakeStepPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private var bakeButton: NSButton?
    private var convertButton: NSButton?

    // Library section
    private var exportButton: NSButton?
    private var importButton: NSButton?

    private let statusLabel = NSTextField(wrappingLabelWithString: "")

    /// Mouth switch drawings offered by the face rig; index 0 = none.
    private static let visemes: [String?] =
        [nil] + TwoDPuppetFaceRig.visemes.map { Optional($0) }

    private var selectedPuppetID: UUID?
    private var selectedBoneID: UUID?
    private var selectedChainID: UUID?
    private var selectedPoseID: UUID?
    /// Chain the IK target sliders were last seeded from, so refresh
    /// does not stomp a target the user is aiming.
    private var ikTargetChainID: UUID?
    private var isUpdatingControls = false
    private var isApplyingOwnEdit = false
    private var gestureBase: TwoDAnimationDocument?
    private var gestureTimer: Timer?

    var isVisible: Bool { window?.isVisible == true }

    // MARK: Lifecycle

    func show() {
        if window == nil { buildWindow() }
        if let window { Self.clampToScreen(window) }
        refresh()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        endGesture()
        // Keep the window and its controls alive: rebuilding used to
        // re-add table columns and duplicate every slider on reopen.
    }

    /// Keeps the whole window inside the screen's visible frame
    /// (menu bar / Dock excluded), shrinking it when the display is
    /// smaller than the window.
    static func clampToScreen(_ window: NSWindow) {
        let screen = window.screen ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        var frame = window.frame
        frame.size.width = min(frame.width, visible.width)
        frame.size.height = min(frame.height, visible.height)
        frame.origin.x = min(max(frame.origin.x, visible.minX),
                             visible.maxX - frame.width)
        frame.origin.y = min(max(frame.origin.y, visible.minY),
                             visible.maxY - frame.height)
        if frame != window.frame { window.setFrame(frame, display: true) }
    }

    private func context() -> Context? { contextProvider?() }

    private func currentPuppet(_ context: Context) -> TwoDPuppet? {
        if let selectedPuppetID,
           let puppet = context.document.puppets.first(where: { $0.id == selectedPuppetID }) {
            return puppet
        }
        return context.document.puppets.first
    }

    private func selectedBone(_ puppet: TwoDPuppet) -> TwoDPuppetBone? {
        if let selectedBoneID, let bone = puppet.bone(id: selectedBoneID) {
            return bone
        }
        return puppet.bones.first
    }

    private func selectedChain(_ puppet: TwoDPuppet) -> TwoDPuppetIKChain? {
        if let selectedChainID,
           let chain = puppet.ikChains.first(where: { $0.id == selectedChainID }) {
            return chain
        }
        return puppet.ikChains.first
    }

    private func selectedPose(_ puppet: TwoDPuppet) -> TwoDPuppetPose? {
        if let selectedPoseID,
           let pose = puppet.poses.first(where: { $0.id == selectedPoseID }) {
            return pose
        }
        return puppet.poses.first
    }

    private var selectedInterpolation: KeyInterpolation {
        let all = KeyInterpolation.allCases
        let index = min(max(interpolationPopup.indexOfSelectedItem, 0), all.count - 1)
        return all[index]
    }

    // MARK: Layout

    private func buildWindow() {
        let visible = NSScreen.main?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let size = NSSize(
            width: min(600, max(visible.width - 32, 380)),
            height: min(820, max(visible.height - 32, 440)))
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered, defer: false)
        window.title = "Puppet Rigging"
        StudioTheme.apply(to: window)
        window.minSize = NSSize(width: 420, height: 480)
        window.maxSize = NSSize(width: visible.width, height: visible.height)
        window.setFrameAutosaveName("ToonStudio.PuppetWindow")
        window.center()
        Self.clampToScreen(window)
        window.delegate = self
        window.isReleasedWhenClosed = false
        self.window = window

        let intro = NSTextField(wrappingLabelWithString:
            "Rig cutout layers as a puppet: bones with pivots, IK arms and "
            + "legs, a face rig, saved poses and generated walk cycles. "
            + "Posing keys the playhead frame and bakes it live; bake a "
            + "range when the performance is ready.")
        intro.font = StudioTheme.bodyFont
        intro.textColor = StudioTheme.textSecondary
        intro.preferredMaxLayoutWidth = 520

        let root = NSStackView(views: [
            intro,
            puppetCard(),
            bonesCard(),
            poseCard(),
            ikCard(),
            faceCard(),
            poseLibraryCard(),
            animationCard(),
            bakeCard(),
            libraryCard(),
            statusLabel,
        ])
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = StudioTheme.spacingM
        root.translatesAutoresizingMaskIntoConstraints = false

        statusLabel.font = StudioTheme.caption("").font
        statusLabel.textColor = StudioTheme.textSecondary
        statusLabel.preferredMaxLayoutWidth = 520
        statusLabel.stringValue = "Ready."

        // Scrollable content: the controls are taller than small
        // displays, so nothing may be cut off below the screen.
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        let content = NSView()
        content.wantsLayer = true
        content.layer?.backgroundColor = StudioTheme.background.cgColor
        content.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(root)
        scroll.documentView = content
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            root.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            root.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            root.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16),
            content.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
        ])
        window.contentView = scroll
    }

    private func puppetCard() -> NSView {
        configurePopup(puppetPopup, action: #selector(puppetChanged),
                       tooltip: "Puppet to rig and pose")
        puppetPopup.widthAnchor.constraint(greaterThanOrEqualToConstant: 200).isActive = true
        puppetPopup.setContentHuggingPriority(.defaultLow, for: .horizontal)

        configureField(newPuppetNameField, width: 160,
                       tooltip: "Name for a puppet created from this scene's layers")
        newPuppetNameField.placeholderString = "Puppet name"
        newPuppetNameField.alignment = .left

        let createButton = makeButton(
            "Create Puppet From Layers", action: #selector(createPuppetFromLayers),
            tooltip: "Build bones from the cutout/drawing layers and their parent hierarchy",
            primary: true)
        createPuppetButton = createButton
        let kaiButton = makeButton(
            "Add Kai Sample Puppet", action: #selector(loadKaiSample),
            tooltip: "Replace this scene with the sample Kai puppet scene (undoable)")
        kaiSampleButton = kaiButton

        puppetSummaryLabel.font = StudioTheme.caption("").font
        puppetSummaryLabel.textColor = StudioTheme.textTertiary
        puppetSummaryLabel.preferredMaxLayoutWidth = 500

        let content = verticalStack([
            StudioTheme.row([StudioTheme.fieldLabel("Puppet"), puppetPopup]),
            StudioTheme.row([newPuppetNameField, createButton]),
            StudioTheme.row([kaiButton]),
            puppetSummaryLabel,
        ])
        return StudioTheme.sectionCard(title: "Puppet", content: content)
    }

    private func bonesCard() -> NSView {
        boneTable.headerView = nil
        boneTable.delegate = self
        boneTable.dataSource = self
        boneTable.allowsMultipleSelection = false
        boneTable.rowHeight = 24
        boneTable.toolTip = "Bones in hierarchy order — select one to edit and pose it"
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("bone"))
        column.width = 460
        column.minWidth = 200
        column.resizingMask = .autoresizingMask
        boneTable.addTableColumn(column)
        boneScroll.documentView = boneTable
        StudioTheme.styleTable(boneTable, in: boneScroll)
        boneScroll.heightAnchor.constraint(equalToConstant: 168).isActive = true
        boneScroll.widthAnchor.constraint(greaterThanOrEqualToConstant: 440).isActive = true

        boneEmptyLabel.font = StudioTheme.caption("").font
        boneEmptyLabel.textColor = StudioTheme.textTertiary

        configurePopup(rolePopup, action: #selector(roleChanged),
                       tooltip: "Body part this bone drives (walk cycles and face rig use roles)")
        rolePopup.removeAllItems()
        rolePopup.addItems(withTitles: TwoDPuppetPartRole.allCases.map(\.displayName))
        rolePopup.widthAnchor.constraint(greaterThanOrEqualToConstant: 160).isActive = true

        configureField(pivotXField, width: 76,
                       tooltip: "Pivot X in stage pixels — the point the part rotates around")
        pivotXField.target = self
        pivotXField.action = #selector(pivotFieldChanged)
        configureField(pivotYField, width: 76,
                       tooltip: "Pivot Y in stage pixels — the point the part rotates around")
        pivotYField.target = self
        pivotYField.action = #selector(pivotFieldChanged)

        configureCheckbox(secondaryCheckbox, action: #selector(secondaryToggled),
                          tooltip: "Let this bone lag and spring behind its parent (hair, clothing, tails)")

        let content = verticalStack([
            boneScroll,
            boneEmptyLabel,
            StudioTheme.row([StudioTheme.fieldLabel("Role"), rolePopup]),
            StudioTheme.row([
                StudioTheme.fieldLabel("Pivot X"), pivotXField,
                StudioTheme.fieldLabel("Y"), pivotYField,
            ]),
            sliderRow("Bend", bendSlider, bendValue,
                      action: #selector(bendChanged),
                      tooltip: "How much the part curves along the bone instead of rotating rigidly"),
            secondaryCheckbox,
            sliderRow("Spring stiffness", stiffnessSlider, stiffnessValue,
                      action: #selector(stiffnessChanged),
                      tooltip: "How strongly a secondary bone springs back to its posed angle"),
            sliderRow("Spring damping", dampingSlider, dampingValue,
                      action: #selector(dampingChanged),
                      tooltip: "How quickly a secondary bone's spring settles (higher = less wobble)"),
        ])
        return StudioTheme.sectionCard(title: "Bones", content: content)
    }

    private func poseCard() -> NSView {
        let content = verticalStack([
            sliderRow("Bone rotation", rotationSlider, rotationValue,
                      action: #selector(rotationChanged),
                      tooltip: "Rotate the selected bone at the playhead (keys and bakes the frame)"),
            sliderRow("Root offset X", rootXSlider, rootXValue,
                      action: #selector(rootOffsetChanged),
                      tooltip: "Move the whole puppet horizontally at the playhead, in pixels"),
            sliderRow("Root offset Y", rootYSlider, rootYValue,
                      action: #selector(rootOffsetChanged),
                      tooltip: "Move the whole puppet vertically at the playhead, in pixels"),
        ])
        return StudioTheme.sectionCard(title: "Pose at Playhead", content: content)
    }

    private func ikCard() -> NSView {
        configurePopup(chainPopup, action: #selector(chainChanged),
                       tooltip: "Two-bone IK chain to aim (arm or leg)")
        chainPopup.widthAnchor.constraint(greaterThanOrEqualToConstant: 180).isActive = true
        chainPopup.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let solveButton = makeButton(
            "Solve IK", action: #selector(solveIK),
            tooltip: "Bend the chain so its end (hand/foot) reaches the target at the playhead",
            primary: true)
        solveIKButton = solveButton
        let poleButton = makeButton(
            "Flip Pole", action: #selector(flipPole),
            tooltip: "Flip which way the elbow/knee bends, then solve again")
        poleFlipButton = poleButton

        let content = verticalStack([
            StudioTheme.row([StudioTheme.fieldLabel("Chain"), chainPopup]),
            sliderRow("Target X", ikTargetXSlider, ikTargetXValue,
                      action: #selector(ikTargetChanged),
                      tooltip: "IK target X in stage pixels"),
            sliderRow("Target Y", ikTargetYSlider, ikTargetYValue,
                      action: #selector(ikTargetChanged),
                      tooltip: "IK target Y in stage pixels"),
            StudioTheme.row([solveButton, poleButton]),
        ])
        return StudioTheme.sectionCard(title: "Inverse Kinematics", content: content)
    }

    private func faceCard() -> NSView {
        configurePopup(visemePopup, action: #selector(visemeChanged),
                       tooltip: "Mouth switch drawing for this pose (lip sync shapes)")
        visemePopup.removeAllItems()
        visemePopup.addItems(withTitles: Self.visemes.map { $0 ?? "(no mouth key)" })
        visemePopup.widthAnchor.constraint(greaterThanOrEqualToConstant: 150).isActive = true

        configureCheckbox(blinkCheckbox, action: #selector(blinkToggled),
                          tooltip: "Close the eyes (blink switch drawing) in this pose")

        let content = verticalStack([
            StudioTheme.row([StudioTheme.fieldLabel("Mouth"), visemePopup, blinkCheckbox]),
            sliderRow("Brow raise", browSlider, browValue,
                      action: #selector(browChanged),
                      tooltip: "Raise the brows in this pose"),
            sliderRow("Head turn", headTurnSlider, headTurnValue,
                      action: #selector(headTurnChanged),
                      tooltip: "Turn the head left/right in this pose"),
        ])
        return StudioTheme.sectionCard(title: "Face", content: content)
    }

    private func poseLibraryCard() -> NSView {
        configurePopup(posePopup, action: #selector(poseChanged),
                       tooltip: "Saved pose to apply or blend toward")
        posePopup.widthAnchor.constraint(greaterThanOrEqualToConstant: 180).isActive = true
        posePopup.setContentHuggingPriority(.defaultLow, for: .horizontal)

        configureField(poseNameField, width: 160,
                       tooltip: "Name for saving the current playhead pose")
        poseNameField.placeholderString = "Pose name"
        poseNameField.alignment = .left

        let saveButton = makeButton(
            "Save Pose", action: #selector(savePose),
            tooltip: "Save the current playhead pose into this puppet's pose library")
        savePoseButton = saveButton
        let applyButton = makeButton(
            "Apply Pose", action: #selector(applyPose),
            tooltip: "Key the selected saved pose at the playhead and bake the frame",
            primary: true)
        applyPoseButton = applyButton
        let blendButton = makeButton(
            "Blend With Current", action: #selector(blendPose),
            tooltip: "Blend the current pose toward the selected saved pose by the amount below")
        blendPoseButton = blendButton

        let content = verticalStack([
            StudioTheme.row([StudioTheme.fieldLabel("Saved pose"), posePopup]),
            StudioTheme.row([poseNameField, saveButton]),
            sliderRow("Blend amount", blendSlider, blendValue,
                      action: #selector(blendAmountChanged),
                      tooltip: "How far to blend toward the saved pose (0% = current, 100% = saved)"),
            StudioTheme.row([applyButton, blendButton]),
        ])
        return StudioTheme.sectionCard(title: "Pose Library", content: content)
    }

    private func animationCard() -> NSView {
        configurePopup(interpolationPopup, action: #selector(interpolationChanged),
                       tooltip: "How pose keys interpolate (hold on twos, linear, eased…)")
        interpolationPopup.removeAllItems()
        interpolationPopup.addItems(withTitles: KeyInterpolation.allCases.map(\.displayName))
        if let easeIndex = KeyInterpolation.allCases.firstIndex(of: .ease) {
            interpolationPopup.selectItem(at: easeIndex)
        }
        interpolationPopup.widthAnchor.constraint(greaterThanOrEqualToConstant: 130).isActive = true

        let keyButton = makeButton(
            "Key Pose at Playhead", action: #selector(keyPoseAtPlayhead),
            tooltip: "Pin the current pose as a keyframe at the playhead frame",
            primary: true)
        keyPoseButton = keyButton

        configureField(walkFramesField, width: 64,
                       tooltip: "Length of the generated walk/run cycle in frames")
        let walk = makeButton(
            "Generate Walk", action: #selector(generateWalk),
            tooltip: "Generate a walk cycle from the playhead and bake it")
        walkButton = walk
        let run = makeButton(
            "Generate Run", action: #selector(generateRun),
            tooltip: "Generate a run cycle from the playhead and bake it")
        runButton = run

        configureCheckbox(idleCheckbox, action: #selector(idleToggled),
                          tooltip: "Add gentle breathing/sway when this puppet is evaluated and baked")
        configureCheckbox(secondaryMotionCheckbox, action: #selector(secondaryMotionToggled),
                          tooltip: "Let secondary (spring) bones lag and settle when baked")

        let content = verticalStack([
            StudioTheme.row([StudioTheme.fieldLabel("Interpolation"), interpolationPopup]),
            StudioTheme.row([keyButton]),
            StudioTheme.row([
                StudioTheme.fieldLabel("Cycle frames"), walkFramesField, walk, run,
            ]),
            idleCheckbox,
            secondaryMotionCheckbox,
        ])
        return StudioTheme.sectionCard(title: "Animation", content: content)
    }

    private func bakeCard() -> NSView {
        configureField(bakeFromField, width: 76,
                       tooltip: "First frame of the range to bake or convert")
        configureField(bakeToField, width: 76,
                       tooltip: "Last frame of the range to bake or convert")
        configurePopup(bakeStepPopup, action: #selector(bakeStepChanged),
                       tooltip: "Bake every frame (ones) or every second frame (twos, anime timing)")
        bakeStepPopup.removeAllItems()
        bakeStepPopup.addItems(withTitles: ["Ones (every frame)", "Twos (every 2nd)"])
        bakeStepPopup.selectItem(at: 1)

        let bake = makeButton(
            "Bake Range", action: #selector(bakeRange),
            tooltip: "Write the puppet's poses into layer transforms over the range",
            primary: true)
        bakeButton = bake
        let convert = makeButton(
            "Convert to Cels", action: #selector(convertToCels),
            tooltip: "Turn the baked range into plain drawing cels you can retouch by hand")
        convertButton = convert

        let content = verticalStack([
            StudioTheme.row([
                StudioTheme.fieldLabel("From"), bakeFromField,
                StudioTheme.fieldLabel("To"), bakeToField,
                bakeStepPopup,
            ]),
            StudioTheme.row([bake, convert]),
        ])
        return StudioTheme.sectionCard(title: "Bake & Convert", content: content)
    }

    private func libraryCard() -> NSView {
        let export = makeButton(
            "Export Puppet…", action: #selector(exportPuppet),
            tooltip: "Save this puppet (bones, poses, face rig) as a reusable library file")
        exportButton = export
        let `import` = makeButton(
            "Import Puppet…", action: #selector(importPuppet),
            tooltip: "Load a puppet library file into this scene")
        importButton = `import`

        let content = verticalStack([
            StudioTheme.row([export, `import`]),
        ])
        return StudioTheme.sectionCard(title: "Puppet Library", content: content)
    }

    // MARK: Control factories

    private func verticalStack(_ views: [NSView]) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = StudioTheme.spacingS
        return stack
    }

    private func makeButton(
        _ title: String, action: Selector, tooltip: String, primary: Bool = false
    ) -> NSButton {
        let button = ThemedButton(title: title, target: self, action: action)
        StudioTheme.style(button, as: primary ? .primary : .secondary)
        button.toolTip = tooltip
        button.hoverText = tooltip
        button.setAccessibilityLabel(title)
        return button
    }

    private func configurePopup(_ popup: NSPopUpButton, action: Selector, tooltip: String) {
        StudioTheme.stylePopup(popup)
        popup.autoenablesItems = false
        popup.target = self
        popup.action = action
        popup.toolTip = tooltip
    }

    private func configureField(_ field: NSTextField, width: CGFloat, tooltip: String) {
        StudioTheme.styleField(field)
        field.widthAnchor.constraint(equalToConstant: width).isActive = true
        field.toolTip = tooltip
    }

    private func configureCheckbox(_ checkbox: NSButton, action: Selector, tooltip: String) {
        StudioTheme.styleCheckbox(checkbox)
        checkbox.target = self
        checkbox.action = action
        checkbox.toolTip = tooltip
    }

    private func sliderRow(
        _ title: String, _ slider: NSSlider, _ value: NSTextField,
        action: Selector, tooltip: String
    ) -> NSStackView {
        slider.isContinuous = true
        slider.target = self
        slider.action = action
        slider.toolTip = tooltip
        StudioTheme.styleSlider(slider)
        slider.widthAnchor.constraint(greaterThanOrEqualToConstant: 160).isActive = true
        slider.setContentHuggingPriority(.defaultLow, for: .horizontal)
        value.font = StudioTheme.monoFont
        value.textColor = StudioTheme.textSecondary
        value.alignment = .right
        value.widthAnchor.constraint(equalToConstant: 58).isActive = true
        let label = StudioTheme.fieldLabel(title)
        label.widthAnchor.constraint(equalToConstant: 118).isActive = true
        return StudioTheme.row([label, slider, value])
    }

    private func setStatus(_ message: String) {
        statusLabel.stringValue = message
    }

    // MARK: Refresh

    /// Reloads pickers, bone tree and controls from the open document.
    func refresh() {
        guard window != nil else { return }
        if isApplyingOwnEdit { return }
        guard let context = context() else {
            setStatus("Open a 2D scene to rig its puppet.")
            updateEnabled(context: nil, puppet: nil, bone: nil, chain: nil, pose: nil)
            return
        }
        isUpdatingControls = true
        defer { isUpdatingControls = false }

        let document = context.document
        let puppet = currentPuppet(context)
        selectedPuppetID = puppet?.id

        puppetPopup.removeAllItems()
        if document.puppets.isEmpty {
            puppetPopup.addItem(withTitle: "No puppets in this scene")
            puppetPopup.item(at: 0)?.isEnabled = false
        } else {
            puppetPopup.addItems(withTitles: document.puppets.map(\.name))
            if let puppet,
               let index = document.puppets.firstIndex(where: { $0.id == puppet.id }) {
                puppetPopup.selectItem(at: index)
            }
        }

        guard let puppet else {
            puppetSummaryLabel.stringValue =
                "Create a puppet from this scene's cutout/drawing layers, "
                + "or load the Kai sample to see a finished rig."
            boneTable.reloadData()
            boneEmptyLabel.isHidden = false
            updateEnabled(context: context, puppet: nil, bone: nil, chain: nil, pose: nil)
            return
        }

        puppetSummaryLabel.stringValue =
            "\(puppet.bones.count) bones · \(puppet.ikChains.count) IK chains · "
            + "\(puppet.poses.count) saved poses · \(puppet.poseKeyframes.count) pose keys · "
            + "playhead frame \(context.currentFrame)"

        // Bones
        let bone = selectedBone(puppet)
        selectedBoneID = bone?.id
        boneTable.reloadData()
        if let bone, let index = puppet.bones.firstIndex(where: { $0.id == bone.id }) {
            boneTable.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        } else {
            boneTable.deselectAll(nil)
        }
        boneEmptyLabel.isHidden = !puppet.bones.isEmpty
        if let bone {
            if let index = TwoDPuppetPartRole.allCases.firstIndex(of: bone.role) {
                rolePopup.selectItem(at: index)
            }
            pivotXField.stringValue = String(format: "%.0f", bone.restPivot.x)
            pivotYField.stringValue = String(format: "%.0f", bone.restPivot.y)
            bendSlider.doubleValue = Double(bone.bendAmount)
            bendValue.stringValue = String(format: "%.2f", bone.bendAmount)
            secondaryCheckbox.state = bone.isSecondary ? .on : .off
            stiffnessSlider.doubleValue = Double(bone.springStiffness)
            stiffnessValue.stringValue = String(format: "%.2f", bone.springStiffness)
            dampingSlider.doubleValue = Double(bone.springDamping)
            dampingValue.stringValue = String(format: "%.2f", bone.springDamping)
        }

        // Current pose at the playhead
        let pose = puppet.pose(atFrame: context.currentFrame, onTwos: false)
        if let bone {
            let rotation = pose.rotation(for: bone.id)
            rotationSlider.doubleValue = Double(rotation)
            rotationValue.stringValue = String(format: "%.0f°", rotation)
        }
        rootXSlider.doubleValue = Double(pose.rootOffset.x)
        rootXValue.stringValue = String(format: "%.0f", pose.rootOffset.x)
        rootYSlider.doubleValue = Double(pose.rootOffset.y)
        rootYValue.stringValue = String(format: "%.0f", pose.rootOffset.y)

        // IK
        let chain = selectedChain(puppet)
        selectedChainID = chain?.id
        chainPopup.removeAllItems()
        if puppet.ikChains.isEmpty {
            chainPopup.addItem(withTitle: "No IK chains")
            chainPopup.item(at: 0)?.isEnabled = false
        } else {
            chainPopup.addItems(withTitles: puppet.ikChains.map(\.name))
            if let chain,
               let index = puppet.ikChains.firstIndex(where: { $0.id == chain.id }) {
                chainPopup.selectItem(at: index)
            }
        }
        ikTargetXSlider.maxValue = Double(max(document.width, 1))
        ikTargetYSlider.maxValue = Double(max(document.height, 1))
        if let chain, ikTargetChainID != chain.id {
            ikTargetChainID = chain.id
            let world = puppet.worldBones(pose: pose)
            let end = world[chain.endBoneID]?.end
                ?? puppet.bone(id: chain.endBoneID)?.restEnd
                ?? .zero
            ikTargetXSlider.doubleValue = Double(end.x)
            ikTargetYSlider.doubleValue = Double(end.y)
        }
        ikTargetXValue.stringValue = String(format: "%.0f", ikTargetXSlider.doubleValue)
        ikTargetYValue.stringValue = String(format: "%.0f", ikTargetYSlider.doubleValue)

        // Face
        if let viseme = pose.mouthViseme,
           let index = Self.visemes.firstIndex(where: { $0 == viseme }) {
            visemePopup.selectItem(at: index)
        } else {
            visemePopup.selectItem(at: 0)
        }
        blinkCheckbox.state = pose.blink ? .on : .off
        browSlider.doubleValue = Double(pose.browRaise)
        browValue.stringValue = String(format: "%.2f", pose.browRaise)
        headTurnSlider.doubleValue = Double(pose.headTurn)
        headTurnValue.stringValue = String(format: "%.2f", pose.headTurn)

        // Pose library
        let savedPose = selectedPose(puppet)
        selectedPoseID = savedPose?.id
        posePopup.removeAllItems()
        if puppet.poses.isEmpty {
            posePopup.addItem(withTitle: "No saved poses")
            posePopup.item(at: 0)?.isEnabled = false
        } else {
            posePopup.addItems(withTitles: puppet.poses.map(\.name))
            if let savedPose,
               let index = puppet.poses.firstIndex(where: { $0.id == savedPose.id }) {
                posePopup.selectItem(at: index)
            }
        }
        blendValue.stringValue = String(format: "%.0f%%", blendSlider.doubleValue * 100)

        // Animation + bake defaults
        idleCheckbox.state = puppet.idleEnabled ? .on : .off
        secondaryMotionCheckbox.state = puppet.secondaryEnabled ? .on : .off
        if bakeFromField.stringValue.isEmpty {
            bakeFromField.stringValue = String(document.startFrame)
        }
        if bakeToField.stringValue.isEmpty {
            bakeToField.stringValue = String(document.endFrame)
        }

        updateEnabled(
            context: context, puppet: puppet, bone: bone,
            chain: chain, pose: savedPose)
    }

    private func updateEnabled(
        context: Context?, puppet: TwoDPuppet?, bone: TwoDPuppetBone?,
        chain: TwoDPuppetIKChain?, pose: TwoDPuppetPose?
    ) {
        let hasContext = context != nil
        let hasPuppet = puppet != nil
        let hasBone = bone != nil
        createPuppetButton?.isEnabled = hasContext
        kaiSampleButton?.isEnabled = hasContext
        importButton?.isEnabled = hasContext
        newPuppetNameField.isEnabled = hasContext
        puppetPopup.isEnabled = hasContext && !(context?.document.puppets.isEmpty ?? true)

        boneTable.isEnabled = hasPuppet
        rolePopup.isEnabled = hasBone
        pivotXField.isEnabled = hasBone
        pivotYField.isEnabled = hasBone
        bendSlider.isEnabled = hasBone
        secondaryCheckbox.isEnabled = hasBone
        let springs = hasBone && (bone?.isSecondary ?? false)
        stiffnessSlider.isEnabled = springs
        dampingSlider.isEnabled = springs

        rotationSlider.isEnabled = hasBone
        rootXSlider.isEnabled = hasPuppet
        rootYSlider.isEnabled = hasPuppet

        chainPopup.isEnabled = hasPuppet && !(puppet?.ikChains.isEmpty ?? true)
        ikTargetXSlider.isEnabled = chain != nil
        ikTargetYSlider.isEnabled = chain != nil
        solveIKButton?.isEnabled = chain != nil
        poleFlipButton?.isEnabled = chain != nil

        visemePopup.isEnabled = hasPuppet
        blinkCheckbox.isEnabled = hasPuppet
        browSlider.isEnabled = hasPuppet
        headTurnSlider.isEnabled = hasPuppet

        posePopup.isEnabled = hasPuppet && !(puppet?.poses.isEmpty ?? true)
        poseNameField.isEnabled = hasPuppet
        savePoseButton?.isEnabled = hasPuppet
        applyPoseButton?.isEnabled = pose != nil
        blendSlider.isEnabled = pose != nil
        blendPoseButton?.isEnabled = pose != nil

        interpolationPopup.isEnabled = hasPuppet
        keyPoseButton?.isEnabled = hasPuppet
        walkFramesField.isEnabled = hasPuppet
        walkButton?.isEnabled = hasPuppet
        runButton?.isEnabled = hasPuppet
        idleCheckbox.isEnabled = hasPuppet
        secondaryMotionCheckbox.isEnabled = hasPuppet

        bakeFromField.isEnabled = hasPuppet
        bakeToField.isEnabled = hasPuppet
        bakeStepPopup.isEnabled = hasPuppet
        bakeButton?.isEnabled = hasPuppet
        convertButton?.isEnabled = hasPuppet
        exportButton?.isEnabled = hasPuppet
    }

    // MARK: Bone table

    func numberOfRows(in tableView: NSTableView) -> Int {
        guard let context = context(), let puppet = currentPuppet(context) else { return 0 }
        return puppet.bones.count
    }

    func tableView(
        _ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int
    ) -> NSView? {
        guard let context = context(), let puppet = currentPuppet(context),
              puppet.bones.indices.contains(row) else { return nil }
        let bone = puppet.bones[row]
        let depth = boneDepth(bone, in: puppet)
        let indent = String(repeating: "    ", count: depth)
        let branch = depth > 0 ? "└ " : ""
        let spring = bone.isSecondary ? " · spring" : ""
        let label = NSTextField(
            labelWithString: "\(indent)\(branch)\(bone.name) — \(bone.role.displayName)\(spring)")
        label.font = StudioTheme.bodyFont
        label.textColor = StudioTheme.textPrimary
        label.lineBreakMode = .byTruncatingTail
        label.toolTip = "\(bone.name) (\(bone.role.displayName))"
            + (bone.isSecondary ? ", secondary spring bone" : "")
        return label
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isUpdatingControls else { return }
        guard let context = context(), let puppet = currentPuppet(context) else { return }
        let row = boneTable.selectedRow
        selectedBoneID = puppet.bones.indices.contains(row) ? puppet.bones[row].id : nil
        endGesture()
        refresh()
    }

    /// Hierarchy depth of a bone, cycle-safe.
    private func boneDepth(_ bone: TwoDPuppetBone, in puppet: TwoDPuppet) -> Int {
        var depth = 0
        var seen: Set<UUID> = [bone.id]
        var parentID = bone.parentID
        while let id = parentID, !seen.contains(id), depth < 32 {
            seen.insert(id)
            depth += 1
            parentID = puppet.bone(id: id)?.parentID
        }
        return depth
    }

    // MARK: Edit plumbing

    /// Mutates the selected puppet inside a document copy and commits.
    /// Optionally rebakes the playhead frame so the canvas updates live.
    private func editPuppet(
        coalesce: Bool, rebakeCurrentFrame: Bool = true,
        _ mutate: (inout TwoDPuppet) -> Void
    ) {
        guard let context = context(), let puppet = currentPuppet(context) else { return }
        var document = context.document
        guard let index = document.puppets.firstIndex(where: { $0.id == puppet.id })
        else { return }
        mutate(&document.puppets[index])
        if rebakeCurrentFrame {
            _ = document.bakePuppet(
                id: puppet.id,
                fromFrame: context.currentFrame, toFrame: context.currentFrame, step: 1)
        }
        commit(document, context: context, coalesce: coalesce)
    }

    /// Mutates the selected bone inside the selected puppet.
    private func editBone(coalesce: Bool, _ mutate: (inout TwoDPuppetBone) -> Void) {
        guard let context = context(), let puppet = currentPuppet(context),
              let bone = selectedBone(puppet) else { return }
        editPuppet(coalesce: coalesce) { puppet in
            guard let index = puppet.bones.firstIndex(where: { $0.id == bone.id })
            else { return }
            mutate(&puppet.bones[index])
        }
    }

    /// Edits the pose at the playhead: keys the mutated pose at the
    /// current frame and bakes that frame so posing is visible live.
    private func editCurrentPose(
        coalesce: Bool, _ mutate: (inout TwoDPuppetPose) -> Void
    ) {
        guard let context = context(), let puppet = currentPuppet(context) else { return }
        var pose = puppet.pose(atFrame: context.currentFrame, onTwos: false)
        mutate(&pose)
        keyAndBake(pose, context: context, puppetID: puppet.id, coalesce: coalesce)
    }

    private func keyAndBake(
        _ pose: TwoDPuppetPose, context: Context, puppetID: UUID, coalesce: Bool
    ) {
        var document = context.document
        guard let index = document.puppets.firstIndex(where: { $0.id == puppetID })
        else { return }
        document.puppets[index].keyPose(
            pose, atFrame: context.currentFrame,
            interpolation: selectedInterpolation)
        _ = document.bakePuppet(
            id: puppetID,
            fromFrame: context.currentFrame, toFrame: context.currentFrame, step: 1)
        commit(document, context: context, coalesce: coalesce)
    }

    // MARK: Puppet actions

    @objc private func puppetChanged() {
        guard let context = context() else { return }
        let index = puppetPopup.indexOfSelectedItem
        guard context.document.puppets.indices.contains(index) else { return }
        selectedPuppetID = context.document.puppets[index].id
        selectedBoneID = nil
        selectedChainID = nil
        selectedPoseID = nil
        ikTargetChainID = nil
        endGesture()
        refresh()
    }

    @objc private func createPuppetFromLayers() {
        guard let context = context() else { return }
        var document = context.document
        let typed = newPuppetNameField.stringValue
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let name = typed.isEmpty
            ? "Puppet \(document.puppets.count + 1)" : typed
        guard let puppet = document.addPuppetFromLayers(name: name) else {
            setStatus("Could not create a puppet — this scene has no cutout or "
                + "drawing layers to build bones from.")
            return
        }
        selectedPuppetID = puppet.id
        selectedBoneID = puppet.bones.first?.id
        selectedChainID = puppet.ikChains.first?.id
        selectedPoseID = nil
        ikTargetChainID = nil
        newPuppetNameField.stringValue = ""
        commit(document, context: context, coalesce: false)
        setStatus("Created puppet “\(puppet.name)” with \(puppet.bones.count) bones "
            + "and \(puppet.ikChains.count) IK chains.")
        refresh()
    }

    @objc private func loadKaiSample() {
        guard let context = context() else { return }
        let document = TwoDPuppetSample.kaiDocument()
        selectedPuppetID = document.puppets.first?.id
        selectedBoneID = document.puppets.first?.bones.first?.id
        selectedChainID = document.puppets.first?.ikChains.first?.id
        selectedPoseID = document.puppets.first?.poses.first?.id
        ikTargetChainID = nil
        bakeFromField.stringValue = String(document.startFrame)
        bakeToField.stringValue = String(document.endFrame)
        commit(document, context: context, coalesce: false)
        setStatus("Loaded the Kai sample puppet scene (undo to get your scene back).")
        refresh()
    }

    // MARK: Bone actions

    @objc private func roleChanged() {
        let roles = TwoDPuppetPartRole.allCases
        let index = rolePopup.indexOfSelectedItem
        guard roles.indices.contains(index) else { return }
        let role = roles[index]
        editBone(coalesce: false) { $0.role = role }
        refresh()
    }

    @objc private func pivotFieldChanged() {
        guard let x = Float(pivotXField.stringValue),
              let y = Float(pivotYField.stringValue), x.isFinite, y.isFinite else {
            setStatus("Pivot must be two numbers in stage pixels.")
            refresh()
            return
        }
        editBone(coalesce: false) { $0.restPivot = TwoDPoint(x, y) }
        refresh()
    }

    @objc private func bendChanged() {
        bendValue.stringValue = String(format: "%.2f", bendSlider.doubleValue)
        let value = Float(bendSlider.doubleValue)
        editBone(coalesce: true) { $0.bendAmount = value }
    }

    @objc private func secondaryToggled() {
        let on = secondaryCheckbox.state == .on
        editBone(coalesce: false) { $0.isSecondary = on }
        refresh()
    }

    @objc private func stiffnessChanged() {
        stiffnessValue.stringValue = String(format: "%.2f", stiffnessSlider.doubleValue)
        let value = Float(stiffnessSlider.doubleValue)
        editBone(coalesce: true) { $0.springStiffness = value }
    }

    @objc private func dampingChanged() {
        dampingValue.stringValue = String(format: "%.2f", dampingSlider.doubleValue)
        let value = Float(dampingSlider.doubleValue)
        editBone(coalesce: true) { $0.springDamping = value }
    }

    // MARK: Pose actions

    @objc private func rotationChanged() {
        guard let context = context(), let puppet = currentPuppet(context),
              let bone = selectedBone(puppet) else { return }
        rotationValue.stringValue = String(format: "%.0f°", rotationSlider.doubleValue)
        let degrees = Float(rotationSlider.doubleValue)
        editCurrentPose(coalesce: true) { $0.setRotation(degrees, for: bone.id) }
    }

    @objc private func rootOffsetChanged() {
        rootXValue.stringValue = String(format: "%.0f", rootXSlider.doubleValue)
        rootYValue.stringValue = String(format: "%.0f", rootYSlider.doubleValue)
        let offset = TwoDPoint(Float(rootXSlider.doubleValue), Float(rootYSlider.doubleValue))
        editCurrentPose(coalesce: true) { $0.rootOffset = offset }
    }

    // MARK: IK actions

    @objc private func chainChanged() {
        guard let context = context(), let puppet = currentPuppet(context) else { return }
        let index = chainPopup.indexOfSelectedItem
        guard puppet.ikChains.indices.contains(index) else { return }
        selectedChainID = puppet.ikChains[index].id
        ikTargetChainID = nil
        endGesture()
        refresh()
    }

    @objc private func ikTargetChanged() {
        ikTargetXValue.stringValue = String(format: "%.0f", ikTargetXSlider.doubleValue)
        ikTargetYValue.stringValue = String(format: "%.0f", ikTargetYSlider.doubleValue)
    }

    @objc private func solveIK() {
        guard let context = context(), let puppet = currentPuppet(context),
              let chain = selectedChain(puppet) else { return }
        let target = TwoDPoint(
            Float(ikTargetXSlider.doubleValue), Float(ikTargetYSlider.doubleValue))
        let pose = puppet.solvingIK(
            chainID: chain.id, target: target,
            pose: puppet.pose(atFrame: context.currentFrame, onTwos: false))
        keyAndBake(pose, context: context, puppetID: puppet.id, coalesce: false)
        setStatus("Solved IK chain “\(chain.name)” to "
            + "(\(Int(target.x)), \(Int(target.y))) at frame \(context.currentFrame).")
        refresh()
    }

    @objc private func flipPole() {
        guard let context = context(), let puppet = currentPuppet(context),
              let chain = selectedChain(puppet) else { return }
        var document = context.document
        guard let puppetIndex = document.puppets.firstIndex(where: { $0.id == puppet.id }),
              let chainIndex = document.puppets[puppetIndex].ikChains
                .firstIndex(where: { $0.id == chain.id }) else { return }
        let pole = document.puppets[puppetIndex].ikChains[chainIndex].poleDirection
        document.puppets[puppetIndex].ikChains[chainIndex].poleDirection =
            pole == 0 ? 1 : -pole
        let flipped = document.puppets[puppetIndex]
        let target = TwoDPoint(
            Float(ikTargetXSlider.doubleValue), Float(ikTargetYSlider.doubleValue))
        let pose = flipped.solvingIK(
            chainID: chain.id, target: target,
            pose: flipped.pose(atFrame: context.currentFrame, onTwos: false))
        document.puppets[puppetIndex].keyPose(
            pose, atFrame: context.currentFrame,
            interpolation: selectedInterpolation)
        _ = document.bakePuppet(
            id: puppet.id,
            fromFrame: context.currentFrame, toFrame: context.currentFrame, step: 1)
        commit(document, context: context, coalesce: false)
        setStatus("Flipped the pole on “\(chain.name)” and re-solved IK.")
        refresh()
    }

    // MARK: Face actions

    @objc private func visemeChanged() {
        let index = visemePopup.indexOfSelectedItem
        guard Self.visemes.indices.contains(index) else { return }
        let viseme = Self.visemes[index]
        editCurrentPose(coalesce: false) { $0.mouthViseme = viseme }
        refresh()
    }

    @objc private func blinkToggled() {
        let on = blinkCheckbox.state == .on
        editCurrentPose(coalesce: false) { $0.blink = on }
        refresh()
    }

    @objc private func browChanged() {
        browValue.stringValue = String(format: "%.2f", browSlider.doubleValue)
        let value = Float(browSlider.doubleValue)
        editCurrentPose(coalesce: true) { $0.browRaise = value }
    }

    @objc private func headTurnChanged() {
        headTurnValue.stringValue = String(format: "%.2f", headTurnSlider.doubleValue)
        let value = Float(headTurnSlider.doubleValue)
        editCurrentPose(coalesce: true) { $0.headTurn = value }
    }

    // MARK: Pose library actions

    @objc private func poseChanged() {
        guard let context = context(), let puppet = currentPuppet(context) else { return }
        let index = posePopup.indexOfSelectedItem
        guard puppet.poses.indices.contains(index) else { return }
        selectedPoseID = puppet.poses[index].id
        endGesture()
        refresh()
    }

    @objc private func savePose() {
        guard let context = context(), let puppet = currentPuppet(context) else { return }
        let typed = poseNameField.stringValue
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let name = typed.isEmpty ? "Pose \(puppet.poses.count + 1)" : typed
        let pose = puppet.pose(atFrame: context.currentFrame, onTwos: false)
        editPuppet(coalesce: false, rebakeCurrentFrame: false) {
            $0.savePose(pose, named: name)
        }
        if let updated = self.context().flatMap({ currentPuppet($0) }) {
            selectedPoseID = updated.poses.last(where: { $0.name == name })?.id
                ?? updated.poses.last?.id
        }
        poseNameField.stringValue = ""
        setStatus("Saved pose “\(name)” to \(puppet.name)'s library.")
        refresh()
    }

    @objc private func applyPose() {
        guard let context = context(), let puppet = currentPuppet(context),
              let pose = selectedPose(puppet) else { return }
        keyAndBake(pose, context: context, puppetID: puppet.id, coalesce: false)
        setStatus("Applied pose “\(pose.name)” at frame \(context.currentFrame).")
        refresh()
    }

    @objc private func blendAmountChanged() {
        blendValue.stringValue = String(format: "%.0f%%", blendSlider.doubleValue * 100)
    }

    @objc private func blendPose() {
        guard let context = context(), let puppet = currentPuppet(context),
              let saved = selectedPose(puppet) else { return }
        let amount = Float(blendSlider.doubleValue)
        let current = puppet.pose(atFrame: context.currentFrame, onTwos: false)
        let blended = puppet.blendedPose(current, saved, amount: amount)
        keyAndBake(blended, context: context, puppetID: puppet.id, coalesce: false)
        setStatus("Blended \(Int(amount * 100))% toward pose “\(saved.name)” "
            + "at frame \(context.currentFrame).")
        refresh()
    }

    // MARK: Animation actions

    @objc private func interpolationChanged() {
        endGesture()
    }

    @objc private func keyPoseAtPlayhead() {
        guard let context = context(), let puppet = currentPuppet(context) else { return }
        let pose = puppet.pose(atFrame: context.currentFrame, onTwos: false)
        keyAndBake(pose, context: context, puppetID: puppet.id, coalesce: false)
        setStatus("Keyed \(puppet.name)'s pose at frame \(context.currentFrame) "
            + "(\(selectedInterpolation.displayName)).")
        refresh()
    }

    @objc private func generateWalk() { generateCycle(run: false) }
    @objc private func generateRun() { generateCycle(run: true) }

    private func generateCycle(run: Bool) {
        guard let context = context(), let puppet = currentPuppet(context) else { return }
        guard let typed = Int(walkFramesField.stringValue), typed > 0 else {
            setStatus("Cycle length must be a positive number of frames.")
            return
        }
        let frames = min(max(typed, 2), 480)
        let start = context.currentFrame
        var document = context.document
        guard let index = document.puppets.firstIndex(where: { $0.id == puppet.id })
        else { return }
        if run {
            document.puppets[index].generateWalk(
                startFrame: start, frames: frames, style: .run)
        } else {
            document.puppets[index].generateWalk(
                startFrame: start, frames: frames, style: .walk)
        }
        let end = start + frames
        _ = document.bakePuppet(id: puppet.id, fromFrame: start, toFrame: end, step: 1)
        commit(document, context: context, coalesce: false)
        setStatus("Generated a \(frames)-frame \(run ? "run" : "walk") cycle for "
            + "\(puppet.name) from frame \(start) to \(end) and baked it.")
        refresh()
    }

    @objc private func idleToggled() {
        let on = idleCheckbox.state == .on
        editPuppet(coalesce: false) { $0.idleEnabled = on }
        refresh()
    }

    @objc private func secondaryMotionToggled() {
        let on = secondaryMotionCheckbox.state == .on
        editPuppet(coalesce: false) { $0.secondaryEnabled = on }
        refresh()
    }

    // MARK: Bake actions

    @objc private func bakeStepChanged() {
        endGesture()
    }

    private func bakeRangeValues() -> (from: Int, to: Int, step: Int)? {
        guard let from = Int(bakeFromField.stringValue),
              let to = Int(bakeToField.stringValue) else {
            setStatus("Bake range needs whole-number From and To frames.")
            return nil
        }
        guard from <= to else {
            setStatus("Bake range is empty: From (\(from)) is after To (\(to)).")
            return nil
        }
        return (from, to, bakeStepPopup.indexOfSelectedItem == 1 ? 2 : 1)
    }

    @objc private func bakeRange() {
        guard let context = context(), let puppet = currentPuppet(context),
              let range = bakeRangeValues() else { return }
        var document = context.document
        guard document.bakePuppet(
            id: puppet.id, fromFrame: range.from, toFrame: range.to, step: range.step)
        else {
            setStatus("Bake failed — the puppet or its layers could not be found.")
            return
        }
        commit(document, context: context, coalesce: false)
        setStatus("Baked \(puppet.name) from frame \(range.from) to \(range.to) "
            + "on \(range.step == 2 ? "twos" : "ones").")
        refresh()
    }

    @objc private func convertToCels() {
        guard let context = context(), let puppet = currentPuppet(context),
              let range = bakeRangeValues() else { return }
        var document = context.document
        guard document.convertPuppetToCels(
            id: puppet.id, fromFrame: range.from, toFrame: range.to)
        else {
            setStatus("Convert failed — bake the range first, then convert it to cels.")
            return
        }
        commit(document, context: context, coalesce: false)
        setStatus("Converted \(puppet.name) frames \(range.from)–\(range.to) "
            + "to drawing cels.")
        refresh()
    }

    // MARK: Library actions

    @objc private func exportPuppet() {
        guard let context = context(), let puppet = currentPuppet(context) else { return }
        guard let data = context.document.puppetLibraryData(id: puppet.id) else {
            setStatus("Export failed — could not package puppet “\(puppet.name)”.")
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [
            UTType(filenameExtension: "toonpuppet") ?? .json, .json,
        ]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "\(puppet.name).toonpuppet"
        panel.message = "Export puppet “\(puppet.name)” to the library"
        panel.prompt = "Export"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try data.write(to: url, options: .atomic)
            setStatus("Exported puppet “\(puppet.name)” to \(url.lastPathComponent).")
        } catch {
            setStatus("Export failed: \(error.localizedDescription)")
        }
    }

    @objc private func importPuppet() {
        guard let context = context() else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [
            UTType(filenameExtension: "toonpuppet") ?? .json, .json,
        ]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "Import a puppet from the library"
        panel.prompt = "Import"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            setStatus("Import failed: \(error.localizedDescription)")
            return
        }
        var document = context.document
        guard document.importPuppetLibrary(data: data) else {
            setStatus("Import failed — \(url.lastPathComponent) is not a puppet library file.")
            return
        }
        if let imported = document.puppets.last {
            selectedPuppetID = imported.id
            selectedBoneID = imported.bones.first?.id
            selectedChainID = imported.ikChains.first?.id
            selectedPoseID = imported.poses.first?.id
            ikTargetChainID = nil
            setStatus("Imported puppet “\(imported.name)” from \(url.lastPathComponent).")
        }
        commit(document, context: context, coalesce: false)
        refresh()
    }

    // MARK: Commit + undo coalescing

    private func commit(
        _ newDocument: TwoDAnimationDocument, context: Context, coalesce: Bool
    ) {
        guard newDocument != context.document else { return }
        isApplyingOwnEdit = true
        defer { isApplyingOwnEdit = false }
        if coalesce {
            if gestureBase == nil {
                gestureBase = context.document
                applyDocument?(newDocument, context.document)
            } else {
                applyDocument?(newDocument, nil)
            }
            gestureTimer?.invalidate()
            gestureTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.endGesture() }
            }
        } else {
            endGesture()
            applyDocument?(newDocument, context.document)
        }
    }

    private func endGesture() {
        gestureTimer?.invalidate()
        gestureTimer = nil
        gestureBase = nil
    }
}
#endif
