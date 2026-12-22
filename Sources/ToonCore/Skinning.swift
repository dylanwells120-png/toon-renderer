import Foundation

/// CPU linear-blend skinning: turns a rest mesh and a pose into a deformed
/// mesh. The same pose and mesh always give the same vertices.
public enum Skinning {
    /// Deforms one mesh with a skeleton pose.
    public static func deformedMesh(
        _ mesh: Mesh,
        skeleton: Skeleton,
        jointRotations: [Vec3]
    ) -> Mesh {
        let matrices = skeleton.skinMatrices(jointRotations: jointRotations)
        let normalMatrices = matrices.map { $0.normalMatrix() }
        let primitives = mesh.primitives.map { primitive in
            deformedPrimitive(primitive, matrices: matrices, normalMatrices: normalMatrices)
        }
        return Mesh(name: mesh.name, primitives: primitives)
    }

    private static func deformedPrimitive(
        _ primitive: MeshPrimitive,
        matrices: [Mat4],
        normalMatrices: [Mat4]
    ) -> MeshPrimitive {
        guard let influences = primitive.skinInfluences,
              influences.count == primitive.positions.count,
              !matrices.isEmpty else {
            return primitive
        }

        var positions: [Vec3] = []
        positions.reserveCapacity(primitive.positions.count)
        var normals: [Vec3] = []
        normals.reserveCapacity(primitive.normals.count)

        for index in primitive.positions.indices {
            let position = primitive.positions[index]
            let normal = index < primitive.normals.count ? primitive.normals[index] : Vec3(0, 1, 0)
            let influence = influences[index]
            let jointIds = [
                Int(influence.joints.x), Int(influence.joints.y),
                Int(influence.joints.z), Int(influence.joints.w),
            ]
            let weights = [
                influence.weights.x, influence.weights.y,
                influence.weights.z, influence.weights.w,
            ]

            var skinnedPosition = Vec3.zero
            var skinnedNormal = Vec3.zero
            var totalWeight: Float = 0
            for slot in 0..<4 {
                let weight = weights[slot]
                let joint = jointIds[slot]
                guard weight > 0, joint >= 0, joint < matrices.count else { continue }
                skinnedPosition += matrices[joint].transformPoint(position) * weight
                skinnedNormal += normalMatrices[joint].transformDirection(normal) * weight
                totalWeight += weight
            }

            if totalWeight > 1e-6 {
                positions.append(skinnedPosition / totalWeight)
                let normalized = (skinnedNormal / totalWeight).normalized()
                normals.append(normalized.lengthSquared > 0.5 ? normalized : normal)
            } else {
                positions.append(position)
                normals.append(normal)
            }
        }

        var result = MeshPrimitive(
            name: primitive.name,
            positions: positions,
            normals: normals,
            indices: primitive.indices,
            materialIndex: primitive.materialIndex,
            skinInfluences: nil,
            uvs: primitive.uvs,
            maps: primitive.maps
        )
        result.restPositions = primitive.positions
        result.restNormals = primitive.normals
        return result
    }
}
