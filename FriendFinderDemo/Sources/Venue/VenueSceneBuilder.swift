import FriendFinderKit
import SceneKit
import UIKit

/// Builds the solid parts of the 3D venue: the building from the plan's outline, the ground with its
/// roads and car parks, the trees. Static: made once, never touched again except for the night/day
/// look of the glass.
///
/// Scene axes: x east, y up, z south. Heights in metres above the ground plane.
@MainActor
struct VenueSceneBuilder {
    let plan: VenuePlan
    let projection: LocalProjection
    let spec: VenueSceneSpec
    let look: VenueSceneLook

    /// The paved plinth under the halls is this thick; halls stand on it.
    static let slab = 0.4
    /// The ground, a thin step below the plinth's foot.
    static let groundLevel = 0.0
    private static let roadLevel = 0.06
    private static let markLevel = 0.09
    private static let maxTrees = 36
    private static let plazaLevel = 0.1

    private func ground(_ coordinate: Coordinate) -> GroundPoint {
        let m = projection.metres(coordinate)
        return GroundPoint(m.east, m.north)
    }

    private func ground(_ points: [VenuePoint]) -> [GroundPoint] { points.map { ground($0.coordinate) } }

    /// The top of the roofs, in metres.
    var roofTop: Double { Self.slab + plan.heightMeters }

    // MARK: Ground

    /// The whole ground: grass out to the fog, the paving, roads, car parks and trees.
    func makeGround() -> SCNNode {
        let root = SCNNode()
        root.name = "ground"

        let plane = SCNPlane(width: 2400, height: 2400)
        let grass = look.grass
        grass.diffuse.contentsTransform = SCNMatrix4MakeScale(2400 / 24, 2400 / 24, 1)
        plane.firstMaterial = grass
        let field = SCNNode(geometry: plane)
        field.eulerAngles.x = -.pi / 2
        field.position.y = Float(Self.groundLevel)
        field.castsShadow = false
        root.addChildNode(field)

        // Paving.
        var plazas = VenueMesh()
        for plaza in spec.plazas {
            plazas.addFlatPolygon(VenuePolygon.counterClockwise(ground(plaza.polygon)), height: Self.plazaLevel)
        }
        add(plazas, material: look.plaza, to: root, castsShadow: false)

        // Roads: the surface, then a dashed line down the middle of the wide ones.
        var asphalt = VenueMesh()
        var dashes = VenueMesh()
        for road in spec.roads {
            let path = VenuePolygon.smoothed(ground(road.path))
            let edges = VenuePolygon.ribbon(path, width: road.widthMeters)
            asphalt.addFlatStrip(left: edges.left, right: edges.right, height: Self.roadLevel)
            if road.widthMeters >= 7 { addDashes(along: path, to: &dashes) }
        }
        add(asphalt, material: look.asphalt, to: root, castsShadow: false)

        // Car parks: asphalt, bay lines, cars.
        var lots = VenueMesh()
        var lines = VenueMesh()
        var cars: [VenueMesh] = Array(repeating: VenueMesh(), count: Self.carColors.count)
        var generator = SeededGenerator(seed: 21)
        for lot in spec.parking {
            let ring = VenuePolygon.counterClockwise(ground(lot.polygon))
            lots.addFlatPolygon(ring, height: Self.roadLevel + 0.01)
            addBays(of: lot, ring: ring, lines: &lines, cars: &cars, generator: &generator)
        }
        add(lots, material: look.asphalt, to: root, castsShadow: false)
        add(lines, material: look.paint, to: root, castsShadow: false)
        add(dashes, material: look.paint, to: root, castsShadow: false)
        for (index, mesh) in cars.enumerated() {
            add(mesh, material: look.carPaint(Self.carColors[index]), to: root, castsShadow: true)
        }

        root.addChildNode(makeTrees())
        return root
    }

    private static let carColors: [UIColor] = [
        UIColor(white: 0.12, alpha: 1),
        UIColor(white: 0.90, alpha: 1),
        UIColor(red: 0.62, green: 0.64, blue: 0.68, alpha: 1),
        UIColor(red: 0.62, green: 0.14, blue: 0.16, alpha: 1),
        UIColor(red: 0.16, green: 0.28, blue: 0.52, alpha: 1),
    ]

    private func addDashes(along path: [GroundPoint], to mesh: inout VenueMesh) {
        let dash = 3.0, gap = 5.0
        var carry = 0.0
        for i in 0..<(path.count - 1) {
            let a = path[i], b = path[i + 1]
            let length = simd_length(b - a)
            guard length > 0 else { continue }
            let direction = (b - a) / length
            var at = carry
            while at + dash <= length {
                mesh.addLine(from: a + direction * at, to: a + direction * (at + dash), width: 0.25, height: Self.markLevel)
                at += dash + gap
            }
            carry = max(0, at - length)
        }
    }

