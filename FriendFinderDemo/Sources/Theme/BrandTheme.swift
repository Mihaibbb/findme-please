import SwiftUI

// ╔══════════════════════════════════════════════════════════════════════════════════════════╗
// ║  CULORILE APLICAȚIEI — schimbă doar aici.                                                 ║
// ║                                                                                          ║
// ║  1. Alege tema: `active = .nibiru`, `.beachPlease` sau `.standard`.                      ║
// ║  2. Sau schimbă codurile hex dintr-o temă (format "#RRGGBB", ca în Figma / Photoshop).   ║
// ║  3. Pentru alt festival, copiază un bloc `static let ... = BrandTheme(...)` și redenumește. ║
// ║                                                                                          ║
// ║  Un cod greșit nu oprește aplicația: culoarea aceea devine gri.        ║
// ║  Culorile cu sens (roșu = alertă, verde/portocaliu = stare, nivelurile de aglomerație)   ║
// ║  NU se schimbă cu tema, ca oamenii să le recunoască la orice festival.                   ║
// ╚══════════════════════════════════════════════════════════════════════════════════════════╝

extension BrandTheme {
    /// Tema folosită acum de aplicație. Fără nimic altceva e Nibiru (modulul din aplicația
    /// festivalului); argumentul de lansare `-FFTheme nibiru | beachplease | standard` alege altă
    /// temă o singură dată, la pornire (argumentele de lansare ajung în `UserDefaults.standard`).
    /// Nu există comutare în timpul rulării. `Assets.xcassets/AccentColor` rămâne culoarea Nibiru:
    /// `.tint` de pe rădăcină acoperă ecranele, resursa acoperă doar ce desenează sistemul
    /// înainte să existe vreo vedere (ecranul de lansare, extensia).
    static let active: BrandTheme = {
        switch UserDefaults.standard.string(forKey: "FFTheme")?.lowercased() {
        case "beachplease": return .beachPlease
        case "standard": return .standard
        default: return .nibiru
        }
    }()

    // CONTRAST (WCAG 2.x, raportul de luminanță relativă; textul normal cere cel puțin 4,5:1).
    // Eticheta de pe `primary` e `onPrimary`, nu alb pe orbește. Raporturile se recalculează
    // la fiecare schimbare de cod hex: aceeași formulă, sRGB liniarizat.
    //
    //   temă           alb pe primary   negru pe primary   onPrimary
    //   nibiru         1,87:1 (nu trece) 11,20:1           negru #000000 (11,20:1)
    //   beachPlease    1,37:1 (nu trece) 15,30:1           negru #000000 (15,30:1)
    //   standard       4,57:1           4,59:1             alb (4,57:1)
    //
    // Nibiru, perechile folosite (toate pe fundalul negru al aplicației):
    //   primary #FFA0D1 pe #000000 ............ 11,20:1   (butonul principal: etichetă neagră pe roz)
    //   highlight #FF93D9 pe #000000 .......... 10,43:1   (text roz mic, linkuri, pictograme)
    //   highlight #FF93D9 pe #111111 / #1A1A1A . 9,38:1 / 8,64:1
    //   me #FFA0D1 pe #000000 ................. 11,20:1   (punctul „Tu” pe harta închisă)
    //   pressed #E06AB8 sub text negru ........ 6,92:1    (butonul principal apăsat)
    //   galben #FFD268 pe #000000 ............. 14,67:1   (al doilea accent, rar)
    //   alb pe #000000 / #1A1A1A .............. 21,00:1 / 17,40:1
    //   alb 60% (text mut) pe #000 / #1A1A1A .. 7,37:1 / 6,90:1
    //   chenar #303030 pe #000000 ............. 1,59:1    (linie decorativă, nu text)
    //
    // Beach Please, perechile folosite (fundal negru ca la Nibiru):
    //   primary #00FF00 pe #000000 ............ 15,30:1   (butonul principal: etichetă neagră pe verde)
    //   primary #00FF00 pe #111111 / #1A1A1A .. 13,76:1 / 12,68:1
    //   highlight #56FF50 pe #000000 .......... 15,82:1   (text verde mic, linkuri, pictograme)
    //   highlight #56FF50 pe #111111 / #1A1A1A . 14,22:1 / 13,11:1
    //   me #00FF00 pe #000000 ................. 15,30:1   (punctul „Tu” pe harta închisă)
    //   pressed #00CC00 sub text negru ........ 9,64:1    (butonul principal apăsat)
    //   galben #FFC94D pe #000000 ............. 13,71:1   (al doilea accent, rar)
    //   alb pe #00FF00 ........................ 1,37:1    (nu se folosește niciodată)

