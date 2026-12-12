import Foundation

/// The Romanian sentences the organizer's composer writes for a programme change. Foundation
/// only, so the encoder that uses them can be checked on its own (`scripts/programme-harness.sh`).
enum OrganizerProgrammeStrings {
    /// "Corina Val începe la 23:30, nu la 21:15. Nexus Hall."
    static func retimed(act: String, at time: String, was oldTime: String, stage: String) -> String {
        "\(act) începe la \(time), nu la \(oldTime). \(stage)."
    }
    /// "Orchestra Farului se mută pe Glow LED 360, la 21:00."
    static func moved(act: String, stage: String, at time: String) -> String {
        "\(act) se mută pe \(stage), la \(time)."
    }
    /// "Marea Neagră Sound se mută pe Aura Lounge, tot la 23:00."
    static func movedSameTime(act: String, stage: String, at time: String) -> String {
        "\(act) se mută pe \(stage), tot la \(time)."
    }
    /// "DJ Faleză nu mai cântă în seara asta."
    static func cancelled(act: String) -> String {
        "\(act) nu mai cântă în seara asta."
    }
    /// A cancelled act is back: "DJ Faleză cântă totuși, la 01:00, pe Nexus Hall."
    static func resumed(act: String, at time: String, stage: String) -> String {
        "\(act) cântă totuși, la \(time), pe \(stage)."
    }
}
