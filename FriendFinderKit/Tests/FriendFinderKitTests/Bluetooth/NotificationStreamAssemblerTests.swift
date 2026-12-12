// Adapted from Bitchat (Unlicense): bitchatTests/NotificationStreamAssemblerTests.swift @ 669d5ea
//
// Re-framed on our header (22 bytes, payloadLength at offset 12, max frame 180).
// Bitchat's padding and compressed-file tests are gone: we never pad or compress.
// The assembler keeps no state between notifications, so Bitchat's tests for
// frames split across notifications, the stall reset and the buffer cap are
// replaced by tests that nothing carries over.
import Foundation
import Testing
@testable import FriendFinderKit

struct NotificationStreamAssemblerTests {
    private static func makeFrame(sentAtMillis: UInt64 = 0x0102030405, payload: Data = Data([0xDE, 0xAD, 0xBE, 0xEF])) -> Data {
        let header = MeshFrameHeader(
            type: .position,
            ttl: 3,
            sentAtMillis: sentAtMillis,
            payloadLength: UInt16(payload.count),
            senderID: SessionID(rawValue: 0x0011_2233_4455_6677)
        )
        return MeshFrame(header: header, payload: payload).encoded()
    }

    /// A header declaring `payloadLength`, without its payload.
    private static func makeHeader(payloadLength: UInt16) -> Data {
        MeshFrameHeader(
            type: .position,
            ttl: 7,
            sentAtMillis: 1,
            payloadLength: payloadLength,
            senderID: SessionID(rawValue: 1)
        ).encoded()
    }

