import SwiftUI

/// "Trafic": where the festival is busy, as numbers. A ranked list of the places of the venue,
/// bars, stages, food, entrances and toilets, read from the same simulated crowd as the live map
/// at the same simulated minute.
///
/// DEMO DATA, and the page says so. Waits and visits are a model, not a measurement. The
/// organizer sees numbers, never persons (decision 42): a place with fewer than 10 people shows
/// "sub 10". See docs/DECISIONS.md 110.
struct TrafficScreen: View {
    @Bindable var model: CrowdMapModel
    let close: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        OrganizerSectionPage(title: TrafficStrings.sectionTraffic, model: model, close: close) {
            VStack(spacing: 0) {
                clockBar
                ScrollViewReader { proxy in
                    ScrollView {
                        content
                            .padding(.horizontal, 16)
                            .padding(.top, 4)
                            .padding(.bottom, 24)
                    }
                    #if DEBUG
                    .task {
                        guard CrowdMapDebug.scrollsToEnd else { return }
                        try? await Task.sleep(for: .milliseconds(1500))
                        withAnimation { proxy.scrollTo("traffic-end", anchor: .bottom) }
                    }
                    #endif
                }
            }
        }
    }

    // MARK: Clock

    private var clockBar: some View {
        HStack(spacing: 10) {
            Button { model.togglePlaying() } label: {
                Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.primary)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.ffFloatingCircle())
            .accessibilityLabel(model.isPlaying ? TrafficStrings.pause : TrafficStrings.play)
            VStack(alignment: .leading, spacing: 0) {
                Text("\(TrafficStrings.simulatedClock) \(CrowdClock.text(minute: model.minute))")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Slider(value: Binding(get: { Double(model.minute) }, set: { model.stopPlaying(); model.minute = Int($0) }),
                       in: 0...Double(CrowdField.minuteCount - 1))
                    .accessibilityLabel(TrafficStrings.simulatedClock)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        let traffic = model.traffic
        let minute = model.minute
        let ranked = traffic.ranked(minute: minute).map { traffic.places[$0] }
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                DemoBadge()
                Spacer(minLength: 0)
            }
            Text(TrafficStrings.trafficDemoNote)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            tiles(traffic: traffic, minute: minute)
            alertBanner(traffic: traffic, minute: minute)
            Text(TrafficStrings.listTitle)
                .font(.headline.weight(.bold))
                .padding(.top, 4)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 10) {
                ForEach(ranked) { place in
                    TrafficRow(traffic: traffic, place: place, minute: minute)
                }
            }
            .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: ranked.map(\.id))
            Text("\(TrafficStrings.trafficFootnote) \(TrafficStrings.mostVisitedNote)")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .id("traffic-end")
        }
    }

    // MARK: Top numbers

    private func tiles(traffic: CrowdTraffic, minute: Int) -> some View {
        let busiest = traffic.busiest(minute: minute)
        let visited = traffic.mostVisited(minute: minute)
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
        return layout {
            tile(TrafficStrings.statNow) {
                CountUpText(value: model.totalNow, suppressBelow: nil)
                    .font(.title.weight(.heavy))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            } sub: {
                TrafficStrings.peopleSimulated
            }
            tile(TrafficStrings.statBusiest) {
                Text(busiest.map { traffic.places[$0].name } ?? TrafficStrings.nobody)
                    .font(.headline.weight(.heavy))
                    .lineLimit(3)
                    .minimumScaleFactor(0.8)
                    .fixedSize(horizontal: false, vertical: true)
            } sub: {
                busiest.map { TrafficStrings.fullShort(TrafficFormat.percent(traffic.fill($0, minute: minute))) } ?? " "
            }
            tile(TrafficStrings.statVisited) {
                Text(visited.map { traffic.places[$0].name } ?? TrafficStrings.nobody)
                    .font(.headline.weight(.heavy))
                    .lineLimit(3)
                    .minimumScaleFactor(0.8)
                    .fixedSize(horizontal: false, vertical: true)
            } sub: {
                visited.map { TrafficStrings.visitsShort(TrafficFormat.people(traffic.visitsToday($0, minute: minute))) } ?? " "
            }
        }
    }

    private func tile<Value: View>(_ label: String, @ViewBuilder value: () -> Value, sub: () -> String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label.uppercased())
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            value()
            Text(sub())
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .trafficCard(padding: 12)
        .accessibilityElement(children: .combine)
    }

    // MARK: Alert

    @ViewBuilder
    private func alertBanner(traffic: CrowdTraffic, minute: Int) -> some View {
        if let index = traffic.alert(minute: minute) {
            let place = traffic.places[index]
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.title3)
                    .foregroundStyle(.red)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(TrafficStrings.alert(place.name, advice: TrafficStrings.advice(place.kind)))
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.primary)
                    Text(TrafficStrings.alertDetail(TrafficFormat.percent(traffic.fill(index, minute: minute))))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .trafficCard(fill: Color.red.opacity(0.14))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.red.opacity(0.6), lineWidth: 1))
            .accessibilityElement(children: .combine)
            .transition(.opacity.combined(with: .move(edge: .top)))
        } else {
            OrganizerNote(text: TrafficStrings.calm, systemImage: "checkmark.circle", tint: .green)
        }
    }
}

