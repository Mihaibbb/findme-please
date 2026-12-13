import Foundation

/// The texts of the organizer's live map. Gender-neutral about people.
enum CrowdMapStrings {
    static let title = "Harta live"
    static let close = "Închide"
    static let simulated = "Simulare"
    static let simulatedAccessibility = "Simulare: numerele sunt generate, nu măsurate"
    static let venueHalo = "HALO · simulare"
    static let venueNibiru = "Nibiru · Costinești (simulare)"
    static let layerCrowd = "Aglomerație"
    static let layerMesh = "Rețea"
    static let recenter = "Recentrează"
    static let entryTitle = "Harta live"
    static let entrySubtitle = "Unde se strâng oamenii și cum ajunge o cerere din telefon în telefon, fără semnal."

    static let privacyLine = "Fiecare punct e desenat dintr-un număr, nu e o persoană și nu e o poziție. Locurile cu mai puțin de 10 oameni nu apar („sub 10”)."
    static let meshNote = "Simulare: telefoanele sunt trase la întâmplare din numărul de oameni de pe hartă, nu sunt telefoane reale."
    static let layoutNote = "amplasare aproximativă, nu planul oficial"
    static let haloNote = "Conturul clădirii e real; halele sunt o estimare."

    static let nowInside = "Acum în festival"
    static let dayPeak = "Vârf azi"
    static let busiest = "Cel mai plin loc"
    static let nothingYet = "încă nimeni"
    static let simulatedClock = "Ora simulată"
    static let play = "Redă seara"
    static let pause = "Oprește"
    static let peakEstimate = "Vârf estimat, în același timp"
    static let estimate = "estimare"
    static let peakSource = "Ziua cea mai plină declarată: 155.000 de vizitatori (organizatori, iulie 2026). Câți sunt în același timp e o estimare."
    static let capacityNote = "Capacitatea halelor din fișierul locației; 85 % prezenți la vârf, estimare."
    static func dotValue(_ n: Int) -> String { n <= 1 ? "1 punct ≈ 1 persoană" : "1 punct ≈ \(n) persoane" }
    static let fewer = "puțini"
    static let more = "mulți"
    static let underThreshold = "sub 10"
    static func serverLive(_ n: Int) -> String { "Server, acum: \(CrowdMapFormat.number(n)) de telefoane active" }

    static let zoneNow = "Acum"
    static let zoneTrend = "Ultima oră"
    static let zoneDwell = "Timp mediu de stat"
    static func zoneDwellValue(_ n: Int) -> String { "≈ \(n) min (estimare demo)" }
    static let zoneBelow = "sub 10: prea puțini ca să fie arătați"
    static let zoneClose = "Închide cardul"

    // Mesh
    static let legendYou = "Tu"
    static let legendFriend = "Prietenul"
    static let legendPhone = "Telefon cu aplicația"
    static let legendReceived = "A primit cererea"
    static let legendSaw = "L-a văzut pe prieten (ultimele 10 min)"
    static let legendSignal = "Are semnal"
    static let move = "Mută"
    static let tapHint = "Atinge harta ca să muți punctul ales."
    static let adoption = "Câți au aplicația"
    static let range = "Raza Bluetooth"
    static let search = "Caută"
    static let searching = "Caută…"
    static func idle(_ n: Int) -> String { "Alege unde ești tu și unde e prietenul, apoi apasă „Caută”. Cererea poate face cel mult \(n) salturi." }
    static let hopNote = "În aglomerație, un telefon cu mulți vecini retransmite cu cel mult 5 salturi rămase (regula motorului)."
    static func delivered(hops: Int, seconds: Double, share: Double) -> String {
        let salt = hops == 1 ? "salt" : "salturi"
        return "Ajunge în \(hops) \(salt) · aproximativ \(CrowdMapFormat.decimal(seconds)) secunde · \(CrowdMapFormat.percent(share)) % din telefoane au dus cererea"
    }
    static let notDelivered = "Nu ajunge: prea puține telefoane între voi"
    static let cappedNote = "Peste 40.000 de telefoane desenăm doar o parte."
}

enum CrowdMapFormat {
    /// 1.240 with a point as the thousands separator, as Romanian writes it.
    static func number(_ value: Int) -> String {
        let digits = String(abs(value))
        var out = ""
        for (i, ch) in digits.reversed().enumerated() {
            if i > 0, i % 3 == 0 { out.append(".") }
            out.append(ch)
        }
        return (value < 0 ? "-" : "") + String(out.reversed())
    }

    static func decimal(_ value: Double) -> String {
        String(format: "%.1f", value).replacingOccurrences(of: ".", with: ",")
    }

    static func percent(_ share: Double) -> String {
        let v = share * 100
        return v < 1 ? decimal(v) : String(Int(v.rounded()))
    }
}
