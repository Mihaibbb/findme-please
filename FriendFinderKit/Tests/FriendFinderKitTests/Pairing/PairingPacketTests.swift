import Foundation
import Testing
@testable import FriendFinderKit

private func bytes(_ count: Int, from start: UInt8 = 0) -> Data {
    Data((0..<count).map { UInt8(truncatingIfNeeded: Int(start) + $0) })
}

private let session = bytes(8, from: 0x40)
private let thirtyTwo = bytes(32)

/// One valid packet of every kind, at its largest where it has a variable part.
private func samples() throws -> [PairingPacket] {
    let longName = String(repeating: "a", count: PairingPacket.maxNameBytes)
    return [
        .hello(role: .inviter, commitment: thirtyTwo, name: "Ana"),
        .hello(role: .joiner, commitment: thirtyTwo, name: ""),
        .hello(role: .joiner, commitment: thirtyTwo, name: longName),
        .hello(role: .inviter, commitment: thirtyTwo, name: "Ștefan Ț"),
        .reveal(role: .inviter, session: session, publicKey: thirtyTwo, nonce: bytes(16, from: 0x80)),
        .reveal(role: .joiner, session: session, publicKey: thirtyTwo, nonce: bytes(16, from: 0x80)),
        .confirm(role: .inviter, session: session, mac: thirtyTwo),
        .confirm(role: .joiner, session: session, mac: thirtyTwo),
        .invite(session: session, sealed: bytes(12 + 1 + 16)),
        .invite(session: session, sealed: bytes(12 + 96 + 16)),
        .cancel(role: .inviter, session: session, reason: .codeMismatch, mac: thirtyTwo),
        .cancel(role: .joiner, session: session, reason: .movedAway, mac: Data(count: 32)),
        .ack(session: session, mac: thirtyTwo)
    ]
}

@Suite struct PairingPacketTests {
    @Test func frameTypeIsReservedForPairing() {
        #expect(PairingPacket.frameTypeByte == 0x20)
    }

    @Test func helloVector() throws {
        let packet = PairingPacket.hello(role: .joiner, commitment: thirtyTwo, name: "Ana")
        let expected = Data(hex: "01" + "01" + "02" + thirtyTwo.hex + "03" + "416e61")
        #expect(try packet.encoded() == expected)
        #expect(try PairingPacket(decoding: expected) == packet)
        #expect(try PairingPacket(decoding: expected.offsetSlice) == packet)
    }

    @Test func revealVector() throws {
        let packet = PairingPacket.reveal(role: .inviter, session: session, publicKey: thirtyTwo, nonce: bytes(16, from: 0x80))
        let expected = Data(hex: "01" + "02" + "01" + session.hex + thirtyTwo.hex + bytes(16, from: 0x80).hex)
        #expect(try packet.encoded() == expected)
        #expect(expected.count == 59)
    }

    @Test func cancelVector() throws {
        let packet = PairingPacket.cancel(role: .joiner, session: session, reason: .codeMismatch, mac: thirtyTwo)
        let expected = Data(hex: "01" + "05" + "02" + session.hex + "01" + thirtyTwo.hex)
        #expect(try packet.encoded() == expected)
        #expect(try PairingPacket(decoding: expected) == packet)
    }

    @Test func everyKindRoundTrips() throws {
        for packet in try samples() {
            let encoded = try packet.encoded()
            #expect(encoded.count <= PairingPacket.maxEncodedSize)
            #expect(try PairingPacket(decoding: encoded) == packet)
            #expect(try PairingPacket(decoding: encoded.offsetSlice) == packet)
        }
    }

    @Test func largestPacketFitsInAFrame() throws {
        let largest = try samples().map { try $0.encoded().count }.max()
        #expect(largest == 135)
        #expect(MeshFrameHeader.encodedSize + PairingPacket.maxEncodedSize == MeshFrame.maxEncodedSize)
        // The largest real invite (24-byte name) is 83 bytes of text.
        let invite = GroupInvite(key: CryptoFixtures.groupKey, inviterName: String(repeating: "x", count: 24))
        #expect(Data(invite.qrPayload.utf8).count == 83)
        #expect(Data(invite.qrPayload.utf8).count <= PairingPacket.maxInviteTextBytes)
    }

    @Test func truncationsAndExtensionsAreRejected() throws {
        for packet in try samples() {
            // An invite has no length field: its sealed box simply runs to the end of the packet.
            if case .invite = packet { continue }
            let encoded = try packet.encoded()
            for length in 0..<encoded.count {
                #expect(throws: PacketCodingError.self) { _ = try PairingPacket(decoding: encoded.prefix(length)) }
            }
            #expect(throws: PacketCodingError.self) { _ = try PairingPacket(decoding: encoded + Data([0])) }
        }
    }

