import SwiftUI
import UIKit

// What leaves the phone when the person shares a card, and the small screens around it:
// the caption that travels with the image (the image itself carries the festival's name and
// hashtag, see `WrappedCardView`), the system share sheet, and the sheet the presale button shows
// while the host has not configured an offer. The person decides to
// share; nothing here sends anything by itself.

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
