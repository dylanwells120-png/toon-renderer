import Foundation

/// Errors from reading or writing a scene file.
public enum SceneDocumentError: Error, Equatable, LocalizedError, CustomStringConvertible {
    case unsupportedVersion(Int)
    case invalidDocument(String)
    case readFailed(String)
    case writeFailed(String)

    public var errorDescription: String? {
        description
    }

    public var description: String {
        switch self {
        case .unsupportedVersion(let version):
            return "scene file version \(version) is newer than this app supports (\(SceneDocument.currentVersion))"
        case .invalidDocument(let reason):
            return "invalid scene file: \(reason)"
        case .readFailed(let reason):
            return "could not read scene file: \(reason)"
        case .writeFailed(let reason):
            return "could not write scene file: \(reason)"
        }
    }
}

/// How a studio light shines.
public enum StudioLightKind: String, Codable, Sendable, CaseIterable {
    /// A sun-like light. The active key light drives the renderer's key light.
    case directional
    /// A light at a point in the scene. Saved now; point-light shading comes later.
    case point

    public var displayName: String {
        switch self {
        case .directional: return "Directional"
        case .point: return "Point"
        }
    }
}

/// A light in the scene editor.
public struct StudioLight: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var kind: StudioLightKind
    public var color: Vec3
    public var intensity: Float
    /// Where a point light sits.
    public var position: Vec3
    /// Unit vector that points from the scene toward a directional light.
    public var direction: Vec3
    public var enabled: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        kind: StudioLightKind = .directional,
        color: Vec3 = Vec3(1.0, 0.86, 0.68),
        intensity: Float = 1.15,
        position: Vec3 = Vec3(0, 2, 2),
        direction: Vec3 = Vec3(-0.45, 0.8, 0.55).normalized(),
        enabled: Bool = true
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.color = color
        self.intensity = intensity
        self.position = position
        self.direction = direction.normalized()
        self.enabled = enabled
    }
}

/// A camera in the scene editor. It looks down its local -Z axis.
public struct StudioCamera: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var position: Vec3
    /// Euler angles in degrees, applied X then Y then Z.
    public var rotationDegrees: Vec3
    public var yfovDegrees: Float
    public var znear: Float
    public var zfar: Float

    public init(
        id: UUID = UUID(),
        name: String,
        position: Vec3 = Vec3(0, 1.5, 5),
        rotationDegrees: Vec3 = .zero,
        yfovDegrees: Float = 40,
        znear: Float = 0.05,
        zfar: Float = 500
    ) {
        self.id = id
        self.name = name
        self.position = position
        self.rotationDegrees = rotationDegrees
        self.yfovDegrees = yfovDegrees
        self.znear = znear
        self.zfar = zfar
    }

    public var worldMatrix: Mat4 {
        Mat4.translation(position) * Mat4.eulerRotation(degrees: rotationDegrees)
    }

    public var cameraDescription: CameraDescription {
        CameraDescription(
            name: name,
            worldMatrix: worldMatrix,
            yfov: yfovDegrees * .pi / 180,
            znear: znear,
            zfar: zfar
        )
    }

    /// An orbiting camera that starts with this camera's view.
    public func orbitCamera(sceneCenter: Vec3) -> OrbitCamera {
        OrbitCamera.from(camera: cameraDescription, sceneCenter: sceneCenter)
    }

    /// Builds a camera that keeps the view of an `OrbitCamera`.
    public static func from(orbit: OrbitCamera, name: String) -> StudioCamera {
        let eye = orbit.position()
        let forward = (orbit.target - eye).normalized()
        let up = Vec3(0, 1, 0)
        let right = forward.cross(up).normalized()
        let trueUp = right.cross(forward)
        let rotationMatrix = Mat4(
            c0: SIMD4(right.x, right.y, right.z, 0),
            c1: SIMD4(trueUp.x, trueUp.y, trueUp.z, 0),
            c2: SIMD4(-forward.x, -forward.y, -forward.z, 0),
            c3: SIMD4(0, 0, 0, 1)
        )
        let rotation = Mat4.decomposeTRS(rotationMatrix).rotationDegrees
        return StudioCamera(
            name: name,
            position: eye,
            rotationDegrees: rotation,
            yfovDegrees: orbit.fovY * 180 / .pi,
            znear: orbit.znear,
            zfar: orbit.zfar
        )
    }

    /// Builds a studio camera from a camera loaded from a `.glb` file.
    public static func from(camera: CameraDescription) -> StudioCamera {
        let rotation = Mat4.decomposeTRS(camera.worldMatrix).rotationDegrees
        return StudioCamera(
            name: camera.name,
            position: camera.position,
            rotationDegrees: rotation,
            yfovDegrees: camera.yfov * 180 / .pi,
            znear: camera.znear,
            zfar: camera.zfar
        )
    }
}

