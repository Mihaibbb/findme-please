import FriendFinderKit
import Foundation

/// The ready-made announcements at the top of the composer. Each only fills the composer;
/// nothing is sent until the organizer confirms, as for any announcement.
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

    /// The default text; `nil` for the programme change, which is written by its own screen.
    var text: String? {
        switch self {
        case .scheduleChange: nil
        case .weather: OrganizerStrings.presetWeatherText
        case .lostChild: OrganizerStrings.presetLostChildText
        case .information: OrganizerStrings.presetInformationText
        }
    }
}

/// The composer's view of a programme change. The draft stays one string, `draftText`, which
/// `send()` sends and `AnnouncementBudget` counts whole, machine line and newline included;
/// these only split it for the screen.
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
            guard draftProgrammeLine != nil else { return draftText }
            guard let newline = draftText.firstIndex(of: "\n") else { return "" }
            return String(draftText[draftText.index(after: newline)...])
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
        guard let line = draftProgrammeLine else {
            return draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let human = draftHumanText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard human.isEmpty, let change = ProgrammeChange.parse(line: line) else { return human }
        // A programme change sent without human text is described by each phone.
        return Strings.programmeChangeSummary(change, in: .demo)
    }

    /// Fills the composer with `preset`; the programme change is filled by `useProgrammeChange`.
    func apply(_ preset: OrganizerPreset) {
        guard let text = preset.text else { return }
        draftKind = preset.kind
        draftValidity = preset.validity
        draftText = text
        sendResult = nil
    }

    /// Fills the composer with a programme change: machine line, newline, human text.
    func useProgrammeChange(machineLine: String, humanText: String) {
        draftKind = OrganizerPreset.scheduleChange.kind
        draftValidity = OrganizerPreset.scheduleChange.validity
        draftText = OrganizerProgrammeEncoder.announcementText(machineLine: machineLine, humanText: humanText)
        sendResult = nil
    }

    /// Keeps the human text as an ordinary schedule-change announcement, without the line.
    func removeProgrammeLine() {
        guard draftProgrammeLine != nil else { return }
        draftText = draftHumanText.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
