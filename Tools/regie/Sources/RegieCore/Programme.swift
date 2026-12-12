import Foundation

// COPIED from the phone app, `FriendFinderDemo/Sources/App/Programme.swift` (branch
// `organizer-programme`, pull request #11). App files cannot be imported into a SwiftPM tool.
// KEEP THE TWO IN STEP: the demo programme, the parser and the "newest change decides" rule
// must be identical, or the Regie shows a programme the phones do not.
//
// Differences, only where the app uses FriendFinderKit types: an announcement is read through
// `ProgrammeAnnouncement` (its kind as the raw `AnnouncementKind` value), and
// `AnnouncementText` is left out (the Regie shows the human text through `Composer`).
//
// A programme change is an ordinary signed announcement of kind `scheduleChange` whose text
// starts with one machine line, then "\n", then the human text:
//
//     @p1;<actID>;<time>;<stage>
//
// `<time>` is the new start as `HHmm` (24 h), `x` for cancelled or `-` for unchanged;
// `<stage>` is the new stage id or `-` for unchanged; at least one of the two is not `-`.
// Anything else is not a machine line, and the announcement is shown whole, as any other.

/// A stage of the festival.
public struct ProgrammeStage: Equatable, Sendable, Identifiable {
    public let id: String
    public let name: String
}

/// One act of the built-in programme.
///
/// Times are festival minutes: minutes after midnight of the festival day, where a time before
/// 06:00 belongs to the night of the same festival day and counts from 24:00 (01:00 is 1500).
public struct ProgrammeAct: Equatable, Sendable, Identifiable {
    public let id: String
    public let stageID: String
    public let start: Int
    public let end: Int
    public let name: String

    public var duration: Int { end - start }
}

/// The festival programme: stages and acts.
public struct Programme: Sendable {
    public let stages: [ProgrammeStage]
    public let acts: [ProgrammeAct]

    public func stage(_ id: String) -> ProgrammeStage? { stages.first { $0.id == id } }
    public func act(_ id: String) -> ProgrammeAct? { acts.first { $0.id == id } }

    /// Invented demo data. The festival day is the day the app runs.
    public static let demo: Programme = {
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
                ProgrammeStage(id: "s1", name: "Scena Principală"),
                ProgrammeStage(id: "s2", name: "Scena Plajă"),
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
                act("a09", "s2", "2315", "0045", "Nisip Fin"),
                act("a10", "s2", "0115", "0230", "After cu DJ Dig"),
            ]
        )
    }()
}

/// Festival minutes: parsing `HHmm` and showing `HH:mm`.
public enum ProgrammeTime {
    /// Times before this belong to the night of the festival day.
    public static let nightEnds = 6 * 60
    public static let day = 24 * 60

    /// `HHmm`, exactly four ASCII digits, 0000–2359, as festival minutes; `nil` otherwise.
    public static func festivalMinutes<S: StringProtocol>(hhmm: S) -> Int? {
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
    public static func clock(_ festivalMinutes: Int) -> String {
        let minutes = ((festivalMinutes % day) + day) % day
        return String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }

    /// "21:15–22:30".
    public static func range(_ start: Int, _ end: Int) -> String {
        "\(clock(start))–\(clock(end))"
    }

    /// Regie only (the phone uses a wheel picker): what a person types, `23:30`, `2330`, `9:05`
    /// or `23.30`, as festival minutes; `nil` for anything else.
    public static func festivalMinutes(typed text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
            .flatMap { $0.split(separator: ".", omittingEmptySubsequences: false) }
        switch parts.count {
        case 1:
            return festivalMinutes(hhmm: trimmed)
        case 2:
            guard (1...2).contains(parts[0].count), parts[1].count == 2 else { return nil }
            let padded = (parts[0].count == 1 ? "0" : "") + parts[0] + parts[1]
            return festivalMinutes(hhmm: padded)
        default:
            return nil
        }
    }
}

/// One programme change, read from an announcement's machine line.
public struct ProgrammeChange: Equatable, Sendable {
    public enum Start: Equatable, Sendable {
        /// `-`: as in the built-in programme.
        case unchanged
        /// `x`.
        case cancelled
        /// `HHmm`, as festival minutes.
        case at(Int)
    }

    public let actID: String
    public let start: Start
    /// `nil` for `-`: as in the built-in programme.
    public let stageID: String?

    public static let prefix = "@p1"

    public init(actID: String, start: Start, stageID: String?) {
        self.actID = actID
        self.start = start
        self.stageID = stageID
    }

    /// The change in one machine line, or `nil` if the line is not a valid machine line for
    /// `programme` (unknown act or stage, bad time, wrong field count, nothing changed).
    public static func parse<S: StringProtocol>(line: S, in programme: Programme = .demo) -> ProgrammeChange? {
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
    public static func parse(_ announcement: ProgrammeAnnouncement, in programme: Programme = .demo) -> (change: ProgrammeChange, humanText: String)? {
        guard announcement.kind == AnnouncementKindValue.scheduleChange else { return nil }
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
        // A "\r\n" line end from a Windows-style editor is still one line end.
        let line = firstLine.hasSuffix("\r") ? firstLine.dropLast() : firstLine
        guard let change = parse(line: line, in: programme) else { return nil }
        return (change, rest.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

/// Regie only: the parts of a FriendFinderKit `Announcement` the programme needs, so this
/// module stays free of the engine.
public struct ProgrammeAnnouncement: Equatable, Sendable {
    public let id: UInt64
    /// The raw `AnnouncementKind` value (see `AnnouncementKindValue`).
    public let kind: UInt8
    public let text: String
    public let issuedAt: Date
    public let expiresAt: Date

    public init(id: UInt64, kind: UInt8, text: String, issuedAt: Date, expiresAt: Date) {
        self.id = id
        self.kind = kind
        self.text = text
        self.issuedAt = issuedAt
        self.expiresAt = expiresAt
    }

    /// As `Announcement.isValid(at:)` in FriendFinderKit: until `expiresAt`.
    public func isValid(at date: Date) -> Bool { date < expiresAt }
}

/// An act as it stands now: the built-in act with the change that applies to it, if any.
public struct ScheduledAct: Equatable, Sendable, Identifiable {
    public let original: ProgrammeAct
    public let stageID: String
    public let start: Int
    public let end: Int
    public let isCancelled: Bool
    /// When the organizer issued the announcement that decides this act; `nil` if none does.
    public let updatedAt: Date?

    public var id: String { original.id }
    public var isChanged: Bool { updatedAt != nil }
    public var isTimeChanged: Bool { start != original.start }
    public var isStageChanged: Bool { stageID != original.stageID }
}

extension Programme {
    /// The programme with the changes in `announcements` applied, skipping any not valid at
    /// `now`. For an act with several changes the newest `issuedAt` decides alone (on a tie,
    /// the larger id); a `-` in it means "as in the built-in programme".
    public func applying(_ announcements: [ProgrammeAnnouncement], at now: Date) -> [ScheduledAct] {
        var deciding: [String: (change: ProgrammeChange, announcement: ProgrammeAnnouncement)] = [:]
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
                return ScheduledAct(original: act, stageID: act.stageID, start: act.start, end: act.end, isCancelled: false, updatedAt: nil)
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
    public func byStage(_ acts: [ScheduledAct]) -> [(stage: ProgrammeStage, acts: [ScheduledAct])] {
        stages.map { stage in
            let onStage = acts
                .filter { $0.stageID == stage.id }
                .sorted { ($0.start, $0.id) < ($1.start, $1.id) }
            return (stage, onStage)
        }
    }
}
