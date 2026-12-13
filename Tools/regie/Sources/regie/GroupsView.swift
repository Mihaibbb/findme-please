import Charts
import RegieCore
import SwiftUI

/// "Grupuri": how many came alone and how many with friends, and the size of the groups, in
/// PERSONS (a group of 4 counts 4), so the bands add up to the attendance.
struct GroupsView: View {
    @ObservedObject var store: AnalyticsStore

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            PageHeader(section: .groups, eyebrow: AnalyticsStrings.groupsEyebrow, title: AnalyticsStrings.groupsTitle, store: store) { EmptyView() }
            if let dataset = store.dataset, let day = store.day {
                HStack(spacing: 16) {
                    StatCard(label: AnalyticsStrings.personsCame, value: day.attendance)
                        .glassCard(padding: 20, cornerRadius: 26)
                    StatCard(label: AnalyticsStrings.groupsCount, value: day.groupCount)
                        .glassCard(padding: 20, cornerRadius: 26)
                    StatCard(label: AnalyticsStrings.averageSize, value: Int((day.averageGroupSize * 10).rounded()),
                             valueText: Format.decimal(day.averageGroupSize))
                        .glassCard(padding: 20, cornerRadius: 26)
                }
                .fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .top, spacing: 16) {
                    AloneOrTogether(day: day)
                        .frame(width: 440)
                    SizeBands(dataset: dataset, day: day)
                }
                .frame(maxHeight: .infinity)
            } else {
                LoadFailure(store: store)
            }
        }
    }
}

private struct AloneOrTogether: View {
    let day: DayData
    @State private var grow = 0.0

    var body: some View {
        let share = day.attendance == 0 ? 0 : Double(day.withFriendsPersons) / Double(day.attendance)
        VStack(alignment: .leading, spacing: 12) {
            CardTitle(title: "\(AnalyticsStrings.alone) și \(AnalyticsStrings.withFriends.lowercased())")
            Chart {
                SectorMark(angle: .value("Persoane", Double(day.alonePersons) * grow + 0.0001), innerRadius: .ratio(0.64), angularInset: 3)
                    .cornerRadius(8)
                    .foregroundStyle(Brand.seriesMid)
                SectorMark(angle: .value("Persoane", Double(day.withFriendsPersons) * grow + 0.0001), innerRadius: .ratio(0.64), angularInset: 3)
                    .cornerRadius(8)
                    .foregroundStyle(Brand.seriesLight)
            }
            .chartLegend(.hidden)
            .chartBackground { _ in
                VStack(spacing: 2) {
                    Text(Format.percent(share))
                        .font(RegieFont.numeric(46))
                    Text(AnalyticsStrings.withFriends.lowercased()).font(.title3).foregroundStyle(Brand.textDim)
                }
            }
            .frame(maxHeight: .infinity)
            VStack(spacing: 8) {
                legendRow(color: Brand.seriesLight, label: AnalyticsStrings.withFriends, persons: day.withFriendsPersons)
                legendRow(color: Brand.seriesMid, label: AnalyticsStrings.alone, persons: day.alonePersons)
            }
        }
        .padding(18)
        .frame(maxHeight: .infinity)
        .liquidGlass(cornerRadius: 26)
        .growsInOnAppear($grow)
    }

    private func legendRow(color: Color, label: String, persons: Int) -> some View {
        HStack(spacing: 10) {
            Circle().fill(color).frame(width: 12, height: 12)
            Text(label).font(.title3.weight(.semibold))
            Spacer()
            Text(Privacy.text(persons)).font(.title3.weight(.bold).monospacedDigit())
            Text("· " + Format.percent(Double(persons) / Double(max(day.attendance, 1))))
                .font(.title3.monospacedDigit()).foregroundStyle(Brand.textDim)
        }
    }
}

private struct SizeBands: View {
    let dataset: AnalyticsDataset
    let day: DayData
    @State private var grow = 0.0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardTitle(title: AnalyticsStrings.groupsBySize, subtitle: AnalyticsStrings.groupsBySizeHint)
            Chart(day.groups) { band in
                BarMark(x: .value("Mărime", band.label), y: .value("Persoane", Double(band.persons) * grow))
                    .foregroundStyle(band.persons == (day.groups.map(\.persons).max() ?? 0) ? Brand.accent : Brand.seriesLight)
                    .cornerRadius(8)
                    .annotation(position: .top, spacing: 4) {
                        VStack(spacing: 0) {
                            Text(Privacy.text(band.persons)).font(.title3.weight(.bold).monospacedDigit())
                            Text(Format.percent(Double(band.persons) / Double(max(day.attendance, 1))))
                                .font(.callout.monospacedDigit()).foregroundStyle(Brand.textDim)
                        }
                        .opacity(grow)
                    }
            }
            .chartYScale(domain: 0...(Double(day.groups.map(\.persons).max() ?? 1) * 1.3))
            .chartXAxis {
                AxisMarks { _ in AxisValueLabel().font(.title3.weight(.semibold)).foregroundStyle(Color.white) }
            }
            .chartYAxis {
                AxisMarks(position: .leading) { value in
                    AxisGridLine().foregroundStyle(Color.white.opacity(0.07))
                    AxisValueLabel {
                        if let n = value.as(Int.self) { Text(Format.number(n)).foregroundStyle(Brand.textDim) }
                    }
                }
            }
            if dataset.days.count > 1 {
                Text(AnalyticsStrings.uniqueAcrossDays(Privacy.text(dataset.festival.uniqueAttendance), dataset.days.count))
                    .font(.callout).foregroundStyle(Brand.textDim)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .liquidGlass(cornerRadius: 26)
        .growsInOnAppear($grow)
    }
}
