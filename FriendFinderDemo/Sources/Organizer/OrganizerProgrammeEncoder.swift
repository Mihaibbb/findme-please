import Foundation

// The organizer's side of a programme change: the machine line and the full announcement
// text, the exact inverse of `ProgrammeChange.parse(line:)` in `App/Programme.swift`.
// Pure values and functions only, no SwiftUI (see `OrganizerProgrammeSelfCheck` in DEBUG
// builds, which round-trips every line this writes through the parser).
//
//     @p1;<actID>;<time>;<stage>
//
// `<time>` is the new start as `HHmm` (24 h), `x` for cancelled or `-` for unchanged;
// `<stage>` is the new stage id or `-` for unchanged. A cancelled act carries no new stage.

enum OrganizerProgrammeEncoder {
    /// The machine line for `change`, or `nil` when the parser would not read it back as the
    /// same change: unknown act or stage, nothing changed, a cancelled act with a new stage,
    /// or a start outside one festival day (06:00 up to 05:59 the next morning).
    static func machineLine(_ change: ProgrammeChange, in programme: Programme = .demo) -> String? {
        guard programme.act(change.actID) != nil else { return nil }
        let time: String
        switch change.start {
        case .unchanged: time = "-"
        case .cancelled:
            guard change.stageID == nil else { return nil }
            time = "x"
        case let .at(minutes):
            guard let hhmm = hhmm(festivalMinutes: minutes) else { return nil }
            time = hhmm
        }
        let stage: String
        if let stageID = change.stageID {
            guard programme.stage(stageID) != nil else { return nil }
            stage = stageID
        } else {
            stage = "-"
        }
        guard change.start != .unchanged || change.stageID != nil else { return nil }
        return [ProgrammeChange.prefix, change.actID, time, stage].joined(separator: ";")
    }

    /// The whole announcement text: the machine line, `\n`, then the human text, trimmed.
    static func announcementText(machineLine: String, humanText: String) -> String {
        machineLine + "\n" + humanText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The whole announcement text for `change` with the human text written for it, or `nil`
    /// when `change` has no machine line (see `machineLine(_:in:)`).
    static func announcementText(_ change: ProgrammeChange, in programme: Programme = .demo) -> String? {
        guard let line = machineLine(change, in: programme),
              let human = humanText(change, in: programme) else { return nil }
        return announcementText(machineLine: line, humanText: human)
    }

    /// The Romanian sentence for people, for example "Corina Val începe la 23:30, nu la 21:15.
    /// Scena Principală."; `nil` for an unknown act or stage.
    static func humanText(_ change: ProgrammeChange, in programme: Programme = .demo) -> String? {
        guard let act = programme.act(change.actID) else { return nil }
        let newStage = change.stageID.flatMap { programme.stage($0) }
        if change.stageID != nil, newStage == nil { return nil }
        switch change.start {
        case .cancelled:
            return OrganizerStrings.programmeCancelledText(act: act.name)
        case let .at(minutes):
            if let newStage {
                return OrganizerStrings.programmeMovedText(act: act.name, stage: newStage.name, at: ProgrammeTime.clock(minutes))
            }
            return OrganizerStrings.programmeRetimedText(
                act: act.name,
                at: ProgrammeTime.clock(minutes),
                was: ProgrammeTime.clock(act.start),
                stage: programme.stage(act.stageID)?.name ?? act.stageID
            )
        case .unchanged:
            guard let newStage else { return nil }
            return OrganizerStrings.programmeMovedSameTimeText(act: act.name, stage: newStage.name, at: ProgrammeTime.clock(act.start))
        }
    }

    /// The machine line at the start of `text`, if its first line is one the parser accepts.
    static func leadingMachineLine(of text: String, in programme: Programme = .demo) -> String? {
        let firstLine = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
        guard ProgrammeChange.parse(line: firstLine, in: programme) != nil else { return nil }
        return String(firstLine)
    }

    /// Festival minutes as `HHmm`, or `nil` outside one festival day, which the parser could
    /// not read back as the same minutes.
    static func hhmm(festivalMinutes minutes: Int) -> String? {
        let first = ProgrammeTime.nightEnds
        guard (first..<(first + ProgrammeTime.day)).contains(minutes) else { return nil }
        let clock = minutes % ProgrammeTime.day
        return String(format: "%02d%02d", clock / 60, clock % 60)
    }

    /// A clock time, hours 0–23 and minutes 0–59, as festival minutes: before 06:00 it is the
    /// night of the same festival day.
    static func festivalMinutes(hour: Int, minute: Int) -> Int {
        let minutes = hour * 60 + minute
        return minutes < ProgrammeTime.nightEnds ? minutes + ProgrammeTime.day : minutes
    }
}