    @Test func strictFieldValidation() throws {
        let good = try PairingPacket.confirm(role: .inviter, session: session, mac: thirtyTwo).encoded()
        func changed(_ offset: Int, to value: UInt8) -> Data {
            var data = good
            data[offset] = value
            return data
        }
        #expect(throws: PacketCodingError.unsupportedVersion) { _ = try PairingPacket(decoding: changed(0, to: 2)) }
        #expect(throws: PacketCodingError.unsupportedVersion) { _ = try PairingPacket(decoding: changed(0, to: 0)) }
        for kind: UInt8 in [0, 7, 0x10, 0xFF] {
            #expect(throws: PacketCodingError.invalidField) { _ = try PairingPacket(decoding: changed(1, to: kind)) }
        }
        for role: UInt8 in [0, 3, 0xFF] {
            #expect(throws: PacketCodingError.invalidField) { _ = try PairingPacket(decoding: changed(2, to: role)) }
        }
        // An invite is always from the inviter and an ack always from the joiner.
        let invite = try PairingPacket.invite(session: session, sealed: bytes(40)).encoded()
        var wrongInvite = invite
        wrongInvite[2] = 2
        #expect(throws: PacketCodingError.invalidField) { _ = try PairingPacket(decoding: wrongInvite) }
        var wrongAck = try PairingPacket.ack(session: session, mac: thirtyTwo).encoded()
        wrongAck[2] = 1
        #expect(throws: PacketCodingError.invalidField) { _ = try PairingPacket(decoding: wrongAck) }
        // Unknown cancel reason.
        var cancel = try PairingPacket.cancel(role: .joiner, session: session, reason: .cancelled, mac: thirtyTwo).encoded()
        cancel[3 + 8] = 6
        #expect(throws: PacketCodingError.invalidField) { _ = try PairingPacket(decoding: cancel) }
    }

