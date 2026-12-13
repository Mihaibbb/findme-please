import Charts
import RegieCore
import SwiftUI

/// "Live": how many are in the festival now, the day's curve and its peak, the crowd cells over
/// the venue with playback over time.
struct LiveView: View {
    @ObservedObject var store: AnalyticsStore

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            PageHeader(section: .live, eyebrow: AnalyticsStrings.liveEyebrow, title: AnalyticsStrings.liveTitle, store: store) { EmptyView() }
            if let dataset = store.dataset, let day = store.day {
                HStack(alignment: .top, spacing: 16) {
                    HeatCard(store: store, dataset: dataset, day: day)
                    VStack(spacing: 16) {
                        BigNumberCard(store: store, dataset: dataset, day: day)
                            .frame(height: 176)
                        CurveCard(store: store, day: day)
                            .frame(minHeight: 170)
                        PlacesNowCard(store: store, dataset: dataset, day: day)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(width: 470)
                }
                .frame(maxHeight: .infinity)
                ScrubberBar(store: store, day: day)
            } else {
                LoadFailure(store: store)
            }
        }
    }
}

struct LoadFailure: View {
    @ObservedObject var store: AnalyticsStore

    var body: some View {
        Text(store.loadError ?? "")
            .foregroundStyle(Brand.danger)
            .glassCard()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - The big number

private struct BigNumberCard: View {
    @ObservedObject var store: AnalyticsStore
    let dataset: AnalyticsDataset
    let day: DayData
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let now = day.present(at: store.minute)
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Privacy.text(now))
                    .font(.system(size: 78, weight: .heavy, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                    .shadow(color: Brand.accent.opacity(0.7), radius: 22)
                    .contentTransition(.numericText(value: Double(now)))
                    .animation(reduceMotion ? nil : .smooth, value: now)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Text(AnalyticsStrings.peopleNow).font(.title3.weight(.semibold)).foregroundStyle(Brand.accentSoft)
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 6) {
                HStack(spacing: 8) {
                    LiveDot(isPlaying: store.isPlaying)
                    Text(AnalyticsStrings.liveBadge).font(.caption.weight(.heavy)).tracking(2).foregroundStyle(Brand.live)
                    Text(Format.clock(Int(store.minute))).font(.callout.weight(.semibold).monospacedDigit()).foregroundStyle(Brand.textDim)
                }
                Spacer(minLength: 0)
                Text(AnalyticsStrings.ofCame(Privacy.text(day.attendance)))
                    .font(.callout).foregroundStyle(Brand.textDim).multilineTextAlignment(.trailing)
                if dataset.days.count > 1 {
                    Text(AnalyticsStrings.uniqueAcrossDays(Privacy.text(dataset.festival.uniqueAttendance), dataset.days.count))
                        .font(.callout).foregroundStyle(Brand.textDim).multilineTextAlignment(.trailing)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .glassCard(padding: 18, cornerRadius: 26, highlighted: true)
        .accessibilityElement(children: .combine)
    }
}

/// The green dot of "LIVE": breathes while the replay plays.
private struct LiveDot: View {
    let isPlaying: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let dot = Circle().fill(Brand.live).frame(width: 10, height: 10).shadow(color: Brand.live.opacity(0.9), radius: 5)
        if isPlaying && !reduceMotion {
            PhaseAnimator([false, true]) { phase in
                dot.scaleEffect(phase ? 1.35 : 0.85).opacity(phase ? 1 : 0.6)
            } animation: { _ in .easeInOut(duration: 0.7) }
        } else {
            dot
        }
    }
}

// MARK: - The day's curve

private struct CurveCard: View {
    @ObservedObject var store: AnalyticsStore
    let day: DayData
    @State private var reveal = 0.0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            CardTitle(title: AnalyticsStrings.curveTitle,
                      subtitle: AnalyticsStrings.peak(Privacy.text(day.peakPresent), Format.clock(day.peakMinute)))
            Chart {
                ForEach(0..<day.bucketCount, id: \.self) { k in
                    LineMark(x: .value("Ora", day.minute(ofBucket: k)), y: .value("Persoane", day.present[k]), series: .value("s", "zi"))
                        .interpolationMethod(.catmullRom)
                        .foregroundStyle(Brand.accentSoft.opacity(0.35))
                }
                ForEach(Array(playedPoints.enumerated()), id: \.offset) { _, point in
                    AreaMark(x: .value("Ora", point.minute), y: .value("Persoane", point.people), series: .value("s", "trecut"))
                        .interpolationMethod(.catmullRom)
                        .foregroundStyle(LinearGradient(colors: [Brand.accentLight.opacity(0.75), Brand.accent.opacity(0.05)], startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("Ora", point.minute), y: .value("Persoane", point.people), series: .value("s", "trecut-linie"))
                        .interpolationMethod(.catmullRom)
                        .foregroundStyle(Brand.accentLight)
                        .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round))
                }
                PointMark(x: .value("Ora", day.peakMinute), y: .value("Persoane", day.peakPresent))
                    .symbolSize(90)
                    .foregroundStyle(Brand.warning)
                    .annotation(position: .top, spacing: 4) {
                        Text("vârf").font(.caption.weight(.bold)).foregroundStyle(Brand.warning)
                    }
                RuleMark(x: .value("Acum", store.minute))
                    .foregroundStyle(Color.white.opacity(0.8))
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
            }
            .chartXScale(domain: Double(day.openMinute)...Double(day.closeMinute))
            .chartYScale(domain: 0...(Double(day.peakPresent) * 1.18))
            .chartXAxis {
                AxisMarks(values: .stride(by: 120)) { value in
                    AxisGridLine().foregroundStyle(Color.white.opacity(0.07))
                    AxisValueLabel {
                        if let minute = value.as(Int.self) { Text(Format.clock(minute)).foregroundStyle(Brand.textDim) }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading) { value in
                    AxisGridLine().foregroundStyle(Color.white.opacity(0.07))
                    AxisValueLabel {
                        if let n = value.as(Int.self) { Text(Format.number(n)).foregroundStyle(Brand.textDim) }
                    }
                }
            }
            .mask(alignment: .leading) {
                GeometryReader { proxy in
                    Rectangle().frame(width: proxy.size.width * reveal)
                }
            }
            .growsInOnAppear($reveal)
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .liquidGlass(cornerRadius: 26)
    }

    /// The buckets up to the cursor, and the cursor's own value, so the filled part grows with the clock.
    private var playedPoints: [(minute: Double, people: Double)] {
        var points: [(Double, Double)] = []
        for k in 0..<day.bucketCount where Double(day.minute(ofBucket: k)) <= store.minute {
            points.append((Double(day.minute(ofBucket: k)), Double(day.present[k])))
        }
        points.append((store.minute, Double(day.present(at: store.minute))))
        return points.map { (minute: $0.0, people: $0.1) }
    }
}

// MARK: - The heat map

private struct HeatCard: View {
    @ObservedObject var store: AnalyticsStore
    let dataset: AnalyticsDataset
    let day: DayData

