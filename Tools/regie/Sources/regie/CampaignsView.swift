import Charts
@testable import FriendFinderKit
import RegieCore
import SwiftUI

/// "Campanii": delivered, shown, opened and conversions of the promo notifications, with their
/// rates, and the action that sends a new one. A campaign sent from this window climbs live, but
/// its counters are SIMULATED (`CampaignCountsSource`) and say so, wherever they are shown.
struct CampaignsView: View {
    @ObservedObject var store: AnalyticsStore
    @ObservedObject var session: Session
    @State private var isComposing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            PageHeader(section: .campaigns, eyebrow: AnalyticsStrings.campaignsEyebrow, title: AnalyticsStrings.campaignsTitle, store: store) {
                Button {
                    isComposing = true
                } label: {
                    Label(Strings.sendCampaignShort, systemImage: "paperplane.fill").font(RegieFont.heading(15)).lineLimit(1).fixedSize()
                }
                .buttonStyle(GlowButtonStyle())
                .disabled(store.day == nil)
            }
            if store.day != nil {
                // The counters of a launched campaign change ten times a second while they climb.
                TimelineView(.animation(minimumInterval: 0.1, paused: !store.isClimbing(at: Date()))) { timeline in
                    let entries = store.campaignEntries()
                    let selected = entries.first { $0.id == store.selectedCampaignID } ?? entries.first
                    HStack(alignment: .top, spacing: 16) {
                        CampaignList(entries: entries, selectedID: selected?.id, store: store, now: timeline.date)
                            .frame(width: 360)
                        if let selected {
                            VStack(spacing: 16) {
                                FunnelCards(entry: selected, counts: store.counts(for: selected, at: timeline.date))
                                HStack(alignment: .top, spacing: 16) {
                                    FunnelChart(counts: store.counts(for: selected, at: timeline.date))
                                    RatesChart(entries: entries, store: store, now: timeline.date, selectedID: selected.id)
                                }
                                .frame(maxHeight: .infinity)
                            }
                        } else {
                            Text(AnalyticsStrings.noCampaigns).foregroundStyle(Brand.textDim)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                }
                .frame(maxHeight: .infinity)
                Text(AnalyticsStrings.simulatedExplanation).font(.callout).foregroundStyle(Brand.textFaint)
                    .opacity(store.launches.isEmpty ? 0 : 1)
            } else {
                LoadFailure(store: store)
            }
        }
        .sheet(isPresented: $isComposing) {
            CampaignSheet(store: store, session: session, isPresented: $isComposing)
        }
    }
}

/// The "contor simulat" tag: white on grey, like "date demo", because it is the same kind of warning.
struct SimulatedTag: View {
    var body: some View {
        RegieTag(AnalyticsStrings.simulatedCounter, color: Brand.warning)
    }
}

private struct CampaignList: View {
    let entries: [CampaignEntry]
    let selectedID: String?
    @ObservedObject var store: AnalyticsStore
    let now: Date
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardTitle(title: AnalyticsStrings.historyTitle)
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(entries) { entry in
                        let counts = store.counts(for: entry, at: now)
                        let isSelected = entry.id == selectedID
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                Text(entry.title).font(RegieFont.heading(17)).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            HStack(spacing: 8) {
                                if entry.isLive { SimulatedTag() }
                                Text(entry.clock).font(.callout).foregroundStyle(entry.isLive ? Brand.live : Brand.textDim)
                                Spacer(minLength: 0)
                            }
                            if let launch = entry.launch {
                                Text(launch.wasTransmitted ? AnalyticsStrings.transmitted : AnalyticsStrings.notTransmitted)
                                    .font(.callout).foregroundStyle(Brand.textDim).lineLimit(1)
                            }
                            HStack {
                                Text(Privacy.text(counts.delivered)).font(.body.weight(.bold).monospacedDigit())
                                    .contentTransition(.numericText(value: Double(counts.delivered)))
                                Text(AnalyticsStrings.delivered.lowercased()).font(.callout).foregroundStyle(Brand.textDim)
                                Spacer()
                                Text(Format.percent(rate(counts.conversions, counts.delivered)))
                                    .font(.body.weight(.bold).monospacedDigit()).foregroundStyle(Brand.live)
                                Text(AnalyticsStrings.conversions.lowercased()).font(.callout).foregroundStyle(Brand.textDim)
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background {
                            RoundedRectangle(cornerRadius: 16)
                                .fill(isSelected ? Brand.raised : Brand.card)
                                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(isSelected ? Brand.accentText : Brand.hairline, lineWidth: isSelected ? 1.5 : 1))
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { withAnimation(.smooth(duration: 0.3)) { store.selectedCampaignID = entry.id } }
                        .transition(.asymmetric(insertion: .move(edge: .top).combined(with: .opacity), removal: .opacity))
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
                .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.8), value: entries.map(\.id))
            }
            .scrollIndicators(.never)
        }
        .padding(18)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .liquidGlass(cornerRadius: 26)
    }

    private func rate(_ part: Int, _ whole: Int) -> Double { whole == 0 ? 0 : Double(part) / Double(whole) }
}

