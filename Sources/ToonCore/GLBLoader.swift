import Foundation

public enum GLBError: Error, Equatable, CustomStringConvertible, LocalizedError {
    case truncated
    case invalidHeader
    case unsupportedVersion(UInt32)
    case missingJSONChunk
    case invalidJSON(String)
    case missingBuffer
    case unsupportedFeature(String)
    case invalidAccessor(String)
    case invalidScene(String)

    public var description: String {
        switch self {
        case .truncated:
            return "file is too short or a chunk is cut off"
        case .invalidHeader:
            return "not a .glb file (bad magic number)"
        case .unsupportedVersion(let version):
            return "unsupported glTF version \(version); only glTF 2.0 is supported"
        case .missingJSONChunk:
            return ".glb file has no JSON chunk"
        case .invalidJSON(let detail):
            return "the JSON inside the .glb file is not valid: \(detail)"
        case .missingBuffer:
            return ".glb file has no embedded binary buffer"
        case .unsupportedFeature(let detail):
            return "unsupported glTF feature: \(detail)"
        case .invalidAccessor(let detail):
            return "invalid accessor: \(detail)"
        case .invalidScene(let detail):
            return "invalid scene: \(detail)"
        }
    }

    public var errorDescription: String? {
        description
    }
}

/// Reads Blender's glTF 2.0 binary export (`.glb`) into a `Scene`.
///
/// Supported: the embedded binary buffer, triangle lists, positions, normals
/// (computed if missing), indices (u8/u16/u32), node matrices and TRS
/// transforms, pbrMetallicRoughness base color, roughness and emissive
/// factors, embedded base color, normal, metallic-roughness and emissive
/// textures, skin joints/weights/inverse bind matrices, and the first
/// perspective camera. Not supported yet: morph targets, animation clips,
/// multiple buffers, and non-triangle primitives.
public enum GLBLoader {
    public static func load(contentsOf url: URL) throws -> Scene {
        let data = try Data(contentsOf: url)
        return try parse(data)
    }

