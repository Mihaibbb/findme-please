import Foundation

enum RegieAlertStrings {
    static let title = "Acum"
    static let demo = "DEMO"
    static let demoNote = "Simulare: nimic nu pleacă până nu trimiți tu."
    static let nothing = "Nimic de făcut acum. Toate locurile sunt între praguri."

    static let sendOffer = "Trimite ofertă"
    static let sendAnnouncement = "Trimite anunț"

    static func redirect(_ name: String, load: Int, to other: String, otherLoad: Int) -> String {
        "\(name) e la \(load)% din maximul lui: trimite lumea la \(other) (\(otherLoad)%)"
    }
    static func empty(_ name: String, load: Int, shown: Bool) -> String {
        shown ? "\(name) e la \(load)% din maximul lui: trimite o ofertă celor din apropiere"
              : "\(name) e aproape gol: trimite o ofertă celor din apropiere"
    }
    static func queue(_ name: String) -> String { "Coadă mare la \(name): deschide al doilea punct" }

    /// The prefilled texts of the two composers.
    static func announcementText(from name: String, to other: String) -> String {
        "\(name.prefix(30)) e aglomerat. \(other.prefix(30)) e mai liber acum, treceți pe acolo."
    }
    static func offerText(_ name: String) -> String { "Vino la \(name): acum e liber, fără coadă." }

    // The list of rules
    static let rulesRow = "Reguli"
    static let rulesDetail = "Ce alerte apar în cardul ACUM și când"
    static let rulesTitle = "Reguli"
    static let rulesNote = "Doar de citit. Procentul unui loc e numărul de persoane de acum față de cel mai aglomerat moment al lui din toate zilele datelor demo (datele au capacitate doar pentru cele trei hale, iar numerele lor o depășesc)."
    static let close = "Închide"

    static func ruleCrowded() -> String {
        "Un loc (scenă, food, bar) trece de \(RegieAlertRules.crowdedAbove)%: sugerează un loc de același fel, la cel mult \(RegieAlertRules.redirectMax)% și cu cel puțin \(RegieAlertRules.redirectGap) puncte mai jos. Buton: Trimite anunț."
    }
    static func ruleEmpty() -> String {
        "Un food sau un bar e sub \(RegieAlertRules.emptyBelow)%, iar festivalul e peste \(RegieAlertRules.festivalAbove)% din cel mai plin moment: sugerează o ofertă celor din apropiere. Buton: Trimite ofertă."
    }
    static func ruleQueue() -> String {
        "O intrare sau toaletele trec de \(RegieAlertRules.queueAbove)%: coadă mare, deschide al doilea punct. Fără buton."
    }
    static let ruleCrowdedTitle = "Loc aglomerat"
    static let ruleEmptyTitle = "Loc gol, festival plin"
    static let ruleQueueTitle = "Coadă"
    static let ruleOrder = "Cel mult trei alerte, în ordinea: loc aglomerat, coadă, loc gol."
}
