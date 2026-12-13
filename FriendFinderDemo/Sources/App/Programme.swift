import FriendFinderKit
import Foundation

// The festival programme and the programme changes the organizer sends as announcements.
// Pure values and functions only, no SwiftUI, so they can be read and checked on their own
// (see `ProgrammeSelfCheck` in DEBUG builds, and `scripts/programme-harness.sh` for how to run
// it on a Mac without a simulator). The format is written down in docs/WIRE_FORMAT.md, section 18.
//
// A programme change is an ordinary signed announcement of kind `scheduleChange` whose text
// starts with one machine line, then "\n", then the human text:
//
//     @p1;<actID>;<time>;<stage>
//
// `<time>` is the new start as `HHmm` (24 h), `x` for cancelled or `-` for as in the built-in
// programme; `<stage>` is the new stage id or `-` for as in the built-in programme; at least one
// of the two is not `-`. Anything else is not a machine line, and the announcement is shown
// whole, as any other. The first line ends at the first "\n"; a "\r\n" is not a line end here,
// so such a text is shown whole too (the app's own composer never writes one).
//
// The programme shown is derived, never stored: the built-in programme plus the changes in the
// announcements valid now. When an announcement expires or leaves the list, its change goes
// with it. Known demo limit: an announcement lives at most 24 hours, so a change lasts at most
// 24 hours too, and a phone that was off while the change was valid never sees it.

/// A stage of the festival.
struct ProgrammeStage: Equatable, Sendable, Identifiable {
    let id: String
    let name: String
}

/// One act of the built-in programme.
///
/// Times are festival minutes: minutes after midnight of the festival day, where a time before
/// 06:00 belongs to the night of the same festival day and counts from 24:00 (01:00 is 1500).
struct ProgrammeAct: Equatable, Sendable, Identifiable {
    let id: String
    let stageID: String
    let start: Int
    let end: Int
    let name: String

    var duration: Int { end - start }
}

/// The festival programme: stages and acts.
struct Programme: Sendable {
    let stages: [ProgrammeStage]
    let acts: [ProgrammeAct]

    func stage(_ id: String) -> ProgrammeStage? { stages.first { $0.id == id } }
    func act(_ id: String) -> ProgrammeAct? { acts.first { $0.id == id } }

    /// DEMO DATA, invented: the acts and their times are made up for the demo on 13 Dec 2026. The
    /// stages are the halls of the HALO Events Center, where the demo takes place (the ids and
    /// names of the zones in `Venue/Resources/halo-events.json`). The festival day is the day
    /// the app runs. A real programme would come from the organizer, not from the source code.
    static let demo: Programme = {
        func act(_ id: String, _ stage: String, _ start: String, _ end: String, _ name: String) -> ProgrammeAct {
            // The literals below are known to be valid.
            ProgrammeAct(
                id: id, stageID: stage,
                start: ProgrammeTime.festivalMinutes(hhmm: start) ?? 0,
                end: ProgrammeTime.festivalMinutes(hhmm: end) ?? 0,
                name: name
            )
        }
        return Programme(
            stages: [
                ProgrammeStage(id: "s1", name: "Nexus Hall"),
                ProgrammeStage(id: "s2", name: "Glow LED 360"),
                ProgrammeStage(id: "s3", name: "Aura Lounge"),
            ],
            acts: [
                act("a01", "s1", "1800", "1900", "Vântul de Est"),
                act("a02", "s1", "1930", "2045", "Orchestra Farului"),
                act("a03", "s1", "2115", "2230", "Corina Val"),
                act("a04", "s1", "2300", "0030", "Marea Neagră Sound"),
                act("a05", "s1", "0100", "0230", "DJ Faleză"),
                act("a06", "s2", "1830", "1930", "Trei Pescăruși"),
                act("a07", "s2", "2000", "2100", "Ana Mărgean"),
                act("a08", "s2", "2130", "2245", "Briza"),
                act("a09", "s3", "2315", "0045", "Nisip Fin"),
                act("a10", "s3", "0115", "0230", "After cu DJ Dig"),
            ]
        )
    }()
}

/// Festival minutes: parsing `HHmm` and showing `HH:mm`.
enum ProgrammeTime {
    /// Times before this belong to the night of the festival day.
    static let nightEnds = 6 * 60
    static let day = 24 * 60

    /// `HHmm`, exactly four ASCII digits, 0000–2359, as festival minutes; `nil` otherwise.
    static func festivalMinutes<S: StringProtocol>(hhmm: S) -> Int? {
        let bytes = Array(hhmm.utf8)
        guard bytes.count == 4, bytes.allSatisfy({ (0x30...0x39).contains($0) }) else { return nil }
        let digits = bytes.map { Int($0 - 0x30) }
        let hour = digits[0] * 10 + digits[1]
        let minute = digits[2] * 10 + digits[3]
        guard hour < 24, minute < 60 else { return nil }
        let minutes = hour * 60 + minute
        return minutes < nightEnds ? minutes + day : minutes
    }

    /// "23:30", "00:45".
    static func clock(_ festivalMinutes: Int) -> String {
        let minutes = ((festivalMinutes % day) + day) % day
        return String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }

    /// "21:15–22:30".
    static func range(_ start: Int, _ end: Int) -> String {
        "\(clock(start))–\(clock(end))"
    }
}

/// One programme change, read from an announcement's machine line.
struct ProgrammeChange: Equatable, Sendable {
    enum Start: Equatable, Sendable {
        /// `-`: as in the built-in programme.
        case unchanged
        /// `x`.
        case cancelled
        /// `HHmm`, as festival minutes.
        case at(Int)
    }

