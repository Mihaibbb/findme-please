// Adapted from Bitchat (Unlicense): bitchatTests/Services/BLEOutboundWriteBufferTests.swift @ 669d5ea
import Foundation
import Testing
@testable import FriendFinderKit

struct BLEOutboundWriteBufferTests {
    // Stand-in for Bitchat's removed `.fileTransfer` priority: between fragments and `.low`.
    private static let bulk = BLEOutboundWritePriority(level: 2, suborder: Int.max - 1)

    @Test
    func enqueueOrdersWritesByPriority() {
        var buffer = BLEOutboundWriteBuffer()
        let peerID = "peer-1"

        _ = buffer.enqueue(
            data: Data(repeating: 0x01, count: 4),
            for: peerID,
            priority: Self.bulk,
            capBytes: 64
        )
        _ = buffer.enqueue(
            data: Data(repeating: 0x02, count: 4),
            for: peerID,
            priority: .high,
            capBytes: 64
        )
        _ = buffer.enqueue(
            data: Data(repeating: 0x03, count: 4),
            for: peerID,
            priority: .fragment(totalFragments: 2),
            capBytes: 64
        )

        let writes = buffer.takeAll(for: peerID)

        #expect(writes.map { Int($0.data.first ?? 0) } == [0x02, 0x03, 0x01])
    }

    @Test
    func enqueueTrimsLowestPriorityItemsToCap() {
        var buffer = BLEOutboundWriteBuffer()
        let peerID = "peer-1"

        _ = buffer.enqueue(data: Data(repeating: 0x01, count: 8), for: peerID, priority: .low, capBytes: 16)
        _ = buffer.enqueue(data: Data(repeating: 0x02, count: 8), for: peerID, priority: Self.bulk, capBytes: 16)
        let result = buffer.enqueue(data: Data(repeating: 0x03, count: 8), for: peerID, priority: .high, capBytes: 16)

        if case let .enqueued(trimmedBytes, remainingBytes) = result {
            #expect(trimmedBytes == 8)
            #expect(remainingBytes == 16)
        } else {
            Issue.record("Expected buffered write to trim, not drop as oversized")
        }

        let writes = buffer.takeAll(for: peerID)

        #expect(writes.map { Int($0.data.first ?? 0) } == [0x03, 0x02])
    }

    @Test
    func enqueueRejectsOversizedSingleChunk() {
        var buffer = BLEOutboundWriteBuffer()

        let result = buffer.enqueue(
            data: Data(repeating: 0x01, count: 32),
            for: "peer-1",
            priority: .high,
            capBytes: 16
        )

        if case let .oversized(bytes) = result {
            #expect(bytes == 32)
        } else {
            Issue.record("Expected oversized write to be rejected")
        }

        #expect(buffer.peripheralIDs.isEmpty)
    }

    @Test
    func acceptanceReportsWhenNewLowPriorityWriteIsTrimmed() {
        var buffer = BLEOutboundWriteBuffer()
        let peerID = "peer-1"
        _ = buffer.enqueue(
            data: Data(repeating: 0x01, count: 8),
            for: peerID,
            priority: .high,
            capBytes: 8
        )

        let attempt = buffer.enqueueReportingAcceptance(
            data: Data(repeating: 0x02, count: 8),
            for: peerID,
            priority: .low,
            capBytes: 8
        )

        #expect(!attempt.accepted)
        #expect(buffer.takeAll(for: peerID).compactMap(\.data.first) == [0x01])
    }

    @Test
    func aFullQueueOfPositionsDropsTheOldestNotTheNewest() {
        // Bitchat trimmed the tail, which for equal priorities is the frame
        // just offered: a full queue kept stale positions and refused the newest.
        var buffer = BLEOutboundWriteBuffer()
        let peerID = "peer-1"
        _ = buffer.enqueue(data: Data(repeating: 0x01, count: 8), for: peerID, priority: .high, capBytes: 16)
        _ = buffer.enqueue(data: Data(repeating: 0x02, count: 8), for: peerID, priority: .high, capBytes: 16)

        let attempt = buffer.enqueueReportingAcceptance(
            data: Data(repeating: 0x03, count: 8),
            for: peerID,
            priority: .high,
            capBytes: 16
        )

        #expect(attempt.accepted)
        #expect(attempt.trimmedCount == 1)
        #expect(buffer.takeAll(for: peerID).compactMap(\.data.first) == [0x02, 0x03])
    }

    @Test
    func drainDropsWritesOlderThanTheMaximumAge() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        var buffer = BLEOutboundWriteBuffer()
        let peerID = "peer-1"
        _ = buffer.enqueue(data: Data([1]), for: peerID, priority: .high, capBytes: 100, now: start)
        _ = buffer.enqueue(data: Data([2]), for: peerID, priority: .high, capBytes: 100, now: start.addingTimeInterval(1))
        _ = buffer.enqueue(data: Data([3]), for: peerID, priority: .high, capBytes: 100, now: start.addingTimeInterval(3))

        var sent: [Data] = []
        let result = buffer.drain(for: peerID, now: start.addingTimeInterval(7), maxAge: 5) { item in
            sent.append(item.data)
            return true
        }

        #expect(result == .init(sent: 1, expired: 2))
        #expect(sent == [Data([3])])
        #expect(buffer.isEmpty(for: peerID))
        #expect(buffer.isEmpty)
    }

    @Test
    func drainKeepsUnsentWritesInOrderUnderBackpressure() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        var buffer = BLEOutboundWriteBuffer()
        let peerID = "peer-1"
        for byte in UInt8(1)...3 {
            _ = buffer.enqueue(data: Data([byte]), for: peerID, priority: .high, capBytes: 100, now: start)
        }
        var budget = 1
        let result = buffer.drain(for: peerID, now: start, maxAge: 5) { _ in
            defer { budget -= 1 }
            return budget > 0
        }
        #expect(result == .init(sent: 1, expired: 0))
        #expect(!buffer.isEmpty(for: peerID))
        #expect(buffer.takeAll(for: peerID).map(\.data) == [Data([2]), Data([3])])
    }

    @Test
    func disconnectDiscardRemovesOnlyThatPeripheralQueue() {
        var buffer = BLEOutboundWriteBuffer()
        _ = buffer.enqueue(data: Data([1]), for: "gone", priority: .high, capBytes: 100)
        _ = buffer.enqueue(data: Data([2]), for: "live", priority: .high, capBytes: 100)

        buffer.discardAll(for: "gone")

        #expect(buffer.takeAll(for: "gone").isEmpty)
        #expect(buffer.takeAll(for: "live").map(\.data) == [Data([2])])
    }
}
