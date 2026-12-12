import Foundation
import Testing
@testable import FriendFinderKit

@Suite struct GroupInviteQRTests {
    // MARK: Round trips

    @Test(arguments: ["Ana", "Ștefan Țăran", "Ioana Mărgărit", ""])
    func roundTrip(name: String) throws {
        let key = GroupKey.generate()
        let invite = GroupInvite(key: key, inviterName: name)
        #expect(invite.inviterName == name)

        let parsed = try GroupInvite(qrPayload: invite.qrPayload)
        #expect(parsed == invite)
        #expect(parsed.inviterName == name)
        #expect(parsed.key == key)
    }

    @Test func longNameIsTruncatedAndStillValid() throws {
        let name = "Ioana-Ștefania Mărgărit Popescu"
        let invite = GroupInvite(key: GroupKey.generate(), inviterName: name)
        #expect(invite.inviterName.utf8.count <= GroupInvite.maxInviterNameBytes)
        #expect(name.hasPrefix(invite.inviterName))
        #expect(invite.inviterName == "Ioana-Ștefania Mărgăr")

        let parsed = try GroupInvite(qrPayload: invite.qrPayload)
        #expect(parsed == invite)
    }

    @Test func truncationNeverSplitsACharacter() {
        // 23 ASCII bytes, then a 2-byte "ș": 25 bytes, so the "ș" must go entirely.
        let ascii = String(repeating: "a", count: 23)
        #expect(GroupInvite.truncatedName(ascii + "ș") == ascii)

        // "e" + combining acute accent is one Character of 3 bytes.
        let accented = String(repeating: "b", count: 22) + "e\u{301}"
        #expect(GroupInvite.truncatedName(accented) == String(repeating: "b", count: 22))

        // A flag is one Character of 8 bytes.
        let flagged = String(repeating: "c", count: 16) + "🇷🇴" + "d"
        #expect(GroupInvite.truncatedName(flagged) == String(repeating: "c", count: 16) + "🇷🇴")

        let exact = String(repeating: "x", count: 24)
        #expect(GroupInvite.truncatedName(exact) == exact)
    }

    @Test func payloadIsPrefixedUnpaddedBase64URL() {
        for _ in 0..<200 {
            let payload = GroupInvite(key: GroupKey.generate(), inviterName: "Mihai").qrPayload
            #expect(payload.hasPrefix("ffk1:"))
            #expect(!payload.contains("="))
            #expect(!payload.contains("+"))
            #expect(!payload.contains("/"))
        }
    }

    @Test func payloadMatchesTheWireLayout() {
        let invite = GroupInvite(key: CryptoFixtures.groupKey, inviterName: "Ioana")
        let expected = Data([1]) + Data(0...31) + Data([5]) + Data("Ioana".utf8)
        #expect(invite.qrPayload == "ffk1:" + Self.base64URL(expected))
    }

    @Test func surroundingWhitespaceIsAccepted() throws {
        let invite = GroupInvite(key: GroupKey.generate(), inviterName: "Ana")
        let parsed = try GroupInvite(qrPayload: "  \n\t" + invite.qrPayload + "\r\n ")
        #expect(parsed == invite)
    }

    @Test func sameKeyAndNameGiveEqualInvites() {
        let key = GroupKey.generate()
        let first = GroupInvite(key: key, inviterName: "Ana")
        let second = GroupInvite(key: key, inviterName: "Ana")
        #expect(first == second)
        #expect(first.qrPayload == second.qrPayload)
        #expect(first != GroupInvite(key: GroupKey.generate(), inviterName: "Ana"))
    }

    @Test func keyIsNilOnlyForAWrongSizedGroupKey() {
        #expect(GroupInvite(groupKey: Data(count: 31), inviterName: "x").key == nil)
        #expect(GroupInvite(groupKey: Data(count: 32), inviterName: "x").key != nil)
    }

    // MARK: Rejections

    private static let validKey = Data(repeating: 0xFF, count: 32) // encodes to "_" runs, "/" in plain base64

    private static func bytes(version: UInt8 = 1, key: Data = validKey, nameLength: UInt8? = nil, name: Data) -> Data {
        Data([version]) + key + Data([nameLength ?? UInt8(name.count)]) + name
    }

    @Test func wrongPrefixIsRejected() {
        let body = Self.base64URL(Self.bytes(name: Data("Ana".utf8)))
        for prefix in ["", "ffk2:", "FFK1:", "ffk1", "ffk:", "xffk1:", "ffk1: "] {
            expectInvalid(prefix + body)
        }
    }

