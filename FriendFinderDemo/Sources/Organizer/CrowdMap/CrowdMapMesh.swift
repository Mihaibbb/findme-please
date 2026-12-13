import Foundation

/// What the presenter sets for the "Rețea" layer.
struct MeshSettings: Equatable, Sendable {
    /// Share of the people who have the app, 0.05...0.60.
    var adoption: Double = 0.40
    /// Bluetooth range in metres, 10...50.
    var rangeMetres: Double = 40
    var you: CrowdPoint
    var friend: CrowdPoint
    /// The simulated minute whose crowd the phones are drawn from.
    var minute: Int = 310
    var seed: UInt64 = 7_001
}

/// One run of the simulated search. A SIMULATION: the phones are drawn at random from the
/// crowd counts at the chosen share, and the request moves from phone to phone the way the
/// engine's relay rule lets it (see `decide` below). Deterministic for given settings.
struct MeshResult: Sendable {
    /// Phone 0 is "Tu", phone 1 is "Prieten".
    var x: [Float] = [], y: [Float] = []
    /// Hops from "Tu"; -1 when the request never reached the phone.
    var hop: [Int8] = []
    /// Seconds after sending at which the phone has the request.
    var arrival: [Float] = []
    var parent: [Int32] = []
    /// 0 plain, 1 saw the friend in the last 10 minutes, 2 has signal.
    var kind: [UInt8] = []
    /// The phones the wave turns blue (reached, not orange or green), in the order it reaches them,
    /// and their arrival seconds in the same order: the wave layer draws a prefix.
    var waveOrder: [Int32] = []
    var waveArrival: [Float] = []
    var reachedCount = 0
    var delivered = false
    var target = -1
    var path: [Int] = []
    var hops = 0
    var seconds: Double = 0
    var lastArrival: Float = 0
    var capped = false
    var reachedShare: Double { x.isEmpty ? 0 : Double(reachedCount) / Double(x.count) }
}

enum CrowdMapMesh {
    /// The engine's origin TTL (MeshConfig.originTTL, WIRE_FORMAT section 1): 7.
    static let originTTL = 7
    /// MeshConfig.highDegreeThreshold.
    static let highDegree = 6
    /// A friend counts as "seen recently" for phones within the range plus this many metres.
    static let seenMarginMetres: Float = 40
    /// Inside a building people have moved less far in ten minutes (an assumption).
    static let seenMarginBuildingMetres: Float = 10
    /// Share of those phones that really saw the friend.
    static let seenShare: Float = 0.45
    /// Share of the phones with a mobile signal.
    static let signalShare: Float = 0.04
    static let maxPhones = 40_000
    /// Per hop, besides the relay delay: a connection write and a notification (an assumption).
    static let linkMillis: Float = 80

    /// The engine's relay rule for a plain broadcast (RelayController.decide): the TTL a phone
    /// sends on with, or nil when it does not relay.
    static func decide(receivedTTL: Int, degree: Int) -> Int? {
        let cap = min(receivedTTL, originTTL)
        if cap <= 1 { return nil }
        let limit: Int
        if degree >= highDegree { limit = max(2, min(cap, 5)) }
        else if degree <= 2 { limit = cap }
        else { limit = max(2, min(cap, 6)) }
        return limit - 1
    }

    /// Mean relay jitter by degree (MeshConfig ranges, in ms) plus the link cost.
    static func delay(degree: Int) -> Float {
        let mean: Float = switch degree {
        case 0...2: 25
        case 3...5: 105
        case 6...9: 130
        default: 160
        }
        return (mean + linkMillis) / 1000
    }