/// A mesh instance in the editable scene: one object in the object list.
public struct SceneObject: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var meshIndex: Int
    public var position: Vec3
    /// Euler angles in degrees, applied X then Y then Z.
    public var rotationDegrees: Vec3
    public var scale: Vec3
    public var isVisible: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        meshIndex: Int,
        position: Vec3 = .zero,
        rotationDegrees: Vec3 = .zero,
        scale: Vec3 = .one,
        isVisible: Bool = true
    ) {
        self.id = id
        self.name = name
        self.meshIndex = meshIndex
        self.position = position
        self.rotationDegrees = rotationDegrees
        self.scale = scale
        self.isVisible = isVisible
    }

    /// Matrix that places the object: translate * rotateZ * rotateY * rotateX * scale.
    public var worldMatrix: Mat4 {
        Mat4.translation(position)
            * Mat4.eulerRotation(degrees: rotationDegrees)
            * Mat4.scale(scale)
    }
}

/// One editable scene: objects, materials, lights, cameras and look settings.
///
/// This is the file the scene editor saves and reopens. The geometry itself
/// comes from the `.glb` file named by `glbPath`; this document holds the
/// edits on top of it.
public struct SceneDocument: Codable, Equatable, Sendable {
    public static let currentVersion = 3

    public var version: Int
    public var name: String
    /// Source geometry file. Relative paths are resolved from the scene file,
    /// then from the current working directory.
    public var glbPath: String
    public var objects: [SceneObject]
    public var materials: [Material]
    public var lights: [StudioLight]
    public var cameras: [StudioCamera]
    public var activeCameraID: UUID?
    /// The directional light that drives the renderer's key light.
    public var keyLightID: UUID?
    public var style: RenderStyle
    public var clay: ClayStyle
    public var toon: ToonStyle
    public var fps: Double
    public var startFrame: Int
    public var endFrame: Int
    public var stepSize: Int
    public var stepOffset: Int
    public var animationEnabled: Bool
    public var dofEnabled: Bool
    public var fstop: Float
    public var width: Int
    public var height: Int
    /// Keyframe tracks for objects, cameras and lights. nil means no animation.
    public var tracks: [KeyframeTrack]? = nil
    /// Rigged characters imported from a `.glb` with a skeleton and skin weights.
    public var characters: [RigCharacter]? = nil
    /// Extra `.glb` files (props, characters) added on top of the main scene.
    public var assets: [SceneAsset]? = nil

    public init(
        version: Int = SceneDocument.currentVersion,
        name: String,
        glbPath: String,
        objects: [SceneObject] = [],
        materials: [Material] = [],
        lights: [StudioLight] = [],
        cameras: [StudioCamera] = [],
        activeCameraID: UUID? = nil,
        keyLightID: UUID? = nil,
        style: RenderStyle = .clay,
        clay: ClayStyle = ClayStyle(),
        toon: ToonStyle = ToonStyle(),
        fps: Double = 24,
        startFrame: Int = 0,
        endFrame: Int = 23,
        stepSize: Int = 2,
        stepOffset: Int = 0,
        animationEnabled: Bool = true,
        dofEnabled: Bool = true,
        fstop: Float = 2.8,
        width: Int = 1920,
        height: Int = 1080,
        tracks: [KeyframeTrack]? = nil,
        characters: [RigCharacter]? = nil,
        assets: [SceneAsset]? = nil
    ) {
        self.version = version
        self.name = name
        self.glbPath = glbPath
        self.objects = objects
        self.materials = materials
        self.lights = lights
        self.cameras = cameras
        self.activeCameraID = activeCameraID
        self.keyLightID = keyLightID
        self.style = style
        self.clay = clay
        self.toon = toon
        self.fps = fps
        self.startFrame = startFrame
        self.endFrame = endFrame
        self.stepSize = stepSize
        self.stepOffset = stepOffset
        self.animationEnabled = animationEnabled
        self.dofEnabled = dofEnabled
        self.fstop = fstop
        self.width = width
        self.height = height
        self.tracks = tracks
        self.characters = characters
        self.assets = assets
    }

