import FriendFinderKit
import Foundation

/// Every user-facing string of the app, in Romanian, in one place for review.
enum Strings {
    // Name screen
    // Organizer

    static let organizerPlaceholder = "Modul organizator"

    static let nameTitle = "Cum te cheamă?"
    static let nameExplanation = "Prietenii din grup vor vedea acest nume."
    static let namePlaceholder = "Numele tău"
    static let nameContinue = "Continuă"

    // Pairing screen
    static let pairingTitle = "Alătură-te unui grup"
    static func pairingGreeting(_ name: String) -> String { "Salut, \(name)" }
    static let pairingHelp = "Unul dintre voi creează grupul și arată codul. Ceilalți aleg «Scanează un cod»."
    static let createGroup = "Creează un grup"
    static let scanCode = "Scanează un cod"
    static let groupCodeTitle = "Codul grupului"
    static let groupCodeHint = "Arată codul prietenilor. Ei aleg «Scanează un cod»."
    static func joinedGroup(inviter: String) -> String {
        let name = inviter.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Ești în grup" : "Ești în grup cu \(name)"
    }
    static let scanTitle = "Scanează codul"
    static let scanHint = "Îndreaptă camera spre codul QR al grupului."
    static let cameraUnavailable = "Camera nu este disponibilă pe acest telefon."
    static let cameraDeniedTitle = "Aplicația nu are acces la cameră"
    static let cameraDeniedMessage = "Dă-i permisiunea din Configurări (Settings), ca să poți scana codul."
    static let invalidInvite = "Codul scanat nu este un cod de grup valid."
    static let joinFailed = "Nu am putut intra în grup."
    static let cancel = "Anulează"
    static let done = "Gata"
    static let openSettings = "Deschide Configurări"
    static let tryAgain = "Încearcă din nou"

    // Friends screen
    static let friendsTitle = "Prieteni"
    static let friendsEmpty = "Așteptăm poziția prietenilor. Ține aplicația deschisă câteva secunde."
    /// For the person who created the group: the same, plus the way to bring in someone who is missing.
    static let friendsEmptyCreator = "Așteptăm poziția prietenilor. Ține aplicația deschisă câteva secunde. Dacă cineva nu a intrat încă în grup, arată-i codul."
    static let friendsStarting = "Pornim căutarea prietenilor. Dacă apare o întrebare despre permisiuni, alege varianta care permite accesul."
    static let friendsEmptyBlocked = "Prietenii apar aici după ce rezolvi problema de mai sus."
    static let showGroupCode = "Arată codul grupului"
    static let leaveGroup = "Părăsește grupul"
    static let leaveGroupConfirmTitle = "Părăsești grupul?"
    static let leaveGroupConfirmMessage = "Nu vei mai vedea poziția prietenilor până te alături din nou."
    static let unnamedFriend = "Prieten"
    static let noPosition = "așteptăm poziția"
    static let paused = "a pus pauză"
    static func distanceAndAge(distance: String, age: String) -> String { "\(distance) · \(age)" }

    // Connection banner
    static let bannerBluetoothUnauthorized = "Aplicația nu are acces la Bluetooth. Dă-i permisiunea din Configurări (Settings)."
    static let bannerBluetoothOff = "Bluetooth-ul e oprit. Pornește-l din Configurări (Settings) sau din Control Center."
    static let bannerLocationDenied = "Aplicația nu are acces la locație. Dă-i permisiunea din Configurări (Settings)."
    static let bannerNotRunning = "Căutarea prietenilor nu e pornită. Încearcă din nou."

