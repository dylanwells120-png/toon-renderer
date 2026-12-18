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

public struct RigBone: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var parentIndex: Int?
    public var restTranslation: Vec3
    public var restRotationDegrees: Vec3
    public var restScale: Vec3

    public init(
        id: UUID = UUID(),
        name: String,
        parentIndex: Int? = nil,
        restTranslation: Vec3 = .zero,
        restRotationDegrees: Vec3 = .zero,
        restScale: Vec3 = .one
    ) {
        self.id = id
        self.name = name
        self.parentIndex = parentIndex
        self.restTranslation = restTranslation
        self.restRotationDegrees = restRotationDegrees
        self.restScale = restScale
    }

    public var restLocalMatrix: Mat4 {
        Mat4.translation(restTranslation)
            * Mat4.eulerRotation(degrees: restRotationDegrees)
            * Mat4.scale(restScale)
    }
}

public enum RigDefinitionError: Error, Equatable, LocalizedError {
    case meshHasNoVertices
    case invalidMeshData
    case invalidBoneHierarchy
    case tooManyBones
    case invalidWeightData

    public var errorDescription: String? {
        switch self {
        case .meshHasNoVertices:
            "The mesh has no vertices to bind."
        case .invalidMeshData:
            "The mesh contains non-finite vertex positions."
        case .invalidBoneHierarchy:
            "The rig has an invalid or cyclic bone hierarchy."
        case .tooManyBones:
            "The rig exceeds the maximum supported joint count."
        case .invalidWeightData:
            "The rig's skin weights do not match the mesh."
        }
    }
}

/// Editable rig data attached to a static scene object.
public struct RigDefinition: Codable, Equatable, Sendable {
    public var name: String
    public var bones: [RigBone]
    /// One influence array per mesh primitive, aligned with its vertex array.
    public var influencesByPrimitive: [[SkinInfluence]]
    public var jointRotations: [Vec3]
    public var poseKeyframes: [PoseKeyframe]?

    public init(
        name: String,
        bones: [RigBone],
        influencesByPrimitive: [[SkinInfluence]] = [],
        jointRotations: [Vec3]? = nil,
        poseKeyframes: [PoseKeyframe]? = nil
    ) {
        self.name = name
        self.bones = bones
        self.influencesByPrimitive = influencesByPrimitive
        self.jointRotations = jointRotations ?? Array(repeating: .zero, count: bones.count)
        self.poseKeyframes = poseKeyframes
    }

    public var skeleton: Skeleton {
        let restMatrices = bones.map(\.restLocalMatrix)
        let unbound = Skeleton(
            name: name,
            jointNames: bones.map(\.name),
            parentIndices: bones.map(\.parentIndex),
            restLocalMatrices: restMatrices,
            inverseBindMatrices: Array(repeating: .identity, count: bones.count)
        )
        return Skeleton(
            name: name,
            jointNames: unbound.jointNames,
            parentIndices: unbound.parentIndices,
            restLocalMatrices: restMatrices,
            inverseBindMatrices: unbound.restWorldMatrices().map { $0.inverted() ?? .identity }
        )
    }

    public static func automaticRig(for mesh: Mesh, name: String) throws -> RigDefinition {
        var bounds = AABB.empty
        for primitive in mesh.primitives {
            for position in primitive.positions {
                guard position.x.isFinite, position.y.isFinite, position.z.isFinite else {
                    throw RigDefinitionError.invalidMeshData
                }
                bounds.expand(position)
            }
        }
        guard !bounds.isEmpty else { throw RigDefinitionError.meshHasNoVertices }

        let size = bounds.size
        let axis = size.x >= size.y && size.x >= size.z ? 0 : (size.y >= size.z ? 1 : 2)
        var rootPosition = bounds.center
        var tipPosition = bounds.center
        switch axis {
        case 0:
            rootPosition.x = bounds.min.x
            tipPosition.x = bounds.max.x
        case 1:
            rootPosition.y = bounds.min.y
            tipPosition.y = bounds.max.y
        default:
            rootPosition.z = bounds.min.z
            tipPosition.z = bounds.max.z
        }
        if (tipPosition - rootPosition).lengthSquared < 1e-8 {
            switch axis {
            case 0: tipPosition.x += 0.1
            case 1: tipPosition.y += 0.1
            default: tipPosition.z += 0.1
            }
        }

        var rig = RigDefinition(
            name: name,
            bones: [
                RigBone(name: "Root", restTranslation: rootPosition),
                RigBone(
                    name: "Bone",
                    parentIndex: 0,
                    restTranslation: tipPosition - rootPosition
                ),
            ]
        )
        try rig.rebindWeights(to: mesh)
        return rig
    }

