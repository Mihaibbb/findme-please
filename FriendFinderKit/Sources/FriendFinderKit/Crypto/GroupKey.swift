import CryptoKit
import Foundation

/// The symmetric key a group shares. Generated once when the group is created and
/// passed to other members only inside the QR invite (docs/WIRE_FORMAT.md §3, §8).
///
/// Never log it. `description`, `debugDescription` and the reflection mirror are
/// redacted so the key cannot print itself by accident.
struct GroupKey: Sendable, Equatable {
    static let byteCount = 32

    /// Exactly `byteCount` bytes, zero-based indices.
    let rawValue: Data

    private static let tagInfo = Data("friendfinder/v1/tag".utf8)
    private static let encryptionInfo = Data("friendfinder/v1/enc".utf8)

    /// A new random key from CryptoKit's secure random generator.
    static func generate() -> GroupKey {
        let key = SymmetricKey(size: .bits256)
        let bytes = key.withUnsafeBytes { Data($0) }
        guard let groupKey = GroupKey(rawValue: bytes) else {
            preconditionFailure("SymmetricKey(size: .bits256) did not produce 32 bytes")
        }
        return groupKey
    }

    /// Fails unless `rawValue` holds exactly 32 bytes.
    init?(rawValue: Data) {
        guard rawValue.count == Self.byteCount else { return nil }
        // Copy so the stored value never keeps a slice's non-zero start index.
        self.rawValue = Data(rawValue)
    }

    /// `HKDF<SHA256>(groupKey, salt: empty, info: "friendfinder/v1/tag", 8 bytes)`.
    var tag: GroupTag {
        let derived = derive(info: Self.tagInfo, byteCount: GroupTag.byteCount)
        let bytes = derived.withUnsafeBytes { Data($0) }
        guard let tag = GroupTag(bytes: bytes) else {
            preconditionFailure("HKDF did not produce \(GroupTag.byteCount) bytes")
        }
        return tag
    }

    /// `HKDF<SHA256>(groupKey, salt: empty, info: "friendfinder/v1/enc", 32 bytes)`.
    var encryptionKey: SymmetricKey {
        derive(info: Self.encryptionInfo, byteCount: 32)
    }

    private func derive(info: Data, byteCount: Int) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: rawValue),
            salt: Data(),
            info: info,
            outputByteCount: byteCount
        )
    }

    /// Constant-time comparison, so equality checks do not leak key bytes through timing.
    static func == (lhs: GroupKey, rhs: GroupKey) -> Bool {
        guard lhs.rawValue.count == rhs.rawValue.count else { return false }
        var difference: UInt8 = 0
        for (left, right) in zip(lhs.rawValue, rhs.rawValue) {
            difference |= left ^ right
        }
        return difference == 0
    }
}

extension GroupKey: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    var description: String { "GroupKey(<redacted>)" }

    var debugDescription: String { description }

    var customMirror: Mirror { Mirror(self, children: [], displayStyle: .struct) }
}
