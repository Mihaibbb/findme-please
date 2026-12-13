import AppKit
import Charts
import RegieCore
import SwiftUI

// Small pieces the numbers pages share. The look comes from RegieStyle.swift.

/// The amber label every numbers screen carries while the source is a demo.
struct DemoTag: View {
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "testtube.2")
            Text(AnalyticsStrings.demoTag.uppercased()).tracking(1.5)
        }
        .font(RegieFont.label(12))
        .lineLimit(1)
        .fixedSize()
        .foregroundStyle(Brand.warning)
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(Capsule().fill(Brand.warning.opacity(0.16)))
        .overlay(Capsule().strokeBorder(Brand.warning.opacity(0.5), lineWidth: 1))
        .help(AnalyticsStrings.demoTagLong)
        .accessibilityLabel(AnalyticsStrings.demoTagLong)
    }
}

/// The top of a numbers page: the eyebrow and title on the left, the controls on the right.
struct PageHeader<Trailing: View>: View {
    let section: RegieSection
    let eyebrow: String
    let title: String
    @ObservedObject var store: AnalyticsStore
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .bottom, spacing: 16) {
            SectionHeading(eyebrow: eyebrow, title: title).layoutPriority(2)
            if store.isDemo { DemoTag().padding(.bottom, 6) }
            Spacer(minLength: 12)
            trailing()
            if let dataset = store.dataset, dataset.days.count > 1 {
                DayPicker(store: store, dataset: dataset)
                    .frame(width: CGFloat(dataset.days.count) * 106)
            }
            ExportMenu(section: section, store: store)
        }
    }
}

struct DayPicker: View {
    @ObservedObject var store: AnalyticsStore
    let dataset: AnalyticsDataset

    var body: some View {
        GlassSegmented(options: Array(dataset.days.indices), selection: $store.dayIndex) { dataset.days[$0].label }
    }
}

/// "Export CSV": one entry per table the page can give, saved through the system panel.
struct ExportMenu: View {
    let section: RegieSection
    @ObservedObject var store: AnalyticsStore
    @State private var failed = false

    var body: some View {
        if !section.exports.isEmpty, store.dataset != nil {
            Menu {
                ForEach(section.exports) { table in
                    Button(table.title) { export(table) }
                }
            } label: {
                Label(AnalyticsStrings.exportCSV, systemImage: "square.and.arrow.up")
                    .font(RegieFont.heading(14))
                    .padding(.horizontal, 6)
                    .background(Capsule().fill(Brand.ink.opacity(0.55)))
            }
            .menuStyle(.button)
            .buttonStyle(GlassButtonStyle(isCompact: true))
            .menuIndicator(.hidden)
            .fixedSize()
            .help(AnalyticsStrings.exportHint)
            .alert(AnalyticsStrings.exportFailed, isPresented: $failed) {}
        }
    }

    private func export(_ table: CSVTable) {
        guard let dataset = store.dataset, let day = store.day else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = CSVExport.fileName(table, dataset: dataset, day: day)
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.canCreateDirectories = true
        panel.message = AnalyticsStrings.exportHint
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try CSVExport.data(table, dataset: dataset, day: day, isDemo: store.isDemo).write(to: url, options: .atomic)
        } catch {
            failed = true
        }
    }
}

/// A figure with its label: the number can tick (`numericText`) and carries a small caption.
struct StatCard: View {
    let label: String
    let value: Int
    var valueText: String?
    var caption: String?
    var accent: Color = Brand.textDim
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label.uppercased())
                .font(RegieFont.label(12))
                .tracking(RegieFont.labelTracking)
                .foregroundStyle(accent)
            Text(valueText ?? Privacy.text(value))
                .font(RegieFont.numeric(38))
                .foregroundStyle(.white)
                .contentTransition(.numericText(value: Double(value)))
                .animation(reduceMotion ? nil : .smooth, value: value)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if let caption {
                Text(caption).font(.callout).foregroundStyle(Brand.textDim).lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

extension Image {
    /// The symbol of a kind of place.
    static func place(_ kind: PlaceKind) -> Image {
        switch kind {
        case .stage: return Image(systemName: "music.mic")
        case .food: return Image(systemName: "fork.knife")
        case .bar: return Image(systemName: "wineglass")
        case .toilets: return Image(systemName: "figure.stand")
        case .medical: return Image(systemName: "cross.case")
        case .entrance: return Image(systemName: "door.left.hand.open")
        }
    }
}

/// A card's small title row.
struct CardTitle: View {
    let title: String
    var subtitle: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title).font(RegieFont.heading(19)).foregroundStyle(.white)
            if let subtitle {
                Text(subtitle).font(.callout).foregroundStyle(Brand.textDim)
            }
            Spacer(minLength: 0)
        }
    }
}

/// Grows bars and areas in when a page appears, with a short stagger; still when Reduce Motion is on.
struct AppearProgress: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var progress: Double

    func body(content: Content) -> some View {
        content.onAppear {
            if reduceMotion {
                progress = 1
            } else {
                progress = 0
                withAnimation(.smooth(duration: 1.0)) { progress = 1 }
            }
        }
    }
}

extension View {
    func growsInOnAppear(_ progress: Binding<Double>) -> some View {
        modifier(AppearProgress(progress: progress))
    }
}
