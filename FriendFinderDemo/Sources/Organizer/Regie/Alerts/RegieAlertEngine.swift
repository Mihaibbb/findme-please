import Foundation

// Rule alerts for the organizer (decision 128): three pure rules over the simulated hour of the
// selected day. The data set has a capacity only for the three halls, and their counts go above
// it, so "how full" is the place's count against its own busiest moment in the whole data set.
// Nothing here is a person: counts and percentages of places.

enum RegieAlertKind: Int, Equatable {
    /// A place is over the line: send people to a freer place of the same kind.
    case redirect
    /// An entrance or toilet queue is long: open a second point.
    case queue
    /// A food or bar place is empty while the festival is full: send an offer.
    case offer
}

struct RegieAlert: Equatable, Identifiable {
    let kind: RegieAlertKind
    let placeID: String
    let placeName: String
    /// The place's load, in whole percent.
    let load: Int
    /// People at the place now; the text says "aproape gol" under the privacy minimum.
    let count: Int
    /// For `.redirect`: the freer place.
    let alternative: Alternative?

    struct Alternative: Equatable {
        let name: String
        let load: Int
    }

    var id: String { "\(kind)-\(placeID)" }
}

enum RegieAlertRules {
    /// (a) above this load a place is crowded.
    static let crowdedAbove = 85
    /// (a) the place to send people to is at most this loaded, and at least `redirectGap` points lower.
    static let redirectMax = 80
    static let redirectGap = 10
    /// (b) a food or bar place under this load...
    static let emptyBelow = 35
    /// (b) ...while the festival is above this share of its fullest moment.
    static let festivalAbove = 50
    /// (c) an entrance or toilet above this load has a queue.
    static let queueAbove = 85
    static let maximumShown = 3

    /// The alerts of one minute of one day, most urgent first: crowded places by load, queues by
    /// load, then empty places by how empty. Never more than `maximumShown`.
    static func alerts(dataset: AnalyticsDataset, day: DayData, minute: Double) -> [RegieAlert] {
        let counts = day.occupancy(at: minute)
        let places = dataset.places.indices.compactMap { index -> (index: Int, place: VenuePlace, count: Int, load: Int)? in
            let reference = dataset.days.map { $0.occupancy[index].max() ?? 0 }.max() ?? 0
            guard reference > 0, counts.indices.contains(index) else { return nil }
            let load = Int((Double(counts[index]) / Double(reference) * 100).rounded())
            return (index, dataset.places[index], counts[index], load)
        }
        let festivalPeak = dataset.days.map(\.peakPresent).max() ?? 0
        let festivalFull = festivalPeak > 0 ? Int((Double(day.present(at: minute)) / Double(festivalPeak) * 100).rounded()) : 0

        var found: [RegieAlert] = []
        for item in places {
            switch item.place.kind {
            case .stage, .food, .bar:
                if item.load > crowdedAbove,
                   let other = places.filter({ $0.place.kind == item.place.kind && $0.index != item.index
                       && $0.load <= redirectMax && $0.load <= item.load - redirectGap }).min(by: { $0.load < $1.load }) {
                    found.append(RegieAlert(kind: .redirect, placeID: item.place.id, placeName: item.place.name, load: item.load,
                                            count: item.count, alternative: .init(name: other.place.name, load: other.load)))
                }
                if (item.place.kind == .food || item.place.kind == .bar), item.load < emptyBelow, festivalFull > festivalAbove {
                    found.append(RegieAlert(kind: .offer, placeID: item.place.id, placeName: item.place.name, load: item.load,
                                            count: item.count, alternative: nil))
                }
            case .toilets, .entrance:
                if item.load > queueAbove {
                    found.append(RegieAlert(kind: .queue, placeID: item.place.id, placeName: item.place.name, load: item.load,
                                            count: item.count, alternative: nil))
                }
            case .medical:
                break
            }
        }
        let ordered = found.sorted {
            if $0.kind != $1.kind { return $0.kind.rawValue < $1.kind.rawValue }
            return $0.kind == .offer ? $0.load < $1.load : $0.load > $1.load
        }
        return Array(ordered.prefix(maximumShown))
    }
}
