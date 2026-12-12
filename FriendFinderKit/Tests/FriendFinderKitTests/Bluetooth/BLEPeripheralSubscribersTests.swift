import Foundation
import Testing
@testable import FriendFinderKit

struct BLEPeripheralSubscribersTests {
    private let a = UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!
    private let b = UUID(uuidString: "00000000-0000-0000-0000-00000000000B")!
    private let c = UUID(uuidString: "00000000-0000-0000-0000-00000000000C")!

    @Test
    func subscribeWhileUsableOpensOnce() {
        var subscribers = BLEPeripheralSubscribers<String>()

        let first = subscribers.subscribe(id: a, central: "a1", open: true)
        let again = subscribers.subscribe(id: a, central: "a2", open: true)

        #expect(first)
        #expect(!again)
        #expect(subscribers.count == 1)
        #expect(subscribers.isOpen(a))
        // A repeated callback refreshes the central object.
        #expect(subscribers.openCentral(for: a) == "a2")
    }

    @Test
    func subscribeWhileNotUsableTracksButDoesNotOpen() {
        var subscribers = BLEPeripheralSubscribers<String>()

        let opened = subscribers.subscribe(id: a, central: "a", open: false)

        #expect(!opened)
        #expect(subscribers.count == 1)
        #expect(!subscribers.isOpen(a))
        #expect(subscribers.openCentral(for: a) == nil)
        #expect(subscribers.openEntries.isEmpty)
    }

    @Test
    func unsubscribeReportsWhetherTheLinkWasOpen() {
        var subscribers = BLEPeripheralSubscribers<String>()
        _ = subscribers.subscribe(id: a, central: "a", open: true)
        _ = subscribers.subscribe(id: b, central: "b", open: false)

        let wasOpenA = subscribers.unsubscribe(id: a)
        let wasOpenB = subscribers.unsubscribe(id: b)
        let wasOpenC = subscribers.unsubscribe(id: c)

        #expect(wasOpenA)
        #expect(!wasOpenB)
        #expect(!wasOpenC)
        #expect(subscribers.count == 0)
    }

    @Test
    func restoredCentralsOpenTogetherInOrder() {
        var subscribers = BLEPeripheralSubscribers<String>()
        subscribers.restore(id: b, central: "b")
        subscribers.restore(id: a, central: "a")
        #expect(subscribers.openEntries.isEmpty)

        let opened = subscribers.openAll()
        let openedAgain = subscribers.openAll()

        #expect(opened == [b, a])
        #expect(openedAgain.isEmpty)
        #expect(subscribers.openEntries.map(\.id) == [b, a])
    }

    @Test
    func restoringTwiceKeepsOneEntry() {
        var subscribers = BLEPeripheralSubscribers<String>()
        subscribers.restore(id: a, central: "a")
        subscribers.restore(id: a, central: "a")
        #expect(subscribers.count == 1)
    }

    @Test
    func subscribeAfterRestoreOpensThatLinkOnly() {
        var subscribers = BLEPeripheralSubscribers<String>()
        subscribers.restore(id: a, central: "a")
        subscribers.restore(id: b, central: "b")

        let opened = subscribers.subscribe(id: a, central: "a", open: true)
        let rest = subscribers.openAll()

        #expect(opened)
        #expect(rest == [b])
    }

    @Test
    func closeAllKeepsSubscriptionsForAReopen() {
        var subscribers = BLEPeripheralSubscribers<String>()
        _ = subscribers.subscribe(id: a, central: "a", open: true)
        _ = subscribers.subscribe(id: b, central: "b", open: false)

        let closed = subscribers.closeAll()
        #expect(closed == [a])
        #expect(subscribers.count == 2)
        #expect(subscribers.openEntries.isEmpty)

        let reopened = subscribers.openAll()
        #expect(reopened == [a, b])
    }

    @Test
    func removeAllReturnsOnlyOpenLinks() {
        var subscribers = BLEPeripheralSubscribers<String>()
        _ = subscribers.subscribe(id: a, central: "a", open: true)
        _ = subscribers.subscribe(id: b, central: "b", open: false)
        _ = subscribers.subscribe(id: c, central: "c", open: true)

        let removed = subscribers.removeAll()
        let removedAgain = subscribers.removeAll()

        #expect(removed == [a, c])
        #expect(subscribers.count == 0)
        #expect(removedAgain.isEmpty)
    }
}
