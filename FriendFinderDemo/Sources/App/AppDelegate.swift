import UIKit

/// Creates the engine synchronously at launch, so Bluetooth and location state restoration
/// finds it right after a background relaunch.
final class AppDelegate: NSObject, UIApplicationDelegate {
    /// Built in the delegate's initializer, which UIKit runs before `didFinishLaunching`
    /// and before SwiftUI evaluates the first scene.
    @MainActor let model = AppDelegate.makeModel()

    @MainActor
    private static func makeModel() -> AppModel {
        #if DEBUG
        if let demo = DemoLaunch.fromArguments() { return demo.makeModel() }
        #endif
        return AppModel(finder: Composition.makeFriendFinder())
    }

    @MainActor
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        #if DEBUG
        AutomationHooks.install(finder: model.finder)
        DemoLaunch.fromArguments()?.prepare(model)
        #endif
        model.resumeIfInGroup()
        return true
    }
}

#if DEBUG
/// DEBUG only: runs the app on `DemoFriendFinder` for screenshots, chosen by launch arguments.
///
/// - `-FFDemoData YES`: demo data, already named and in a group with friends; no real radio,
///   location or network is used, and the real app's settings are left alone.
/// - `-FFDemoView map|radar`: preselects the view, as if the person had touched the switch.
/// - `-FFDemoSelect <n>`: selects the n-th friend of the panel (0 is the nearest).
/// - `-FFDemoPanel expanded`: opens the friends list.
/// - `-FFDemoOffline YES`: reports no internet, so the app picks the radar by itself.
struct DemoLaunch {
    var view: MapViewKind?
    var selectIndex: Int?
    var panelExpanded = false
    var offline = false

    static func fromArguments(_ defaults: UserDefaults = .standard) -> DemoLaunch? {
        guard defaults.bool(forKey: "FFDemoData") else { return nil }
        var launch = DemoLaunch()
        switch defaults.string(forKey: "FFDemoView") {
        case "map": launch.view = .map
        case "radar": launch.view = .radar
        default: break
        }
        if defaults.object(forKey: "FFDemoSelect") != nil {
            launch.selectIndex = defaults.integer(forKey: "FFDemoSelect")
        }
        launch.panelExpanded = defaults.string(forKey: "FFDemoPanel") == "expanded"
        launch.offline = defaults.bool(forKey: "FFDemoOffline")
        return launch
    }

    @MainActor
    func makeModel() -> AppModel {
        // A separate settings domain, so the demo never touches the real app's choices.
        let defaults = UserDefaults(suiteName: "ff.demo") ?? .standard
        // The permissions screen and the notification prompt would cover the screenshots.
        defaults.set(true, forKey: "ff.permissionsCompleted")
        let finder = DemoFriendFinder(name: "Mihai", inGroup: true, scene: .downtown) {
            $0.internetReachable = !offline
            $0.location = .always
        }
        return AppModel(finder: finder, defaults: defaults)
    }

    /// Applies the view, panel and selection. The selection waits for the first friends and position.
    @MainActor
    func prepare(_ model: AppModel) {
        model.chosenView = view
        model.friendsPanelExpanded = panelExpanded
        guard let selectIndex else { return }
        Task { @MainActor [weak model] in
            for _ in 0..<50 {
                guard let model else { return }
                if !model.friends.isEmpty, model.me.coordinate != nil {
                    let places = FriendPlaces.make(friends: model.friends, me: model.me)
                    if places.indices.contains(selectIndex) { model.selectedFriend = places[selectIndex].id }
                    return
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }
}
#endif
