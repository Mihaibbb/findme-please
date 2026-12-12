import Foundation
@testable import FriendFinderKit

/// Shared vectors for the announcement suites.
///
/// The key, token and Node-signed part were computed once with Node's `crypto`
/// (`hkdfSync`, `createPrivateKey` from the PKCS8 DER prefix `302e020100300506032b657004220420`
/// plus the seed, `sign(null, …)`), independently of the Swift code.
enum AnnouncementFixtures {
    static let code = "test-organizer-code-0001"
    static let credentials = OrganizerCredentials(code: code)
    static let key = OrganizerPublicKey(hex: publicKeyHex)!

    /// Ed25519 public key of `code` (Node).
    static let publicKeyHex = "bf54d351f14f3a90bf7f1337de50454ccf7fa297583f3caf199d2ea1a3a96408"
    /// Backend token of `code` (Node).
    static let backendTokenHex = "81c51c83fce580c2e839ef6b15213c4f3efb8082806ab71c1e6cc5108613a9eb"

    /// Signed by Node: ID 0123456789abcdef, issuedAt 1797076800, 90 minutes, schedule change,
    /// part 0 of 1, text `nodeText` (36 bytes).
    static let nodeSignedPart = Data(hex:
        "010123456789abcdef6b1d3740005a010124486561646c696e6572756c20757263c483207065207363656ec483"
        + "206c612032333a3330db4e5f87f314970c427a7f32e70e7eb4364de8ff0728b284ff1efc686c4410aa163c7f"
        + "b61457c17115aaaff293686219c0d2e9311f6d42dddc5b1d9befb47103")
    static let nodeText = "Headlinerul urcă pe scenă la 23:30"

    /// Signed by this Swift code and verified with Node's `crypto.verify`: ID fedcba9876543210,
    /// issuedAt 1797080400, 120 minutes, weather, part 0 of 1, text `swiftText` (50 bytes).
    static let swiftSignedPart = Data(hex:
        "01fedcba98765432106b1d4550007802013246757274756ec483206c61206f72612031383a303020e28094206164"
        + "c483706f737469c89b692d76c48320f09f8ca9efb88fcf821f0c5e018d580c093b45464eba9828fae01412f1ed"
        + "7db1408f185128369cfa23e5c80b0ed3c1a73db12f9f01dad7d72f463d222667ac7bee2ea359281202")
    static let swiftText = "Furtună la ora 18:00 — adăpostiți-vă 🌩️"

    /// 2026-12-11 00:00:00 UTC.
    static let base = Date(timeIntervalSince1970: 1_797_076_800)

    /// A part assembled field by field and signed with `credentials`, so structural defects
    /// can be tested behind a valid signature. The signature covers the first
    /// `18 + signedTextLength` bytes (default: the slice's real length).
    static func craftedPart(
        version: UInt8 = 1,
        id: UInt64 = 0x1111_2222_3333_4444,
        issuedAt: UInt32 = 1_797_076_800,
        validMinutes: UInt16 = 60,
        kind: UInt8 = 0,
        index: UInt8 = 0,
        count: UInt8 = 1,
        textLength: UInt8? = nil,
        text: Data = Data("Hello".utf8)
    ) -> Data {
        var bytes = Data([version])
        bytes.append(id.bigEndianBytes)
        bytes.append(contentsOf: withUnsafeBytes(of: issuedAt.bigEndian) { Array($0) })
        bytes.append(contentsOf: withUnsafeBytes(of: validMinutes.bigEndian) { Array($0) })
        bytes.append(kind)
        bytes.append(index << 4 | count)
        bytes.append(textLength ?? UInt8(text.count))
        bytes.append(text)
        let signedLength = min(bytes.count, 18 + Int(textLength ?? UInt8(text.count)))
        let signature = try! credentials.sign(AnnouncementCodec.signatureDomain + bytes.prefix(signedLength))
        return bytes + signature
    }

    /// Signs `text` and decodes every part again.
    static func decodedParts(
        id: UInt64,
        kind: AnnouncementKind = .information,
        text: String,
        issuedAt: Date = base,
        validMinutes: Int = 60
    ) throws -> [AnnouncementPart] {
        let raw = try AnnouncementCodec.makeParts(
            id: id, kind: kind, text: text, issuedAt: issuedAt, validMinutes: validMinutes, credentials: credentials
        )
        return raw.map { AnnouncementCodec.decodePart($0, key: key)! }
    }

    /// Joins slices and checks the result is valid UTF-8.
    static func isValidUTF8(_ bytes: Data) -> Bool {
        Data(String(decoding: bytes, as: UTF8.self).utf8) == bytes
    }

    /// 4 parts: diacritics throughout, and a 4-byte emoji that would straddle the first
    /// 76-byte boundary (74 bytes of "ă" first).
    static let fourPartText: String = {
        let first = String(repeating: "ă", count: 37) + "🎉" // 74 + 4 bytes
        let rest = " Concertul principal începe la 23:30 pe scena mare; ploaie ușoară după miezul nopții, "
            + "luați pelerine. Ieșirea de urgență: poarta de nord, lângă punctul medical. Mulțumim!🌧️"
        return first + rest
    }()
}
