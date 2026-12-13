import Charts
import SwiftUI
import UIKit

// The small pieces "Trafic" and "Raport sponsor" share: the section picker and page frame, the
// "Date demonstrative" label, a number that counts up, a chart that draws in, a sparkline.
// They follow the app's visual system (Glass.swift, organizer cards); both colour schemes.

// MARK: Page frame

/// The three pages of the map screen as a segmented control; a menu at accessibility sizes,
/// where three labels would not fit.
struct OrganizerSectionPicker: View {
    @Binding var selection: OrganizerMapSection
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                picker.pickerStyle(.menu)
            } else {
                picker.pickerStyle(.segmented)
            }
        }
        .frame(minHeight: 36)
    }

    private var picker: some View {
        Picker(TrafficStrings.sectionPicker, selection: $selection.animation(.snappy(duration: 0.2))) {
            ForEach(OrganizerMapSection.allCases) { section in
                Text(Self.title(section)).tag(section)
            }
        }
    }

    static func title(_ section: OrganizerMapSection) -> String {
        switch section {
        case .map: TrafficStrings.sectionMap
        case .traffic: TrafficStrings.sectionTraffic
        case .sponsor: TrafficStrings.sectionSponsor
        }
    }
}

/// The frame of "Trafic" and "Raport sponsor": close, title, venue, the section picker, then the page.
struct OrganizerSectionPage<Content: View>: View {
    let title: String
    @Bindable var model: CrowdMapModel
    let close: () -> Void
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    Button(action: close) {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.primary)
                    }
                    .buttonStyle(.ffFloatingCircle())
                    .accessibilityLabel(TrafficStrings.close)
                    Text(title)
                        .font(.title2.weight(.heavy))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    if model.haloAvailable { venueMenu }
                }
                OrganizerSectionPicker(selection: $model.section)
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 8)
            content
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
    }

    private var venueMenu: some View {
        Menu {
            Picker(TrafficStrings.venueMenu, selection: $model.venue) {
                Text(CrowdMapStrings.venueHalo).tag(CrowdVenue.halo)
                Text(CrowdMapStrings.venueNibiru).tag(CrowdVenue.nibiru)
            }
        } label: {
            HStack(spacing: 6) {
                Text(model.venue == .halo ? "HALO" : "Nibiru")
                    .font(.subheadline.weight(.bold))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.bold))
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .glassCapsule(interactive: true)
        }
        .accessibilityLabel(TrafficStrings.venueMenu)
    }
}

/// The label that says the numbers on the page are not measured.
struct DemoBadge: View {
    var text = TrafficStrings.demoLabel

    var body: some View {
        Label(text, systemImage: "flask")
            .font(.footnote.weight(.bold))
            .foregroundStyle(.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.orange.opacity(0.22), in: Capsule())
            .overlay(Capsule().stroke(Color.orange.opacity(0.7), lineWidth: 1))
            .accessibilityElement(children: .combine)
    }
}