    // Compass screen
    /// "Încă nu avem vești de la Ana.", or "de la acest prieten" when no name was ever known.
    static func compassNoNewsYet(name: String?) -> String {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return "Încă nu avem vești de la \(trimmed.isEmpty ? "acest prieten" : trimmed)."
    }
    static let compassBack = "Înapoi la hartă"
    static let freshnessLabel = "Poziție"
    static let freshnessLiveValue = "în direct"
    static let freshnessRecentValue = "de acum câteva minute"
    static let freshnessOldValue = "veche, prietenul s-ar putea să fi plecat"
    static let directionAhead = "în fața ta"
    static let directionRight = "în dreapta ta"
    static let directionBehind = "în spatele tău"
    static let directionLeft = "în stânga ta"
    static let directionNorth = "spre nord"
    static let directionEast = "spre est"
    static let directionSouth = "spre sud"
    static let directionWest = "spre vest"
    static let compassNoFriendPosition = "Încă nu avem poziția acestui prieten. Ține aplicația deschisă: poziția apare de obicei în câteva secunde."
    static let compassNoMyPosition = "Încă nu îți știm poziția. Ieși într-un loc deschis și verifică permisiunea de locație."
    static let compassNoHeadingHint = "Telefonul nu dă direcția. Săgeata arată față de nord."
    static let northMarker = "N"
    static let distanceLabel = "Distanță"
    static let ageLabel = "Actualizat"
    static let sourceLabel = "Primită prin"
    static let accuracyLabel = "Precizie"
    static let sourceBluetooth = "Bluetooth"
    static let sourceInternet = "internet"
    static let sourceBridge = "alt telefon"
    static func accuracy(_ meters: Double) -> String { "±\(Int(meters.rounded())) m" }
    /// "Prietenul e în fața ta, la 120 m, poziție veche".
    static func compassArrowLabel(direction: String, distance: String, freshness: String?) -> String {
        let base = "Prietenul e \(direction), la \(distance)"
        guard let freshness else { return base }
        return "\(base), poziție \(freshness)"
    }

    static func compassPaused(name: String) -> String {
        "\(name) a pus pauză. Nu îți arată unde e până reia."
    }

    // Close by
    static func closeByTitle(name: String) -> String { "\(name) e aproape. Uită-te în jur." }
    static let closeByUnder10 = "sub 10 m"
    static func closeByApproximately(meters: Int) -> String { "aproximativ \(meters) m" }

    // Ping
    static let unknownFriend = "Un prieten"
    static let pingButton = "Vino la mine"
    static let pingSent = "Trimis"
    /// "Ana primește mesajul «Mihai te caută»." Neutral in gender, and names are never declined.
    static func pingExplanation(friendName: String?, myName: String) -> String {
        let friend = friendName.flatMap { $0.isEmpty ? nil : $0 } ?? "Prietenul"
        let me = myName.trimmingCharacters(in: .whitespacesAndNewlines)
        let message = pingBannerTitle(name: me.isEmpty ? unknownFriend : me)
        return "\(friend) primește mesajul «\(message)»."
    }
    static func pingBannerTitle(name: String) -> String { "\(name) te caută" }
    static let pingShowMe = "Arată-mi unde e"
    static let pingNotificationBody = "Deschide FindMe ca să vezi încotro e."
    static let dismiss = "Închide"

    // Pause
    static let sharingOn = "Prietenii îți văd poziția"
    static let pauseMenu = "Pauză"
    static let pause15 = "Pauză 15 minute"
    static let pause60 = "Pauză 1 oră"
    static let pauseUntilResumed = "Pauză până apăs «Reia»"
    static let pausedBannerTitle = "Prietenii nu îți văd poziția acum"
    static func pausedUntil(_ date: Date) -> String {
        "până la \(date.formatted(.dateTime.hour().minute().locale(Locale(identifier: "ro_RO"))))"
    }
    static let resume = "Reia"

    // Location hint
    static let locationHint = "Ca prietenii să te găsească și când telefonul e în buzunar, intră în Configurări (Settings) › Locație (Location) și alege «Întotdeauna» («Always»)."

