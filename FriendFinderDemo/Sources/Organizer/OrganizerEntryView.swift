import FriendFinderKit
import SwiftUI

/// The single entry to everything the organizer sees. The user screens present it from their
/// menu, in a sheet; nothing else in the app refers to organizer screens.
///
/// Locked, it asks for the organizer code (or says this build has no organizer key). Unlocked,
/// it shows three tabs: the dashboard, the places and the announcements. The streams it reads
/// run while it is on screen.
struct OrganizerEntryView: View {
    @State private var model: OrganizerModel
    #if DEBUG
    @State private var debugLaunch = OrganizerDebugLaunch.fromArguments()
    #endif

    init(finder: any FriendFinder) {
        _model = State(initialValue: OrganizerModel(finder: finder))
    }

    var body: some View {
        content
            .onAppear {
                model.start()
                #if DEBUG
                debugLaunch?.apply(to: model)
                OrganizerComposerSelfCheck.runIfRequested()
                #endif
            }
            .onDisappear { model.stop() }
    }

    @ViewBuilder
    private var content: some View {
        if !model.hasStatus {
            ProgressView()
        } else if model.isOrganizer && model.status.announcementsAvailable {
            tabs
        } else {
            OrganizerUnlockScreen(model: model)
        }
    }

    private var tabs: some View {
        TabView(selection: $model.tab) {
            OrganizerDashboardScreen(model: model, debugScroll: model.tab == .dashboard ? debugScroll : nil)
                .tabItem { Label(OrganizerStrings.tabDashboard, systemImage: "chart.bar.xaxis") }
                .tag(OrganizerTab.dashboard)
            OrganizerPlacesScreen(model: model)
                .tabItem { Label(OrganizerStrings.tabPlaces, systemImage: "mappin.and.ellipse") }
                .tag(OrganizerTab.places)
            OrganizerAnnouncementsScreen(model: model, debugScroll: model.tab == .announcements ? debugScroll : nil)
                .tabItem { Label(OrganizerStrings.tabAnnouncements, systemImage: "megaphone") }
                .tag(OrganizerTab.announcements)
        }
    }

    /// DEBUG screenshots: where a tab scrolls to once; always `nil` in release builds.
    private var debugScroll: String? {
        #if DEBUG
        debugLaunch?.scroll
        #else
        nil
        #endif
    }
}

#Preview("Organizator, blocat") {
    OrganizerEntryView(finder: DemoFriendFinder(name: "Mihai", inGroup: true, scene: .downtown))
}

#Preview("Organizator, deblocat") {
    OrganizerEntryView(finder: {
        let finder = DemoFriendFinder(name: "Mihai", inGroup: true, scene: .downtown)
        _ = finder.unlockOrganizer(code: DemoFriendFinder.organizerCode)
        return finder
    }())
}
