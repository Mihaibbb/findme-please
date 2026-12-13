import SwiftUI

/// How a card is drawn: live in the story (animated, counting up) or as the image that is shared
/// (final state at once, no animation, nothing that needs a material or a timer).
enum WrappedMode: Equatable {
    case live
    case share
}

/// One Wrapped card. The same view draws the card on screen and the image that is shared, so
/// what is shared is what the person saw. The shared image is 390 x 693 points rendered at 2.77x
/// (1080 x 1920), with the festival's brand band at the bottom; it keeps clear of the top and
/// the bottom of the frame, where a story app lays its own controls.
struct WrappedCardView: View {
    let card: WrappedCard
    let position: Int
    let count: Int
    var brand: FestivalBrand = .active
    var mode: WrappedMode = .live

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 0 while nothing is shown; one more for each line that has appeared.
    @State private var step = 0
    /// The number as it counts up toward `card.value`.
    @State private var shown = 0.0
    @State private var popped = false
    @State private var barsGrown = false
    @State private var chartStart = Date.distantFuture

    private var isStatic: Bool { mode == .share || reduceMotion }
    private func revealed(_ n: Int) -> Bool { isStatic || step >= n }
    private var shownValue: Double { isStatic ? card.value : shown }
    private var highlight: Color { ShellPalette.wrappedHighlight[position % ShellPalette.wrappedHighlight.count] }
    private var isShare: Bool { mode == .share }
    /// The sentence under the number: the shared image never carries a friend's name.
    private var detailText: String { isShare ? (card.shareDetail ?? card.detail) : card.detail }

