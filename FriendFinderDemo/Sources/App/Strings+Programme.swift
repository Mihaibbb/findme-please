import Foundation

/// The texts of the programme page and of programme changes. Foundation only, so that
/// `Programme.swift` and this file can be compiled and checked on their own.
extension Strings {
    // MARK: Switch at the top of the Anunțuri tab
    static let announcementsSwitchLabel = "Ce vrei să vezi"
    static let announcementsSegmentList = "Anunțuri"
    static let announcementsSegmentProgramme = "Program"

    // MARK: Programme page
    static let programmeTitle = "Program"
    static let programmeIntro = "Programul se actualizează singur, și fără internet."
    static let programmeCancelled = "Anulat"
    /// "mutat de pe Nexus Hall".
    static func programmeMovedFrom(_ stage: String) -> String { "mutat de pe \(stage)" }
    /// "Actualizat la 21:04". The app cannot tell whether it came over Bluetooth or the internet.
    static func programmeUpdatedAt(_ date: Date) -> String {
        "Actualizat la \(date.formatted(.dateTime.hour().minute().locale(Locale(identifier: "ro_RO"))))"
    }
    static func programmeWasAt(_ time: String) -> String { "înainte la \(time)" }
    static let programmeOpenHint = "Deschide programul"

    /// Shown for a programme change sent without human text: "DJ Faleză: anulat".
    static func programmeChangeSummary(_ change: ProgrammeChange, in programme: Programme) -> String {
        let name = programme.act(change.actID)?.name ?? change.actID
        var parts: [String] = []
        switch change.start {
        case .unchanged: break
        case .cancelled: parts.append("anulat")
        case let .at(minutes): parts.append("începe la \(ProgrammeTime.clock(minutes))")
        }
        if let stageID = change.stageID, let stage = programme.stage(stageID) {
            parts.append("pe \(stage.name)")
        }
        return "\(name): \(parts.joined(separator: ", "))"
    }
}