    /// Two rows of bays along the first edge of the lot, an aisle between them; a car in some.
    private func addBays(of lot: VenueSceneSpec.Parking, ring: [GroundPoint], lines: inout VenueMesh, cars: inout [VenueMesh], generator: inout SeededGenerator) {
        guard ring.count >= 4 else { return }
        // Bilinear over the first four corners: (s along the first edge, t across it).
        let p0 = ring[0], p1 = ring[1], p2 = ring[2], p3 = ring[3]
        func at(_ s: Double, _ t: Double) -> GroundPoint {
            let bottom = p0 + (p1 - p0) * s, top = p3 + (p2 - p3) * s
            return bottom + (top - bottom) * t
        }
        let rowLength = simd_length(p1 - p0)
        let bays = max(1, Int((rowLength / 2.6).rounded()))
        let occupancy = min(1, max(0, lot.occupancy ?? 0.55))
        let forward = simd_normalize(p1 - p0)
        let depth = simd_length(p3 - p0)
        for (low, high) in [(0.04, 0.40), (0.60, 0.96)] {
            // A line across the row at every bay boundary, and one along each edge of the row.
            for bay in 0...bays {
                let s = Double(bay) / Double(bays)
                lines.addLine(from: at(s, low), to: at(s, high), width: 0.12, height: Self.markLevel)
            }
            lines.addLine(from: at(0, low), to: at(1, low), width: 0.12, height: Self.markLevel)
            lines.addLine(from: at(0, high), to: at(1, high), width: 0.12, height: Self.markLevel)
            for bay in 0..<bays where Double.random(in: 0..<1, using: &generator) < occupancy {
                let s = (Double(bay) + 0.5) / Double(bays)
                let middle = at(s, (low + high) / 2)
                // Nose out, a little off true like parked cars are.
                let jitter = Double.random(in: -0.06..<0.06, using: &generator)
                let across = GroundPoint(-forward.y, forward.x)
                let heading = simd_normalize(across * (low < 0.5 ? -1 : 1) + forward * jitter)
                let colorIndex = Int.random(in: 0..<cars.count, using: &generator)
                addCar(at: middle, heading: heading, bay: min(rowLength / Double(bays), depth * (high - low)), to: &cars[colorIndex])
            }
        }
    }

    private func addCar(at center: GroundPoint, heading: GroundPoint, bay: Double, to mesh: inout VenueMesh) {
        let scale = min(1, bay / 2.6)
        mesh.addBox(center: center, forward: heading, length: 4.3, width: 1.8 * scale, base: Self.markLevel, height: 0.8)
        mesh.addBox(center: center - heading * 0.2, forward: heading, length: 2.2, width: 1.6 * scale, base: Self.markLevel + 0.8, height: 0.55)
    }

    /// Trees along the roads, a few dozen triangles each, merged by material: two draw calls.
    private func makeTrees() -> SCNNode {
        var generator = SeededGenerator(seed: 33)
        let building = VenuePolygon.counterClockwise(plan.outlineCoordinates.map(ground))
        let roads = spec.roads.map { (path: VenuePolygon.smoothed(ground($0.path)), half: $0.widthMeters / 2) }
        let lots = spec.parking.map { VenuePolygon.counterClockwise(ground($0.polygon)) }
        var candidates: [(spot: GroundPoint, scale: Double)] = []
        for road in roads {
            let path = road.path
            for i in 0..<(path.count - 1) {
                let a = path[i], b = path[i + 1]
                let length = simd_length(b - a)
                guard length > 1 else { continue }
                let direction = (b - a) / length
                let left = GroundPoint(-direction.y, direction.x)
                var along = Double.random(in: 4..<12, using: &generator)
                while along < length {
                    for side in [-1.0, 1.0] where Bool.random(using: &generator) {
                        let spot = a + direction * along + left * side * (road.half + Double.random(in: 4..<7, using: &generator))
                        // Not on another road, in a car park or against the building, and not far out.
                        let clearOfRoads = roads.allSatisfy { Self.distance(from: spot, to: $0.path) > $0.half + 3 }
                        let clearOfLots = lots.allSatisfy { !Self.contains($0, spot) && Self.distance(from: spot, toRing: $0) > 4 }
                        let clearOfBuilding = Self.distance(from: spot, toRing: building) > 14
                        guard clearOfRoads, clearOfLots, clearOfBuilding, simd_length(spot) < 190 else { continue }
                        candidates.append((spot, Double.random(in: 0.8..<1.4, using: &generator)))
                    }
                    along += Double.random(in: 11..<20, using: &generator)
                }
            }
        }
        // The nearest to the building first, a few metres apart, up to a cap: the trees you see, not the ones far out.
        var trunks = VenueMesh(), crowns = VenueMesh()
        var placed: [GroundPoint] = []
        for candidate in candidates.sorted(by: { simd_length($0.spot) < simd_length($1.spot) }) where placed.count < Self.maxTrees {
            guard placed.allSatisfy({ simd_distance($0, candidate.spot) > 7 }) else { continue }
            placed.append(candidate.spot)
            let s = candidate.scale
            trunks.addBox(center: candidate.spot, forward: GroundPoint(1, 0), length: 0.5 * s, width: 0.5 * s, base: Self.roadLevel, height: 2.6 * s)
            crowns.addBall(center: candidate.spot, height: Self.roadLevel + 4.6 * s, radius: 2.4 * s, stretch: 1.15)
        }
        let group = SCNNode()
        group.name = "trees"
        add(trunks, material: look.trunk, to: group, castsShadow: true)
        add(crowns, material: look.foliage, to: group, castsShadow: true)
        return group
    }

