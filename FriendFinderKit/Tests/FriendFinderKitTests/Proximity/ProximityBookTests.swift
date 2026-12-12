import Foundation
import Testing
@testable import FriendFinderKit

@Suite struct DirectLinkMapTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private let ana = FriendID(rawValue: 1)
    private let bogdan = FriendID(rawValue: 2)
    private let l1 = LinkID(rawValue: "l1")
    private let l2 = LinkID(rawValue: "l2")

    @Test func aDirectFrameMapsTheLinkToTheFriend() {
        var map = DirectLinkMap()
        map.note(friend: ana, on: l1, at: t0)
        #expect(map.friend(on: l1, now: t0.addingTimeInterval(1)) == ana)
        #expect(map.links(of: ana, now: t0) == [l1])
        #expect(map.friends(now: t0) == [ana])
        #expect(map.friend(on: l2, now: t0) == nil)
    }

    @Test func theMappingIsForgottenAfterThirtySecondsWithoutAFrame() {
        var map = DirectLinkMap()
        map.note(friend: ana, on: l1, at: t0)
        #expect(map.friend(on: l1, now: t0.addingTimeInterval(30)) == ana)
        #expect(map.friend(on: l1, now: t0.addingTimeInterval(30.5)) == nil)
        map.prune(now: t0.addingTimeInterval(31))
        #expect(map.liveLinks(now: t0.addingTimeInterval(1)).isEmpty)
    }

    @Test func aNewFrameRefreshesTheMapping() {
        var map = DirectLinkMap()
        map.note(friend: ana, on: l1, at: t0)
        map.note(friend: ana, on: l1, at: t0.addingTimeInterval(25))
        #expect(map.friend(on: l1, now: t0.addingTimeInterval(50)) == ana)
    }

    @Test func aClosedLinkIsForgotten() {
        var map = DirectLinkMap()
        map.note(friend: ana, on: l1, at: t0)
        map.remove(link: l1)
        #expect(map.friend(on: l1, now: t0) == nil)
    }

    @Test func aLinkBelongsToTheLastFriendHeardOnIt() {
        var map = DirectLinkMap()
        map.note(friend: ana, on: l1, at: t0)
        map.note(friend: bogdan, on: l1, at: t0.addingTimeInterval(1))
        #expect(map.friend(on: l1, now: t0.addingTimeInterval(2)) == bogdan)
        #expect(map.links(of: ana, now: t0.addingTimeInterval(2)).isEmpty)
    }

    @Test func aFriendWithTwoLinksListsTheFreshestFirst() {
        var map = DirectLinkMap()
        map.note(friend: ana, on: l1, at: t0)
        map.note(friend: ana, on: l2, at: t0.addingTimeInterval(5))
        #expect(map.links(of: ana, now: t0.addingTimeInterval(6)) == [l2, l1])
    }

    @Test func aStampInTheFutureIsNotLive() {
        var map = DirectLinkMap()
        map.note(friend: ana, on: l1, at: t0.addingTimeInterval(100))
        #expect(map.friend(on: l1, now: t0) == nil)
    }

    @Test func theMapHasACapacity() {
        var map = DirectLinkMap()
        for index in 0..<(DirectLinkMap.capacity + 10) {
            map.note(friend: ana, on: LinkID(rawValue: "x\(index)"), at: t0.addingTimeInterval(Double(index) * 0.01))
        }
        #expect(map.liveLinks(now: t0.addingTimeInterval(1)).count == DirectLinkMap.capacity)
    }
}

@Suite struct ProximityBookTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private let ana = FriendID(rawValue: 1)
    private let central = LinkID(rawValue: "central")
    private let peripheral = LinkID(rawValue: "peripheral")

    private func read(_ book: inout ProximityBook, _ rssi: Int, on link: LinkID, from start: Date, count: Int = 8) {
        for index in 0..<count {
            book.addReading(rssi: rssi, on: link, at: start.addingTimeInterval(Double(index) * 0.5))
        }
    }

    @Test func aSignalWithoutAMappedFriendBelongsToNobody() {
        var book = ProximityBook()
        read(&book, -60, on: central, from: t0)
        #expect(book.proximities(now: t0.addingTimeInterval(4)).isEmpty)
    }

    @Test func aMappedFriendWithoutASignalIsHeardDirectlyButHasNoProximity() {
        var book = ProximityBook()
        book.noteDirect(friend: ana, on: peripheral, at: t0)
        #expect(book.isHeardDirectly(ana, now: t0))
        #expect(book.proximity(of: ana, now: t0) == nil)
        #expect(book.priorityLinks(now: t0) == [peripheral])
    }

    @Test func aFriendWithTwoLinksTakesTheOneThatHasAReading() throws {
        var book = ProximityBook()
        book.noteDirect(friend: ana, on: central, at: t0)
        book.noteDirect(friend: ana, on: peripheral, at: t0.addingTimeInterval(1)) // fresher, but no signal
        read(&book, -62, on: central, from: t0)
        let proximity = try #require(book.proximity(of: ana, now: t0.addingTimeInterval(4)))
        #expect(proximity.band == .veryClose)
    }

    @Test func theFreshestReadingWinsBetweenTwoLinksWithSignals() throws {
        var book = ProximityBook()
        book.noteDirect(friend: ana, on: central, at: t0)
        book.noteDirect(friend: ana, on: peripheral, at: t0)
        read(&book, -90, on: central, from: t0)
        read(&book, -56, on: peripheral, from: t0.addingTimeInterval(3))
        let proximity = try #require(book.proximity(of: ana, now: t0.addingTimeInterval(8)))
        #expect(proximity.band == .touching)
    }

    @Test func aClosedLinkTakesItsMappingAndItsSignalAway() {
        var book = ProximityBook()
        book.noteDirect(friend: ana, on: central, at: t0)
        read(&book, -60, on: central, from: t0)
        #expect(book.proximity(of: ana, now: t0.addingTimeInterval(4)) != nil)
        book.linkClosed(central)
        #expect(book.proximity(of: ana, now: t0.addingTimeInterval(4)) == nil)
        #expect(!book.isHeardDirectly(ana, now: t0.addingTimeInterval(4)))
        #expect(book.priorityLinks(now: t0).isEmpty)
    }

    @Test func withoutADirectFrameForThirtySecondsTheProximityGoes() {
        var book = ProximityBook()
        book.noteDirect(friend: ana, on: central, at: t0)
        for second in stride(from: 0.0, through: 28, by: 2) {
            book.addReading(rssi: -60, on: central, at: t0.addingTimeInterval(second))
        }
        #expect(book.proximity(of: ana, now: t0.addingTimeInterval(29)) != nil)
        #expect(book.proximity(of: ana, now: t0.addingTimeInterval(31)) == nil)
        #expect(!book.isHeardDirectly(ana, now: t0.addingTimeInterval(31)))
    }

    @Test func aStaleSignalIsDroppedByPrune() {
        var book = ProximityBook()
        book.noteDirect(friend: ana, on: central, at: t0)
        read(&book, -60, on: central, from: t0)
        book.prune(now: t0.addingTimeInterval(60))
        book.noteDirect(friend: ana, on: central, at: t0.addingTimeInterval(60))
        #expect(book.proximity(of: ana, now: t0.addingTimeInterval(60)) == nil)
    }

    @Test func removeAllForgetsEverything() {
        var book = ProximityBook()
        book.noteDirect(friend: ana, on: central, at: t0)
        read(&book, -60, on: central, from: t0)
        book.removeAll()
        #expect(book == ProximityBook())
    }
}
