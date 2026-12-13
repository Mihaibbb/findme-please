import FriendFinderKit
import Foundation

/// The ready-made announcements at the top of the composer. A button only fills the composer; it
/// never sends, and what it fills can never be sent as it is: a template has blanks between « and
/// » (`OrganizerPresetText`) that must be replaced first, and the send button stays off until
/// they are. Sending then asks once more, showing the final text.
enum OrganizerPreset: String, CaseIterable, Identifiable {
    case scheduleChange
    case weather
    case lostChild
    case information

    var id: String { rawValue }

    var title: String {
        switch self {
        case .scheduleChange: OrganizerStrings.presetScheduleChange
        case .weather: OrganizerStrings.presetWeather
        case .lostChild: OrganizerStrings.presetLostChild
        case .information: OrganizerStrings.presetInformation
        }
    }

    var kind: AnnouncementKind {
        switch self {
        case .scheduleChange: .scheduleChange
        case .weather: .weather
        case .lostChild: .urgent
        case .information: .information
        }
    }

    /// A programme change lasts the night; a storm or a lost child is news for an hour.
    var validity: AnnouncementValidity {
        switch self {
        case .scheduleChange: .twelveHours
        case .weather, .lostChild: .hour
        case .information: .threeHours
        }
    }

    /// The template, with blanks; `nil` for the programme change, which has its own screen.
    var template: String? {
        switch self {
        case .scheduleChange: nil
        case .weather: OrganizerPresetText.weather
        case .lostChild: OrganizerPresetText.lostChild
        case .information: OrganizerPresetText.information
        }
    }
}

/// The composer's view of the draft. The draft stays one string, `draftText`, which `send()`
/// sends and `AnnouncementBudget` counts whole; the split into a machine line and a human part is
/// `OrganizerProgrammeEncoder`'s, and these only forward to it.
extension OrganizerModel {
    /// The machine line the draft starts with, while the kind is a programme change; `nil`
    /// for every other draft, which the composer shows as before.
    var draftProgrammeLine: String? {
        guard draftKind == .scheduleChange else { return nil }
        return OrganizerProgrammeEncoder.leadingMachineLine(of: draftText)
    }

    /// The part of the draft the organizer edits: after the machine line when there is one,
    /// otherwise the whole draft.
    var draftHumanText: String {
        get {
            guard let line = draftProgrammeLine else { return draftText }
            return OrganizerProgrammeEncoder.humanPart(of: draftText, machineLine: line)
        }
        set {
            guard let line = draftProgrammeLine else {
                draftText = newValue
                return
            }
            draftText = line + "\n" + newValue
        }
    }

    /// What a phone shows for the draft: the human text of a programme change, otherwise the
    /// whole draft, trimmed.
    var draftPreviewText: String {
        if let offerDraft { return offerDraft.text.trimmingCharacters(in: .whitespacesAndNewlines) }
        return OrganizerProgrammeEncoder.preview(of: draftText, machineLine: draftProgrammeLine)
    }

    /// The draft is not empty: replacing it would lose something the organizer wrote.
    var hasDraftToLose: Bool {
        if let offerDraft { return !offerDraft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// When the draft is a programme change for an act that already has a change in force which
    /// lasts longer than the draft will: the moment the old one ends. Until then the old one
    /// comes back as soon as the new one expires, which the composer says. `nil` otherwise.
    func replacedChangeOutlasting(draftAt now: Date) -> Date? {
        guard let line = draftProgrammeLine,
              let actID = ProgrammeChange.parse(line: line)?.actID else { return nil }
        let inForce = announcements
            .filter { $0.isValid(at: now) && ProgrammeChange.parse($0)?.change.actID == actID }
            .max { ($0.issuedAt, $0.id) < ($1.issuedAt, $1.id) }
        guard let inForce else { return nil }
        let newEnd = now.addingTimeInterval(TimeInterval(draftValidity.minutes) * 60)
        return inForce.expiresAt > newEnd ? inForce.expiresAt : nil
    }

    /// The draft came from a template and still has a « blank » to fill in.
    var draftHasBlank: Bool { draftIsFromTemplate && OrganizerPresetText.hasBlank(draftText) }

    /// Fills the composer with the template of `preset`, blanks included. A programme change is
    /// filled by `useProgrammeChange` instead.
    func apply(_ preset: OrganizerPreset) {
        guard let template = preset.template else { return }
        offerDraft = nil
        draftKind = preset.kind
        draftValidity = preset.validity
        draftText = template
        draftIsFromTemplate = true
        sendResult = nil
    }

    /// Fills the composer with a programme change: machine line, newline, human text.
    func useProgrammeChange(machineLine: String, humanText: String) {
        offerDraft = nil
        draftKind = OrganizerPreset.scheduleChange.kind
        draftValidity = OrganizerPreset.scheduleChange.validity
        draftText = OrganizerProgrammeEncoder.announcementText(machineLine: machineLine, humanText: humanText)
        draftIsFromTemplate = false
        sendResult = nil
    }

    /// Keeps the human text as an ordinary schedule-change announcement, without the line.
    func removeProgrammeLine() {
        guard draftProgrammeLine != nil else { return }
        draftText = draftHumanText.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
