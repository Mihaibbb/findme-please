// Adapted from Bitchat (Unlicense): bitchatTests/Services/BLEInboundWriteBufferTests.swift @ 669d5ea
import Foundation
import Testing
@testable import FriendFinderKit

struct BLEInboundWriteBufferTests {
    private let cap = BLEConfig.blePeripheralPendingWriteBufferCapBytes

    // MARK: Whole frames

    @Test
    func wholeFrameInOneWriteIsReturnedExactly() {
        var buffer = BLEInboundWriteBuffer()
        let frame = makeFrame(payloadSize: 70)

        let result = buffer.append(chunks: [chunk(0, frame)], for: "central-1", capBytes: cap)

        #expect(result.frames == [frame])
        #expect(result.status == .complete)
        #expect(result.discardedBytes == 0)
        #expect(result.metadata.accumulatedBytes == frame.count)
        #expect(result.metadata.appendedBytes == frame.count)
        #expect(result.metadata.offsets == [0])
        #expect(buffer.trackedCentralCount == 0)
    }

    @Test
    func headerOnlyFrameWithEmptyPayloadIsWhole() {
        var buffer = BLEInboundWriteBuffer()
        let frame = makeFrame(payloadSize: 0)
        #expect(frame.count == MeshFrameHeader.encodedSize)

        let result = buffer.append(chunks: [chunk(0, frame)], for: "central-1", capBytes: cap)

        #expect(result.frames == [frame])
        #expect(result.status == .complete)
    }

    @Test
    func largestAllowedFrameIsAccepted() {
        var buffer = BLEInboundWriteBuffer()
        let frame = makeFrame(payloadSize: MeshFrame.maxEncodedSize - MeshFrameHeader.encodedSize)
        #expect(frame.count == MeshFrame.maxEncodedSize)

        let result = buffer.append(chunks: [chunk(0, frame)], for: "central-1", capBytes: cap)

        #expect(result.frames == [frame])
        #expect(result.status == .complete)
    }

    @Test
    func slicedWholeFrameIsReturnedWithZeroStartIndex() {
        var buffer = BLEInboundWriteBuffer()
        let frame = makeFrame(payloadSize: 40)

        let result = buffer.append(chunks: [chunk(0, frame.offsetSlice)], for: "central-1", capBytes: cap)

        #expect(result.frames == [frame])
        #expect(result.frames.first?.startIndex == 0)
    }

    // MARK: Offset writes

    @Test
    func aPartialFrameInAPlainWriteIsDroppedAndCounted() {
        // A central never splits a frame across writes: a value written only
        // at offset 0 must hold whole frames. Nothing is kept for the next write.
        var buffer = BLEInboundWriteBuffer()
        let frame = makeFrame(payloadSize: 80)
        let split = frame.count / 2

        let first = buffer.append(chunks: [chunk(0, frame.prefix(split))], for: "central-1", capBytes: cap)
        #expect(first.frames.isEmpty)
        #expect(first.status == .complete)
        #expect(first.discardedBytes == split)
        #expect(buffer.trackedCentralCount == 0)

        // A continuation of what was dropped has nothing to attach to.
        let second = buffer.append(chunks: [chunk(split, frame.suffix(from: split))], for: "central-1", capBytes: cap)
        #expect(second.frames.isEmpty)
        #expect(second.status == .discontiguous)
    }

    @Test
    func wholeFramesThenAPartialOneInAPlainWriteKeepsTheWholeOnes() {
        var buffer = BLEInboundWriteBuffer()
        let frame = makeFrame(payloadSize: 20)
        let next = makeFrame(payloadSize: 50)

        let result = buffer.append(chunks: [chunk(0, frame + next.prefix(30))], for: "central-1", capBytes: cap)
        #expect(result.frames == [frame])
        #expect(result.status == .complete)
        #expect(result.discardedBytes == 30)
        #expect(buffer.trackedCentralCount == 0)
    }

