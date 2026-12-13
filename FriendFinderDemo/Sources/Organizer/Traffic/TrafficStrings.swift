import Foundation

/// The Romanian texts of "Trafic" and "Raport sponsor". Gender-neutral about people.
enum TrafficStrings {
    // Sections
    static let sectionMap = "Hartă"
    static let sectionTraffic = "Trafic"
    static let sectionSponsor = "Raport sponsor"
    static let sectionPicker = "Pagina organizatorului"
    static let venueMenu = "Locația"
    static let close = "Închide"

    // Shared
    static let demoLabel = "Date demonstrative"
    static let subTen = "sub 10"
    static let simulatedClock = "Ora simulată"
    static let play = "Redă seara"
    static let pause = "Oprește"

    // Trafic
    static let trafficDemoNote = "Simulare din aceleași numere ca pe Hartă, nu măsurători. Cifrele reale vor veni din raportarea telefoanelor, care nu există încă."
    static let statNow = "În festival acum"
    static let statBusiest = "Cel mai aglomerat loc"
    static let statVisited = "Cel mai vizitat azi"
    static let peopleSimulated = "oameni, simulare"
    static let nobody = "încă nimeni"
    static func fullShort(_ percent: Int) -> String { "\(percent) % plin" }
    static func visitsShort(_ visits: String) -> String { "\(visits) vizite" }
    static let listTitle = "Locuri, de la cele mai aglomerate"
    static let peopleNow = "oameni acum"
    static let trend = "ultimele 30 min"
    static let trendUnder = "sub 10 oameni"
    static let noQueue = "Fără coadă"
    static func queue(_ minutes: Int) -> String { "Coadă ≈ \(minutes) min" }
    static let queueModel = "estimare"
    static func visitsToday(_ visits: String) -> String { "\(visits) vizite azi" }
    static func alert(_ name: String, advice: String) -> String { "\(name) a depășit pragul de aglomerație: \(advice)" }
    static func alertDetail(_ percent: Int) -> String { "\(percent) % din capacitate; pragul e 90 %." }
    static let calm = "Niciun loc nu a depășit pragul de aglomerație (90 % din capacitate)."
    static let trafficFootnote = "Capacitățile, cozile și vizitele sunt un model, nu o măsurătoare: coada e câți oameni sunt peste 40 % din capacitate, împărțiți la câți se servesc pe minut. Un loc cu mai puțin de 10 oameni arată „sub 10”. Organizatorul vede numere, nu persoane."
    static let mostVisitedNote = "Barurile și toaletele nu intră la „Cel mai vizitat”: ele au multe treceri scurte."

    static func kind(_ kind: TrafficKind) -> String {
        switch kind {
        case .stage: "Scenă"
        case .hall: "Hală"
        case .food: "Mâncare"
        case .entrance: "Intrare"
        case .bar: "Bar"
        case .toilets: "Toalete"
        }
    }

    /// What to do when a place of this kind passes the threshold.
    static func advice(_ kind: TrafficKind) -> String {
        switch kind {
        case .bar: "deschide al doilea punct"
        case .toilets: "deschide cabinele de rezervă"
        case .entrance: "deschide încă un culoar de intrare"
        case .food: "deschide încă un punct de servire"
        case .stage, .hall: "deschide ieșirile de rezervă și trimite echipa de pază"
        }
    }

    // Raport sponsor
    static let sponsorName = "Sponsor demo"
    static let exampleLabel = "Exemplu: date demonstrative"
    static let sponsorNote = "Pentru zona standului din Sponsor demo, cifrele sunt exemplul dat de organizator. Pentru celelalte zone sunt scalate cu modelul de trafic de pe ecranul Trafic."
    static let zonePicker = "Zona standului"
    static func period(_ days: Int) -> String { "\(days) zile de festival" }
    static let reportTitle = "Raport pentru sponsor"

    static let passedLabel = "Au trecut prin zonă"
    static let passedMeans = "Oameni care au trecut prin zona standului în toate zilele; un om se numără o dată pe zi."
    static let stoppedLabel = "S-au oprit"
    static func stoppedMeans(rate: Int) -> String {
        "Oameni care au stat în zonă cel puțin 2 minute, nu doar au trecut. Rata de oprire e \(rate) %: din 100 de oameni care trec, \(rate) se opresc."
    }
    static let averageLabel = "Timp mediu de stat"
    static let averageMeans = "Cât stă în zonă, în medie, un om care s-a oprit."
    static func minutes(_ n: Int) -> String { n == 1 ? "1 minut" : "\(n) minute" }
    static let peakLabel = "Orele de vârf"
    static let peakMeans = "Cele 2 ore la rând în care s-au oprit cei mai mulți oameni, în fiecare zi. Aici se pun oferta și echipa de promovare."
    static let litLabel = "Telefoane aprinse la drop"
    static let litMeans = "Telefoane la care a apărut mesajul sponsorizat (drop-ul) cât timp erau în zonă."
    static let couponsLabel = "Cupoane folosite"
    static func couponsMeans(share: Int) -> String {
        "Cupoane din drop folosite la stand. Din 100 de oameni care s-au oprit, \(share) au folosit un cupon."
    }
    static let chartTitle = "Când s-au oprit oamenii"
    static let chartSub = "medie pe zi, pe ore"
    static let chartMeans = "Fiecare coloană e o oră. Coloanele pline sunt cele 2 ore de vârf."
    static let compareTitle = "Față de alte două zone"
    static let compareMeans = "Rata de oprire arată câți din 100 de oameni care trec se opresc. Zonele de mai jos sunt cele mai apropiate ca trafic."
    static func compareRow(passed: String, stopped: String) -> String { "\(passed) au trecut · \(stopped) s-au oprit" }
    static let sponsorFootnote = "Un număr sub 10 apare ca „sub 10”. Raportul conține numere, nu persoane."
    static let share = "Trimite raportul"
    static let shareHint = "Imagine lungă, cu eticheta „Exemplu: date demonstrative”."
    static let imageFooter = "Find Me, Please! · raport demonstrativ"
}

enum TrafficFormat {
    /// A count of people: "sub 10" under the shown minimum, otherwise 1.240.
    static func people(_ value: Int) -> String {
        value < TrafficRules.minimumShown ? TrafficStrings.subTen : CrowdMapFormat.number(value)
    }

    static func percent(_ share: Double) -> Int { Int((share * 100).rounded()) }
}
