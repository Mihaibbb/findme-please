import FriendFinderKit
import SwiftUI

/// The one banner at the top of the screen for "someone is looking for you", laid out like a
/// system notification: the friend's avatar, a title and one quiet line, a small close button.
/// Tap it to see where the friend is; swipe it up or close it to say you have seen it.
struct TopBannerView: View {
    let initials: String
    let color: Color
    let title: String
    let subtitle: String
    let onTap: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            AvatarDisc(initials: initials, color: color, isOld: false, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 30, height: 30)
                    .background(.quaternary, in: Circle())
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Strings.dismiss)
        }
        .padding(.leading, 14)
        .padding(.trailing, 4)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(.white.opacity(0.12))
        }
        .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .onTapGesture(perform: onTap)
        // A swipe up sweeps the banner away, the way system banners go.
        .gesture(
            DragGesture(minimumDistance: 12).onEnded { value in
                if value.translation.height < -20 { onDismiss() }
            }
        )
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.escape, onDismiss)
    }
}

extension Strings {
    /// Under "Ana te caută" in the banner.
    static let bannerTapHint = "Atinge ca să vezi unde e"
}

#Preview("Te caută") {
    TopBannerView(
        initials: "A", color: .purple, title: Strings.pingBannerTitle(name: "Ana"),
        subtitle: Strings.bannerTapHint, onTap: {}, onDismiss: {}
    )
    .padding(8)
}
