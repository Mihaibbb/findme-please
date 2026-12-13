import SwiftUI

@main
struct FriendFinderDemoApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup {
            appRoot
                .tint(BrandTheme.active.accent)
                // Nibiru is a black app: dark whatever the phone's setting is (other themes: nil,
                // the system's choice). Sheets and covers presented from here inherit it.
                .preferredColorScheme(BrandTheme.active.preferredColorScheme)
        }
    }

    /// The demo is the Nibiru shell with FindMe as one tab (`Shell/`). In DEBUG, `-FFShell NO`
    /// starts directly in FindMe, as the demo did before the shell.
    @ViewBuilder
    private var appRoot: some View {
        #if DEBUG
        if ShellLaunch.enabledAtLaunch {
            ShellRoot(model: delegate.model)
        } else {
            RootView(model: delegate.model)
        }
        #else
        ShellRoot(model: delegate.model)
        #endif
    }
}
