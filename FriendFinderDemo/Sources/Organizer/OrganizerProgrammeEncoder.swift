import Foundation

// The organizer's side of a programme change: the machine line and the full announcement text,
// the exact inverse of `ProgrammeChange.parse(line:)` in `App/Programme.swift`. The format is in
// docs/WIRE_FORMAT.md, section 18.
// Pure values and functions only, no SwiftUI (see `OrganizerProgrammeSelfCheck` in DEBUG builds,
// which round-trips every line this writes through the parser and the page's own computation).
//
// Why a change is written from a whole target state: on a phone the newest announcement for an
// act decides alone, and its `-` means "as in the built-in programme". A line that only said
// what is new since the last change would silently undo the last change. So the composer starts
// from the programme as it stands now (the built-in one with the changes in force), lets the
// organizer edit that, and writes the line for the whole result: a field equal to the built-in
// value is `-`, a different one is written out.

/// What an act should be after a change: its whole state, not the difference.
struct ProgrammeTarget: Equatable, Sendable {
    let actID: String
    let isCancelled: Bool
    /// Festival minutes. Not used when the act is cancelled.
    let start: Int
    let stageID: String

    init(actID: String, isCancelled: Bool, start: Int, stageID: String) {
        self.actID = actID
        self.isCancelled = isCancelled
        self.start = start
        self.stageID = stageID
    }

    /// The state the programme shows now.
    init(_ scheduled: ScheduledAct) {
        self.init(actID: scheduled.id, isCancelled: scheduled.isCancelled, start: scheduled.start, stageID: scheduled.stageID)
    }

    /// The state of the built-in `act` once `change` is applied to it.
    init(applying change: ProgrammeChange, to act: ProgrammeAct) {
        var start = act.start
        var cancelled = false
        switch change.start {
        case .unchanged: break
        case .cancelled: cancelled = true
        case let .at(minutes): start = minutes
        }
        self.init(actID: act.id, isCancelled: cancelled, start: start, stageID: change.stageID ?? act.stageID)
    }

    /// Nothing differs from what the programme shows now.
    func changesNothing(of current: ScheduledAct) -> Bool {
        if isCancelled || current.isCancelled { return isCancelled == current.isCancelled }
        return start == current.start && stageID == current.stageID
    }
}

enum OrganizerProgrammeEncoder {
    // MARK: Target to line

    /// The change that makes a phone show `target`, or `nil` when there is none: unknown act or
    /// stage, or a start outside one festival day (06:00 up to 05:59 the next morning).
    ///
    /// A cancelled act is `x` on its own stage. An act that goes back to the built-in programme
    /// has no `-;-` line (the parser refuses it), so it gets its built-in start written out.
    static func change(for target: ProgrammeTarget, in programme: Programme = .demo) -> ProgrammeChange? {
        guard let act = programme.act(target.actID), programme.stage(target.stageID) != nil else { return nil }
        if target.isCancelled {
            return ProgrammeChange(actID: act.id, start: .cancelled, stageID: nil)
        }
        guard hhmm(festivalMinutes: target.start) != nil else { return nil }
        let start: ProgrammeChange.Start = target.start == act.start ? .unchanged : .at(target.start)
        let stageID = target.stageID == act.stageID ? nil : target.stageID
        if start == .unchanged, stageID == nil {
            return ProgrammeChange(actID: act.id, start: .at(act.start), stageID: nil)
        }
        return ProgrammeChange(actID: act.id, start: start, stageID: stageID)
    }

    static func machineLine(for target: ProgrammeTarget, in programme: Programme = .demo) -> String? {
        change(for: target, in: programme).flatMap { machineLine($0, in: programme) }
    }

    /// The machine line for `change`, or `nil` when the parser would not read it back as the
    /// same change: unknown act or stage, nothing changed, a cancelled act with a new stage,
    /// or a start outside one festival day.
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

    // MARK: Texts

    /// The sentence for people that says what changes from what `current` shows: the new time
    /// against the time on the page now, "se mută pe", "nu mai cântă". `nil` when nothing
    /// changes or the act or stage is unknown.
    static func humanText(for target: ProgrammeTarget, current: ScheduledAct, in programme: Programme = .demo) -> String? {
        guard let act = programme.act(target.actID), act.id == current.id,
              let stage = programme.stage(target.stageID),
              !target.changesNothing(of: current) else { return nil }
        let time = ProgrammeTime.clock(target.start)
        if target.isCancelled {
            return OrganizerProgrammeStrings.cancelled(act: act.name)
        }
        if current.isCancelled {
            return OrganizerProgrammeStrings.resumed(act: act.name, at: time, stage: stage.name)
        }
        switch (target.stageID != current.stageID, target.start != current.start) {
        case (false, _):
            return OrganizerProgrammeStrings.retimed(
                act: act.name, at: time, was: ProgrammeTime.clock(current.start), stage: stage.name
            )
        case (true, true):
            return OrganizerProgrammeStrings.moved(act: act.name, stage: stage.name, at: time)
        case (true, false):
            return OrganizerProgrammeStrings.movedSameTime(act: act.name, stage: stage.name, at: time)
        }
    }

    /// The whole announcement text for `target`: the machine line, `\n`, the human text.
    static func announcementText(for target: ProgrammeTarget, current: ScheduledAct, in programme: Programme = .demo) -> String? {
        guard let line = machineLine(for: target, in: programme),
              let human = humanText(for: target, current: current, in: programme) else { return nil }
        return announcementText(machineLine: line, humanText: human)
    }

    /// The whole announcement text: the machine line, `\n`, then the human text, trimmed.
    static func announcementText(machineLine: String, humanText: String) -> String {
        machineLine + "\n" + humanText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: The draft, as one string

    // The composer's draft stays one string, which `send()` sends and `AnnouncementBudget` counts
    // whole, machine line and newline included. These only split it for the screen.

    /// The machine line the text starts with, if its first line is one the parser accepts.
    static func leadingMachineLine(of text: String, in programme: Programme = .demo) -> String? {
        let firstLine = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
        guard ProgrammeChange.parse(line: firstLine, in: programme) != nil else { return nil }
        return String(firstLine)
    }

    /// The part of a programme-change draft people read: what follows the machine line.
    static func humanPart(of draft: String, machineLine: String) -> String {
        guard let newline = draft.firstIndex(of: "\n") else { return "" }
        return String(draft[draft.index(after: newline)...])
    }

    /// What a phone shows for a draft: the human text of a programme change, otherwise the whole
    /// draft, trimmed. A programme change without human text is described by the phone itself.
    static func preview(of draft: String, machineLine: String?, in programme: Programme = .demo) -> String {
        guard let machineLine else { return draft.trimmingCharacters(in: .whitespacesAndNewlines) }
        let human = humanPart(of: draft, machineLine: machineLine).trimmingCharacters(in: .whitespacesAndNewlines)
        guard human.isEmpty, let change = ProgrammeChange.parse(line: machineLine, in: programme) else { return human }
        return Strings.programmeChangeSummary(change, in: programme)
    }

    // MARK: Times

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
