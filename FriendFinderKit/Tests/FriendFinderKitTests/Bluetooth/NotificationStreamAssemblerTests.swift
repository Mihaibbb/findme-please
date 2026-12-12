// Adapted from Bitchat (Unlicense): bitchatTests/NotificationStreamAssemblerTests.swift @ 669d5ea
//
// Re-framed on our header (22 bytes, payloadLength at offset 12, max frame 180).
// Bitchat's padding and compressed-file tests are gone: we never pad or compress.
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
        var assembler = NotificationStreamAssembler()
        let first = Self.makeFrame(sentAtMillis: 0xABC)
        let second = Self.makeFrame(sentAtMillis: 0xDEF, payload: Data(repeating: 0x42, count: 80))

        let r1 = assembler.append(first)
        #expect(r1.frames == [first])
        #expect(r1.droppedPrefixes.isEmpty)
        #expect(!r1.reset)

        let r2 = assembler.append(second)
        #expect(r2.frames == [second])
        #expect(assembler.bufferedByteCount == 0)
        let decoded = try MeshFrame(decoding: try #require(r2.frames.first))
        #expect(decoded.header.sentAtMillis == 0xDEF)
    }

    @Test func assemblesSingleFrameAcrossChunks() throws {
        var assembler = NotificationStreamAssembler()
        let frame = Self.makeFrame()

        let payloadLen = (Int(frame[12]) << 8) | Int(frame[13])
        #expect(payloadLen == 4)

        let splitIndex = min(20, max(1, frame.count / 2))
        let first = frame.prefix(splitIndex)
        let second = frame.suffix(from: splitIndex)
        #expect(first.count + second.count == frame.count)

        var result = assembler.append(first)
        #expect(result.frames.isEmpty)
        #expect(result.droppedPrefixes.isEmpty)
        #expect(!result.reset)

        result = assembler.append(second)
        #expect(result.frames.count == 1)
        #expect(result.droppedPrefixes.isEmpty)
        #expect(!result.reset)

        let frameData = try #require(result.frames.first, "Missing frame data")
        #expect(frameData == frame)
        let decoded = try MeshFrame(decoding: frameData)
        #expect(decoded.payload == Data([0xDE, 0xAD, 0xBE, 0xEF]))
        #expect(decoded.header.sentAtMillis == 0x0102030405)

        var directAssembler = NotificationStreamAssembler()
        let directResult = directAssembler.append(frame)
        #expect(directResult.frames.first?.count == frame.count)
    }

    @Test func frameSplitAcrossThreeNotificationsInsideHeaderAndPayload() {
        var assembler = NotificationStreamAssembler()
        let frame = Self.makeFrame(payload: Data(repeating: 0x5A, count: 100))

        // Cut inside the length field, then inside the payload.
        #expect(assembler.append(frame[0..<13]).frames.isEmpty)
        #expect(assembler.append(frame[13..<60]).frames.isEmpty)
        let result = assembler.append(frame[60...])
        #expect(result.frames == [frame])
        #expect(!result.reset)
    }

    @Test func assemblesMultipleFramesSequentially() throws {
        var assembler = NotificationStreamAssembler()
        let frame1 = Self.makeFrame(sentAtMillis: 0xABC)
        let frame2 = Self.makeFrame(sentAtMillis: 0xDEF)

        var combined = Data()
        combined.append(frame1)
        combined.append(frame2)
        let firstChunk = combined.prefix(20)
        let secondChunk = combined.suffix(from: 20)

        var result = assembler.append(firstChunk)
        #expect(result.frames.isEmpty)

        result = assembler.append(secondChunk)
        #expect(result.frames.count == 2)

        let decoded1 = try MeshFrame(decoding: result.frames[0])
        let decoded2 = try MeshFrame(decoding: result.frames[1])
        #expect(decoded1.header.sentAtMillis == 0xABC)
        #expect(decoded2.header.sentAtMillis == 0xDEF)
    }

    @Test func twoFramesInOneNotification() {
        var assembler = NotificationStreamAssembler()
        let frame1 = Self.makeFrame(sentAtMillis: 1, payload: Data(repeating: 0x11, count: 70))
        let frame2 = Self.makeFrame(sentAtMillis: 2, payload: Data(repeating: 0x22, count: 70))

        let result = assembler.append(frame1 + frame2)
        #expect(result.frames == [frame1, frame2])
        #expect(result.droppedPrefixes.isEmpty)
        #expect(!result.reset)
        #expect(assembler.bufferedByteCount == 0)
    }

    @Test func oneAndAHalfFramesThenTheRest() {
        var assembler = NotificationStreamAssembler()
        let frame1 = Self.makeFrame(sentAtMillis: 1)
        let frame2 = Self.makeFrame(sentAtMillis: 2, payload: Data(repeating: 0x33, count: 50))
        let stream = frame1 + frame2
        let cut = frame1.count + 30

        let r1 = assembler.append(stream[..<cut])
        #expect(r1.frames == [frame1])
        #expect(assembler.bufferedByteCount == 30)

        let r2 = assembler.append(stream[cut...])
        #expect(r2.frames == [frame2])
    }

    @Test func acceptsAFrameOfExactlyTheMaximumSize() {
        var assembler = NotificationStreamAssembler()
        let payload = Data(repeating: 0x7F, count: MeshFrame.maxEncodedSize - MeshFrameHeader.encodedSize)
        let frame = Self.makeFrame(payload: payload)
        #expect(frame.count == MeshFrame.maxEncodedSize)

        let result = assembler.append(frame)
        #expect(result.frames == [frame])
        #expect(!result.reset)
    }

    @Test func declaredLengthAboveMaximumResetsTheStream() {
        var assembler = NotificationStreamAssembler()
        // 22 + 159 = 181 bytes declared.
        let oversizedHeader = Self.makeHeader(payloadLength: UInt16(MeshFrame.maxEncodedSize - MeshFrameHeader.encodedSize + 1))

        let result = assembler.append(oversizedHeader + Data(repeating: 0x01, count: 40))
        #expect(result.frames.isEmpty)
        #expect(result.reset)
        #expect(assembler.bufferedByteCount == 0)

        // The stream recovers on the next whole frame.
        let good = Self.makeFrame()
        #expect(assembler.append(good).frames == [good])
    }

    @Test func maximumDeclaredLengthResetsTheStream() {
        var assembler = NotificationStreamAssembler()
        let result = assembler.append(Self.makeHeader(payloadLength: UInt16.max))
        #expect(result.reset)
        #expect(result.frames.isEmpty)
    }

    @Test func dropsInvalidPrefixByte() throws {
        var assembler = NotificationStreamAssembler()
        let frame = Self.makeFrame(sentAtMillis: 0xF00)
        var noisyFrame = Data([0x00])
        noisyFrame.append(frame)

        let result = assembler.append(noisyFrame)
        #expect(result.droppedPrefixes == [0x00])
        #expect(result.frames.count == 1)
        #expect(result.reset == false)

        let decoded = try MeshFrame(decoding: result.frames[0])
        #expect(decoded.header.sentAtMillis == 0xF00)
    }

    @Test func garbageBytesAreDroppedUntilAFrameStarts() {
        var assembler = NotificationStreamAssembler()
        // Bitchat v2 frames and padding bytes are garbage to us: only version 1 starts a frame.
        let garbage = Data([0x02, 0xFF, 0x10, 0x10, 0x7E, 0x00, 0x99])
        let frame = Self.makeFrame()

        let result = assembler.append(garbage + frame)
        #expect(result.droppedPrefixes == Array(garbage))
        #expect(result.frames == [frame])
        #expect(!result.reset)
    }

    @Test func pureGarbageYieldsNoFrame() {
        var assembler = NotificationStreamAssembler()
        let garbage = Data((0..<64).map { UInt8(0x80 | ($0 & 0x3F)) })

        let result = assembler.append(garbage)
        #expect(result.frames.isEmpty)
        // Bytes are skipped while a whole header could still follow; the tail
        // shorter than a header waits for more data.
        #expect(result.droppedPrefixes.count == garbage.count - MeshFrameHeader.encodedSize + 1)
        #expect(assembler.bufferedByteCount == MeshFrameHeader.encodedSize - 1)
    }

    @Test func allZeroTailIsDiscardedWithoutReset() {
        var assembler = NotificationStreamAssembler()
        let frame = Self.makeFrame()

        let result = assembler.append(frame + Data(repeating: 0, count: 10))
        #expect(result.frames == [frame])
        #expect(!result.reset)
        #expect(assembler.bufferedByteCount == 0)
    }

    @Test func acceptsSlicesWithNonZeroStartIndex() {
        var assembler = NotificationStreamAssembler()
        let frame = Self.makeFrame()
        let result = assembler.append(frame.offsetSlice)
        #expect(result.frames == [frame])
    }

    @Test func stalledPartialFrameResetsAfterTheStallWindow() {
        var assembler = NotificationStreamAssembler(stallResetMs: 250)
        let frame = Self.makeFrame(payload: Data(repeating: 0x44, count: 100))
        let start = DispatchTime(uptimeNanoseconds: 1_000_000_000)

        #expect(assembler.append(frame[0..<30], now: start).frames.isEmpty)
        // Still incomplete 100 ms later: keep waiting.
        let early = assembler.append(frame[30..<40], now: start + .milliseconds(100))
        #expect(!early.reset)
        // Still incomplete 300 ms after the frame started: give up.
        let late = assembler.append(frame[40..<50], now: start + .milliseconds(300))
        #expect(late.reset)
        #expect(assembler.bufferedByteCount == 0)

        let good = Self.makeFrame()
        #expect(assembler.append(good, now: start + .milliseconds(400)).frames == [good])
    }

    @Test func overflowingTheBufferCapResets() {
        var assembler = NotificationStreamAssembler(maxBufferedBytes: 100)
        let result = assembler.append(Data(repeating: 0x01, count: 101))
        #expect(result.reset)
        #expect(result.frames.isEmpty)
        #expect(assembler.bufferedByteCount == 0)
    }

    @Test func defaultBufferCapHoldsAFullNotificationPlusAPartialFrame() {
        // A 512-byte notification (the largest ATT value) after a 179-byte partial.
        #expect(BLEConfig.bleNotificationAssemblerBufferCapBytes >= 512 + MeshFrame.maxEncodedSize - 1)
    }

    @Test func perPeripheralAssemblersAreIsolated() {
        // The role keeps one assembler per peripheral; a partial frame on one
        // link never leaks into another.
        var assemblers: [String: NotificationStreamAssembler] = ["A": .init(), "B": .init()]
        let frameA = Self.makeFrame(sentAtMillis: 0xA, payload: Data(repeating: 0xAA, count: 60))
        let frameB = Self.makeFrame(sentAtMillis: 0xB, payload: Data(repeating: 0xBB, count: 60))

        #expect(assemblers["A"]!.append(frameA.prefix(30)).frames.isEmpty)
        // B gets a whole frame while A holds a partial one.
        #expect(assemblers["B"]!.append(frameB).frames == [frameB])
        // Garbage on B does not disturb A.
        _ = assemblers["B"]!.append(Data([0xFF, 0xFF]))
        #expect(assemblers["A"]!.append(frameA.suffix(from: 30)).frames == [frameA])
        #expect(assemblers["B"]!.bufferedByteCount == 2)
    }
}