    // Permissions
    static let permissionsOpen = "Permisiuni"
    static let permissionsTitle = "Înainte să începem"
    static let permissionsIntro = "Aplicația are nevoie de câteva permisiuni. Îți spunem pentru ce."
    static let permBluetoothTitle = "Bluetooth"
    static let permBluetoothWhy = "Ca telefoanele să-și trimită poziția între ele, fără internet."
    static let permLocationTitle = "Locație"
    static let permLocationWhy = "Ca prietenii să te găsească și când telefonul e în buzunar."
    static let permLocationAdvice = "Când telefonul te întreabă a doua oară, alege varianta cu «întotdeauna» (în engleză, «Change to Always Allow»)."
    static let permNotificationsTitle = "Notificări"
    static let permNotificationsWhy = "Ca să afli când te caută cineva."
    static let permCameraNote = "Camera e cerută doar când scanezi un cod."
    static let permContinue = "Continuă"
    static let permNext = "Mai departe"
    static let permAsk = "Cere permisiunea"
    static let permOK = "în regulă"
    static let permWarning = "atenție"
    static let permProblem = "problemă"
    static let permWaiting = "în așteptare"
    static let permBluetoothReady = "Bluetooth e pregătit."
    static let permBluetoothChecking = "Verificăm Bluetooth-ul."
    static let permBluetoothUnsupported = "Telefonul acesta nu are Bluetooth, deci aplicația nu poate găsi prieteni."
    static let permLocationAlways = "Locația e permisă mereu."
    static let permLocationWhenInUse = "Locația merge doar cât ai aplicația deschisă. Ca prietenii să te găsească și cu telefonul în buzunar, intră în Configurări (Settings) › Locație (Location) și alege «Întotdeauna» («Always»)."
    static let permLocationUnset = "Încă nu ai răspuns la întrebarea despre locație."
    static let permNotificationsAllowed = "Notificările sunt permise."
    static let permNotificationsDenied = "Notificările sunt oprite. Vei vedea cine te caută doar cât ai aplicația deschisă."
    static let permNotificationsUnset = "Încă nu ai răspuns la întrebarea despre notificări."
    static let permNotificationsChecking = "Verificăm notificările."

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
    static let diagDropped = "Respinse"
    static let diagLastBluetooth = "Ultimul cadru Bluetooth"
    static let diagLastPacket = "Ultimul pachet internet"
    static let diagLastPublish = "Ultima publicare internet"
    static let diagLastError = "Ultima eroare internet"
    static let diagNever = "niciodată"
    static let yes = "da"
    static let no = "nu"
    static let diagSharingOn = "activă"
    static let diagSharingPaused = "în pauză"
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

    // Map screen
    static let viewMap = "Hartă"
    static let viewRadar = "Radar"
    static let viewSwitchLabel = "Alege între hartă și radar"
    static let radarOfflineNote = "Fără internet, harta nu se poate încărca. Îți arătăm prietenii pe radar."
    static let fitAll = "Toți"
    static let fitAllLabel = "Arată-i pe toți"
    static let centerMe = "Eu"
    static let centerMeLabel = "Arată unde ești tu"
    static let meMarker = "Tu"
    static let meMarkerLabel = "Tu ești aici"
    static let moreMenu = "Mai multe"
    static let openCompass = "Busolă"
    static let panelExpand = "Arată toată lista"
    static let panelCollapse = "Arată doar începutul listei"
    static let radarNoMyPosition = "Încă nu îți știm poziția, așa că radarul nu poate arăta prietenii."
    static func radarLabel(outerRing: String) -> String { "Radar cu nordul în sus. Cercul cel mai mare e la \(outerRing) de tine." }
    static let radarPinchHint = "Apropie sau depărtează degetele pe radar ca să schimbi distanța arătată."
    static let radarBeyond = "E mai departe decât cercul cel mai mare."
    static func cardNoPosition(name: String) -> String { "Încă nu știm unde e \(name). Poziția apare de obicei în câteva secunde." }
    static func cardFreshness(_ freshness: Freshness) -> String { "\(freshnessLabel) \(freshnessValue(freshness))" }
    /// "Primită prin internet": how the friend's position reached this phone.
    static func cardSource(_ value: Source) -> String { "\(sourceLabel) \(source(value))" }
    static let cardClose = "Închide"
    /// "Ana, 180 m, în fața ta, poziție recentă". Parts that are not known are left out.
    static func friendLabel(name: String, distance: String?, direction: String?, freshness: String?) -> String {
        [name, distance, direction, freshness].compactMap { $0 }.joined(separator: ", ")
    }
    /// A ring of the radar: "250 m", "1 km", "2,5 km".
    static func ringLabel(meters: Double) -> String {
        if meters < 1000 { return "\(Int(meters.rounded())) m" }
        let km = meters / 1000
        let format = FloatingPointFormatStyle<Double>.number
            .precision(.fractionLength(0...1))
            .locale(Locale(identifier: "ro_RO"))
        return km.formatted(format) + " km"
    }


