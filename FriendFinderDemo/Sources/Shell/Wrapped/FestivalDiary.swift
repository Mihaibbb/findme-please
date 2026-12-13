import Foundation

// WHAT THE PHONE KNOWS ABOUT THE PERSON'S FESTIVAL, and what it knows about the festival as a
// whole. Wrapped is computed from these two values and nothing else, on the phone; nothing here
// is ever sent anywhere. Foundation only, so the arithmetic can be read and checked on its own.
//
// The real app fills `FestivalDiary` from what it already sees while it runs: the engine's own
// friend list and positions (who was in the group, when two phones found each other, where the
// phone stood and for how long, how far it moved), kept in a small local store. Nothing writes
// that store yet: `DiaryStore` below only READS `festival-diary.json` from the app's own folder
// when a file is there, and an empty or missing diary makes Wrapped use `MockDiarySource`, MOCK
// DATA invented for the demo at HALO Events Center, and says so on every card it feeds.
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

    /// A person of the group and how long the phone was near that person's phone. This is the
    /// person's own recap, so the name is here; the shared image carries initials only.
    struct FriendTie: Codable, Equatable, Sendable {
        var name: String
        /// The index of the friend's colour in `FriendSearchPalette` (the colour the app shows).
        var colorIndex: Int
        var minutesNear: Int

        /// "A", "AM" for "Ana Maria": the same rule as `FriendPlace.initials`.
        var initials: String {
            name.split(whereSeparator: \.isWhitespace).prefix(2).compactMap { $0.first.map(String.init) }.joined().uppercased()
        }
    }

    /// A set (an act of the programme) the phone stayed at, with the minutes.
    struct SetSeen: Codable, Equatable, Sendable {
        var artist: String
        var stage: String
        var minutes: Int
    }

    /// Distinct people of the group the person was with (not counting the person).
    var friendsWith: Int
    /// The group, one entry per friend, in any order (`WrappedStory` sorts by time near).
    var friends: [FriendTie] = []
    /// How many nights the phone was at the festival.
    var nights = 1
    var sets: [SetSeen] = []
    /// The drops the person was in the crowd for (the organizer marks them in the programme).
    var drops = 0
    /// How many times two phones of the group found each other (a compass or a map that ended
    /// next to the friend).
    var meetings: Int
    /// The quickest of those, in seconds.
    var fastestMeetingSeconds: Int?
    /// Where the phone stayed, by the name of a place of the venue file (a hall or a point).
    var visits: [Visit]
    /// The places in the order the phone went through them, a place twice if it came back. When
    /// empty, the order of `visits` is the order.
    var route: [String] = []
    var metersWalked: Double
    /// Festival hours (18 = 18:00, 24 = 00:00, 27 = 03:00) in which the phone was at the venue.
    var hoursPresent: [Int]

    var groupSize: Int { friendsWith + 1 }
    /// Nothing was recorded: a fresh install, or a store nothing has written to.
    var isEmpty: Bool { visits.isEmpty && sets.isEmpty && friends.isEmpty && friendsWith == 0 && meetings == 0 }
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

/// Reads the diary the phone keeps, `festival-diary.json` in the app's own Application Support
/// folder. Nothing is ever sent from it. A missing, unreadable or empty file gives `nil`.
enum DiaryStore {
    static var fileURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("festival-diary.json")
    }

    static func load() -> FestivalDiary? {
        guard let url = fileURL, let data = try? Data(contentsOf: url),
              let diary = try? JSONDecoder().decode(FestivalDiary.self, from: data), !diary.isEmpty
        else { return nil }
        return diary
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
            friends: [
                .init(name: "Ana Maria", colorIndex: 1, minutesNear: 190),
                .init(name: "Radu", colorIndex: 4, minutesNear: 140),
                .init(name: "Ioana", colorIndex: 2, minutesNear: 95),
                .init(name: "Matei", colorIndex: 6, minutesNear: 60),
                .init(name: "Delia", colorIndex: 0, minutesNear: 35),
            ],
            nights: 2,
            sets: [
                .init(artist: "Marea Neagră Sound", stage: "Nexus Hall", minutes: 85),
                .init(artist: "Corina Val", stage: "Nexus Hall", minutes: 70),
                .init(artist: "Briza", stage: "Glow LED 360", minutes: 60),
                .init(artist: "Nisip Fin", stage: "Aura Lounge", minutes: 45),
            ],
            drops: 9,
            meetings: 14,
            fastestMeetingSeconds: 38,
            visits: [
                .init(place: "Parcare", minutes: 10),
                .init(place: "Nexus Hall", minutes: 160),
                .init(place: "Glow LED 360", minutes: 95),
                .init(place: "Aura Lounge", minutes: 50),
                .init(place: "Food court", minutes: 35),
            ],
            route: ["Parcare", "Nexus Hall", "Glow LED 360", "Nexus Hall", "Aura Lounge", "Food court"],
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
