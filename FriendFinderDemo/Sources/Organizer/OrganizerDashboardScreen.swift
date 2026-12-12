import Charts
import FriendFinderKit
import SwiftUI

/// Anonymous totals for the venue: numbers, never people. Refreshed every 30 s while visible
/// and on pull-to-refresh; when the server stops answering, the last values stay, greyed,
/// with their age.
struct OrganizerDashboardScreen: View {
    let model: OrganizerModel
    /// DEBUG screenshots: scroll to the busiest zones once.
    var scrollsToZones = false

    @State private var confirmsLock = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private static let zonesAnchor = "zones"
    static let refreshInterval: Duration = .seconds(30)

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    OrganizerNote(text: OrganizerStrings.dashboardRule, systemImage: "eye.slash")
                    if model.status.venueAvailable {
                        stateLine
                        if let stats = model.stats {
                            content(stats)
                                .opacity(isStale ? 0.45 : 1)
                                .saturation(isStale ? 0 : 1)
                        }
                    } else {
                        OrganizerNote(text: OrganizerStrings.noServer, systemImage: "server.rack", tint: .orange)
                    }
                    lockButton
                }
                .padding()
            }
            .task {
                guard scrollsToZones else { return }
                try? await Task.sleep(for: .seconds(1))
                proxy.scrollTo(Self.zonesAnchor, anchor: .top)
            }
            }
            .background(Color(.systemGroupedBackground))
            .refreshable { await model.refreshStats() }
            .navigationTitle(OrganizerStrings.tabDashboard)
            .toolbar { OrganizerCloseButton() }
            .task {
                while !Task.isCancelled {
                    await model.refreshStats()
                    try? await Task.sleep(for: Self.refreshInterval)
                }
            }
            .confirmationDialog(OrganizerStrings.lockConfirmTitle, isPresented: $confirmsLock, titleVisibility: .visible) {
                Button(OrganizerStrings.lock, role: .destructive) { model.lock() }
                Button(OrganizerStrings.cancel, role: .cancel) {}
            } message: {
                Text(OrganizerStrings.lockConfirmMessage)
            }
        }
    }

    private var isStale: Bool { model.statsError != nil }

    // MARK: State

    @ViewBuilder
    private var stateLine: some View {
        TimelineView(.periodic(from: .now, by: 10)) { context in
            if let error = model.statsError {
                if error == .notOrganizer {
                    OrganizerNote(text: OrganizerStrings.notOrganizerAnymore, systemImage: "lock", tint: .orange)
                } else if let stats = model.stats {
                    errorNote(OrganizerStrings.statsStale(age: OrganizerStrings.age(seconds: context.date.timeIntervalSince(stats.fetchedAt))))
                } else {
                    errorNote(OrganizerStrings.statsUnreachable)
                }
            } else if let stats = model.stats {
                HStack {
                    Text(OrganizerStrings.updated(age: OrganizerStrings.age(seconds: context.date.timeIntervalSince(stats.fetchedAt))))
                    if model.isLoadingStats { ProgressView().controlSize(.small) }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            } else {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(OrganizerStrings.loadingStats)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func errorNote(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            OrganizerNote(text: text, systemImage: "wifi.exclamationmark", tint: .orange)
            Button(OrganizerStrings.tryAgain) {
                Task { await model.refreshStats() }
            }
            .buttonStyle(.bordered)
            .disabled(model.isLoadingStats)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: Content

    private func content(_ stats: VenueStats) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            numbers(stats)
            if stats.activeTokens == 0 {
                OrganizerNote(text: OrganizerStrings.statsEmpty)
            }
            chart(stats)
            busiestPlaces
            busiestZones
                .id(Self.zonesAnchor)
            announcementsRow(stats)
        }
    }

    private func numbers(_ stats: VenueStats) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
        return layout {
            BigNumber(value: stats.activeTokens, label: OrganizerStrings.activePhones)
            BigNumber(value: stats.activeGroups, label: OrganizerStrings.activeGroups)
            BigNumber(value: stats.occupiedCells, label: OrganizerStrings.occupiedZones, hint: OrganizerStrings.occupiedZonesHint)
        }
    }

    private func chart(_ stats: VenueStats) -> some View {
        DashboardCard(title: OrganizerStrings.chartTitle) {
            if stats.history.isEmpty {
                Text(OrganizerStrings.chartEmpty)
                    .foregroundStyle(.secondary)
            } else {
                Chart(stats.history, id: \.time) { sample in
                    AreaMark(
                        x: .value(OrganizerStrings.chartAxisTime, sample.time),
                        y: .value(OrganizerStrings.chartAxisPhones, sample.activeTokens)
                    )
                    .foregroundStyle(Color.accentColor.opacity(0.18).gradient)
                    LineMark(
                        x: .value(OrganizerStrings.chartAxisTime, sample.time),
                        y: .value(OrganizerStrings.chartAxisPhones, sample.activeTokens)
                    )
                    .foregroundStyle(Color.accentColor)
                    .lineStyle(StrokeStyle(lineWidth: 2))
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .minute, count: 15)) { _ in
                        AxisGridLine()
                        AxisValueLabel(format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
                    }
                }
                .environment(\.locale, Locale(identifier: "ro_RO"))
                .frame(height: 170)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(OrganizerStrings.chartTitle)
                .accessibilityValue(OrganizerStrings.chartSummary(
                    first: stats.history.first?.activeTokens ?? 0,
                    last: stats.history.last?.activeTokens ?? 0
                ))
            }
        }
    }

    private var busiestPlaces: some View {
        DashboardCard(title: OrganizerStrings.busiestPlaces) {
            let places = Array(model.places.places.prefix(5))
            if places.isEmpty {
                Text(OrganizerStrings.busiestPlacesEmpty)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(places) { place in
                    RankRow(title: place.name, detail: nil, level: place.level, count: place.count) {
                        PlaceCategoryIcon(category: place.category)
                    }
                    if place.id != places.last?.id { Divider() }
                }
            }
        }
    }

    private var busiestZones: some View {
        DashboardCard(title: OrganizerStrings.busiestZones, footer: OrganizerStrings.busiestZonesFooter) {
            let zones = model.busiestZones
            if zones.isEmpty {
                Text(OrganizerStrings.busiestZonesEmpty)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(zones) { zone in
                    RankRow(title: zone.name, detail: zone.detail, level: zone.level, count: zone.count) {
                        Image(systemName: "square.grid.3x3.middle.filled")
                            .font(.title3)
                            .foregroundStyle(zone.level.organizerColor)
                            .accessibilityHidden(true)
                    }
                    if zone.id != zones.last?.id { Divider() }
                }
            }
        }
    }

    private func announcementsRow(_ stats: VenueStats) -> some View {
        Button {
            model.tab = .announcements
        } label: {
            HStack {
                Label(OrganizerStrings.announcementsInForce, systemImage: "megaphone")
                Spacer()
                Text(OrganizerStrings.number(stats.announcements))
                    .font(.title3.weight(.semibold).monospacedDigit())
                Image(systemName: "chevron.right")
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(14)
            .background(.background, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    private var lockButton: some View {
        Button(role: .destructive) {
            confirmsLock = true
        } label: {
            Label(OrganizerStrings.lock, systemImage: "lock")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .padding(.top, 8)
    }
}

/// A large number with its caption, as one VoiceOver element.
private struct BigNumber: View {
    let value: Int
    let label: String
    var hint: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(OrganizerStrings.number(value))
                .font(.system(.largeTitle, design: .rounded).weight(.bold).monospacedDigit())
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            Text(label)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.background, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityHint(hint ?? "")
    }
}

/// A titled white card on the grouped background.
private struct DashboardCard<Content: View>: View {
    let title: String
    var footer: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 10) {
                content
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            if let footer {
                Text(footer)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// One line of a top-five list: icon, name, and level with count below it.
private struct RankRow<Icon: View>: View {
    let title: String
    let detail: String?
    let level: CrowdLevel
    let count: Int
    @ViewBuilder let icon: Icon

    var body: some View {
        IconRowLayout {
            icon
        } content: {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                CrowdLevelLine(level: level, count: count)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue([detail, OrganizerStrings.levelAndCount(level, count: count)].compactMap { $0 }.joined(separator: ", "))
    }
}

#Preview("Panou") {
    OrganizerPreviewHost { model in
        OrganizerDashboardScreen(model: model)
    }
}

#Preview("Panou, fără server") {
    OrganizerPreviewHost(preset: { $0.venueAvailable = false }) { model in
        OrganizerDashboardScreen(model: model)
    }
}