    public static func parse(_ data: Data) throws -> Scene {
        let (jsonData, binary) = try extractChunks(from: data)

        let document: GLTFDocument
        do {
            document = try JSONDecoder().decode(GLTFDocument.self, from: jsonData)
        } catch {
            throw GLBError.invalidJSON(String(describing: error))
        }

        let buffers = document.buffers ?? []
        guard let firstBuffer = buffers.first else { throw GLBError.missingBuffer }
        guard firstBuffer.uri == nil else {
            throw GLBError.unsupportedFeature("buffers stored outside the .glb file")
        }
        guard buffers.count == 1 else {
            throw GLBError.unsupportedFeature("more than one buffer")
        }

        let accessors = document.accessors ?? []
        let bufferViews = document.bufferViews ?? []

        // MARK: Binary readers

        func readAccessor(_ index: Int, expectedType: String, label: String) throws -> (accessor: GLTFAccessor, view: GLTFBufferView, start: Int) {
            guard index >= 0, index < accessors.count else {
                throw GLBError.invalidAccessor("\(label): accessor \(index) is out of range")
            }
            let accessor = accessors[index]
            guard accessor.type == expectedType else {
                throw GLBError.invalidAccessor("\(label): accessor type \(accessor.type), expected \(expectedType)")
            }
            guard accessor.count >= 0 else {
                throw GLBError.invalidAccessor("\(label): negative count")
            }
            guard let viewIndex = accessor.bufferView else {
                throw GLBError.invalidAccessor("\(label): accessor has no bufferView")
            }
            guard viewIndex >= 0, viewIndex < bufferViews.count else {
                throw GLBError.invalidAccessor("\(label): bufferView \(viewIndex) is out of range")
            }
            let view = bufferViews[viewIndex]
            guard view.buffer == 0 else {
                throw GLBError.unsupportedFeature("\(label): buffer \(view.buffer) (only buffer 0 is supported)")
            }
            return (accessor, view, (view.byteOffset ?? 0) + (accessor.byteOffset ?? 0))
        }

        func readFloats(_ index: Int, components: Int, type: String? = nil, label: String) throws -> [Float] {
            let elementSize = components * 4
            let expectedType = type ?? (components == 3 ? "VEC3" : "SCALAR")
            let (accessor, view, start) = try readAccessor(index, expectedType: expectedType, label: label)
            guard accessor.componentType == 5126 else {
                throw GLBError.unsupportedFeature("\(label): component type \(accessor.componentType) (expected FLOAT)")
            }
            let stride = view.byteStride ?? elementSize
            guard stride >= elementSize else {
                throw GLBError.invalidAccessor("\(label): byteStride \(stride) is smaller than one element")
            }
            let needed = accessor.count == 0 ? 0 : (accessor.count - 1) * stride + elementSize
            let viewStart = view.byteOffset ?? 0
            let viewEnd = viewStart + view.byteLength
            guard start >= viewStart, needed >= 0, start + needed <= viewEnd, viewEnd <= binary.count else {
                throw GLBError.invalidAccessor("\(label): data lies outside the buffer")
            }
            var result: [Float] = []
            result.reserveCapacity(accessor.count * components)
            for i in 0..<accessor.count {
                let base = start + i * stride
                for c in 0..<components {
                    result.append(readFloatLE(binary, base + c * 4))
                }
            }
            return result
        }

        func readIndices(_ index: Int?, vertexCount: Int, label: String) throws -> [UInt32] {
            guard let index else {
                guard vertexCount <= Int(UInt32.max) else {
                    throw GLBError.invalidAccessor("\(label): too many vertices for non-indexed drawing")
                }
                return (0..<UInt32(vertexCount)).map { $0 }
            }
            let (accessor, _, start) = try readAccessor(index, expectedType: "SCALAR", label: "\(label) indices")
            let size: Int
            switch accessor.componentType {
            case 5121: size = 1
            case 5123: size = 2
            case 5125: size = 4
            default:
                throw GLBError.unsupportedFeature("\(label): index component type \(accessor.componentType)")
            }
            let stride = size
            let needed = accessor.count == 0 ? 0 : (accessor.count - 1) * stride + size
            guard start >= 0, needed >= 0, start + needed <= binary.count else {
                throw GLBError.invalidAccessor("\(label): index data lies outside the buffer")
            }
            var result: [UInt32] = []
            result.reserveCapacity(accessor.count)
            for i in 0..<accessor.count {
                let base = start + i * stride
                switch size {
                case 1:
                    result.append(UInt32(binary[base]))
                case 2:
                    result.append(UInt32(readUInt16LE(binary, base)))
                default:
                    result.append(readUInt32LE(binary, base))
                }
            }
            return result
        }

        func readMat4s(_ index: Int, label: String) throws -> [Mat4] {
            let (accessor, view, start) = try readAccessor(index, expectedType: "MAT4", label: label)
            guard accessor.componentType == 5126 else {
                throw GLBError.unsupportedFeature("\(label): component type \(accessor.componentType) (expected FLOAT)")
            }
            let elementSize = 64
            let stride = view.byteStride ?? elementSize
            guard stride >= elementSize else {
                throw GLBError.invalidAccessor("\(label): byteStride \(stride) is smaller than one matrix")
            }
            let needed = accessor.count == 0 ? 0 : (accessor.count - 1) * stride + elementSize
            let viewStart = view.byteOffset ?? 0
            let viewEnd = viewStart + view.byteLength
            guard start >= viewStart, start + needed <= viewEnd, viewEnd <= binary.count else {
                throw GLBError.invalidAccessor("\(label): data lies outside the buffer")
            }
            var result: [Mat4] = []
            result.reserveCapacity(accessor.count)
            for i in 0..<accessor.count {
                let base = start + i * stride
                var columns: [SIMD4<Float>] = []
                columns.reserveCapacity(4)
                for column in 0..<4 {
                    let columnBase = base + column * 16
                    columns.append(
                        SIMD4<Float>(
                            readFloatLE(binary, columnBase),
                            readFloatLE(binary, columnBase + 4),
                            readFloatLE(binary, columnBase + 8),
                            readFloatLE(binary, columnBase + 12)
                        )
                    )
                }
                result.append(Mat4(columns: columns))
            }
            return result
        }

        func readJointIndices(_ index: Int, label: String) throws -> [SIMD4<UInt32>] {
            let (accessor, view, start) = try readAccessor(index, expectedType: "VEC4", label: label)
            let componentSize: Int
            switch accessor.componentType {
            case 5121: componentSize = 1
            case 5123: componentSize = 2
            case 5125: componentSize = 4
            default:
                throw GLBError.unsupportedFeature("\(label): joint component type \(accessor.componentType)")
            }
            let elementSize = componentSize * 4
            let stride = view.byteStride ?? elementSize
            guard stride >= elementSize else {
                throw GLBError.invalidAccessor("\(label): byteStride \(stride) is smaller than one element")
            }
            let needed = accessor.count == 0 ? 0 : (accessor.count - 1) * stride + elementSize
            let viewStart = view.byteOffset ?? 0
            let viewEnd = viewStart + view.byteLength
            guard start >= viewStart, start + needed <= viewEnd, viewEnd <= binary.count else {
                throw GLBError.invalidAccessor("\(label): data lies outside the buffer")
            }
            var result: [SIMD4<UInt32>] = []
            result.reserveCapacity(accessor.count)
            for i in 0..<accessor.count {
                let base = start + i * stride
                var values: [UInt32] = []
                for c in 0..<4 {
                    let offset = base + c * componentSize
                    switch componentSize {
                    case 1: values.append(UInt32(binary[offset]))
                    case 2: values.append(UInt32(readUInt16LE(binary, offset)))
                    default: values.append(readUInt32LE(binary, offset))
                    }
                }
                result.append(SIMD4<UInt32>(values[0], values[1], values[2], values[3]))
            }
            return result
        }

        func readWeights(_ index: Int, label: String) throws -> [Vec4] {
            let (accessor, view, start) = try readAccessor(index, expectedType: "VEC4", label: label)
            let componentSize: Int
            let divisor: Float
            switch accessor.componentType {
            case 5126:
                componentSize = 4
                divisor = 1
            case 5121:
                componentSize = 1
                divisor = 255
            case 5123:
                componentSize = 2
                divisor = 65535
            default:
                throw GLBError.unsupportedFeature("\(label): weight component type \(accessor.componentType)")
            }
            let elementSize = componentSize * 4
            let stride = view.byteStride ?? elementSize
            guard stride >= elementSize else {
                throw GLBError.invalidAccessor("\(label): byteStride \(stride) is smaller than one element")
            }
            let needed = accessor.count == 0 ? 0 : (accessor.count - 1) * stride + elementSize
            let viewStart = view.byteOffset ?? 0
            let viewEnd = viewStart + view.byteLength
            guard start >= viewStart, start + needed <= viewEnd, viewEnd <= binary.count else {
                throw GLBError.invalidAccessor("\(label): data lies outside the buffer")
            }
            var result: [Vec4] = []
            result.reserveCapacity(accessor.count)
            for i in 0..<accessor.count {
                let base = start + i * stride
                var values: [Float] = []
                for c in 0..<4 {
                    let offset = base + c * componentSize
                    switch componentSize {
                    case 1: values.append(Float(binary[offset]) / divisor)
                    case 2: values.append(Float(readUInt16LE(binary, offset)) / divisor)
                    default: values.append(readFloatLE(binary, offset) / divisor)
                    }
                }
                result.append(Vec4(values[0], values[1], values[2], values[3]))
            }
            return result
        }

        // MARK: Materials

        var materials: [Material] = []
        for (i, material) in (document.materials ?? []).enumerated() {
            let name = material.name ?? "Material \(i)"
            var color = Vec4(1, 1, 1, 1)
            if let factor = material.pbrMetallicRoughness?.baseColorFactor {
                if factor.count == 4 {
                    color = Vec4(factor[0], factor[1], factor[2], factor[3])
                } else if factor.count == 3 {
                    color = Vec4(factor[0], factor[1], factor[2], 1)
                }
            }
            let roughness = material.pbrMetallicRoughness?.roughnessFactor ?? 0.62
            var emissive = Vec3.zero
            if let factor = material.emissiveFactor, factor.count == 3 {
                emissive = Vec3(factor[0], factor[1], factor[2])
            }
            var loaded = Material(
                name: name,
                baseColor: color,
                roughness: min(max(roughness, 0.02), 1.0),
                emissive: emissive
            )
            // glTF says metal unless told otherwise, but only where the
            // material describes a surface at all.
            if let surface = material.pbrMetallicRoughness {
                let metallic = min(max(surface.metallicFactor ?? 1, 0), 1)
                if metallic > 0 { loaded.metallic = metallic }
            }
            materials.append(loaded)
        }

        // MARK: Textures

        // A picture that cannot be used never stops the model from loading.
        let images: [EncodedImage?] = (document.images ?? []).enumerated().map { index, image in
            let name = image.name ?? "Image \(index)"
            if let viewIndex = image.bufferView {
                guard bufferViews.indices.contains(viewIndex) else { return nil }
                let view = bufferViews[viewIndex]
                let start = view.byteOffset ?? 0
                guard view.buffer == 0, start >= 0, view.byteLength > 0,
                      start <= binary.count, view.byteLength <= binary.count - start else { return nil }
                let first = binary.startIndex + start
                return EncodedImage(name: name, data: Data(binary[first..<(first + view.byteLength)]))
            }
            if let uri = image.uri, uri.hasPrefix("data:"), let comma = uri.firstIndex(of: ","),
               uri[..<comma].hasSuffix(";base64"),
               let data = Data(base64Encoded: String(uri[uri.index(after: comma)...])) {
                return EncodedImage(name: name, data: data)
            }
            return nil
        }

        func image(_ info: GLTFTextureInfo?) -> EncodedImage? {
            guard let info, let textures = document.textures, textures.indices.contains(info.index)
            else { return nil }
            let texture = textures[info.index]
            for source in [texture.source, texture.extensions?.webp?.source] {
                if let source, images.indices.contains(source), let found = images[source] { return found }
            }
            return nil
        }

        let materialMaps: [SurfaceMaps?] = (document.materials ?? []).map { material in
            let alphaCutoff: Float
            switch material.alphaMode {
            case "MASK": alphaCutoff = min(max(material.alphaCutoff ?? 0.5, 0.004), 1)
            case "BLEND": alphaCutoff = 0.5
            default: alphaCutoff = 0
            }
            let maps = SurfaceMaps(
                baseColor: image(material.pbrMetallicRoughness?.baseColorTexture),
                normal: image(material.normalTexture),
                metallicRoughness: image(material.pbrMetallicRoughness?.metallicRoughnessTexture),
                emissive: image(material.emissiveTexture),
                normalScale: material.normalTexture?.scale ?? 1,
                alphaCutoff: alphaCutoff,
                isDoubleSided: material.doubleSided ?? false
            )
            return maps.isEmpty ? nil : maps
        }

        /// One UV set per primitive: the set and placement of the base color
        /// picture, or of the first other picture.
        func readUVs(_ primitive: GLTFPrimitive, vertexCount: Int, label: String) throws -> [SIMD2<Float>] {
            var info: GLTFTextureInfo?
            if let index = primitive.material, let materials = document.materials,
               materials.indices.contains(index) {
                let material = materials[index]
                info = material.pbrMetallicRoughness?.baseColorTexture ?? material.normalTexture
                    ?? material.pbrMetallicRoughness?.metallicRoughnessTexture ?? material.emissiveTexture
            }
            let transform = info?.extensions?.transform
            let set = transform?.texCoord ?? info?.texCoord ?? 0
            guard let index = primitive.attributes["TEXCOORD_\(set)"] ?? primitive.attributes["TEXCOORD_0"]
            else { return [] }
            let (accessor, view, start) = try readAccessor(index, expectedType: "VEC2", label: "\(label) TEXCOORD")
            guard accessor.count == vertexCount else {
                throw GLBError.invalidAccessor("\(label): TEXCOORD count does not match POSITION count")
            }
            let size: Int
            switch accessor.componentType {
            case 5126: size = 4
            case 5123: size = 2
            case 5121: size = 1
            default:
                throw GLBError.unsupportedFeature("\(label): TEXCOORD component type \(accessor.componentType)")
            }
            let stride = view.byteStride ?? size * 2
            let needed = (accessor.count - 1) * stride + size * 2
            let viewStart = view.byteOffset ?? 0
            let viewEnd = viewStart + view.byteLength
            guard stride >= size * 2, start >= viewStart, start + needed <= viewEnd, viewEnd <= binary.count else {
                throw GLBError.invalidAccessor("\(label): TEXCOORD data lies outside the buffer")
            }
            func component(_ offset: Int) -> Float {
                switch size {
                case 4: return readFloatLE(binary, offset)
                case 2: return Float(readUInt16LE(binary, offset)) / 65535
                default: return Float(binary[offset]) / 255
                }
            }
            func pair(_ values: [Float]?, _ fallback: Float) -> SIMD2<Float> {
                guard let values, values.count == 2 else { return SIMD2(repeating: fallback) }
                return SIMD2(values[0], values[1])
            }
            let offset = pair(transform?.offset, 0), scale = pair(transform?.scale, 1)
            let c = cos(transform?.rotation ?? 0), s = sin(transform?.rotation ?? 0)
            return (0..<vertexCount).map { i in
                let base = start + i * stride
                let uv = SIMD2(component(base), component(base + size)) * scale
                return SIMD2(c * uv.x + s * uv.y, c * uv.y - s * uv.x) + offset
            }
        }

        // Primitives without a valid material point at this index; the real
        // fallback material is added after the meshes only if it is needed.
        let defaultMaterialIndex = materials.count

        // MARK: Meshes

        var meshes: [Mesh] = []
        for (meshIndex, gltfMesh) in (document.meshes ?? []).enumerated() {
            var primitives: [MeshPrimitive] = []
            for (primitiveIndex, gltfPrimitive) in gltfMesh.primitives.enumerated() {
                let label = "\(gltfMesh.name ?? "Mesh \(meshIndex)")/\(primitiveIndex)"
                if let mode = gltfPrimitive.mode, mode != 4 {
                    throw GLBError.unsupportedFeature("\(label): primitive mode \(mode) (only triangles are supported)")
                }
                guard let positionIndex = gltfPrimitive.attributes["POSITION"] else {
                    throw GLBError.invalidAccessor("\(label): primitive has no POSITION attribute")
                }
                let rawPositions = try readFloats(positionIndex, components: 3, label: "\(label) POSITION")
                let vertexCount = rawPositions.count / 3
                guard vertexCount > 0 else { continue }
                var positions: [Vec3] = []
                positions.reserveCapacity(vertexCount)
                for i in 0..<vertexCount {
                    positions.append(Vec3(rawPositions[i * 3], rawPositions[i * 3 + 1], rawPositions[i * 3 + 2]))
                }

                let indices = try readIndices(gltfPrimitive.indices, vertexCount: vertexCount, label: label)
                guard indices.count % 3 == 0 else {
                    throw GLBError.invalidAccessor("\(label): index count \(indices.count) is not a multiple of 3")
                }
                for index in indices where Int(index) >= vertexCount {
                    throw GLBError.invalidAccessor("\(label): index \(index) is out of range (\(vertexCount) vertices)")
                }

                var normals: [Vec3]
                if let normalIndex = gltfPrimitive.attributes["NORMAL"] {
                    let rawNormals = try readFloats(normalIndex, components: 3, label: "\(label) NORMAL")
                    guard rawNormals.count == vertexCount * 3 else {
                        throw GLBError.invalidAccessor("\(label): NORMAL count does not match POSITION count")
                    }
                    normals = []
                    normals.reserveCapacity(vertexCount)
                    for i in 0..<vertexCount {
                        let n = Vec3(rawNormals[i * 3], rawNormals[i * 3 + 1], rawNormals[i * 3 + 2]).normalized()
                        normals.append(n.lengthSquared > 0.5 ? n : Vec3(0, 1, 0))
                    }
                } else {
                    normals = computeVertexNormals(positions: positions, indices: indices)
                }

                let materialIndex: Int
                if let requested = gltfPrimitive.material, requested >= 0, requested < defaultMaterialIndex {
                    materialIndex = requested
                } else {
                    materialIndex = defaultMaterialIndex
                }

                var skinInfluences: [SkinInfluence]?
                if let jointsIndex = gltfPrimitive.attributes["JOINTS_0"],
                   let weightsIndex = gltfPrimitive.attributes["WEIGHTS_0"] {
                    let rawJoints = try readJointIndices(jointsIndex, label: "\(label) JOINTS_0")
                    let weights = try readWeights(weightsIndex, label: "\(label) WEIGHTS_0")
                    guard rawJoints.count == vertexCount, weights.count == vertexCount else {
                        throw GLBError.invalidAccessor("\(label): skin attribute count does not match POSITION count")
                    }
                    var influences: [SkinInfluence] = []
                    influences.reserveCapacity(vertexCount)
                    for i in 0..<vertexCount {
                        let joints = rawJoints[i]
                        let clamped = SIMD4<UInt16>(
                            UInt16(min(joints.x, UInt32(UInt16.max))),
                            UInt16(min(joints.y, UInt32(UInt16.max))),
                            UInt16(min(joints.z, UInt32(UInt16.max))),
                            UInt16(min(joints.w, UInt32(UInt16.max)))
                        )
                        influences.append(SkinInfluence(joints: clamped, weights: weights[i]))
                    }
                    skinInfluences = influences
                }

                let uvs = try readUVs(gltfPrimitive, vertexCount: vertexCount, label: label)
                primitives.append(
                    MeshPrimitive(
                        name: label,
                        positions: positions,
                        normals: normals,
                        indices: indices,
                        materialIndex: materialIndex,
                        skinInfluences: skinInfluences,
                        uvs: uvs,
                        maps: materialIndex < materialMaps.count ? materialMaps[materialIndex] : nil
                    )
                )
            }
            meshes.append(Mesh(name: gltfMesh.name ?? "Mesh \(meshIndex)", primitives: primitives))
        }

        let usesDefaultMaterial = meshes.contains { mesh in
            mesh.primitives.contains { $0.materialIndex == defaultMaterialIndex }
        }
        if usesDefaultMaterial {
            materials.append(Material(name: "Default", baseColor: Vec4(1, 1, 1, 1)))
        }

        // MARK: Nodes, instances, camera

        let nodes = document.nodes ?? []
        let cameras = document.cameras ?? []
        var instances: [MeshInstance] = []
        var sceneCamera: CameraDescription?
        var visited = Set<Int>()

        func localMatrix(of node: GLTFNode) throws -> Mat4 {
            if let matrix = node.matrix {
                guard matrix.count == 16 else {
                    throw GLBError.invalidScene("node '\(node.name ?? "?")' matrix must have 16 numbers")
                }
                let columns = (0..<4).map { c in
                    SIMD4<Float>(matrix[c * 4], matrix[c * 4 + 1], matrix[c * 4 + 2], matrix[c * 4 + 3])
                }
                return Mat4(columns: columns)
            }
            var translation = Vec3.zero
            if let t = node.translation {
                guard t.count == 3 else {
                    throw GLBError.invalidScene("node '\(node.name ?? "?")' translation must have 3 numbers")
                }
                translation = Vec3(t[0], t[1], t[2])
            }
            var rotation = Quaternion.identity
            if let r = node.rotation {
                guard r.count == 4 else {
                    throw GLBError.invalidScene("node '\(node.name ?? "?")' rotation must have 4 numbers")
                }
                rotation = Quaternion(r[0], r[1], r[2], r[3]).normalized()
            }
            var scale = Vec3.one
            if let s = node.scale {
                guard s.count == 3 else {
                    throw GLBError.invalidScene("node '\(node.name ?? "?")' scale must have 3 numbers")
                }
                scale = Vec3(s[0], s[1], s[2])
            }
            return Mat4.translation(translation) * Mat4.rotation(rotation) * Mat4.scale(scale)
        }

        // MARK: Skeletons

        var skeletons: [Skeleton] = []
        for (skinIndex, skin) in (document.skins ?? []).enumerated() {
            let jointNodes = skin.joints
            guard !jointNodes.isEmpty else {
                throw GLBError.invalidScene("skin \(skinIndex) has no joints")
            }
            var parentNode: [Int: Int] = [:]
            for (nodeIndex, node) in nodes.enumerated() {
                for child in node.children ?? [] {
                    parentNode[child] = nodeIndex
                }
            }
            var jointIndexByNode: [Int: Int] = [:]
            for (jointIndex, nodeIndex) in jointNodes.enumerated() {
                jointIndexByNode[nodeIndex] = jointIndex
            }
            var names: [String] = []
            var parents: [Int?] = []
            var locals: [Mat4] = []
            for (jointIndex, nodeIndex) in jointNodes.enumerated() {
                guard nodeIndex >= 0, nodeIndex < nodes.count else {
                    throw GLBError.invalidScene("skin \(skinIndex) joint \(jointIndex) node \(nodeIndex) is out of range")
                }
                let node = nodes[nodeIndex]
                names.append(node.name ?? "Joint \(jointIndex)")
                if let parentNodeIndex = parentNode[nodeIndex], let parentJoint = jointIndexByNode[parentNodeIndex] {
                    parents.append(parentJoint)
                } else {
                    parents.append(nil)
                }
                locals.append(try localMatrix(of: node))
            }
            let inverseBinds: [Mat4]
            if let ibmIndex = skin.inverseBindMatrices {
                inverseBinds = try readMat4s(ibmIndex, label: "skin \(skinIndex) inverseBindMatrices")
                guard inverseBinds.count == jointNodes.count else {
                    throw GLBError.invalidAccessor(
                        "skin \(skinIndex): inverseBindMatrices count \(inverseBinds.count) does not match joint count \(jointNodes.count)"
                    )
                }
            } else {
                inverseBinds = Array(repeating: .identity, count: jointNodes.count)
            }
            skeletons.append(
                Skeleton(
                    name: skin.name ?? "Skeleton \(skinIndex + 1)",
                    jointNames: names,
                    parentIndices: parents,
                    restLocalMatrices: locals,
                    inverseBindMatrices: inverseBinds
                )
            )
        }

        func visit(_ nodeIndex: Int, parent: Mat4, depth: Int) throws {
            guard nodeIndex >= 0, nodeIndex < nodes.count else {
                throw GLBError.invalidScene("node index \(nodeIndex) is out of range")
            }
            guard depth < 512 else {
                throw GLBError.invalidScene("node hierarchy is too deep (cycle?)")
            }
            guard !visited.contains(nodeIndex) else { return }
            visited.insert(nodeIndex)

            let node = nodes[nodeIndex]
            let world = parent * (try localMatrix(of: node))
            let nodeName = node.name ?? "Node \(nodeIndex)"

            if let meshIndex = node.mesh {
                guard meshIndex >= 0, meshIndex < meshes.count else {
                    throw GLBError.invalidScene("node '\(nodeName)' uses mesh \(meshIndex), which does not exist")
                }
                var skinIndex: Int?
                if let nodeSkin = node.skin {
                    guard nodeSkin >= 0, nodeSkin < skeletons.count else {
                        throw GLBError.invalidScene("node '\(nodeName)' uses skin \(nodeSkin), which does not exist")
                    }
                    skinIndex = nodeSkin
                }
                instances.append(
                    MeshInstance(name: nodeName, meshIndex: meshIndex, worldMatrix: world, skinIndex: skinIndex)
                )
            }

            if let cameraIndex = node.camera, sceneCamera == nil {
                guard cameraIndex >= 0, cameraIndex < cameras.count else {
                    throw GLBError.invalidScene("node '\(nodeName)' uses camera \(cameraIndex), which does not exist")
                }
                let gltfCamera = cameras[cameraIndex]
                guard gltfCamera.type == nil || gltfCamera.type == "perspective",
                      let perspective = gltfCamera.perspective else {
                    throw GLBError.unsupportedFeature("only perspective cameras are supported")
                }
                guard perspective.yfov > 0, perspective.yfov < Float.pi, perspective.znear > 0 else {
                    throw GLBError.invalidScene("camera '\(gltfCamera.name ?? nodeName)' has invalid yfov or znear")
                }
                let zfar: Float
                if let value = perspective.zfar, value > perspective.znear {
                    zfar = value
                } else {
                    zfar = 1000
                }
                sceneCamera = CameraDescription(
                    name: gltfCamera.name ?? nodeName,
                    worldMatrix: world,
                    yfov: perspective.yfov,
                    znear: perspective.znear,
                    zfar: zfar
                )
            }

            for child in node.children ?? [] {
                try visit(child, parent: world, depth: depth + 1)
            }
        }

        var sceneName = "Scene"
        if let scenes = document.scenes, !scenes.isEmpty {
            let sceneIndex = document.scene ?? 0
            guard sceneIndex >= 0, sceneIndex < scenes.count else {
                throw GLBError.invalidScene("scene index \(sceneIndex) is out of range")
            }
            let gltfScene = scenes[sceneIndex]
            sceneName = gltfScene.name ?? "Scene"
            for root in gltfScene.nodes ?? [] {
                try visit(root, parent: .identity, depth: 0)
            }
        } else {
            var childNodes = Set<Int>()
            for node in nodes {
                for child in node.children ?? [] {
                    childNodes.insert(child)
                }
            }
            for index in nodes.indices where !childNodes.contains(index) {
                try visit(index, parent: .identity, depth: 0)
            }
        }

        // MARK: Bounds

        var bounds = AABB.empty
        for instance in instances {
            guard instance.meshIndex >= 0, instance.meshIndex < meshes.count else { continue }
            for primitive in meshes[instance.meshIndex].primitives {
                for position in primitive.positions {
                    bounds.expand(instance.worldMatrix.transformPoint(position))
                }
            }
        }
        if bounds.isEmpty {
            bounds = AABB(min: Vec3(-1, -1, -1), max: Vec3(1, 1, 1))
        }

        return Scene(
            name: sceneName,
            materials: materials,
            meshes: meshes,
            instances: instances,
            camera: sceneCamera,
            bounds: bounds,
            skeletons: skeletons
        )
    }