    var body: some View {
        let counts = day.heat(at: store.minute)
        VStack(alignment: .leading, spacing: 8) {
            CardTitle(title: AnalyticsStrings.heatTitle,
                      subtitle: "\(AnalyticsStrings.heatSubtitle) · \(AnalyticsStrings.cellSize(Int(dataset.grid.cellMeters)))")
            HeatMapView(dataset: dataset, day: day, counts: counts, maximum: maximum)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            HeatLegend(maximum: maximum)
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .liquidGlass(cornerRadius: 26)
    }

    /// The busiest cell of the whole day: the scale does not move while playing.
    private var maximum: Int { day.heat.flatMap { $0 }.max() ?? Privacy.minimumShown + 1 }
}

private struct HeatLegend: View {
    let maximum: Int

    var body: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 4)
                .strokeBorder(Color.white.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                .frame(width: 20, height: 14)
            Text(AnalyticsStrings.belowTen).font(.callout).foregroundStyle(Brand.textDim)
            Text(AnalyticsStrings.legendLow).font(.callout.monospacedDigit()).foregroundStyle(Brand.textDim).padding(.leading, 8)
            HeatColor.gradient.frame(height: 10).clipShape(Capsule()).frame(maxWidth: 220)
            Text(Format.number(maximum)).font(.callout.monospacedDigit()).foregroundStyle(Brand.textDim)
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Places now

private struct PlacesNowCard: View {
    @ObservedObject var store: AnalyticsStore
    let dataset: AnalyticsDataset
    let day: DayData
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let counts = day.occupancy(at: store.minute)
        let rows = Array(dataset.places.indices.map { (index: $0, count: counts[$0]) }.sorted { $0.count > $1.count }.prefix(6))
        let maximum = max(rows.first?.count ?? 1, 1)
        VStack(alignment: .leading, spacing: 10) {
            CardTitle(title: AnalyticsStrings.placesNowTitle)
            VStack(spacing: 8) {
                ForEach(rows, id: \.index) { row in
                    let place = dataset.places[row.index]
                    HStack(spacing: 10) {
                        Image.place(place.kind).frame(width: 22).foregroundStyle(Brand.accentSoft)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(place.name).font(.body.weight(.semibold)).lineLimit(1)
                                Spacer(minLength: 4)
                                Text(Privacy.text(row.count))
                                    .font(.body.weight(.bold).monospacedDigit())
                                    .foregroundStyle(Privacy.isShown(row.count) ? Color.white : Brand.textFaint)
                                    .contentTransition(.numericText(value: Double(row.count)))
                            }
                            GeometryReader { proxy in
                                Capsule().fill(Color.white.opacity(0.08))
                                    .overlay(alignment: .leading) {
                                        Capsule().fill(Brand.buttonGradient)
                                            .frame(width: Privacy.isShown(row.count) ? max(4, proxy.size.width * Double(row.count) / Double(maximum)) : 0)
                                    }
                            }
                            .frame(height: 5)
                        }
                    }
                }
            }
            .animation(reduceMotion ? nil : .smooth, value: rows.map(\.index))
            .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: rows.map(\.count))
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .liquidGlass(cornerRadius: 26)
    }
}

