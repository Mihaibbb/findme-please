import SwiftUI

@main
struct FriendFinderDemoApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup {
            RootView(model: delegate.model)
                .tint(BrandTheme.active.primary)
        }
    }
}