    /// Makes an editable document from a scene loaded from a `.glb` file.
    public init(
        importing scene: Scene,
        name: String? = nil,
        glbPath: String,
        settings: RenderSettings = RenderSettings()
    ) {
        var objects: [SceneObject] = []
        var skinnedBySkeleton: [Int: [MeshInstance]] = [:]
        for instance in scene.instances {
            if let skinIndex = instance.skinIndex,
               skinIndex >= 0, skinIndex < scene.skeletons.count {
                skinnedBySkeleton[skinIndex, default: []].append(instance)
                continue
            }
            let trs = Mat4.decomposeTRS(instance.worldMatrix)
            objects.append(
                SceneObject(
                    name: instance.name,
                    meshIndex: instance.meshIndex,
                    position: trs.position,
                    rotationDegrees: trs.rotationDegrees,
                    scale: trs.scale,
                    isVisible: true
                )
            )
        }

        var importedCharacters: [RigCharacter] = []
        for (skeletonIndex, instances) in skinnedBySkeleton.sorted(by: { $0.key < $1.key }) {
            let skeleton = scene.skeletons[skeletonIndex]
            let meshIndices = Array(Set(instances.map(\.meshIndex))).sorted()
            let characterName = instances.first?.name ?? skeleton.name
            importedCharacters.append(
                RigCharacter(
                    name: characterName,
                    assetID: nil,
                    skeletonIndex: skeletonIndex,
                    meshIndices: meshIndices,
                    position: .zero,
                    rotationDegrees: .zero,
                    scale: .one,
                    jointRotations: Array(repeating: .zero, count: skeleton.jointCount),
                    poseKeyframes: nil,
                    isVisible: true
                )
            )
        }

        let keyLight = StudioLight(
            name: "Key Light",
            kind: .directional,
            color: settings.clay.keyColor,
            intensity: settings.clay.keyIntensity,
            direction: settings.clay.lightDirection
        )

        var cameras: [StudioCamera] = []
        var activeCameraID: UUID?
        if let camera = scene.camera {
            let studioCamera = StudioCamera.from(camera: camera)
            cameras.append(studioCamera)
            activeCameraID = studioCamera.id
        } else {
            let orbit = OrbitCamera.defaultView(for: scene.bounds)
            let studioCamera = StudioCamera.from(orbit: orbit, name: "Camera 1")
            cameras.append(studioCamera)
            activeCameraID = studioCamera.id
        }

        self.init(
            name: name ?? scene.name,
            glbPath: glbPath,
            objects: objects,
            materials: scene.materials,
            lights: [keyLight],
            cameras: cameras,
            activeCameraID: activeCameraID,
            keyLightID: keyLight.id,
            style: settings.mode,
            clay: settings.clay,
            toon: settings.toon,
            characters: importedCharacters.isEmpty ? nil : importedCharacters
        )
    }

    // MARK: - Lookups

    public var activeCamera: StudioCamera? {
        if let id = activeCameraID, let camera = cameras.first(where: { $0.id == id }) {
            return camera
        }
        return cameras.first
    }

    /// The directional light used as the key light. Falls back to the first
    /// enabled directional light, or nil when there is none.
    public var activeKeyLight: StudioLight? {
        if let id = keyLightID,
           let light = lights.first(where: { $0.id == id && $0.kind == .directional && $0.enabled }) {
            return light
        }
        return lights.first(where: { $0.kind == .directional && $0.enabled })
    }