// MARK: - The scrubber

private struct ScrubberBar: View {
    @ObservedObject var store: AnalyticsStore
    let day: DayData

    var body: some View {
        HStack(spacing: 16) {
            Button {
                store.togglePlaying()
            } label: {
                Label(store.isPlaying ? AnalyticsStrings.pause : AnalyticsStrings.play,
                      systemImage: store.isPlaying ? "pause.fill" : "play.fill")
                    .font(.body.weight(.bold))
                    .frame(width: 96)
            }
            .buttonStyle(GlowButtonStyle())
            Text(Format.clock(day.openMinute)).font(.callout.monospacedDigit()).foregroundStyle(Brand.textDim)
            Slider(value: Binding(get: { store.minute }, set: { store.seek(to: $0) }),
                   in: day.minuteRange, step: 1)
                .accessibilityLabel(AnalyticsStrings.timeline)
            Text(Format.clock(day.closeMinute)).font(.callout.monospacedDigit()).foregroundStyle(Brand.textDim)
            Text(Format.clock(Int(store.minute)))
                .font(.title3.weight(.bold).monospacedDigit())
                .frame(width: 66)
            GlassSegmented(options: [6.0, 12.0, 30.0], selection: $store.speed) { "×\(Int($0 / 6))" }
                .frame(width: 150)
                .help(AnalyticsStrings.speedLabel)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .liquidGlass(cornerRadius: 26)
    }
}