    // MARK: Building

    /// The building: the plinth, a volume per hall with its roof, the glazed facade, a lantern and
    /// a few units on each roof. With a supplied `.usdz` this is replaced by the model.
    func makeBuilding() -> SCNNode {
        let root = SCNNode()
        root.name = "building"
        let outline = VenuePolygon.counterClockwise(plan.outlineCoordinates.map(ground))

        // The plinth is the outline grown by the paving all round.
        let plinth = extrude(VenuePolygon.offset(outline, by: 4.5), from: 0, height: Self.slab)
        plinth.geometry?.materials = [look.apron, look.apron, look.apron]
        root.addChildNode(plinth)

        // Halls: a volume each, dark under a tinted roof. The facade skins the outline over them.
        let halls: [(ring: [GroundPoint], height: Double, hue: CGFloat)] = plan.zones.isEmpty
            ? [(outline, plan.heightMeters, VenueStyle.zoneHue(index: 0))]
            : plan.zones.enumerated().map { index, zone in
                (VenuePolygon.counterClockwise(zone.polygon.map { ground($0.coordinate) }), zone.heightMeters, VenueStyle.zoneHue(index: index))
            }
        var units = VenueMesh()
        for hall in halls {
            let top = Self.slab + hall.height
            let roof = look.roof(hue: hall.hue)
            let volume = extrude(hall.ring, from: Self.slab, height: hall.height)
            volume.geometry?.materials = [roof, roof, look.darkWall]
            root.addChildNode(volume)

            // A raised lantern over the middle of the roof.
            let centre = VenuePolygon.centroid(hall.ring)
            let inner = hall.ring.map { centre + ($0 - centre) * 0.5 }
            let lantern = extrude(inner, from: top, height: 1.5)
            lantern.geometry?.materials = [look.lantern, look.lantern, look.cladding]
            root.addChildNode(lantern)

            // Rooftop units near the edge, turned along the hall's first edge.
            let direction = hall.ring.count > 1 ? simd_normalize(hall.ring[1] - hall.ring[0]) : GroundPoint(1, 0)
            for corner in hall.ring.prefix(3) {
                units.addBox(center: centre + (corner - centre) * 0.78, forward: direction, length: 3.4, width: 2.2, base: top, height: 1.3)
            }
        }
        add(units, material: look.equipment, to: root, castsShadow: true)

        // Facade: a solid base, a band of glass, and a fascia up to the roof edge.
        var base = VenueMesh(), glass = VenueMesh(), fascia = VenueMesh()
        let glassLow = Self.slab + 1.2
        let glassHigh = roofTop - 1.5
        for i in outline.indices {
            let a = outline[i], b = outline[(i + 1) % outline.count]
            guard simd_length(b - a) > 0.5 else { continue }
            let outward = VenuePolygon.outward(from: a, to: b)
            // A hair out from the hall's wall, so the two never fight over the same pixels.
            let shift = outward * 0.06
            base.addWall(from: a + shift, to: b + shift, low: Self.slab, high: glassLow, outward: outward, uvMetres: 1)
            glass.addWall(from: a + shift, to: b + shift, low: glassLow, high: glassHigh, outward: outward,
                          uvMetres: VenueSceneLook.paneMeters * VenueSceneLook.panesPerTexture)
            fascia.addWall(from: a + shift, to: b + shift, low: glassHigh, high: roofTop + 0.35, outward: outward, uvMetres: 1)
        }
        add(base, material: look.cladding, to: root, castsShadow: true)
        add(glass, material: look.glass, to: root, castsShadow: true)
        add(fascia, material: look.cladding, to: root, castsShadow: true)
        add(makeCanopy(outline: outline), material: look.cladding, to: root, castsShadow: true)
        return root
    }

