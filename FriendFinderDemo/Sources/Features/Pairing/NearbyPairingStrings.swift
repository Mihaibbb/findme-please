import FriendFinderKit
import Foundation

/// Romanian text of "Adaugă prin apropiere" and "Intră prin apropiere". Nothing here assumes a
/// gender: the other person's name carries the sentence ("Ana e acum în grupul tău").
///
/// The other phone's name is text from a stranger's phone. It goes through `PairingName` first
/// and is wrapped in direction isolates, so that a name written right to left cannot reorder
/// the words around it. `nil` stands for a phone that gave no usable name.
extension Strings {
    // MARK: Entries
    static let nearbyAdd = "Adaugă prin apropiere"
    static let nearbyAddHint = "Apropie telefonul de telefonul cuiva care vrea să intre în grup, fără cod QR."
    static let nearbyJoin = "Intră prin apropiere"
    static let nearbyJoinHint = "Apropie telefonul de telefonul cuiva din grup, fără cod QR."

    // MARK: Sheet
    static let nearbyTitle = "Prin apropiere"
    static let nearbyClose = "Închide"
    static let nearbyCancel = "Anulează"

    // MARK: Question before leaving a group
    static let nearbyReplaceMessage =
        "Ieși din grupul de acum și intri în grupul care te primește. Nu vei mai vedea prietenii din grupul de acum până te întorci."
    static let nearbyReplaceContinue = "Continuă"

    // MARK: Searching
    static let nearbySearchingTitle = "Apropiați telefoanele"
    static func nearbySearchingBody(role: PairingRole) -> String {
        switch role {
        case .inviter: "Țineți-le lipite. Pe celălalt telefon trebuie să fie deschis «Intră prin apropiere»."
        case .joiner: "Țineți-le lipite. Pe celălalt telefon trebuie să fie deschis «Adaugă prin apropiere»."
        }
    }

    // MARK: Candidate found
    static func nearbyFoundTitle(name: String?) -> String {
        guard let name = PairingName.isolated(name) else { return "Am găsit celălalt telefon" }
        return "Am găsit telefonul lui \(name)"
    }
    static let nearbyFoundBody = "Țineți telefoanele aproape. Urmează un cod."

    // MARK: Code
    static func nearbyCodeTitle(role: PairingRole, name: String?) -> String {
        let who = PairingName.isolated(name)
        switch role {
        case .inviter: return who.map { "Adaugi pe \($0)?" } ?? "Adaugi acest telefon?"
        case .joiner: return who.map { "Intri în grupul lui \($0)?" } ?? "Intri în grupul acestui telefon?"
        }
    }
    static func nearbyCodeInstruction(name: String?) -> String {
        guard let name = PairingName.isolated(name) else { return "Pe celălalt telefon trebuie să apară același cod" }
        return "Pe telefonul lui \(name) trebuie să apară același cod"
    }
    static func nearbyCodeWhy(role: PairingRole, name: String?) -> String {
        let who = PairingName.isolated(name) ?? "celălalt telefon"
        switch role {
        case .inviter: return "Așa nu intră în grup altcineva din jur, în locul lui \(who)."
        case .joiner: return "Așa știi că intri în grupul lui \(who), nu într-unul al altcuiva."
        }
    }
    /// The digits read one by one when the code has VoiceOver focus: "8, 4, 6, 4".
    static func nearbyCodeSpoken(_ code: String) -> String {
        code.map(String.init).joined(separator: ", ")
    }
    static let nearbyCodeLabel = "Cod"
    static let nearbySame = "E același cod"
    static let nearbyDifferent = "E alt cod"

    // MARK: Waiting
    static func nearbyWaitingTitle(name: String?) -> String {
        guard let name = PairingName.isolated(name) else { return "Aștept celălalt telefon" }
        return "Aștept confirmarea lui \(name)"
    }
    static let nearbyWaitingBody = "Imediat ce se apasă «E același cod» și pe celălalt telefon, se termină."

    // MARK: Done
    static func nearbyDoneTitle(role: PairingRole, name: String?) -> String {
        let who = PairingName.isolated(name)
        switch role {
        case .inviter: return who.map { "\($0) e acum în grupul tău" } ?? "Celălalt telefon e acum în grupul tău"
        case .joiner: return who.map { "Ești în grupul lui \($0)" } ?? "Ești în grupul celuilalt telefon"
        }
    }

