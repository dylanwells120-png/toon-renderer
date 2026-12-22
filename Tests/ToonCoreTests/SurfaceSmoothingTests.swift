import XCTest
@testable import ToonCore

final class SurfaceSmoothingTests: XCTestCase {
    private func primitive(_ positions: [Vec3], _ normals: [Vec3], _ indices: [UInt32]) -> MeshPrimitive {
        MeshPrimitive(name: "Part", positions: positions, normals: normals, indices: indices, materialIndex: 0)
    }

    private func ball(across: Int = 10, down: Int = 6) -> MeshPrimitive {
        var positions: [Vec3] = [], indices: [UInt32] = []
        for j in 0...down {
            for i in 0...across {
                let t = Float(j) / Float(down) * .pi, f = Float(i % across) / Float(across) * 2 * .pi
                positions.append(Vec3(sin(t) * cos(f), cos(t), -sin(t) * sin(f)))
            }
        }
        for j in 0..<down {
            for i in 0..<across {
                let q = UInt32(j * (across + 1) + i), w = UInt32(across + 1)
                if j > 0 { indices += [q, q + w, q + 1] }
                if j < down - 1 { indices += [q + 1, q + w, q + w + 1] }
            }
        }
        return primitive(positions, positions, indices)
    }

    /// A smooth side and two flat caps that share only the places of the rims.
    private func can(sides: Int = 10) -> MeshPrimitive {
        var positions: [Vec3] = [], normals: [Vec3] = [], indices: [UInt32] = []
        for i in 0..<sides {
            let f = Float(i) / Float(sides) * 2 * .pi, n = Vec3(cos(f), 0, -sin(f))
            positions += [n, n + Vec3(0, 1, 0), n, n + Vec3(0, 1, 0)]
            normals += [n, n, Vec3(0, -1, 0), Vec3(0, 1, 0)]
        }
        for i in 0..<sides {
            let a = UInt32(i * 4), b = UInt32((i + 1) % sides * 4)
            indices += [a, b, b + 1, a, b + 1, a + 1]
        }
        for i in 1..<(sides - 1) {
            let b = UInt32(i * 4), c = UInt32((i + 1) * 4)
            indices += [3, b + 3, c + 3, 2, c + 2, b + 2]
        }
        return primitive(positions, normals, indices)
    }

    /// Edges that only one triangle uses, found by place.
    private func openEdges(_ part: MeshPrimitive) -> Int {
        func key(_ index: UInt32) -> SIMD3<Int> {
            let p = part.positions[Int(index)]
            return SIMD3(Int((p.x * 5000).rounded()), Int((p.y * 5000).rounded()), Int((p.z * 5000).rounded()))
        }
        var uses: [[SIMD3<Int>]: Int] = [:]
        for t in stride(from: 0, to: part.indices.count, by: 3) {
            let k = (0..<3).map { key(part.indices[t + $0]) }
            for (a, b) in [(k[0], k[1]), (k[1], k[2]), (k[2], k[0])] {
                uses[(a.x, a.y, a.z) < (b.x, b.y, b.z) ? [a, b] : [b, a], default: 0] += 1
            }
        }
        return uses.values.filter { $0 == 1 }.count
    }

    func testARoughBallBecomesRound() {
        let rough = ball(), smooth = SurfaceSmoothing.smoothed(rough)
        XCTAssertGreaterThan(smooth.indices.count, rough.indices.count * 10)
        for (point, normal) in zip(smooth.positions, smooth.normals) {
            XCTAssertEqual(point.length, 1, accuracy: 0.03)
            XCTAssertGreaterThan(point.normalized().dot(normal), 0.98)
        }
        // The middle of a flat triangle of the rough ball is much deeper.
        let center = (0..<3).map { rough.positions[Int(rough.indices[60 + $0])] }.reduce(Vec3.zero, +) / 3
        XCTAssertLessThan(center.length, 0.96)
    }

