import SwiftUI

struct RootView: View {
    let model: AppModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if model.status.displayName.isEmpty {
                NameScreen(model: model)
            } else if model.status.group == nil {
                PairingScreen(model: model)
            } else {
                FriendsScreen(model: model)
            }
        }
        .sheet(isPresented: Binding(
            get: { model.shownInvitePayload != nil },
            set: { if !$0 { model.shownInvitePayload = nil } }
        )) {
            GroupCodeSheet(payload: model.shownInvitePayload ?? "") {
                model.shownInvitePayload = nil
            }
        }
        .alert(
            Strings.startFailed,
            isPresented: Binding(
                get: { model.startFailure != nil },
                set: { if !$0 { model.startFailure = nil } }
            )
        ) {
            if model.startFailure == .permission {
                Button(Strings.openSettings) { SystemSettings.open() }
            }
            Button(Strings.done, role: .cancel) {}
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.retryStartIfNeeded() }
        }
    }
}

#Preview("Fără nume") {
    RootView(model: AppModel(finder: DemoFriendFinder()))
}

#Preview("În grup") {
    RootView(model: AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true)))
}
