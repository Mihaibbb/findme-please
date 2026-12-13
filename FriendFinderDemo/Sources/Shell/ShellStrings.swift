import Foundation

/// The texts of the Nibiru shell and of Wrapped, in Romanian, gender-neutral about people.
/// The shell has its own file so FindMe's `Strings` stays untouched.
enum ShellStrings {
    static let festivalName = "Nibiru Festival"
    static let wordmark = "NIBIRU"
    static let place = "Costinești"
    static let edition = "Ediția 2026"
    static let moduleName = "FindMe"
    static func backToHost(_ host: String) -> String { "\(host)" }
    static func backToHostHint(_ host: String) -> String { "Înapoi în aplicația \(host)" }

    // Tabs
    static let tabHome = "Acasă"
    static let tabTicket = "Bilet"
    static let tabCard = "Card"
    static let tabLineup = "Line-up"
    static let tabFindMe = "FindMe"

    // Home
    static let homeGreeting = "Bine ai venit"
    static let homeSubtitle = "Costinești · Ediția 2026"
    static let homeTicketTile = "Biletul tău"
    static let homeTicketValue = "Valabil 3 zile"
    static let homeCardTile = "Card cashless"
    static let homeLineupTile = "Line-up"
    static let homeLineupValue = "Scene și ore"
    static let findMeTitle = "FindMe"
    static let findMeTagline = "Găsește-ți prietenii în festival, chiar și fără semnal."
    static let findMeModule = "Modul"
    static let findMeOpen = "Deschide"
    static let findMeNoGroup = "Creează sau intră într-un grup"
    static func findMeFriends(_ count: Int) -> String {
        count == 1 ? "1 prieten în grup" : "\(count) prieteni în grup"
    }
    static func findMeUnread(_ count: Int) -> String {
        count == 1 ? "1 anunț nou" : "\(count) anunțuri noi"
    }
    static let wrappedTile = "Nibiru Wrapped"
    static let wrappedTileText = "Povestea festivalului tău, în câteva cărți. Calculată pe telefonul tău."
    static let wrappedOpen = "Vezi povestea"
    static let newsTitle = "Știri"
    static let newsAll = "Toate știrile"

    // Ticket
    static let ticketTitle = "Bilet"
    static let ticketHolder = "Participant"
    static let ticketType = "Tip bilet"
    static let ticketDays = "Zilele"
    static func ticketDay(_ number: Int) -> String { "Ziua \(number)" }
    static let ticketHint = "Arată codul la intrare. Funcționează și fără internet."
    static let ticketWristband = "Brățară"
    static let ticketCode = "Cod"

    // Card
    static let cardTitle = "Card cashless"
    static let cardBalance = "Sold"
    static let cardTopUp = "Încarcă 50 lei"
    static let cardTransactions = "Tranzacții"
    static let cardDemoNote = "Date de demonstrație. Încărcarea de aici nu mișcă bani."
    static func lei(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(2)).locale(Locale(identifier: "ro_RO"))) + " lei"
    }
    static func leiSigned(_ value: Double) -> String {
        (value > 0 ? "+" : "−") + lei(abs(value))
    }

    // Line-up
    static let lineupTitle = "Line-up"

    // News
    static let newsScreenTitle = "Știri"

    // Wrapped
    static let wrappedTitle = "Nibiru Wrapped"
    static let wrappedClose = "Închide"
    static let wrappedShare = "Distribuie"
    static let wrappedShareHint = "Trimite cartea ca imagine"
    static let wrappedPaused = "Pauză"
    static let wrappedPrivacy = "Calculat pe telefonul tău. Nimic nu pleacă de aici."
    static let wrappedFooter = "Nibiru Wrapped"
    static let wrappedMockNote = "Date de demonstrație"
    static let wrappedNext = "Următoarea carte"
    static let wrappedPrevious = "Cartea dinainte"
    static func wrappedCardPosition(_ index: Int, of count: Int) -> String { "Cartea \(index + 1) din \(count)" }
}
