import SwiftUI

/// The colours of the shell, in one place. The look is the festival's own (nibiru.net): a black
/// ground, white type, cards in near-black greys with thin grey borders, and a soft light pink
/// used SPARINGLY (the one action of a screen, the selected state, a small label, one number).
/// The values come from `BrandTheme.active`; the greys are the site's own (#111, #1A1A1A, #303030).
enum ShellPalette {
    /// Pink for text, glyphs and thin lines on black (`BrandTheme.accent`, 10:1 on #000).
    static let accent = BrandTheme.active.accent
    /// Solid pink for the one filled element of a screen; the label on it is `onAccent` (black).
    static let accentFill = BrandTheme.active.primary
    static let onAccent = BrandTheme.active.onPrimary
    /// The site's rare second accent, warm yellow, for at most one Wrapped card.
    static let yellow = BrandTheme.active.warm

    /// The ground of every shell screen.
    static let ground = Color.black
    /// Cards: #1A1A1A, and #111111 for a card on a card.
    static let card = BrandTheme.color(hex: "#1A1A1A")
    static let cardLow = BrandTheme.color(hex: "#111111")
    /// The 1 pt border of a card.
    static let hairline = BrandTheme.color(hex: "#303030")

    /// Text on a card or on a photo: white, and white at 60 percent (the site's muted text).
    static let onHero = Color.white
    static let onHeroSecondary = Color.white.opacity(0.6)

    static let positive = Color.green
    static let negative = Color.red

    /// The accent of each Wrapped card. The cards are black with white type; each has ONE accent
    /// element in this colour: the pink, and on the second card (the places) the yellow for variety.
    static let wrappedHighlight: [Color] = [accent, yellow, accent, accent, accent, accent, accent]
}

extension View {
    /// A shell card: `ShellPalette.card` with a hairline of `ShellPalette.hairline`.
    func shellCard(radius: CGFloat = 20, fill: Color = ShellPalette.card) -> some View {
        background(fill, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(ShellPalette.hairline, lineWidth: 1)
            }
    }
}
