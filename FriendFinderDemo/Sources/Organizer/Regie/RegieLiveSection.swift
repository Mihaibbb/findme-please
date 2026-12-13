import Charts
import SwiftUI

/// LIVE: the phone version of the desktop's "Live" page. Same blocks, one column: the big number,
/// the heat grid, the day's curve, the places now. The playback bar is pinned by `RegieHomeScreen`.
struct RegieLiveSection: View {
    @ObservedObject var store: RegieStore
    let dataset: AnalyticsDataset
    let day: DayData

    var body: some View {
        VStack(spacing: 16) {
            RegieBigNumberCard(store: store, dataset: dataset, day: day)
            RegieAlertsCard(store: store, dataset: dataset, day: day).id("regieAlerts")
            RegieHeatCard(store: store, dataset: dataset, day: day)
            RegieCurveCard(store: store, day: day)
            RegiePlacesNowCard(store: store, dataset: dataset, day: day)
        }
    }
}

// MARK: - The big number

private struct RegieBigNumberCard: View {
    @ObservedObject var store: RegieStore
    let dataset: AnalyticsDataset
    let day: DayData

    var body: some View {
        let now = day.present(at: store.minute)
        RegieCard {
            HStack(spacing: 8) {
                Circle().fill(Color.white).frame(width: 8, height: 8).accessibilityHidden(true)
                Text(AnalyticsStrings.liveBadge).ffLabel(large: true).foregroundStyle(Color.white)
                Spacer(minLength: 0)
                Text(Format.clock(Int(store.minute))).ffLabel(large: true).foregroundStyle(ShellPalette.onHeroSecondary)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(Privacy.text(now))
                    .ffNumeric(64, relativeTo: .largeTitle)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Text(AnalyticsStrings.peopleNow)
                    .font(.headline)
                    .foregroundStyle(ShellPalette.onHeroSecondary)
            }
            .accessibilityElement(children: .combine)
            VStack(alignment: .leading, spacing: 2) {
                Text(AnalyticsStrings.ofCame(Privacy.text(day.attendance)))
                if dataset.days.count > 1 {
                    Text(AnalyticsStrings.uniqueAcrossDays(Privacy.text(dataset.festival.uniqueAttendance), dataset.days.count))
                }
            }
            .font(.footnote)
            .foregroundStyle(ShellPalette.onHeroSecondary)
        }
    }
}

// MARK: - The heat map

private struct RegieHeatCard: View {
    @ObservedObject var store: RegieStore
    let dataset: AnalyticsDataset
    let day: DayData

    var body: some View {
        let counts = day.heat(at: store.minute)
        RegieCard {
            RegieCardTitle(title: AnalyticsStrings.heatTitle,
                           subtitle: "\(AnalyticsStrings.heatSubtitle) · \(AnalyticsStrings.cellSize(Int(dataset.grid.cellMeters)))")
            RegieHeatMap(dataset: dataset, day: day, counts: counts, maximum: maximum)
            RegieHallLegend(dataset: dataset)
            RegieHeatLegend(maximum: maximum)
        }
    }

    /// The busiest cell of the whole day: the scale does not move while playing.
    private var maximum: Int { day.heat.flatMap { $0 }.max() ?? Privacy.minimumShown + 1 }
}

// MARK: - The day's curve

private struct RegieCurveCard: View {
    @ObservedObject var store: RegieStore
    let day: DayData