    public var renderSettings: RenderSettings {
        var result = RenderSettings(mode: style, clay: clay, toon: toon)
        if let light = activeKeyLight {
            let direction = light.direction.normalized()
            if direction.lengthSquared > 1e-8 {
                result.clay.lightDirection = direction
                result.toon.lightDirection = direction
            }
            result.clay.keyColor = light.color
            result.clay.keyIntensity = light.intensity
        }
        return result
    }

    // MARK: - Editing helpers

    public mutating func addLight(name: String? = nil, kind: StudioLightKind = .directional) -> StudioLight {
        let number = lights.count + 1
        let baseDirection = activeKeyLight?.direction ?? clay.lightDirection.normalized()
        let light = StudioLight(
            name: name ?? (kind == .directional ? "Key Light \(number)" : "Point Light \(number)"),
            kind: kind,
            color: clay.keyColor,
            intensity: kind == .directional ? clay.keyIntensity : 1.0,
            position: Vec3(0, 2, 2),
            direction: baseDirection
        )
        lights.append(light)
        if kind == .directional {
            keyLightID = light.id
        }
        return light
    }

    public mutating func addCamera(name: String? = nil) -> StudioCamera {
        let number = cameras.count + 1
        let base = activeCamera
        let camera = StudioCamera(
            name: name ?? "Camera \(number)",
            position: (base?.position ?? Vec3(0, 1.5, 5)) + Vec3(0.35, 0.1, 0.35),
            rotationDegrees: base?.rotationDegrees ?? .zero,
            yfovDegrees: base?.yfovDegrees ?? 40,
            znear: base?.znear ?? 0.05,
            zfar: base?.zfar ?? 500
        )
        cameras.append(camera)
        activeCameraID = camera.id
        return camera
    }

    public mutating func selectActiveCamera(_ id: UUID) {
        guard cameras.contains(where: { $0.id == id }) else { return }
        activeCameraID = id
    }

    public mutating func selectKeyLight(_ id: UUID) {
        guard lights.contains(where: { $0.id == id && $0.kind == .directional }) else { return }
        keyLightID = id
    }

    // MARK: - Animation (keyframes)

    /// All keyframe tracks. Setting an empty list clears the timeline.
    public var animationTracks: [KeyframeTrack] {
        get { tracks ?? [] }
        set { tracks = newValue.isEmpty ? nil : newValue }
    }

    public func track(targetID: UUID, channel: AnimationChannel) -> KeyframeTrack? {
        animationTracks.first(where: { $0.targetID == targetID && $0.channel == channel })
    }

    public func hasKeyframes(targetID: UUID, channel: AnimationChannel) -> Bool {
        guard let track = track(targetID: targetID, channel: channel) else { return false }
        return !track.keyframes.isEmpty
    }

    public func hasAnyKeyframes(targetID: UUID) -> Bool {
        if animationTracks.contains(where: { $0.targetID == targetID && !$0.keyframes.isEmpty }) {
            return true
        }
        if let character = sceneCharacters.first(where: { $0.id == targetID }) {
            return !(character.poseKeyframes ?? []).isEmpty
        }
        return false
    }

    /// The channels that apply to a mesh object, camera or light.
    public func channels(forTarget targetID: UUID) -> [AnimationChannel] {
        if objects.contains(where: { $0.id == targetID }) {
            return [.position, .rotation, .scale]
        }
        if cameras.contains(where: { $0.id == targetID }) {
            return [.position, .rotation, .fov]
        }
        if lights.contains(where: { $0.id == targetID }) {
            return [.color, .intensity]
        }
        return []
    }

    /// Current value of an animated property in this document (scalars use x).
    public func animationValue(targetID: UUID, channel: AnimationChannel) -> Vec3? {
        if let index = objects.firstIndex(where: { $0.id == targetID }) {
            switch channel {
            case .position: return objects[index].position
            case .rotation: return objects[index].rotationDegrees
            case .scale: return objects[index].scale
            default: return nil
            }
        }
        if let index = cameras.firstIndex(where: { $0.id == targetID }) {
            switch channel {
            case .position: return cameras[index].position
            case .rotation: return cameras[index].rotationDegrees
            case .fov: return Vec3(cameras[index].yfovDegrees, 0, 0)
            default: return nil
            }
        }
        if let index = lights.firstIndex(where: { $0.id == targetID }) {
            switch channel {
            case .color: return lights[index].color
            case .intensity: return Vec3(lights[index].intensity, 0, 0)
            default: return nil
            }
        }
        return nil
    }