    // MARK: - GLB container

    private static func extractChunks(from data: Data) throws -> (json: Data, bin: [UInt8]) {
        let bytes = [UInt8](data)
        guard bytes.count >= 20 else { throw GLBError.truncated }
        let magic = readUInt32LE(bytes, 0)
        guard magic == 0x46546C67 else { throw GLBError.invalidHeader } // "glTF"
        let version = readUInt32LE(bytes, 4)
        guard version == 2 else { throw GLBError.unsupportedVersion(version) }
        let totalLength = Int(readUInt32LE(bytes, 8))
        guard totalLength >= 20, totalLength <= bytes.count else { throw GLBError.truncated }

        var offset = 12
        var jsonBytes: [UInt8]?
        var binBytes: [UInt8] = []
        while offset + 8 <= totalLength {
            let chunkLength = Int(readUInt32LE(bytes, offset))
            let chunkType = readUInt32LE(bytes, offset + 4)
            let start = offset + 8
            let end = start + chunkLength
            guard end <= totalLength else { throw GLBError.truncated }
            if chunkType == 0x4E4F534A { // "JSON"
                jsonBytes = Array(bytes[start..<end])
            } else if chunkType == 0x004E4942 { // "BIN\0"
                binBytes = Array(bytes[start..<end])
            }
            offset = end
        }

        guard var json = jsonBytes else { throw GLBError.missingJSONChunk }
        while let last = json.last, last == 0 {
            json.removeLast()
        }
        return (Data(json), binBytes)
    }
}

