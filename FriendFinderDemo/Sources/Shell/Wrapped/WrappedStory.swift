import Foundation

// The cards of the Wrapped story, computed from a `FestivalDiary` and `FestivalAggregates`.
// Pure values and functions, Foundation only: the texts are decided here, the drawing is in
// `WrappedCardView`.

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

/// A labelled pair of bars: the person and the festival's average, for the comparison card.
struct WrappedComparison: Equatable, Sendable, Identifiable {
    let id: String
    let label: String
    let you: Double
    let average: Double
    let youText: String
    let averageText: String
}

/// One card of the story.
struct WrappedCard: Equatable, Sendable, Identifiable {
    enum Kind: Int, Sendable { case intro, friends, meetings, place, distance, peak, compare }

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
    /// A second, smaller sentence (the comparison with the festival).
    let footnote: String
    /// Bars of the place card: name and minutes.
    let bars: [(name: String, minutes: Int)]
    /// Bars of the peak card: people by hour, the first hour, and the index of the peak.
    let hourly: [Int]
    let firstHour: Int
    let peakIndex: Int
    let comparisons: [WrappedComparison]
    let symbol: String

    var id: Int { kind.rawValue }

    static func == (lhs: WrappedCard, rhs: WrappedCard) -> Bool {
        lhs.kind == rhs.kind && lhs.value == rhs.value && lhs.title == rhs.title && lhs.detail == rhs.detail
            && lhs.footnote == rhs.footnote && lhs.hourly == rhs.hourly && lhs.comparisons == rhs.comparisons
    }
}

/// The whole story.
struct WrappedStory: Equatable, Sendable {
    let cards: [WrappedCard]

    /// The story of the demo: mock data, see `MockDiarySource`.
    static let demo = WrappedStory.make(from: MockDiarySource())

    static func make(from source: some FestivalDiarySource) -> WrappedStory {
        make(diary: source.diary(), aggregates: source.aggregates())
    }

    static func make(diary: FestivalDiary, aggregates: FestivalAggregates) -> WrappedStory {
        var cards: [WrappedCard] = []
        func card(
            _ kind: WrappedCard.Kind, kicker: String, value: Double = 0, style: WrappedValueStyle = .count,
            unit: String = "", title: String = "", detail: String = "", footnote: String = "", symbol: String,
            bars: [(name: String, minutes: Int)] = [], hourly: [Int] = [], firstHour: Int = 0, peakIndex: Int = 0,
            comparisons: [WrappedComparison] = []
        ) {
            cards.append(WrappedCard(
                kind: kind, kicker: kicker, value: value, style: style, unit: unit, title: title, detail: detail,
                footnote: footnote, bars: bars, hourly: hourly, firstHour: firstHour, peakIndex: peakIndex,
                comparisons: comparisons, symbol: symbol
            ))
        }

        card(.intro, kicker: "Festivalul tău", style: .text, title: "Nibiru Wrapped",
             detail: "Câteva cărți despre seara ta. Calculate pe telefon, din ce știa deja telefonul.",
             symbol: "sparkles")

        card(.friends, kicker: "Ai fost cu", value: Double(diary.friendsWith), unit: diary.friendsWith == 1 ? "prieten" : "prieteni",
             detail: "Un grup de \(diary.groupSize) \(diary.groupSize == 1 ? "persoană" : "persoane").",
             footnote: "Grupul mediu al festivalului: \(decimal(aggregates.averageGroupSize)) persoane.",
             symbol: "person.3.fill")

        card(.meetings, kicker: "V-ați găsit de", value: Double(diary.meetings), unit: diary.meetings == 1 ? "ori" : "ori",
             detail: diary.fastestMeetingSeconds.map { "Cel mai repede: în \(seconds($0))." } ?? "",
             footnote: "Media festivalului: \(decimal(aggregates.averageMeetings)) ori.",
             symbol: "location.magnifyingglass")

        let visits = diary.visits.sorted { ($0.minutes, $1.place) > ($1.minutes, $0.place) }
        if let top = visits.first {
            card(.place, kicker: "Ai stat cel mai mult la", value: Double(top.minutes), style: .duration,
                 title: top.place,
                 detail: "Din \(duration(diary.minutesAtVenue)) la festival, \(percent(top.minutes, of: diary.minutesAtVenue)) au fost acolo.",
                 symbol: "mappin.circle.fill",
                 bars: visits.prefix(4).map { ($0.place, $0.minutes) })
        }

        let km = diary.metersWalked / 1000
        card(.distance, kicker: "Ai parcurs", value: (km * 10).rounded() / 10, style: .decimal, unit: "km",
             detail: "Cam \(steps(diary.metersWalked)) de pași, pe aleile sălii.",
             footnote: "Media festivalului: \(decimal(aggregates.averageMetersWalked / 1000)) km.",
             symbol: "figure.walk")

        if let peak = aggregates.peak {
            let wasThere = diary.hoursPresent.contains(peak.hour)
            card(.peak, kicker: "Vârful festivalului", value: Double(peak.hour % 24 * 60), style: .clock,
                 detail: "\(grouped(peak.people)) de persoane în același timp.",
                 footnote: wasThere ? "Tu erai acolo." : "Tu nu erai încă acolo.",
                 symbol: "chart.bar.fill",
                 hourly: aggregates.peopleByHour, firstHour: aggregates.firstHour,
                 peakIndex: peak.hour - aggregates.firstHour)
        }

        let comparisons = [
            WrappedComparison(
                id: "walk", label: "Distanță",
                you: diary.metersWalked, average: aggregates.averageMetersWalked,
                youText: "\(decimal(km)) km", averageText: "\(decimal(aggregates.averageMetersWalked / 1000)) km"
            ),
            WrappedComparison(
                id: "meetings", label: "Găsiri",
                you: Double(diary.meetings), average: aggregates.averageMeetings,
                youText: "\(diary.meetings)", averageText: decimal(aggregates.averageMeetings)
            ),
            WrappedComparison(
                id: "time", label: "Timp la festival",
                you: Double(diary.minutesAtVenue), average: aggregates.averageMinutesAtVenue,
                youText: duration(diary.minutesAtVenue), averageText: duration(Int(aggregates.averageMinutesAtVenue.rounded()))
            ),
        ]
        card(.compare, kicker: "Tu față de festival", style: .text,
             title: diary.metersWalked > aggregates.averageMetersWalked ? "Mai activ decât media" : "Ritmul tău",
             detail: compareSentence(diary: diary, aggregates: aggregates),
             footnote: "Medii calculate din numerele organizatorului, nu din persoane.",
             symbol: "chart.line.uptrend.xyaxis", comparisons: comparisons)

        return WrappedStory(cards: cards)
    }

    // MARK: Sentences

    private static func compareSentence(diary: FestivalDiary, aggregates: FestivalAggregates) -> String {
        guard aggregates.averageMetersWalked > 0 else { return "" }
        let more = (diary.metersWalked / aggregates.averageMetersWalked - 1) * 100
        if more >= 1 { return "Ai mers cu \(Int(more.rounded()))% mai mult decât media." }
        if more <= -1 { return "Ai mers cu \(Int((-more).rounded()))% mai puțin decât media." }
        return "Ai mers cam cât media."
    }

    // MARK: Formats (Romanian)

    private static let romanian = Locale(identifier: "ro_RO")

    static func decimal(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)).locale(romanian))
    }

    static func grouped(_ value: Int) -> String {
        value.formatted(.number.grouping(.automatic).locale(romanian))
    }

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
