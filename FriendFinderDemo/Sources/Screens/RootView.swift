import SwiftUI

struct RootView: View {
    let model: AppModel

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
                get: { model.errorMessage == Strings.startFailed },
                set: { if !$0 { model.errorMessage = nil } }
            )
        ) {
            Button(Strings.done, role: .cancel) {}
        }
    }
}

#Preview("Fără nume") {
    RootView(model: AppModel(finder: DemoFriendFinder()))
}

#Preview("În grup") {
    RootView(model: AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true)))
}
