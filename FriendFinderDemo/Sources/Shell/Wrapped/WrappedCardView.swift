import SwiftUI

/// How a card is drawn: live in the story (animated, counting up) or as the image that is shared
/// (final state at once, no animation, nothing that needs a material or a timer).
enum WrappedMode: Equatable {
    case live
    case share
}

/// One Wrapped card. The same view draws the card on screen and the image that is shared, so
/// what is shared is what the person saw.
struct WrappedCardView: View {
    let card: WrappedCard
    let position: Int
    let count: Int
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
    private var palette: (top: Color, bottom: Color) { ShellPalette.wrapped[position % ShellPalette.wrapped.count] }
    private var highlight: Color { ShellPalette.wrappedHighlight[position % ShellPalette.wrappedHighlight.count] }
    private var isShare: Bool { mode == .share }

    var body: some View {
        ZStack {
            WrappedBackground(top: palette.top, bottom: palette.bottom, highlight: highlight, isStatic: isStatic)
            VStack(alignment: .leading, spacing: isShare ? 18 : 14) {
                Spacer(minLength: isShare ? 48 : 96)
                symbol
                Text(card.kicker)
                    .font(.system(size: isShare ? 28 : 22, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.85))
                    .modifier(Appear(shown: revealed(1), offset: 14))
                bigValue
                    .modifier(Appear(shown: revealed(2), offset: 22))
                if !card.detail.isEmpty {
                    Text(card.detail)
                        .font(.system(size: isShare ? 27 : 21, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                        .modifier(Appear(shown: revealed(3), offset: 16))
                }
                extras
                    .modifier(Appear(shown: revealed(4), offset: 18))
                if !card.footnote.isEmpty {
                    Text(card.footnote)
                        .font(.system(size: isShare ? 22 : 17, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.85))
                        .fixedSize(horizontal: false, vertical: true)
                        .modifier(Appear(shown: revealed(5), offset: 12))
                }
                Spacer(minLength: 12)
                footer
            }
            .padding(.horizontal, isShare ? 36 : 28)
            .padding(.bottom, isShare ? 36 : 24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .environment(\.colorScheme, .dark)
        .task { await play() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    // MARK: Parts

    @ViewBuilder
    private var symbol: some View {
        let image = Image(systemName: card.symbol)
            .font(.system(size: isShare ? 72 : 60, weight: .semibold))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(highlight)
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
        switch card.style {
        case .text:
            Text(card.title)
                .font(.system(size: isShare ? 60 : 48, weight: .heavy, design: .rounded))
                .minimumScaleFactor(0.6)
                .fixedSize(horizontal: false, vertical: true)
        default:
            VStack(alignment: .leading, spacing: 4) {
                if !card.title.isEmpty {
                    Text(card.title)
                        .font(.system(size: isShare ? 50 : 40, weight: .heavy, design: .rounded))
                        .minimumScaleFactor(0.6)
                        .lineLimit(2)
                }
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(WrappedStory.text(shownValue, style: card.style))
                        .font(.system(size: card.title.isEmpty ? (isShare ? 104 : 88) : (isShare ? 68 : 56), weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText(value: shownValue))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                    if !card.unit.isEmpty {
                        Text(card.unit)
                            .font(.system(size: isShare ? 34 : 28, weight: .bold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.9))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var extras: some View {
        switch card.kind {
        case .place: placeBars
        case .peak: peakChart
        case .compare: comparisonBars
        default: EmptyView()
        }
    }

    private var placeBars: some View {
        let top = Double(card.bars.map(\.minutes).max() ?? 1)
        return VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(card.bars.enumerated()), id: \.offset) { index, bar in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(bar.name).font(.system(size: isShare ? 22 : 17, weight: .semibold, design: .rounded))
                        Spacer()
                        Text(WrappedStory.duration(bar.minutes))
                            .font(.system(size: isShare ? 22 : 17, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                    }
                    BarFill(fraction: Double(bar.minutes) / top, color: index == 0 ? highlight : .white.opacity(0.55), grown: isStatic || barsGrown, delay: Double(index) * 0.12)
                }
            }
        }
        .foregroundStyle(.white)
    }

    private var comparisonBars: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(card.comparisons.enumerated()), id: \.element.id) { index, row in
                let top = max(row.you, row.average, 1)
                VStack(alignment: .leading, spacing: 5) {
                    Text(row.label).font(.system(size: isShare ? 22 : 17, weight: .semibold, design: .rounded))
                    labelledBar(title: "Tu", text: row.youText, fraction: row.you / top, color: highlight, delay: Double(index) * 0.15)
                    labelledBar(title: "Media", text: row.averageText, fraction: row.average / top, color: .white.opacity(0.5), delay: Double(index) * 0.15 + 0.08)
                }
            }
        }
        .foregroundStyle(.white)
    }

    private func labelledBar(title: String, text: String, fraction: Double, color: Color, delay: Double) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.system(size: isShare ? 18 : 15, weight: .medium, design: .rounded))
                .frame(width: isShare ? 62 : 52, alignment: .leading)
            BarFill(fraction: fraction, color: color, grown: isStatic || barsGrown, delay: delay)
            Text(text)
                .font(.system(size: isShare ? 19 : 15, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .frame(minWidth: isShare ? 92 : 78, alignment: .trailing)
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
        .frame(height: isShare ? 220 : 170)
        .accessibilityHidden(true)
    }

    private var footer: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(ShellStrings.wrappedFooter.uppercased())
                .font(.system(size: isShare ? 20 : 14, weight: .heavy, design: .rounded))
                .tracking(2)
            Spacer()
            Text("\(ShellStrings.wrappedPrivacy)")
                .font(.system(size: isShare ? 16 : 12, weight: .medium, design: .rounded))
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: isShare ? 260 : 190, alignment: .trailing)
        }
        .foregroundStyle(.white.opacity(0.78))
        .overlay(alignment: .top) {
            Text(ShellStrings.wrappedMockNote)
                .font(.system(size: isShare ? 15 : 11, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.6))
                .offset(y: isShare ? -26 : -20)
        }
    }

    private var accessibilityText: String {
        var parts = [card.kicker]
        if card.style == .text { parts.append(card.title) } else {
            if !card.title.isEmpty { parts.append(card.title) }
            parts.append("\(WrappedStory.text(card.value, style: card.style)) \(card.unit)")
        }
        parts.append(card.detail)
        parts.append(card.footnote)
        parts.append(contentsOf: card.comparisons.map { "\($0.label): tu \($0.youText), media \($0.averageText)" })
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

/// The background: a gradient and two soft light discs. Live, the discs drift slowly
/// (`PhaseAnimator`); static, they stay where they start.
private struct WrappedBackground: View {
    let top: Color
    let bottom: Color
    let highlight: Color
    let isStatic: Bool

    var body: some View {
        ZStack {
            LinearGradient(colors: [top, bottom], startPoint: .topLeading, endPoint: .bottomTrailing)
            if isStatic {
                discs(phase: false)
            } else {
                PhaseAnimator([false, true]) { phase in
                    discs(phase: phase)
                } animation: { _ in .easeInOut(duration: 5) }
            }
        }
        .ignoresSafeArea()
    }

    private func discs(phase: Bool) -> some View {
        GeometryReader { proxy in
            ZStack {
                Circle().fill(highlight.opacity(0.28)).frame(width: proxy.size.width * 0.9)
                    .blur(radius: 60)
                    .offset(x: phase ? proxy.size.width * 0.25 : proxy.size.width * 0.05, y: phase ? -proxy.size.height * 0.05 : proxy.size.height * 0.02)
                Circle().fill(.white.opacity(0.10)).frame(width: proxy.size.width * 0.7)
                    .blur(radius: 50)
                    .offset(x: phase ? -proxy.size.width * 0.1 : proxy.size.width * 0.15, y: proxy.size.height * (phase ? 0.62 : 0.7))
            }
        }
        .allowsHitTesting(false)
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
                var fill = isPeak ? highlight : Color.white.opacity(0.45)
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
                        .foregroundColor(isPeak ? highlight : .white.opacity(0.8))
                    context.draw(label, at: CGPoint(x: rect.midX, y: chartHeight + labelHeight / 2 + 2), anchor: .center)
                }
            }
        }
    }
}
