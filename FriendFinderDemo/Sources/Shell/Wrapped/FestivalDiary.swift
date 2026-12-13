import Foundation

// WHAT THE PHONE KNOWS ABOUT THE PERSON'S FESTIVAL, and what it knows about the festival as a
// whole. Wrapped is computed from these two values and nothing else, on the phone; nothing here
// is ever sent anywhere. Foundation only, so the arithmetic can be read and checked on its own.
//
// The real app fills `FestivalDiary` from what it already sees while it runs: the engine's own
// friend list and positions (who was in the group, when two phones found each other, where the
// phone stood and for how long, how far it moved), kept in a small local store. Nothing of that
// exists yet: `FestivalDiary.demo` below is MOCK DATA, invented for the demo at HALO Events
// Center, and is the only thing that feeds Wrapped today.
//
// `FestivalAggregates` are the festival's totals as the organizer sees them: numbers, never
// persons (DECISIONS 42). The real app would download them once (a public, aggregated
// document); the phone sends nothing to get them. `FestivalAggregates.demo` is MOCK DATA too.

/// One person's festival, as the phone recorded it.
struct FestivalDiary: Codable, Equatable, Sendable {
    /// A place the phone stayed at, with the minutes it stayed in all.
    struct Visit: Codable, Equatable, Sendable {
        var place: String
        var minutes: Int
    }

    /// Distinct people of the group the person was with (not counting the person).
    var friendsWith: Int
    /// How many times two phones of the group found each other (a compass or a map that ended
    /// next to the friend).
    var meetings: Int
    /// The quickest of those, in seconds.
    var fastestMeetingSeconds: Int?
    var visits: [Visit]
    var metersWalked: Double
    /// Festival hours (18 = 18:00, 24 = 00:00, 27 = 03:00) in which the phone was at the venue.
    var hoursPresent: [Int]

    var groupSize: Int { friendsWith + 1 }
    var minutesAtVenue: Int { visits.reduce(0) { $0 + $1.minutes } }
}

/// The festival as a whole, from the organizer's aggregated numbers.
struct FestivalAggregates: Codable, Equatable, Sendable {
    /// The first festival hour of `peopleByHour`.
    var firstHour: Int
    /// People at the venue at the same time, hour by hour.
    var peopleByHour: [Int]
    var averageGroupSize: Double
    var averageMeetings: Double
    var averageMetersWalked: Double
    var averageMinutesAtVenue: Double

    /// The festival hour with the most people, and how many.
    var peak: (hour: Int, people: Int)? {
        guard let best = peopleByHour.enumerated().max(by: { $0.element < $1.element }) else { return nil }
        return (firstHour + best.offset, best.element)
    }
}

/// Where the diary comes from. The real app has a store that fills it as the festival goes; the
/// demo has `MockDiarySource`.
protocol FestivalDiarySource {
    func diary() -> FestivalDiary
    func aggregates() -> FestivalAggregates
}

/// MOCK DATA for the demo at HALO Events Center: a made-up evening of a person with a group of
/// six. Not read from the phone.
struct MockDiarySource: FestivalDiarySource {
    func diary() -> FestivalDiary {
        FestivalDiary(
            friendsWith: 5,
            meetings: 14,
            fastestMeetingSeconds: 38,
            visits: [
                .init(place: "Nexus Hall", minutes: 160),
                .init(place: "Glow LED 360", minutes: 95),
                .init(place: "Food court", minutes: 55),
                .init(place: "Aura Lounge", minutes: 50),
            ],
            metersWalked: 7400,
            hoursPresent: [20, 21, 22, 23, 24, 25, 26]
        )
    }

    func aggregates() -> FestivalAggregates {
        FestivalAggregates(
            firstHour: 18,
            peopleByHour: [400, 1300, 2400, 3500, 4300, 4820, 4100, 2900, 1500, 600],
            averageGroupSize: 3.4,
            averageMeetings: 8.2,
            averageMetersWalked: 5300,
            averageMinutesAtVenue: 270
        )
    }
}
