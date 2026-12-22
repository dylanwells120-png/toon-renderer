import Foundation

/// Rounds low-polygon models for the film look.
///
/// A model that is shaded smooth has normals that describe a round surface,
/// but its outline still shows the straight edges of its triangles. This
/// splits each triangle and bends it to follow the normals (curved PN
/// triangles, Vlachos 2001). Flat faces, hard corners and faceted models have
/// normals that match their triangles, so they keep their shape.
public enum SurfaceSmoothing {
    /// Most triangles a smoothed part may have. Denser parts stay as they are.
    public static let triangleBudget = 60_000
    private static let mostSplits = 6

    private struct Edge: Hashable {
        var from: Int
        var to: Int
    }

    /// Returns `primitive` unchanged when there is nothing to round.
    public static func smoothed(_ primitive: MeshPrimitive) -> MeshPrimitive {
        let count = min(primitive.positions.count, primitive.normals.count)
        let triangles = primitive.indices.count / 3
        guard triangles > 0, primitive.indices.allSatisfy({ Int($0) < count }) else { return primitive }
        let splits = min(mostSplits, Int(Double(triangleBudget / triangles).squareRoot()))
        guard splits > 1 else { return primitive }

        let points = primitive.positions.prefix(count).map(simd)
        let normals = primitive.normals.prefix(count).map { simd($0.normalized()) }
        var low = points[0], high = points[0]
        for point in points { low = pointwiseMin(low, point); high = pointwiseMax(high, point) }
        let size = length(high - low)
        guard size > 0, size.isFinite else { return primitive }

        // Vertices that share a place but not a normal must move together, or
        // the surface would tear along hard edges.
        var places: [SIMD3<Int32>: Int] = [:]
        let place = points.map { point -> Int in
            let cell = (point - low) / size * 100_000
            let key = SIMD3<Int32>(Int32(cell.x.rounded()), Int32(cell.y.rounded()), Int32(cell.z.rounded()))
            if let known = places[key] { return known }
            places[key] = places.count
            return places.count - 1
        }

        // The surfaces that meet along each edge, by their normal at its start.
        var sides: [Edge: [SIMD3<Float>]] = [:]
        for t in 0..<triangles {
            let corner = (0..<3).map { Int(primitive.indices[t * 3 + $0]) }
            let face = cross(points[corner[1]] - points[corner[0]], points[corner[2]] - points[corner[0]])
            let area = length(face)
            guard area > 0 else { continue }
            for (a, b) in [(0, 1), (1, 2), (2, 0), (1, 0), (2, 1), (0, 2)] {
                let i = corner[a]
                // A normal this far off the face belongs to a hard corner
                // that was shaded smooth. Bending it would make a pillow.
                let normal = dot(normals[i], face) > 0.6 * area ? normals[i] : face / area
                sides[Edge(from: place[i], to: place[corner[b]]), default: []].append(normal)
            }
        }
        // Open borders have one side only, so they follow their neighbors.
        var border: [Int: [SIMD3<Float>]] = [:]
        var pointAt = [SIMD3<Float>](repeating: .zero, count: places.count)
        for i in points.indices { pointAt[place[i]] = points[i] }
        for (edge, normals) in sides where normals.count == 1 {
            border[edge.from, default: []].append(pointAt[edge.to])
        }

        // How far each end of each edge bends away from the straight line.
        var bends: [Edge: SIMD3<Float>] = [:]
        var largest: Float = 0
        for (edge, normals) in sides {
            let along = pointAt[edge.to] - pointAt[edge.from]
            var line: SIMD3<Float>?
            if normals.count == 1 {
                if let ends = border[edge.from], ends.count == 2 {
                    let first = ends[0] - pointAt[edge.from], second = ends[1] - pointAt[edge.from]
                    // Corners sharper than this are meant to be corners.
                    if dot(first, second) < -0.5 * length(first) * length(second) {
                        line = ends[1] - ends[0]
                    }
                }
                if line == nil { continue }
            } else if let other = normals.first(where: { dot($0, normals[0]) < 0.999 }) {
                line = cross(normals[0], other)
            }
            let bend: SIMD3<Float>
            if let line {
                // A crease stays on both of its surfaces.
                bend = line * (dot(along, line) / max(dot(line, line), 1e-12) / 3) - along / 3
            } else {
                bend = normals[0] * (-dot(along, normals[0]) / 3)
            }
            // A crease that turns by more than this has a corner here.
            guard length(bend) < length(along) * 0.25 else { continue }
            bends[edge] = bend
            largest = max(largest, length(bend))
        }
        guard largest > size * 0.0005 else { return primitive }

        var result = primitive
        let hasUVs = primitive.uvs.count >= count
        let rest = primitive.restPositions.flatMap { $0.count >= count ? $0 : nil }
        let restNormals = primitive.restNormals.flatMap { $0.count >= count ? $0 : nil }
        let perTriangle = (splits + 1) * (splits + 2) / 2
        result.positions = []; result.normals = []; result.uvs = []; result.indices = []
        result.restPositions = rest == nil ? nil : []
        result.restNormals = restNormals == nil ? nil : []
        result.skinInfluences = nil
        result.positions.reserveCapacity(triangles * perTriangle)
        result.normals.reserveCapacity(triangles * perTriangle)
        result.indices.reserveCapacity(triangles * splits * splits * 3)

        for t in 0..<triangles {
            let a = Int(primitive.indices[t * 3]), b = Int(primitive.indices[t * 3 + 1])
            let c = Int(primitive.indices[t * 3 + 2])
            let pa = points[a], pb = points[b], pc = points[c]
            func control(_ i: Int, _ j: Int) -> SIMD3<Float> {
                points[i] + (points[j] - points[i]) / 3 + (bends[Edge(from: place[i], to: place[j])] ?? .zero)
            }
            let ab = control(a, b), ba = control(b, a), bc = control(b, c)
            let cb = control(c, b), ca = control(c, a), ac = control(a, c)
            let edges = (ab + ba + bc + cb + ca + ac) / 6
            let middle = edges + (edges - (pa + pb + pc) / 3) / 2

            let first = UInt32(result.positions.count)
            for row in 0...splits {
                for column in 0...(splits - row) {
                    let v = Float(row) / Float(splits), w = Float(column) / Float(splits)
                    let u = max(1 - v - w, 0)
                    var point = pa * (u * u * u) + pb * (v * v * v) + pc * (w * w * w)
                    point += ab * (3 * u * u * v) + ba * (3 * u * v * v)
                    point += bc * (3 * v * v * w) + cb * (3 * v * w * w)
                    point += ca * (3 * w * w * u) + ac * (3 * w * u * u)
                    point += middle * (6 * u * v * w)
                    let normal = normals[a] * u + normals[b] * v + normals[c] * w
                    result.positions.append(Vec3(point.x, point.y, point.z))
                    result.normals.append(Vec3(normal.x, normal.y, normal.z).normalized())
                    if hasUVs {
                        result.uvs.append(primitive.uvs[a] * u + primitive.uvs[b] * v + primitive.uvs[c] * w)
                    }
                    if let rest { result.restPositions?.append(rest[a] * u + rest[b] * v + rest[c] * w) }
                    if let restNormals {
                        result.restNormals?.append(
                            (restNormals[a] * u + restNormals[b] * v + restNormals[c] * w).normalized())
                    }
                }
            }
            var start = first
            for row in 0..<splits {
                let width = UInt32(splits - row + 1)
                for column in 0..<(width - 1) {
                    let here = start + column, above = start + width + column
                    result.indices += [here, above, here + 1]
                    if column + 2 < width { result.indices += [above, above + 1, here + 1] }
                }
                start += width
            }
        }
        return result
    }

    private static func simd(_ v: Vec3) -> SIMD3<Float> { SIMD3(v.x, v.y, v.z) }
    private static func dot(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { (a * b).sum() }
    private static func length(_ a: SIMD3<Float>) -> Float { dot(a, a).squareRoot() }
    private static func cross(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
    }
    private static func pointwiseMin(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> {
        a.replacing(with: b, where: b .< a)
    }
    private static func pointwiseMax(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> {
        a.replacing(with: b, where: b .> a)
    }
}
