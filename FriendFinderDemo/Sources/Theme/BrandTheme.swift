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
    /// Tema folosită acum de aplicație.
    static let active: BrandTheme = .standard

    /// Nibiru: nuanțe de roz. Codurile sunt aproximative: înlocuiește-le cu cele din logo.
    static let nibiru = BrandTheme(
        name: "Nibiru",
        primary: "#E6007E",     // butoane, comutatoare, linkuri, accentele din ecranele organizatorului
        highlight: "#FF5CB8",   // fundalul rândului selectat, butonul de ping
        me: "#C2006B"           // punctul „Tu” pe hartă, conul de direcție, cercul de precizie
    )

    /// Beach Please: verdele din logo. Codurile sunt aproximative: înlocuiește-le cu cele din logo.
    static let beachPlease = BrandTheme(
        name: "Beach Please",
        primary: "#00A651",
        highlight: "#5FD38D",
        me: "#008A44"
    )

    /// Culorile de dinainte de teme (albastrul aplicației și turcoazul selecției).
    static let standard = BrandTheme(
        name: "Standard",
        primary: "#0073E6",
        highlight: "#30B0C7",
        me: "#007AFF"
    )
}

// ───────────────────────────── de aici în jos nu e nevoie să schimbi nimic ─────────────────────────────

/// A set of brand colours for the app. The values live in the extension above; screens read
/// `BrandTheme.active`.
struct BrandTheme: Sendable {
    let name: String
    /// Buttons, toggles, links and the organizer screens' accents; also the app-wide tint.
    let primary: Color
    /// Selection backgrounds and the ping button.
    let highlight: Color
    /// My own dot, heading cone and accuracy circle on the maps.
    let me: Color

    init(name: String, primary: String, highlight: String, me: String) {
        self.name = name
        self.primary = Self.color(hex: primary)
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
