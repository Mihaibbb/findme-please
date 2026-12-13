import FriendFinderKit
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
        DemoFeatureLaunch.prepare(model)
        ProgrammeDemoLaunch.prepare(model)
        OfferDemoLaunch.prepare(model)
        ProgrammeSelfCheck.runIfRequested()
        #endif
        // The tab bar's labels are drawn by UIKit and do not follow SwiftUI's font weight.
        let tabFont = UIFont.systemFont(ofSize: 11, weight: .semibold)
        UITabBarItem.appearance().setTitleTextAttributes([.font: tabFont], for: .normal)
        UITabBarItem.appearance().setTitleTextAttributes([.font: tabFont], for: .selected)
        // The root `.tint` is the brand colour; a switch keeps the system's green, so it reads as
        // a switch in any theme (DECISIONS 83).
        UISwitch.appearance().onTintColor = .systemGreen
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
/// - `-FFDemoSelectPlace <n>`: selects the n-th place (0 is the busiest).
/// - `-FFDemoPanel expanded`: opens the panel's whole list.
/// - `-FFDemoSegment places`: shows the "Locuri" list in the panel.
/// - `-FFDemoOffline YES`: the internet works at launch and is lost 2 s later, so the app moves
///   to the radar by itself and explains why.
/// - `-FFDemoConsent YES`: shows the crowd consent card, as on the first visit; without it the
///   card counts as already shown.
/// - `-FFDemoBanner urgent|info`: an announcement of that kind arrives 2 s after launch.
/// - `-FFDemoAnnouncements YES`: opens the announcements tab.
/// - `-FFDemoTab map|friends|announcements|profile`: opens that tab.
/// - `-FFDemoOrganizer YES`: organizer mode is unlocked at launch, as after the Profil switch.
/// - `-FFDemoProfileScroll bottom`: the Profil page scrolls to its last row.
/// - `-FFDemoNeverOnline YES`: the internet is never reported, as on a phone started with none; the
///   app starts on the map and goes to the radar after 30 s.
/// - `-FFDemoNoVenue YES`: no backend: no crowd layer, places or announcements.
/// - `-FFDemoHeading none`: the phone gives no heading, as with an uncalibrated compass. Without it
///   the demo heading is the phone's real compass, or a fixed direction where there is none
///   (the simulator); it never turns by itself.
/// - `-FFDemoHeadingUp YES`: the map starts in heading-up mode (with `-FFDemoData YES`).
/// - `-FFDemoNear YES`: Ana stands 6 m away, inside the GPS limit.
/// - `-FFDemoCompass <n>`: opens the compass toward the n-th friend of the panel.
/// - `-FFDemoCompassPlace <n>`: opens the compass toward the n-th place.
/// - `-FFDemoGroupCode YES`: shows the group code at launch, as right after creating a group, and
///   closes it 5 s later, as the person would; the consent card must wait for it.
/// - `-FFDemoQR scan|code`: opens the QR screen on that half and leaves it open.
/// - `-FFDemoNoGroup YES`: the demo phone is named but in no group, as before pairing.
/// - `-FFDemoPair inviter|joiner`: opens "Adaugă prin apropiere" or "Intră prin apropiere" 1 s after
///   launch, with an invented phone called Ana held near after 2 s.
/// - `-FFDemoPairFail mismatch|timeout|crowded|rejected`: how that ends: Ana sees another code, no
///   one confirms (60 s), a third phone is near, this person says the codes differ. Without it, both
///   confirm.
/// - `-FFDemoPairConfirm <s>`: this person taps "E același cod" that many seconds after the code appears.
struct DemoLaunch {
    var view: MapViewKind?
    var selectIndex: Int?
    var selectPlaceIndex: Int?
    var panelExpanded = false
    var placesSegment = false
    var offline = false
    var consent = false
    var banner: AnnouncementKind?
    var announcements = false
    var tab: AppTab?
    var organizer = false
    var noVenue = false
    var neverOnline = false
    var hasHeading = true
    var friendIsNear = false
    var compassIndex: Int?
    var compassPlaceIndex: Int?
    var showsGroupCode = false
    var qrMode: QRMode?
    var noGroup = false
    var pairRole: PairingRole?
    var pairEnding = PairingRehearsal.Ending.success
    var pairConfirmAfter: Double?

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
        if defaults.object(forKey: "FFDemoSelectPlace") != nil {
            launch.selectPlaceIndex = defaults.integer(forKey: "FFDemoSelectPlace")
        }
        launch.panelExpanded = defaults.string(forKey: "FFDemoPanel") == "expanded"
        launch.placesSegment = defaults.string(forKey: "FFDemoSegment") == "places"
        launch.offline = defaults.bool(forKey: "FFDemoOffline")
        launch.consent = defaults.bool(forKey: "FFDemoConsent")
        switch defaults.string(forKey: "FFDemoBanner") {
        case "urgent": launch.banner = .urgent
        case "info": launch.banner = .information
        default: break
        }
        launch.announcements = defaults.bool(forKey: "FFDemoAnnouncements")
        launch.organizer = defaults.bool(forKey: "FFDemoOrganizer")
        switch defaults.string(forKey: "FFDemoTab") {
        case "map": launch.tab = .map
        case "friends": launch.tab = .friends
        case "announcements": launch.tab = .announcements
        case "profile": launch.tab = .profile
        default: break
        }
        launch.noVenue = defaults.bool(forKey: "FFDemoNoVenue")
        launch.neverOnline = defaults.bool(forKey: "FFDemoNeverOnline")
        launch.hasHeading = defaults.string(forKey: "FFDemoHeading") != "none"
        launch.friendIsNear = defaults.bool(forKey: "FFDemoNear")
        if defaults.object(forKey: "FFDemoCompass") != nil {
            launch.compassIndex = defaults.integer(forKey: "FFDemoCompass")
        }
        if defaults.object(forKey: "FFDemoCompassPlace") != nil {
            launch.compassPlaceIndex = defaults.integer(forKey: "FFDemoCompassPlace")
        }
        launch.showsGroupCode = defaults.bool(forKey: "FFDemoGroupCode")
        switch defaults.string(forKey: "FFDemoQR") {
        case "scan": launch.qrMode = .scan
        case "code": launch.qrMode = .myCode
        default: break
        }
        launch.noGroup = defaults.bool(forKey: "FFDemoNoGroup")
        switch defaults.string(forKey: "FFDemoPair") {
        case "inviter": launch.pairRole = .inviter
        case "joiner": launch.pairRole = .joiner
        default: break
        }
        switch defaults.string(forKey: "FFDemoPairFail") {
        case "mismatch": launch.pairEnding = .codesDiffer
        case "timeout": launch.pairEnding = .nobodyConfirms
        case "crowded": launch.pairEnding = .severalPhones
        case "rejected": launch.pairEnding = .thisPersonRejects
        default: break
        }
        if defaults.object(forKey: "FFDemoPairConfirm") != nil {
            launch.pairConfirmAfter = defaults.double(forKey: "FFDemoPairConfirm")
        }
        return launch
    }

    @MainActor
    func makeModel() -> AppModel {
        // A separate settings domain, so the demo never touches the real app's choices.
        let defaults = UserDefaults(suiteName: "ff.demo") ?? .standard
        // The permissions screen and the notification prompt would cover the screenshots.
        defaults.set(true, forKey: "ff.permissionsCompleted")
        defaults.set(!consent, forKey: "ff.crowdConsentAsked")
        let noVenue = noVenue
        let neverOnline = neverOnline
        let inGroup = !noGroup
        // The third canned announcement would put a banner on every screenshot after 20 s.
        let finder = DemoFriendFinder(
            name: "Mihai", inGroup: inGroup, scene: .downtown,
            hasHeading: hasHeading, friendIsNear: friendIsNear, announcesAfter: nil,
            pairingEnding: pairEnding
        ) {
            $0.internetReachable = !neverOnline
            $0.location = .always
            $0.nearbyPhoneCount = 14
            if noVenue {
                $0.crowdAvailable = false
                $0.venueAvailable = false
                $0.announcementsAvailable = false
            }
        }
        return AppModel(finder: finder, defaults: defaults)
    }

    /// Applies the view, panel, selection and the timed events. The selection waits for the
    /// first friends, places and position.
    @MainActor
    func prepare(_ model: AppModel) {
        model.chosenView = view
        model.panelExpanded = panelExpanded
        if placesSegment { model.panelSegment = .places }
        let demo = model.finder as? DemoFriendFinder
        if offline {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                demo?.setInternetReachable(false)
            }
        }
        if let banner {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                demo?.announceNow(kind: banner)
            }
        }
        if announcements {
            Task { @MainActor [weak model] in
                try? await Task.sleep(for: .seconds(1))
                model?.selectedTab = .announcements
            }
        }
        if let tab {
            model.selectedTab = tab
        }
        if organizer {
            _ = model.finder.unlockOrganizer(code: DemoFriendFinder.organizerCode)
        }
        if showsGroupCode {
            // Set before the first status arrives, as `createGroup()` does.
            model.shownQR = .myCode
            Task { @MainActor [weak model] in
                try? await Task.sleep(for: .seconds(5))
                model?.shownQR = nil
            }
        }
        if let qrMode { model.shownQR = qrMode }
        if let pairRole {
            let confirmAfter = pairConfirmAfter
            Task { @MainActor [weak model] in
                for _ in 0..<50 {
                    guard let model else { return }
                    if model.status.pairingAvailable { break }
                    try? await Task.sleep(for: .milliseconds(100))
                }
                try? await Task.sleep(for: .seconds(1))
                model?.openNearbyPairing(pairRole)
                // The tap of "E același cod", for screenshots: a while after the code shows.
                guard let confirmAfter else { return }
                var shownAt: Date?
                while let model, model.showsNearbyPairing {
                    if model.nearby.step == .code {
                        shownAt = shownAt ?? Date()
                        if let shownAt, Date().timeIntervalSince(shownAt) >= confirmAfter {
                            model.nearby.confirmCode()
                            return
                        }
                    }
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
        }
        if compassIndex != nil || compassPlaceIndex != nil {
            let compassIndex = compassIndex, compassPlaceIndex = compassPlaceIndex
            Task { @MainActor [weak model] in
                for _ in 0..<50 {
                    guard let model else { return }
                    if !model.friends.isEmpty, model.me.coordinate != nil, model.status.group != nil,
                       compassPlaceIndex == nil || !model.venue.places.isEmpty {
                        if let compassIndex {
                            let places = FriendPlaces.make(friends: model.friends, me: model.me)
                            if places.indices.contains(compassIndex) { model.openCompass(places[compassIndex].id) }
                        } else if let compassPlaceIndex, model.venue.places.indices.contains(compassPlaceIndex) {
                            model.openPlaceCompass(model.venue.places[compassPlaceIndex].id)
                        }
                        return
                    }
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
        }
        guard selectIndex != nil || selectPlaceIndex != nil else { return }
        Task { @MainActor [weak model] in
            for _ in 0..<50 {
                guard let model else { return }
                if !model.friends.isEmpty, model.me.coordinate != nil, selectPlaceIndex == nil || !model.venue.places.isEmpty {
                    // A moment for the map to lay out, as when a person taps.
                    try? await Task.sleep(for: .seconds(1.5))
                    if let selectIndex {
                        let places = FriendPlaces.make(friends: model.friends, me: model.me)
                        if places.indices.contains(selectIndex) { model.select(.friend(places[selectIndex].id)) }
                    } else if let selectPlaceIndex, model.venue.places.indices.contains(selectPlaceIndex) {
                        model.select(.place(model.venue.places[selectPlaceIndex].id))
                    }
                    return
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }
}
#endif
