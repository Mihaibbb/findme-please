import Foundation

/// Romanian text for "te caută" and "a văzut". No gendered pronouns: the friend's name carries
/// the sentence.
extension Strings {
    /// The "…" menu switch; on by default.
    static let seekToggle = "Anunță prietenii când îi caut"

    /// The card's status line while the notice is out.
    static func seekSent(name: String) -> String { "Anunț trimis către \(name)" }

    /// The same line once the friend's phone reported that its user saw the notice.
    static func seekSeen(name: String, age: String) -> String { "\(name) a văzut anunțul · \(age)" }

    /// The banner and the notification title: the seeker's name.
    static func seekIncomingTitle(name: String) -> String { "\(name) te caută" }
    static let seekNotificationBody = "Deschide ca să vezi unde e."
    static let seekShowMe = "Arată-mi"
    static let seekAcknowledge = "Am văzut"
}