    @Test
    func frameSplitAcrossOffsetWritesInTwoCalls() {
        // A long write whose first callback already carried a chunk above
        // offset 0 may continue in a later callback.
        var buffer = BLEInboundWriteBuffer()
        let frame = makeFrame(payloadSize: 80)
        let split = frame.count / 2

        let first = buffer.append(chunks: longWritePrefix(frame, split), for: "central-1", capBytes: cap)
        #expect(first.frames.isEmpty)
        #expect(first.status == .waiting)
        #expect(first.metadata.accumulatedBytes == split)
        #expect(first.metadata.appendedBytes == split)
        #expect(first.metadata.offsets == [0, split / 2])

        let second = buffer.append(chunks: [chunk(split, frame.suffix(from: split))], for: "central-1", capBytes: cap)
        #expect(second.frames == [frame])
        #expect(second.status == .complete)
        #expect(second.metadata.accumulatedBytes == frame.count)
        #expect(second.metadata.offsets == [split])
        #expect(buffer.trackedCentralCount == 0)
    }

    @Test
    func splitInsideTheHeaderWaitsForTheLength() {
        var buffer = BLEInboundWriteBuffer()
        let frame = makeFrame(payloadSize: 30)

        let first = buffer.append(chunks: longWritePrefix(frame, 10), for: "central-1", capBytes: cap)
        #expect(first.status == .waiting)

        let second = buffer.append(chunks: [chunk(10, frame.suffix(from: 10))], for: "central-1", capBytes: cap)
        #expect(second.frames == [frame])
    }

    @Test
    func multipleOffsetChunksInOneCallAreMerged() {
        var buffer = BLEInboundWriteBuffer()
        let frame = makeFrame(payloadSize: 120)
        let split = frame.count / 3

        let result = buffer.append(
            chunks: [
                chunk(0, frame.prefix(split)),
                chunk(split, frame[split..<(2 * split)]),
                chunk(2 * split, frame.suffix(from: 2 * split))
            ],
            for: "central-1",
            capBytes: cap
        )

        #expect(result.frames == [frame])
        #expect(result.metadata.appendedBytes == frame.count)
        #expect(result.metadata.offsets == [0, split, 2 * split])
    }

    @Test
    func overlappingChunkAfterSlicedFirstChunk() {
        var buffer = BLEInboundWriteBuffer()
        let frame = makeFrame(payloadSize: 60)
        let split = frame.count / 2

        let firstSlice = frame.prefix(split).offsetSlice
        #expect(firstSlice.startIndex != 0)
        // The second chunk rewrites the last two bytes in place, so this
        // callback is a long write and its partial frame is kept.
        let first = buffer.append(
            chunks: [chunk(0, firstSlice), chunk(split - 2, frame[(split - 2)..<split])],
            for: "central-1",
            capBytes: cap
        )
        #expect(first.status == .waiting)

        // Overlapping non-sequential write triggers replaceSubrange on the buffer.
        let second = buffer.append(
            chunks: [chunk(split - 1, frame.suffix(from: split - 1))],
            for: "central-1",
            capBytes: cap
        )
        #expect(second.frames == [frame])
    }

    @Test
    func chunkLeavingAGapIsRejectedAndTheBufferDropped() {
        var buffer = BLEInboundWriteBuffer()
        let frame = makeFrame(payloadSize: 60)

        _ = buffer.append(chunks: [chunk(0, frame.prefix(10))], for: "central-1", capBytes: cap)
        let gap = buffer.append(chunks: [chunk(30, frame.suffix(from: 30))], for: "central-1", capBytes: cap)

        #expect(gap.frames.isEmpty)
        #expect(gap.status == .discontiguous)
        #expect(buffer.trackedCentralCount == 0)
    }

    // MARK: Several frames

    @Test
    func twoFramesBackToBackInOneWrite() {
        var buffer = BLEInboundWriteBuffer()
        let first = makeFrame(payloadSize: 50, ttl: 1)
        let second = makeFrame(payloadSize: 70, ttl: 2)

        let result = buffer.append(chunks: [chunk(0, first + second)], for: "central-1", capBytes: cap)

        #expect(result.frames == [first, second])
        #expect(result.status == .complete)
        #expect(result.discardedBytes == 0)
    }

