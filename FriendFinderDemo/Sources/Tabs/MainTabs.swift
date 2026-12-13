import SwiftUI

/// The app once the person is in a group: four tabs at the bottom, in reach of the thumb.
/// "Hartă" is the Find My-style map, "Prieteni" the group, "Anunțuri" the organizer's notices and
/// "Profil" the settings. The tab bar is the system's: from iOS 26 it is glass without any code
/// of ours.
///
/// The sheets that any tab can ask for (diagnostics, the organizer's screens, the crowd consent
/// card) are presented here, above the tabs, so they open whichever tab is in front.
struct MainTabs: View {
    @Bindable var model: AppModel

    private var unread: Int {
        model.status.announcementsAvailable ? model.announcements.unreadCount : 0
    }

    var body: some View {
        TabView(selection: $model.selectedTab) {
            MapScreen(model: model)
                .tabItem { Label(Strings.tabMap.uppercased(), systemImage: "map") }
                .tag(AppTab.map)
            FriendsTab(model: model)
                .tabItem { Label(Strings.tabFriends.uppercased(), systemImage: "person.2") }
                .tag(AppTab.friends)
            if model.status.announcementsAvailable {
                AnnouncementsScreen(model: model, isActive: model.selectedTab == .announcements)
                    .tabItem { Label(Strings.tabAnnouncements.uppercased(), systemImage: "megaphone") }
                    .badge(unread)
                    .tag(AppTab.announcements)
            }
            ProfileScreen(model: model)
                .tabItem { Label(Strings.tabProfile.uppercased(), systemImage: "person.crop.circle") }
                .tag(AppTab.profile)
        }
        .environment(\.myPositionNote, model.myPositionNote)
        .diagnosticsSheet(model)
        .venue3DCover(model: model)
        .sheet(isPresented: $model.showsOrganizer) {
            OrganizerEntryView(finder: model.finder)
        }
        .sheet(isPresented: $model.showsOrganizerComposer) {
            OrganizerComposerSheet(finder: model.finder)
        }
        .crowdConsentSheet(model)
        // Only once the FindMe tab is in front: the host's home screen opens with no system box.
        .task(id: model.isHostShowingFindMe) { await model.requestNotificationsIfNeeded() }
        .onChange(of: model.isAnnouncementBannerInFront, initial: true) { _, inFront in
            model.pings.setAnnouncementBannerInFront(inFront)
        }
        .onChange(of: model.status.announcementsAvailable) { _, available in
            // The tab goes away with the key; do not stay on it.
            if !available, model.selectedTab == .announcements { model.selectedTab = .map }
        }
        .onDisappear { model.pings.setAnnouncementBannerInFront(false) }
    }
}

#Preview("Cu grup") {
    MainTabs(model: AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true, scene: .downtown) {
        $0.internetReachable = true
        $0.nearbyPhoneCount = 14
    }))
}
