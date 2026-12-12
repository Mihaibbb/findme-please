import CryptoKit
import Foundation

/// The organizer's keys, derived from the organizer code (a secret text the organizer holds).
///
/// With `HKDF<SHA256>` (input key material = the UTF-8 bytes of the code with surrounding
/// whitespace trimmed, empty salt, 32 output bytes):
/// - info `"friendfinder/v1/organizer/sign"` gives the Ed25519 private key seed;
/// - info `"friendfinder/v1/organizer/backend"` gives the backend token, sent as 64 lowercase
///   hex characters in the `X-FF-Organizer` header.
///
/// Never log it. `description`, `debugDescription` and the reflection mirror are redacted.
struct OrganizerCredentials: Sendable {
    static let signInfo = Data("friendfinder/v1/organizer/sign".utf8)
    static let backendInfo = Data("friendfinder/v1/organizer/backend".utf8)
    static let derivedByteCount = 32

    private let signingKey: Curve25519.Signing.PrivateKey
    /// 64 lowercase hex characters.
    let backendToken: String

    /// Derives the keys from `code`. Only surrounding whitespace and newlines are removed;
    /// case and inner spaces are kept.
    init(code: String) {
        let material = SymmetricKey(data: Data(code.trimmingCharacters(in: .whitespacesAndNewlines).utf8))
        let seed = Self.derive(material, info: Self.signInfo)
        guard let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: seed) else {
            preconditionFailure("A 32-byte seed is always a valid Ed25519 private key")
        }
        signingKey = key
        backendToken = Self.derive(material, info: Self.backendInfo).lowercaseHex
    }

    /// The 32-byte Ed25519 public key.
    var publicKey: Data { signingKey.publicKey.rawRepresentation }

    /// The public key as 64 lowercase hex characters, as carried in app and server configuration.
    var publicKeyHex: String { publicKey.lowercaseHex }

    /// The public half, to verify what these credentials sign.
    var verifyingKey: OrganizerPublicKey { OrganizerPublicKey(key: signingKey.publicKey) }

    /// A 64-byte Ed25519 signature over `message`.
    func sign(_ message: Data) throws -> Data {
        try signingKey.signature(for: message)
    }

    private static func derive(_ material: SymmetricKey, info: Data) -> Data {
        HKDF<SHA256>.deriveKey(
            inputKeyMaterial: material,
            salt: Data(),
            info: info,
            outputByteCount: derivedByteCount
        ).withUnsafeBytes { Data($0) }
    }
}

extension OrganizerCredentials: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    var description: String { "OrganizerCredentials(<redacted>)" }

    var debugDescription: String { description }

    var customMirror: Mirror { Mirror(self, children: [], displayStyle: .struct) }
}

/// The organizer's Ed25519 public key, which every app build and the backend carry.
struct OrganizerPublicKey: Sendable {
    static let byteCount = 32
    static let signatureByteCount = 64

    private let key: Curve25519.Signing.PublicKey

    fileprivate init(key: Curve25519.Signing.PublicKey) {
        self.key = key
    }

    /// Parses exactly 64 hex characters (either case); otherwise `nil`.
    init?(hex: String) {
        guard let bytes = Data(strictHex: hex), bytes.count == Self.byteCount,
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: bytes) else { return nil }
        self.key = key
    }

    /// The 32 raw bytes.
    var rawValue: Data { key.rawRepresentation }

    /// Whether `signature` is a valid Ed25519 signature of `message` under this key.
    /// Anything but 64 signature bytes is `false`.
    func verifies(_ signature: Data, for message: Data) -> Bool {
        guard signature.count == Self.signatureByteCount else { return false }
        return key.isValidSignature(signature, for: message)
    }
}

extension Data {
    /// Lowercase hex, two characters per byte.
    fileprivate var lowercaseHex: String {
        let digits = Array("0123456789abcdef".utf8)
        var characters: [UInt8] = []
        characters.reserveCapacity(count * 2)
        for byte in self {
            characters.append(digits[Int(byte >> 4)])
            characters.append(digits[Int(byte & 0x0F)])
        }
        return String(decoding: characters, as: UTF8.self)
    }

    /// Decodes an even number of hex digits (either case); anything else is `nil`.
    fileprivate init?(strictHex hex: String) {
        let utf8 = Array(hex.utf8)
        guard utf8.count.isMultiple(of: 2) else { return nil }
        var bytes = Data(capacity: utf8.count / 2)
        var index = 0
        while index < utf8.count {
            guard let high = Self.nibble(utf8[index]), let low = Self.nibble(utf8[index + 1]) else { return nil }
            bytes.append(high << 4 | low)
            index += 2
        }
        self = bytes
    }

    private static func nibble(_ character: UInt8) -> UInt8? {
        switch character {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): return character - UInt8(ascii: "0")
        case UInt8(ascii: "a")...UInt8(ascii: "f"): return character - UInt8(ascii: "a") + 10
        case UInt8(ascii: "A")...UInt8(ascii: "F"): return character - UInt8(ascii: "A") + 10
        default: return nil
        }
    }
}
