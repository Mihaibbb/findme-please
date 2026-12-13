// Copy of Tools/regie/Sources/RegieCore/Analytics/AnalyticsStrings.swift. Do not edit here: scripts/check-regie-copy.sh compares it.
import Foundation

/// The texts of the numbers screens, in Romanian, in one place (the announcement screens keep
/// theirs in `Strings`). Gender-neutral about people. No name, no code, no key.
public enum AnalyticsStrings {
    // What the product is
    public static let moduleLine = "Modul FindMe (SDK) în aplicația Nibiru"
    public static let sidebarPrinciple = "Organizatorul vede numere, nu persoane. Sub 10 persoane nu se afișează."
    public static let demoTag = "date demo"
    public static let demoTagLong = "Date demo: numere simulate, nu din festival"
    public static let setLabel = "Set de date"
    public static let openFile = "Deschide un fișier…"
    public static let openFilePrompt = "Alege un set de date generat de backend/tools/generate-demo-data.js"
    public static func loadFailed(_ detail: String) -> String { "Nu am putut încărca setul de date: \(detail)" }
    public static let notCoherent = "numerele din fișier se contrazic"
    public static let unreadable = "fișierul nu e un set de date valid"
    public static let exportCSV = "Export CSV"
    public static let exportHint = "Doar numere, fără persoane; sub 10 apare „sub 10”."
    public static let exportFailed = "Nu am putut salva fișierul."

    // Live
    public static let liveEyebrow = "Live · modul FindMe"
    public static let liveTitle = "În festival acum"
    public static let peopleNow = "persoane în festival acum"
    public static func ofCame(_ attendance: String) -> String { "din \(attendance) venite în ziua aceasta" }
    public static func peak(_ people: String, _ clock: String) -> String { "Vârf: \(people) la \(clock)" }
    public static func uniqueAcrossDays(_ people: String, _ days: Int) -> String { "\(people) persoane unice în \(days) zile" }
    public static let curveTitle = "Curba zilei"
    public static let heatTitle = "Unde se strânge lumea"
    public static let heatSubtitle = "Persoane pe celule"
    public static func cellSize(_ meters: Int) -> String { "celule de \(meters) m" }
    public static let belowTen = "sub 10"
    public static let legendLow = "10"
    public static let placesNowTitle = "Pe locuri, acum"
    public static let play = "Redă"
    public static let pause = "Pauză"
    public static let replay = "De la început"
    public static let timeline = "Ora din zi"
    public static let speedLabel = "Viteză"
    public static let simulatedClock = "Ora e a zilei de date demo"
    public static let liveBadge = "LIVE"

    // Places
    public static let placesEyebrow = "Locuri · modul FindMe"
    public static let placesTitle = "Pe unde trece lumea"
    public static let placeColumn = "Loc"
    public static let visitsColumn = "Vizite"
    public static let dwellColumn = "Timp mediu"
    public static let peakColumn = "Oră de vârf"
    public static let peakHoursTitle = "Ore de vârf"
    public static func peakHoursFor(_ place: String) -> String { "Ore de vârf: \(place)" }
    public static let meanPeople = "persoane în medie"
    public static let flowsTitle = "De la un loc la altul"
    public static let flowsHint = "Persoane care au mers direct din primul loc în al doilea"
    public static let visitsNote = "O vizită e o persoană care ajunge la un loc; aceeași persoană poate face mai multe."
    public static func minutes(_ text: String) -> String { "\(text) min" }
    public static let hoursHidden = "Orele cu sub 10 persoane nu se afișează."

    // Groups
    public static let groupsEyebrow = "Grupuri · modul FindMe"
    public static let groupsTitle = "Cu cine vin oamenii"
    public static let alone = "Singuri"
    public static let withFriends = "Cu prieteni"
    public static let groupsBySize = "Mărimea grupului"
    public static let groupsBySizeHint = "Numărate în persoane, nu în grupuri"
    public static let personsCame = "persoane au venit"
    public static let groupsCount = "grupuri"
    public static let averageSize = "persoane într-un grup, în medie"
    public static func ofPersons(_ share: String) -> String { "\(share) din persoane" }
    public static let bandLabel = "persoane"

    // Campaigns
    public static let campaignsEyebrow = "Campanii · notificări promo"
    public static let campaignsTitle = "Campaniile trimise"
    public static let sendCampaign = "Trimite o campanie"
    public static let delivered = "Livrate"
    public static let shown = "Afișate"
    public static let opened = "Deschise"
    public static let conversions = "Conversii"
    public static let ofDelivered = "din livrate"
    public static func rateOfDelivered(_ rate: String) -> String { "\(rate) din livrate" }
    public static let funnelTitle = "De la livrare la conversie"
    public static let comparisonTitle = "Rate pe campanii"
    public static let rateShown = "Afișare"
    public static let rateOpened = "Deschidere"
    public static let rateConversion = "Conversie"
    public static let simulatedCounter = "contor simulat"
    public static let simulatedExplanation = "Contorul unei campanii trimise de aici e simulat: raportarea reală a telefoanelor nu e legată încă. Textul pleacă însă ca anunț semnat."
    public static let justSent = "Acum"
    public static func sentAtClock(_ clock: String) -> String { "trimisă la \(clock)" }
    public static let notTransmitted = "doar contorul, fără trimitere"
    public static let transmitted = "trimisă telefoanelor"
    public static func audienceNow(_ people: String) -> String { "Ajunge la circa \(people) persoane aflate acum în festival." }
    public static let campaignName = "Numele campaniei"
    public static let campaignText = "Textul notificării"
    public static let campaignPresets: [(title: String, text: String)] = [
        ("Happy hour la Bar Nexus", "Happy hour la Bar Nexus: două băuturi la prețul uneia, în următoarea oră."),
        ("Food court", "Food court: meniul zilei cu 20% reducere, doar în următoarea oră."),
        ("Surpriză la Glow", "Surpriză în Glow LED 360 în 15 minute. Vino cu prietenii!"),
    ]
    public static let sendNow = "Trimite campania"
    public static let showCounterOnly = "Arată doar contorul"
    public static let cancel = "Renunță"
    public static let linkNotStarted = "Legătura Bluetooth nu e pornită. Fără ea nu pleacă nimic spre telefoane; se arată doar contorul simulat. Pornește legătura din „Anunțuri”."
    public static let sendFailed = "Nu s-a trimis"
    public static let historyTitle = "Campanii"
    public static let noCampaigns = "Nicio campanie în ziua aceasta."

    // Announcements section
    public static let announcementsEyebrow = "Anunțuri · semnate"
    public static let announcementsOnlyNote = "Aici pleacă anunțurile semnate. Numerele din celelalte pagini nu trec prin Bluetooth."
    public static let linkIdle = "Legătură oprită"
    public static let linkRunning = "Legătură pornită"
}