    /// A flat canopy on two posts over the middle of the wall that faces the forecourt (the first
    /// `plazas` entry), so the building has a front. Nothing without a forecourt.
    private func makeCanopy(outline: [GroundPoint]) -> VenueMesh {
        var canopy = VenueMesh()
        guard let plaza = spec.plazas.first else { return canopy }
        let front = VenuePolygon.centroid(ground(plaza.polygon))
        // The longest wall among those nearest the forecourt.
        var best: (a: GroundPoint, b: GroundPoint, score: Double)?
        for i in outline.indices {
            let a = outline[i], b = outline[(i + 1) % outline.count]
            let length = simd_length(b - a)
            guard length > 12 else { continue }
            let score = simd_distance((a + b) / 2, front) - length * 0.5
            if best == nil || score < best!.score { best = (a, b, score) }
        }
        guard let wall = best else { return canopy }
        let along = simd_normalize(wall.b - wall.a)
        let outward = VenuePolygon.outward(from: wall.a, to: wall.b)
        let reach = 5.5, span = 14.0
        let middle = (wall.a + wall.b) / 2 + outward * (reach / 2 + 0.06)
        canopy.addBox(center: middle, forward: along, length: span, width: reach, base: Self.slab + 4.3, height: 0.4)
        for side in [-1.0, 1.0] {
            let post = middle + along * (side * (span / 2 - 0.5)) + outward * (reach / 2 - 0.5)
            canopy.addBox(center: post, forward: along, length: 0.4, width: 0.4, base: Self.slab, height: 4.3)
        }
        return canopy
    }

    // MARK: Pieces

    private func add(_ mesh: VenueMesh, material: SCNMaterial, to parent: SCNNode, castsShadow: Bool) {
        guard !mesh.isEmpty else { return }
        let geometry = mesh.geometry()
        geometry.firstMaterial = material
        let node = SCNNode(geometry: geometry)
        node.castsShadow = castsShadow
        parent.addChildNode(node)
    }

    /// A prism over `ring` (counter-clockwise, metres) from `base` up by `height`. Materials:
    /// front cap, back cap, sides.
    private func extrude(_ ring: [GroundPoint], from base: Double, height: Double) -> SCNNode {
        let path = UIBezierPath()
        for (index, point) in ring.enumerated() {
            let cg = CGPoint(x: point.x, y: point.y)
            if index == 0 { path.move(to: cg) } else { path.addLine(to: cg) }
        }
        path.close()
        path.flatness = 0.05
        let node = SCNNode(geometry: SCNShape(path: path, extrusionDepth: height))
        // A shape lies in x/y and is extruded along z; turned onto its back, y is north and z is up,
        // centred on y = 0 after the turn: lift it by half its height to stand it on `base`.
        node.eulerAngles.x = -.pi / 2
        node.position.y = Float(base + height / 2)
        return node
    }

    private static func distance(from point: GroundPoint, to path: [GroundPoint]) -> Double {
        var best = Double.infinity
        for i in 0..<(path.count - 1) { best = min(best, distance(from: point, a: path[i], b: path[i + 1])) }
        return best
    }

    private static func distance(from point: GroundPoint, toRing ring: [GroundPoint]) -> Double {
        var best = Double.infinity
        for i in ring.indices { best = min(best, distance(from: point, a: ring[i], b: ring[(i + 1) % ring.count])) }
        return best
    }

    private static func distance(from point: GroundPoint, a: GroundPoint, b: GroundPoint) -> Double {
        let d = b - a
        let lengthSquared = simd_length_squared(d)
        let t = lengthSquared > 0 ? min(1, max(0, simd_dot(point - a, d) / lengthSquared)) : 0
        return simd_distance(point, a + d * t)
    }

    private static func contains(_ ring: [GroundPoint], _ point: GroundPoint) -> Bool {
        var inside = false
        var j = ring.count - 1
        for i in ring.indices {
            let a = ring[i], b = ring[j]
            if (a.y > point.y) != (b.y > point.y), point.x < (b.x - a.x) * (point.y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
            j = i
        }
        return inside
    }
}
