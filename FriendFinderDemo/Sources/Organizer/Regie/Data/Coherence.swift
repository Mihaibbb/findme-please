// Copy of Tools/regie/Sources/RegieCore/Analytics/Coherence.swift. Do not edit here: scripts/check-regie-copy.sh compares it.
import Foundation

/// The rules the numbers keep, checked when a file is loaded (the same rules as
/// `checkCoherence` in backend/tools/generate-demo-data.js). A file that breaks one is refused:
/// the organizer would be shown figures that contradict each other.
public enum Coherence {
    public static func problems(in dataset: AnalyticsDataset) -> [String] {
        var problems: [String] = []
        let placeIDs = Set(dataset.places.map(\.id))
        let entranceIDs = Set(dataset.places.filter { $0.kind == .entrance }.map(\.id))
        let cellCount = dataset.grid.cells.count

        guard !dataset.days.isEmpty else { return ["no days"] }
        if dataset.festival.uniqueAttendance > dataset.days.reduce(0, { $0 + $1.attendance }) {
            problems.append("unique people exceed the sum of the days")
        }
        if dataset.festival.uniqueAttendance < (dataset.days.map(\.attendance).max() ?? 0) {
            problems.append("unique people below the busiest day")
        }
        if dataset.festival.groups.reduce(0, { $0 + $1.persons }) != dataset.festival.uniqueAttendance {
            problems.append("festival group persons do not sum to unique attendance")
        }

        for day in dataset.days {
            let where_ = "day \(day.id)"
            guard day.bucketMinutes > 0, (day.closeMinute - day.openMinute) % day.bucketMinutes == 0 else {
                problems.append("\(where_): bad buckets")
                continue
            }
            let buckets = (day.closeMinute - day.openMinute) / day.bucketMinutes + 1
            guard day.present.count == buckets, day.heat.count == buckets,
                  day.occupancy.count == dataset.places.count,
                  day.occupancy.allSatisfy({ $0.count == buckets }),
                  day.heat.allSatisfy({ $0.count == cellCount }),
                  day.placeStats.count == dataset.places.count,
                  day.peakBucket >= 0, day.peakBucket < buckets else {
                problems.append("\(where_): array sizes do not match the day")
                continue
            }
            if (day.present.max() ?? 0) > day.attendance { problems.append("\(where_): people present exceed attendance") }
            if day.present.min() ?? 0 < 0 { problems.append("\(where_): negative count") }
            if day.peakPresent != day.present.max() || day.present[day.peakBucket] != day.peakPresent {
                problems.append("\(where_): peak does not match the curve")
            }
            if day.attendance > dataset.festival.uniqueAttendance { problems.append("\(where_): attendance exceeds unique people") }
            if day.groups.reduce(0, { $0 + $1.persons }) != day.attendance { problems.append("\(where_): group persons do not sum to attendance") }
            if day.groups.reduce(0, { $0 + $1.groups }) != day.groupCount { problems.append("\(where_): group count mismatch") }

            for k in 0..<buckets {
                if day.occupancy.reduce(0, { $0 + $1[k] }) != day.present[k] {
                    problems.append("\(where_): places do not add up to the curve at bucket \(k)")
                    break
                }
            }
            for k in 0..<buckets where day.heat[k].reduce(0, +) != day.present[k] {
                problems.append("\(where_): heat map does not add up to the curve at bucket \(k)")
                break
            }

            let visitSum = day.placeStats.reduce(0) { $0 + $1.visits }
            let flowSum = day.flows.reduce(0) { $0 + $1.count }
            let entranceVisits = day.placeStats.filter { entranceIDs.contains($0.placeId) }.reduce(0) { $0 + $1.visits }
            if entranceVisits != day.attendance { problems.append("\(where_): entrance visits are not the attendance") }
            if flowSum != visitSum - day.attendance { problems.append("\(where_): flows are not visits minus arrivals") }
            for flow in day.flows where !placeIDs.contains(flow.from) || !placeIDs.contains(flow.to) || flow.from == flow.to {
                problems.append("\(where_): bad flow \(flow.from) > \(flow.to)")
            }
            for (index, place) in dataset.places.enumerated() {
                guard let stats = day.stats(for: place.id) else {
                    problems.append("\(where_): no statistics for \(place.id)")
                    continue
                }
                let inflow = day.flows.filter { $0.to == place.id }.reduce(0) { $0 + $1.count }
                let outflow = day.flows.filter { $0.from == place.id }.reduce(0) { $0 + $1.count }
                let arrivals = entranceIDs.contains(place.id) ? stats.visits : 0
                if inflow + arrivals != stats.visits { problems.append("\(where_): visits of \(place.id) are not inflow plus arrivals") }
                if outflow > stats.visits { problems.append("\(where_): outflow of \(place.id) exceeds its visits") }
                if (day.occupancy[index].max() ?? 0) > stats.visits { problems.append("\(where_): occupancy of \(place.id) exceeds its visits") }
            }
            for campaign in day.campaigns {
                let offset = campaign.sentMinute - day.openMinute
                guard offset >= 0, offset % day.bucketMinutes == 0, offset / day.bucketMinutes < buckets else {
                    problems.append("\(where_): campaign \(campaign.id) sent outside the day")
                    continue
                }
                if campaign.audience != day.present[offset / day.bucketMinutes] {
                    problems.append("\(where_): campaign \(campaign.id) audience is not the people present")
                }
                if !(campaign.delivered <= campaign.audience && campaign.shown <= campaign.delivered
                     && campaign.opened <= campaign.shown && campaign.conversions <= campaign.opened
                     && campaign.conversions >= 0) {
                    problems.append("\(where_): campaign \(campaign.id) funnel is not monotonic")
                }
            }
        }
        return problems
    }
}
