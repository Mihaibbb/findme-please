import FriendFinderKit
import SwiftUI

struct RootView: View {
    let model: AppModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if model.status.displayName.isEmpty {
                NameScreen(model: model)
            } else if model.status.group == nil && !model.permissionsCompleted {
                PermissionsScreen(model: model, finishTitle: Strings.permNext, onFinish: {})
            } else if model.status.group == nil {
                PairingScreen(model: model)
            } else {
                MainTabs(model: model)
            }
        }
        // The owner asked for a heavier look: every text that sets no weight of its own is
        // medium, and the buttons are bold (see Glass.swift).
        .fontWeight(.medium)
        .overlay(alignment: .top) {
            VStack(spacing: 8) {
                // Right under the status bar, over the map's controls, like a system banner.
                topBanner
                // At the top, so it does not cover the friends panel at the bottom of the map.
                noticeToast
            }
            .padding(.horizontal, 8)
            .padding(.top, 4)
        }
        .animation(.default, value: model.pings.banner)
        .animation(.default, value: model.seeks.banner)
        .animation(.default, value: model.notice)
        .sheet(isPresented: Binding(
            get: { model.shownQR != nil },
            set: { if !$0 { model.shownQR = nil } }
        )) {
            QRScreen(model: model)
        }
        .sheet(isPresented: Binding(
            get: { model.showsNearbyPairing },
            set: { model.showsNearbyPairing = $0 }
        )) {
            NearbyPairingSheet(model: model)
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
            if phase == .active { model.appBecameActive() }
        }
        // Drop Sync: countdown and light overlay, DJ screen (Sources/DropSync).
        .dropSync(finder: model.finder)
    }

    /// One banner at a time for "someone is looking for you". A search and a "Vino la mine"
    /// from the same friend are one event for the person: the search's banner stands for both.
    @ViewBuilder
    private var topBanner: some View {
        if let seek = model.seeks.banner {
            banner(friend: seek.friend, name: seek.name, title: Strings.seekIncomingTitle(name: seek.name)) {
                dismissPing(from: seek.friend)
                model.seeks.show(seek.friend)
            } onDismiss: {
                dismissPing(from: seek.friend)
                model.seeks.acknowledge(seek.friend)
            }
        } else if let ping = model.pings.banner {
            banner(friend: ping.friend, name: ping.name, title: Strings.pingBannerTitle(name: ping.name)) {
                model.pings.dismissBanner()
                model.openCompass(ping.friend)
            } onDismiss: {
                model.pings.dismissBanner()
            }
        }
    }

    private func banner(
        friend: FriendID, name: String, title: String,
        onTap: @escaping () -> Void, onDismiss: @escaping () -> Void
    ) -> some View {
        let place = FriendPlaces.make(friends: model.friends, me: model.me).first { $0.id == friend }
        return TopBannerView(
            initials: place?.initials ?? String(name.prefix(1)).uppercased(),
            color: place?.color ?? .indigo,
            title: title, subtitle: Strings.bannerTapHint, onTap: onTap, onDismiss: onDismiss
        )
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    private func dismissPing(from friend: FriendID) {
        if model.pings.banner?.friend == friend { model.pings.dismissBanner() }
    }

    @ViewBuilder
    private var noticeToast: some View {
        if let notice = model.notice {
            Text(notice)
                .font(.headline)
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .background(.regularMaterial, in: Capsule())
                .shadow(radius: 6, y: 2)
                .padding(.top, 52)
                .transition(.move(edge: .top).combined(with: .opacity))
                .accessibilityAddTraits(.updatesFrequently)
        }
    }
}

#Preview("Fără nume") {
    RootView(model: AppModel(finder: DemoFriendFinder()))
}

#Preview("Permisiuni") {
    RootView(model: AppModel(finder: DemoFriendFinder(name: "Mihai"), defaults: UserDefaults(suiteName: "preview-fresh") ?? .standard))
}

#Preview("În grup") {
    RootView(model: AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true, scene: .downtown) {
        $0.internetReachable = true
    }))
}