    // Bottom panel
    static let peopleTitle = "Persoane"
    static let placesTitle = "Locuri"
    static let panelSegmentLabel = "Alege între persoane și locuri"
    /// "1 prieten", "4 prieteni", "20 de prieteni".
    static func friendCount(_ n: Int) -> String {
        n == 1 ? "un prieten" : "\(n) \(deIfNeeded(n))prieteni"
    }
    /// "un loc", "6 locuri", "20 de locuri".
    static func placeCount(_ n: Int) -> String {
        n == 1 ? "un loc" : "\(n) \(deIfNeeded(n))locuri"
    }
    /// "În jurul tău: aproximativ 12 telefoane cu aplicația".
    static func nearbyPhones(_ n: Int) -> String {
        let phones = n == 1 ? "un telefon" : "\(n) \(deIfNeeded(n))telefoane"
        return "În jurul tău: aproximativ \(phones) cu aplicația"
    }
    static let placesEmpty = "Organizatorul nu a adăugat încă niciun loc."
    static let placesBusiestFirst = "cele mai aglomerate primele"
    /// "Persoane, 4 prieteni" for VoiceOver on the panel header.
    static func panelHeaderLabel(title: String, count: String) -> String { "\(title), \(count)" }

    /// Romanian puts "de" between a number and its noun from 20 on, except when the last two
    /// digits are 01 to 19: "20 de", "101 telefoane", "120 de".
    static func deIfNeeded(_ n: Int) -> String {
        let lastTwo = abs(n) % 100
        return n >= 20 && (lastTwo == 0 || lastTwo >= 20) ? "de " : ""
    }

    // Places
    static func placeCategory(_ category: PlaceCategory) -> String {
        switch category {
        case .restaurant: "Restaurant"
        case .bar: "Bar"
        case .stage: "Scenă"
        case .entrance: "Intrare"
        case .toilets: "Toalete"
        case .medical: "Punct medical"
        case .other: "Loc"
        }
    }
    static func crowdLevel(_ level: CrowdLevel) -> String {
        switch level {
        case .quiet: "liber"
        case .moderate: "moderat"
        case .busy: "aglomerat"
        case .packed: "foarte aglomerat"
        }
    }
    /// "12 telefoane din 80", "22 de telefoane din 80".
    static func placePhones(count: Int, total: Int) -> String {
        "\(count) \(deIfNeeded(count))telefoane din \(total)"
    }
    /// "Scena principală, scenă, foarte aglomerat, 220 m". Parts that are not known are left out.
    static func placeLabel(name: String, category: PlaceCategory, level: CrowdLevel, distance: String?, direction: String?) -> String {
        [name, placeCategory(category).lowercased(), crowdLevel(level), distance, direction].compactMap { $0 }.joined(separator: ", ")
    }
    static let placeHere = "Ești chiar aici."
    static let placeGone = "Locul nu mai e pe listă. Organizatorul l-a scos sau l-a mutat."
    static let placeNoMyPosition = "Încă nu îți știm poziția, așa că nu putem arăta încotro e locul."
    /// "Locul e în fața ta, la 120 m".
    static func placeArrowLabel(direction: String, distance: String) -> String { "Locul e \(direction), la \(distance)" }
    static let placeLevelLabel = "Acum"

    // Crowd layer
    static let crowdLayerToggle = "Aglomerație"
    static let crowdLegendLabel = "Culorile aglomerației: galben moderat, portocaliu aglomerat, mov foarte aglomerat."

    // Crowd consent
    static let consentTitle = "Ajuți la harta aglomerației?"
    static let consentWhat = "Dacă pornești, telefonul tău e numărat anonim pe harta aglomerației. Așa vede toată lumea unde e înghesuială și unde e loc."
    static let consentSendsTitle = "Ce pleacă din telefon"
    static let consentSends = "Zona de aproximativ 50 m în care ești și un cod aleatoriu care se schimbă la 10 minute; fără nume, fără grup, fără poziție exactă."
    static let consentOptional = "Numărarea e opțională și rămâne oprită până o pornești."
    static let consentHonest = "Și cu numărarea oprită, aplicația întreabă serverul cât de aglomerat e în jurul tău, așa că serverul vede acea zonă, dar fără niciun cod."
    static let consentStart = "Pornește"
    static let consentLater = "Nu acum"
    static let consentIsOn = "Numărarea e pornită. Telefonul tău e numărat anonim."
    static let consentStop = "Oprește"
    static let consentKeep = "Las-o pornită"
    static let crowdSharingMenuOn = "Numărare anonimă: pornită"
    static let crowdSharingMenuOff = "Numărare anonimă: oprită"
    static let permCrowdTitle = "Aglomerație (opțional)"
    static let permCrowdOn = "Telefonul tău e numărat anonim pe harta aglomerației."
    static let permCrowdOff = "Oprită. Dacă vrei, ajuți anonim la harta aglomerației."
    static let permCrowdMore = "Află mai multe"