private struct FunnelCards: View {
    let entry: CampaignEntry
    let counts: CampaignCounts

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text(entry.title).font(RegieFont.heading(22)).lineLimit(1)
                if entry.isLive { SimulatedTag() }
                Spacer(minLength: 0)
            }
            Text(entry.text).font(.body).foregroundStyle(Brand.textDim).lineLimit(2)
            HStack(spacing: 12) {
                card(AnalyticsStrings.delivered, counts.delivered, rate: nil, accent: Brand.seriesLight)
                card(AnalyticsStrings.shown, counts.shown, rate: rate(counts.shown), accent: Brand.seriesMid)
                card(AnalyticsStrings.opened, counts.opened, rate: rate(counts.opened), accent: Brand.seriesDim)
                card(AnalyticsStrings.conversions, counts.conversions, rate: rate(counts.conversions), accent: Brand.accentText)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(padding: 0, cornerRadius: 26)
    }

    private func rate(_ part: Int) -> Double { counts.delivered == 0 ? 0 : Double(part) / Double(counts.delivered) }

    private func card(_ label: String, _ value: Int, rate: Double?, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            StatCard(label: label, value: value, caption: rate.map { AnalyticsStrings.rateOfDelivered(Format.percent($0)) }, accent: accent)
            Capsule().fill(Color.white.opacity(0.08)).frame(height: 5)
                .overlay(alignment: .leading) {
                    GeometryReader { proxy in
                        Capsule().fill(accent).frame(width: proxy.size.width * (rate ?? 1))
                    }
                }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16).fill(Color.white.opacity(0.05)))
    }
}

private struct FunnelChart: View {
    let counts: CampaignCounts

    var body: some View {
        let rows: [(String, Int, Color)] = [
            (AnalyticsStrings.delivered, counts.delivered, Brand.seriesLight),
            (AnalyticsStrings.shown, counts.shown, Brand.seriesMid),
            (AnalyticsStrings.opened, counts.opened, Brand.seriesDim),
            (AnalyticsStrings.conversions, counts.conversions, Brand.accent),
        ]
        VStack(alignment: .leading, spacing: 8) {
            CardTitle(title: AnalyticsStrings.funnelTitle)
            Chart(rows, id: \.0) { row in
                BarMark(x: .value("Persoane", row.1), y: .value("Etapa", row.0))
                    .foregroundStyle(row.2.gradient)
                    .cornerRadius(6)
                    .annotation(position: .trailing, spacing: 6) {
                        Text(Privacy.text(row.1)).font(.callout.weight(.semibold).monospacedDigit()).foregroundStyle(Brand.textDim)
                            .lineLimit(1).fixedSize()
                    }
            }
            .chartYScale(domain: rows.map(\.0))
            .chartXScale(domain: 0...(Double(max(counts.delivered, 1)) * 1.2))
            .chartXAxis(.hidden)
            .chartYAxis { AxisMarks(position: .leading) { _ in AxisValueLabel().foregroundStyle(Color.white) } }
            .animation(.smooth(duration: 0.25), value: counts)
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .liquidGlass(cornerRadius: 26)
    }
}

private struct RatesChart: View {
    let entries: [CampaignEntry]
    @ObservedObject var store: AnalyticsStore
    let now: Date
    let selectedID: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            CardTitle(title: AnalyticsStrings.comparisonTitle, subtitle: AnalyticsStrings.ofDelivered)
            do {
                HStack(spacing: 14) {
                    legend(AnalyticsStrings.rateShown, Brand.seriesLight)
                    legend(AnalyticsStrings.rateOpened, Brand.seriesDim)
                    legend(AnalyticsStrings.rateConversion, Brand.accent)
                }
            }
            // One block per campaign, a fixed height each: the name left-aligned on its own line, then three bars.
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(entries) { entry in
                        let c = store.counts(for: entry, at: now)
                        let d = Double(max(c.delivered, 1))
                        let isSelected = entry.id == selectedID
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Text(entry.title).font(.callout.weight(.semibold)).foregroundStyle(Color.white)
                                    .lineLimit(1).truncationMode(.tail)
                                Spacer(minLength: 0)
                                Text(Privacy.isShown(c.conversions) ? Format.percent(Double(c.conversions) / d) : Privacy.belowText)
                                    .font(.callout.monospacedDigit()).foregroundStyle(Brand.textDim)
                            }
                            rateBar(Double(c.shown) / d, Brand.seriesLight)
                            rateBar(Double(c.opened) / d, Brand.seriesDim)
                            rateBar(Double(c.conversions) / d, isSelected && Privacy.isShown(c.conversions) ? Brand.accent : Brand.seriesMid)
                        }
                        .frame(height: 52, alignment: .top)
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .liquidGlass(cornerRadius: 26)
    }

    private func legend(_ label: String, _ color: Color) -> some View {
        HStack(spacing: 6) {
            Capsule().fill(color).frame(width: 14, height: 6)
            Text(label).font(.callout).foregroundStyle(Brand.textDim).lineLimit(1)
        }
    }

    private func rateBar(_ rate: Double, _ color: Color) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.06))
                Capsule().fill(color).frame(width: max(rate > 0 ? 3 : 0, proxy.size.width * min(rate, 1)))
            }
        }
        .frame(height: 6)
    }
}