    // MARK: Failures
    static let nearbyTryAgain = tryAgain

    static let nearbyFailTimedOutTitle = "S-a scurs timpul"
    static let nearbyFailTimedOutBody = "Au trecut 60 de secunde. Încearcă din nou, cu telefoanele lipite."
    static func nearbyFailTimedOutAfterConfirmBody(name: String?) -> String {
        let who = PairingName.isolated(name).map { "telefonul lui \($0)" } ?? "celălalt telefon"
        return "Poate că a intrat deja în grup: uită-te pe \(who). Dacă nu, încearcă din nou."
    }
    static let nearbyFailSeveralTitle = "Prea multe telefoane aproape"
    static let nearbyFailSeveralBody = "Depărtați-vă de ceilalți și încercați din nou. Nu s-a trimis nimic."
    static let nearbyFailMovedAwayTitle = "Telefoanele s-au depărtat"
    static let nearbyFailMovedAwayBody = "Țineți-le lipite până apăsați amândoi «E același cod». Nu s-a trimis nimic."
    static let nearbyFailRejectedTitle = "Ai spus că nu e același cod"
    static let nearbyFailRejectedBody = "Nu s-a trimis nimic. Încearcă din nou doar dacă știi sigur al cui e celălalt telefon."
    static func nearbyFailPeerCancelledTitle(name: String?) -> String {
        guard let name = PairingName.isolated(name) else { return "Celălalt telefon a oprit" }
        return "\(name) a oprit"
    }
    static let nearbyFailPeerCancelledBody = "Nu s-a trimis nimic. Încearcă din nou când sunteți gata."
    static let nearbyFailPeerDifferentTitle = "Pe celălalt telefon e alt cod"
    static let nearbyFailPeerDifferentBody = "Codurile nu se potrivesc, deci nu s-a trimis nimic. Încearcă din nou doar dacă știi sigur al cui e celălalt telefon."
    static let nearbyFailProtocolTitle = "Ceva n-a mers"
    static let nearbyFailProtocolBody = "Celălalt telefon a trimis ceva care nu se potrivește. Nimic nu s-a schimbat. Încearcă din nou."
    static let nearbyFailInterruptedTitle = "Căutarea s-a întrerupt de mai multe ori"
    static let nearbyFailInterruptedBody = "Celălalt telefon s-a oprit de mai multe ori înainte să apară codul. Nu s-a trimis nimic. Uită-te cine mai e lângă voi și încearcă din nou."
    static let nearbyFailLeftAppTitle = "Căutarea s-a oprit"
    static let nearbyFailLeftAppBody = "Merge doar cât aplicația e deschisă pe ecran."
}

/// The name another phone gives itself, made safe to put on screen.
enum PairingName {
    /// The most the other phone may send (UTF-8 bytes).
    static let maxBytes = 24

    /// `name` without control, format (bidirectional marks and joiners too), separator,
    /// private-use and unassigned scalars, runs of spaces folded, ends trimmed, cut at a character
    /// boundary within 24 bytes. `nil` when nothing is left. Only the forbidden scalar goes, never
    /// the character it sits in: an emoji joined by a zero-width joiner stays, as its parts.
    static func clean(_ name: String?) -> String? {
        guard let name else { return nil }
        var text = ""
        var lastWasSpace = true
        let allowed = String(String.UnicodeScalarView(name.unicodeScalars.filter { !Self.isForbidden($0) }))
        for character in allowed {
            let scalars = character.unicodeScalars
            if scalars.allSatisfy({ $0.properties.generalCategory == .spaceSeparator || $0 == "\t" }) {
                if !lastWasSpace { text.append(" ") }
                lastWasSpace = true
                continue
            }
            let next = text + String(character)
            if next.utf8.count > maxBytes { break }
            text = next
            lastWasSpace = false
        }
        while text.hasSuffix(" ") { text.removeLast() }
        return text.isEmpty ? nil : text
    }

    /// `clean(name)` between a first-strong isolate and its closing mark, so a right-to-left name
    /// stays in its own run. These two marks are added here, after the name was cleaned.
    static func isolated(_ name: String?) -> String? {
        clean(name).map { "\u{2068}\($0)\u{2069}" }
    }

    private static func isForbidden(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator, .privateUse, .surrogate, .unassigned:
            return true
        default:
            return scalar.value == 0x2028 || scalar.value == 0x2029
        }
    }
}
