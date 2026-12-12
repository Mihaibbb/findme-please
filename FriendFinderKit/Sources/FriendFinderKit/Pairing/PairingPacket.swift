import Foundation

extension PairingRole {
    /// The role byte on the wire: 1 inviter, 2 joiner.
    var wireByte: UInt8 {
        switch self {
        case .inviter: return 1
        case .joiner: return 2
        }
    }

    init?(wireByte: UInt8) {
        switch wireByte {
        case 1: self = .inviter
        case 2: self = .joiner
        default: return nil
        }
    }

    var opposite: PairingRole { self == .inviter ? .joiner : .inviter }
}

/// Why a phone ends a pairing, as carried by a cancel packet.
enum PairingCancelReason: UInt8, Sendable, CaseIterable {
    /// The person cancelled, or closed the mode.
    case cancelled = 0
    /// The person saw a different code. Possible attack.
    case codeMismatch = 1
    case timedOut = 2
    /// More than one candidate was held close.
    case busy = 3
    case failed = 4
    case movedAway = 5
}

/// The plaintext of a pairing frame (frame type `0x20`, docs/WIRE_FORMAT.md section 16).
///
/// A pairing frame is link-local: it is sent with `ttl = 0`, never relayed, never published to
/// the internet, and it is not sealed with a group key (the joiner has none). The layout is
/// strict; `init(decoding:)` rejects anything it would not have produced itself, and never traps.
///
/// | Offset | Size | Field |
/// | --- | --- | --- |
/// | 0 | 1 | `version` = 1 |
/// | 1 | 1 | `kind`: 1 hello, 2 reveal, 3 confirm, 4 invite, 5 cancel, 6 ack |
/// | 2 | 1 | `role` of the sender: 1 inviter, 2 joiner (`invite` only 1, `ack` only 2) |
///
/// Then, by kind:
///
/// | Kind | Body |
/// | --- | --- |
/// | hello | `commitment` (32) ‖ `nameLength` (1, 0–24) ‖ `name` (UTF-8) |
/// | reveal | `session` (8) ‖ `publicKey` (32) ‖ `nonce` (16) |
/// | confirm | `session` (8) ‖ `mac` (32) |
/// | invite | `session` (8) ‖ sealed box (12 nonce ‖ 1–96 ciphertext ‖ 16 tag) |
/// | cancel | `session` (8) ‖ `reason` (1) ‖ `mac` (32, all zero before the keys exist) |
/// | ack | `session` (8) ‖ `mac` (32) |
///
/// The largest packet is 135 bytes (invite), inside the 158 bytes a 180-byte frame leaves
/// after its 22-byte header.
enum PairingPacket: Equatable, Sendable {
    /// The frame type byte in a mesh frame (WIRE_FORMAT section 2).
    static let frameTypeByte: UInt8 = 0x20
    static let version: UInt8 = 1
    /// 180 − 22.
    static let maxEncodedSize = 158
    static let maxNameBytes = 24
    static let commitmentSize = 32
    static let sessionSize = 8
    static let publicKeySize = 32
    static let nonceSize = 16
    static let macSize = 32
    static let sealedNonceSize = 12
    static let sealedTagSize = 16
    static let maxInviteTextBytes = 96

    case hello(role: PairingRole, commitment: Data, name: String)
    case reveal(role: PairingRole, session: Data, publicKey: Data, nonce: Data)
    case confirm(role: PairingRole, session: Data, mac: Data)
    /// Always from the inviter.
    case invite(session: Data, sealed: Data)
    case cancel(role: PairingRole, session: Data, reason: PairingCancelReason, mac: Data)
    /// Always from the joiner.
    case ack(session: Data, mac: Data)

    private enum Kind: UInt8 {
        case hello = 1, reveal, confirm, invite, cancel, ack
    }

    // MARK: Encoding

    /// Fails with `invalidField` when a field has the wrong size or the name is not in the
    /// form `normalisedName` gives.
    func encoded() throws -> Data {
        var writer = ByteWriter(capacity: Self.maxEncodedSize)
        writer.write(Self.version)
        switch self {
        case let .hello(role, commitment, name):
            let nameBytes = Data(name.utf8)
            try Self.require(commitment.count == Self.commitmentSize, nameBytes.count <= Self.maxNameBytes)
            try Self.require(Self.normalisedName(name) == name)
            writer.write(Kind.hello.rawValue)
            writer.write(role.wireByte)
            writer.write(commitment)
            writer.write(UInt8(nameBytes.count))
            writer.write(nameBytes)
        case let .reveal(role, session, publicKey, nonce):
            try Self.require(
                session.count == Self.sessionSize, publicKey.count == Self.publicKeySize,
                nonce.count == Self.nonceSize
            )
            writer.write(Kind.reveal.rawValue)
            writer.write(role.wireByte)
            writer.write(session)
            writer.write(publicKey)
            writer.write(nonce)
        case let .confirm(role, session, mac):
            try Self.require(session.count == Self.sessionSize, mac.count == Self.macSize)
            writer.write(Kind.confirm.rawValue)
            writer.write(role.wireByte)
            writer.write(session)
            writer.write(mac)
        case let .invite(session, sealed):
            try Self.require(session.count == Self.sessionSize, Self.isValidSealedSize(sealed.count))
            writer.write(Kind.invite.rawValue)
            writer.write(PairingRole.inviter.wireByte)
            writer.write(session)
            writer.write(sealed)
        case let .cancel(role, session, reason, mac):
            try Self.require(session.count == Self.sessionSize, mac.count == Self.macSize)
            writer.write(Kind.cancel.rawValue)
            writer.write(role.wireByte)
            writer.write(session)
            writer.write(reason.rawValue)
            writer.write(mac)
        case let .ack(session, mac):
            try Self.require(session.count == Self.sessionSize, mac.count == Self.macSize)
            writer.write(Kind.ack.rawValue)
            writer.write(PairingRole.joiner.wireByte)
            writer.write(session)
            writer.write(mac)
        }
        return writer.data
    }