    /// Writes a value to the animated property in this document.
    public mutating func setAnimationValue(_ value: Vec3, targetID: UUID, channel: AnimationChannel) {
        if let index = objects.firstIndex(where: { $0.id == targetID }) {
            switch channel {
            case .position: objects[index].position = value
            case .rotation: objects[index].rotationDegrees = value
            case .scale: objects[index].scale = value
            default: break
            }
            return
        }
        if let index = cameras.firstIndex(where: { $0.id == targetID }) {
            switch channel {
            case .position: cameras[index].position = value
            case .rotation: cameras[index].rotationDegrees = value
            case .fov: cameras[index].yfovDegrees = value.x
            default: break
            }
            return
        }
        if let index = lights.firstIndex(where: { $0.id == targetID }) {
            switch channel {
            case .color: lights[index].color = value
            case .intensity: lights[index].intensity = value.x
            default: break
            }
        }
    }

    /// Adds a key at `frame`, or replaces the value and interpolation of the
    /// key that is already there.
    public mutating func setKeyframe(
        targetID: UUID,
        channel: AnimationChannel,
        frame: Int,
        value: Vec3,
        interpolation: KeyInterpolation = .ease
    ) {
        var all = animationTracks
        if let trackIndex = all.firstIndex(where: { $0.targetID == targetID && $0.channel == channel }) {
            var track = all[trackIndex]
            if let keyIndex = track.keyframes.firstIndex(where: { $0.frame == frame }) {
                track.keyframes[keyIndex].value = value
                track.keyframes[keyIndex].interpolation = interpolation
            } else {
                track.keyframes.append(Keyframe(frame: frame, interpolation: interpolation, value: value))
            }
            track.keyframes.sort { $0.frame < $1.frame }
            all[trackIndex] = track
        } else {
            all.append(
                KeyframeTrack(
                    targetID: targetID,
                    channel: channel,
                    keyframes: [Keyframe(frame: frame, interpolation: interpolation, value: value)]
                )
            )
        }
        animationTracks = all
    }

    public func interpolation(targetID: UUID, channel: AnimationChannel, frame: Int) -> KeyInterpolation? {
        track(targetID: targetID, channel: channel)?.keyframes.first(where: { $0.frame == frame })?.interpolation
    }

    /// Removes the key at `frame` for one channel. Empty tracks are dropped.
    public mutating func removeKeyframe(targetID: UUID, channel: AnimationChannel, frame: Int) {
        var all = animationTracks
        guard let trackIndex = all.firstIndex(where: { $0.targetID == targetID && $0.channel == channel }) else { return }
        all[trackIndex].keyframes.removeAll { $0.frame == frame }
        if all[trackIndex].keyframes.isEmpty {
            all.remove(at: trackIndex)
        }
        animationTracks = all
    }

    /// Removes the keys at `frame` for every channel of one target.
    public mutating func removeKeyframes(targetID: UUID, frame: Int) {
        var all = animationTracks
        for index in all.indices where all[index].targetID == targetID {
            all[index].keyframes.removeAll { $0.frame == frame }
        }
        all.removeAll { $0.keyframes.isEmpty }
        animationTracks = all
        removeCharacterPoseKey(characterID: targetID, frame: frame)
    }

    public mutating func removeAllKeyframes(targetID: UUID) {
        var all = animationTracks
        all.removeAll { $0.targetID == targetID }
        animationTracks = all
    }

    public mutating func clearTimeline() {
        tracks = nil
        if characters != nil {
            for index in characters!.indices {
                characters![index].poseKeyframes = nil
            }
        }
    }

