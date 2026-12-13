import Charts
import RegieCore
import SwiftUI

/// "Locuri": visits, mean dwell time and peak hours per place, and the flows between places.
struct PlacesView: View {
    @ObservedObject var store: AnalyticsStore
    @State private var selectedID = "nexus"

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            PageHeader(section: .places, eyebrow: AnalyticsStrings.placesEyebrow, title: AnalyticsStrings.placesTitle, store: store) { EmptyView() }
            if let dataset = store.dataset, let day = store.day {
                HStack(alignment: .top, spacing: 16) {
                    PlaceTable(dataset: dataset, day: day, selectedID: $selectedID)
                        .frame(width: 560)
                    VStack(spacing: 16) {
                        PeakHoursCard(dataset: dataset, day: day, placeID: selectedID)
                        FlowsCard(dataset: dataset, day: day, selectedID: selectedID)
                    }
                }
                .frame(maxHeight: .infinity)
            } else {
                LoadFailure(store: store)
            }
        }
        .onChange(of: store.dataset?.id) { _, _ in
            if let first = store.dataset?.places.first, store.dataset?.place(selectedID) == nil { selectedID = first.id }
        }
    }
}

private struct PlaceTable: View {
    let dataset: AnalyticsDataset
    let day: DayData
    @Binding var selectedID: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardTitle(title: AnalyticsStrings.placesTitle)
            HStack {
                Text(AnalyticsStrings.placeColumn).frame(maxWidth: .infinity, alignment: .leading)
                Text(AnalyticsStrings.visitsColumn).frame(width: 70, alignment: .trailing)
                Text(AnalyticsStrings.dwellColumn).frame(width: 90, alignment: .trailing)
                Text(AnalyticsStrings.peakColumn).frame(width: 90, alignment: .trailing)
            }
            .font(RegieFont.label(12))
            .tracking(1)
            .textCase(.uppercase)
            .foregroundStyle(Brand.textDim)
            .padding(.horizontal, 12)
            VStack(spacing: 6) {
                ForEach(Array(dataset.places.enumerated()), id: \.element.id) { index, place in
                    PlaceRow(place: place, stats: day.stats(for: place.id), peakHour: day.peakHour(placeIndex: index),
                             isSelected: place.id == selectedID)
                        .onTapGesture { withAnimation(.smooth(duration: 0.3)) { selectedID = place.id } }
                }
            }
            Spacer(minLength: 0)
            Text(AnalyticsStrings.visitsNote).font(.callout).foregroundStyle(Brand.textFaint)
        }
        .padding(18)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .liquidGlass(cornerRadius: 26)
    }
}

private struct PlaceRow: View {
    let place: VenuePlace
    let stats: PlaceStats?
    let peakHour: Int?
    let isSelected: Bool

