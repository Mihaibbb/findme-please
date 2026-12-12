import Foundation
import Testing
@testable import FriendFinderKit

struct FreshnessTests {
    let standard = FreshnessThresholds.standard

    @Test func boundaries() {
        #expect(standard.freshness(ofAge: 0) == .live)
        #expect(standard.freshness(ofAge: 59.9) == .live)
        #expect(standard.freshness(ofAge: 60) == .recent)
        #expect(standard.freshness(ofAge: 600) == .recent)
        #expect(standard.freshness(ofAge: 600.1) == .old)
    }

    @Test func negativeAgeIsLive() {
        #expect(standard.freshness(ofAge: -30) == .live)
    }

    @Test func customThresholds() {
        let t = FreshnessThresholds(liveMaxAge: 10, recentMaxAge: 20)
        #expect(t.freshness(ofAge: 9.9) == .live)
        #expect(t.freshness(ofAge: 10) == .recent)
        #expect(t.freshness(ofAge: 20) == .recent)
        #expect(t.freshness(ofAge: 20.1) == .old)
    }

    @Test func friendFreshness() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        func friend(_ updatedAt: Date?) -> FriendState {
            FriendState(id: FriendID(rawValue: 1), name: "", coordinate: nil, updatedAt: updatedAt,
                        source: .internet, battery: nil, accuracyMeters: nil, isPaused: false)
        }
        #expect(friend(nil).freshness(at: now) == nil)
        #expect(friend(now.addingTimeInterval(-30)).freshness(at: now) == .live)
        #expect(friend(now.addingTimeInterval(-120)).freshness(at: now) == .recent)
        #expect(friend(now.addingTimeInterval(-700)).freshness(at: now) == .old)
        let custom = FreshnessThresholds(liveMaxAge: 5, recentMaxAge: 10)
        #expect(friend(now.addingTimeInterval(-30)).freshness(at: now, thresholds: custom) == .old)
    }
}