    /// Changes the interpolation of keys at `frame`. Pass nil to change all
    /// targets, or a target id to change only that item.
    public mutating func setInterpolationForKeys(
        targetID: UUID? = nil,
        frame: Int,
        interpolation: KeyInterpolation
    ) {
        var all = animationTracks
        for trackIndex in all.indices {
            if let targetID = targetID, all[trackIndex].targetID != targetID { continue }
            for keyIndex in all[trackIndex].keyframes.indices
            where all[trackIndex].keyframes[keyIndex].frame == frame {
                all[trackIndex].keyframes[keyIndex].interpolation = interpolation
            }
        }
        animationTracks = all
        if characters != nil {
            for characterIndex in characters!.indices {
                if let targetID = targetID, characters![characterIndex].id != targetID { continue }
                if let keys = characters![characterIndex].poseKeyframes {
                    for keyIndex in keys.indices where keys[keyIndex].frame == frame {
                        characters![characterIndex].poseKeyframes![keyIndex].interpolation = interpolation
                    }
                }
            }
        }
    }

    /// Key frames of one target (all channels), or of every target when nil.
    public func allKeyframeFrames(targetID: UUID? = nil) -> [Int] {
        var frames = Set<Int>()
        for track in animationTracks {
            if let targetID = targetID, track.targetID != targetID { continue }
            for key in track.keyframes {
                frames.insert(key.frame)
            }
        }
        for character in sceneCharacters {
            if let targetID = targetID, character.id != targetID { continue }
            for key in character.poseKeyframes ?? [] {
                frames.insert(key.frame)
            }
        }
        return frames.sorted()
    }

    /// Copy of this document with every keyframed property evaluated at `frame`.
    public func evaluated(atFrame frame: Int) -> SceneDocument {
        var copy = self
        copy.applyKeyframes(atFrame: frame)
        return copy
    }

    /// Writes the keyframed values at `frame` into the document's objects,
    /// cameras, lights and characters. Channels without keys are left alone.
    public mutating func applyKeyframes(atFrame frame: Int) {
        for track in animationTracks {
            guard let value = track.value(atFrame: frame) else { continue }
            setAnimationValue(value, targetID: track.targetID, channel: track.channel)
        }
        if characters != nil {
            for index in characters!.indices {
                if let pose = characters![index].interpolatedPose(atFrame: frame) {
                    characters![index].jointRotations = pose
                }
            }
        }
    }

    /// Applies edits made in the editor. When a channel already has keyframes,
    /// the new value is written as a key at `frame`; otherwise it stays a
    /// plain property change.
    public func applyingEdits(
        from previous: SceneDocument,
        atFrame frame: Int,
        interpolation defaultInterpolation: KeyInterpolation = .ease
    ) -> SceneDocument {
        var result = self

        for object in objects {
            guard let old = previous.objects.first(where: { $0.id == object.id }) else { continue }
            if object.position != old.position, result.hasKeyframes(targetID: object.id, channel: .position) {
                let interp = result.interpolation(targetID: object.id, channel: .position, frame: frame) ?? defaultInterpolation
                result.setKeyframe(targetID: object.id, channel: .position, frame: frame, value: object.position, interpolation: interp)
            }
            if object.rotationDegrees != old.rotationDegrees, result.hasKeyframes(targetID: object.id, channel: .rotation) {
                let interp = result.interpolation(targetID: object.id, channel: .rotation, frame: frame) ?? defaultInterpolation
                result.setKeyframe(targetID: object.id, channel: .rotation, frame: frame, value: object.rotationDegrees, interpolation: interp)
            }
            if object.scale != old.scale, result.hasKeyframes(targetID: object.id, channel: .scale) {
                let interp = result.interpolation(targetID: object.id, channel: .scale, frame: frame) ?? defaultInterpolation
                result.setKeyframe(targetID: object.id, channel: .scale, frame: frame, value: object.scale, interpolation: interp)
            }
        }

        for camera in cameras {
            guard let old = previous.cameras.first(where: { $0.id == camera.id }) else { continue }
            if camera.position != old.position, result.hasKeyframes(targetID: camera.id, channel: .position) {
                let interp = result.interpolation(targetID: camera.id, channel: .position, frame: frame) ?? defaultInterpolation
                result.setKeyframe(targetID: camera.id, channel: .position, frame: frame, value: camera.position, interpolation: interp)
            }
            if camera.rotationDegrees != old.rotationDegrees, result.hasKeyframes(targetID: camera.id, channel: .rotation) {
                let interp = result.interpolation(targetID: camera.id, channel: .rotation, frame: frame) ?? defaultInterpolation
                result.setKeyframe(targetID: camera.id, channel: .rotation, frame: frame, value: camera.rotationDegrees, interpolation: interp)
            }
            if camera.yfovDegrees != old.yfovDegrees, result.hasKeyframes(targetID: camera.id, channel: .fov) {
                let interp = result.interpolation(targetID: camera.id, channel: .fov, frame: frame) ?? defaultInterpolation
                result.setKeyframe(targetID: camera.id, channel: .fov, frame: frame, value: Vec3(camera.yfovDegrees, 0, 0), interpolation: interp)
            }
        }

        for light in lights {
            guard let old = previous.lights.first(where: { $0.id == light.id }) else { continue }
            if light.color != old.color, result.hasKeyframes(targetID: light.id, channel: .color) {
                let interp = result.interpolation(targetID: light.id, channel: .color, frame: frame) ?? defaultInterpolation
                result.setKeyframe(targetID: light.id, channel: .color, frame: frame, value: light.color, interpolation: interp)
            }
            if light.intensity != old.intensity, result.hasKeyframes(targetID: light.id, channel: .intensity) {
                let interp = result.interpolation(targetID: light.id, channel: .intensity, frame: frame) ?? defaultInterpolation
                result.setKeyframe(targetID: light.id, channel: .intensity, frame: frame, value: Vec3(light.intensity, 0, 0), interpolation: interp)
            }
        }

        return result
    }

