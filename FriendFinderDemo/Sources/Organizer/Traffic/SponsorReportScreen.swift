import SwiftUI
import UIKit

/// "Raport sponsor": the report an organizer hands to "Sponsor demo" for one stand zone chosen
/// from the places of the venue. A share button turns it into one tall image.
///
/// DEMO DATA, labelled "Exemplu: date demonstrative" on the page and inside the image. See
/// docs/DECISIONS.md 111.
struct SponsorReportScreen: View {
    @Bindable var model: CrowdMapModel
    let close: () -> Void
    @State private var chosenID: String?
    @State private var shared: ShareFile?

    var body: some View {
        let traffic = model.traffic
        let candidates = SponsorReport.candidates(in: traffic)
        let index = candidates.first { $0.id == chosenID }?.index ?? traffic.sponsorDefault
        let report = SponsorReport.make(traffic: traffic, place: index)
        OrganizerSectionPage(title: TrafficStrings.sectionSponsor, model: model, close: close) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        zonePicker(candidates: candidates, current: traffic.places[index])
                        SponsorReportBody(report: report, style: .screen)
                            .id(report.zone.id)
                        Button { export(report) } label: {
                            Label(TrafficStrings.share, systemImage: "square.and.arrow.up")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.ffProminent)
                        Text(TrafficStrings.shareHint)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .id("sponsor-end")
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 24)
                }
                #if DEBUG
                .task {
                    if CrowdMapDebug.exportsReportImage { _ = ReportExport.writeToDocuments(report) }
                    guard CrowdMapDebug.scrollsToEnd else { return }
                    try? await Task.sleep(for: .milliseconds(1800))
                    withAnimation { proxy.scrollTo("sponsor-end", anchor: .bottom) }
                }
                #endif
            }
        }
        .sheet(item: $shared) { ShareSheet(url: $0.url).ignoresSafeArea() }
    }

    private func zonePicker(candidates: [TrafficPlace], current: TrafficPlace) -> some View {
        HStack(spacing: 10) {
            Text(TrafficStrings.zonePicker)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Menu {
                Picker(TrafficStrings.zonePicker, selection: Binding(get: { current.id }, set: { chosenID = $0 })) {
                    ForEach(candidates) { Text($0.name).tag($0.id) }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(current.name)
                        .font(.subheadline.weight(.bold))
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption.weight(.bold))
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .glassCapsule(interactive: true)
            }
            .accessibilityLabel("\(TrafficStrings.zonePicker): \(current.name)")
        }
    }

    @MainActor
    private func export(_ report: SponsorReport) {
        guard let url = ReportExport.writeToTemporary(report) else { return }
        shared = ShareFile(url: url)
    }
}

// MARK: Export

/// The report as one tall PNG, through `ImageRenderer`, light, 390 pt wide at 3x.
enum ReportExport {
    @MainActor
    static func image(_ report: SponsorReport) -> UIImage? {
        let renderer = ImageRenderer(content: SponsorReportImage(report: report))
        renderer.scale = 3
        return renderer.uiImage
    }

    @MainActor
    static func writeToTemporary(_ report: SponsorReport) -> URL? {
        write(report, in: FileManager.default.temporaryDirectory)
    }

    @MainActor
    static func writeToDocuments(_ report: SponsorReport) -> URL? {
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return nil }
        return write(report, in: documents)
    }

    @MainActor
    private static func write(_ report: SponsorReport, in directory: URL) -> URL? {
        guard let data = image(report)?.pngData() else { return nil }
        let url = directory.appendingPathComponent("raport-sponsor-demo.png")
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }
}

/// What the image holds: the label first, then the whole report, then the label again.
struct SponsorReportImage: View {
    let report: SponsorReport

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(TrafficStrings.reportTitle.uppercased())
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(TrafficStrings.sponsorName)
                    .font(.largeTitle.weight(.heavy))
                DemoBadge(text: TrafficStrings.exampleLabel)
                    .padding(.top, 4)
            }
            SponsorReportBody(report: report, style: .image)
            VStack(alignment: .leading, spacing: 6) {
                DemoBadge(text: TrafficStrings.exampleLabel)
                Text(TrafficStrings.imageFooter)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(20)
        .frame(width: 390, alignment: .leading)
        .background(Color.white)
        .foregroundStyle(Color.black)
        .environment(\.colorScheme, .light)
        .environment(\.dynamicTypeSize, .large)
    }
}

// MARK: Body

enum ReportStyle {
    case screen, image
    var animated: Bool { self == .screen }
    var cardFill: Color { self == .screen ? .organizerCard : Color(white: 0.95) }
}