// MARK: Row

/// One place: people now, how full, the last 30 minutes, the wait, the visits today.
struct TrafficRow: View {
    let traffic: CrowdTraffic
    let place: TrafficPlace
    let minute: Int
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let count = traffic.count(place.index, minute: minute)
        let hidden = count < TrafficRules.minimumShown
        let fill = hidden ? 0 : traffic.fill(place.index, minute: minute)
        let visits = traffic.visitsToday(place.index, minute: minute)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: place.kind.symbol)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(Color.accentColor.gradient, in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(place.name)
                        .font(.headline.weight(.bold))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(TrafficStrings.kind(place.kind))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 0) {
                    CountUpText(value: count)
                        .font(.title2.weight(.heavy))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    if !hidden {
                        Text(TrafficStrings.peopleNow)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            chartLine(fill: fill, hidden: hidden)
            footer(hidden: hidden, visits: visits)
        }
        .trafficCard()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText(count: count, fill: fill, visits: visits))
    }

    private func chartLine(fill: Double, hidden: Bool) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .bottom, spacing: 14))
        return layout {
            VStack(alignment: .leading, spacing: 4) {
                TrafficFillBar(fill: fill)
                    .animation(.smooth(duration: 0.3), value: fill)
                Text(hidden ? TrafficStrings.trendUnder : TrafficStrings.fullShort(TrafficFormat.percent(fill)))
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 2) {
                TrafficSparkline(values: hidden ? [0, 0] : traffic.trend(place.index, minute: minute))
                    .frame(width: dynamicTypeSize.isAccessibilitySize ? nil : 96)
                Text(TrafficStrings.trend)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func footer(hidden: Bool, visits: Int) -> some View {
        let visitsText = TrafficStrings.visitsToday(TrafficFormat.people(visits))
        if let wait = traffic.waitMinutes(place.index, minute: minute) {
            let waitText = wait < 1 ? TrafficStrings.noQueue : TrafficStrings.queue(wait)
            Text("\(Text(waitText).fontWeight(.semibold)) (\(TrafficStrings.queueModel)) · \(visitsText)")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text(visitsText)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func accessibilityText(count: Int, fill: Double, visits: Int) -> String {
        var parts = [place.name, TrafficStrings.kind(place.kind), "\(TrafficFormat.people(count)) \(TrafficStrings.peopleNow)"]
        if count >= TrafficRules.minimumShown { parts.append(TrafficStrings.fullShort(TrafficFormat.percent(fill))) }
        if let wait = traffic.waitMinutes(place.index, minute: minute) {
            parts.append(wait < 1 ? TrafficStrings.noQueue : "\(TrafficStrings.queue(wait)), \(TrafficStrings.queueModel)")
        }
        parts.append(TrafficStrings.visitsToday(TrafficFormat.people(visits)))
        return parts.joined(separator: ", ")
    }
}
