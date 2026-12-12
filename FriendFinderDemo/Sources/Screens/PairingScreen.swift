import SwiftUI

struct PairingScreen: View {
    let model: AppModel

    var body: some View {
        NavigationStack {
            content
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        DiagnosticsButton(model: model)
                    }
                }
        }
    }

    private var content: some View {
        VStack(spacing: 20) {
            Spacer()
            Text(Strings.pairingGreeting(model.status.displayName)).font(.title2)
            Text(Strings.pairingTitle).font(.largeTitle.bold()).multilineTextAlignment(.center)
            if let message = model.errorMessage {
                Text(message).foregroundStyle(.red).multilineTextAlignment(.center)
            }
            Button(Strings.createGroup) {
                model.errorMessage = nil
                model.createGroup()
            }
            .buttonStyle(.ffProminent)
            Button(Strings.scanCode) {
                model.errorMessage = nil
                model.shownQR = .scan
            }
            .buttonStyle(.ffGlass)
            if model.status.pairingAvailable {
                Button(Strings.nearbyJoin) {
                    model.errorMessage = nil
                    model.openNearbyPairing(.joiner)
                }
                .buttonStyle(.ffGlass)
                .accessibilityHint(Strings.nearbyJoinHint)
            }
            Text(Strings.pairingHelp)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Spacer()
        }
        .controlSize(.large)
        .padding()
    }
}

#Preview {
    PairingScreen(model: AppModel(finder: DemoFriendFinder(name: "Mihai")))
}