    let actID: String
    let start: Start
    /// `nil` for `-`: as in the built-in programme.
    let stageID: String?

    static let prefix = "@p1"

    /// The change in one machine line, or `nil` if the line is not a valid machine line for
    /// `programme` (unknown act or stage, bad time, wrong field count, nothing changed).
    static func parse<S: StringProtocol>(line: S, in programme: Programme = .demo) -> ProgrammeChange? {
        guard line.utf8.allSatisfy({ $0 < 0x80 }) else { return nil }
        let fields = line.split(separator: ";", omittingEmptySubsequences: false)
        guard fields.count == 4, fields[0] == prefix else { return nil }
        let actID = String(fields[1])
        guard programme.act(actID) != nil else { return nil }
        let start: Start
        switch fields[2] {
        case "-": start = .unchanged
        case "x": start = .cancelled
        default:
            guard let minutes = ProgrammeTime.festivalMinutes(hhmm: fields[2]) else { return nil }
            start = .at(minutes)
        }
        let stageID: String?
        if fields[3] == "-" {
            stageID = nil
        } else {
            guard programme.stage(String(fields[3])) != nil else { return nil }
            stageID = String(fields[3])
        }
        guard start != .unchanged || stageID != nil else { return nil }
        return ProgrammeChange(actID: actID, start: start, stageID: stageID)
    }

    /// The change an announcement carries and its human text (everything after the first
    /// newline, trimmed), or `nil` if it is not a programme change.
    static func parse(_ announcement: Announcement, in programme: Programme = .demo) -> (change: ProgrammeChange, humanText: String)? {
        guard announcement.kind == .scheduleChange else { return nil }
        let text = announcement.text
        let firstLine: Substring
        let rest: Substring
        if let newline = text.firstIndex(of: "\n") {
            firstLine = text[..<newline]
            rest = text[text.index(after: newline)...]
        } else {
            firstLine = text[...]
            rest = ""
        }
        guard let change = parse(line: firstLine, in: programme) else { return nil }
        return (change, rest.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

/// The text of an announcement as the person sees it: for a programme change only the human
/// text, never the machine line; every other announcement whole, unchanged.
enum AnnouncementText {
    static func shown(_ announcement: Announcement, in programme: Programme = .demo) -> String {
        // An offer shows its human text only, never the machine line (`Offer`, WIRE_FORMAT 20).
        if let offer = Offer.parse(announcement) { return offer.text }
        guard let parsed = ProgrammeChange.parse(announcement, in: programme) else { return announcement.text }
        guard parsed.humanText.isEmpty else { return parsed.humanText }
        // Only the machine line was sent: describe the change instead of showing it.
        return Strings.programmeChangeSummary(parsed.change, in: programme)
    }

    static func isProgrammeChange(_ announcement: Announcement) -> Bool {
        ProgrammeChange.parse(announcement) != nil
    }
}

/// An act as it stands now: the built-in act with the change that applies to it, if any.
struct ScheduledAct: Equatable, Sendable, Identifiable {
    let original: ProgrammeAct
    let stageID: String
    let start: Int
    let end: Int
    let isCancelled: Bool
    /// When the organizer issued the announcement that decides this act; `nil` if none does.
    let updatedAt: Date?

    var id: String { original.id }
    var isChanged: Bool { updatedAt != nil }

    /// `act` as in the built-in programme, with no change applied.
    static func builtIn(_ act: ProgrammeAct) -> ScheduledAct {
        ScheduledAct(original: act, stageID: act.stageID, start: act.start, end: act.end, isCancelled: false, updatedAt: nil)
    }
    var isTimeChanged: Bool { start != original.start }
    var isStageChanged: Bool { stageID != original.stageID }
}

extension Programme {
    /// The programme with the changes in `announcements` applied, skipping any not valid at
    /// `now`. For an act with several changes the newest `issuedAt` decides alone (on a tie,
    /// the larger id); a `-` in it means "as in the built-in programme".
    func applying(_ announcements: [Announcement], at now: Date) -> [ScheduledAct] {
        var deciding: [String: (change: ProgrammeChange, announcement: Announcement)] = [:]
        for announcement in announcements where announcement.isValid(at: now) {
            guard let (change, _) = ProgrammeChange.parse(announcement, in: self) else { continue }
            if let current = deciding[change.actID]?.announcement,
               (current.issuedAt, current.id) >= (announcement.issuedAt, announcement.id) {
                continue
            }
            deciding[change.actID] = (change, announcement)
        }
        return acts.map { act in
            guard let (change, announcement) = deciding[act.id] else {
                return .builtIn(act)
            }
            var start = act.start
            var cancelled = false
            switch change.start {
            case .unchanged: break
            case .cancelled: cancelled = true
            case let .at(minutes): start = minutes
            }
            return ScheduledAct(
                original: act,
                stageID: change.stageID ?? act.stageID,
                start: start,
                end: start + act.duration,
                isCancelled: cancelled,
                updatedAt: announcement.issuedAt
            )
        }
    }

    /// Acts by stage, in the order of `stages`, each stage ordered by start time.
    func byStage(_ acts: [ScheduledAct]) -> [(stage: ProgrammeStage, acts: [ScheduledAct])] {
        stages.map { stage in
            let onStage = acts
                .filter { $0.stageID == stage.id }
                .sorted { ($0.start, $0.id) < ($1.start, $1.id) }
            return (stage, onStage)
        }
    }
}