    @discardableResult
    public mutating func addChildBone(to parentIndex: Int, name: String? = nil) -> Int? {
        guard bones.indices.contains(parentIndex), bones.count < Int(UInt16.max) else { return nil }
        let childName = name ?? "Bone \(bones.count)"
        bones.append(
            RigBone(
                name: childName,
                parentIndex: parentIndex,
                restTranslation: Vec3(0, 0.25, 0)
            )
        )
        jointRotations.append(.zero)
        influencesByPrimitive = []
        return bones.count - 1
    }

    @discardableResult
    public mutating func removeLeafBone(at index: Int) -> Bool {
        guard bones.indices.contains(index),
              bones.count > 1,
              !bones.contains(where: { $0.parentIndex == index }) else {
            return false
        }
        bones.remove(at: index)
        for boneIndex in bones.indices {
            if let parent = bones[boneIndex].parentIndex, parent > index {
                bones[boneIndex].parentIndex = parent - 1
            }
        }
        if jointRotations.indices.contains(index) {
            jointRotations.remove(at: index)
        }
        if var keys = poseKeyframes {
            for poseIndex in keys.indices where keys[poseIndex].jointRotations.indices.contains(index) {
                keys[poseIndex].jointRotations.remove(at: index)
            }
            poseKeyframes = keys
        }
        influencesByPrimitive = []
        return true
    }

    public mutating func renameBone(at index: Int, to name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard bones.indices.contains(index), !trimmed.isEmpty else { return false }
        bones[index].name = trimmed
        return true
    }

    public mutating func setParent(of index: Int, to parentIndex: Int?) -> Bool {
        guard bones.indices.contains(index),
              parentIndex.map({ bones.indices.contains($0) && $0 != index }) ?? true else {
            return false
        }
        var ancestor = parentIndex
        while let current = ancestor {
            guard current != index else { return false }
            ancestor = bones[current].parentIndex
        }
        let oldWorld = skeleton.restWorldMatrices()[index]
        let newLocal: Mat4
        if let parentIndex {
            guard let inverseParent = skeleton.restWorldMatrices()[parentIndex].inverted() else {
                return false
            }
            newLocal = inverseParent * oldWorld
        } else {
            newLocal = oldWorld
        }
        let transform = Mat4.decomposeTRS(newLocal)
        bones[index].parentIndex = parentIndex
        bones[index].restTranslation = transform.position
        bones[index].restRotationDegrees = transform.rotationDegrees
        bones[index].restScale = transform.scale
        influencesByPrimitive = []
        return true
    }

    public mutating func rebindWeights(to mesh: Mesh) throws {
        guard !bones.isEmpty, bones.count <= Int(UInt16.max),
              validHierarchy else {
            throw bones.count > Int(UInt16.max)
                ? RigDefinitionError.tooManyBones
                : RigDefinitionError.invalidBoneHierarchy
        }
        guard mesh.primitives.contains(where: { !$0.positions.isEmpty }) else {
            throw RigDefinitionError.meshHasNoVertices
        }
        guard mesh.primitives.allSatisfy({ primitive in
            primitive.positions.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }
        }) else {
            throw RigDefinitionError.invalidMeshData
        }

