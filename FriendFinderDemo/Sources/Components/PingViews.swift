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
            .buttonStyle(.ffProminent)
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

#Preview("Buton") {
    VStack(spacing: 32) {
        PingButton(friendName: "Ana", myName: "Mihai", isSent: false, showsExplanation: true) {}
        PingButton(friendName: "Ana", myName: "Mihai", isSent: true, showsExplanation: false) {}
    }
    .padding()
}
