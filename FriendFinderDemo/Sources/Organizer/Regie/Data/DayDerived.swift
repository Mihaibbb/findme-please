// Copy of Tools/regie/Sources/RegieCore/Analytics/DayDerived.swift. Do not edit here: scripts/check-regie-copy.sh compares it.
import Foundation

/// Figures read off one day's counts. Pure functions of the dataset: the views never add up
/// anything themselves.
extension DayData {
    public var bucketCount: Int { present.count }

    /// The instant (minutes since the festival day's start) of bucket `k`.
    public func minute(ofBucket k: Int) -> Int { openMinute + k * bucketMinutes }

    public var minuteRange: ClosedRange<Double> { Double(openMinute)...Double(closeMinute) }

    /// The two buckets around a minute and the weight of the later one.
    private func position(of minute: Double) -> (lower: Int, upper: Int, weight: Double) {
        let raw = (minute - Double(openMinute)) / Double(bucketMinutes)
        let clamped = min(max(raw, 0), Double(bucketCount - 1))
        let lower = Int(clamped.rounded(.down))
        let upper = min(lower + 1, bucketCount - 1)
        return (lower, upper, clamped - Double(lower))
    }

    /// People inside at `minute`, between the two quarters of an hour around it, so the big
    /// number ticks instead of jumping every quarter of an hour.
    public func present(at minute: Double) -> Int {
        let p = position(of: minute)
        return Int((Double(present[p.lower]) * (1 - p.weight) + Double(present[p.upper]) * p.weight).rounded())
    }

    /// Persons in each grid cell at `minute`.
    public func heat(at minute: Double) -> [Int] {
        let p = position(of: minute)
        let a = heat[p.lower]
        let b = heat[p.upper]
        return (0..<a.count).map { Int((Double(a[$0]) * (1 - p.weight) + Double(b[$0]) * p.weight).rounded()) }
    }

    /// Persons at each place at `minute`.
    public func occupancy(at minute: Double) -> [Int] {
        let p = position(of: minute)
        return occupancy.map { Int((Double($0[p.lower]) * (1 - p.weight) + Double($0[p.upper]) * p.weight).rounded()) }
    }

    /// The bucket instant nearest to `minute`.
    public func nearestBucket(to minute: Double) -> Int {
        let raw = ((minute - Double(openMinute)) / Double(bucketMinutes)).rounded()
        return min(max(Int(raw), 0), bucketCount - 1)
    }

    /// Where the crowd is biggest over the whole day, per cell (to hide cells that never held anyone).
    public var cellsEverUsed: [Bool] {
        guard let first = heat.first else { return [] }
        var used = [Bool](repeating: false, count: first.count)
        for row in heat { for (i, n) in row.enumerated() where n > 0 { used[i] = true } }
        return used
    }

    public var peakMinute: Int { minute(ofBucket: peakBucket) }

    // MARK: Groups

    /// People who came alone (the band "1").
    public var alonePersons: Int { groups.first { $0.label == "1" }?.persons ?? 0 }
    /// People who came with at least one other person.
    public var withFriendsPersons: Int { attendance - alonePersons }
    public var averageGroupSize: Double {
        groupCount == 0 ? 0 : Double(attendance) / Double(groupCount)
    }

    // MARK: Places

    public struct HourPoint: Equatable, Identifiable, Sendable {
        public let hour: Int
        /// Mean persons at the place during that clock hour.
        public let mean: Int
        public var id: Int { hour }
    }

    /// Mean persons at a place in each clock hour of the day.
    public func hourlyOccupancy(placeIndex: Int) -> [HourPoint] {
        let row = occupancy[placeIndex]
        var points: [HourPoint] = []
        var hour = openMinute / 60
        while hour * 60 < closeMinute {
            let buckets = (0..<bucketCount).filter { minute(ofBucket: $0) / 60 == hour }
            let total = buckets.reduce(0) { $0 + row[$1] }
            points.append(HourPoint(hour: hour, mean: buckets.isEmpty ? 0 : Int((Double(total) / Double(buckets.count)).rounded())))
            hour += 1
        }
        return points
    }

    /// The clock hour in which a place holds most people, nil when it never holds ten.
    public func peakHour(placeIndex: Int) -> Int? {
        let best = hourlyOccupancy(placeIndex: placeIndex).max { $0.mean < $1.mean }
        guard let best, Privacy.isShown(best.mean) else { return nil }
        return best.hour
    }

    /// The flows with at least ten persons, biggest first. Smaller ones are not shown.
    public func shownFlows(limit: Int? = nil) -> [Flow] {
        let shown = flows.filter { Privacy.isShown($0.count) }.sorted { $0.count > $1.count }
        return limit.map { Array(shown.prefix($0)) } ?? shown
    }

    public func stats(for placeID: String) -> PlaceStats? { placeStats.first { $0.placeId == placeID } }
}

extension CampaignRecord {
    /// Rates against the delivered count, plus conversion against the opened ones.
    public var shownRate: Double { Self.rate(shown, of: delivered) }
    public var openedRate: Double { Self.rate(opened, of: delivered) }
    public var conversionRate: Double { Self.rate(conversions, of: delivered) }
    public var conversionOfOpenedRate: Double { Self.rate(conversions, of: opened) }
    public var deliveredRate: Double { Self.rate(delivered, of: audience) }

    private static func rate(_ part: Int, of whole: Int) -> Double {
        whole == 0 ? 0 : Double(part) / Double(whole)
    }
}
