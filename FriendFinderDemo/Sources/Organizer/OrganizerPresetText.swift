import Foundation

/// The templates of the ready-made announcements, and the one rule that keeps a template from
/// being sent as it is. Foundation only (see `scripts/programme-harness.sh`).
///
/// A template never carries an invented fact. Where a fact belongs it has a blank, written
/// between « and »: «nume», «loc». The organizer replaces every blank, markers included, with
/// the real thing; while one is left, nothing can be sent (`maySend`). So a preset can be
/// opened, read and edited, but never sent without being read.
enum OrganizerPresetText {
    static let blankOpen: Character = "«"
    static let blankClose: Character = "»"

    static let weather = "Vreme rea: «ce vine și când». Adăpostiți-vă la «loc» și stați departe de scene și de stâlpi."
    static let lostChild = "Căutăm un copil pierdut: «nume», «vârstă», «cum e îmbrăcat». Dacă vedeți copilul, rămâneți lângă el și anunțați «loc de întâlnire» sau orice voluntar."
    static let information = "«Ce trebuie să afle participanții». «Unde sau până când»."

    /// The text still has a blank (or a half of one) to fill in.
    static func hasBlank(_ text: String) -> Bool {
        text.contains(blankOpen) || text.contains(blankClose)
    }

    /// The text is something the organizer may send: not empty, within the byte budget and, when
    /// it came from a template, without a blank left. A text the organizer wrote freely may
    /// contain « or » like any other character.
    static func maySend(_ text: String, fromTemplate: Bool) -> Bool {
        AnnouncementBudget.bytes(text) > 0 && AnnouncementBudget.remaining(text) >= 0 && !(fromTemplate && hasBlank(text))
    }
}