    static func run(field: CrowdField, settings: MeshSettings) -> MeshResult {
        var result = MeshResult()
        var rng = CrowdRandom(seed: settings.seed)
        var xs: [Float] = [settings.you.x, settings.friend.x]
        var ys: [Float] = [settings.you.y, settings.friend.y]
        let zones = field.layout.zones, ground = field.layout.ground
        var cap = false
        outer: for (i, cell) in field.cells.enumerated() {
            let people = Float(field.count(minute: settings.minute, cell: i))
            guard Int32(people) >= CrowdField.reportingThreshold else { continue }
            let exact = people * Float(settings.adoption)
            var n = Int(exact)
            if rng.unit() < exact - Float(n) { n += 1 }
            for _ in 0..<n {
                if xs.count >= maxPhones { cap = true; break outer }
                guard let p = CrowdField.samplePoint(cell: cell, size: field.cellSize, zones: zones, ground: ground, rng: &rng) else { continue }
                xs.append(p.x); ys.append(p.y)
            }
        }
        let count = xs.count
        result.x = xs; result.y = ys; result.capped = cap

        // Kinds: orange near the friend, a few green.
        let seen = Float(settings.rangeMetres) + (field.layout.isDemoLayout ? seenMarginMetres : seenMarginBuildingMetres)
        var kind = [UInt8](repeating: 0, count: count)
        for i in 2..<count {
            let dx = xs[i] - settings.friend.x, dy = ys[i] - settings.friend.y
            if (dx * dx + dy * dy).squareRoot() <= seen, rng.unit() < seenShare { kind[i] = 1 }
            else if rng.unit() < signalShare { kind[i] = 2 }
        }
        result.kind = kind

        // Spatial hash, cell = range.
        let range = Float(settings.rangeMetres)
        let minX = xs.min() ?? 0, minY = ys.min() ?? 0
        let gw = Int((((xs.max() ?? 0) - minX) / range).rounded(.down)) + 1
        let gh = Int((((ys.max() ?? 0) - minY) / range).rounded(.down)) + 1
        var gridCount = [Int32](repeating: 0, count: gw * gh + 1)
        var cellOf = [Int32](repeating: 0, count: count)
        for i in 0..<count {
            let g = Int((ys[i] - minY) / range) * gw + Int((xs[i] - minX) / range)
            cellOf[i] = Int32(g)
            gridCount[g + 1] += 1
        }
        for g in 0..<(gw * gh) { gridCount[g + 1] += gridCount[g] }
        var fill = gridCount
        var order = [Int32](repeating: 0, count: count)
        for i in 0..<count { let g = Int(cellOf[i]); order[Int(fill[g])] = Int32(i); fill[g] += 1 }

        var hop = [Int8](repeating: -1, count: count)
        var arrival = [Float](repeating: 0, count: count)
        var parent = [Int32](repeating: -1, count: count)
        var rx = [Int8](repeating: 0, count: count)
        var queue = [Int32](); queue.reserveCapacity(count)
        hop[0] = 0; rx[0] = Int8(originTTL); queue.append(0)
        var head = 0
        var fresh: [Int32] = []
        let r2 = range * range
        var reached = 1
        while head < queue.count {
            let u = Int(queue[head]); head += 1
            let ux = xs[u], uy = ys[u]
            let gx = Int((ux - minX) / range), gy = Int((uy - minY) / range)
            // Neighbours within range, and the ones not yet reached.
            var degree = 0
            fresh.removeAll(keepingCapacity: true)
            for ny in max(0, gy - 1)...min(gh - 1, gy + 1) {
                for nx in max(0, gx - 1)...min(gw - 1, gx + 1) {
                    let g = ny * gw + nx
                    for k in Int(gridCount[g])..<Int(gridCount[g + 1]) {
                        let v = Int(order[k])
                        if v == u { continue }
                        let dx = xs[v] - ux, dy = ys[v] - uy
                        if dx * dx + dy * dy <= r2 {
                            degree += 1
                            if hop[v] < 0 { fresh.append(Int32(v)) }
                        }
                    }
                }
            }
            // "Tu" sends with the origin TTL; every other phone by the relay rule.
            let sendTTL: Int? = u == 0 ? originTTL : decide(receivedTTL: Int(rx[u]), degree: degree)
            guard let sendTTL else { continue }
            let step = u == 0 ? 0.03 : delay(degree: degree)
            for v32 in fresh {
                let v = Int(v32)
                hop[v] = hop[u] + 1
                parent[v] = Int32(u)
                rx[v] = Int8(sendTTL)
                arrival[v] = arrival[u] + step + 0.02 * Float(v % 5) / 4
                queue.append(v32)
                reached += 1
            }
        }
        result.hop = hop; result.arrival = arrival; result.parent = parent
        result.reachedCount = reached
        var wave: [(Float, Int32)] = []
        wave.reserveCapacity(reached)
        for i in 2..<count where hop[i] >= 0 && kind[i] == 0 { wave.append((arrival[i], Int32(i))) }
        wave.sort { $0.0 < $1.0 }
        result.waveOrder = wave.map(\.1)
        result.waveArrival = wave.map(\.0)
        result.lastArrival = arrival.enumerated().filter { hop[$0.offset] >= 0 }.map(\.element).max() ?? 0

        // Delivered when the friend, or a phone that saw the friend recently, got the request.
        var best = -1
        for i in 1..<count where hop[i] >= 0 && (i == 1 || kind[i] == 1) {
            if best < 0 || arrival[i] < arrival[best] { best = i }
        }
        if best >= 0 {
            result.delivered = true
            result.target = best
            var chain: [Int] = []
            var cur = best
            while cur >= 0 { chain.append(cur); cur = Int(parent[cur]) }
            result.path = chain.reversed()
            result.hops = Int(hop[best])
            result.seconds = Double(arrival[best])
        }
        return result
    }
}
