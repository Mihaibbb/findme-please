import FriendFinderKit
import Foundation

/// Every user-facing string of Drop Sync, in Romanian, in one place for review.
enum DropStrings {
    // Menu and screen
    static let menu = "Drop – lumini sincronizate"
    static let screenTitle = "Drop"
    static let close = "Închide"
    /// The Profil page: the section of the two switches, and the way into the DJ screen.
    static let profileSection = "Drop Sync"
    static let profileDJCode = "Am un cod de DJ"

    // Sending
    static let nowSection = "Live"
    static let nowButton = "ACUM"
    static let nowBusy = "În curs…"
    static let nowHint = "O apăsare: toate telefoanele se aprind deodată, la 4 secunde după apăsare (cât îi trebuie semnalului să ajungă la toți). Apasă cu o măsură înainte de moment."
    static let styleSection = "Lumina, aleasă dinainte"
    static let scheduledSection = "Programat"
    static let scheduleButton = "Programează drop-ul"
    static let colour = "Culoarea"
    static let customColour = "Altă culoare"
    static let effect = "Efectul"
    static let effectSolid = "Culoare fixă"
    static let effectFade = "Tranziție lentă"
    static let duration = "Cât stă aprins"
    static func seconds(_ value: Int) -> String { value == 1 ? "1 secundă" : "\(value) secunde" }
    static let moment = "Când"
    static func inSeconds(_ value: Int) -> String { "peste \(value) s" }
    static let atTime = "La ora"
    static let atTimeHint = "Telefoanele primesc drop-ul acum și se aprind toate la ora aleasă, dar numai cele cu aplicația deschisă în acel moment."
    static let message = "Mesaj (opțional)"
    static let messagePlaceholder = "ex. Acum!"
    static func messageBytes(_ used: Int) -> String { "\(used)/\(DropRules.maxMessageBytes)" }
    static func sent(_ time: String) -> String { "Trimis. Toate telefoanele se aprind la \(time)." }
    static let notAllowedHint = "Doar organizatorul sau un DJ cu acordul organizatorului pot porni un drop. Cere organizatorului un cod de DJ."
    static let upcomingSection = "Drop-uri programate"
    static func upcomingRow(_ time: String, _ seconds: Int) -> String { "\(time) · \(seconds) s" }

    static func error(_ error: Error) -> String {
        guard let dropError = error as? DropError else {
            return "Nu a mers: \(error.localizedDescription)"
        }
        switch dropError {
        case .notAllowed: return "Nu ai voie să pornești un drop pe acest telefon."
        case .noOrganizerKey: return "Aplicația nu are configurată cheia organizatorului."
        case .invalidTime: return "Momentul trebuie să fie între \(Int(DropRules.minimumLead)) secunde și o oră de acum."
        case .invalidDuration: return "Durata trebuie să fie între 1 și 30 de secunde."
        case .messageTooLong: return "Mesajul e prea lung."
        case .tooClose: return "Alt drop e programat prea aproape. Lasă cel puțin \(Int(DropRules.minimumGap)) secunde între ele."
        case .invalidPass: return "Codul de DJ nu se poate face cu aceste date."
        }
    }

    // DJ access
    static let accessSection = "Acces DJ"
    static let giveAccessTitle = "Dă acces unui DJ sau artist"
    static let artistName = "Numele DJ-ului"
    static let validity = "Valabil"
    static let passDefaultNote = "Un set durează de obicei 2 ore."
    static func hours(_ value: Int) -> String { value == 1 ? "1 oră" : "\(value) ore" }
    static let makeCode = "Creează codul de DJ"
    static let codeHint = "Arată codul DJ-ului: el îl scanează din «Drop – lumini sincronizate» → «Scanează codul de DJ». Codul conține o cheie privată: cine îl are poate porni drop-uri până expiră. Nu poate fi anulat înainte; ca să retragi accesul, nu mai da alt cod și lasă-l să expire."
    static func codeExpires(_ time: String) -> String { "Codul expiră la \(time)." }
    static func accessGranted(_ name: String, until: String) -> String {
        name.isEmpty ? "Ai acces de DJ până la \(until)." : "Ai acces de DJ ca «\(name)» până la \(until)."
    }
    static let dropAccess = "Renunță la accesul de DJ"
    static let scanCode = "Scanează codul de DJ"
    static let pasteCode = "Sau lipește codul"
    static let unlock = "Activează"
    static let unlockFailed = "Codul nu e valid, a expirat sau e pentru alt eveniment."
    static let scanTitle = "Codul de DJ"
    static let scanHint = "Îndreaptă camera spre codul arătat de organizator."
    static let cameraUnavailable = "Camera nu este disponibilă."
    static let organizerCanDrop = "Ești organizator: poți porni drop-uri direct."

    // Settings and safety
    static let settingsSection = "Pe acest telefon"
    static let participateToggle = "Particip la Drop Sync"
    static let torchToggle = "Și lanterna"
    static let settingsFooter = "La un drop, ecranul devine într-o culoare plină, la luminozitate maximă, cât ține drop-ul (1–30 de secunde). Nu clipește niciodată: cel mult o schimbare pe secundă. Cu aplicația în fundal nu se întâmplă nimic. Lanterna se aprinde doar dacă o pornești."
    static let clockTitle = "Ceas sincronizat"
    static func clockValue(_ sync: DropClockSync) -> String {
        guard sync.neighbours > 0 || sync.offset != 0 else { return "încă fără vecini" }
        let millis = Int((sync.offset * 1000).rounded())
        let sign = millis > 0 ? "+" : ""
        let phones = sync.neighbours == 1 ? "1 telefon" : "\(sync.neighbours) telefoane"
        return "\(sign)\(millis) ms · \(phones)"
    }
    static let warningTitle = "Atenție: lumini puternice"
    static let warningText = "La un drop, ecranul se aprinde într-o culoare plină, la luminozitate maximă. Nu clipește niciodată (cel mult o schimbare pe secundă), dar lumina puternică îi poate deranja pe cei sensibili la lumină sau cu epilepsie fotosensibilă. Poți opri oricând din setări, sau cu «×» în timpul unui drop."
    static let warningAccept = "Am înțeles"
    static let warningDecline = "Nu particip"

    // Firing
    static let dismiss = "Închide drop-ul"
    static let dropNow = "DROP!"
    static func countdownFrom(_ signer: DropSigner) -> String {
        switch signer {
        case .organizer: return "Drop de la organizator"
        case .artist(let name): return name.isEmpty ? "Drop de la DJ" : "Drop de la \(name)"
        }
    }
}
