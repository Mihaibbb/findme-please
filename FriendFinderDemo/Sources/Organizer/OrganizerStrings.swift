import FriendFinderKit
import Foundation

/// Every Romanian string of organizer mode, in one place for review.
enum OrganizerStrings {
    private static let romanian = Locale(identifier: "ro_RO")

    // Shared
    static let close = "Închide"
    static let cancel = "Anulează"
    static let save = "Salvează"
    static let tryAgain = "Încearcă din nou"

    // Unlock
    static let title = "Mod organizator"
    static let unlockPurpose = "Pentru echipa festivalului: vezi cât de aglomerat e, administrezi locurile și trimiți anunțuri pe toate telefoanele."
    static let codePlaceholder = "Codul de organizator"
    static let unlock = "Deblochează"
    static let wrongCode = "Codul nu este corect. Verifică-l și încearcă din nou."
    static let noKeyTitle = "Indisponibil în această versiune"
    static let noKeyMessage = "Această versiune a aplicației nu are configurată o cheie de organizator, așa că modul organizator nu poate fi deschis."

    // Tabs
    static let tabDashboard = "Panou"
    static let tabPlaces = "Locuri"
    static let tabAnnouncements = "Anunțuri"

    // Dashboard
    static let dashboardRule = "Vezi numere, nu persoane."
    static let activePhones = "telefoane active"
    static let activeGroups = "grupuri active"
    static let occupiedZones = "zone ocupate"
    static let occupiedZonesHint = "zone de 50 m în care e cel puțin un telefon"
    static let chartTitle = "Telefoane active, ultima oră"
    static let chartAxisTime = "Ora"
    static let chartAxisPhones = "Telefoane"
    static let chartEmpty = "Încă nu avem date pentru ultima oră."
    static func chartSummary(first: Int, last: Int) -> String {
        "Acum o oră: \(phones(first)). Acum: \(phones(last))."
    }
    static let busiestPlaces = "Cele mai aglomerate locuri"
    static let busiestPlacesEmpty = "Niciun loc definit încă. Le adaugi din fila Locuri."
    static let busiestZones = "Cele mai aglomerate zone"
    static let busiestZonesFooter = "Zone de 50 m din jurul telefonului tău."
    static let busiestZonesEmpty = "Nicio zonă cu telefoane în jurul tău acum."
    static let announcementsInForce = "Anunțuri în vigoare"
    static let loadingStats = "Se încarcă cifrele…"
    static let statsEmpty = "Niciun telefon nu raportează acum. Numărăm doar telefoanele care au acceptat să trimită aglomerația."
    static let statsUnreachable = "Serverul nu răspunde, așa că nu avem cifre."
    static func statsStale(age: String) -> String {
        "Serverul nu răspunde. Mai jos sunt ultimele cifre primite, actualizate \(age)."
    }
    static func updated(age: String) -> String { "Actualizat \(age)" }
    static let notOrganizerAnymore = "Modul organizator nu mai este deblocat pe acest telefon."
    static let noServer = "Această versiune a aplicației nu are server, iar cifrele și locurile au nevoie de el. Anunțurile merg și fără server, din telefon în telefon."
    static let lock = "Blochează modul organizator"
    static let lockConfirmTitle = "Blochezi modul organizator?"
    static let lockConfirmMessage = "Ca să revii, vei avea nevoie din nou de cod."

    // Places
    static let placesTitle = "Locuri"
    static let addPlace = "Adaugă loc"
    static let editPlace = "Modifică locul"
    static let placesLoading = "Încă nu am primit locurile de la server."
    static let placesEmpty = "Niciun loc încă. Adaugă scena, barurile, toaletele, punctul medical: oamenii văd cât de aglomerat e fiecare."
    static let placesFooter = "Toată lumea vede aceste locuri pe hartă, cu cât de aglomerat e fiecare."
    static let delete = "Șterge"
    static let deletePlace = "Șterge locul"
    static func deleteConfirmTitle(_ name: String) -> String { "Ștergi «\(name)»?" }
    static let deleteConfirmMessage = "Locul dispare de pe hărțile tuturor."
    static let placeName = "Nume"
    static let placeNamePlaceholder = "de exemplu, Scena mare"
    static let placeCategory = "Tip"
    static func placeRadius(_ meters: Int) -> String { "Rază: \(meters) m" }
    static let placeRadiusLabel = "Raza locului"
    static func meters(_ value: Int) -> String { "\(value) m" }
    static let placePosition = "Poziție"
    static let placePositionHint = "Mută harta până când crucea e în mijlocul locului."
    static let placePositionUnknown = "Încă nu îți știm poziția. Mută harta până la locul dorit."
    static let placeMapLabel = "Hartă. Locul se pune în centrul hărții."
    static let me = "Tu"
    static let useMyPosition = "Pune locul unde sunt eu"
    static let nameMissing = "Scrie un nume pentru loc."
    static let nameTooLong = "Numele poate avea cel mult 60 de caractere."
    static let placeInvalid = "Locul nu poate fi salvat: verifică numele, raza și poziția."
    static let placeUnavailable = "Serverul nu răspunde, așa că nu s-a salvat nimic. Încearcă din nou când ai semnal."
    static let deleteUnavailable = "Serverul nu răspunde, așa că locul nu a fost șters. Încearcă din nou când ai semnal."

