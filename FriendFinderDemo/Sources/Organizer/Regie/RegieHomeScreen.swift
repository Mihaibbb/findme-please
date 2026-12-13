import FriendFinderKit
import SwiftUI

/// The organizer's home: the Regie (the organizer's desktop tool, `Tools/regie`) on the phone.
/// A header (festival name, "date demo", the day), a bar of sections that scrolls sideways, the
/// section's page and, on LIVE, the playback bar pinned above the bottom edge. The numbers are the
/// desktop's, read through the copies in `Data/`.
struct RegieHomeScreen: View {
    @Bindable var model: OrganizerModel
    /// DEBUG screenshots: passed on to the old screens in UNELTE.
    var debugScroll: String?

    @StateObject private var store = RegieStore()
    @State private var section: RegiePhoneSection = .live
    @State private var tool: RegieTool?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            RegieHeader(store: store, section: section, close: { dismiss() })
            RegieSectionBar(section: $section)
            ScrollView {
                page(for: section)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 24)
                    .id(section)
            }
            .scrollIndicators(.hidden)
        }
        .background(ShellPalette.ground.ignoresSafeArea())
        .foregroundStyle(.white)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if section == .live, store.day != nil { RegiePlaybackBar(store: store) }
        }
        .regieAlerts(model: model, store: store) { tool = .announcements }
        .onChange(of: section) { _, new in if new != .live { store.pause() } }
        #if DEBUG
        .onAppear {
            // DEBUG screenshots: `-FFOrgSection live|map|places|groups|campaigns|announcements|tools`
            // (with `-FFDemoData YES`) opens that section.
            if UserDefaults.standard.bool(forKey: "FFDemoData"),
               let name = UserDefaults.standard.string(forKey: "FFOrgSection"),
               let wanted = RegiePhoneSection(rawValue: name) { section = wanted }
        }
        #endif
        .onChange(of: model.tab, initial: true) { _, new in
            // The old dashboard's link to the announcements, and the debug launch, still arrive here.
            switch new {
            case .dashboard: break
            case .places: tool = .places
            case .announcements: tool = .announcements
            }
            if new != .dashboard { model.tab = .dashboard }
        }
        .sheet(item: $tool) { tool in
            switch tool {
            case .dashboard: OrganizerDashboardScreen(model: model, debugScroll: debugScroll)
            case .places: OrganizerPlacesScreen(model: model)
            case .announcements: OrganizerAnnouncementsScreen(model: model, debugScroll: debugScroll)
            }
        }
    }

    @ViewBuilder
    private func page(for section: RegiePhoneSection) -> some View {
        switch section {
        case .live:
            data { dataset, day in RegieLiveSection(store: store, dataset: dataset, day: day) }
        case .map:
            RegieMapSection(finder: model.finder)
        case .places:
            data { dataset, day in
                RegiePlacesSection(store: store, dataset: dataset, day: day) { tool = .places }
            }
        case .groups:
            data { dataset, day in RegieGroupsSection(dataset: dataset, day: day) }
        case .campaigns:
            data { _, _ in RegieCampaignsSection(store: store) { tool = .announcements } }
        // INTEGRATOR: the pages "Trafic" and "Raport sponsor" (Sources/Organizer/Traffic/*) go here,
        // between CAMPANII and ANUNȚURI, as the matching `RegiePhoneSection` cases.
        case .announcements:
            RegieAnnouncementsSection(announcementCount: model.announcements.count) { tool = .announcements }
        case .tools:
            RegieToolsSection { tool = $0 }
        }
    }

    @ViewBuilder
    private func data<Content: View>(@ViewBuilder _ content: (AnalyticsDataset, DayData) -> Content) -> some View {
        if let dataset = store.dataset, let day = store.day {
            content(dataset, day)
        } else {
            RegieCard {
                Text(AnalyticsStrings.loadFailed(AnalyticsStrings.unreadable)).foregroundStyle(ShellPalette.onHeroSecondary)
            }
        }
    }
}
