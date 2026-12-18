import Foundation

/// One captured stop-motion pose for a rigged character: joint Euler rotations
/// (degrees) at a frame.
public struct PoseKeyframe: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var frame: Int
    public var interpolation: KeyInterpolation
    public var jointRotations: [Vec3]

    public init(
        id: UUID = UUID(),
        frame: Int,
        interpolation: KeyInterpolation = .constant,
        jointRotations: [Vec3]
    ) {
        self.id = id
        self.frame = frame
        self.interpolation = interpolation
        self.jointRotations = jointRotations
    }
}

/// A rigged character placed in the scene. The geometry and skeleton come
/// from a `.glb` file; this stores placement, the current joint pose and the
/// captured pose keyframes.
public struct RigCharacter: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    /// Which added `.glb` asset this character came from, or nil for the main
    /// scene file.
    public var assetID: UUID?
    /// Index into the merged base scene's `skeletons`.
    public var skeletonIndex: Int
    /// Mesh indices (in the merged base scene) deformed by the skeleton.
    public var meshIndices: [Int]
    public var position: Vec3
    /// Euler angles in degrees, applied X then Y then Z.
    public var rotationDegrees: Vec3
    public var scale: Vec3
    /// Current joint rotations relative to the rest pose, Euler degrees.
    public var jointRotations: [Vec3]
    /// Captured stop-motion poses. nil means no captured poses yet.
    public var poseKeyframes: [PoseKeyframe]?
    public var isVisible: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        assetID: UUID? = nil,
        skeletonIndex: Int,
        meshIndices: [Int],
        position: Vec3 = .zero,
        rotationDegrees: Vec3 = .zero,
        scale: Vec3 = .one,
        jointRotations: [Vec3] = [],
        poseKeyframes: [PoseKeyframe]? = nil,
        isVisible: Bool = true
    ) {
        self.id = id
        self.name = name
        self.assetID = assetID
        self.skeletonIndex = skeletonIndex
        self.meshIndices = meshIndices
        self.position = position
        self.rotationDegrees = rotationDegrees
        self.scale = scale
        self.jointRotations = jointRotations
        self.poseKeyframes = poseKeyframes
        self.isVisible = isVisible
    }

    public var worldMatrix: Mat4 {
        Mat4.translation(position)
            * Mat4.eulerRotation(degrees: rotationDegrees)
            * Mat4.scale(scale)
    }

    public var sortedPoseKeyframes: [PoseKeyframe] {
        (poseKeyframes ?? []).sorted { $0.frame < $1.frame }
    }

    /// Interpolated joint rotations at `frame`, or nil when there are no
    /// captured poses. Holds before the first pose and after the last pose.
    public func interpolatedPose(atFrame frame: Int) -> [Vec3]? {
        let keys = sortedPoseKeyframes
        guard let first = keys.first, let last = keys.last else { return nil }
        if frame <= first.frame { return first.jointRotations }
        if frame >= last.frame { return last.jointRotations }

        for index in 0..<(keys.count - 1) {
            let a = keys[index]
            let b = keys[index + 1]
            guard frame >= a.frame, frame <= b.frame else { continue }
            if b.frame == a.frame || frame == b.frame { return b.jointRotations }
            let t = Float(frame - a.frame) / Float(b.frame - a.frame)
            let curved: Float
            switch a.interpolation {
            case .constant: curved = 0
            case .linear: curved = t
            case .ease: curved = t * t * (3 - 2 * t)
            }
            let count = max(a.jointRotations.count, b.jointRotations.count)
            var result: [Vec3] = []
            result.reserveCapacity(count)
            for joint in 0..<count {
                let start = a.jointRotations.indices.contains(joint) ? a.jointRotations[joint] : .zero
                let end = b.jointRotations.indices.contains(joint) ? b.jointRotations[joint] : start
                result.append(start + (end - start) * curved)
            }
            return result
        }
        return last.jointRotations
    }
}