    // Announcements
    static let announcementsTitle = "Anunțuri"
    static let announcementsMenu = "Anunțuri"
    /// "Anunțuri (1 nou)", "Anunțuri (3 noi)".
    static func announcementsMenuUnread(_ n: Int) -> String {
        "Anunțuri (\(n) \(n == 1 ? "nou" : "\(deIfNeeded(n))noi"))"
    }
    static let announcementsEmpty = "Niciun anunț acum. Când organizatorul trimite unul, îl vezi aici și primești o notificare."
    static func announcementKind(_ kind: AnnouncementKind) -> String {
        switch kind {
        case .information: "Informație"
        case .scheduleChange: "Schimbare de program"
        case .weather: "Vreme"
        case .urgent: "Urgent"
        }
    }
    static func announcementNotificationTitle(_ kind: AnnouncementKind) -> String {
        kind == .urgent ? "Anunț urgent de la organizator" : "Anunț de la organizator"
    }
    /// "valabil până la 23:30".
    static func announcementValidUntil(_ date: Date) -> String {
        "valabil până la \(date.formatted(.dateTime.hour().minute().locale(Locale(identifier: "ro_RO"))))"
    }
    static let announcementOpenList = "Vezi toate anunțurile"
    static let moreMenuUnread = "Mai multe. Ai anunțuri necitite."

    // Programme
    static let programmeTitle = "Program"
    static let programmeMenu = "Program"
    static let programmeIntro = "Programul se actualizează singur, și fără internet."
    static let programmeCancelled = "Anulat"
    /// "mutat de pe Scena Principală".
    static func programmeMovedFrom(_ stage: String) -> String { "mutat de pe \(stage)" }
    /// "Actualizat la 21:04". The app cannot tell whether it came over Bluetooth or the internet.
    static func programmeUpdatedAt(_ date: Date) -> String {
        "Actualizat la \(date.formatted(.dateTime.hour().minute().locale(Locale(identifier: "ro_RO"))))"
    }
    static func programmeWasAt(_ time: String) -> String { "înainte la \(time)" }
    static let programmeOpenHint = "Deschide programul"
    /// Shown for a programme change sent without human text.
    static func programmeChangeSummary(_ change: ProgrammeChange, in programme: Programme) -> String {
        let name = programme.act(change.actID)?.name ?? change.actID
        var parts: [String] = []
        switch change.start {
        case .unchanged: break
        case .cancelled: parts.append("anulat")
        case let .at(minutes): parts.append("începe la \(ProgrammeTime.clock(minutes))")
        }
        if let stageID = change.stageID, let stage = programme.stage(stageID) {
            parts.append("pe \(stage.name)")
        }
        return "\(name): \(parts.joined(separator: ", "))"
    }

    // Menu
    static let organizerMenu = "Organizator"

    // Status
    static let startFailed = "Nu am putut porni: verifică permisiunile pentru Bluetooth și locație."

    // Freshness (accessibility)
    static let freshLive = "poziție recentă"
    static let freshRecent = "poziție de acum câteva minute"
    static let freshOld = "poziție veche"
    static let freshUnknown = "fără poziție"

    static func freshnessValue(_ freshness: Freshness) -> String {
        switch freshness {
        case .live: freshnessLiveValue
        case .recent: freshnessRecentValue
        case .old: freshnessOldValue
        }
    }

    /// Where the friend is relative to the way the phone points. `angle` is -180..<180, 0 = ahead.
    static func direction(relativeAngle angle: Double) -> String {
        switch abs(angle) {
        case ..<45: directionAhead
        case ..<135: angle > 0 ? directionRight : directionLeft
        default: directionBehind
        }
    }

    /// Where the friend is relative to north, for phones that give no heading. `angle` is the bearing.
    static func direction(bearing angle: Double) -> String {
        switch (angle + 45).truncatingRemainder(dividingBy: 360) {
        case ..<90: directionNorth
        case ..<180: directionEast
        case ..<270: directionSouth
        default: directionWest
        }
    }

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
