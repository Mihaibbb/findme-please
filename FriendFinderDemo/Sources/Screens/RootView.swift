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
        .overlay(alignment: .top) {
            VStack(spacing: 8) {
                pingBanner
                SeekBannerSlot(model: model)
                // At the top, so it does not cover the friends panel at the bottom of the map.
                noticeToast
            }
        }
        .animation(.default, value: model.pings.banner)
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
    }

    @ViewBuilder
    private var pingBanner: some View {
        if let banner = model.pings.banner {
            PingBannerView(
                banner: banner,
                onShow: { model.openCompass(banner.friend) },
                onDismiss: { model.pings.dismissBanner() }
            )
            .padding(.horizontal)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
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