    // MARK: - Scene building

    /// Builds the renderable scene from this document and the GLB geometry,
    /// with keyframes evaluated at `frame`.
    public func makeScene(base: Scene, atFrame frame: Int) -> Scene {
        evaluated(atFrame: frame).makeScene(base: base)
    }

    /// Builds the renderable scene from this document and the GLB geometry.
    /// Skinned characters are deformed on the CPU and appended as extra meshes.
    public func makeScene(base: Scene) -> Scene {
        var instances: [MeshInstance] = []
        instances.reserveCapacity(objects.count)
        for object in objects {
            guard object.isVisible, object.meshIndex >= 0, object.meshIndex < base.meshes.count else { continue }
            instances.append(
                MeshInstance(
                    name: object.name,
                    meshIndex: object.meshIndex,
                    worldMatrix: object.worldMatrix
                )
            )
        }
        var renderMeshes = base.meshes
        for character in sceneCharacters where character.isVisible {
            guard character.skeletonIndex >= 0, character.skeletonIndex < base.skeletons.count else { continue }
            let skeleton = base.skeletons[character.skeletonIndex]
            for meshIndex in character.meshIndices {
                guard meshIndex >= 0, meshIndex < base.meshes.count else { continue }
                let deformed = Skinning.deformedMesh(
                    base.meshes[meshIndex],
                    skeleton: skeleton,
                    jointRotations: character.jointRotations
                )
                renderMeshes.append(deformed)
                instances.append(
                    MeshInstance(
                        name: character.name,
                        meshIndex: renderMeshes.count - 1,
                        worldMatrix: character.worldMatrix
                    )
                )
            }
        }
        return Scene(
            name: name,
            materials: materials.isEmpty ? base.materials : materials,
            meshes: renderMeshes,
            instances: instances,
            camera: activeCamera?.cameraDescription,
            bounds: base.bounds,
            skeletons: base.skeletons
        )
    }

    // MARK: - Files

