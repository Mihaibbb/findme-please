import Foundation

// The five cards of the Wrapped story, computed from a `FestivalDiary`, the venue and
// `FestivalAggregates`: the nights, the sets, the group, where the person has been (a map) and
// the presale of next season. Pure values and functions: the texts are decided here, the
// drawing is in `WrappedCardView`.

/// How a card's big number is written.
enum WrappedValueStyle: Equatable, Sendable {
    /// 5, 14, 4.820.
    case count
    /// 7,4 (one decimal).
    case decimal
    /// 160 minutes as "2 h 40 min".
    case duration
    /// Minutes since midnight as "23:00".
    case clock
    /// A name instead of a number; nothing counts up.
    case text
}

/// One person of the group on the group card: initials and colour (the ones the app shows for
/// friends) and the time near the person.
struct WrappedTie: Equatable, Sendable {
    let name: String
    let initials: String
    let colorIndex: Int
    let minutes: Int
    let isClosest: Bool
}

/// One card of the story.
struct WrappedCard: Equatable, Sendable, Identifiable {
    enum Kind: Int, Sendable { case nights, sets, group, map, presale }

    let kind: Kind
    /// The small line above the big number.
    let kicker: String
    /// The big number, or `nil` when the big thing is `title`.
    let value: Double
    let style: WrappedValueStyle
    /// The word after the number ("prieteni", "km").
    let unit: String
    /// The big text for `.text` cards (a place name, the story's name).
    let title: String
    /// The sentence under it.
    let detail: String
    /// The same sentence for the shared image when it must not carry a friend's name; `nil` when
    /// `detail` is already fit to share.
    let shareDetail: String?
    /// A second, smaller sentence (the comparison with the festival).
    let footnote: String
    /// Bars of the sets and place cards: name and minutes.
    let bars: [(name: String, minutes: Int)]
    /// Bars of the nights card: people by hour, the first hour, and the index of the peak.
    let hourly: [Int]
    let firstHour: Int
    let peakIndex: Int
    /// The group card: the friends by time near, closest first.
    let ties: [WrappedTie]
    /// The map card: `nil` when the venue or the places are missing (the card shows bars then).
    let map: WrappedMap?
    /// The card shows a figure that does not come from this phone's own diary: it says so.
    let isDemo: Bool
    let symbol: String

    var id: Int { kind.rawValue }

    static func == (lhs: WrappedCard, rhs: WrappedCard) -> Bool {
        lhs.kind == rhs.kind && lhs.value == rhs.value && lhs.title == rhs.title && lhs.detail == rhs.detail
            && lhs.footnote == rhs.footnote && lhs.hourly == rhs.hourly && lhs.ties == rhs.ties && lhs.map == rhs.map
            && lhs.isDemo == rhs.isDemo
    }
}

/// The whole story.
struct WrappedStory: Equatable, Sendable {
    let cards: [WrappedCard]

    /// The story of the demo: mock data, see `MockDiarySource`.
    static func demo(venue: VenuePlan? = nil) -> WrappedStory {
        make(from: MockDiarySource(), venue: venue, diaryIsDemo: true, presaleIsDemo: true)
    }

    /// The person's story: the diary this phone keeps (`DiaryStore`), or, while it is empty (a fresh
    /// install), the demo diary, and then every card says so. The festival's figures are the
    /// mock aggregates in both cases: nothing real feeds them yet.
    static func current(venue: VenuePlan?, presaleIsDemo: Bool) -> WrappedStory {
        let mock = MockDiarySource()
        if let diary = DiaryStore.load() {
            return make(diary: diary, aggregates: mock.aggregates(), venue: venue, diaryIsDemo: false, presaleIsDemo: presaleIsDemo)
        }
        return make(from: mock, venue: venue, diaryIsDemo: true, presaleIsDemo: presaleIsDemo)
    }