extension View {
    /// A card of the organizer screens.
    func trafficCard(fill: Color = .organizerCard, padding: CGFloat = 14) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(fill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

// MARK: Motion

/// A whole number that counts up from 0 the first time it shows and stops exactly on `value`.
/// Later changes (the clock moved) set the new number at once; the text keeps `.numericText`.
/// Under `suppressBelow` it shows "sub 10" and does not count.
struct CountUpText: View {
    let value: Int
    var suppressBelow: Int? = TrafficRules.minimumShown
    var animates = true
    var format: (Int) -> String = { CrowdMapFormat.number($0) }

    @State private var shown: Double
    @State private var started = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(value: Int, suppressBelow: Int? = TrafficRules.minimumShown, animates: Bool = true,
         format: @escaping (Int) -> String = { CrowdMapFormat.number($0) }) {
        self.value = value
        self.suppressBelow = suppressBelow
        self.animates = animates
        self.format = format
        _shown = State(initialValue: animates ? 0 : Double(value))
    }

    private var isHidden: Bool { suppressBelow.map { value < $0 } ?? false }

    var body: some View {
        Group {
            if isHidden {
                Text(TrafficStrings.subTen)
            } else {
                Color.clear.modifier(CountingText(value: shown, format: format))
            }
        }
        .accessibilityLabel(isHidden ? TrafficStrings.subTen : format(value))
        .onAppear {
            guard !started else { return }
            started = true
            if reduceMotion || !animates {
                shown = Double(value)
            } else {
                withAnimation(.easeOut(duration: 0.9)) { shown = Double(value) }
            }
        }
        .onChange(of: value) { _, new in
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { shown = Double(new) }
        }
    }
}

/// The text of a number in flight; a modifier, so that its animated value is not tied to the main actor.
private struct CountingText: ViewModifier, Animatable {
    var value: Double
    let format: (Int) -> String

    var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    func body(content: Content) -> some View {
        Text(format(Int(value.rounded())))
            .monospacedDigit()
            .contentTransition(.numericText())
    }
}

/// Reveals its content once, from the left or from the bottom, the first time it shows.
struct DrawIn: ViewModifier {
    enum Edge { case leading, bottom }
    let edge: Edge
    var enabled = true
    var delay = 0.0

    @State private var progress: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(edge: Edge, enabled: Bool = true, delay: Double = 0) {
        self.edge = edge
        self.enabled = enabled
        self.delay = delay
        _progress = State(initialValue: enabled ? 0 : 1)
    }

    func body(content: Content) -> some View {
        content
            .mask(alignment: edge == .leading ? .leading : .bottom) {
                Rectangle()
                    .scaleEffect(
                        x: edge == .leading ? max(progress, 0.0001) : 1,
                        y: edge == .bottom ? max(progress, 0.0001) : 1,
                        anchor: edge == .leading ? .leading : .bottom
                    )
            }
            .onAppear {
                guard progress < 1 else { return }
                if reduceMotion {
                    progress = 1
                } else {
                    withAnimation(.easeOut(duration: 0.9).delay(delay)) { progress = 1 }
                }
            }
    }
}

extension View {
    func drawsIn(from edge: DrawIn.Edge, enabled: Bool = true, delay: Double = 0) -> some View {
        modifier(DrawIn(edge: edge, enabled: enabled, delay: delay))
    }
}

// MARK: Charts

/// The last 30 minutes of a place: a small line with an area, no axes, drawn in once.
struct TrafficSparkline: View {
    let values: [Int]

    /// Tight around the values, so a small rise or fall shows as a slope.
    private var domain: ClosedRange<Double> {
        let low = Double(values.min() ?? 0), high = Double(values.max() ?? 1)
        let span = max(1, high - low)
        return max(0, low - span * 0.5 - 1)...(high + span * 0.3 + 1)
    }

    var body: some View {
        Chart(Array(values.enumerated()), id: \.offset) { point in
            AreaMark(x: .value("min", point.offset), y: .value("oameni", point.element))
                .foregroundStyle(LinearGradient(colors: [Color.accentColor.opacity(0.35), .clear], startPoint: .top, endPoint: .bottom))
            LineMark(x: .value("min", point.offset), y: .value("oameni", point.element))
                .foregroundStyle(Color.accentColor)
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartLegend(.hidden)
        .chartYScale(domain: domain)
        .frame(height: 34)
        .drawsIn(from: .leading)
        .accessibilityHidden(true)
    }
}

/// How full a place is: a track and a coloured bar. The colour is never alone: the share is
/// written beside it.
struct TrafficFillBar: View {
    let fill: Double
    var animatesIn = true

    static func color(_ fill: Double) -> Color {
        switch fill {
        case ..<0.45: .green
        case ..<0.7: .yellow
        case ..<TrafficRules.alertShare: .orange
        default: .red
        }
    }

    var body: some View {
        Capsule()
            .fill(Color.primary.opacity(0.12))
            .frame(height: 10)
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    Capsule()
                        .fill(Self.color(fill))
                        .frame(width: max(fill > 0 ? 10 : 0, proxy.size.width * fill))
                        .drawsIn(from: .leading, enabled: animatesIn)
                }
            }
            .accessibilityHidden(true)
    }
}

// MARK: Share

struct ShareFile: Identifiable {
    let url: URL
    var id: URL { url }
}

/// The system share sheet for a file.
struct ShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