    var body: some View {
        let visits = stats?.visits ?? 0
        HStack {
            HStack(spacing: 10) {
                Image.place(place.kind).frame(width: 22).foregroundStyle(isSelected ? Color.white : Brand.textDim)
                Text(place.name).font(RegieFont.heading(17)).lineLimit(1).minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(Privacy.text(visits)).frame(width: 70, alignment: .trailing)
            Text(Privacy.isShown(visits) ? AnalyticsStrings.minutes(Format.decimal(stats?.dwellMeanMinutes ?? 0)) : Privacy.belowText)
                .frame(width: 90, alignment: .trailing)
            Text(peakHour.map(Format.hour) ?? Privacy.belowText).frame(width: 90, alignment: .trailing)
        }
        .font(.title3.monospacedDigit())
        .padding(.horizontal, 12)
        .frame(maxHeight: 64)
        .frame(minHeight: 44)
        .background {
            RoundedRectangle(cornerRadius: 14)
                .fill(isSelected ? Brand.raised : Brand.card)
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(isSelected ? Brand.accentText : Brand.hairline, lineWidth: isSelected ? 1.5 : 1))
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct PeakHoursCard: View {
    let dataset: AnalyticsDataset
    let day: DayData
    let placeID: String
    @State private var grow = 0.0

    var body: some View {
        let index = dataset.placeIndex(placeID) ?? 0
        let hours = day.hourlyOccupancy(placeIndex: index)
        let peak = day.peakHour(placeIndex: index)
        VStack(alignment: .leading, spacing: 8) {
            CardTitle(title: AnalyticsStrings.peakHoursFor(dataset.places[index].name), subtitle: AnalyticsStrings.meanPeople)
            Chart(hours) { point in
                if Privacy.isShown(point.mean) {
                    BarMark(x: .value("Ora", Format.hour(point.hour)), y: .value("Persoane", Double(point.mean) * grow))
                        .foregroundStyle(point.hour == peak ? Brand.accent : Brand.seriesDim)
                        .cornerRadius(5)
                        .annotation(position: .top, spacing: 3) {
                            if point.hour == peak {
                                Text(Format.number(point.mean)).font(.callout.weight(.bold).monospacedDigit()).foregroundStyle(Brand.accentText)
                                    .opacity(grow)
                            }
                        }
                }
            }
            .chartYScale(domain: 0...(Double(hours.map(\.mean).max() ?? 1) * 1.2 + 1))
            .chartXAxis {
                AxisMarks { _ in AxisValueLabel().foregroundStyle(Brand.textDim) }
            }
            .chartYAxis {
                AxisMarks(position: .leading) { value in
                    AxisGridLine().foregroundStyle(Color.white.opacity(0.07))
                    AxisValueLabel {
                        if let n = value.as(Int.self) { Text(Format.number(n)).foregroundStyle(Brand.textDim) }
                    }
                }
            }
            .animation(.smooth, value: placeID)
            Text(AnalyticsStrings.hoursHidden).font(.callout).foregroundStyle(Brand.textFaint)
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .liquidGlass(cornerRadius: 26)
        .growsInOnAppear($grow)
    }
}

private struct FlowsCard: View {
    let dataset: AnalyticsDataset
    let day: DayData
    let selectedID: String
    @State private var grow = 0.0

    var body: some View {
        let flows = day.shownFlows(limit: 8)
        VStack(alignment: .leading, spacing: 8) {
            CardTitle(title: AnalyticsStrings.flowsTitle, subtitle: AnalyticsStrings.flowsHint)
            Chart(flows) { flow in
                BarMark(x: .value("Persoane", Double(flow.count) * grow), y: .value("Flux", label(flow)))
                    .foregroundStyle(flow.id == topInvolved?.id ? Brand.accent : (involves(flow) ? Brand.seriesLight : Brand.seriesDim.opacity(0.5)))
                    .cornerRadius(5)
                    .annotation(position: .trailing, spacing: 6) {
                        Text(Format.number(flow.count)).font(.callout.weight(.semibold).monospacedDigit()).foregroundStyle(Brand.textDim)
                            .opacity(grow)
                    }
            }
            .chartYScale(domain: flows.map(label))
            .chartXScale(domain: 0...(Double(flows.first?.count ?? 1) * 1.15))
            .chartXAxis(.hidden)
            .chartYAxis {
                AxisMarks(position: .leading) { _ in AxisValueLabel().foregroundStyle(Color.white) }
            }
            .animation(.smooth, value: selectedID)
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .liquidGlass(cornerRadius: 26)
        .growsInOnAppear($grow)
    }

    private func label(_ flow: Flow) -> String {
        "\(dataset.place(flow.from)?.name ?? flow.from) → \(dataset.place(flow.to)?.name ?? flow.to)"
    }

    private var topInvolved: Flow? { day.shownFlows(limit: 8).first(where: involves) }

    private func involves(_ flow: Flow) -> Bool { flow.from == selectedID || flow.to == selectedID }
}
