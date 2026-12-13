import SwiftUI

// ANUNȚURI, HARTĂ, UNELTE: the sections that open the organizer's real screens. They add no
// function of their own; they only lead to what the panel always had.

/// What a tool button presents: the existing screens, unchanged, each with its own close button.
enum RegieTool: String, Identifiable {
    case dashboard, places, announcements
    var id: String { rawValue }
}

// MARK: - Anunțuri

struct RegieAnnouncementsSection: View {
    let announcementCount: Int
    let openComposer: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            RegieCard {
                RegieStat(label: RegieStrings.announcementsInForce, value: String(announcementCount), numberSize: 44)
                Text(AnalyticsStrings.announcementsOnlyNote).font(.footnote).foregroundStyle(ShellPalette.onHeroSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            RegiePrimaryButton(title: RegieStrings.composeAnnouncement, systemImage: "megaphone.fill", action: openComposer)
        }
    }
}

// MARK: - Unelte

struct RegieToolsSection: View {
    let open: (RegieTool) -> Void

    var body: some View {
        VStack(spacing: 16) {
            Text(RegieStrings.toolsNote).font(.footnote).foregroundStyle(ShellPalette.onHeroSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            row(.announcements, "megaphone", RegieStrings.toolAnnouncements, RegieStrings.toolAnnouncementsDetail)
            row(.places, "mappin.and.ellipse", RegieStrings.toolPlaces, RegieStrings.toolPlacesDetail)
            RegieRulesRow()
            row(.dashboard, "chart.bar.xaxis", RegieStrings.toolDashboard, RegieStrings.toolDashboardDetail)
        }
    }

    private func row(_ tool: RegieTool, _ symbol: String, _ title: String, _ detail: String) -> some View {
        Button { open(tool) } label: {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.title3).frame(width: 28).foregroundStyle(.white).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.semibold)).foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(detail).font(.footnote).foregroundStyle(ShellPalette.onHeroSecondary)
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
    }
}
