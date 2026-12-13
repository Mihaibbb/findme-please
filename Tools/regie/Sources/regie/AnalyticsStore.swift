import AppKit
import Foundation
import RegieCore
import SwiftUI

/// What the numbers pages show and do: the loaded data set, the chosen day, the playback clock of
/// the "Live" page and the campaigns launched from this window. The views read only this and
/// the types of `RegieCore`: where the numbers come from (`AnalyticsSource`) and where the
/// campaign counters come from (`CampaignCountsSource`) can be replaced without touching them.
@MainActor
final class AnalyticsStore: ObservableObject {
    @Published private(set) var dataset: AnalyticsDataset?
    @Published private(set) var sourceName = ""
    @Published private(set) var isDemo = true
    @Published private(set) var loadError: String?
    @Published var dayIndex = 0 {
        didSet { if dayIndex != oldValue { resetClock() } }
    }

    // The playback clock: minutes since the festival day's start, the same axis as the data.
    @Published var minute: Double = 0
    @Published var isPlaying = false
    /// Minutes of festival time per second of real time.
    @Published var speed: Double = 12

    @Published private(set) var launches: [CampaignLaunch] = []
    @Published var selectedCampaignID: String?

    /// Where the counters of campaigns launched here come from. Simulated for now.
    let campaignCounts: CampaignCountsSource

    private var tickTask: Task<Void, Never>?

    init(source: AnalyticsSource, campaignCounts: CampaignCountsSource = SimulatedCampaignCounts()) {
        self.campaignCounts = campaignCounts
        use(source)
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

    deinit { tickTask?.cancel() }

    var day: DayData? {
        guard let dataset, dataset.days.indices.contains(dayIndex) else { return nil }
        return dataset.days[dayIndex]
    }

    // MARK: Source

    func use(_ source: AnalyticsSource) {
        do {
            let loaded = try source.load()
            dataset = loaded
            sourceName = source.name
            isDemo = source.isDemo
            loadError = nil
            dayIndex = 0
            launches = []
            selectedCampaignID = nil
            resetClock()
        } catch AnalyticsLoadError.incoherent(let problems) {
            loadError = AnalyticsStrings.loadFailed(AnalyticsStrings.notCoherent + " (\(problems.count))")
        } catch {
            loadError = AnalyticsStrings.loadFailed(AnalyticsStrings.unreadable)
        }
    }

    // MARK: Clock

    /// "Now" of the replay: a little before the busiest moment, so playing climbs through the peak.
    func resetClock() {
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
    }

    private func advance(by seconds: TimeInterval) {
        guard isPlaying, let day else { return }
        let next = minute + speed * seconds
        if next >= Double(day.closeMinute) {
            minute = Double(day.closeMinute)
            isPlaying = false
        } else {
            minute = next
        }
    }

    // MARK: Campaigns

    /// People inside right now, by the replay clock: the audience a campaign sent now reaches.
    var audienceNow: Int { day?.present(at: minute) ?? 0 }

    @discardableResult
    func launchCampaign(title: String, text: String, wasTransmitted: Bool) -> CampaignLaunch {
        let launch = CampaignLaunch(
            id: "live-\(launches.count + 1)",
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            text: text.trimmingCharacters(in: .whitespacesAndNewlines),
            startedAt: Date(),
            audience: audienceNow,
            wasTransmitted: wasTransmitted
        )
        launches.insert(launch, at: 0)
        selectedCampaignID = launch.id
        return launch
    }

    func counts(for launch: CampaignLaunch, at date: Date) -> CampaignCounts {
        campaignCounts.counts(for: launch, at: date)
    }

    /// True while some launched campaign is still climbing (the pages redraw often only then).
    func isClimbing(at date: Date) -> Bool {
        launches.contains { date.timeIntervalSince($0.startedAt) < SimulatedCampaignCounts.settleSeconds + 1 }
    }
}

/// One line of the campaign list: a campaign of the day's numbers or one launched here.
struct CampaignEntry: Identifiable, Equatable {
    let id: String
    let title: String
    let text: String
    let clock: String
    let record: CampaignRecord?
    let launch: CampaignLaunch?

    var isLive: Bool { launch != nil }
}

extension AnalyticsStore {
    /// Launched campaigns first, newest on top, then the day's recorded ones, latest first.
    func campaignEntries() -> [CampaignEntry] {
        let launched = launches.map {
            CampaignEntry(id: $0.id, title: $0.title, text: $0.text,
                          clock: AnalyticsStrings.justSent, record: nil, launch: $0)
        }
        let recorded = (day?.campaigns ?? []).sorted { $0.sentMinute > $1.sentMinute }.map {
            CampaignEntry(id: $0.id, title: $0.title, text: $0.body,
                          clock: AnalyticsStrings.sentAtClock(Format.clock($0.sentMinute)), record: $0, launch: nil)
        }
        return launched + recorded
    }

    func counts(for entry: CampaignEntry, at date: Date) -> CampaignCounts {
        if let launch = entry.launch { return counts(for: launch, at: date) }
        return entry.record.map(CampaignCounts.init) ?? .zero
    }
}
