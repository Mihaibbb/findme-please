import UIKit

/// Creates the engine synchronously at launch, so Bluetooth and location state restoration
/// finds it right after a background relaunch.
final class AppDelegate: NSObject, UIApplicationDelegate {
    /// Built in the delegate's initializer, which UIKit runs before `didFinishLaunching`
    /// and before SwiftUI evaluates the first scene.
    @MainActor let model = AppModel(finder: Composition.makeFriendFinder())

    @MainActor
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        #if DEBUG
        AutomationHooks.install(finder: model.finder)
        #endif
        model.resumeIfInGroup()
        return true
    }
}