/// An extra `.glb` file added on top of the main scene (a prop or a rigged
/// character). Offsets record where its meshes, materials and skeletons live
/// in the merged base scene.
public struct SceneAsset: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var glbPath: String
    public var meshOffset: Int
    public var materialOffset: Int
    public var skeletonOffset: Int
    public var isCharacter: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        glbPath: String,
        meshOffset: Int,
        materialOffset: Int,
        skeletonOffset: Int,
        isCharacter: Bool
    ) {
        self.id = id
        self.name = name
        self.glbPath = glbPath
        self.meshOffset = meshOffset
        self.materialOffset = materialOffset
        self.skeletonOffset = skeletonOffset
        self.isCharacter = isCharacter
    }
}

/// The result of adding a `.glb` asset to a scene document.
public struct AddedSceneAsset: Equatable, Sendable {
    public var asset: SceneAsset
    public var objectIDs: [UUID]
    public var characterID: UUID?

    public init(asset: SceneAsset, objectIDs: [UUID], characterID: UUID?) {
        self.asset = asset
        self.objectIDs = objectIDs
        self.characterID = characterID
    }
}

public extension SceneDocument {
    var sceneCharacters: [RigCharacter] {
        get { characters ?? [] }
        set { characters = newValue.isEmpty ? nil : newValue }
    }

    var sceneAssets: [SceneAsset] {
        get { assets ?? [] }
        set { assets = newValue.isEmpty ? nil : newValue }
    }

    func characterIndex(_ id: UUID) -> Int? {
        characters?.firstIndex(where: { $0.id == id })
    }

    /// Adds a key for a character's current joint pose at `frame`, or replaces
    /// the pose that is already there.
    mutating func setCharacterPoseKey(
        characterID: UUID,
        frame: Int,
        jointRotations: [Vec3],
        interpolation: KeyInterpolation = .constant
    ) {
        guard let index = characterIndex(characterID) else { return }
        var keys = characters![index].poseKeyframes ?? []
        if let keyIndex = keys.firstIndex(where: { $0.frame == frame }) {
            keys[keyIndex].jointRotations = jointRotations
            keys[keyIndex].interpolation = interpolation
        } else {
            keys.append(
                PoseKeyframe(frame: frame, interpolation: interpolation, jointRotations: jointRotations)
            )
        }
        keys.sort { $0.frame < $1.frame }
        characters![index].poseKeyframes = keys
    }

    /// Captures the character's current joint rotations at `frame`.
    @discardableResult
    mutating func captureCharacterPose(
        characterID: UUID,
        frame: Int,
        interpolation: KeyInterpolation? = nil
    ) -> Bool {
        guard let index = characterIndex(characterID) else { return false }
        let rotations = characters![index].jointRotations
        let existing = characters![index].poseKeyframes?.first(where: { $0.frame == frame })?.interpolation
        setCharacterPoseKey(
            characterID: characterID,
            frame: frame,
            jointRotations: rotations,
            interpolation: interpolation ?? existing ?? .constant
        )
        return true
    }

    mutating func removeCharacterPoseKey(characterID: UUID, frame: Int) {
        guard let index = characterIndex(characterID) else { return }
        var keys = characters![index].poseKeyframes ?? []
        keys.removeAll { $0.frame == frame }
        characters![index].poseKeyframes = keys.isEmpty ? nil : keys
    }

    mutating func setCharacterJointRotation(
        characterID: UUID,
        jointIndex: Int,
        rotationDegrees: Vec3
    ) {
        guard let index = characterIndex(characterID), jointIndex >= 0 else { return }
        while characters![index].jointRotations.count <= jointIndex {
            characters![index].jointRotations.append(.zero)
        }
        characters![index].jointRotations[jointIndex] = rotationDegrees
    }