// MARK: - Little-endian byte readers

private func readUInt16LE(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
    UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
}

private func readUInt32LE(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
    UInt32(bytes[offset])
        | (UInt32(bytes[offset + 1]) << 8)
        | (UInt32(bytes[offset + 2]) << 16)
        | (UInt32(bytes[offset + 3]) << 24)
}

private func readFloatLE(_ bytes: [UInt8], _ offset: Int) -> Float {
    Float(bitPattern: readUInt32LE(bytes, offset))
}

// MARK: - Normal generation

/// Area-weighted vertex normals for meshes that have no NORMAL attribute.
func computeVertexNormals(positions: [Vec3], indices: [UInt32]) -> [Vec3] {
    var normals = [Vec3](repeating: .zero, count: positions.count)
    var i = 0
    while i + 2 < indices.count {
        let a = Int(indices[i])
        let b = Int(indices[i + 1])
        let c = Int(indices[i + 2])
        i += 3
        guard a < positions.count, b < positions.count, c < positions.count else { continue }
        let faceNormal = (positions[b] - positions[a]).cross(positions[c] - positions[a])
        normals[a] += faceNormal
        normals[b] += faceNormal
        normals[c] += faceNormal
    }
    for index in normals.indices {
        let n = normals[index].normalized()
        normals[index] = n.lengthSquared > 0.5 ? n : Vec3(0, 1, 0)
    }
    return normals
}