    @Test
    func twoFramesInConsecutiveWrites() {
        var buffer = BLEInboundWriteBuffer()
        let first = makeFrame(payloadSize: 50, ttl: 1)
        let second = makeFrame(payloadSize: 70, ttl: 2)

        let a = buffer.append(chunks: [chunk(0, first)], for: "central-1", capBytes: cap)
        let b = buffer.append(chunks: [chunk(0, second)], for: "central-1", capBytes: cap)

        #expect(a.frames == [first])
        #expect(b.frames == [second])
    }

    @Test
    func twoOffsetZeroWritesInOneCallYieldBothFrames() {
        var buffer = BLEInboundWriteBuffer()
        let first = makeFrame(payloadSize: 50, ttl: 1)
        let second = makeFrame(payloadSize: 50, ttl: 2)

        let result = buffer.append(chunks: [chunk(0, first), chunk(0, second)], for: "central-1", capBytes: cap)

        #expect(result.frames == [first, second])
        #expect(result.status == .complete)
    }

    @Test
    func trailingBytesAfterAWholeFrameAreDiscarded() {
        var buffer = BLEInboundWriteBuffer()
        let frame = makeFrame(payloadSize: 40)
        let next = makeFrame(payloadSize: 40)

        let result = buffer.append(chunks: [chunk(0, frame + next.prefix(30))], for: "central-1", capBytes: cap)

        #expect(result.frames == [frame])
        #expect(result.status == .complete)
        #expect(result.discardedBytes == 30)
        #expect(buffer.trackedCentralCount == 0)
    }

    // MARK: Bad input

    @Test
    func declaredLengthAboveMaxIsRejectedAndTheBufferReset() {
        var buffer = BLEInboundWriteBuffer()
        // 22 + 159 = 181 bytes declared, one above the cap. Only the header is sent.
        let header = makeHeader(payloadLength: UInt16(MeshFrame.maxEncodedSize - MeshFrameHeader.encodedSize + 1))

        let rejected = buffer.append(chunks: [chunk(0, header)], for: "central-1", capBytes: cap)

        #expect(rejected.frames.isEmpty)
        #expect(rejected.status == .invalidLength(MeshFrame.maxEncodedSize + 1))
        #expect(rejected.discardedBytes == header.count)
        #expect(buffer.trackedCentralCount == 0)

        // The next clean frame is unaffected.
        let frame = makeFrame(payloadSize: 20)
        let next = buffer.append(chunks: [chunk(0, frame)], for: "central-1", capBytes: cap)
        #expect(next.frames == [frame])
    }

    @Test
    func declaredLengthAboveMaxAfterAWholeFrameKeepsTheWholeFrame() {
        var buffer = BLEInboundWriteBuffer()
        let frame = makeFrame(payloadSize: 20)
        let bad = makeHeader(payloadLength: 0xFFFF)

        let result = buffer.append(chunks: [chunk(0, frame + bad)], for: "central-1", capBytes: cap)

        #expect(result.frames == [frame])
        #expect(result.status == .invalidLength(MeshFrameHeader.encodedSize + 0xFFFF))
        #expect(buffer.trackedCentralCount == 0)
    }

    @Test
    func garbageShorterThanAHeaderInAPlainWriteIsDropped() {
        var buffer = BLEInboundWriteBuffer()
        let garbage = Data(hex: "deadbeef00112233")

        let first = buffer.append(chunks: [chunk(0, garbage)], for: "central-1", capBytes: cap)
        #expect(first.frames.isEmpty)
        #expect(first.status == .complete)
        #expect(first.discardedBytes == garbage.count)
        #expect(buffer.trackedCentralCount == 0)

        let frame = makeFrame(payloadSize: 30)
        let second = buffer.append(chunks: [chunk(0, frame)], for: "central-1", capBytes: cap)
        #expect(second.frames == [frame])
        #expect(second.discardedBytes == 0)
    }