    /// Resolves an asset path from the scene file folder, then the current
    /// working directory.
    func resolveResourceURL(_ path: String, relativeTo sceneFileURL: URL?) -> URL {
        if path.hasPrefix("/") {
            return URL(fileURLWithPath: path)
        }
        let fileManager = FileManager.default
        if let sceneFileURL = sceneFileURL {
            let candidate = sceneFileURL.deletingLastPathComponent().appendingPathComponent(path)
            if fileManager.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        let cwdCandidate = URL(fileURLWithPath: fileManager.currentDirectoryPath)
            .appendingPathComponent(path)
        if fileManager.fileExists(atPath: cwdCandidate.path) {
            return cwdCandidate
        }
        if let resourceURL = Bundle.main.resourceURL {
            let bundleCandidate = resourceURL.appendingPathComponent(path)
            if fileManager.fileExists(atPath: bundleCandidate.path) {
                return bundleCandidate
            }
        }
        if let sceneFileURL = sceneFileURL {
            return sceneFileURL.deletingLastPathComponent().appendingPathComponent(path)
        }
        return URL(fileURLWithPath: path)
    }

    /// Loads the main `.glb` plus every added asset, merging meshes, materials
    /// indices and skeletons into one base scene.
    func loadBaseScene(relativeTo sceneFileURL: URL?) throws -> Scene {
        let mainURL = resolveGLBURL(relativeTo: sceneFileURL)
        var base = try GLBLoader.load(contentsOf: mainURL)
        if !materials.isEmpty {
            base.materials = materials
        }

        for asset in sceneAssets {
            let assetURL = resolveResourceURL(asset.glbPath, relativeTo: sceneFileURL)
            let extra = try GLBLoader.load(contentsOf: assetURL)
            let remapped = extra.meshes.map { mesh -> Mesh in
                var copy = mesh
                copy.primitives = mesh.primitives.map { primitive in
                    var remappedPrimitive = primitive
                    remappedPrimitive.materialIndex += asset.materialOffset
                    return remappedPrimitive
                }
                return copy
            }
            base.meshes.append(contentsOf: remapped)
            base.skeletons.append(contentsOf: extra.skeletons)
            expandBounds(&base.bounds, with: extra.bounds, offset: .zero)
        }
        return base
    }

    /// Adds a prop or rigged character from a loaded `.glb` scene, placed at
    /// `placement`. Updates `baseScene` with the new geometry and materials.
    mutating func addAsset(
        from extra: Scene,
        baseScene: inout Scene,
        name: String,
        glbPath: String,
        placement: Vec3
    ) -> AddedSceneAsset {
        let materialOffset = materials.count
        let meshOffset = baseScene.meshes.count
        let skeletonOffset = baseScene.skeletons.count

        materials.append(contentsOf: extra.materials)
        baseScene.materials.append(contentsOf: extra.materials)

        let remappedMeshes: [Mesh] = extra.meshes.map { mesh in
            var copy = mesh
            copy.primitives = mesh.primitives.map { primitive in
                var remappedPrimitive = primitive
                remappedPrimitive.materialIndex += materialOffset
                return remappedPrimitive
            }
            return copy
        }
        baseScene.meshes.append(contentsOf: remappedMeshes)
        baseScene.skeletons.append(contentsOf: extra.skeletons)
        expandBounds(&baseScene.bounds, with: extra.bounds, offset: placement)

        var skinnedBySkeleton: [Int: [MeshInstance]] = [:]
        var staticInstances: [MeshInstance] = []
        for instance in extra.instances {
            if let skinIndex = instance.skinIndex, skinIndex >= 0, skinIndex < extra.skeletons.count {
                skinnedBySkeleton[skinIndex, default: []].append(instance)
            } else {
                staticInstances.append(instance)
            }
        }

        let isCharacter = !skinnedBySkeleton.isEmpty
        let asset = SceneAsset(
            name: name,
            glbPath: glbPath,
            meshOffset: meshOffset,
            materialOffset: materialOffset,
            skeletonOffset: skeletonOffset,
            isCharacter: isCharacter
        )
        sceneAssets.append(asset)

        var addedObjectIDs: [UUID] = []
        var addedCharacterID: UUID?

        for (skinIndex, instances) in skinnedBySkeleton.sorted(by: { $0.key < $1.key }) {
            let skeleton = extra.skeletons[skinIndex]
            let meshIndices = Array(Set(instances.map { $0.meshIndex + meshOffset })).sorted()
            let characterName = instances.first?.name ?? name
            let character = RigCharacter(
                name: characterName,
                assetID: asset.id,
                skeletonIndex: skinIndex + skeletonOffset,
                meshIndices: meshIndices,
                position: placement,
                rotationDegrees: .zero,
                scale: .one,
                jointRotations: Array(repeating: .zero, count: skeleton.jointCount),
                poseKeyframes: nil,
                isVisible: true
            )
            sceneCharacters.append(character)
            if addedCharacterID == nil {
                addedCharacterID = character.id
            }
        }

        for instance in staticInstances {
            let trs = Mat4.decomposeTRS(instance.worldMatrix)
            let objectName = staticInstances.count > 1 ? "\(name) - \(instance.name)" : name
            let object = SceneObject(
                name: objectName,
                meshIndex: instance.meshIndex + meshOffset,
                position: placement + trs.position,
                rotationDegrees: trs.rotationDegrees,
                scale: trs.scale,
                isVisible: true
            )
            objects.append(object)
            addedObjectIDs.append(object.id)
        }

        return AddedSceneAsset(asset: asset, objectIDs: addedObjectIDs, characterID: addedCharacterID)
    }
}

private func expandBounds(_ bounds: inout AABB, with extra: AABB, offset: Vec3) {
    guard !extra.isEmpty else { return }
    let translation = Mat4.translation(offset)
    var expanded = AABB.empty
    for x in [extra.min.x, extra.max.x] {
        for y in [extra.min.y, extra.max.y] {
            for z in [extra.min.z, extra.max.z] {
                expanded.expand(translation.transformPoint(Vec3(x, y, z)))
            }
        }
    }
    if bounds.isEmpty {
        bounds = expanded
    } else {
        bounds = AABB(min: bounds.min.min(expanded.min), max: bounds.max.max(expanded.max))
    }
}

/// One `.glb` file found in a prop library folder.
public struct PropLibraryItem: Equatable, Sendable {
    public var name: String
    public var url: URL

