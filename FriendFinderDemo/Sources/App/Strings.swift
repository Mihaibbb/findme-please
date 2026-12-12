import FriendFinderKit
import Foundation

/// Every user-facing string of the app, in Romanian, in one place for review.
enum Strings {
    // Name screen
    static let nameTitle = "Cum te cheamă?"
    static let nameExplanation = "Prietenii din grup vor vedea acest nume."
    static let namePlaceholder = "Numele tău"
    static let nameContinue = "Continuă"

    // Pairing screen
    static let pairingTitle = "Alătură-te unui grup"
    static func pairingGreeting(_ name: String) -> String { "Salut, \(name)!" }
    static let createGroup = "Creează un grup"
    static let scanCode = "Scanează un cod"
    static let groupCodeTitle = "Codul grupului"
    static let groupCodeHint = "Arată acest cod prietenilor, ca să îl scaneze din aplicație."
    static let scanTitle = "Scanează codul"
    static let scanHint = "Îndreaptă camera spre codul QR al grupului."
    static let cameraUnavailable = "Camera nu este disponibilă. Verifică permisiunea în Setări."
    static let invalidInvite = "Codul scanat nu este un cod de grup valid."
    static let joinFailed = "Nu am putut intra în grup."
    static let cancel = "Anulează"
    static let done = "Gata"

    // Friends screen
    static let friendsTitle = "Prieteni"
    static let friendsEmpty = "Încă nu s-a alăturat nimeni. Arată codul grupului prietenilor tăi."
    static let showGroupCode = "Arată codul grupului"
    static let leaveGroup = "Părăsește grupul"
    static let leaveGroupConfirmTitle = "Părăsești grupul?"
    static let leaveGroupConfirmMessage = "Nu vei mai vedea poziția prietenilor până te alături din nou."
    static let unnamedFriend = "Prieten"
    static let noPosition = "fără poziție"
    static let paused = "pauză"
    static func distanceAndAge(distance: String, age: String) -> String { "\(distance) · \(age)" }

    // Compass screen
    static let compassNoFriendPosition = "Încă nu avem poziția acestui prieten."
    static let compassNoMyPosition = "Încă nu îți știm poziția. Verifică permisiunea de locație."
    static let compassNoHeadingHint = "Telefonul nu dă direcția. Săgeata arată față de nord."
    static let northMarker = "N"
    static let distanceLabel = "Distanță"
    static let ageLabel = "Actualizat"
    static let sourceLabel = "Sursă"
    static let accuracyLabel = "Precizie"
    static let sourceBluetooth = "Bluetooth"
    static let sourceInternet = "internet"
    static let sourceBridge = "prin alt telefon"
    static func accuracy(_ meters: Double) -> String { "±\(Int(meters.rounded())) m" }
    static func compassArrowLabel(distance: String) -> String { "Săgeată spre prieten, la \(distance)" }

    // Diagnostics
    static let diagnosticsTitle = "Diagnostic"
    static let diagnosticsOpen = "Diagnostic"
    static let diagnosticsCopy = "Copiază"
    static let diagnosticsShare = "Trimite raportul"
    static let diagSectionState = "Stare"
    static let diagSectionLinks = "Legături"
    static let diagSectionCounters = "Contoare"
    static let diagSectionActivity = "Ultima activitate"
    static let diagSectionLog = "Jurnal"
    static let diagRunning = "Pornit"
    static let diagBluetooth = "Bluetooth"
    static let diagLocation = "Locație"
    static let diagInternet = "Internet"
    static let diagOpenLinks = "Legături deschise"
    static let diagSharing = "Partajare"
    static let diagGroupTag = "Etichetă grup"
    static let diagMyID = "ID-ul meu"
    static let diagLinksEmpty = "Nicio legătură Bluetooth deschisă."
    static let diagLogEmpty = "Jurnalul este gol."
    static let diagNoHello = "fără salut"
    static let diagCentral = "central"
    static let diagPeripheral = "periferic"
    static let diagSent = "Trimise"
    static let diagReceived = "Primite"
    static let diagRelayed = "Retransmise"
    static let diagDropped = "Pierdute"
    static let diagLastBluetooth = "Ultimul cadru Bluetooth"
    static let diagLastPacket = "Ultimul pachet internet"
    static let diagLastPublish = "Ultima publicare internet"
    static let diagLastError = "Ultima eroare internet"
    static let diagNever = "niciodată"
    static let yes = "da"
    static let no = "nu"
    static let sharingOn = "activă"
    static let sharingPaused = "în pauză"
    static func diagLink(rssi: Int?, writeLimit: Int?) -> String {
        let signal = rssi.map { "\($0) dBm" } ?? "— dBm"
        let limit = writeLimit.map { "\($0) B" } ?? "— B"
        return "\(signal) · scriere \(limit)"
    }
    static func diagBluetoothStatus(_ status: BluetoothStatus) -> String {
        switch status {
        case .unknown: "necunoscut"
        case .unsupported: "nesuportat"
        case .unauthorized: "fără permisiune"
        case .poweredOff: "oprit"
        case .ready: "pregătit"
        }
    }
    static func diagLocationStatus(_ status: LocationPermission) -> String {
        switch status {
        case .notDetermined: "nesetată"
        case .denied: "refuzată"
        case .whenInUse: "cât timp folosești aplicația"
        case .always: "întotdeauna"
        }
    }
    static func yesNo(_ value: Bool) -> String { value ? yes : no }
    /// Relative age of an optional moment; "niciodată" when it never happened.
    static func diagAge(of date: Date?, now: Date) -> String {
        guard let date else { return diagNever }
        return age(seconds: now.timeIntervalSince(date))
    }

    // Status
    static let startFailed = "Nu am putut porni: verifică permisiunile pentru Bluetooth și locație."

    // Freshness (accessibility)
    static let freshLive = "poziție recentă"
    static let freshRecent = "poziție de acum câteva minute"
    static let freshOld = "poziție veche"
    static let freshUnknown = "fără poziție"

    static func source(_ source: Source) -> String {
        switch source {
        case .bluetooth: sourceBluetooth
        case .internet: sourceInternet
        case .bridge: sourceBridge
        }
    }

    /// "acum 12 s", "acum 4 min", "acum 2 h".
    static func age(seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        if s < 60 { return "acum \(s) s" }
        if s < 3600 { return "acum \(s / 60) min" }
        return "acum \(s / 3600) h"
    }

    /// Metres below 1 km, kilometres with one decimal above.
    static func distance(meters: Double) -> String {
        if meters < 1000 { return "\(Int(meters.rounded())) m" }
        let km = (meters / 100).rounded() / 10
        return km.formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "ro_RO"))) + " km"
    }
}
