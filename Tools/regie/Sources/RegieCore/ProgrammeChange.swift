import Foundation

// COPIED from the phone app, `FriendFinderDemo/Sources/Organizer/OrganizerProgrammeEncoder.swift`
// (branch `organizer-programme`, pull request #11), renamed `ProgrammeEncoder`. KEEP THE TWO IN
// STEP: for the same change the Regie must write byte for byte the same announcement text as
// the phone organizer (checked by `fullTextsMatchThePhoneByteForByte` in the tests). The
// Romanian sentences are in `OrganizerSentences` in `Strings.swift`, copied as well.
//
// The organizer's side of a programme change: the machine line and the full announcement
// text, the exact inverse of `ProgrammeChange.parse(line:)` in `Programme.swift`.
//
//     @p1;<actID>;<time>;<stage>
//
// `<time>` is the new start as `HHmm` (24 h), `x` for cancelled or `-` for unchanged;
// `<stage>` is the new stage id or `-` for unchanged. A cancelled act carries no new stage.

public enum ProgrammeEncoder {
    /// The machine line for `change`, or `nil` when the parser would not read it back as the
    /// same change: unknown act or stage, nothing changed, a cancelled act with a new stage,
    /// or a start outside one festival day (06:00 up to 05:59 the next morning).
    public static func machineLine(_ change: ProgrammeChange, in programme: Programme = .demo) -> String? {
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
    public static func announcementText(machineLine: String, humanText: String) -> String {
        machineLine + "\n" + humanText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The whole announcement text for `change` with the human text written for it, or `nil`
    /// when `change` has no machine line (see `machineLine(_:in:)`).
    public static func announcementText(_ change: ProgrammeChange, in programme: Programme = .demo) -> String? {
        guard let line = machineLine(change, in: programme),
              let human = humanText(change, in: programme) else { return nil }
        return announcementText(machineLine: line, humanText: human)
    }

    /// The Romanian sentence for people, for example "Corina Val începe la 23:30, nu la 21:15.
    /// Scena Principală."; `nil` for an unknown act or stage.
    public static func humanText(_ change: ProgrammeChange, in programme: Programme = .demo) -> String? {
        guard let act = programme.act(change.actID) else { return nil }
        let newStage = change.stageID.flatMap { programme.stage($0) }
        if change.stageID != nil, newStage == nil { return nil }
        switch change.start {
        case .cancelled:
            return OrganizerSentences.programmeCancelledText(act: act.name)
        case let .at(minutes):
            if let newStage {
                return OrganizerSentences.programmeMovedText(act: act.name, stage: newStage.name, at: ProgrammeTime.clock(minutes))
            }
            return OrganizerSentences.programmeRetimedText(
                act: act.name,
                at: ProgrammeTime.clock(minutes),
                was: ProgrammeTime.clock(act.start),
                stage: programme.stage(act.stageID)?.name ?? act.stageID
            )
        case .unchanged:
            guard let newStage else { return nil }
            return OrganizerSentences.programmeMovedSameTimeText(act: act.name, stage: newStage.name, at: ProgrammeTime.clock(act.start))
        }
    }

    /// The machine line at the start of `text`, if its first line is one the parser accepts.
    public static func leadingMachineLine(of text: String, in programme: Programme = .demo) -> String? {
        let firstLine = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
        guard ProgrammeChange.parse(line: firstLine, in: programme) != nil else { return nil }
        return String(firstLine)
    }

    /// Festival minutes as `HHmm`, or `nil` outside one festival day, which the parser could
    /// not read back as the same minutes.
    public static func hhmm(festivalMinutes minutes: Int) -> String? {
        let first = ProgrammeTime.nightEnds
        guard (first..<(first + ProgrammeTime.day)).contains(minutes) else { return nil }
        let clock = minutes % ProgrammeTime.day
        return String(format: "%02d%02d", clock / 60, clock % 60)
    }

    /// A clock time, hours 0–23 and minutes 0–59, as festival minutes: before 06:00 it is the
    /// night of the same festival day.
    public static func festivalMinutes(hour: Int, minute: Int) -> Int {
        let minutes = hour * 60 + minute
        return minutes < ProgrammeTime.nightEnds ? minutes + ProgrammeTime.day : minutes
    }
}

/// What the "Program" section's choices make of one act, as the phone's
/// `OrganizerProgrammeActScreen` builds its change (copied logic, keep in step): always
/// relative to the act as printed. "Ora nouă" counts only when the time differs from the
/// printed start; "Altă scenă" is the stage other than the printed one; "Anulat" excludes both.
public struct ProgrammeChoice: Equatable, Sendable {
    public var changesTime: Bool
    /// The new start, in festival minutes; used when `changesTime`.
    public var time: Int
    public var changesStage: Bool
    public var cancelled: Bool

    public init(changesTime: Bool = false, time: Int, changesStage: Bool = false, cancelled: Bool = false) {
        self.changesTime = changesTime
        self.time = time
        self.changesStage = changesStage
        self.cancelled = cancelled
    }

    /// Regie only: the choices that describe `act` as it stands now, so selecting a changed act
    /// starts from what the phones show. An unchanged act starts with a time 30 minutes after
    /// its printed start, as on the phone, so turning "Ora nouă" on is already a change.
    public init(current act: ScheduledAct) {
        let printed = act.original
        cancelled = act.isCancelled
        changesTime = !act.isCancelled && act.isTimeChanged
        time = act.isTimeChanged ? act.start : printed.start + 30
        changesStage = !act.isCancelled && act.isStageChanged
    }

    /// The change for `act`; may be one the encoder refuses (nothing changed).
    public func change(for act: ProgrammeAct, in programme: Programme = .demo) -> ProgrammeChange {
        if cancelled { return ProgrammeChange(actID: act.id, start: .cancelled, stageID: nil) }
        let start: ProgrammeChange.Start = changesTime && time != act.start ? .at(time) : .unchanged
        let otherStage = programme.stages.first { $0.id != act.stageID }
        return ProgrammeChange(actID: act.id, start: start, stageID: changesStage ? otherStage?.id : nil)
    }
}
