import SceneKit
import simd

/// A point on the ground plane in metres: x east, y north.
typealias GroundPoint = SIMD2<Double>

/// Many small flat or boxy pieces gathered into one SceneKit geometry: one draw call for all the
/// parking lines, all the cars of one colour, all the road. Triangles are turned to face the way the
/// caller says, so a winding mistake never leaves a hole.
///
/// World axes as in the scene: x east, y up, z south; `GroundPoint` y is north, so it is -z.
struct VenueMesh {
    private var positions: [SCNVector3] = []
    private var normals: [SCNVector3] = []
    private var uvs: [CGPoint] = []
    private var indices: [Int32] = []

    var isEmpty: Bool { indices.isEmpty }
    var triangleCount: Int { indices.count / 3 }

    static func world(_ point: GroundPoint, _ height: Double) -> SCNVector3 {
        SCNVector3(Float(point.x), Float(height), Float(-point.y))
    }

    // MARK: Pieces

    /// A convex polygon, flat at `height`, facing up. Texture coordinates run in metres / `uvMetres`.
    mutating func addFlatPolygon(_ ring: [GroundPoint], height: Double, uvMetres: Double = 10) {
        guard ring.count >= 3 else { return }
        let up = SCNVector3(0, 1, 0)
        let ids = ring.map { addVertex(Self.world($0, height), normal: up, uv: CGPoint(x: $0.x / uvMetres, y: $0.y / uvMetres)) }
        for i in 1..<(ids.count - 1) { addTriangle(ids[0], ids[i], ids[i + 1], facing: up) }
    }

    /// A strip between two edges of equal length, flat at `height`, facing up: a road.
    mutating func addFlatStrip(left: [GroundPoint], right: [GroundPoint], height: Double, uvMetres: Double = 10) {
        guard left.count == right.count, left.count >= 2 else { return }
        let up = SCNVector3(0, 1, 0)
        var along = 0.0
        for i in 0..<(left.count - 1) {
            let a = left[i], b = left[i + 1], c = right[i + 1], d = right[i]
            let length = simd_length(b - a)
            let u0 = along / uvMetres, u1 = (along + length) / uvMetres
            along += length
            let ids = [
                addVertex(Self.world(a, height), normal: up, uv: CGPoint(x: u0, y: 0)),
                addVertex(Self.world(b, height), normal: up, uv: CGPoint(x: u1, y: 0)),
                addVertex(Self.world(c, height), normal: up, uv: CGPoint(x: u1, y: 1)),
                addVertex(Self.world(d, height), normal: up, uv: CGPoint(x: u0, y: 1)),
            ]
            addTriangle(ids[0], ids[1], ids[2], facing: up)
            addTriangle(ids[0], ids[2], ids[3], facing: up)
        }
    }

    /// A thin flat bar from `a` to `b`, `width` metres wide: a painted line.
    mutating func addLine(from a: GroundPoint, to b: GroundPoint, width: Double, height: Double) {
        let direction = b - a
        let length = simd_length(direction)
        guard length > 1e-6 else { return }
        let side = GroundPoint(-direction.y, direction.x) / length * (width / 2)
        addFlatStrip(left: [a + side, b + side], right: [a - side, b - side], height: height)
    }

    /// A wall: the quad over the ground segment `a`→`b` between heights `low` and `high`, facing
    /// `outward`. Texture coordinates: u in metres along the wall / `uvMetres`, v from 0 at `low` to 1.
    mutating func addWall(from a: GroundPoint, to b: GroundPoint, low: Double, high: Double, outward: GroundPoint, uvMetres: Double) {
        let normal = SCNVector3(Float(outward.x), 0, Float(-outward.y))
        let length = simd_length(b - a)
        let ids = [
            addVertex(Self.world(a, low), normal: normal, uv: CGPoint(x: 0, y: 0)),
            addVertex(Self.world(b, low), normal: normal, uv: CGPoint(x: length / uvMetres, y: 0)),
            addVertex(Self.world(b, high), normal: normal, uv: CGPoint(x: length / uvMetres, y: 1)),
            addVertex(Self.world(a, high), normal: normal, uv: CGPoint(x: 0, y: 1)),
        ]
        addTriangle(ids[0], ids[1], ids[2], facing: normal)
        addTriangle(ids[0], ids[2], ids[3], facing: normal)
    }

