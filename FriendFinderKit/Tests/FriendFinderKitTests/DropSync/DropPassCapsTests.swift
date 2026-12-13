import Foundation
import Testing
@testable import FriendFinderKit

/// A DJ pass must not be a lever against the organizer (DECISIONS 80): organizer drops take
/// precedence over pass drops, and pass drops are capped per pass, in the total, and in how
/// far ahead they may be scheduled.
@Suite struct DropPassCapsTests {
    typealias DJ = DropRulesTests.DJ
    static let start = DropRulesTests.start

    /// A phone that holds the passes of `djs`.
    private func phone(knowing djs: [DJ]) throws -> DropSyncTests.Phone {
        let phone = DropSyncTests.Phone()
        for dj in djs { DropRulesTests.deliver(try dj.pass(), as: .dropPass, to: phone) }
        return phone
    }

    private func give(_ dj: DJ, drops count: Int, from first: Int = 0, to phone: DropSyncTests.Phone) throws {
        for index in 0..<count {
            DropRulesTests.deliver(try dj.drop(fireIn: 10 + Double(first + index) * 10), as: .drop, to: phone)
        }
    }

    private func organizerDrop(_ phone: DropSyncTests.Phone, fireIn: TimeInterval) throws {
        DropRulesTests.deliver(try DropRulesTests.organizerDrop(fireIn: fireIn, duration: 5), as: .drop, to: phone)
    }

    @Test func onePassHoldsAtMostFourDrops() throws {
        let dj = DJ()
        let phone = try phone(knowing: [dj])
        try give(dj, drops: 7, to: phone)
        #expect(DropRulesTests.shown(phone) == DropSyncHub.maxHeldPerPass)
        #expect(DropSyncHub.maxHeldPerPass == 4)
        #expect(phone.hub.counters.full == 3)
    }

    @Test func aPassDropMayBeScheduledAtMost600SecondsAhead() throws {
        let dj = DJ()
        let phone = try phone(knowing: [dj])
        DropRulesTests.deliver(try dj.drop(fireIn: 730), as: .drop, to: phone)
        #expect(DropRulesTests.shown(phone) == 0)
        #expect(phone.hub.counters.tooEarly == 1)
        DropRulesTests.deliver(try dj.drop(fireIn: 590), as: .drop, to: phone)
        #expect(DropRulesTests.shown(phone) == 1)
        // The organizer keeps its hour.
        try organizerDrop(phone, fireIn: 3000)
        #expect(DropRulesTests.shown(phone) == 2)
    }

    @Test func aPassThatSpamsDoesNotCrowdOutAnotherPass() throws {
        let spammer = DJ()
        let honest = DJ()
        let phone = try phone(knowing: [spammer, honest])
        try give(spammer, drops: 16, to: phone)
        try give(honest, drops: 4, from: 20, to: phone)
        let drops = phone.hub.currentDrops()
        #expect(drops.filter { $0.signer == .artist(name: "DJ Test") }.count == 8)
        #expect(DropRulesTests.shown(phone) == 8)
    }

    @Test func passDropsTogetherLeaveRoomForOrganizerDrops() throws {
        let djs = (0..<5).map { _ in DJ() }
        let phone = try phone(knowing: djs)
        for (index, dj) in djs.enumerated() { try give(dj, drops: 4, from: index * 4, to: phone) }
        #expect(DropRulesTests.shown(phone) == DropSyncHub.maxHeldViaPasses)
        #expect(DropSyncHub.maxHeldViaPasses < DropSyncHub.maxHeld)
    }

    /// The scenario of the verifier: a pass holder fills the phone with far-future drops, then
    /// the organizer sends a drop. Before the cap and the precedence it was refused as `.full`.
    @Test func anOrganizerDropIsAcceptedAndFiresAfterAPassHolderFilledThePhone() throws {
        let djs = (0..<4).map { _ in DJ() }
        let phone = try phone(knowing: djs)
        // 16 drops from far ahead, as many as each pass may hold.
        for (index, dj) in djs.enumerated() { try give(dj, drops: 4, from: index * 4, to: phone) }
        // Fill the rest with organizer drops, so only eviction can make room.
        var organizerCount = 0
        for index in 0..<8 where DropRulesTests.shown(phone) < DropSyncHub.maxHeld {
            try organizerDrop(phone, fireIn: 205 + Double(index) * 10)
            organizerCount += 1
        }
        #expect(DropRulesTests.shown(phone) == DropSyncHub.maxHeld)

        let before = phone.hub.counters.full
        try organizerDrop(phone, fireIn: 900)
        #expect(phone.hub.counters.full == before)
        let drops = phone.hub.currentDrops()
        #expect(drops.count == DropSyncHub.maxHeld)
        let fires = drops.contains { abs($0.fireAt.timeIntervalSince(Self.start) - 900) < 0.01 }
        #expect(fires)

        phone.clock.advance(by: 901)
        phone.scheduler.runDue(advancing: 901)
        phone.hub.waitUntilIdle()
        let now = phone.clock.now()
        #expect(phone.hub.currentDrops().contains { $0.signer == .organizer && $0.fireAt <= now && now < $0.endsAt })
    }

    @Test func anOrganizerDropEvictsThePassDropFarthestInTheFutureWhenFull() throws {
        let dj = DJ()
        let phone = try phone(knowing: [dj])
        try give(dj, drops: 4, to: phone) // 10, 20, 30, 40
        for index in 0..<12 { try organizerDrop(phone, fireIn: 100 + Double(index) * 10) }
        #expect(DropRulesTests.shown(phone) == DropSyncHub.maxHeld)
        try organizerDrop(phone, fireIn: 500)
        let times = phone.hub.currentDrops().map { Int($0.fireAt.timeIntervalSince(Self.start).rounded()) }
        #expect(times.count == DropSyncHub.maxHeld)
        #expect(!times.contains(40)) // the farthest pass drop
        #expect(times.contains(10) && times.contains(20) && times.contains(30) && times.contains(500))
    }

    @Test func anOrganizerDropReplacesAPassDropItIsTooCloseTo() throws {
        let dj = DJ()
        let phone = try phone(knowing: [dj])
        DropRulesTests.deliver(try dj.drop(fireIn: 20), as: .drop, to: phone)
        try organizerDrop(phone, fireIn: 21)
        #expect(phone.hub.counters.tooClose == 0)
        let drops = phone.hub.currentDrops()
        #expect(drops.count == 1)
        #expect(drops.first?.signer == .organizer)
        // And a pass drop near an organizer drop is the one refused.
        DropRulesTests.deliver(try dj.drop(fireIn: 22), as: .drop, to: phone)
        #expect(phone.hub.counters.tooClose == 1)
        #expect(DropRulesTests.shown(phone) == 1)
    }

    @Test func anOrganizerDropTooCloseToAnOrganizerDropIsStillRefusedAndEvictsNothing() throws {
        let dj = DJ()
        let phone = try phone(knowing: [dj])
        try organizerDrop(phone, fireIn: 20)
        DropRulesTests.deliver(try dj.drop(fireIn: 30), as: .drop, to: phone)
        // Close to both: refused, and the pass drop stays.
        DropRulesTests.deliver(try DropRulesTests.organizerDrop(fireIn: 25, duration: 8), as: .drop, to: phone)
        #expect(phone.hub.counters.tooClose == 1)
        #expect(DropRulesTests.shown(phone) == 2)
    }
}
