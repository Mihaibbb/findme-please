import CryptoKit
import Foundation
import Testing
@testable import FriendFinderKit

@Suite struct GroupCipherTests {
    private let cipher = GroupCipher(key: CryptoFixtures.groupKey)
    private let aad = CryptoFixtures.positionAAD

    @Test(arguments: [0, 17, 24, 34])
    func roundTrip(plaintextLength: Int) throws {
        let plaintext = Data((0..<plaintextLength).map { UInt8(truncatingIfNeeded: $0 &* 37 &+ 5) })
        let sealed = try cipher.seal(plaintext, authenticating: aad)
        #expect(sealed.count == plaintextLength + GroupCipher.overhead)
        #expect(try cipher.open(sealed, authenticating: aad) == plaintext)
    }

    @Test func overheadIsNoncePlusTag() {
        #expect(GroupCipher.overhead == 12 + 16)
    }

    @Test func tagMatchesTheKey() {
        #expect(cipher.tag == CryptoFixtures.groupKey.tag)
    }

    @Test func everyFlippedBitFailsAuthentication() throws {
        let sealed = try cipher.seal(CryptoFixtures.positionPlaintext, authenticating: aad)
        #expect(sealed.count == 52)
        // Positions 0..<12 are the nonce, 12..<36 the ciphertext, 36..<52 the Poly1305 tag.
        for position in sealed.indices {
            for bit in 0..<8 {
                var modified = sealed
                modified[position] ^= UInt8(1) << UInt8(bit)
                #expect(throws: GroupCryptoError.authenticationFailed) {
                    try cipher.open(modified, authenticating: aad)
                }
            }
        }
    }

    @Test func differentAADFailsAuthentication() throws {
        let sealed = try cipher.seal(CryptoFixtures.positionPlaintext, authenticating: aad)
        var otherAAD = aad
        otherAAD[2] = 7 // the ttl byte, which must be zeroed before authenticating
        #expect(throws: GroupCryptoError.authenticationFailed) {
            try cipher.open(sealed, authenticating: otherAAD)
        }
        #expect(throws: GroupCryptoError.authenticationFailed) {
            try cipher.open(sealed, authenticating: aad.dropLast())
        }
    }

    @Test func emptyAndNonEmptyAADAreNotInterchangeable() throws {
        let sealedEmpty = try cipher.seal(Data([1, 2, 3]), authenticating: Data())
        let sealedFull = try cipher.seal(Data([1, 2, 3]), authenticating: aad)
        #expect(throws: GroupCryptoError.authenticationFailed) {
            try cipher.open(sealedEmpty, authenticating: aad)
        }
        #expect(throws: GroupCryptoError.authenticationFailed) {
            try cipher.open(sealedFull, authenticating: Data())
        }
        #expect(try cipher.open(sealedEmpty, authenticating: Data()) == Data([1, 2, 3]))
    }

    @Test func differentGroupKeyFailsAuthentication() throws {
        let sealed = try cipher.seal(CryptoFixtures.positionPlaintext, authenticating: aad)
        let stranger = GroupCipher(key: GroupKey.generate())
        #expect(throws: GroupCryptoError.authenticationFailed) {
            try stranger.open(sealed, authenticating: aad)
        }
    }

    @Test(arguments: [0, 1, 12, 27])
    func tooShortIsMalformed(length: Int) {
        #expect(throws: GroupCryptoError.malformed) {
            try cipher.open(Data(repeating: 0xAB, count: length), authenticating: aad)
        }
    }

    @Test func exactly28BytesIsAnEmptyPlaintextNotMalformed() throws {
        #expect(throws: GroupCryptoError.authenticationFailed) {
            try cipher.open(Data(count: 28), authenticating: aad)
        }
        let sealed = try cipher.seal(Data(), authenticating: aad)
        #expect(sealed.count == 28)
        #expect(try cipher.open(sealed, authenticating: aad).isEmpty)
    }

    @Test func sealingTwiceGivesDifferentOutput() throws {
        let first = try cipher.seal(CryptoFixtures.positionPlaintext, authenticating: aad)
        let second = try cipher.seal(CryptoFixtures.positionPlaintext, authenticating: aad)
        #expect(first != second)
        #expect(first.prefix(12) != second.prefix(12))
    }

    @Test func thousandSealsGiveThousandDistinctNonces() throws {
        var nonces = Set<Data>()
        for _ in 0..<1_000 {
            let sealed = try cipher.seal(CryptoFixtures.positionPlaintext, authenticating: aad)
            nonces.insert(Data(sealed.prefix(12)))
        }
        #expect(nonces.count == 1_000)
    }

    @Test func slicesWithNonZeroStartIndexWork() throws {
        let plaintext = CryptoFixtures.positionPlaintext.offsetSlice
        let aadSlice = aad.offsetSlice
        #expect(plaintext.startIndex != 0)

        let sealed = try cipher.seal(plaintext, authenticating: aadSlice)
        #expect(sealed.startIndex == 0)
        #expect(try cipher.open(sealed.offsetSlice, authenticating: aadSlice) == CryptoFixtures.positionPlaintext)
        #expect(try cipher.open(sealed, authenticating: aad) == CryptoFixtures.positionPlaintext)

        let opened = try cipher.open(sealed.offsetSlice, authenticating: aadSlice)
        #expect(opened.startIndex == 0)
    }

    /// A fixed-nonce sealed box over the first WIRE_FORMAT §9 position vector,
    /// recorded in WIRE_FORMAT §9.
    @Test func fixedNonceKnownAnswer() throws {
        let nonce = try ChaChaPoly.Nonce(data: Data(count: 12))
        let box = try ChaChaPoly.seal(
            CryptoFixtures.positionPlaintext,
            using: CryptoFixtures.groupKey.encryptionKey,
            nonce: nonce,
            authenticating: aad
        )
        let combined = box.combined
        #expect(aad.count == 30)
        #expect(combined.hex == Self.expectedSealedPosition)
        #expect(try cipher.open(combined, authenticating: aad) == CryptoFixtures.positionPlaintext)
        #expect(try cipher.open(Data(hex: Self.expectedSealedPosition), authenticating: aad)
            == CryptoFixtures.positionPlaintext)
    }

    /// Cross-checked once against an independent RFC 8439 implementation in Python.
    private static let expectedSealedPosition =
        "000000000000000000000000"                              // nonce
        + "62d197aa2cd4331c6d6013f775ec1e1a32fa00ef0ff88b15"     // ciphertext (24)
        + "adca72b3a1388608d1c8f538593d03dd"                     // Poly1305 tag
}
