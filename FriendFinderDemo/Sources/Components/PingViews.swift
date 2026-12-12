import FriendFinderKit
import SwiftUI

/// "Vino la mine": the compass screen's prominent button. Shows "Trimis" and stays disabled while
/// the cooldown runs. The first time, a line says what the friend will see.
struct PingButton: View {
    let friendName: String?
    let myName: String
    let isSent: Bool
    let showsExplanation: Bool
    let action: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            Button(action: action) {
                Label(
                    isSent ? Strings.pingSent : Strings.pingButton,
                    systemImage: isSent ? "checkmark" : "hand.wave.fill"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(isSent)
            if showsExplanation {
                Text(Strings.pingExplanation(friendName: friendName, myName: myName))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
    }
}

/// The banner for a ping that arrives while the app is open.
struct PingBannerView: View {
    let banner: PingBanner
    let onShow: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                Text(Strings.pingBannerTitle(name: banner.name))
                    .font(.headline)
                Button(Strings.pingShowMe, action: onShow)
                    .buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onDismiss) {
                Image(systemName: "xmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Strings.dismiss)
        }
        .padding(.leading)
        .padding(.vertical, 4)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .shadow(radius: 8, y: 2)
        // A swipe up sweeps the banner away, the way system banners go.
        .gesture(
            DragGesture(minimumDistance: 12).onEnded { value in
                if value.translation.height < -20 { onDismiss() }
            }
        )
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape, onDismiss)
    }
}

#Preview("Pingul a sosit") {
    PingBannerView(banner: PingBanner(friend: FriendID(rawValue: 0xA1), name: "Ana"), onShow: {}, onDismiss: {})
        .padding()
}

#Preview("Buton") {
    VStack(spacing: 32) {
        PingButton(friendName: "Ana", myName: "Mihai", isSent: false, showsExplanation: true) {}
        PingButton(friendName: "Ana", myName: "Mihai", isSent: true, showsExplanation: false) {}
    }
    .padding()
}