    static func category(_ category: PlaceCategory) -> String {
        switch category {
        case .restaurant: "Restaurant"
        case .bar: "Bar"
        case .stage: "Scenă"
        case .entrance: "Intrare"
        case .toilets: "Toalete"
        case .medical: "Punct medical"
        case .other: "Altceva"
        }
    }

    static func level(_ level: CrowdLevel) -> String {
        switch level {
        case .quiet: "liber"
        case .moderate: "moderat"
        case .busy: "aglomerat"
        case .packed: "foarte aglomerat"
        }
    }

    /// "aglomerat, 12 telefoane".
    static func levelAndCount(_ level: CrowdLevel, count: Int) -> String {
        "\(self.level(level)), \(phones(count))"
    }

    // Zones
    static func zoneNear(_ placeName: String) -> String { "zona de lângă \(placeName)" }
    /// "zona de lângă Scena principală, la 80 m spre est".
    static func zoneNear(_ placeName: String, meters: Int, side: String) -> String {
        "zona de lângă \(placeName), la \(meters) m \(side)"
    }
    /// "zona de lângă Scena principală, spre nord (zona 4)".
    static func zoneRanked(_ name: String, rank: Int) -> String { "\(name) (zona \(rank))" }
    static func zoneNumber(_ rank: Int) -> String { "zona \(rank)" }
    /// "la 220 m spre nord de tine".
    static func zoneFromMe(meters: Int, direction: String) -> String { "la \(meters) m \(direction) de tine" }
    static let north = "spre nord"
    static let east = "spre est"
    static let south = "spre sud"
    static let west = "spre vest"

    // Announcements
    static let announcementsTitle = "Anunțuri"
    static let composerSection = "Anunț nou"
    static let composerPlaceholder = "Ce trebuie să afle toată lumea?"
    static let composerTextLabel = "Textul anunțului"
    static func remaining(_ count: Int) -> String {
        if count >= 0 { return plural(count, one: "caracter rămas", few: "caractere rămase") }
        return "Prea lung cu " + plural(-count, one: "caracter", few: "caractere")
    }
    static let budgetNote = "Literele cu diacritice (ă, â, î, ș, ț) ocupă cât două caractere, iar un emoji cel puțin cât patru."
    static let kindLabel = "Tip"
    static let validityLabel = "Valabil"
    static func validity(minutes: Int) -> String {
        minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h"
    }
    static func validityAccessibility(minutes: Int) -> String {
        if minutes < 60 { return plural(minutes, one: "minut", few: "minute") }
        return plural(minutes / 60, one: "oră", few: "ore")
    }
    static let previewSection = "Așa apare pe telefoane"
    static let previewEmptyText = "Textul anunțului apare aici."
    static let fromOrganizer = "De la organizator"
    static func validUntil(_ date: Date) -> String { "Valabil până la \(clock(date))" }
    static let sendToEveryone = "Trimite tuturor"
    static let sending = "Se trimite…"
    static let sendConfirmTitle = "Trimiți anunțul tuturor?"
    static func sendConfirmMessage(until: Date) -> String {
        "Ajunge pe fiecare telefon cu aplicația și nu poate fi retras. Rămâne vizibil până la \(clock(until))."
    }
    static let sent = "Trimis. Ajunge din telefon în telefon; poate dura câteva minute până la toți."
    static let sendNotOrganizer = "Modul organizator nu mai este deblocat, așa că anunțul nu a fost trimis."
    static let sendEmpty = "Scrie textul anunțului."
    static let sendTooLong = "Textul este prea lung. Scurtează-l până când numărul de caractere rămase nu mai e negativ."
    static let sendInvalidDuration = "Durata aleasă nu este acceptată."
    static let sendFailed = "Anunțul nu a putut fi trimis. Încearcă din nou."
    static let inForceSection = "În vigoare acum"
    static let inForceEmpty = "Niciun anunț în vigoare."
    static func expiresIn(_ seconds: TimeInterval, at date: Date) -> String {
        "expiră \(duration(seconds)), la \(clock(date))"
    }