    /// An open-bottom box centred on `center`, its length along `forward`, standing from `base` to `base + height`.
    mutating func addBox(center: GroundPoint, forward: GroundPoint, length: Double, width: Double, base: Double, height: Double) {
        let f = simd_normalize(forward)
        let s = GroundPoint(-f.y, f.x)
        let hl = length / 2, hw = width / 2
        let corners = [
            center - f * hl - s * hw, center + f * hl - s * hw,
            center + f * hl + s * hw, center - f * hl + s * hw,
        ]
        for i in corners.indices {
            let a = corners[i], b = corners[(i + 1) % 4]
            let edge = simd_normalize(b - a)
            addWall(from: a, to: b, low: base, high: base + height, outward: GroundPoint(edge.y, -edge.x), uvMetres: 1)
        }
        addFlatPolygon(corners, height: base + height)
    }

    /// A faceted ball (a low-poly tree crown): `segments` around, `rings` from pole to pole, flat-shaded.
    mutating func addBall(center: GroundPoint, height: Double, radius: Double, stretch: Double = 1, segments: Int = 8, rings: Int = 5) {
        func point(_ ring: Int, _ segment: Int) -> SCNVector3 {
            let polar = Double.pi * Double(ring) / Double(rings)
            let azimuth = 2 * Double.pi * Double(segment % segments) / Double(segments)
            return SCNVector3(
                Float(center.x + radius * sin(polar) * cos(azimuth)),
                Float(height + radius * stretch * cos(polar)),
                Float(-(center.y + radius * sin(polar) * sin(azimuth)))
            )
        }
        let middle = SCNVector3(Float(center.x), Float(height), Float(-center.y))
        func face(_ a: SCNVector3, _ b: SCNVector3, _ c: SCNVector3) {
            let cross = simd_cross(SIMD3<Float>(b.x - a.x, b.y - a.y, b.z - a.z), SIMD3<Float>(c.x - a.x, c.y - a.y, c.z - a.z))
            let length = simd_length(cross)
            guard length > 1e-6 else { return }
            let n = cross / length
            // Outward is away from the middle of the ball.
            let away = SIMD3<Float>((a.x + b.x + c.x) / 3 - middle.x, (a.y + b.y + c.y) / 3 - middle.y, (a.z + b.z + c.z) / 3 - middle.z)
            let normal = simd_dot(n, away) >= 0 ? n : -n
            let facing = SCNVector3(normal.x, normal.y, normal.z)
            let ids = [a, b, c].map { addVertex($0, normal: facing, uv: .zero) }
            addTriangle(ids[0], ids[1], ids[2], facing: facing)
        }
        for ring in 0..<rings {
            for segment in 0..<segments {
                let a = point(ring, segment), b = point(ring, segment + 1)
                let c = point(ring + 1, segment + 1), d = point(ring + 1, segment)
                if ring > 0 { face(a, b, d) }
                if ring < rings - 1 { face(b, c, d) }
            }
        }
    }

    // MARK: Output

    func geometry() -> SCNGeometry {
        let element = SCNGeometryElement(indices: indices, primitiveType: .triangles)
        return SCNGeometry(
            sources: [
                SCNGeometrySource(vertices: positions),
                SCNGeometrySource(normals: normals),
                SCNGeometrySource(textureCoordinates: uvs),
            ],
            elements: [element]
        )
    }

    // MARK: Internals

    private mutating func addVertex(_ position: SCNVector3, normal: SCNVector3, uv: CGPoint) -> Int32 {
        positions.append(position)
        normals.append(normal)
        uvs.append(uv)
        return Int32(positions.count - 1)
    }

