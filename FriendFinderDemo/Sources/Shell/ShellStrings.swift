import Foundation

/// The texts of the Nibiru shell and of Wrapped, in Romanian, gender-neutral about people.
/// The shell has its own file so FindMe's `Strings` stays untouched.
enum ShellStrings {
    // The festival's name follows the theme (`-FFTheme`), see `FestivalBrand.active`.
    static var festivalName: String { FestivalBrand.active.displayName + " Festival" }
    static var wordmark: String { FestivalBrand.active.festivalName.uppercased() }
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
    // The recap is ready: the card on the home screen, the row in Profil, the notification
    static let recapReadyTitle = "Recap-ul tău e gata"
    static let recapReadyText = "Unde ai fost, cu cine, ce ai văzut. Pune-l la story."
    static let recapReadyButton = "Vezi recap-ul"
    static func recapReadyAccessibility(_ festival: String) -> String { "\(festival). Recap-ul tău e gata. Deschide recap-ul." }
    static func recapNotificationTitle(_ festival: String) -> String { "Recap-ul tău \(festival) e gata" }
    static let recapNotificationBody = "Unde ai fost, cu cine, ce ai văzut. Pune-l la story."
    static let recapProfileRow = "Recap-ul tău"
    static let recapProfileRowDetail = "Pune-l la story"
    static let recapSendNotification = "Trimite notificarea de recap"
    static let recapSendNotificationFooter = "Pentru demonstrație: peste câteva secunde vine notificarea, iar atingerea ei deschide recap-ul."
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
    static func wrappedTitle(_ festival: String) -> String { "\(festival) Recap" }
    static let wrappedClose = "Închide"
    static let wrappedPaused = "Pauză"
    static let wrappedPrivacy = "Calculat pe telefonul tău. Nimic nu pleacă de aici."
    static let wrappedPrivacyShort = "Calculat pe telefon"
    static func wrappedFooter(_ festival: String) -> String { "\(festival) Recap" }
    static let wrappedMockNote = "Date demonstrative"
    static let wrappedMark = "Find Me, Please!"
    static let wrappedMapLegend = "Locuri, în ordinea vizitei"
    // The presale screen
    static let wrappedPresaleButton = "Vezi oferta"
    static let wrappedPresaleHint = "Deschide oferta organizatorului pentru sezonul următor"
    static let wrappedPresaleSheetTitle = "Oferta vine de la organizator"
    static let wrappedPresaleSheetText = "Aici se deschide pagina de presale a organizatorului, cu biletele sezonului următor. Organizatorul nu a trimis încă o ofertă: ce vezi aici e un exemplu."
    static let wrappedPresaleSheetNote = "Demonstrație: nu se vinde nimic."
    // What travels with a shared card, besides the image
    static func wrappedCaption(_ kind: WrappedCard.Kind, festival: String, hashtag: String) -> String {
        let text: String
        switch kind {
        case .cover: text = "Recap-ul meu de la \(festival)."
        case .number: text = "Cât am stat la \(festival)."
        case .top: text = "Top locurile mele de la \(festival)."
        case .photo: text = "Locul meu preferat de la \(festival)."
        case .group: text = "Eu și gașca mea la \(festival)."
        case .map: text = "Pe unde am fost la \(festival)."
        case .presale: text = "Biletele pentru sezonul următor la \(festival)."
        }
        return hashtag.isEmpty ? text : "\(text) \(hashtag)"
    }
    // The recap: the cards and the way it goes to a story
    static let wrappedCoverKicker = "Recap"
    static func wrappedCoverSubtitle(_ edition: String) -> String { "Ediția \(edition)" }
    static let wrappedCoverTitle = "Recap-ul tău"
    static let wrappedNumberKicker = "Cât ai stat"
    static let wrappedTopKicker = "Cele mai lungi opriri"
    static let wrappedTopTitle = "Top locuri"
    static let wrappedPhotoKicker = "Locul tău preferat"
    static let wrappedGroupTitle = "Tu și gașca ta"
    static let wrappedMapTitle = "Pe unde ai fost"
    static let wrappedStoryButton = "Pune la story"
    static let wrappedStoryLabel = "Pune la story pe Instagram"
    static let wrappedStoryHint = "Deschide Instagram cu imaginea cărții ca fundal de story. Dacă Instagram nu e pe telefon, se deschide lista de aplicații."
    static let wrappedOthersButton = "Alte aplicații"
    static let wrappedOthersHint = "Trimite imaginea cărții, cu hashtagul festivalului, prin altă aplicație sau salveaz-o"
    static let wrappedHashtagNote = "Hashtagul e scris pe imagine"
    static let wrappedNext = "Următoarea carte"
    static let wrappedPrevious = "Cartea dinainte"
    static func wrappedCardPosition(_ index: Int, of count: Int) -> String { "Cartea \(index + 1) din \(count)" }
}
