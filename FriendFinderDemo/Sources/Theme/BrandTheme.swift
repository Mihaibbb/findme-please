import SwiftUI

// ╔══════════════════════════════════════════════════════════════════════════════════════════╗
// ║  CULORILE APLICAȚIEI — schimbă doar aici.                                                 ║
// ║                                                                                          ║
// ║  1. Alege tema: `active = .nibiru`, `.beachPlease` sau `.standard`.                      ║
// ║  2. Sau schimbă codurile hex dintr-o temă (format "#RRGGBB", ca în Figma / Photoshop).   ║
// ║  3. Pentru alt festival, copiază un bloc `static let ... = BrandTheme(...)` și redenumește. ║
// ║                                                                                          ║
// ║  Un cod greșit nu oprește aplicația: culoarea aceea revine la albastrul standard.        ║
// ║  Culorile cu sens (roșu = alertă, verde/portocaliu = stare, nivelurile de aglomerație)   ║
// ║  NU se schimbă cu tema, ca oamenii să le recunoască la orice festival.                   ║
// ╚══════════════════════════════════════════════════════════════════════════════════════════╝

extension BrandTheme {
    /// Tema folosită acum de aplicație. Demo-ul e modulul Nibiru din aplicația festivalului.
    /// Tema aleasă aici trebuie să fie și în `Assets.xcassets/AccentColor` (culoarea `primary`
    /// a ei): `.tint` de pe rădăcină acoperă ecranele, resursa acoperă ce desenează sistemul
    /// înainte să existe vreo vedere (ecranul de lansare, extensia).
    static let active: BrandTheme = .nibiru

    // CONTRAST (WCAG 2.x, raportul de luminanță relativă; textul normal cere cel puțin 4,5:1).
    // Eticheta de pe `primary` e `onPrimary`, nu alb pe orbește. Raporturile se recalculează
    // la fiecare schimbare de cod hex: aceeași formulă, sRGB liniarizat.
    //
    //   temă           alb pe primary   negru pe primary   onPrimary
    //   nibiru         4,50:1 (4,5008)  4,67:1             alb (4,50:1, la limită)
    //   beachPlease    3,19:1 (nu trece) 6,57:1            negru-cald #0B0B0B (6,16:1)
    //   standard       4,57:1           4,59:1             alb (4,57:1)
    //
    // Nibiru trece cu o zecime de procent: dacă proprietarul trimite alt roz, se recalculează
    // raportul și, sub 4,5:1, `onPrimary` devine "#0B0B0B".

    /// Nibiru: nuanțe de roz. Codurile sunt APROXIMATIVE (nu sunt cele din logo): înlocuiește-le
    /// cu cele reale când le trimite proprietarul.
    static let nibiru = BrandTheme(
        name: "Nibiru",
        primary: "#E6007E",     // butoane, linkuri, accentele din ecranele organizatorului
        highlight: "#FF5CB8",   // fundaluri de selecție; alb pe el face doar 2,8:1, deci niciodată sub o etichetă
        me: "#C2006B",          // punctul „Tu” pe hartă, conul de direcție, cercul de precizie
        onPrimary: "#FFFFFF"    // alb pe primary: 4,50:1
    )

    /// Beach Please: verdele din logo. Codurile sunt APROXIMATIVE: înlocuiește-le cu cele din logo.
    static let beachPlease = BrandTheme(
        name: "Beach Please",
        primary: "#00A651",
        highlight: "#5FD38D",
        me: "#008A44",
        onPrimary: "#0B0B0B"    // alb pe #00A651 face doar 3,19:1; negrul cald face 6,16:1
    )

    /// Culorile de dinainte de teme (albastrul aplicației și turcoazul selecției).
    static let standard = BrandTheme(
        name: "Standard",
        primary: "#0073E6",
        highlight: "#30B0C7",
        me: "#007AFF",
        onPrimary: "#FFFFFF"    // alb pe primary: 4,57:1
    )
}

// ───────────────────────────── de aici în jos nu e nevoie să schimbi nimic ─────────────────────────────

/// A set of brand colours for the app. The values live in the extension above; screens read
/// `BrandTheme.active`.
struct BrandTheme: Sendable {
    let name: String
    /// Buttons, links, pickers and the organizer screens' accents; also the app-wide tint.
    let primary: Color
    /// The colour of a label or glyph drawn ON `primary` (a solid capsule, a round button): white
    /// or near-black, whichever reaches 4.5:1 on it. Never put another colour on `primary`.
    let onPrimary: Color
    /// Selection backgrounds and previews. Never behind a label: white on it is far below 4.5:1.
    let highlight: Color
    /// My own dot, heading cone and accuracy circle on the maps.
    let me: Color

    init(name: String, primary: String, highlight: String, me: String, onPrimary: String) {
        self.name = name
        self.primary = Self.color(hex: primary)
        self.onPrimary = Self.color(hex: onPrimary)
        self.highlight = Self.color(hex: highlight)
        self.me = Self.color(hex: me)
    }

    /// "#RRGGBB" or "#RRGGBBAA" (the "#" is optional). Anything else gives the system blue, so a
    /// typo shows as a wrong colour instead of a crash.
    static func color(hex: String) -> Color {
        var digits = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if digits.hasPrefix("#") { digits.removeFirst() }
        guard digits.count == 6 || digits.count == 8,
              let value = UInt64(digits, radix: 16) else { return .blue }
        let rgba: UInt64 = digits.count == 6 ? (value << 8) | 0xFF : value
        return Color(
            .sRGB,
            red: Double((rgba >> 24) & 0xFF) / 255,
            green: Double((rgba >> 16) & 0xFF) / 255,
            blue: Double((rgba >> 8) & 0xFF) / 255,
            opacity: Double(rgba & 0xFF) / 255
        )
    }
}
