import Charts
import FriendFinderKit
import SwiftUI

/// Anonymous totals for the venue: numbers, never people. Refreshed every 30 s while visible
/// and on pull-to-refresh; when the server stops answering, the last values stay, greyed,
/// with their age.
///
/// The totals come from the server, so they cannot update without internet. What this phone
/// knows by itself, over Bluetooth, is shown apart: phones heard around, open links and the
/// announcements in force.
struct OrganizerDashboardScreen: View {
    let model: OrganizerModel
    /// DEBUG screenshots: scroll once to "zones" or "local"; `nil` otherwise.
    var debugScroll: String?

    @State private var confirmsLock = false
    /// Bumped by "Încearcă din nou": restarts the refresh loop, which refreshes at once.
    @State private var refreshRequest = 0
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private static let zonesAnchor = "zones"
    private static let localAnchor = "local"
    static let refreshInterval: Duration = .seconds(30)

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    CrowdMapEntryCard(finder: model.finder)
                    OrganizerNote(text: OrganizerStrings.dashboardRule, systemImage: "eye.slash")
                    if model.status.venueAvailable {
                        stateLine
                        if isStale {
                            // Without the server, what still works comes first.
                            localSection
                                .id(Self.localAnchor)
                        }
                        if let stats = model.stats {
                            content(stats)
                                .opacity(isStale ? 0.45 : 1)
                                .saturation(isStale ? 0 : 1)
                        }
                        if !isStale {
                            localSection
                                .id(Self.localAnchor)
                        }
                    } else {
                        OrganizerNote(text: OrganizerStrings.noServer, systemImage: "server.rack", tint: .orange)
                        localSection
                            .id(Self.localAnchor)
                    }
                    lockButton
                }
                .padding()
            }
            .task {
                guard let debugScroll else { return }
                try? await Task.sleep(for: .seconds(1))
                proxy.scrollTo(debugScroll, anchor: .top)
            }
            }
            .background(Color(.systemGroupedBackground))
            .refreshable { await model.refreshStats() }
            .navigationTitle(OrganizerStrings.tabDashboard)
            .toolbar { OrganizerCloseButton() }
            .task(id: refreshRequest) {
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

    /// The server values cannot be refreshed now: the last call failed, or the internet went
    /// away since it succeeded.
    private var isStale: Bool {
        model.statsError == .notOrganizer || !model.serverReachable
    }

    // MARK: State

    @ViewBuilder
    private var stateLine: some View {
        TimelineView(.periodic(from: .now, by: 10)) { context in
            if model.statsError == .notOrganizer {
                OrganizerNote(text: OrganizerStrings.notOrganizerAnymore, systemImage: "lock", tint: .orange)
            } else if isStale, model.stats != nil || model.statsError != nil {
                errorNote(
                    lines: [
                        model.status.internetReachable ? OrganizerStrings.statsServerDown : OrganizerStrings.statsOffline,
                        model.stats.map {
                            OrganizerStrings.statsStaleAge(seconds: context.date.timeIntervalSince($0.fetchedAt))
                        } ?? OrganizerStrings.statsNeverLoaded,
                        OrganizerStrings.statsAnnouncementsStillGo,
                    ],
                    offline: !model.status.internetReachable
                )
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

    private func errorNote(lines: [String], offline: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                VStack(alignment: .leading, spacing: 4) {
                    Text(lines[0])
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    ForEach(lines.dropFirst(), id: \.self) { line in
                        Text(line)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: offline ? "wifi.slash" : "wifi.exclamationmark")
                    .foregroundStyle(.orange)
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .accessibilityElement(children: .combine)
            Button(OrganizerStrings.tryAgain) {
                refreshRequest += 1
            }
            .buttonStyle(.ffGlass)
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
        }
    }

    private func numbers(_ stats: VenueStats) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
        return layout {
            BigNumber(value: stats.activeTokens, label: OrganizerStrings.activePhones(stats.activeTokens), emphasized: true)
            BigNumber(value: stats.activeGroups, label: OrganizerStrings.activeGroups(stats.activeGroups))
            BigNumber(
                value: stats.occupiedCells, label: OrganizerStrings.occupiedZones(stats.occupiedCells),
                hint: OrganizerStrings.occupiedZonesHint
            )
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
                    .foregroundStyle(Color.primary.opacity(0.08))
                    LineMark(
                        x: .value(OrganizerStrings.chartAxisTime, sample.time),
                        y: .value(OrganizerStrings.chartAxisPhones, sample.activeTokens)
                    )
                    .foregroundStyle(BrandTheme.active.accent)
                    .lineStyle(StrokeStyle(lineWidth: 2))
                }
                .chartXAxis {
                    AxisMarks(values: Self.quarterHours(in: stats.history)) { _ in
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

    /// The round quarter hours (16:15, 16:30…) inside the chart's time range.
    private static func quarterHours(in history: [VenueStats.Sample]) -> [Date] {
        guard let first = history.first?.time, let last = history.last?.time else { return [] }
        let step = 15.0 * 60
        var time = (first.timeIntervalSince1970 / step).rounded(.up) * step
        var marks: [Date] = []
        // A label right at the end would be cut off at the chart's edge.
        while time <= last.timeIntervalSince1970 - 5 * 60 {
            marks.append(Date(timeIntervalSince1970: time))
            time += step
        }
        return marks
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

    // MARK: Local, over Bluetooth

    /// What this phone knows without the server.
    private var localSection: some View {
        DashboardCard(title: OrganizerStrings.localSection, footer: OrganizerStrings.localFooter) {
            if let note = bluetoothNote {
                OrganizerNote(text: note.text, systemImage: note.systemImage, tint: note.tint)
                Divider()
            }
            LocalRow(
                systemImage: "iphone.radiowaves.left.and.right",
                value: model.status.nearbyPhoneCount,
                label: OrganizerStrings.nearbyPhones(model.status.nearbyPhoneCount),
                note: OrganizerStrings.nearbyPhonesHint
            )
            Divider()
            LocalRow(
                systemImage: "point.3.connected.trianglepath.dotted",
                value: model.status.nearbyLinkCount,
                label: OrganizerStrings.nearbyLinks(model.status.nearbyLinkCount),
                note: OrganizerStrings.nearbyLinksHint
            )
            Divider()
            announcementsRow
        }
    }

    /// Why the phone is not listening, in the words of the state it is in; `nil` when it is.
    private var bluetoothNote: (text: String, systemImage: String, tint: Color)? {
        switch model.status.bluetooth {
        case .ready: nil
        case .poweredOff: (OrganizerStrings.bluetoothOff, "antenna.radiowaves.left.and.right.slash", .orange)
        case .unauthorized: (OrganizerStrings.bluetoothUnauthorized, "hand.raised.slash", .orange)
        case .unsupported: (OrganizerStrings.bluetoothUnsupported, "antenna.radiowaves.left.and.right.slash", .orange)
        case .unknown: (OrganizerStrings.bluetoothStarting, "antenna.radiowaves.left.and.right", .secondary)
        }
    }

    /// The announcements in force on this phone, the same list the Anunțuri tab shows.
    private var announcementsRow: some View {
        Button {
            model.tab = .announcements
        } label: {
            HStack {
                Label {
                    Text(OrganizerStrings.announcementsInForce)
                } icon: {
                    // The same tint as the icons of the rows above.
                    Image(systemName: "megaphone").foregroundStyle(Color.primary)
                }
                Spacer()
                Text(OrganizerStrings.number(model.announcements.count))
                    .font(.title3.weight(.semibold).monospacedDigit())
                Image(systemName: "chevron.right")
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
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
        .buttonStyle(.ffGlass)
        .controlSize(.large)
        .padding(.top, 8)
    }
}

/// A large number with its caption, as one VoiceOver element.
private struct BigNumber: View {
    let value: Int
    let label: String
    var hint: String?
    /// The one key number of the screen, in the brand's pink; the others are white.
    var emphasized = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(OrganizerStrings.number(value))
                .font(.system(.largeTitle, design: .rounded).weight(.bold).monospacedDigit())
                .foregroundStyle(emphasized ? BrandTheme.active.accent : Color.primary)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            Text(label)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.organizerCard, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityHint(hint ?? "")
    }
}

/// A number this phone knows by itself, with what it counts and a short note.
private struct LocalRow: View {
    let systemImage: String
    let value: Int
    let label: String
    let note: String
    /// One width for every icon, so the numbers line up.
    @ScaledMetric(relativeTo: .title3) private var iconWidth = 40.0

    var body: some View {
        IconRowLayout {
            Image(systemName: systemImage)
                .font(.title3)
                .foregroundStyle(Color.primary)
                .frame(width: iconWidth)
                .accessibilityHidden(true)
        } content: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(OrganizerStrings.number(value))
                        .font(.title3.weight(.semibold).monospacedDigit())
                    Text(label)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(OrganizerStrings.number(value)) \(label)")
        .accessibilityHint(note)
    }
}

/// A titled card on the grouped background.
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
            .background(Color.organizerCard, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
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

#Preview("Panou, întunecat") {
    OrganizerPreviewHost { model in
        OrganizerDashboardScreen(model: model)
    }
    .preferredColorScheme(.dark)
}

#Preview("Panou, telefoane în jur") {
    OrganizerPreviewHost(preset: {
        $0.internetReachable = false
        $0.nearbyPhoneCount = 9
        $0.nearbyLinkCount = 3
    }) { model in
        OrganizerDashboardScreen(model: model)
    }
}

#Preview("Panou, fără server") {
    OrganizerPreviewHost(preset: { $0.venueAvailable = false }) { model in
        OrganizerDashboardScreen(model: model)
    }
}