    static func make(from source: some FestivalDiarySource, venue: VenuePlan?, diaryIsDemo: Bool, presaleIsDemo: Bool) -> WrappedStory {
        make(diary: source.diary(), aggregates: source.aggregates(), venue: venue, diaryIsDemo: diaryIsDemo, presaleIsDemo: presaleIsDemo)
    }

    static func make(
        diary: FestivalDiary, aggregates: FestivalAggregates, venue: VenuePlan?, diaryIsDemo: Bool, presaleIsDemo: Bool
    ) -> WrappedStory {
        var cards: [WrappedCard] = []
        func card(
            _ kind: WrappedCard.Kind, kicker: String, value: Double = 0, style: WrappedValueStyle = .count,
            unit: String = "", title: String = "", detail: String = "", shareDetail: String? = nil, footnote: String = "",
            symbol: String, bars: [(name: String, minutes: Int)] = [], hourly: [Int] = [], firstHour: Int = 0,
            peakIndex: Int = 0, ties: [WrappedTie] = [], map: WrappedMap? = nil, isDemo: Bool
        ) {
            cards.append(WrappedCard(
                kind: kind, kicker: kicker, value: value, style: style, unit: unit, title: title, detail: detail,
                shareDetail: shareDetail, footnote: footnote, bars: bars, hourly: hourly, firstHour: firstHour,
                peakIndex: peakIndex, ties: ties, map: map, isDemo: isDemo, symbol: symbol
            ))
        }
        let km = diary.metersWalked / 1000

        // 1. The nights: how many, the time at the festival, and the festival's busiest hour.
        let nights = max(1, diary.nights)
        let peak = aggregates.peak
        let wasThere = peak.map { diary.hoursPresent.contains($0.hour) } ?? false
        card(.nights, kicker: "Nopțile tale", value: Double(nights), unit: nights == 1 ? "noapte" : "nopți",
             detail: "\(duration(diary.minutesAtVenue)) la festival și cam \(decimal(km)) km pe jos.",
             footnote: peak.map { "Vârf la \(clock($0.hour)), \(grouped($0.people)) de persoane. \(wasThere ? "Tu erai acolo." : "Tu nu erai încă acolo.")" } ?? "",
             symbol: "moon.stars.fill",
             hourly: aggregates.peopleByHour, firstHour: aggregates.firstHour,
             peakIndex: (peak?.hour ?? aggregates.firstHour) - aggregates.firstHour,
             isDemo: true)   // the hours of the festival are the organizer's numbers, mock for now

        // 2. The music: the sets and the drops.
        let sets = diary.sets.sorted { ($0.minutes, $1.artist) > ($1.minutes, $0.artist) }
        let dropsText = diary.drops > 0
            ? "Ai prins \(diary.drops) \(diary.drops == 1 ? "drop" : "drop-uri")." : ""
        if let top = sets.first {
            card(.sets, kicker: "Ai fost la", value: Double(sets.count), unit: sets.count == 1 ? "set" : "seturi",
                 detail: "Cel mai mult ai stat la \(top.artist), \(duration(top.minutes)).",
                 footnote: dropsText, symbol: "music.note",
                 bars: sets.prefix(4).map { ($0.artist, $0.minutes) }, isDemo: diaryIsDemo)
        } else {
            card(.sets, kicker: "Ai fost la", value: 0, unit: "seturi",
                 detail: "Telefonul nu a notat niciun set.", footnote: dropsText, symbol: "music.note", isDemo: diaryIsDemo)
        }

        // 3. The group: its size and the friend the person was near most.
        let friends = diary.friends.sorted { ($0.minutesNear, $1.name) > ($1.minutesNear, $0.name) }
        let ties = friends.enumerated().map {
            WrappedTie(name: $1.name, initials: $1.initials, colorIndex: $1.colorIndex, minutes: $1.minutesNear, isClosest: $0 == 0)
        }
        let closest = friends.first
        card(.group, kicker: "Tu și gașca ta", value: Double(diary.groupSize), unit: diary.groupSize == 1 ? "persoană" : "persoane",
             detail: closest.map { "Cel mai mult ai stat lângă \($0.name), \(duration($0.minutesNear))." }
                 ?? (diary.friendsWith == 0 ? "Încă niciun prieten în grup." : "Un grup de \(diary.groupSize) persoane."),
             shareDetail: closest.map { "Cel mai mult ai stat lângă \($0.initials), \(duration($0.minutesNear))." },
             footnote: diary.meetings > 0
                 ? "V-ați găsit de \(diary.meetings) ori. Grupul mediu al festivalului: \(decimal(aggregates.averageGroupSize)) persoane." : "",
             symbol: "person.3.fill", ties: Array(ties.prefix(4)), isDemo: true)   // the average group is mock

        // 4. Where the person has been: the map of the venue (or bars when the venue is missing).
        let visits = diary.visits.sorted { ($0.minutes, $1.place) > ($1.minutes, $0.place) }
        if let map = WrappedMap.make(diary: diary, plan: venue), let top = map.top {
            card(.map, kicker: "Pe unde ai fost", value: Double(map.stops.count), unit: map.stops.count == 1 ? "loc" : "locuri",
                 detail: "Cel mai mult la \(top.name), \(duration(top.minutes)).",
                 footnote: map.route.count > 1 ? "Numerotate în ordinea în care ai ajuns acolo." : "",
                 symbol: "map.fill", map: map, isDemo: diaryIsDemo)
        } else {
            card(.map, kicker: "Pe unde ai fost", value: Double(visits.count), unit: visits.count == 1 ? "loc" : "locuri",
                 detail: visits.first.map { "Cel mai mult la \($0.place), \(duration($0.minutes))." } ?? "Telefonul nu a notat niciun loc.",
                 symbol: "map.fill", bars: visits.prefix(4).map { ($0.place, $0.minutes) }, isDemo: diaryIsDemo)
        }

        // 5. The presale of next season. The offer is the organizer's; without its URL it is a demo.
        card(.presale, kicker: "Sezonul următor", style: .text, title: "Biletele de anul viitor",
             detail: "Cumperi acum, înaintea tuturor. Oferta și prețul vin de la organizator.",
             symbol: "ticket.fill", isDemo: presaleIsDemo)

        return WrappedStory(cards: cards)
    }