    /// Adds the triangle, swapped if needed so that its front faces the way `facing` points.
    private mutating func addTriangle(_ a: Int32, _ b: Int32, _ c: Int32, facing: SCNVector3) {
        let p = positions[Int(a)], q = positions[Int(b)], r = positions[Int(c)]
        let u = SIMD3<Float>(q.x - p.x, q.y - p.y, q.z - p.z)
        let v = SIMD3<Float>(r.x - p.x, r.y - p.y, r.z - p.z)
        let cross = simd_cross(u, v)
        let dot = cross.x * facing.x + cross.y * facing.y + cross.z * facing.z
        if dot >= 0 {
            indices.append(contentsOf: [a, b, c])
        } else {
            indices.append(contentsOf: [a, c, b])
        }
    }
}

/// Plain polygon work on the ground plane.
enum VenuePolygon {
    static func signedArea(_ ring: [GroundPoint]) -> Double {
        var sum = 0.0
        for i in ring.indices {
            let a = ring[i], b = ring[(i + 1) % ring.count]
            sum += a.x * b.y - b.x * a.y
        }
        return sum / 2
    }

    /// The ring in counter-clockwise order (seen from above, north up).
    static func counterClockwise(_ ring: [GroundPoint]) -> [GroundPoint] {
        signedArea(ring) < 0 ? ring.reversed() : ring
    }

    static func centroid(_ ring: [GroundPoint]) -> GroundPoint {
        guard !ring.isEmpty else { return .zero }
        return ring.reduce(.zero, +) / Double(ring.count)
    }

    /// Outward unit normal of the edge `a`→`b` of a counter-clockwise ring.
    static func outward(from a: GroundPoint, to b: GroundPoint) -> GroundPoint {
        let d = b - a
        let length = simd_length(d)
        return length > 1e-9 ? GroundPoint(d.y, -d.x) / length : .zero
    }

    /// A counter-clockwise ring moved outward by `distance` (inward when negative), corners mitred.
    static func offset(_ ring: [GroundPoint], by distance: Double) -> [GroundPoint] {
        ring.indices.map { i in
            let previous = ring[(i + ring.count - 1) % ring.count], current = ring[i], next = ring[(i + 1) % ring.count]
            return mitre(previous, current, next, distance: distance, normalOf: outward)
        }
    }

    /// An open path with its corners rounded off (Chaikin's corner cutting), its two ends kept in place.
    static func smoothed(_ path: [GroundPoint], rounds: Int = 2) -> [GroundPoint] {
        var result = path
        for _ in 0..<rounds where result.count > 2 {
            var next: [GroundPoint] = [result[0]]
            for i in 0..<(result.count - 1) {
                let a = result[i], b = result[i + 1]
                next.append(a * 0.75 + b * 0.25)
                next.append(a * 0.25 + b * 0.75)
            }
            next.append(result[result.count - 1])
            result = next
        }
        return result
    }

    /// Two edges `width / 2` either side of a path, for a road.
    static func ribbon(_ path: [GroundPoint], width: Double) -> (left: [GroundPoint], right: [GroundPoint]) {
        // Left of the direction of travel: the outward normal of a counter-clockwise ring is to the right.
        func leftNormal(_ a: GroundPoint, _ b: GroundPoint) -> GroundPoint { -outward(from: a, to: b) }
        var left: [GroundPoint] = [], right: [GroundPoint] = []
        for i in path.indices {
            let current = path[i]
            let half = width / 2
            if i == 0 || i == path.count - 1 {
                let n = i == 0 ? leftNormal(path[0], path[1]) : leftNormal(path[i - 1], path[i])
                left.append(current + n * half)
                right.append(current - n * half)
            } else {
                left.append(mitre(path[i - 1], current, path[i + 1], distance: half, normalOf: leftNormal))
                right.append(mitre(path[i - 1], current, path[i + 1], distance: -half, normalOf: leftNormal))
            }
        }
        return (left, right)
    }

    private static func mitre(
        _ previous: GroundPoint, _ current: GroundPoint, _ next: GroundPoint, distance: Double,
        normalOf: (GroundPoint, GroundPoint) -> GroundPoint
    ) -> GroundPoint {
        let n1 = normalOf(previous, current), n2 = normalOf(current, next)
        // 1 + cos(turn): small on a sharp corner, where the mitre is cut short instead of shooting off.
        let denominator = max(1 + simd_dot(n1, n2), 0.35)
        return current + (n1 + n2) * (distance / denominator)
    }
}
