import SwiftUI

/// The colours of the shell, in one place. The brand colours of Nibiru come through `BrandTheme`
/// (another lane); when it lands, swap the values here for its values and nothing else changes.
/// Until then the shell is neutral: the app's accent colour and system backgrounds, plus a deep
/// sea gradient for the few hero surfaces.
enum ShellPalette {
    static let accent = Color.accentColor

    /// Hero surfaces (home banner, ticket header, cashless card): top and bottom of the gradient.
    static let heroTop = Color(red: 0.07, green: 0.18, blue: 0.42)
    static let heroBottom = Color(red: 0.02, green: 0.07, blue: 0.20)
    static var heroGradient: LinearGradient {
        LinearGradient(colors: [heroTop, heroBottom], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// Text on a hero surface: always light, whatever the system appearance.
    static let onHero = Color.white
    static let onHeroSecondary = Color.white.opacity(0.78)

    static let positive = Color.green
    static let negative = Color.red

    /// Backgrounds of the Wrapped cards: each card has its own pair, all dark so white text reads.
    static let wrapped: [(top: Color, bottom: Color)] = [
        (Color(red: 0.10, green: 0.12, blue: 0.40), Color(red: 0.03, green: 0.04, blue: 0.18)),
        (Color(red: 0.55, green: 0.12, blue: 0.40), Color(red: 0.18, green: 0.03, blue: 0.20)),
        (Color(red: 0.05, green: 0.40, blue: 0.45), Color(red: 0.02, green: 0.13, blue: 0.22)),
        (Color(red: 0.60, green: 0.25, blue: 0.05), Color(red: 0.20, green: 0.06, blue: 0.08)),
        (Color(red: 0.12, green: 0.38, blue: 0.20), Color(red: 0.03, green: 0.14, blue: 0.10)),
        (Color(red: 0.30, green: 0.14, blue: 0.55), Color(red: 0.08, green: 0.04, blue: 0.24)),
        (Color(red: 0.05, green: 0.30, blue: 0.60), Color(red: 0.02, green: 0.08, blue: 0.26)),
    ]
    /// The light accent of each Wrapped card, for bars and highlights.
    static let wrappedHighlight: [Color] = [
        Color(red: 0.55, green: 0.70, blue: 1.0), Color(red: 1.0, green: 0.55, blue: 0.80),
        Color(red: 0.45, green: 0.95, blue: 0.85), Color(red: 1.0, green: 0.78, blue: 0.40),
        Color(red: 0.60, green: 1.0, blue: 0.60), Color(red: 0.80, green: 0.65, blue: 1.0),
        Color(red: 0.55, green: 0.85, blue: 1.0),
    ]
}
