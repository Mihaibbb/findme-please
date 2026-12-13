import Foundation

/// Every text the Regie window shows, in Romanian, in one place. Never put a code or a key here.
public enum Strings {
    // Window
    public static let windowTitle = "Regie FindMe"
    public static let appTitle = "Regie"
    public static let appSubtitle = "Anunțuri semnate către telefoane, prin Bluetooth, fără internet"

    // Start
    public static let codeLabel = "Codul de organizator"
    public static let codePlaceholder = "Codul de organizator"
    public static let codeFromEnvironment = "Codul e luat din FF_ORGANIZER_CODE: poți lăsa câmpul gol."
    public static let startButton = "Pornește"
    public static let starting = "Pornesc…"
    public static let keyFromEnvironment = "Cheia publică vine din FF_ORGANIZER_PUBKEY: un cod greșit e refuzat aici, la pornire."
    public static let noKeyWarning = "Fără FF_ORGANIZER_PUBKEY codul nu poate fi verificat aici. Dacă nu e codul real, telefoanele resping toate anunțurile."
    public static let errorEmptyCode = "Scrie codul de organizator."
    public static let errorWrongCode = "Cod greșit: nu se potrivește cu cheia publică de organizator. Încearcă din nou."
    public static let errorInvalidKey = "FF_ORGANIZER_PUBKEY nu e o cheie validă (trebuie 64 de caractere hex). Repornește Regia cu cheia corectă."
    public static let errorBluetoothRefused = "Bluetooth refuzat. Permite Bluetooth pentru Terminal în System Settings → Privacy & Security → Bluetooth, apoi repornește Regia."
    public static func errorStart(_ detail: String) -> String { "Nu am putut porni: \(detail)" }

    // Status strip
    public static let bluetoothLabel = "Bluetooth"
    public static let bluetoothReady = "pornit"
    public static let bluetoothOff = "oprit"
    public static let bluetoothUnauthorized = "nepermis"
    public static let bluetoothUnsupported = "indisponibil"
    public static let bluetoothUnknown = "se verifică…"
    public static let phonesLinked = "Telefoane legate acum"
    public static let phonesHeard = "Auzite în ultimul minut"
    public static let organizerOn = "Organizator: deblocat"
    public static let organizerOff = "Organizator: blocat"
    public static let keyVerified = "cheie verificată"
    public static let keyUnverified = "cheie neverificată"

    // Presets
    public static let presetsTitle = "Anunțuri gata făcute"
    // Sponsor offer: a sponsor reaches the people who walk past its own stand. Same offer line (@o1) as the phone's offers.
    public static let presetSponsorOffer = "Ofertă sponsor"
    public static let presetSponsorOfferText = "@o1;t:Cartofiserie;15;-\nMeniu crispy cu 50% reducere la Cartofiserie, food court, în următoarele 15 minute."
    public static let presetSponsorNote = "Partenerul din exemplu (Cartofiserie) e doar un exemplu; prima linie (@o1) face din anunț o ofertă pe telefoane."
    /// The shorter label of the campaign button, so the page header fits at 1280 wide.
    public static let sendCampaignShort = "Trimite campanie"
    public static let presetsHint = "Un buton doar completează mesajul; nu trimite nimic."
    public static let presetScheduleHint = "Alege concertul în secțiunea Program, din stânga."

    // Composer
    public static let composerTitle = "Mesaj"
    public static let kindLabel = "Tip"
    public static let validityLabel = "Valabil"
    public static let textLabel = "Textul pentru oameni"
    public static let sendButton = "Trimite"
    public static let sending = "Se trimite…"
    public static let programmeLineLabel = "Rând pentru telefoane, nu se modifică"
    public static let removeProgrammeLine = "Renunță la schimbarea de program"
    public static let kindLockedHint = "Tipul rămâne „Schimbare de program” cât timp mesajul are rândul pentru telefoane."
    public static func byteCounter(_ used: Int, _ limit: Int) -> String { "\(used) / \(limit) octeți" }
    public static func overLimit(_ excess: Int) -> String { "Prea lung cu cel puțin \(excess) octeți. Scurtează textul." }
    public static let byteNote = "Se numără tot textul trimis, cu rândul pentru telefoane. Textul se taie în 4 bucăți de câte 76 de octeți; literele cu diacritice ocupă 2 octeți, iar una care nu mai încape într-o bucată trece în următoarea."

    /// The kind names of the phone's organizer composer (`OrganizerStrings.kind`).
    public static func kindName(_ rawValue: UInt8) -> String {
        switch rawValue {
        case AnnouncementKindValue.information: return "Informare"
        case AnnouncementKindValue.scheduleChange: return "Schimbare de program"
        case AnnouncementKindValue.weather: return "Vreme"
        default: return "Urgent"
        }
    }

    public static func validityName(_ validity: AnnouncementValidity) -> String {
        validity.minutes < 60 ? "\(validity.minutes) min" : "\(validity.minutes / 60) h"
    }

    // Send results
    public static func sentAt(_ time: String) -> String {
        "Trimis la \(time). Ajunge din telefon în telefon; poate dura câteva minute până la toți."
    }
    public static let errorNotOrganizer = "Nu s-a trimis: modul organizator nu e deblocat."
    public static let errorTooLong = "Nu s-a trimis: textul e prea lung. Încape în 4 bucăți de câte 76 de octeți."
    public static let errorEmpty = "Nu s-a trimis: textul e gol."
    public static let errorDuration = "Nu s-a trimis: durata nu e validă."
    public static let errorNotRunning = "Nu s-a trimis: Regia nu e pornită."
    public static func errorOther(_ detail: String) -> String { "Nu s-a trimis: \(detail)" }