// MARK: - glTF JSON model (only what the loader reads)

private struct GLTFDocument: Decodable {
    var scene: Int?
    var scenes: [GLTFScene]?
    var nodes: [GLTFNode]?
    var meshes: [GLTFMesh]?
    var accessors: [GLTFAccessor]?
    var bufferViews: [GLTFBufferView]?
    var buffers: [GLTFBuffer]?
    var materials: [GLTFMaterial]?
    var cameras: [GLTFCamera]?
    var skins: [GLTFSkin]?
    var textures: [GLTFTexture]?
    var images: [GLTFImage]?
}

private struct GLTFImage: Decodable {
    var name: String?
    var uri: String?
    var bufferView: Int?
}

private struct GLTFTexture: Decodable {
    var source: Int?
    var extensions: Extensions?

    struct Extensions: Decodable {
        var webp: Source?
        enum CodingKeys: String, CodingKey { case webp = "EXT_texture_webp" }
    }

    struct Source: Decodable { var source: Int? }
}

private struct GLTFTextureInfo: Decodable {
    var index: Int
    var texCoord: Int?
    var scale: Float?
    var extensions: Extensions?

    struct Extensions: Decodable {
        var transform: Transform?
        enum CodingKeys: String, CodingKey { case transform = "KHR_texture_transform" }
    }

