import FriendFinderKit
import SwiftUI

/// How each kind of announcement looks: its symbol and its colour.
enum AnnouncementStyle {
    static func symbol(_ kind: AnnouncementKind) -> String {
        switch kind {
        case .information: "info.circle.fill"
        case .scheduleChange: "calendar.badge.clock"
        case .weather: "cloud.rain.fill"
        case .urgent: "exclamationmark.triangle.fill"
        }
    }

    static func color(_ kind: AnnouncementKind) -> Color {
        switch kind {
        case .information: BrandTheme.active.accent
        case .scheduleChange: BrandTheme.active.warm
        case .weather: Color.primary.opacity(0.7)
        case .urgent: .red
        }
    }
}

/// The banner under the navigation bar for an announcement that arrives while the app is open.
/// An urgent one is red and stays until dismissed; the others go by themselves after 20 s.
struct AnnouncementBanner: View {
    let announcement: Announcement
    let onOpen: () -> Void
    let onDismiss: () -> Void

    private var isUrgent: Bool { announcement.kind == .urgent }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: AnnouncementStyle.symbol(announcement.kind))
                .font(.title2)
                .foregroundStyle(isUrgent ? .white : AnnouncementStyle.color(announcement.kind))
                .padding(.top, 2)
                .accessibilityHidden(true)
            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(Strings.announcementNotificationTitle(announcement.kind))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isUrgent ? Color.white.opacity(0.9) : .secondary)
                    Text(AnnouncementText.shown(announcement))
                        .font(.body)
                        .foregroundStyle(isUrgent ? .white : .primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .lineLimit(6)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(AnnouncementText.isProgrammeChange(announcement) ? Strings.programmeOpenHint : Strings.announcementOpenList)
            Button(action: onDismiss) {
                Image(systemName: "xmark.circle.fill")
                    .font(.title2)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(isUrgent ? .white : .secondary)
                    .frame(minWidth: 44, minHeight: 44, alignment: .topTrailing)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Strings.dismiss)
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 8)
        .background {
            if isUrgent {
                RoundedRectangle(cornerRadius: 16).fill(Color.red)
            } else {
                RoundedRectangle(cornerRadius: 16).fill(.regularMaterial)
            }
        }
        .shadow(color: .black.opacity(0.18), radius: 8, y: 2)
        .gesture(
            DragGesture(minimumDistance: 12).onEnded { value in
                if value.translation.height < -20 { onDismiss() }
            }
        )
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape, onDismiss)
    }
}

/// The Anunțuri tab: a switch at the top between the announcements list and the programme, then
/// the page chosen. One switch is the simplest thing for a festival-goer: the programme is one
/// kind of news, and it lives next to the rest of the news, with the same badge on the tab.
/// Opening either page counts what it shows as read: the list everything, the programme page
/// the programme changes.
struct AnnouncementsScreen: View {
    @Bindable var model: AppModel
    /// This tab is the one in front.
    let isActive: Bool

    private var center: AnnouncementCenter { model.announcements }

    var body: some View {
        NavigationStack {
            Group {
                switch model.announcementsPage {
                case .list: AnnouncementsList(model: model)
                case .programme: ProgrammePage(center: center)
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) { pageSwitch }
            .navigationTitle(model.announcementsPage == .list ? Strings.announcementsTitle : Strings.programmeTitle)
            .navigationBarTitleDisplayMode(.inline)
        }
        .onChange(of: isActive, initial: true) { markRead() }
        .onChange(of: model.announcementsPage) { markRead() }
        .onChange(of: center.list) { markRead() }
    }

    private func markRead() {
        guard isActive else { return }
        switch model.announcementsPage {
        case .list: center.markAllRead()
        case .programme: center.markProgrammeChangesRead()
        }
    }

    private var pageSwitch: some View {
        Picker(Strings.announcementsSwitchLabel, selection: $model.announcementsPage) {
            Text(Strings.announcementsSegmentList).tag(AnnouncementsPage.list)
            Text(Strings.announcementsSegmentProgramme).tag(AnnouncementsPage.programme)
        }
        .pickerStyle(.segmented)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }
}

/// The Oferte section on top, when there are offers, and the announcements valid now below it,
/// newest first. Each row keeps the announcement's id as identity and draws its own clock, so the
/// list is not rebuilt when time passes or the status changes, and a scroll position stays.
struct AnnouncementsList: View {
    let model: AppModel

    private var center: AnnouncementCenter { model.announcements }

    var body: some View {
        let plain = center.plainList
        if plain.isEmpty && model.offers.validOffers.isEmpty {
            ContentUnavailableView {
                Label(Strings.announcementsTitle, systemImage: "megaphone")
            } description: {
                Text(Strings.announcementsEmpty)
            }
        } else {
            List {
                if !model.offers.validOffers.isEmpty {
                    OffersSection(model: model)
                }
                if !plain.isEmpty {
                    if model.offers.validOffers.isEmpty {
                        rows(plain)
                    } else {
                        Section(Strings.announcementsTitle) { rows(plain) }
                    }
                }
            }
            .listStyle(.insetGrouped)
        }
    }

    private func rows(_ announcements: [Announcement]) -> some View {
        ForEach(announcements) { announcement in
            TimelineView(.periodic(from: .now, by: 30)) { timeline in
                AnnouncementRow(announcement: announcement, now: timeline.date)
            }
            .listRowBackground(announcement.kind == .urgent ? Color.red.opacity(0.14) : nil)
        }
    }
}

/// One announcement in the list: kind, text, how long ago, until when it holds.
struct AnnouncementRow: View {
    let announcement: Announcement
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label {
                Text(Strings.announcementKind(announcement.kind))
                    .font(.subheadline.weight(.semibold))
            } icon: {
                Image(systemName: AnnouncementStyle.symbol(announcement.kind))
            }
            .foregroundStyle(AnnouncementStyle.color(announcement.kind))
            Text(AnnouncementText.shown(announcement))
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
            Text("\(Strings.age(seconds: now.timeIntervalSince(announcement.issuedAt))) · \(Strings.announcementValidUntil(announcement.expiresAt))")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

private struct AnnouncementsPreview: View {
    @State private var model = AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true))

    var body: some View {
        AnnouncementsScreen(model: model, isActive: true)
    }
}

#Preview("Listă") {
    AnnouncementsPreview()
}

#Preview("Banner") {
    let now = Date()
    VStack(spacing: 16) {
        AnnouncementBanner(
            announcement: Announcement(
                id: 1, kind: .weather, text: "Ploaie puternică după ora 23:00. Corturile de lângă intrare rămân deschise.",
                issuedAt: now, expiresAt: now.addingTimeInterval(3600)
            ),
            onOpen: {}, onDismiss: {}
        )
        AnnouncementBanner(
            announcement: Announcement(
                id: 2, kind: .urgent, text: "Ieșiți prin intrarea de nord. Intrarea de sud e închisă.",
                issuedAt: now, expiresAt: now.addingTimeInterval(3600)
            ),
            onOpen: {}, onDismiss: {}
        )
    }
    .padding()
}