        let matrices = skeleton.restWorldMatrices()
        let points = matrices.map(\.translation)
        var influences: [[SkinInfluence]] = []
        influences.reserveCapacity(mesh.primitives.count)
        for primitive in mesh.primitives {
            influences.append(primitive.positions.map { vertex in
                let distances = bones.indices.map { index -> Float in
                    if let parent = bones[index].parentIndex, points.indices.contains(parent) {
                        return Self.distanceSquared(vertex, points[parent], points[index])
                    }
                    return (vertex - points[index]).lengthSquared
                }
                let nearest = distances.indices.sorted { distances[$0] < distances[$1] }.prefix(4)
                var ids = SIMD4<UInt16>(repeating: 0)
                var values = [Float](repeating: 0, count: 4)
                if let exact = nearest.first, distances[exact] < 1e-8 {
                    ids[0] = UInt16(exact)
                    values[0] = 1
                } else {
                    let raw = nearest.map { 1 / max(distances[$0], 1e-8) }
                    let total = raw.reduce(0, +)
                    for (slot, joint) in nearest.enumerated() {
                        ids[slot] = UInt16(joint)
                        values[slot] = raw[slot] / total
                    }
                }
                return SkinInfluence(
                    joints: ids,
                    weights: Vec4(values[0], values[1], values[2], values[3])
                )
            })
        }
        influencesByPrimitive = influences
        if jointRotations.count != bones.count {
            jointRotations = Array(jointRotations.prefix(bones.count))
            if jointRotations.count < bones.count {
                jointRotations.append(contentsOf: repeatElement(.zero, count: bones.count - jointRotations.count))
            }
        }
    }

    public var validHierarchy: Bool {
        guard bones.indices.allSatisfy({ index in
            guard let parent = bones[index].parentIndex else { return true }
            return bones.indices.contains(parent) && parent != index
        }) else { return false }
        for index in bones.indices {
            var ancestor = bones[index].parentIndex
            var visited = Set<Int>([index])
            while let current = ancestor {
                guard visited.insert(current).inserted else { return false }
                ancestor = bones[current].parentIndex
            }
        }
        return true
    }

    public func interpolatedPose(atFrame frame: Int) -> [Vec3]? {
        let keys = (poseKeyframes ?? []).sorted { $0.frame < $1.frame }
        guard let first = keys.first, let last = keys.last else { return nil }
        if frame <= first.frame { return first.jointRotations }
        if frame >= last.frame { return last.jointRotations }
        for index in 0..<(keys.count - 1) {
            let a = keys[index]
            let b = keys[index + 1]
            guard frame >= a.frame, frame <= b.frame else { continue }
            let t = Float(frame - a.frame) / Float(b.frame - a.frame)
            let blend: Float
            switch a.interpolation {
            case .constant: blend = 0
            case .linear: blend = t
            case .ease: blend = t * t * (3 - 2 * t)
            }
            return bones.indices.map { joint in
                let start = a.jointRotations.indices.contains(joint) ? a.jointRotations[joint] : .zero
                let end = b.jointRotations.indices.contains(joint) ? b.jointRotations[joint] : start
                return start + (end - start) * blend
            }
        }
        return last.jointRotations
    }

    public mutating func capturePose(atFrame frame: Int, interpolation: KeyInterpolation) {
        var keys = poseKeyframes ?? []
        if let index = keys.firstIndex(where: { $0.frame == frame }) {
            keys[index].jointRotations = jointRotations
            keys[index].interpolation = interpolation
        } else {
            keys.append(PoseKeyframe(frame: frame, interpolation: interpolation, jointRotations: jointRotations))
        }
        poseKeyframes = keys.sorted { $0.frame < $1.frame }
    }

    private static func distanceSquared(_ point: Vec3, _ start: Vec3, _ end: Vec3) -> Float {
        let segment = end - start
        let lengthSquared = segment.lengthSquared
        guard lengthSquared > 1e-8 else { return (point - start).lengthSquared }
        let amount = min(max((point - start).dot(segment) / lengthSquared, 0), 1)
        return (point - (start + segment * amount)).lengthSquared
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
