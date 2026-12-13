import SwiftUI
import UIKit

/// Named slots for the artwork the owner will supply. Each slot looks up an image with its name
/// in the asset catalog; until the image exists a neutral placeholder is drawn. To fill a slot,
/// add an image set with exactly that name to `Assets.xcassets`; no code changes.
enum ShellSlot {
    /// The Nibiru logo (a template or full-colour image set), used on the home banner and the ticket.
    static let logo = "NibiruLogo"
    /// The banner photo at the top of the home screen.
    static let homeHero = "NibiruHomeHero"
    /// The photo at the top of the ticket.
    static let ticketHero = "NibiruTicketHero"
    /// Photos of the news items, by position in `ShellMock.news`.
    static func news(_ index: Int) -> String { "NibiruNews\(index + 1)" }
}

/// The Nibiru wordmark: the logo image when the slot is filled, text and a symbol until then.
struct ShellLogo: View {
    var height: CGFloat = 28

    var body: some View {
        if UIImage(named: ShellSlot.logo) != nil {
            Image(ShellSlot.logo)
                .resizable()
                .scaledToFit()
                .frame(height: height)
                .accessibilityLabel(ShellStrings.festivalName)
        } else {
            HStack(spacing: 6) {
                Image(systemName: "sun.haze.fill")
                    .symbolRenderingMode(.hierarchical)
                Text(ShellStrings.wordmark)
                    .tracking(3)
            }
            .font(.system(size: height * 0.62, weight: .heavy, design: .rounded))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(ShellStrings.festivalName)
        }
    }
}

/// A photo slot: the image when it exists in the asset catalog, a neutral gradient with a symbol
/// until then. Fills the space it is given and is clipped by the caller.
struct ShellPhoto: View {
    let slot: String
    var symbol = "photo"

    var body: some View {
        if UIImage(named: slot) != nil {
            Image(slot)
                .resizable()
                .scaledToFill()
                .accessibilityHidden(true)
        } else {
            ZStack {
                ShellPalette.heroGradient
                Image(systemName: symbol)
                    .font(.system(size: 44, weight: .light))
                    .foregroundStyle(.white.opacity(0.22))
            }
            .accessibilityHidden(true)
        }
    }
}