    @Test func oneFramePerNotification() throws {
        let assembler = NotificationStreamAssembler()
        let first = Self.makeFrame(sentAtMillis: 0xABC)
        let second = Self.makeFrame(sentAtMillis: 0xDEF, payload: Data(repeating: 0x42, count: 80))

        let r1 = assembler.append(first)
        #expect(r1.frames == [first])
        #expect(r1.droppedPrefixes.isEmpty)
        #expect(!r1.invalidLength)
        #expect(r1.discardedBytes == 0)

        let r2 = assembler.append(second)
        #expect(r2.frames == [second])
        #expect(r2.discardedBytes == 0)
        let decoded = try MeshFrame(decoding: try #require(r2.frames.first))
        #expect(decoded.header.sentAtMillis == 0xDEF)
    }

    @Test func twoFramesInOneNotification() {
        let assembler = NotificationStreamAssembler()
        let frame1 = Self.makeFrame(sentAtMillis: 1)
        let frame2 = Self.makeFrame(sentAtMillis: 2, payload: Data(repeating: 0x55, count: 30))

        let result = assembler.append(frame1 + frame2)
        #expect(result.frames == [frame1, frame2])
        #expect(result.discardedBytes == 0)
    }

    @Test func aPartialFrameIsDroppedAndCounted() {
        let assembler = NotificationStreamAssembler()
        let frame = Self.makeFrame(payload: Data(repeating: 0x44, count: 100))

        let result = assembler.append(frame.prefix(60))
        #expect(result.frames.isEmpty)
        #expect(!result.invalidLength)
        #expect(result.discardedBytes == 60)
    }

    @Test func aMalformedNotificationDoesNotEatTheNextFrame() {
        // The review's trigger: a header declaring 150 bytes followed by only
        // 30, then a valid position. Bitchat prepended the 52 bytes to the next
        // notification, so the valid frame was misframed or discarded.
        let assembler = NotificationStreamAssembler()
        let malformed = Self.makeHeader(payloadLength: 128) + Data(repeating: 0x01, count: 30)
        let valid = Self.makeFrame(payload: Data(repeating: 0x42, count: 60))

        let bad = assembler.append(malformed)
        #expect(bad.frames.isEmpty)
        #expect(bad.discardedBytes == malformed.count)

        let good = assembler.append(valid)
        #expect(good.frames == [valid])
        #expect(good.droppedPrefixes.isEmpty)
        #expect(good.discardedBytes == 0)
    }

    @Test func aFrameSplitAcrossNotificationsIsNotReassembled() {
        let assembler = NotificationStreamAssembler()
        let frame = Self.makeFrame()
        let cut = 20

        let first = assembler.append(frame.prefix(cut))
        let second = assembler.append(frame.suffix(from: cut))
        #expect(first.frames.isEmpty)
        #expect(second.frames.isEmpty)
        #expect(first.discardedBytes + second.discardedBytes + second.droppedPrefixes.count == frame.count)
    }

    @Test func oneAndAHalfFramesKeepsTheWholeOne() {
        let assembler = NotificationStreamAssembler()
        let frame1 = Self.makeFrame(sentAtMillis: 1)
        let frame2 = Self.makeFrame(sentAtMillis: 2, payload: Data(repeating: 0x33, count: 50))

        let result = assembler.append(frame1 + frame2.prefix(30))
        #expect(result.frames == [frame1])
        #expect(result.discardedBytes == 30)
    }

    @Test func acceptsAFrameOfExactlyTheMaximumSize() {
        let assembler = NotificationStreamAssembler()
        let payload = Data(repeating: 0x7F, count: MeshFrame.maxEncodedSize - MeshFrameHeader.encodedSize)
        let frame = Self.makeFrame(payload: payload)
        #expect(frame.count == MeshFrame.maxEncodedSize)

        let result = assembler.append(frame)
        #expect(result.frames == [frame])
        #expect(!result.invalidLength)
    }

    @Test func declaredLengthAboveMaximumEndsTheNotification() {
        let assembler = NotificationStreamAssembler()
        // 22 + 159 = 181 bytes declared.
        let oversizedHeader = Self.makeHeader(payloadLength: UInt16(MeshFrame.maxEncodedSize - MeshFrameHeader.encodedSize + 1))
        let notification = oversizedHeader + Data(repeating: 0x01, count: 40)

        let result = assembler.append(notification)
        #expect(result.frames.isEmpty)
        #expect(result.invalidLength)
        #expect(result.discardedBytes == notification.count)

        // The next notification is decoded on its own.
        let good = Self.makeFrame()
        #expect(assembler.append(good).frames == [good])
    }

    @Test func aWholeFrameBeforeAnInvalidLengthIsKept() {
        let assembler = NotificationStreamAssembler()
        let frame = Self.makeFrame()
        let result = assembler.append(frame + Self.makeHeader(payloadLength: UInt16.max))
        #expect(result.frames == [frame])
        #expect(result.invalidLength)
        #expect(result.discardedBytes == MeshFrameHeader.encodedSize)
    }

    @Test func dropsInvalidPrefixByte() throws {
        let assembler = NotificationStreamAssembler()
        let frame = Self.makeFrame(sentAtMillis: 0xF00)
        var noisyFrame = Data([0x00])
        noisyFrame.append(frame)

        let result = assembler.append(noisyFrame)
        #expect(result.droppedPrefixes == [0x00])
        #expect(result.frames.count == 1)
        #expect(!result.invalidLength)

        let decoded = try MeshFrame(decoding: result.frames[0])
        #expect(decoded.header.sentAtMillis == 0xF00)
    }

    @Test func garbageBytesAreDroppedUntilAFrameStarts() {
        let assembler = NotificationStreamAssembler()
        // Bitchat v2 frames and padding bytes are garbage to us: only version 1 starts a frame.
        let garbage = Data([0x02, 0xFF, 0x10, 0x10, 0x7E, 0x00, 0x99])
        let frame = Self.makeFrame()

        let result = assembler.append(garbage + frame)
        #expect(result.droppedPrefixes == Array(garbage))
        #expect(result.frames == [frame])
        #expect(result.discardedBytes == 0)
    }

    @Test func pureGarbageYieldsNoFrame() {
        let assembler = NotificationStreamAssembler()
        let garbage = Data((0..<64).map { UInt8(0x80 | ($0 & 0x3F)) })

        let result = assembler.append(garbage)
        #expect(result.frames.isEmpty)
        // Bytes are skipped while a whole header could still follow; the tail
        // shorter than a header is discarded.
        #expect(result.droppedPrefixes.count == garbage.count - MeshFrameHeader.encodedSize + 1)
        #expect(result.discardedBytes == MeshFrameHeader.encodedSize - 1)
    }

    @Test func aShortTailIsDiscarded() {
        let assembler = NotificationStreamAssembler()
        let frame = Self.makeFrame()

        let result = assembler.append(frame + Data(repeating: 0, count: 10))
        #expect(result.frames == [frame])
        #expect(!result.invalidLength)
        #expect(result.discardedBytes == 10)
    }

    @Test func anEmptyNotificationYieldsNothing() {
        let result = NotificationStreamAssembler().append(Data())
        #expect(result == .init(frames: [], droppedPrefixes: [], invalidLength: false, discardedBytes: 0))
    }

    @Test func acceptsSlicesWithNonZeroStartIndex() {
        let assembler = NotificationStreamAssembler()
        let frame = Self.makeFrame()
        let result = assembler.append(frame.offsetSlice)
        #expect(result.frames == [frame])

        let pair = (Self.makeFrame(sentAtMillis: 7) + frame).offsetSlice
        #expect(assembler.append(pair).frames.count == 2)
    }
}