    func testTrianglesKeepFacingOutward() {
        let smooth = SurfaceSmoothing.smoothed(ball())
        for t in stride(from: 0, to: smooth.indices.count, by: 3) {
            let p = (0..<3).map { smooth.positions[Int(smooth.indices[t + $0])] }
            let face = (p[1] - p[0]).cross(p[2] - p[0])
            guard face.length > 1e-7 else { continue }
            XCTAssertGreaterThan(face.dot(p[0] + p[1] + p[2]), 0)
        }
    }

    func testCanStaysClosedWithRoundRimsAndFlatCaps() {
        let smooth = SurfaceSmoothing.smoothed(can())
        XCTAssertEqual(openEdges(can()), 0)
        XCTAssertEqual(openEdges(smooth), 0)
        for (point, normal) in zip(smooth.positions, smooth.normals) {
            XCTAssertTrue((-0.0001...1.0001).contains(point.y), "\(point.y)")
            if abs(normal.y) < 0.1 {
                XCTAssertEqual(Vec3(point.x, 0, point.z).length, 1, accuracy: 0.01)
            } else {
                XCTAssertEqual(point.y, normal.y > 0 ? 1 : 0, accuracy: 0.0001)
            }
        }
    }

    func testFlatAndFacetedAndDenseModelsStayAsTheyAre() {
        let up = Vec3(0, 1, 0)
        let floor = primitive(
            [Vec3(0, 0, 0), Vec3(0, 0, 1), Vec3(1, 0, 1), Vec3(1, 0, 0)], [up, up, up, up], [0, 1, 2, 0, 2, 3])
        XCTAssertEqual(SurfaceSmoothing.smoothed(floor), floor)

        let rough = ball()
        var positions: [Vec3] = [], normals: [Vec3] = []
        for t in stride(from: 0, to: rough.indices.count, by: 3) {
            let p = (0..<3).map { rough.positions[Int(rough.indices[t + $0])] }
            positions += p
            normals += Array(repeating: (p[1] - p[0]).cross(p[2] - p[0]).normalized(), count: 3)
        }
        let faceted = primitive(positions, normals, positions.indices.map(UInt32.init))
        XCTAssertEqual(SurfaceSmoothing.smoothed(faceted), faceted)

        let dense = ball(across: 160, down: 80)
        XCTAssertEqual(SurfaceSmoothing.smoothed(dense), dense)
    }

    /// Averaged normals on a box must not turn it into a pillow.
    func testBoxShadedSmoothKeepsStraightEdges() {
        let corners = (0..<8).map { Vec3($0 & 1 == 0 ? -1 : 1, $0 & 2 == 0 ? -1 : 1, $0 & 4 == 0 ? -1 : 1) }
        let quads: [[UInt32]] = [[1, 3, 7, 5], [0, 4, 6, 2], [2, 6, 7, 3], [0, 1, 5, 4], [4, 5, 7, 6], [0, 2, 3, 1]]
        let box = primitive(
            corners, corners.map { $0.normalized() }, quads.flatMap { [$0[0], $0[1], $0[2], $0[0], $0[2], $0[3]] })
        XCTAssertEqual(SurfaceSmoothing.smoothed(box), box)
    }

    func testPicturesAndPosesFollow() throws {
        var part = ball()
        part.uvs = part.positions.map { SIMD2($0.x, $0.y) }
        part.restPositions = part.positions.map { $0 * 2 }
        part.restNormals = part.normals
        let smooth = SurfaceSmoothing.smoothed(part)
        XCTAssertEqual(smooth.uvs.count, smooth.positions.count)
        XCTAssertEqual(smooth.restPositions?.count, smooth.positions.count)
        XCTAssertEqual(smooth.restNormals?.count, smooth.positions.count)
        for (uv, rest) in zip(smooth.uvs, try XCTUnwrap(smooth.restPositions)) {
            XCTAssertEqual(uv.x * 2, rest.x, accuracy: 0.001)
        }
    }

    func testBrokenModelsAreLeftAlone() {
        let part = primitive([.zero, .one], [.unitY, .unitY], [0, 1, 9])
        XCTAssertEqual(SurfaceSmoothing.smoothed(part), part)
        let empty = primitive([], [], [])
        XCTAssertEqual(SurfaceSmoothing.smoothed(empty), empty)
    }
}
