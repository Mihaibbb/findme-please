// Copy of Tools/regie/Sources/RegieCore/Analytics/CampaignCounts.swift. Do not edit here: scripts/check-regie-copy.sh compares it.
import Foundation

/// The funnel of one campaign: delivered >= shown >= opened >= conversions.
public struct CampaignCounts: Equatable, Sendable {
    public var delivered: Int
    public var shown: Int
    public var opened: Int
    public var conversions: Int

    public static let zero = CampaignCounts(delivered: 0, shown: 0, opened: 0, conversions: 0)

    public init(delivered: Int, shown: Int, opened: Int, conversions: Int) {
        self.delivered = delivered
        self.shown = shown
        self.opened = opened
        self.conversions = conversions
    }

    public init(_ record: CampaignRecord) {
        self.init(delivered: record.delivered, shown: record.shown, opened: record.opened, conversions: record.conversions)
    }

    public var isMonotonic: Bool { delivered >= shown && shown >= opened && opened >= conversions && conversions >= 0 }
}

/// A campaign sent from this window.
public struct CampaignLaunch: Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let text: String
    public let startedAt: Date
    /// People inside when it was sent, read from the day's numbers.
    public let audience: Int
    /// Whether the signed announcement really went out (false: the Bluetooth link was not
    /// started, only the counter was shown).
    public let wasTransmitted: Bool

    public init(id: String, title: String, text: String, startedAt: Date, audience: Int, wasTransmitted: Bool) {
        self.id = id
        self.title = title
        self.text = text
        self.startedAt = startedAt
        self.audience = audience
        self.wasTransmitted = wasTransmitted
    }
}

/// Where the counters of a launched campaign come from. THE SEAM: the views read counts only
/// through this protocol. Today the one implementation is `SimulatedCampaignCounts`, and every
/// screen that shows it says "contor simulat". When the real reporting exists (a `promo`
/// announcement kind and the phones' delivery, shown and opened receipts), a source that asks
/// it replaces the simulation and `isSimulated` turns false: no view changes.
public protocol CampaignCountsSource: Sendable {
    var isSimulated: Bool { get }
    func counts(for launch: CampaignLaunch, at date: Date) -> CampaignCounts
}

/// A made-up climb that looks like a real one: the phones in range receive within seconds, the
/// notification is shown a little later, some open it, a few of those use the offer. It is a
/// pure function of the launch and the time, so a screenshot or a replay shows the same curve.
public struct SimulatedCampaignCounts: CampaignCountsSource {
    public init() {}

    public var isSimulated: Bool { true }

    // Final shares, each of the stage before it.
    static let deliveredShare = 0.93
    static let shownShare = 0.74
    static let openedShare = 0.46
    static let conversionShare = 0.24
    /// Seconds after sending at which each stage starts and how long it takes to settle.
    static let stages: [(delay: Double, duration: Double)] = [(0, 7), (2, 12), (5, 20), (9, 28)]

    public func counts(for launch: CampaignLaunch, at date: Date) -> CampaignCounts {
        let elapsed = date.timeIntervalSince(launch.startedAt)
        guard elapsed > 0 else { return .zero }
        let jitter = Self.jitter(launch.id)
        func progress(_ stage: Int) -> Double {
            let s = Self.stages[stage]
            let x = min(max((elapsed - s.delay) / s.duration, 0), 1)
            // ease-out cubic: fast first, then settling
            return 1 - pow(1 - x, 3)
        }
        let audience = Double(launch.audience)
        let deliveredFinal = audience * Self.deliveredShare * (0.98 + 0.04 * jitter)
        let shownFinal = deliveredFinal * Self.shownShare * (0.96 + 0.08 * jitter)
        let openedFinal = shownFinal * Self.openedShare * (0.94 + 0.12 * jitter)
        let conversionFinal = openedFinal * Self.conversionShare * (0.9 + 0.2 * jitter)
        let delivered = Int((deliveredFinal * progress(0)).rounded())
        // Each stage can only be a part of the one before it at that moment.
        let shown = min(delivered, Int((shownFinal * progress(1)).rounded()))
        let opened = min(shown, Int((openedFinal * progress(2)).rounded()))
        let conversions = min(opened, Int((conversionFinal * progress(3)).rounded()))
        return CampaignCounts(delivered: delivered, shown: shown, opened: opened, conversions: conversions)
    }

    /// 0...1, the same for the same id.
    static func jitter(_ id: String) -> Double {
        var hash: UInt64 = 1469598103934665603
        for byte in id.utf8 { hash = (hash ^ UInt64(byte)) &* 1099511628211 }
        return Double(hash % 1000) / 999
    }

    /// When the last counter has settled.
    public static var settleSeconds: Double { stages.map { $0.delay + $0.duration }.max() ?? 0 }
}