    var body: some View {
        RegieCard {
            RegieCardTitle(title: AnalyticsStrings.curveTitle,
                           subtitle: AnalyticsStrings.peak(Privacy.text(day.peakPresent), Format.clock(day.peakMinute)))
            Chart {
                ForEach(0..<day.bucketCount, id: \.self) { k in
                    LineMark(x: .value("Ora", day.minute(ofBucket: k)), y: .value("Persoane", day.present[k]),
                             series: .value("s", "zi"))
                        .interpolationMethod(.catmullRom)
                        .foregroundStyle(Color.white.opacity(0.35))
                }
                ForEach(Array(playedPoints.enumerated()), id: \.offset) { _, point in
                    AreaMark(x: .value("Ora", point.minute), y: .value("Persoane", point.people), series: .value("s", "trecut"))
                        .interpolationMethod(.catmullRom)
                        .foregroundStyle(Color.white.opacity(0.10))
                    LineMark(x: .value("Ora", point.minute), y: .value("Persoane", point.people), series: .value("s", "trecut-linie"))
                        .interpolationMethod(.catmullRom)
                        .foregroundStyle(ShellPalette.accent)
                        .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round))
                }
                PointMark(x: .value("Ora", day.peakMinute), y: .value("Persoane", day.peakPresent))
                    .symbolSize(70)
                    .foregroundStyle(Color.white)
                RuleMark(x: .value("Acum", store.minute))
                    .foregroundStyle(Color.white.opacity(0.85))
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
            }
            .chartXScale(domain: Double(day.openMinute)...Double(day.closeMinute))
            .chartYScale(domain: 0...(Double(day.peakPresent) * 1.18))
            .chartXAxis {
                AxisMarks(values: Array(stride(from: Double(day.openMinute) + 120, through: Double(day.closeMinute) - 120, by: 240))) { value in
                    AxisGridLine().foregroundStyle(Color.white.opacity(0.08))
                    AxisValueLabel {
                        if let minute = value.as(Double.self) {
                            Text(Format.clock(Int(minute))).foregroundStyle(ShellPalette.onHeroSecondary)
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine().foregroundStyle(Color.white.opacity(0.08))
                    AxisValueLabel {
                        if let n = value.as(Int.self) { Text(Format.number(n)).foregroundStyle(ShellPalette.onHeroSecondary) }
                    }
                }
            }
            .frame(height: 200)
            .clipped()
            .accessibilityLabel(AnalyticsStrings.curveTitle)
            .accessibilityValue(AnalyticsStrings.peak(Privacy.text(day.peakPresent), Format.clock(day.peakMinute)))
        }
    }

    /// The buckets up to the cursor, and the cursor's own value, so the filled part grows with the clock.
    private var playedPoints: [(minute: Double, people: Double)] {
        var points: [(minute: Double, people: Double)] = []
        for k in 0..<day.bucketCount where Double(day.minute(ofBucket: k)) <= store.minute {
            points.append((minute: Double(day.minute(ofBucket: k)), people: Double(day.present[k])))
        }
        points.append((minute: store.minute, people: Double(day.present(at: store.minute))))
        return points
    }
}

// MARK: - Places now

private struct RegiePlacesNowCard: View {
    @ObservedObject var store: RegieStore
    let dataset: AnalyticsDataset
    let day: DayData

    var body: some View {
        let counts = day.occupancy(at: store.minute)
        let rows = Array(dataset.places.indices.map { (index: $0, count: counts[$0]) }.sorted { $0.count > $1.count }.prefix(6))
        let maximum = max(rows.first?.count ?? 1, 1)
        RegieCard {
            RegieCardTitle(title: AnalyticsStrings.placesNowTitle)
            VStack(spacing: 14) {
                ForEach(rows, id: \.index) { row in
                    let place = dataset.places[row.index]
                    HStack(spacing: 12) {
                        Image(systemName: regiePlaceSymbol(place.kind))
                            .frame(width: 24)
                            .foregroundStyle(ShellPalette.onHeroSecondary)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(place.name).font(.body.weight(.semibold)).lineLimit(1)
                                Spacer(minLength: 4)
                                Text(Privacy.text(row.count))
                                    .font(.body.weight(.bold).monospacedDigit())
                                    .foregroundStyle(Privacy.isShown(row.count) ? Color.white : ShellPalette.onHeroSecondary)
                            }
                            GeometryReader { proxy in
                                Capsule().fill(Color.white.opacity(0.10))
                                    .overlay(alignment: .leading) {
                                        Capsule().fill(Color.white.opacity(0.85))
                                            .frame(width: Privacy.isShown(row.count)
                                                   ? max(4, proxy.size.width * Double(row.count) / Double(maximum)) : 0)
                                    }
                            }
                            .frame(height: 5)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}
