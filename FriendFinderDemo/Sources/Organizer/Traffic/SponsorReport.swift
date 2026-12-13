import Foundation

/// The report an organizer hands to a sponsor ("Sponsor demo", no real brand).
///
/// DEMO DATA, always labelled "Exemplu: date demonstrative". For the default zone the figures are
/// the example the owner supplied (5 days, 64.000 passed, 18.500 stopped for 6 minutes on average,
/// daily peak 21:00-23:00, 9.200 coupons). Any other zone is scaled from it by the visits of the
/// crowd model, with a stop rate and a stay that depend on the kind of place: a model, not a
/// measurement. Decision 42 stands: numbers only, and a number under 10 shows "sub 10".
struct SponsorReport: Sendable, Equatable {
    /// The owner's example figures.
    enum Example {
        static let days = 5
        static let passed = 64_000
        static let stopped = 18_500
        static let averageMinutes = 6
        static let coupons = 9_200
        /// Phones lit at the sponsored drop, as a share of those who stopped: an invented ratio.
        static let litShare = 0.85
    }

    struct Hour: Sendable, Equatable {
        /// 16...25, where 24 and 25 are after midnight.
        let hour: Int
        /// People who stopped in that hour, on an average day.
        let people: Int
        let isPeak: Bool
        var label: String { String(format: "%02d", hour % 24) }
    }

    struct Zone: Sendable, Equatable, Identifiable {
        let id: String
        let name: String
        let passed: Int
        let stopped: Int
        var stopShare: Double { passed > 0 ? Double(stopped) / Double(passed) : 0 }
    }

    let zone: Zone
    let kind: TrafficKind
    let days: Int
    let averageMinutes: Int
    let lit: Int
    let coupons: Int
    let hours: [Hour]
    /// "21:00–23:00"
    let peakWindow: String
    /// The chosen zone first, then two others of a similar size.
    let comparison: [Zone]

    var passed: Int { zone.passed }
    var stopped: Int { zone.stopped }
    var stopShare: Double { zone.stopShare }
    /// Of 100 who stopped, how many used a coupon.
    var couponShare: Double { stopped > 0 ? Double(coupons) / Double(stopped) : 0 }

    // MARK: Building

    /// Places that can carry a stand: everything except the toilets.
    static func candidates(in traffic: CrowdTraffic) -> [TrafficPlace] {
        traffic.places.filter { $0.kind != .toilets }
    }

    static func make(traffic: CrowdTraffic, place index: Int) -> SponsorReport {
        let reference = traffic.sponsorDefault
        let last = CrowdTraffic.lastMinute
        let referenceVisits = Double(max(1, traffic.visitsToday(reference, minute: last)))

        func zone(_ i: Int) -> Zone {
            let p = traffic.places[i]
            if i == reference {
                return Zone(id: p.id, name: p.name, passed: Example.passed, stopped: Example.stopped)
            }
            let passed = max(0, Int((Double(Example.passed) * Double(traffic.visitsToday(i, minute: last)) / referenceVisits / 100).rounded()) * 100)
            let stopped = Int((Double(passed) * stopShare(of: p)).rounded())
            return Zone(id: p.id, name: p.name, passed: passed, stopped: stopped)
        }

        let chosen = zone(index)
        let place = traffic.places[index]
        let others = candidates(in: traffic)
            .map(\.index)
            .filter { $0 != index }
            .map(zone)
            .sorted { distance($0.passed, chosen.passed) < distance($1.passed, chosen.passed) }
        let isReference = index == reference
        let hours = hourly(stoppedPerDay: Double(chosen.stopped) / Double(Example.days))
        return SponsorReport(
            zone: chosen, kind: place.kind, days: Example.days,
            averageMinutes: isReference ? Example.averageMinutes : averageMinutes(of: place),
            lit: Int((Double(chosen.stopped) * Example.litShare / 100).rounded()) * 100,
            coupons: isReference ? Example.coupons
                : Int((Double(chosen.stopped) * Double(Example.coupons) / Double(Example.stopped) / 10).rounded()) * 10,
            hours: hours.hours, peakWindow: hours.window,
            comparison: [chosen] + others.prefix(2)
        )
    }

    private static func distance(_ a: Int, _ b: Int) -> Double {
        abs(log(Double(max(a, 1))) - log(Double(max(b, 1))))
    }

    /// Of 100 who pass, how many stop, by kind of place (a model), with a small steady spread.
    private static func stopShare(of place: TrafficPlace) -> Double {
        let base: Double = switch place.kind {
        case .stage: 0.22
        case .hall: 0.25
        case .food: 0.32
        case .entrance: 0.07
        case .bar: 0.36
        case .toilets: 0.05
        }
        let spread = Double(place.id.unicodeScalars.reduce(0) { $0 + Int($1.value) } % 5 - 2) * 0.01
        return base + spread
    }

    /// A stop is at least 2 minutes in the zone, so no mean is under 3.
    private static func averageMinutes(of place: TrafficPlace) -> Int {
        switch place.kind {
        case .stage, .hall: 9
        case .food: 7
        case .entrance: 3
        case .bar: 5
        case .toilets: 3
        }
    }

    /// Stops by hour from 16:00 to 02:00: the evening's attendance curve (squared, so the peak
    /// reads), shared by every zone. The peak window is the best 2 hours in a row.
    private static func hourly(stoppedPerDay: Double) -> (hours: [Hour], window: String) {
        let hours = Array(16...25)
        let weights = hours.map { h -> Double in
            let a = Double(CrowdField.attendance(at: Float(h) + 0.5))
            return a * a
        }
        let sum = weights.reduce(0, +)
        var bestStart = 0
        for i in 0..<(hours.count - 1) where weights[i] + weights[i + 1] > weights[bestStart] + weights[bestStart + 1] { bestStart = i }
        let list = hours.indices.map { i in
            Hour(hour: hours[i], people: Int((stoppedPerDay * weights[i] / sum / 10).rounded()) * 10,
                 isPeak: i == bestStart || i == bestStart + 1)
        }
        let from = hours[bestStart] % 24, to = (hours[bestStart] + 2) % 24
        return (list, String(format: "%02d:00–%02d:00", from, to))
    }
}