    // Sent list
    public static let sentTitle = "Trimise"
    public static let sentEmpty = "Nimic trimis încă."
    public static let expired = "expirat"
    public static let fakeMark = "fals (trebuie respins)"
    public static let programmeMark = "program"
    public static func validUntil(_ time: String) -> String { "valabil până la \(time)" }

    // Programme
    public static let programmeTitle = "Program"
    public static let programmeHint = "Programul așa cum îl arată telefoanele, cu schimbările trimise de aici. Alege un concert."
    public static let programmeCancelled = "Anulat"
    /// As on the phone's "Program" page.
    public static func programmeWasAt(_ time: String) -> String { "înainte la \(time)" }
    public static func programmeMovedFrom(_ stage: String) -> String { "mutat de pe \(stage)" }
    public static func programmeNow(stage: String, range: String) -> String { "Acum: \(stage), \(range)" }
    public static func programmePrinted(stage: String, range: String) -> String { "În programul tipărit: \(stage), \(range)" }
    public static let newTime = "Ora nouă"
    public static let newTimePlaceholder = "23:30"
    public static func otherStage(_ name: String) -> String { "Altă scenă: \(name)" }
    public static let cancelledToggle = "Anulat"
    public static let invalidTime = "Scrie ora ca 23:30."
    public static let nothingChanged = "Alege o oră diferită, altă scenă sau „Anulat”."
    public static let cancelledExcludes = "Un concert anulat nu are oră nouă și nici scenă nouă."
    public static let choicesRelativeToPrinted = "Ora și scena se compară cu programul tipărit: ultima schimbare trimisă pentru un concert decide singură."
    public static let useInComposer = "Pune în mesaj"
    public static let closeSelection = "Închide"

    // Fake announcement (hidden: Control-Option-Command-F, or the small dot in the bottom-right corner)
    public static let fakeTitle = "Anunț fals (test de securitate)"
    public static let fakeExplanation = "Semnat cu o cheie de unică folosință, nu cu cea a organizatorului. Telefoanele trebuie să-l respingă: pe ele nu apare nimic."
    /// Every fake announcement starts with this, whatever the organizer types.
    public static let fakePrefix = "ANUNȚ FALS: "
    public static func fakeTagged(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix(fakePrefix) ? trimmed : fakePrefix + trimmed
    }
    public static let fakeBanner = "TEST DE SECURITATE · NU E UN ANUNȚ REAL"
    public static let fakeArmButton = "Pregătește trimiterea falsă"
    public static let fakeConfirmButton = "Confirm: trimite anunțul FALS"
    public static let fakeConfirmHint = "Apasă încă o dată ca să trimiți. Anunțul real se trimite doar din fereastra principală, cu „Trimite”."
    public static let fakeDefaultText = "ANUNȚ FALS: festivalul se oprește, mergeți toți la ieșire."
    public static let fakeSendButton = "Trimite anunțul fals"
    public static let fakeHide = "Ascunde"
    public static let fakeSent = "Anunțul fals a plecat. Pe telefoane nu trebuie să apară nimic."

    // Time
    public static func clock(_ date: Date) -> String { format(date, "HH:mm:ss") }

    public static func shortClock(_ date: Date) -> String { format(date, "HH:mm") }

    private static func format(_ date: Date, _ pattern: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ro_RO")
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }
}

/// COPIED from the phone app, `FriendFinderDemo/Sources/Organizer/OrganizerStrings.swift`
/// (branch `organizer-programme`, pull request #11): the four ready-made announcements and the
/// programme-change sentences. KEEP THEM IN STEP, character for character: the phones and the
/// tests compare the full texts byte for byte.
public enum OrganizerSentences {
    public static let presetScheduleChange = "Schimbare de program"
    public static let presetWeather = "Vreme rea, adăpostiți-vă"
    public static let presetLostChild = "Copil pierdut"
    public static let presetInformation = "Informare generală"
    public static let presetWeatherText = "Vine o furtună. Adăpostiți-vă în corturile de lângă intrare și stați departe de scene și de stâlpi. Revenim cu vești."
    public static let presetLostChildText = "Căutăm un copil pierdut: băiat de 6 ani, tricou galben, șapcă albastră. Dacă îl vedeți, rămâneți cu el și anunțați orice voluntar sau punctul medical."
    public static let presetInformationText = "Apa potabilă e gratuită la punctele de lângă baruri. Vă rugăm să păstrați plaja curată."

    /// "Corina Val începe la 23:30, nu la 21:15. Scena Principală."
    public static func programmeRetimedText(act: String, at time: String, was oldTime: String, stage: String) -> String {
        "\(act) începe la \(time), nu la \(oldTime). \(stage)."
    }
    /// "Orchestra Farului se mută pe Scena Plajă, la 21:00."
    public static func programmeMovedText(act: String, stage: String, at time: String) -> String {
        "\(act) se mută pe \(stage), la \(time)."
    }
    /// "Marea Neagră Sound se mută pe Scena Plajă, tot la 23:00."
    public static func programmeMovedSameTimeText(act: String, stage: String, at time: String) -> String {
        "\(act) se mută pe \(stage), tot la \(time)."
    }
    /// "DJ Faleză nu mai cântă în seara asta."
    public static func programmeCancelledText(act: String) -> String {
        "\(act) nu mai cântă în seara asta."
    }
}