    @Test
    func garbageShorterThanAHeaderWaitsAndANewWriteReplacesIt() {
        var buffer = BLEInboundWriteBuffer()
        let garbage = Data(hex: "deadbeef00112233")

        let first = buffer.append(chunks: longWritePrefix(garbage, garbage.count), for: "central-1", capBytes: cap)
        #expect(first.frames.isEmpty)
        #expect(first.status == .waiting)
        #expect(buffer.trackedCentralCount == 1)

        // A write at offset 0 starts a new value: the stale bytes are dropped.
        let frame = makeFrame(payloadSize: 30)
        let second = buffer.append(chunks: [chunk(0, frame)], for: "central-1", capBytes: cap)
        #expect(second.frames == [frame])
        #expect(second.discardedBytes == garbage.count)
        #expect(second.status == .complete)
    }

    @Test
    func newWriteReplacesAStalePartialFrameLongerThanItself() {
        var buffer = BLEInboundWriteBuffer()
        let stale = makeFrame(payloadSize: 150)
        _ = buffer.append(chunks: longWritePrefix(stale, 120), for: "central-1", capBytes: cap)

        let frame = makeFrame(payloadSize: 10)
        let result = buffer.append(chunks: [chunk(0, frame)], for: "central-1", capBytes: cap)

        #expect(result.frames == [frame])
        #expect(result.discardedBytes == 120)
        #expect(result.status == .complete)
    }

    @Test
    func chunkPastTheCapIsRejectedAndALaterFrameDecodes() {
        var buffer = BLEInboundWriteBuffer()

        let oversized = buffer.append(
            chunks: [chunk(0, Data(repeating: 0xAA, count: 8))],
            for: "central-1",
            capBytes: 4
        )
        #expect(oversized.status == .oversized)
        #expect(oversized.metadata.accumulatedBytes == 8)
        #expect(oversized.metadata.appendedBytes == 8)

        let frame = makeFrame(payloadSize: 10)
        let later = buffer.append(chunks: [chunk(0, frame)], for: "central-1", capBytes: cap)
        #expect(later.frames == [frame])
    }

    @Test
    func extremeOrNegativeOffsetRejectsWithoutAllocating() {
        var buffer = BLEInboundWriteBuffer()

        let huge = buffer.append(
            chunks: [chunk(1_000_000_000, Data([0x01, 0x02]))],
            for: "attacker-huge",
            capBytes: cap
        )
        #expect(huge.status == .oversized)

        let overflow = buffer.append(
            chunks: [chunk(Int.max - 1, Data([0x01, 0x02, 0x03]))],
            for: "attacker-overflow",
            capBytes: cap
        )
        #expect(overflow.status == .oversized)

        let negative = buffer.append(
            chunks: [chunk(-4, Data([0x01]))],
            for: "attacker-neg",
            capBytes: cap
        )
        #expect(negative.status == .oversized)
        #expect(buffer.trackedCentralCount == 0)
    }

    @Test
    func emptyChunksAreIgnored() {
        var buffer = BLEInboundWriteBuffer()

        let result = buffer.append(chunks: [chunk(0, Data())], for: "central-1", capBytes: cap)

        #expect(result.frames.isEmpty)
        #expect(result.status == .complete)
        #expect(result.metadata.offsets.isEmpty)
    }

    // MARK: Per-central isolation

    @Test
    func centralsAreIsolated() {
        var buffer = BLEInboundWriteBuffer()
        let frameA = makeFrame(payloadSize: 60, ttl: 1)
        let frameB = makeFrame(payloadSize: 90, ttl: 2)

        _ = buffer.append(chunks: longWritePrefix(frameA, 30), for: "central-a", capBytes: cap)
        _ = buffer.append(chunks: longWritePrefix(frameB, 40), for: "central-b", capBytes: cap)
        #expect(buffer.trackedCentralCount == 2)

        let b = buffer.append(chunks: [chunk(40, frameB.suffix(from: 40))], for: "central-b", capBytes: cap)
        let a = buffer.append(chunks: [chunk(30, frameA.suffix(from: 30))], for: "central-a", capBytes: cap)

        #expect(b.frames == [frameB])
        #expect(a.frames == [frameA])
    }