    // MARK: Decoding

    /// Decodes exactly one packet. Throws `wrongLength`, `unsupportedVersion` or `invalidField`;
    /// any byte string is safe to pass.
    init(decoding data: Data) throws {
        guard data.count >= 3, data.count <= Self.maxEncodedSize else { throw PacketCodingError.wrongLength }
        var reader = ByteReader(data)
        guard try reader.readUInt8() == Self.version else { throw PacketCodingError.unsupportedVersion }
        guard let kind = Kind(rawValue: try reader.readUInt8()),
              let role = PairingRole(wireByte: try reader.readUInt8())
        else { throw PacketCodingError.invalidField }

        switch kind {
        case .hello:
            let commitment = try reader.readBytes(Self.commitmentSize)
            let nameLength = Int(try reader.readUInt8())
            guard nameLength <= Self.maxNameBytes, nameLength == reader.remaining else {
                throw PacketCodingError.invalidField
            }
            let nameBytes = try reader.readBytes(nameLength)
            // The bytes must be exactly what the name encodes to: `String(data:)` drops a leading
            // byte-order mark, and a name that does not encode back to its bytes is not canonical.
            guard let name = String(data: nameBytes, encoding: .utf8), Self.normalisedName(name) == name,
                  Data(name.utf8) == nameBytes else {
                throw PacketCodingError.invalidField
            }
            self = .hello(role: role, commitment: commitment, name: name)
        case .reveal:
            let session = try reader.readBytes(Self.sessionSize)
            let publicKey = try reader.readBytes(Self.publicKeySize)
            let nonce = try reader.readBytes(Self.nonceSize)
            try Self.requireEnd(reader)
            self = .reveal(role: role, session: session, publicKey: publicKey, nonce: nonce)
        case .confirm:
            let session = try reader.readBytes(Self.sessionSize)
            let mac = try reader.readBytes(Self.macSize)
            try Self.requireEnd(reader)
            self = .confirm(role: role, session: session, mac: mac)
        case .invite:
            guard role == .inviter else { throw PacketCodingError.invalidField }
            let session = try reader.readBytes(Self.sessionSize)
            guard Self.isValidSealedSize(reader.remaining) else { throw PacketCodingError.invalidField }
            let sealed = try reader.readBytes(reader.remaining)
            self = .invite(session: session, sealed: sealed)
        case .cancel:
            let session = try reader.readBytes(Self.sessionSize)
            guard let reason = PairingCancelReason(rawValue: try reader.readUInt8()) else {
                throw PacketCodingError.invalidField
            }
            let mac = try reader.readBytes(Self.macSize)
            try Self.requireEnd(reader)
            self = .cancel(role: role, session: session, reason: reason, mac: mac)
        case .ack:
            guard role == .joiner else { throw PacketCodingError.invalidField }
            let session = try reader.readBytes(Self.sessionSize)
            let mac = try reader.readBytes(Self.macSize)
            try Self.requireEnd(reader)
            self = .ack(session: session, mac: mac)
        }
    }

    // MARK: Helpers

    private static func require(_ conditions: Bool...) throws {
        guard conditions.allSatisfy({ $0 }) else { throw PacketCodingError.invalidField }
    }

    private static func requireEnd(_ reader: ByteReader) throws {
        guard reader.remaining == 0 else { throw PacketCodingError.wrongLength }
    }

    private static func isValidSealedSize(_ count: Int) -> Bool {
        count >= sealedNonceSize + 1 + sealedTagSize && count <= sealedNonceSize + maxInviteTextBytes + sealedTagSize
    }

    // MARK: Names

    /// What a display name becomes on the wire, on encode and on decode: control characters,
    /// line and paragraph separators and bidirectional marks are dropped, white space at either
    /// end is trimmed, and the rest is cut at a Character boundary so that its UTF-8 form fits
    /// in 24 bytes. Idempotent. The name is a label for the screen, never an identity.
    static func normalisedName(_ name: String) -> String {
        var kept = String.UnicodeScalarView()
        for scalar in name.unicodeScalars where !isDropped(scalar) { kept.append(scalar) }
        let trimmed = String(kept).trimmingCharacters(in: .whitespacesAndNewlines)

        var used = 0
        var end = trimmed.startIndex
        for index in trimmed.indices {
            let size = trimmed[index].utf8.count
            if used + size > maxNameBytes { break }
            used += size
            end = trimmed.index(after: index)
        }
        return String(trimmed[..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isDropped(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control, .lineSeparator, .paragraphSeparator, .format, .privateUse:
            return true
        default:
            break
        }
        switch scalar.value {
        case 0x061C, 0x200E, 0x200F, 0x202A...0x202E, 0x2066...0x2069:
            return true
        default:
            return false
        }
    }
}
