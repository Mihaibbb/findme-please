import Foundation
import SwiftUI

/// What the phone's Regie pages show: the demo data set, the chosen day and the playback clock of
/// the LIVE page. The same figures as the desktop Regie (`Tools/regie`), read through the copies in
/// `Data/`; the numbers for one day and one minute are the same on both.
@MainActor
final class RegieStore: ObservableObject {
    @Published private(set) var dataset: AnalyticsDataset?
    @Published var dayIndex = 0 {
        didSet { if dayIndex != oldValue { resetClock() } }
    }
    /// Minutes since the festival day's start, the same axis as the data.
    @Published var minute: Double = 0
    @Published var isPlaying = false
    /// Minutes of festival time per second of real time: x1, x2, x5 (the desktop's 6, 12, 30).
    @Published var speed: Double = 12
    @Published var selectedPlaceID = "nexus"
    @Published var selectedCampaignID: String?

    static let speeds: [Double] = [6, 12, 30]
    static let resourceName = "demo-nibiru-3-zile"

    private var tickTask: Task<Void, Never>?

    init() {
        if let url = Bundle.main.url(forResource: Self.resourceName, withExtension: "json"),
           let loaded = try? DemoFileSource(url: url).load() {
            dataset = loaded
        }
        resetClock()
    }

    deinit { tickTask?.cancel() }

    var day: DayData? {
        guard let dataset, dataset.days.indices.contains(dayIndex) else { return nil }
        return dataset.days[dayIndex]
    }

    // MARK: Clock

    /// "Now" of the replay: a little before the busiest moment, so playing climbs through the peak.
    func resetClock() {
        stopTicking()
        isPlaying = false
        guard let day else { return }
        minute = Double(max(day.openMinute, day.peakMinute - 30))
    }

    func seek(to value: Double) {
        guard let day else { return }
        minute = min(max(value, Double(day.openMinute)), Double(day.closeMinute))
    }

    func togglePlaying() {
        guard let day else { return }
        if !isPlaying, minute >= Double(day.closeMinute) { minute = Double(day.openMinute) }
        isPlaying.toggle()
        isPlaying ? startTicking() : stopTicking()
    }

    /// The clock runs only while playing, and only while a LIVE page is on screen.
    func pause() {
        isPlaying = false
        stopTicking()
    }

    private func startTicking() {
        stopTicking()
        tickTask = Task { [weak self] in
            var last = Date()
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(66))
                let now = Date()
                self?.advance(by: now.timeIntervalSince(last))
                last = now
            }
        }
    }

    private func stopTicking() {
        tickTask?.cancel()
        tickTask = nil
    }

    private func advance(by seconds: TimeInterval) {
        guard isPlaying, let day else { return }
        let next = minute + speed * seconds
        if next >= Double(day.closeMinute) {
            minute = Double(day.closeMinute)
            pause()
        } else {
            minute = next
        }
    }
}

/// One line of the campaign list: a campaign of the day's numbers.
struct RegieCampaignEntry: Identifiable, Equatable {
    let id: String
    let title: String
    let text: String
    let clock: String
    let record: CampaignRecord

    var counts: CampaignCounts { CampaignCounts(record) }
}

extension RegieStore {
    /// The day's recorded campaigns, latest first (the desktop's order).
    func campaignEntries() -> [RegieCampaignEntry] {
        (day?.campaigns ?? []).sorted { $0.sentMinute > $1.sentMinute }.map {
            RegieCampaignEntry(id: $0.id, title: $0.title, text: $0.body,
                               clock: AnalyticsStrings.sentAtClock(Format.clock($0.sentMinute)), record: $0)
        }
    }
}