    struct Transform: Decodable {
        var offset: [Float]?
        var rotation: Float?
        var scale: [Float]?
        var texCoord: Int?
    }
}

private struct GLTFSkin: Decodable {
    var name: String?
    var joints: [Int]
    var inverseBindMatrices: Int?
    var skeleton: Int?
}

private struct GLTFScene: Decodable {
    var name: String?
    var nodes: [Int]?
}

private struct GLTFNode: Decodable {
    var name: String?
    var mesh: Int?
    var camera: Int?
    var skin: Int?
    var children: [Int]?
    var matrix: [Float]?
    var translation: [Float]?
    var rotation: [Float]?
    var scale: [Float]?
}

private struct GLTFMesh: Decodable {
    var name: String?
    var primitives: [GLTFPrimitive]
}

private struct GLTFPrimitive: Decodable {
    var attributes: [String: Int]
    var indices: Int?
    var material: Int?
    var mode: Int?
}

private struct GLTFAccessor: Decodable {
    var bufferView: Int?
    var byteOffset: Int?
    var componentType: Int
    var normalized: Bool?
    var count: Int
    var type: String
}

private struct GLTFBufferView: Decodable {
    var buffer: Int
    var byteOffset: Int?
    var byteLength: Int
    var byteStride: Int?
}

private struct GLTFBuffer: Decodable {
    var byteLength: Int
    var uri: String?
}

private struct GLTFMaterial: Decodable {
    var name: String?
    var pbrMetallicRoughness: PBRMetallicRoughness?
    var emissiveFactor: [Float]?
    var normalTexture: GLTFTextureInfo?
    var emissiveTexture: GLTFTextureInfo?
    var alphaMode: String?
    var alphaCutoff: Float?
    var doubleSided: Bool?

    struct PBRMetallicRoughness: Decodable {
        var baseColorFactor: [Float]?
        var roughnessFactor: Float?
        var metallicFactor: Float?
        var baseColorTexture: GLTFTextureInfo?
        var metallicRoughnessTexture: GLTFTextureInfo?
    }
}

private struct GLTFCamera: Decodable {
    var name: String?
    var type: String?
    var perspective: Perspective?

    struct Perspective: Decodable {
        var aspectRatio: Float?
        var yfov: Float
        var znear: Float
        var zfar: Float?
    }
}