    /// Nibiru, așa cum e site-ul festivalului: fundal negru, text alb, suprafețe gri aproape negre
    /// (#111111, #1A1A1A, chenare #303030) și UN singur accent, un roz moale. Roz se folosește
    /// puțin: butonul principal al ecranului, starea aleasă, etichete mici, o cifră cheie.
    /// Sursă: variabilele din foaia de stil de pe nibiru.net, citite la 13 dec 2026
    /// (`--primary` #FFA0D1, `--primary-foreground` #000000; accentul rar #FFD268).
    static let nibiru = BrandTheme(
        name: "Nibiru",
        primary: "#FFA0D1",     // umplutura butonului principal; negru pe el
        highlight: "#FF93D9",   // text roz mic, chenare subțiri, pictograme pe negru
        me: "#FFA0D1",          // punctul „Tu”, conul de direcție, cercul de precizie: cel mai deschis, se vede pe harta închisă
        onPrimary: "#000000",   // negru pe primary: 11,20:1 (alb ar face 1,87:1)
        pressed: "#E06AB8",     // butonul principal cât e apăsat
        prefersDark: true       // Nibiru e o aplicație neagră: rădăcina cere aspectul închis
    )

    /// Beach, Please!, așa cum e site-ul festivalului: fundal negru, text alb și UN singur accent,
    /// verdele neon, folosit puțin ca la Nibiru (butonul principal, starea aleasă, o etichetă mică,
    /// o cifră cheie). Sursă: variabilele din foile de stil de pe beach-please.ro, citite la 13 dec 2026
    /// (`--bp-green` #0f0 = #00FF00, hover #3dff3d, #56ff50; fundaluri #000, #050505, #0e0f0e;
    /// `--bp-gold` #ffc94d; font de afișare „gravity”, text Montserrat). Fără siglă în depozit.
    static let beachPlease = BrandTheme(
        name: "Beach Please",
        primary: "#00FF00",     // umplutura butonului principal; negru pe el
        highlight: "#56FF50",   // text verde mic, chenare subțiri, pictograme pe negru
        me: "#00FF00",          // punctul „Tu”, conul de direcție, cercul de precizie
        onPrimary: "#000000",   // negru pe primary: 15,30:1 (alb ar face 1,37:1)
        pressed: "#00CC00",     // butonul principal cât e apăsat
        prefersDark: true,      // și Beach, Please! e o aplicație neagră
        warm: "#FFC94D",        // `--bp-gold`
        festival: .beachPlease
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
    /// The SOLID fill of the one main button of a screen, the selected segment, the active
    /// round button on a map. Not a colour for text: use `accent` for that.
    let primary: Color
    /// The colour of a label or glyph drawn ON `primary` (a solid capsule, a round button): white
    /// or near-black, whichever reaches 4.5:1 on it. Never put another colour on `primary`.
    let onPrimary: Color
    /// A softer variant of the brand colour. On a black app (Nibiru) it is the pink for small text,
    /// thin borders and glyphs (`accent`). Never behind a label.
    let highlight: Color
    /// My own dot, heading cone and accuracy circle on the maps.
    let me: Color
    /// The fill of the main button while it is pressed.
    let pressed: Color
    /// `true` for a theme that is a black app (Nibiru): the root asks for the dark appearance.
    /// The other themes follow the system.
    let prefersDark: Bool
    /// The rare second accent (warm yellow): one card of Wrapped, the middle of the crowd ramp,
    /// the "schedule changed" mark. Never a fill behind a label.
    let warm: Color
    /// The festival name and hashtag the shell and the Wrapped share band print with this theme.
    let festival: FestivalBrand

    /// The colour of TEXT and GLYPHS in the brand colour: links, selected labels, toolbar icons.
    /// On a black app it is `highlight` (10:1 on black); on a light app it is `primary`.
    var accent: Color { prefersDark ? highlight : primary }

    /// `ColorScheme` the root forces, or `nil` to follow the system.
    var preferredColorScheme: ColorScheme? { prefersDark ? .dark : nil }

    init(
        name: String, primary: String, highlight: String, me: String, onPrimary: String,
        pressed: String? = nil, prefersDark: Bool = false, warm: String = "#FFD268",
        festival: FestivalBrand = .nibiru
    ) {
        self.festival = festival
        self.warm = Self.color(hex: warm)
        self.name = name
        self.pressed = Self.color(hex: pressed ?? primary)
        self.prefersDark = prefersDark
        self.primary = Self.color(hex: primary)
        self.onPrimary = Self.color(hex: onPrimary)
        self.highlight = Self.color(hex: highlight)
        self.me = Self.color(hex: me)
    }

    /// "#RRGGBB" or "#RRGGBBAA" (the "#" is optional). Anything else gives grey, so a
    /// typo shows as a wrong colour instead of a crash.
    static func color(hex: String) -> Color {
        var digits = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if digits.hasPrefix("#") { digits.removeFirst() }
        guard digits.count == 6 || digits.count == 8,
              let value = UInt64(digits, radix: 16) else { return .gray }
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
