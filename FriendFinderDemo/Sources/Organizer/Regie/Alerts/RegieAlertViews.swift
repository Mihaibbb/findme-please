import SwiftUI
import FriendFinderKit

/// What a button of the ACUM card asks for; `RegieHomeScreen` opens the existing composers.
enum RegieAlertAction: Equatable {
    case offer(placeName: String)
    case announcement(text: String)
}

private struct RegieAlertOpenKey: EnvironmentKey {
    static let defaultValue: @MainActor (RegieAlertAction) -> Void = { _ in }
}

extension EnvironmentValues {
    var regieAlertOpen: @MainActor (RegieAlertAction) -> Void {
        get { self[RegieAlertOpenKey.self] }
        set { self[RegieAlertOpenKey.self] = newValue }
    }
}

// MARK: - The ACUM card

/// "ACUM": at most three alerts of the playback clock, each with one action.
struct RegieAlertsCard: View {
    @ObservedObject var store: RegieStore
    let dataset: AnalyticsDataset
    let day: DayData
    @Environment(\.regieAlertOpen) private var open

    var body: some View {
        let alerts = RegieAlertRules.alerts(dataset: dataset, day: day, minute: store.minute)
        RegieCard {
            HStack(spacing: 8) {
                Text(RegieAlertStrings.title).ffLabel(large: true).foregroundStyle(.white)
                Spacer(minLength: 0)
                Text(RegieAlertStrings.demo).ffLabel().foregroundStyle(ShellPalette.onHeroSecondary)
            }
            if alerts.isEmpty {
                Text(RegieAlertStrings.nothing).font(.subheadline).foregroundStyle(ShellPalette.onHeroSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array(alerts.enumerated()), id: \.element.id) { index, alert in
                if index > 0 { Rectangle().fill(ShellPalette.hairline).frame(height: 1) }
                row(alert)
            }
            if !alerts.isEmpty {
                Text(RegieAlertStrings.demoNote).font(.footnote).foregroundStyle(ShellPalette.onHeroSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func row(_ alert: RegieAlert) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Circle().fill(CrowdStyle.color(alert.level)).frame(width: 10, height: 10).accessibilityHidden(true)
                Text(alert.sentence).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let action = alert.action {
                Button { open(action) } label: {
                    Text(alert.actionTitle)
                        .ffHeading(13, uppercase: false)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .frame(minHeight: 44)
                        .background(Capsule().fill(ShellPalette.card))
                        .overlay(Capsule().strokeBorder(ShellPalette.hairline, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .padding(.leading, 20)
            }
        }
        .accessibilityElement(children: .contain)
    }
}

extension RegieAlert {
    /// The dot: the crowd level colours, by what the alert says about the place.
    var level: CrowdLevel {
        switch kind {
        case .redirect: load >= 95 ? .packed : .busy
        case .queue: .busy
        case .offer: .quiet
        }
    }

    var sentence: String {
        switch kind {
        case .redirect:
            RegieAlertStrings.redirect(placeName, load: load, to: alternative?.name ?? "", otherLoad: alternative?.load ?? 0)
        case .queue: RegieAlertStrings.queue(placeName)
        case .offer: RegieAlertStrings.empty(placeName, load: load, shown: Privacy.isShown(count))
        }
    }

    var action: RegieAlertAction? {
        switch kind {
        case .redirect: alternative.map { .announcement(text: RegieAlertStrings.announcementText(from: placeName, to: $0.name)) }
        case .offer: .offer(placeName: placeName)
        case .queue: nil
        }
    }

    var actionTitle: String { kind == .offer ? RegieAlertStrings.sendOffer : RegieAlertStrings.sendAnnouncement }
}

// MARK: - UNELTE: the rules

/// The row of UNELTE that opens the read-only list of rules.
struct RegieRulesRow: View {
    #if DEBUG
    @State private var shown = UserDefaults.standard.bool(forKey: "FFDemoData") && UserDefaults.standard.bool(forKey: "FFOrgRules")
    #else
    @State private var shown = false
    #endif

    var body: some View {
        Button { shown = true } label: {
            HStack(spacing: 14) {
                Image(systemName: "bell.badge").font(.title3).frame(width: 28).foregroundStyle(.white).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(RegieAlertStrings.rulesRow).font(.body.weight(.semibold)).foregroundStyle(.white)
                    Text(RegieAlertStrings.rulesDetail).font(.footnote).foregroundStyle(ShellPalette.onHeroSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                    .foregroundStyle(ShellPalette.onHeroSecondary).accessibilityHidden(true)
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .shellCard(radius: 20, fill: ShellPalette.cardLow)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $shown) { RegieRulesScreen() }
    }
}

/// The three rules with their thresholds, as text.
struct RegieRulesScreen: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView { content }
            .background(ShellPalette.ground.ignoresSafeArea())
            .foregroundStyle(.white)
    }

    var content: some View {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top) {
                    Text(RegieAlertStrings.rulesTitle).ffDisplay(30).foregroundStyle(.white)
                    Spacer(minLength: 8)
                    Button(RegieAlertStrings.close) { dismiss() }
                        .font(.body.weight(.semibold)).foregroundStyle(.white)
                        .frame(minWidth: 44, minHeight: 44)
                }
                Text(RegieAlertStrings.demo).ffLabel().foregroundStyle(ShellPalette.onHeroSecondary)
                rule(RegieAlertStrings.ruleCrowdedTitle, RegieAlertStrings.ruleCrowded(), .busy)
                rule(RegieAlertStrings.ruleQueueTitle, RegieAlertStrings.ruleQueue(), .busy)
                rule(RegieAlertStrings.ruleEmptyTitle, RegieAlertStrings.ruleEmpty(), .quiet)
                Text(RegieAlertStrings.ruleOrder).font(.footnote).foregroundStyle(ShellPalette.onHeroSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(RegieAlertStrings.rulesNote).font(.footnote).foregroundStyle(ShellPalette.onHeroSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
    }

    private func rule(_ title: String, _ text: String, _ level: CrowdLevel) -> some View {
        RegieCard {
            HStack(spacing: 10) {
                Circle().fill(CrowdStyle.color(level)).frame(width: 10, height: 10).accessibilityHidden(true)
                Text(title).ffHeading(16, uppercase: false).foregroundStyle(.white)
            }
            Text(text).font(.subheadline).foregroundStyle(ShellPalette.onHeroSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
