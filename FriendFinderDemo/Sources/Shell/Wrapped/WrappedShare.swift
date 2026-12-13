import SwiftUI
import UIKit

// What leaves the phone when the person shares a card, and the two small screens around it:
// the brand band every shared image carries, the caption that travels with it, and the sheet
// the presale button shows while the host has not configured an offer. The person decides to
// share; nothing here sends anything by itself.

/// The festival's brand as a footer band of every shared image, in the manner of a year recap:
/// the name in white display type, the hashtag in the pink, and a small "Find Me, Please!" mark
/// in white at 70 percent. Black with a hairline, no gradient. Type only, no logo. Drawn without
/// a material (it is rendered by `ImageRenderer`).
struct WrappedBrandBand: View {
    let brand: FestivalBrand
    let isDemo: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(brand.festivalName)
                .font(.system(size: 34, weight: .black, design: .rounded))
                .tracking(1)
                .lineLimit(1)
                .minimumScaleFactor(0.45)
                .foregroundStyle(ShellPalette.onHero)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(brand.hashtag)
                    .font(.system(size: 22, weight: .heavy, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .foregroundStyle(ShellPalette.accent)
                Spacer(minLength: 6)
                Label(ShellStrings.wrappedMark, systemImage: "mappin.and.ellipse")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .fixedSize()
                    .foregroundStyle(.white.opacity(0.7))
                    .layoutPriority(1)
            }
            Text(isDemo ? "\(ShellStrings.wrappedMockNote) · \(ShellStrings.wrappedPrivacyShort)" : ShellStrings.wrappedPrivacyShort)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.8))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ShellPalette.ground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(ShellPalette.hairline, lineWidth: 1))
    }
}

enum WrappedShare {
    /// The text that goes with the image: a line about the card and the hashtag, and, for the
    /// presale card, the offer's link when the host gave one. Instagram's story sheet drops the
    /// text and keeps the image (the hashtag is printed on the image for that reason); Messages,
    /// Notes, X and others keep both.
    static func caption(for card: WrappedCard, brand: FestivalBrand, presaleURL: URL?) -> String {
        var text = ShellStrings.wrappedCaption(card.kind, festival: brand.festivalName, hashtag: brand.hashtag)
        if card.kind == .presale, let presaleURL { text += "\n\(presaleURL.absoluteString)" }
        return text
    }
}

/// A rendered card and its caption, on the way to the share sheet.
struct SharedCardImage: Identifiable {
    let id = UUID()
    let image: UIImage
    let caption: String
}

/// The system share sheet for one image and its caption.
struct ActivityView: UIViewControllerRepresentable {
    let item: SharedCardImage

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [item.image, item.caption], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// The presale button when the host gave no URL: a sheet that says the offer comes from the
/// organizer, and that this one is a demo.
struct PresaleDemoSheet: View {
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: "ticket.fill")
                .font(.system(size: 40))
                .foregroundStyle(ShellPalette.onHero)
                .accessibilityHidden(true)
            Text(ShellStrings.wrappedPresaleSheetTitle)
                .font(.title2.bold())
                .fixedSize(horizontal: false, vertical: true)
            Text(ShellStrings.wrappedPresaleSheetText)
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
            Label(ShellStrings.wrappedPresaleSheetNote, systemImage: "info.circle")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Button(ShellStrings.wrappedClose, action: onClose)
                .buttonStyle(.ffProminent)
                .frame(maxWidth: .infinity)
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .presentationDetents([.medium])
    }
}