    // Ready-made announcements
    static let presetsSection = "Anunțuri gata făcute"
    static let presetsFooter = "Un buton doar completează anunțul de mai jos; nu trimite nimic. Textul se poate modifica."
    static let presetScheduleChange = "Schimbare de program"
    static let presetWeather = "Vreme rea, adăpostiți-vă"
    static let presetLostChild = "Copil pierdut"
    static let presetInformation = "Informare generală"
    static let presetWeatherText = "Vine o furtună. Adăpostiți-vă în corturile de lângă intrare și stați departe de scene și de stâlpi. Revenim cu vești."
    static let presetLostChildText = "Căutăm un copil pierdut: băiat de 6 ani, tricou galben, șapcă albastră. Dacă îl vedeți, rămâneți cu el și anunțați orice voluntar sau punctul medical."
    static let presetInformationText = "Apa potabilă e gratuită la punctele de lângă baruri. Vă rugăm să păstrați plaja curată."
    static func presetHint(_ title: String) -> String { "Completează anunțul: \(title)" }
    static let presetScheduleChangeHint = "Alegi concertul și ce se schimbă"

    // Programme change
    static let programmeChangeTitle = "Schimbare de program"
    static let programmeChooseAct = "Alege concertul care se schimbă."
    static let programmeChangeSection = "Ce se schimbă"
    static let programmeNewTime = "Ora nouă"
    static let programmeNewTimeLabel = "Ora nouă de început"
    static func programmeOtherStage(_ stage: String) -> String { "Altă scenă: \(stage)" }
    static let programmeCancelledToggle = "Anulat"
    static func programmeNow(stage: String, range: String) -> String { "Acum: \(stage), \(range)" }
    static let programmeNothingChanged = "Alege o oră diferită, altă scenă sau „Anulat”."
    static let programmeCancelledExcludes = "Un concert anulat nu are oră nouă și nici scenă nouă."
    static let programmeResultSection = "Așa intră în anunț"
    static let programmeResultFooter = "Primul rând e pentru telefoane: din el își actualizează singure pagina „Program”. Textul de sub el îl vede omul și îl poți modifica în anunț."
    static let programmeUse = "Pune în anunț"
    static let machineLineLabel = "Rând pentru telefoane, nu se modifică"
    static func machineLineAccessibility(_ line: String) -> String {
        "Rând pentru telefoane, nu se modifică: \(line)"
    }
    static let humanTextPlaceholder = "Textul pe care îl citesc oamenii"
    static let humanTextLabel = "Textul pentru oameni"
    static let removeProgrammeChange = "Renunță la schimbarea de program"
    static let kindLockedNote = "Tipul rămâne „Schimbare de program” cât timp anunțul are rândul pentru telefoane."

    /// "Corina Val începe la 23:30, nu la 21:15. Scena Principală."
    static func programmeRetimedText(act: String, at time: String, was oldTime: String, stage: String) -> String {
        "\(act) începe la \(time), nu la \(oldTime). \(stage)."
    }
    /// "Orchestra Farului se mută pe Scena Plajă, la 21:00."
    static func programmeMovedText(act: String, stage: String, at time: String) -> String {
        "\(act) se mută pe \(stage), la \(time)."
    }
    /// "Marea Neagră Sound se mută pe Scena Plajă, tot la 23:00."
    static func programmeMovedSameTimeText(act: String, stage: String, at time: String) -> String {
        "\(act) se mută pe \(stage), tot la \(time)."
    }
    /// "DJ Faleză nu mai cântă în seara asta."
    static func programmeCancelledText(act: String) -> String {
        "\(act) nu mai cântă în seara asta."
    }

    static func kind(_ kind: AnnouncementKind) -> String {
        switch kind {
        case .information: "Informare"
        case .scheduleChange: "Schimbare de program"
        case .weather: "Vreme"
        case .urgent: "Urgent"
        }
    }

    // Formatting

    /// "chiar acum", "acum 12 secunde", "acum 4 minute", "acum 2 ore".
    static func age(seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        if s < 5 { return "chiar acum" }
        if s < 60 { return "acum " + plural(s, one: "secundă", few: "secunde") }
        if s < 3600 { return "acum " + plural(s / 60, one: "minut", few: "minute") }
        return "acum " + plural(s / 3600, one: "oră", few: "ore")
    }

    /// "în 2 h 35 min", "în 12 min", "în mai puțin de un minut".
    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds / 60)
        if minutes < 1 { return "în mai puțin de un minut" }
        if minutes < 60 { return "în \(minutes) min" }
        let rest = minutes % 60
        return rest == 0 ? "în \(minutes / 60) h" : "în \(minutes / 60) h \(rest) min"
    }

    /// "22:30".
    static func clock(_ date: Date) -> String {
        date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).locale(romanian))
    }

    /// "1.412".
    static func number(_ value: Int) -> String {
        value.formatted(.number.locale(romanian))
    }

    /// "1 telefon", "12 telefoane", "22 de telefoane".
    static func phones(_ count: Int) -> String {
        plural(count, one: "telefon", few: "telefoane")
    }

    /// Romanian plural: "1 minut", "0 minute", "19 minute", "20 de minute", "101 minute".
    static func plural(_ count: Int, one: String, few: String) -> String {
        if count == 1 { return "1 \(one)" }
        let lastTwo = abs(count) % 100
        if count == 0 || (1...19).contains(lastTwo) { return "\(number(count)) \(few)" }
        return "\(number(count)) de \(few)"
    }
}