    @Test
    func removeAllClearsPartialWrites() {
        var buffer = BLEInboundWriteBuffer()
        let frame = makeFrame(payloadSize: 60)
        let split = frame.count / 2

        _ = buffer.append(chunks: longWritePrefix(frame, split), for: "central-1", capBytes: cap)
        buffer.removeAll()

        let result = buffer.append(chunks: [chunk(split, frame.suffix(from: split))], for: "central-1", capBytes: cap)

        // The first half was cleared, so the second half alone leaves a gap.
        #expect(result.frames.isEmpty)
        #expect(result.status == .discontiguous)
    }

    @Test
    func removeForCentralDropsOnlyThatCentralsPartialBuffer() {
        var buffer = BLEInboundWriteBuffer()
        let frame = makeFrame(payloadSize: 60)
        let split = frame.count / 2

        _ = buffer.append(chunks: longWritePrefix(frame, split), for: "central-1", capBytes: cap)
        _ = buffer.append(chunks: longWritePrefix(frame, split), for: "central-2", capBytes: cap)

        buffer.remove(for: "central-1")

        let c1 = buffer.append(chunks: [chunk(split, frame.suffix(from: split))], for: "central-1", capBytes: cap)
        #expect(c1.frames.isEmpty)

        let c2 = buffer.append(chunks: [chunk(split, frame.suffix(from: split))], for: "central-2", capBytes: cap)
        #expect(c2.frames == [frame])
    }

    @Test
    func maxTrackedCentralsEvictsTheOldest() {
        var buffer = BLEInboundWriteBuffer()
        let frame = makeFrame(payloadSize: 60)
        let split = frame.count / 2

        for central in ["central-a", "central-b", "central-c"] {
            _ = buffer.append(
                chunks: longWritePrefix(frame, split),
                for: central,
                capBytes: cap,
                maxTrackedCentrals: 2
            )
        }
        #expect(buffer.trackedCentralCount == 2)

        // central-a was evicted by the cap; central-c survives.
        let a = buffer.append(
            chunks: [chunk(split, frame.suffix(from: split))],
            for: "central-a",
            capBytes: cap,
            maxTrackedCentrals: 2
        )
        #expect(a.frames.isEmpty)

        let c = buffer.append(
            chunks: [chunk(split, frame.suffix(from: split))],
            for: "central-c",
            capBytes: cap,
            maxTrackedCentrals: 2
        )
        #expect(c.frames == [frame])
    }

    // MARK: Length helper

    @Test
    func expectedFrameLengthReadsTheBigEndianPayloadLength() {
        #expect(BLEInboundWriteBuffer.expectedFrameLength(for: Data(count: 21)) == nil)
        #expect(BLEInboundWriteBuffer.expectedFrameLength(for: makeHeader(payloadLength: 0x0102)) == 22 + 0x0102)
        #expect(BLEInboundWriteBuffer.expectedFrameLength(for: makeHeader(payloadLength: 7).offsetSlice) == 29)
    }

    // MARK: Helpers

    private func chunk(_ offset: Int, _ data: Data) -> BLEInboundWriteChunk {
        BLEInboundWriteChunk(offset: offset, data: data)
    }

    /// The first `length` bytes of `data` as one long-write callback: two
    /// chunks, the second above offset 0, so a partial frame is kept for a
    /// continuation. `data` must start at index 0.
    private func longWritePrefix(_ data: Data, _ length: Int) -> [BLEInboundWriteChunk] {
        let half = length / 2
        return [chunk(0, data.prefix(half)), chunk(half, data[half..<length])]
    }

    private func makeHeader(payloadLength: UInt16, ttl: UInt8 = 7) -> Data {
        MeshFrameHeader(
            type: .position,
            ttl: ttl,
            sentAtMillis: 0x0102_0304_0506,
            payloadLength: payloadLength,
            senderID: SessionID(rawValue: 0x0011_2233_4455_6677)
        ).encoded()
    }

    private func makeFrame(payloadSize: Int, ttl: UInt8 = 7) -> Data {
        let payload = Data((0..<payloadSize).map { UInt8(truncatingIfNeeded: $0 &* 7 &+ Int(ttl)) })
        return makeHeader(payloadLength: UInt16(payloadSize), ttl: ttl) + payload
    }
}