    @Test func helloNameValidation() throws {
        let header = Data(hex: "010101") + thirtyTwo
        func hello(nameLength: UInt8, name: Data) -> Data { header + Data([nameLength]) + name }
        // Valid UTF-8 baseline.
        #expect(throws: Never.self) { _ = try PairingPacket(decoding: hello(nameLength: 3, name: Data("Ana".utf8))) }
        // Length byte disagrees with the bytes that follow.
        #expect(throws: PacketCodingError.self) { _ = try PairingPacket(decoding: hello(nameLength: 4, name: Data("Ana".utf8))) }
        #expect(throws: PacketCodingError.self) { _ = try PairingPacket(decoding: hello(nameLength: 2, name: Data("Ana".utf8))) }
        // 25 bytes.
        let tooLong = Data(repeating: 0x61, count: 25)
        #expect(throws: PacketCodingError.self) { _ = try PairingPacket(decoding: hello(nameLength: 25, name: tooLong)) }
        // Invalid UTF-8.
        for bad: [UInt8] in [[0xFF], [0xC0, 0x80], [0xED, 0xA0, 0x80], [0xE2, 0x82]] {
            #expect(throws: PacketCodingError.self) {
                _ = try PairingPacket(decoding: hello(nameLength: UInt8(bad.count), name: Data(bad)))
            }
        }
        // Control characters, line separators, bidirectional overrides, leading or trailing space.
        for bad in ["A\u{0}na", "A\nna", "Ana\u{202E}", "\u{2066}Ana", "A\u{2028}na", " Ana", "Ana ", "\u{200E}Ana"] {
            let name = Data(bad.utf8)
            #expect(throws: PacketCodingError.self) {
                _ = try PairingPacket(decoding: hello(nameLength: UInt8(name.count), name: name))
            }
        }
    }

    @Test func encodingRefusesBadFieldsWithoutTrapping() {
        #expect(throws: PacketCodingError.invalidField) {
            _ = try PairingPacket.hello(role: .inviter, commitment: Data(count: 31), name: "A").encoded()
        }
        #expect(throws: PacketCodingError.invalidField) {
            _ = try PairingPacket.hello(role: .inviter, commitment: thirtyTwo, name: String(repeating: "a", count: 25)).encoded()
        }
        #expect(throws: PacketCodingError.invalidField) {
            _ = try PairingPacket.hello(role: .inviter, commitment: thirtyTwo, name: "A\nB").encoded()
        }
        #expect(throws: PacketCodingError.invalidField) {
            _ = try PairingPacket.reveal(role: .joiner, session: Data(count: 7), publicKey: thirtyTwo, nonce: Data(count: 16)).encoded()
        }
        #expect(throws: PacketCodingError.invalidField) {
            _ = try PairingPacket.invite(session: session, sealed: Data(count: 28)).encoded()
        }
        #expect(throws: PacketCodingError.invalidField) {
            _ = try PairingPacket.invite(session: session, sealed: Data(count: 12 + 97 + 16)).encoded()
        }
        #expect(throws: PacketCodingError.invalidField) {
            _ = try PairingPacket.ack(session: session, mac: Data()).encoded()
        }
    }

    @Test func nameNormalisation() {
        #expect(PairingPacket.normalisedName("  Ana\n") == "Ana")
        #expect(PairingPacket.normalisedName("A\u{202E}na") == "Ana")
        // Cut at a character boundary: 12 two-byte letters fit in 24 bytes, the 13th does not.
        let long = String(repeating: "ț", count: 20)
        let cut = PairingPacket.normalisedName(long)
        #expect(cut == String(repeating: "ț", count: 12))
        #expect(cut.utf8.count == 24)
        // A flag is two scalars and 8 bytes: it is never cut in half.
        let flags = String(repeating: "🇷🇴", count: 4)
        #expect(PairingPacket.normalisedName(flags) == String(repeating: "🇷🇴", count: 3))
        for name in ["", " ", "Ana", long, flags, "A\u{0}\u{202E} b ", "👨‍👩‍👧‍👦 familie"] {
            let once = PairingPacket.normalisedName(name)
            #expect(PairingPacket.normalisedName(once) == once)
            #expect(once.utf8.count <= 24)
        }
    }

    // MARK: Fuzz

    @Test func randomBytesNeverTrapAndNeverDecodeToSomethingNonCanonical() {
        var generator = SplitMix64(seed: 0xFACE)
        var decoded = 0
        for _ in 0..<40_000 {
            let length = Int(generator.next() % 200)
            var data = Data((0..<length).map { _ in UInt8(truncatingIfNeeded: generator.next()) })
            // Half of the inputs get a plausible header so that the field parsers run.
            if length >= 3, generator.next() % 2 == 0 {
                data[0] = 1
                data[1] = UInt8(1 + generator.next() % 6)
                data[2] = UInt8(1 + generator.next() % 2)
            }
            if let packet = try? PairingPacket(decoding: data) {
                decoded += 1
                // Anything that decodes is exactly what the encoder would write.
                #expect((try? packet.encoded()) == data)
            }
        }
        #expect(decoded > 0, "the plausible headers should reach a successful decode now and then")
    }

    @Test func mutatedValidPacketsNeverTrap() throws {
        var generator = SplitMix64(seed: 0xBEEF)
        for packet in try samples() {
            let encoded = try packet.encoded()
            for _ in 0..<500 {
                var data = encoded
                let flips = 1 + Int(generator.next() % 3)
                for _ in 0..<flips {
                    data[Int(generator.next() % UInt64(data.count))] ^= UInt8(truncatingIfNeeded: generator.next() | 1)
                }
                if generator.next() % 4 == 0 { data = data.prefix(Int(generator.next() % UInt64(data.count + 1))) }
                if generator.next() % 8 == 0 { data.append(UInt8(truncatingIfNeeded: generator.next())) }
                if let decoded = try? PairingPacket(decoding: data) {
                    #expect((try? decoded.encoded()) == data)
                }
            }
        }
    }

    @Test func everyKindOfInputToASessionIsHarmless() throws {
        var generator = SplitMix64(seed: 0xD00D)
        let peer = PairingPeer(rawValue: 9)
        for role in [PairingRole.inviter, .joiner] {
            let session = role == .inviter ? makeInviter(seed: 3) : makeJoiner(seed: 3)
            _ = session.start(now: pairingStart)
            _ = session.updateProximity(.uwb(distanceMeters: 0.1), peer: peer, now: pairingStart)
            for packet in try samples() {
                let encoded = try packet.encoded()
                _ = session.receive(encoded, from: peer, now: pairingStart)
                for _ in 0..<50 {
                    var data = encoded
                    data[Int(generator.next() % UInt64(data.count))] ^= UInt8(truncatingIfNeeded: generator.next() | 1)
                    _ = session.receive(data, from: peer, now: pairingStart)
                }
            }
            #expect(!session.isFinished)
            #expect(session.takeOutcome() == nil)
        }
    }
}