// MARK: - Composing and sending

private struct CampaignSheet: View {
    @ObservedObject var store: AnalyticsStore
    @ObservedObject var session: Session
    @Binding var isPresented: Bool
    @State private var title = AnalyticsStrings.campaignPresets[0].title
    @State private var text = AnalyticsStrings.campaignPresets[0].text
    @State private var isSending = false
    @State private var failure: String?

    private var canSend: Bool {
        !title.trimmingCharacters(in: .whitespaces).isEmpty
            && AnnouncementBudget.remaining(text) >= 0
            && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var isLinkRunning: Bool { session.phase == .running }

    var body: some View {
        ZStack {
            MeshBackground()
            VStack(alignment: .leading, spacing: 14) {
                SectionHeading(eyebrow: AnalyticsStrings.campaignsEyebrow, title: AnalyticsStrings.sendCampaign)
                HStack(spacing: 8) {
                    ForEach(Array(AnalyticsStrings.campaignPresets.enumerated()), id: \.offset) { _, preset in
                        Button(preset.title) { title = preset.title; text = preset.text }
                            .buttonStyle(GlassButtonStyle(isCompact: true))
                    }
                }
                Text(AnalyticsStrings.campaignName).font(.callout.weight(.semibold)).foregroundStyle(Brand.textDim)
                TextField("", text: $title)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .glassField()
                Text(AnalyticsStrings.campaignText).font(.callout.weight(.semibold)).foregroundStyle(Brand.textDim)
                TextEditor(text: $text)
                    .scrollContentBackground(.hidden)
                    .font(.title3)
                    .frame(height: 110)
                    .glassField()
                HStack {
                    Text(Strings.byteCounter(AnnouncementBudget.bytes(text), AnnouncementBudget.maximumBytes))
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(AnnouncementBudget.remaining(text) < 0 ? Brand.danger : Brand.textDim)
                    Spacer()
                    Text(AnalyticsStrings.audienceNow(Privacy.text(store.audienceNow)))
                        .font(.callout).foregroundStyle(Brand.textDim)
                }
                if !isLinkRunning {
                    Text(AnalyticsStrings.linkNotStarted).font(.callout).foregroundStyle(Brand.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(AnalyticsStrings.simulatedExplanation).font(.callout).foregroundStyle(Brand.textFaint)
                    .fixedSize(horizontal: false, vertical: true)
                if let failure {
                    Text(failure).font(.callout).foregroundStyle(Brand.danger).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Button(AnalyticsStrings.cancel) { isPresented = false }
                        .buttonStyle(GlassButtonStyle())
                        .keyboardShortcut(.cancelAction)
                    Spacer()
                    Button(isLinkRunning ? AnalyticsStrings.sendNow : AnalyticsStrings.showCounterOnly) { send() }
                        .buttonStyle(GlowButtonStyle())
                        .disabled(!canSend || isSending)
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(30)
        }
        .frame(width: 640)
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
    }

    private func send() {
        isSending = true
        failure = nil
        Task {
            var transmitted = false
            if isLinkRunning {
                // The campaign text leaves as an ordinary signed announcement; a `promo` kind and
                // the real reporting come with another task.
                let result = await session.send(text: text, kind: .information, validMinutes: AnnouncementValidity.hour.minutes)
                guard result.ok else {
                    failure = "\(AnalyticsStrings.sendFailed): \(result.message)"
                    isSending = false
                    return
                }
                transmitted = true
            }
            store.launchCampaign(title: title, text: text, wasTransmitted: transmitted)
            isSending = false
            isPresented = false
        }
    }
}
