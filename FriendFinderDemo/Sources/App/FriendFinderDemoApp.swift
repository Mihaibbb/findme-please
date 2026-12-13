import SwiftUI

@main
struct FriendFinderDemoApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup {
            appRoot
                .tint(BrandTheme.active.primary)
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
