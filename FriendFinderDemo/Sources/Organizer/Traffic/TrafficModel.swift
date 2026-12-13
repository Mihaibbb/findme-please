import Foundation

// The numbers behind "Trafic" and "Raport sponsor": places read from the same crowd field as the
// organizer's live map, so the three screens agree at the same simulated minute.
//
// DEMO DATA: nothing here is measured. A place follows the count of a zone of the map (the zone
// itself, or a bar, toilets or entrance that takes a share of it, a few minutes before or after).
// Waits and visits are a model. Decision 42 stands: numbers, never persons; under 10 people the
// screens say "sub 10". Plain Foundation, so a script can run it without the app.

/// The three pages of the organizer's map screen.
enum OrganizerMapSection: String, CaseIterable, Identifiable {
    case map, traffic, sponsor
    var id: String { rawValue }
}

enum TrafficRules {
    /// A place with fewer people shows "sub 10", and so does every number built on it.
    static let minimumShown = 10
    /// The share of the capacity that raises the alert.
    static let alertShare = 0.90
    /// The share of the capacity people stand in without waiting; only the rest is a queue.
    static let freeFlowShare = 0.40
    /// The trend covers the last 30 minutes, one point every 5.
    static let trendMinutes = 30
}

enum TrafficKind: String, Sendable {
    case stage, hall, food, entrance, bar, toilets

    /// Where a queue makes sense: the wait is estimated only for these.
    var hasQueue: Bool { self == .bar || self == .toilets || self == .entrance }
    /// A bar or toilets: a point that takes a share of a zone, not a zone.
    var isService: Bool { self == .bar || self == .toilets }

    var symbol: String {
        switch self {
        case .stage: "music.mic"
        case .hall: "building.2"
        case .food: "fork.knife"
        case .entrance: "door.left.hand.open"
        case .bar: "wineglass"
        case .toilets: "toilet"
        }
    }

    init(zone: CrowdZoneKind) {
        switch zone {
        case .stage, .beach: self = .stage
        case .food: self = .food
        case .entrance: self = .entrance
        case .hall: self = .hall
        }
    }
}

struct TrafficPlace: Identifiable, Sendable, Equatable {
    let index: Int
    let id: String
    let name: String
    let kind: TrafficKind
    /// The zone of the layout this place follows, and the part of its people that are here.
    let host: Int
    let share: Double
    /// Minutes behind the zone (negative: ahead of it, as an entrance is).
    let delay: Int
    /// People it holds without being overfull: a hall's from the venue file, the others modelled.
    let capacity: Int
    /// The mean stay in minutes, for the visits.
    let dwellMinutes: Int
    /// People served a minute where there is a queue.
    let servedPerMinute: Double?
}

/// Places, counts, visits and waits for one crowd field, built once.
final class CrowdTraffic: Sendable {
    let places: [TrafficPlace]
    /// The place the owner's example sponsor figures are about.
    let sponsorDefault: Int
    private let series: [[Int32]]
    private let visits: [[Int32]]
    static let lastMinute = CrowdField.minuteCount - 1

    private struct Blueprint {
        let id: String
        let name: String
        let kind: TrafficKind
        let host: String
        let share: Double
        let delay: Int
        /// How full it is when its zone is at its day peak (at the layout's default peak).
        let fill: Double
        let dwell: Int
        let perMinute: Double?
    }

    private static func services(for layoutID: String) -> [Blueprint] {
        func bar(_ id: String, _ name: String, _ host: String, _ share: Double, _ fill: Double) -> Blueprint {
            Blueprint(id: id, name: name, kind: .bar, host: host, share: share, delay: 5, fill: fill, dwell: 7, perMinute: 4)
        }
        func wc(_ id: String, _ name: String, _ host: String, _ share: Double, _ fill: Double) -> Blueprint {
            Blueprint(id: id, name: name, kind: .toilets, host: host, share: share, delay: 14, fill: fill, dwell: 5, perMinute: 2.5)
        }
        switch layoutID {
        case "nibiru":
            return [
                bar("bar-nord", "Bar Nord", "main", 0.004, 1.1),
                bar("bar-beach", "Bar Beach", "beach", 0.014, 0.86),
                bar("bar-scena2", "Bar Scena 2", "scena2", 0.008, 0.8),
                wc("wc-main", "Toalete Main Stage", "main", 0.0015, 0.92),
                wc("wc-food", "Toalete Food court", "food", 0.008, 0.7),
                wc("wc-beach", "Toalete Beach", "beach", 0.006, 0.78),
            ]
        case "halo-events":
            return [
                bar("bar-nexus", "Bar Nexus", "nexus", 0.045, 0.96),
                bar("bar-glow", "Bar Glow", "glow", 0.1, 0.8),
                wc("wc-nexus", "Toalete Nexus", "nexus", 0.025, 0.85),
                wc("wc-aura", "Toalete Aura", "aura", 0.05, 0.75),
                Blueprint(id: "acces-auto", name: "Acces auto", kind: .entrance, host: "nexus", share: 0.06, delay: -50,
                          fill: 0.8, dwell: 4, perMinute: 45),
            ]
        default:
            return []
        }
    }

    /// The zone the example sponsor figures belong to, by id.
    private static func sponsorZone(for layoutID: String) -> String {
        layoutID == "halo-events" ? "aura" : "food"
    }

