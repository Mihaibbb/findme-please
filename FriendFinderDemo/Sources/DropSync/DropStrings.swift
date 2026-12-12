import FriendFinderKit
import Foundation

/// Every user-facing string of Drop Sync, in Romanian, in one place for review.
enum DropStrings {
    // Menu and screen
    static let menu = "Drop – lumini sincronizate"
    static let screenTitle = "Drop"
    static let close = "Închide"

    // Sending
    static let nowSection = "Live"
    static let nowButton = "ACUM"
    static let nowBusy = "În curs…"
    static let nowHint = "O apăsare: toate telefoanele se aprind deodată, la 2,5 secunde după apăsare (cât îi trebuie semnalului să ajungă la toți). Apasă cu o măsură înainte de moment."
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
    static let atTimeHint = "Telefonii primesc drop-ul acum și se aprind toți la ora aleasă. Cei care au aplicația închisă primesc o notificare cu aproximativ 40 de secunde înainte."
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
    static func hours(_ value: Int) -> String { value == 1 ? "1 oră" : "\(value) ore" }
    static let makeCode = "Creează codul de DJ"
    static let codeHint = "Arată codul DJ-ului: el îl scanează din «Drop – lumini sincronizate» → «Scanează codul de DJ». Cine are codul poate porni drop-uri până expiră."
    static let copyCode = "Copiază codul"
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
    static let lightsToggle = "Efecte de lumină (ecranul în culoare)"
    static let torchToggle = "Lanterna"
    static let settingsFooter = "Fără efecte de lumină, telefonul doar vibrează și arată mesajul. Drop-urile nu clipesc niciodată: culoarea apare o singură dată sau trece lent, sub 3 schimbări pe secundă."
    static let clockTitle = "Ceas sincronizat"
    static func clockValue(_ sync: DropClockSync) -> String {
        guard sync.neighbours > 0 || sync.offset != 0 else { return "încă fără vecini" }
        let millis = Int((sync.offset * 1000).rounded())
        let sign = millis > 0 ? "+" : ""
        let phones = sync.neighbours == 1 ? "1 telefon" : "\(sync.neighbours) telefoane"
        return "\(sign)\(millis) ms · \(phones)"
    }
    static let warningTitle = "Atenție: lumini puternice"
    static let warningText = "La un drop, ecranul se aprinde în culoare la luminozitate maximă, iar lanterna se aprinde. Fără clipiri rapide. Dacă ești sensibil la lumină sau ai epilepsie fotosensibilă, oprește efectele de lumină."
    static let warningAccept = "Am înțeles"
    static let warningDisable = "Fără efecte de lumină"

    // Countdown and firing
    static func countdownFrom(_ signer: DropSigner) -> String {
        switch signer {
        case .organizer: return "Drop de la organizator"
        case .artist(let name): return name.isEmpty ? "Drop de la DJ" : "Drop de la \(name)"
        }
    }
    static let countdownHint = "Ține telefonul sus!"
    static let skip = "Sari peste acest drop"
    static let dropNow = "DROP!"

    // Notification
    static let notificationTitle = "Drop în curând"
    static let notificationBody = "Deschide aplicația: toate telefoanele se aprind împreună în câteva secunde."
}
