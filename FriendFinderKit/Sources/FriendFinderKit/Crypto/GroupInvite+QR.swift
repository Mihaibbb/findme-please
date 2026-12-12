import Foundation

/// The QR text form of an invite (docs/WIRE_FORMAT.md §8):
/// `ffk1:` followed by unpadded base64url of
/// `version (1) ‖ group key (32) ‖ nameLength (1) ‖ inviter name (UTF-8, 0–24)`.
extension GroupInvite {
    static let qrPrefix = "ffk1:"
    static let maxInviterNameBytes = 24

    private static let formatVersion: UInt8 = 1
    private static let headerByteCount = 1 + GroupKey.byteCount + 1

    /// An invite for `key`. The name is cut to at most 24 UTF-8 bytes without splitting a `Character`.
    init(key: GroupKey, inviterName: String) {
        self.init(groupKey: key.rawValue, inviterName: Self.truncatedName(inviterName))
    }

    /// The group key, or nil if the stored key is not 32 bytes.
    var key: GroupKey? { GroupKey(rawValue: groupKey) }

    /// The text to put in the QR code.
    public var qrPayload: String {
        precondition(groupKey.count == GroupKey.byteCount, "GroupInvite holds a group key of the wrong size")
        let name = Data(Self.truncatedName(inviterName).utf8)

        var bytes = Data(capacity: Self.headerByteCount + name.count)
        bytes.append(Self.formatVersion)
        bytes.append(groupKey)
        bytes.append(UInt8(name.count))
        bytes.append(name)
        return Self.qrPrefix + Self.base64URLEncoded(bytes)
    }

    /// Parses scanned QR text. Leading and trailing whitespace and newlines are ignored.
    ///
    /// - Throws: `FriendFinderError.invalidInvite` on any defect.
    public init(qrPayload: String) throws {
        let text = qrPayload.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasPrefix(Self.qrPrefix),
              let bytes = Self.base64URLDecoded(String(text.dropFirst(Self.qrPrefix.count))),
              bytes.count >= Self.headerByteCount
        else { throw FriendFinderError.invalidInvite }

        let start = bytes.startIndex
        let keyRange = (start + 1)..<(start + 1 + GroupKey.byteCount)
        let nameLength = Int(bytes[keyRange.upperBound])
        let nameStart = keyRange.upperBound + 1

        guard bytes[start] == Self.formatVersion,
              nameLength <= Self.maxInviterNameBytes,
              bytes.count == Self.headerByteCount + nameLength
        else { throw FriendFinderError.invalidInvite }

        let nameBytes = Data(bytes[nameStart..<bytes.endIndex])
        // Decoding replaces invalid sequences with U+FFFD; a byte mismatch means invalid UTF-8.
        let name = String(decoding: nameBytes, as: UTF8.self)
        guard Data(name.utf8) == nameBytes else { throw FriendFinderError.invalidInvite }

        self.init(groupKey: Data(bytes[keyRange]), inviterName: name)
    }

    /// The longest prefix of whole `Character`s whose UTF-8 form fits in 24 bytes.
    static func truncatedName(_ name: String) -> String {
        var result = ""
        var byteCount = 0
        for character in name {
            let characterBytes = character.utf8.count
            guard byteCount + characterBytes <= maxInviterNameBytes else { break }
            result.append(character)
            byteCount += characterBytes
        }
        return result
    }

    private static func base64URLEncoded(_ data: Data) -> String {
        var text = data.base64EncodedString()
        text = text.replacingOccurrences(of: "+", with: "-")
        text = text.replacingOccurrences(of: "/", with: "_")
        while text.hasSuffix("=") { text.removeLast() }
        return text
    }

    /// Strict unpadded base64url: only `A–Z a–z 0–9 - _`, no padding, canonical trailing bits.
    private static func base64URLDecoded(_ text: String) -> Data? {
        let isAllowed: (Unicode.Scalar) -> Bool = { scalar in
            switch scalar {
            case "A"..."Z", "a"..."z", "0"..."9", "-", "_": return true
            default: return false
            }
        }
        guard !text.isEmpty,
              text.unicodeScalars.allSatisfy(isAllowed),
              text.utf8.count % 4 != 1
        else { return nil }

        var standard = text.replacingOccurrences(of: "-", with: "+")
        standard = standard.replacingOccurrences(of: "_", with: "/")
        standard += String(repeating: "=", count: (4 - standard.utf8.count % 4) % 4)

        // Re-encoding must give back the same text, which rejects non-zero trailing bits.
        guard let data = Data(base64Encoded: standard),
              base64URLEncoded(data) == text
        else { return nil }
        return data
    }
}