    /// `realCapacity`: capacities that come from a venue file, by zone id (halls).
    init(field: CrowdField, realCapacity: [String: Int] = [:]) {
        let layout = field.layout
        let n = CrowdField.minuteCount
        let hosts: [[Int32]] = layout.zones.indices.map { z in (0..<n).map { Int32(field.zoneCount(z, minute: $0)) } }
        // Counts grow with the peak the presenter sets; the capacities do not.
        let scale = Double(layout.defaultPeak) / Double(max(1, field.peak))
        func hostPeak(_ z: Int) -> Double { Double(hosts[z].max() ?? 0) * scale }
        func nice(_ v: Double) -> Int {
            let step = v < 100 ? 5.0 : (v < 1000 ? 10.0 : 50.0)
            return max(20, Int((v / step).rounded()) * Int(step))
        }

        var made: [TrafficPlace] = []
        var counts: [[Int32]] = []
        for (z, zone) in layout.zones.enumerated() {
            let kind = TrafficKind(zone: zone.kind)
            let fill: Double = switch kind {
            case .stage: 0.85
            case .food: 0.8
            case .entrance: 0.75
            default: 0.85
            }
            made.append(TrafficPlace(
                index: made.count, id: zone.id, name: zone.name, kind: kind, host: z, share: 1, delay: 0,
                capacity: realCapacity[zone.id] ?? nice(hostPeak(z) / fill), dwellMinutes: zone.dwellMinutes,
                servedPerMinute: kind == .entrance ? 45 : nil
            ))
            counts.append(hosts[z])
        }
        for blueprint in Self.services(for: layout.id) {
            guard let z = layout.zones.firstIndex(where: { $0.id == blueprint.host }) else { continue }
            made.append(TrafficPlace(
                index: made.count, id: blueprint.id, name: blueprint.name, kind: blueprint.kind, host: z,
                share: blueprint.share, delay: blueprint.delay,
                capacity: nice(hostPeak(z) * blueprint.share / blueprint.fill),
                dwellMinutes: blueprint.dwell, servedPerMinute: blueprint.perMinute
            ))
            counts.append((0..<n).map { m in
                Int32((Double(hosts[z][min(max(m - blueprint.delay, 0), n - 1)]) * blueprint.share).rounded())
            })
        }

        // Visits so far: those who arrived, plus those who replaced the ones who left.
        var cumulative: [[Int32]] = []
        for (i, place) in made.enumerated() {
            var total = 0.0
            var row = [Int32](repeating: 0, count: n)
            let dwell = Double(max(1, place.dwellMinutes))
            for m in 0..<n {
                let now = Double(counts[i][m])
                let before = m > 0 ? Double(counts[i][m - 1]) : 0
                total += max(0, now - before) + before / dwell
                row[m] = Int32(total.rounded())
            }
            cumulative.append(row)
        }

        places = made
        series = counts
        visits = cumulative
        let zoneID = Self.sponsorZone(for: layout.id)
        sponsorDefault = made.firstIndex { $0.id == zoneID } ?? 0
    }

    // MARK: Reading

    private func at(_ minute: Int) -> Int { min(max(minute, 0), Self.lastMinute) }

    func count(_ place: Int, minute: Int) -> Int { Int(series[place][at(minute)]) }

    /// People now as a share of the capacity, not capped: the alert reads it.
    func rawFill(_ place: Int, minute: Int) -> Double {
        Double(count(place, minute: minute)) / Double(max(1, places[place].capacity))
    }

    /// For the bar: 0...1.
    func fill(_ place: Int, minute: Int) -> Double { min(1, rawFill(place, minute: minute)) }

    func visitsToday(_ place: Int, minute: Int) -> Int { Int(visits[place][at(minute)]) }

    /// The last 30 minutes, one point every 5; a point under the shown minimum is 0.
    func trend(_ place: Int, minute: Int) -> [Int] {
        stride(from: -TrafficRules.trendMinutes, through: 0, by: 5).map { back in
            let v = count(place, minute: minute + back)
            return v < TrafficRules.minimumShown ? 0 : v
        }
    }

    /// Minutes of queue, `nil` where a queue makes no sense or the place has under the minimum.
    func waitMinutes(_ place: Int, minute: Int) -> Int? {
        let p = places[place]
        guard p.kind.hasQueue, let rate = p.servedPerMinute else { return nil }
        let people = count(place, minute: minute)
        guard people >= TrafficRules.minimumShown else { return nil }
        let queue = max(0, Double(people) - Double(p.capacity) * TrafficRules.freeFlowShare)
        return Int((queue / rate).rounded())
    }

    /// Place indexes, most crowded first (by the share of the capacity, then by people); the
    /// places under the shown minimum come last, by name, so their order says nothing.
    func ranked(minute: Int) -> [Int] {
        let shown = places.indices.filter { count($0, minute: minute) >= TrafficRules.minimumShown }
        let hidden = places.indices.filter { count($0, minute: minute) < TrafficRules.minimumShown }
        let top = shown.sorted { a, b in
            let fa = rawFill(a, minute: minute), fb = rawFill(b, minute: minute)
            if fa != fb { return fa > fb }
            return places[a].name < places[b].name
        }
        return top + hidden.sorted { places[$0].name < places[$1].name }
    }

    /// The place that passed the threshold the most, if any does.
    func alert(minute: Int) -> Int? {
        places.indices
            .filter { count($0, minute: minute) >= TrafficRules.minimumShown && rawFill($0, minute: minute) >= TrafficRules.alertShare }
            .max { rawFill($0, minute: minute) < rawFill($1, minute: minute) }
    }

    func busiest(minute: Int) -> Int? { ranked(minute: minute).first { count($0, minute: minute) >= TrafficRules.minimumShown } }

    /// The most visits so far, among the places where visitors choose to go (not bars or toilets).
    func mostVisited(minute: Int) -> Int? {
        places.indices
            .filter { !places[$0].kind.isService && visitsToday($0, minute: minute) >= TrafficRules.minimumShown }
            .max { visitsToday($0, minute: minute) < visitsToday($1, minute: minute) }
    }
}