    /// Finds the `.glb` file on disk. Relative paths try the folder of the
    /// scene file first, then the current working directory.
    public func resolveGLBURL(relativeTo sceneFileURL: URL?) -> URL {
        if glbPath.hasPrefix("/") {
            return URL(fileURLWithPath: glbPath)
        }
        let fileManager = FileManager.default
        if let sceneFileURL = sceneFileURL {
            let candidate = sceneFileURL.deletingLastPathComponent().appendingPathComponent(glbPath)
            if fileManager.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        let cwdCandidate = URL(fileURLWithPath: fileManager.currentDirectoryPath)
            .appendingPathComponent(glbPath)
        if fileManager.fileExists(atPath: cwdCandidate.path) {
            return cwdCandidate
        }
        if let sceneFileURL = sceneFileURL {
            return sceneFileURL.deletingLastPathComponent().appendingPathComponent(glbPath)
        }
        return URL(fileURLWithPath: glbPath)
    }

    public func save(to url: URL) throws {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            let data = try encoder.encode(self)
            let directory = url.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch {
            throw SceneDocumentError.writeFailed(error.localizedDescription)
        }
    }

    public static func load(from url: URL) throws -> SceneDocument {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw SceneDocumentError.readFailed(error.localizedDescription)
        }
        return try decode(data)
    }

    public static func decode(_ data: Data) throws -> SceneDocument {
        let document: SceneDocument
        do {
            document = try JSONDecoder().decode(SceneDocument.self, from: data)
        } catch {
            throw SceneDocumentError.invalidDocument(String(describing: error))
        }
        guard document.version >= 1 else {
            throw SceneDocumentError.invalidDocument("version must be at least 1")
        }
        guard document.version <= SceneDocument.currentVersion else {
            throw SceneDocumentError.unsupportedVersion(document.version)
        }
        guard document.fps > 0, document.fps.isFinite else {
            throw SceneDocumentError.invalidDocument("fps must be a positive number")
        }
        guard document.endFrame >= document.startFrame else {
            throw SceneDocumentError.invalidDocument("endFrame must be >= startFrame")
        }
        guard document.width >= 1, document.height >= 1 else {
            throw SceneDocumentError.invalidDocument("width and height must be at least 1")
        }
        return document
    }
}

// MARK: - Transform math

extension Mat4 {
    /// Rotation from Euler angles in degrees, applied X, then Y, then Z.
    public static func eulerRotation(degrees: Vec3) -> Mat4 {
        let radians = Vec3(
            degrees.x * .pi / 180,
            degrees.y * .pi / 180,
            degrees.z * .pi / 180
        )
        return rotationZ(radians.z) * rotationY(radians.y) * rotationX(radians.x)
    }

    /// Splits a transform matrix into position, Euler rotation in degrees and scale.
    public static func decomposeTRS(
        _ matrix: Mat4
    ) -> (position: Vec3, rotationDegrees: Vec3, scale: Vec3) {
        let position = matrix.translation
        let col0 = Vec3(matrix.c0.x, matrix.c0.y, matrix.c0.z)
        let col1 = Vec3(matrix.c1.x, matrix.c1.y, matrix.c1.z)
        let col2 = Vec3(matrix.c2.x, matrix.c2.y, matrix.c2.z)

        var sx = col0.length
        var sy = col1.length
        var sz = col2.length
        if sx < 1e-6 { sx = 1 }
        if sy < 1e-6 { sy = 1 }
        if sz < 1e-6 { sz = 1 }

        let m00 = col0.x / sx, m10 = col0.y / sx, m20 = col0.z / sx
        let m11 = col1.y / sy, m21 = col1.z / sy
        let m12 = col2.y / sz, m22 = col2.z / sz

        let clamped = min(max(-m20, -1), 1)
        let y = asin(clamped)
        var x: Float
        var z: Float
        if abs(m20) < 0.999999 {
            x = atan2(m21, m22)
            z = atan2(m10, m00)
        } else {
            // Gimbal lock: pick z = 0 and solve x from the remaining entries.
            x = atan2(-m12, m11)
            z = 0
        }

        let toDegrees = Float(180 / Double.pi)
        // Keep negative zero out of saved files.
        func clean(_ value: Float) -> Float {
            abs(value) < 1e-5 ? 0 : value
        }
        return (
            position: position,
            rotationDegrees: Vec3(clean(x * toDegrees), clean(y * toDegrees), clean(z * toDegrees)),
            scale: Vec3(sx, sy, sz)
        )
    }
}