/// The report itself: the zone, six numbers each with its meaning, the hours, the comparison.
/// Used on the page (numbers count up, charts draw in) and in the image (final values).
struct SponsorReportBody: View {
    let report: SponsorReport
    let style: ReportStyle

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            metric(TrafficStrings.passedLabel, means: TrafficStrings.passedMeans) {
                CountUpText(value: report.passed, animates: style.animated)
            }
            metric(TrafficStrings.stoppedLabel, means: TrafficStrings.stoppedMeans(rate: TrafficFormat.percent(report.stopShare))) {
                CountUpText(value: report.stopped, animates: style.animated)
            }
            metric(TrafficStrings.averageLabel, means: TrafficStrings.averageMeans) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    CountUpText(value: report.averageMinutes, suppressBelow: nil, animates: style.animated)
                    Text("min").font(.title3.weight(.bold))
                }
            }
            hoursCard
            metric(TrafficStrings.litLabel, means: TrafficStrings.litMeans) {
                CountUpText(value: report.lit, animates: style.animated)
            }
            metric(TrafficStrings.couponsLabel, means: TrafficStrings.couponsMeans(share: TrafficFormat.percent(report.couponShare))) {
                CountUpText(value: report.coupons, animates: style.animated)
            }
            comparisonCard
            Text(TrafficStrings.sponsorFootnote)
                .font(.footnote)
                .foregroundStyle(style == .screen ? Color.secondary : Color(white: 0.35))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var secondary: Color { style == .screen ? .secondary : Color(white: 0.35) }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                if style == .screen {
                    Text(TrafficStrings.sponsorName)
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(secondary)
                }
                Spacer(minLength: 8)
                Text(TrafficStrings.period(report.days))
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(secondary)
            }
            Text(report.zone.name)
                .font(.title.weight(.heavy))
                .fixedSize(horizontal: false, vertical: true)
            if style == .screen {
                DemoBadge(text: TrafficStrings.exampleLabel)
                Text(TrafficStrings.sponsorNote)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func metric<Value: View>(_ label: String, means: String, @ViewBuilder value: () -> Value) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label.uppercased())
                .font(.caption.weight(.semibold))
                .foregroundStyle(secondary)
            value()
                .font(.system(.largeTitle, design: .rounded).weight(.heavy))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(means)
                .font(.subheadline)
                .foregroundStyle(secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .trafficCard(fill: style.cardFill)
        .accessibilityElement(children: .combine)
    }

    private var hoursCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(TrafficStrings.peakLabel.uppercased())
                .font(.caption.weight(.semibold))
                .foregroundStyle(secondary)
            Text(report.peakWindow)
                .font(.system(.largeTitle, design: .rounded).weight(.heavy))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            HourlyBars(hours: report.hours, animated: style.animated, labelColor: secondary)
            Text("\(TrafficStrings.chartTitle) · \(TrafficStrings.chartSub)")
                .font(.footnote.weight(.semibold))
            Text("\(TrafficStrings.peakMeans) \(TrafficStrings.chartMeans)")
                .font(.subheadline)
                .foregroundStyle(secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .trafficCard(fill: style.cardFill)
        .accessibilityElement(children: .combine)
    }

    private var comparisonCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(TrafficStrings.compareTitle.uppercased())
                .font(.caption.weight(.semibold))
                .foregroundStyle(secondary)
            ForEach(Array(report.comparison.enumerated()), id: \.element.id) { offset, zone in
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(zone.name)
                            .font(.headline.weight(offset == 0 ? .heavy : .bold))
                            .lineLimit(2)
                        Spacer(minLength: 8)
                        Text("\(TrafficFormat.percent(zone.stopShare)) %")
                            .font(.headline.weight(.heavy))
                            .monospacedDigit()
                    }
                    ShareBar(share: zone.stopShare, highlighted: offset == 0, animated: style.animated)
                    Text(TrafficStrings.compareRow(passed: TrafficFormat.people(zone.passed), stopped: TrafficFormat.people(zone.stopped)))
                        .font(.footnote)
                        .foregroundStyle(secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Text(TrafficStrings.compareMeans)
                .font(.subheadline)
                .foregroundStyle(secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .trafficCard(fill: style.cardFill)
        .accessibilityElement(children: .combine)
    }
}

/// The stop rate of a zone as a bar.
private struct ShareBar: View {
    let share: Double
    let highlighted: Bool
    let animated: Bool

    var body: some View {
        Capsule()
            .fill(Color.primary.opacity(0.12))
            .frame(height: 10)
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    Capsule()
                        .fill(Color.accentColor.opacity(highlighted ? 1 : 0.45))
                        .frame(width: max(10, proxy.size.width * min(1, share)))
                        .drawsIn(from: .leading, enabled: animated)
                }
            }
            .accessibilityHidden(true)
    }
}

/// The stops by hour, one bar per hour from 16 to 01; the two peak hours are solid. Plain
/// shapes, so the chart draws the same on the page and in the exported image.
private struct HourlyBars: View {
    let hours: [SponsorReport.Hour]
    let animated: Bool
    let labelColor: Color
    private let height: CGFloat = 110

    var body: some View {
        let top = Double(max(1, hours.map(\.people).max() ?? 1))
        HStack(alignment: .bottom, spacing: 5) {
            ForEach(hours, id: \.hour) { hour in
                VStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color.accentColor.opacity(hour.isPeak ? 1 : 0.35))
                        .frame(height: max(4, height * Double(hour.people) / top))
                    Text(hour.label)
                        .font(.caption2.weight(hour.isPeak ? .bold : .regular))
                        .foregroundStyle(labelColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(height: height + 24, alignment: .bottom)
        .drawsIn(from: .bottom, enabled: animated)
        .accessibilityHidden(true)
    }
}