    // MARK: Formats (Romanian)

    private static let romanian = Locale(identifier: "ro_RO")

    static func decimal(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)).locale(romanian))
    }

    static func grouped(_ value: Int) -> String {
        value.formatted(.number.grouping(.automatic).locale(romanian))
    }

    /// Festival hour 23 -> "23:00", 25 -> "01:00".
    static func clock(_ hour: Int) -> String { String(format: "%02d:00", hour % 24) }

    /// 160 -> "2 h 40 min", 50 -> "50 min", 120 -> "2 h".
    static func duration(_ minutes: Int) -> String {
        let hours = minutes / 60, rest = minutes % 60
        if hours == 0 { return "\(rest) min" }
        return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min"
    }

    /// 38 -> "38 de secunde", 62 -> "1 min 2 s".
    static func seconds(_ value: Int) -> String {
        if value < 60 { return value == 1 ? "o secundă" : "\(value) de secunde" }
        return "\(value / 60) min \(value % 60) s"
    }

    static func percent(_ part: Int, of whole: Int) -> String {
        guard whole > 0 else { return "0%" }
        return "\(Int((Double(part) / Double(whole) * 100).rounded()))%"
    }

    static func steps(_ meters: Double) -> String {
        grouped(Int((meters / 0.75 / 100).rounded()) * 100)
    }

    /// The text of a big number at `value` (the counting steps pass through here too).
    static func text(_ value: Double, style: WrappedValueStyle) -> String {
        switch style {
        case .count: return grouped(Int(value.rounded()))
        case .decimal: return decimal(value)
        case .duration: return duration(Int(value.rounded()))
        case .clock:
            let minutes = Int(value.rounded()) % (24 * 60)
            return String(format: "%02d:%02d", minutes / 60, minutes % 60)
        case .text: return ""
        }
    }
}