    @Test func badBase64URLIsRejected() {
        let body = Self.base64URL(Self.bytes(name: Data("Ana".utf8)))
        expectInvalid("ffk1:" + body.replacingOccurrences(of: "_", with: "/"))   // standard alphabet
        expectInvalid("ffk1:" + body + "*")
        expectInvalid("ffk1:" + body.dropLast() + "!")
        expectInvalid("ffk1:" + body.prefix(10) + " " + body.dropFirst(10))      // inner space
        expectInvalid("ffk1:" + body.prefix(10) + "\n" + body.dropFirst(10))     // inner newline
        expectInvalid("ffk1:" + body + "A")                                     // length % 4 == 1
        expectInvalid("ffk1:")
    }

    @Test func paddedBase64IsRejected() {
        // 34 bytes: plain base64 needs "==".
        let data = Self.bytes(name: Data())
        let body = Self.base64URL(data)
        #expect(data.count % 3 != 0)
        expectInvalid("ffk1:" + body + "==")
        expectInvalid("ffk1:" + body + "=")
    }

    @Test func nonCanonicalTrailingBitsAreRejected() throws {
        // 34 bytes = 45 full sextets + 2 leftover bits: the last character's low 4 bits must be 0.
        let body = Self.base64URL(Self.bytes(name: Data()))
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
        let lastIndex = try #require(alphabet.firstIndex(of: body.last!))
        #expect(lastIndex & 0x0F == 0)
        expectInvalid("ffk1:" + body.dropLast() + String(alphabet[lastIndex | 0x01]))
    }

    @Test(arguments: [UInt8(0), 2, 0xFF])
    func wrongVersionIsRejected(version: UInt8) {
        expectInvalid("ffk1:" + Self.base64URL(Self.bytes(version: version, name: Data("Ana".utf8))))
    }

    @Test func shortDataIsRejected() {
        let full = Self.bytes(name: Data())
        for length in [1, 2, 32, 33] {
            expectInvalid("ffk1:" + Self.base64URL(full.prefix(length)))
        }
    }

    @Test func nameLengthAbove24IsRejected() {
        let name = Data(repeating: 0x61, count: 25)
        expectInvalid("ffk1:" + Self.base64URL(Self.bytes(name: name)))
        expectInvalid("ffk1:" + Self.base64URL(Self.bytes(nameLength: 0xFF, name: name)))
    }

    @Test func nameLengthNotMatchingRemainingBytesIsRejected() {
        let name = Data("Ioana".utf8)
        expectInvalid("ffk1:" + Self.base64URL(Self.bytes(nameLength: 6, name: name)))
        expectInvalid("ffk1:" + Self.base64URL(Self.bytes(nameLength: 4, name: name)))
        expectInvalid("ffk1:" + Self.base64URL(Self.bytes(nameLength: 0, name: name)))
        expectInvalid("ffk1:" + Self.base64URL(Self.bytes(nameLength: 1, name: Data())))
    }

    @Test(arguments: [[0xC3], [0xFF], [0xC0, 0x80], [0x61, 0xE2, 0x82], [0xED, 0xA0, 0x80]] as [[UInt8]])
    func invalidUTF8IsRejected(name: [UInt8]) {
        expectInvalid("ffk1:" + Self.base64URL(Self.bytes(name: Data(name))))
    }

    @Test func validHandBuiltPayloadIsAccepted() throws {
        let invite = try GroupInvite(qrPayload: "ffk1:" + Self.base64URL(Self.bytes(name: Data("Țara".utf8))))
        #expect(invite.inviterName == "Țara")
        #expect(invite.groupKey == Self.validKey)
    }

    // MARK: Helpers

    private func expectInvalid(_ text: String, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(throws: FriendFinderError.invalidInvite, sourceLocation: sourceLocation) {
            try GroupInvite(qrPayload: text)
        }
    }

    /// Independent unpadded base64url encoder for building test inputs.
    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

@Suite struct GroupInviteRedactionTests {
    @Test func printingDumpingAndMirroringNeverShowTheKey() {
        let key = GroupKey.generate()
        let invite = GroupInvite(key: key, inviterName: "Ana")
        let raw = key.rawValue
        let base64 = raw.base64EncodedString()
        let base64URL = base64
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let secrets = [raw.hex, raw.hex.uppercased(), base64, base64URL]

        var dumped = ""
        dump(invite, to: &dumped)
        let mirrored = Mirror(reflecting: invite).children.map { "\($0.label ?? ""): \($0.value)" }.joined(separator: ", ")
        let outputs = [
            String(describing: invite),
            String(reflecting: invite),
            "\(invite)",
            dumped,
            mirrored,
        ]
        for output in outputs {
            #expect(output.contains("<redacted>"), "\(output)")
            #expect(output.contains("Ana"))
            for secret in secrets {
                #expect(!output.contains(secret))
            }
            // `Data`'s own mirror would list the byte count and every byte.
            #expect(!output.contains("32 bytes"))
        }
    }
}