    var body: some View {
        ZStack {
            WrappedBackground()
            VStack(alignment: .leading, spacing: isShare ? 12 : 14) {
                Spacer(minLength: isShare ? 48 : 96)
                if isShare {
                    Label(card.kicker, systemImage: card.symbol)
                        .font(.system(size: 19, weight: .medium, design: .monospaced)).tracking(1.9).textCase(.uppercase)
                        .foregroundStyle(ShellPalette.onHero)
                        .labelStyle(KickerLabelStyle(color: ShellPalette.onHero))
                } else {
                    symbol
                    Text(card.kicker)
                        .font(.system(size: 19, weight: .medium, design: .monospaced)).tracking(1.9).textCase(.uppercase)
                        .foregroundStyle(ShellPalette.onHeroSecondary)
                        .modifier(Appear(shown: revealed(1), offset: 14))
                }
                bigValue
                    .modifier(Appear(shown: revealed(2), offset: 22))
                if !detailText.isEmpty {
                    Text(detailText)
                        .font(.system(size: isShare ? 20 : 21, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                        .modifier(Appear(shown: revealed(3), offset: 16))
                }
                extras
                    .modifier(Appear(shown: revealed(4), offset: 18))
                    .layoutPriority(card.kind == .map ? 1 : 0)
                if !card.footnote.isEmpty && !(isShare && (card.kind == .group || card.kind == .map)) {
                    Text(card.footnote)
                        .font(.system(size: isShare ? 16 : 17, weight: .medium, design: .rounded))
                        .foregroundStyle(ShellPalette.onHeroSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .modifier(Appear(shown: revealed(5), offset: 12))
                }
                Spacer(minLength: isShare ? 6 : 12)
                if isShare {
                    WrappedBrandBand(brand: brand, isDemo: card.isDemo)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    footer
                }
            }
            .padding(.horizontal, 28)
            .padding(.bottom, isShare ? Self.shareBottomInset : 24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .environment(\.colorScheme, .dark)
        .task { await play() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    // MARK: Parts

    /// Instagram keeps its own controls in the bottom 252 px of a 1920 px story; the brand band
    /// sits above that: 252 px at the 390 pt layout (1080 px) is 91 pt.
    static let shareBottomInset: CGFloat = 91

    /// ONE accent element per card, and it is the data (a bar, the chart's peak, the route), so the
    /// symbol is white.
    @ViewBuilder
    private var symbol: some View {
        let image = Image(systemName: card.symbol)
            .font(.system(size: 60, weight: .semibold))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(ShellPalette.onHero)
        if isStatic {
            image
        } else {
            image.keyframeAnimator(initialValue: Pop(), trigger: popped) { content, value in
                content
                    .scaleEffect(value.scale)
                    .rotationEffect(.degrees(value.rotation))
                    .opacity(value.opacity)
            } keyframes: { _ in
                KeyframeTrack(\.scale) { SpringKeyframe(1, duration: 0.7, spring: .bouncy(duration: 0.7, extraBounce: 0.25)) }
                KeyframeTrack(\.rotation) { SpringKeyframe(0, duration: 0.8, spring: .bouncy(duration: 0.8, extraBounce: 0.2)) }
                KeyframeTrack(\.opacity) { LinearKeyframe(1, duration: 0.25) }
            }
        }
    }

    @ViewBuilder
    private var bigValue: some View {
        bigValueContent.foregroundStyle(ShellPalette.onHero)
    }

    @ViewBuilder
    private var bigValueContent: some View {
        switch card.style {
        case .text:
            Text(card.title)
                .font(FFFont.display(isShare ? 40 : 42)).tracking(-1.2).textCase(.uppercase).minimumScaleFactor(0.6)
                .minimumScaleFactor(0.6)
                .fixedSize(horizontal: false, vertical: true)
        default:
            VStack(alignment: .leading, spacing: 4) {
                if !card.title.isEmpty {
                    Text(card.title)
                        .font(FFFont.display(34)).tracking(-1).textCase(.uppercase).minimumScaleFactor(0.6)
                        .minimumScaleFactor(0.6)
                        .lineLimit(2)
                }
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(WrappedStory.text(shownValue, style: card.style))
                        .font(FFFont.numeric(card.title.isEmpty ? (isShare ? 64 : 80) : (isShare ? 48 : 52)))
                        .monospacedDigit()
                        .contentTransition(.numericText(value: shownValue))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                    if !card.unit.isEmpty {
                        Text(card.unit)
                            .font(FFFont.heading(24))
                            .foregroundStyle(ShellPalette.onHero)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var extras: some View {
        switch card.kind {
        case .nights: peakChart
        case .sets: placeBars
        case .group: groupRows
        case .map: mapExtras
        case .presale: if !isShare { Color.clear.frame(height: 72) }
        }
    }

    private var placeBars: some View {
        let shownBars = Array(card.bars.prefix(isShare ? 3 : 4))
        let top = Double(shownBars.map(\.minutes).max() ?? 1)
        return VStack(alignment: .leading, spacing: isShare ? 8 : 10) {
            ForEach(Array(shownBars.enumerated()), id: \.offset) { index, bar in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(bar.name).font(.system(size: 17, weight: .semibold, design: .rounded))
                        Spacer()
                        Text(WrappedStory.duration(bar.minutes))
                            .font(.system(size: 17, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                    }
                    BarFill(fraction: Double(bar.minutes) / top, color: index == 0 ? highlight : ShellPalette.onHeroSecondary, grown: isStatic || barsGrown, delay: Double(index) * 0.12)
                }
            }
        }
        .foregroundStyle(.white)
    }

    /// The friends by time near, closest first: the friend's disc (initials on the colour the app
    /// shows) and a bar. The discs pop in one after the other with the bars.
    private var groupRows: some View {
        let ties = Array(card.ties.prefix(isShare ? 3 : 4))
        let top = Double(max(1, ties.map(\.minutes).max() ?? 1))
        let discSize: CGFloat = isShare ? 34 : 38
        return VStack(alignment: .leading, spacing: isShare ? 8 : 10) {
            ForEach(Array(ties.enumerated()), id: \.offset) { index, tie in
                let isIn = isStatic || barsGrown
                HStack(spacing: 10) {
                    AvatarDisc(initials: tie.initials, color: FriendSearchPalette.color(at: tie.colorIndex), isOld: false, size: discSize)
                        .scaleEffect(isIn ? 1 : 0.2)
                        .opacity(isIn ? 1 : 0)
                        .animation(.bouncy(duration: 0.6).delay(Double(index) * 0.14), value: barsGrown)
                    BarFill(fraction: Double(tie.minutes) / top, color: index == 0 ? highlight : ShellPalette.onHeroSecondary, grown: isIn, delay: Double(index) * 0.14 + 0.05)
                    Text(WrappedStory.duration(tie.minutes))
                        .font(.system(size: 17, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .frame(minWidth: 78, alignment: .trailing)
                }
            }
        }
        .foregroundStyle(.white)
    }

    /// The venue with the places joined in the order of the visit, in a `Canvas`; without a venue
    /// or places it falls back to the bars of the places.
    @ViewBuilder
    private var mapExtras: some View {
        if let map = card.map {
            VStack(alignment: .leading, spacing: 8) {
                Group {
                    if isStatic {
                        WrappedMapView(map: map, highlight: highlight, elapsed: 99, large: isShare)
                    } else {
                        TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                            WrappedMapView(map: map, highlight: highlight, elapsed: context.date.timeIntervalSince(chartStart), large: false)
                        }
                    }
                }
                .frame(minHeight: isShare ? 170 : 230, maxHeight: isShare ? 220 : 230)
                Text(map.stops.map { "\($0.number) \($0.name)" }.joined(separator: "  ·  "))
                    .font(.system(size: isShare ? 14 : 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(ShellPalette.onHero)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            placeBars
        }
    }

    /// The festival's people hour by hour, drawn in a `Canvas`: the bars grow one after the
    /// other and the peak glows. Static: the final picture at once.
    private var peakChart: some View {
        Group {
            if isStatic {
                PeakChart(card: card, highlight: highlight, elapsed: 99, large: isShare)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                    PeakChart(card: card, highlight: highlight, elapsed: context.date.timeIntervalSince(chartStart), large: false)
                }
            }
        }
        .frame(height: isShare ? 110 : 170)
        .accessibilityHidden(true)
    }

    private var footer: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(ShellStrings.wrappedFooter(brand.festivalName).uppercased())
                .font(.system(size: 13, weight: .medium, design: .monospaced)).tracking(1.3)
                .tracking(2)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Spacer()
            Text("\(ShellStrings.wrappedPrivacy)")
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 190, alignment: .trailing)
        }
        .foregroundStyle(ShellPalette.onHeroSecondary)
        .overlay(alignment: .top) {
            if card.isDemo {
                Text(ShellStrings.wrappedMockNote)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.8))
                    .offset(y: -20)
            }
        }
    }

    private var accessibilityText: String {
        var parts = [card.kicker]
        if card.style == .text { parts.append(card.title) } else {
            if !card.title.isEmpty { parts.append(card.title) }
            parts.append("\(WrappedStory.text(card.value, style: card.style)) \(card.unit)")
        }
        parts.append(detailText)
        parts.append(card.footnote)
        parts.append(contentsOf: card.ties.map { "\(isShare ? $0.initials : $0.name): \(WrappedStory.duration($0.minutes))" })
        if let map = card.map {
            parts.append("\(ShellStrings.wrappedMapLegend): " + map.stops.map { "\($0.number) \($0.name)" }.joined(separator: ", "))
        }
        if card.isDemo { parts.append(ShellStrings.wrappedMockNote) }
        return parts.filter { !$0.isEmpty }.joined(separator: ". ")
    }

    // MARK: Entrance

    private struct Pop {
        var scale = 0.2
        var rotation = -24.0
        var opacity = 0.0
    }

    /// The entrance: the symbol pops, the lines come one after the other, the number counts up,
    /// the bars grow. With Reduce Motion, or when shared, everything is there from the start.
    private func play() async {
        guard !isStatic else { shown = card.value; return }
        popped = true
        try? await Task.sleep(for: .milliseconds(180))
        for next in 1...5 {
            guard !Task.isCancelled else { return }
            withAnimation(.smooth(duration: 0.45)) { step = next }
            if next == 2 { Task { await countUp() } }
            if next == 4 {
                chartStart = Date()
                withAnimation(.smooth(duration: 0.6)) { barsGrown = true }
            }
            try? await Task.sleep(for: .milliseconds(next == 2 ? 520 : 260))
        }
    }

    private func countUp() async {
        let steps = 18
        for i in 1...steps {
            guard !Task.isCancelled else { return }
            let t = Double(i) / Double(steps)
            let eased = 1 - pow(1 - t, 3)
            withAnimation(.smooth(duration: 0.12)) { shown = card.value * eased }
            try? await Task.sleep(for: .milliseconds(55))
        }
        withAnimation(.smooth(duration: 0.12)) { shown = card.value }
    }
}

// MARK: - Pieces

/// A line that comes in: faded and moved a little, then settled.
private struct Appear: ViewModifier {
    let shown: Bool
    let offset: CGFloat

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : offset)
            .blur(radius: shown ? 0 : 4)
    }
}

/// A horizontal bar that grows from the left to `fraction` of the width, after `delay`.
private struct BarFill: View {
    let fraction: Double
    let color: Color
    let grown: Bool
    let delay: Double

    var body: some View {
        GeometryReader { proxy in
            Capsule()
                .fill(color)
                .frame(width: max(8, proxy.size.width * min(1, max(0, fraction))))
                .scaleEffect(x: grown ? 1 : 0.001, anchor: .leading)
                .animation(.smooth(duration: 0.7).delay(delay), value: grown)
        }
        .frame(height: 10)
    }
}

/// The background: black, nothing else (no gradient, no glow).
private struct WrappedBackground: View {
    var body: some View {
        ShellPalette.ground.ignoresSafeArea()
    }
}

/// The people at the venue hour by hour. `elapsed` is the time since the chart appeared: bars
/// grow one after the other; the peak bar pulses once it is full.
private struct PeakChart: View {
    let card: WrappedCard
    let highlight: Color
    let elapsed: Double
    let large: Bool

    var body: some View {
        Canvas { context, size in
            let values = card.hourly
            guard let top = values.max(), top > 0 else { return }
            let labelHeight: CGFloat = large ? 28 : 22
            let chartHeight = size.height - labelHeight
            let gap: CGFloat = 6
            let barWidth = (size.width - gap * CGFloat(values.count - 1)) / CGFloat(values.count)
            for (index, value) in values.enumerated() {
                let progress = min(1, max(0, (elapsed - 0.08 * Double(index)) / 0.6))
                let eased = 1 - pow(1 - progress, 3)
                let height = max(4, chartHeight * CGFloat(value) / CGFloat(top)) * CGFloat(eased)
                let x = CGFloat(index) * (barWidth + gap)
                let rect = CGRect(x: x, y: chartHeight - height, width: barWidth, height: height)
                let isPeak = index == card.peakIndex
                var fill = isPeak ? highlight : Color.white.opacity(0.3)
                if isPeak, progress >= 1 {
                    // The peak pulses once the bars are in (frozen at full when static).
                    let pulse = elapsed >= 90 ? 1 : 0.75 + 0.25 * sin((elapsed - 1.2) * 4)
                    fill = highlight.opacity(pulse)
                }
                context.fill(Path(roundedRect: rect, cornerRadius: 4), with: .color(fill))
                let hour = (card.firstHour + index) % 24
                if index % 2 == 0 || isPeak {
                    let label = Text(String(format: "%02d", hour))
                        .font(.system(size: large ? 17 : 13, weight: .semibold, design: .rounded))
                        .foregroundColor(isPeak ? highlight : ShellPalette.onHeroSecondary)
                    context.draw(label, at: CGPoint(x: rect.midX, y: chartHeight + labelHeight / 2 + 2), anchor: .center)
                }
            }
        }
    }
}

/// The icon and the kicker on one line, for the shared image (which has no big symbol).
private struct KickerLabelStyle: LabelStyle {
    let color: Color

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.icon.foregroundStyle(color)
            configuration.title
        }
    }
}