    public init(name: String, url: URL) {
        self.name = name
        self.url = url
    }
}

/// Finds `.glb` models in the prop library folders.
public enum PropLibrary {
    /// The built-in library at `~/Developer/toon-renderer/library`, plus the
    /// folder next to the scene file.
    public static func defaultFolders(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        sceneURL: URL? = nil,
        resourceFolder: URL? = nil
    ) -> [URL] {
        var folders = [homeDirectory.appendingPathComponent("Developer/toon-renderer/library", isDirectory: true)]
        if let sceneURL = sceneURL {
            let sceneFolder = sceneURL.deletingLastPathComponent().standardizedFileURL
            if !folders.contains(where: { $0.standardizedFileURL.path == sceneFolder.path }) {
                folders.append(sceneFolder)
            }
        }
        if let resourceFolder = resourceFolder {
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: resourceFolder.path, isDirectory: &isDirectory),
               isDirectory.boolValue,
               !folders.contains(where: { $0.standardizedFileURL.path == resourceFolder.standardizedFileURL.path }) {
                folders.append(resourceFolder)
            }
        }
        return folders
    }

    /// Lists `.glb` files in the folders, sorted by name, without duplicates.
    public static func scan(folders: [URL]) -> [PropLibraryItem] {
        let fileManager = FileManager.default
        var seen = Set<String>()
        var items: [PropLibraryItem] = []
        for folder in folders {
            let folderURL = folder.standardizedFileURL
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: folderURL.path, isDirectory: &isDirectory),
                  isDirectory.boolValue,
                  let files = try? fileManager.contentsOfDirectory(
                      at: folderURL,
                      includingPropertiesForKeys: nil,
                      options: [.skipsHiddenFiles]
                  ) else { continue }
            for file in files where file.pathExtension.lowercased() == "glb" {
                let key = file.standardizedFileURL.path
                guard !seen.contains(key) else { continue }
                seen.insert(key)
                items.append(
                    PropLibraryItem(
                        name: file.deletingPathExtension().lastPathComponent,
                        url: file.standardizedFileURL
                    )
                )
            }
        }
        return items.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}
