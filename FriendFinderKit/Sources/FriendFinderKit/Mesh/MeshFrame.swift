// Adapted from Bitchat (Unlicense): localPackages/BitFoundation/Sources/BitFoundation/BinaryProtocol.swift @ 669d5ea
//
// Keeps the v1 header layout (version, type, ttl, timestamp, flags, 16-bit
// payload length, sender ID). Recipient, signature, route, compression and
// padding are gone: `flags` must be 0. See docs/WIRE_FORMAT.md sections 1, 2, 4.

import Foundation

/// Random per-process sender ID carried in every frame. Not an identity.
struct SessionID: Hashable, Sendable, CustomStringConvertible {
    static let byteCount = 8

    let rawValue: UInt64

    static func random() -> SessionID {
        SessionID(rawValue: UInt64.random(in: UInt64.min...UInt64.max))
    }

    var bytes: Data { rawValue.bigEndianBytes }

    /// Fails unless `bytes` holds exactly 8 bytes.
    init?(bytes: Data) {
        guard let value = UInt64(bigEndianBytes: Data(bytes)) else { return nil }
        rawValue = value
    }

    init(rawValue: UInt64) {
        self.rawValue = rawValue
    }

    /// 16 lowercase hex characters.
    var description: String { rawValue.hexString }
}

enum MeshFrameType: UInt8, Sendable, CaseIterable {
    case hello = 0x01
    case position = 0x10
    case profile = 0x11
    case ping = 0x12
    /// One part of a precision finding exchange (WIRE_FORMAT §15). Sealed group payload; only
    /// ever sent over Bluetooth, with a small `ttl`, never over the internet.
    case precision = 0x13
    /// The group's meeting point or its tombstone (WIRE_FORMAT §13). Sealed group payload.
    case meetingPoint = 0x14
    /// "Te caută", "a văzut" and "a oprit" between two members (WIRE_FORMAT §14). Sealed group payload.
    case seek = 0x15
    /// One signed organizer announcement part (WIRE_FORMAT §2 and §11). No group tag.
    case announcement = 0x30
    /// One signed Drop Sync drop (WIRE_FORMAT §19). No group tag.
    case drop = 0x31
    /// One DJ pass signed by the organizer (WIRE_FORMAT §19). No group tag.
    case dropPass = 0x32
    /// Drop Sync clock exchange with a neighbour (WIRE_FORMAT §19). Link-local: sent with ttl 0.
    case timeSync = 0x33

    /// Frames whose payload starts with a `GroupTag` followed by a sealed box.
    var isGroupFrame: Bool {
        switch self {
        case .position, .profile, .ping, .precision, .meetingPoint, .seek: return true
        case .hello, .announcement, .drop, .dropPass, .timeSync: return false
        }
    }

    /// Whether a frame of this type may be published, bridged or fetched as an internet packet.
    /// A precision frame carries a UWB discovery token, useless beyond radio range, and is
    /// never put on the internet.
    var travelsOverInternet: Bool {
        isGroupFrame && self != .precision
    }

    /// Drop Sync frames: handled by `DropSyncHub`. Drops and passes are relayed with priority;
    /// `timeSync` has ttl 0 and is never relayed.
    var isDropSync: Bool {
        self == .drop || self == .dropPass || self == .timeSync
    }
}

struct MeshFrameHeader: Equatable, Sendable {
    static let encodedSize = 22
    static let version: UInt8 = 1

    enum Offset {
        static let version = 0
        static let type = 1
        static let ttl = 2
        static let sentAt = 3
        static let flags = 11
        static let payloadLength = 12
        static let senderID = 14
    }

    var type: MeshFrameType
    var ttl: UInt8
    /// Milliseconds since the Unix epoch, taken when the frame was built.
    var sentAtMillis: UInt64
    var payloadLength: UInt16
    var senderID: SessionID

    var sentAt: Date { Date(timeIntervalSince1970: Double(sentAtMillis) / 1000) }

    /// The 22 header bytes, as sent.
    func encoded() -> Data {
        var data = Data(capacity: Self.encodedSize)
        data.append(Self.version)
        data.append(type.rawValue)
        data.append(ttl)
        data.append(sentAtMillis.bigEndianBytes)
        data.append(0) // flags
        data.append(UInt8(truncatingIfNeeded: payloadLength >> 8))
        data.append(UInt8(truncatingIfNeeded: payloadLength))
        data.append(senderID.bytes)
        return data
    }

    /// WIRE_FORMAT §4: the 22 header bytes with ttl = 0, then the 8 tag bytes.
    func authenticatedData(with tag: GroupTag) -> Data {
        var header = self
        header.ttl = 0
        var data = header.encoded()
        data.append(tag.bytes)
        return data
    }
}

enum MeshFrameError: Error, Equatable, Sendable {
    case tooShort
    case tooLong
    case unsupportedVersion
    case unknownType
    case nonZeroFlags
    case lengthMismatch
}

struct MeshFrame: Equatable, Sendable {
    static let maxEncodedSize = 180

    var header: MeshFrameHeader
    var payload: Data

    init(header: MeshFrameHeader, payload: Data) {
        self.header = header
        self.payload = payload
    }

    /// The header as given, then the payload. The caller keeps
    /// `header.payloadLength` equal to `payload.count`.
    func encoded() -> Data {
        var data = header.encoded()
        data.append(payload)
        return data
    }

    /// Decodes exactly one frame. `data` may be a slice with any `startIndex`.
    init(decoding data: Data) throws {
        guard data.count >= MeshFrameHeader.encodedSize else { throw MeshFrameError.tooShort }
        guard data.count <= Self.maxEncodedSize else { throw MeshFrameError.tooLong }

        let base = data.startIndex
        func byte(_ offset: Int) -> UInt8 { data[base + offset] }

        guard byte(MeshFrameHeader.Offset.version) == MeshFrameHeader.version else {
            throw MeshFrameError.unsupportedVersion
        }
        guard let type = MeshFrameType(rawValue: byte(MeshFrameHeader.Offset.type)) else {
            throw MeshFrameError.unknownType
        }
        guard byte(MeshFrameHeader.Offset.flags) == 0 else { throw MeshFrameError.nonZeroFlags }

        let lengthOffset = MeshFrameHeader.Offset.payloadLength
        let payloadLength = UInt16(byte(lengthOffset)) << 8 | UInt16(byte(lengthOffset + 1))
        guard Int(payloadLength) == data.count - MeshFrameHeader.encodedSize else {
            throw MeshFrameError.lengthMismatch
        }

        let sentAtStart = base + MeshFrameHeader.Offset.sentAt
        let senderStart = base + MeshFrameHeader.Offset.senderID
        guard let sentAt = UInt64(bigEndianBytes: Data(data[sentAtStart..<sentAtStart + 8])),
              let sender = SessionID(bytes: Data(data[senderStart..<senderStart + SessionID.byteCount])) else {
            throw MeshFrameError.tooShort
        }

        header = MeshFrameHeader(
            type: type,
            ttl: byte(MeshFrameHeader.Offset.ttl),
            sentAtMillis: sentAt,
            payloadLength: payloadLength,
            senderID: sender
        )
        payload = Data(data[(base + MeshFrameHeader.encodedSize)...])
    }

    /// For group frames: the first 8 payload bytes. nil for hello or a short payload.
    var groupTag: GroupTag? {
        guard header.type.isGroupFrame, payload.count >= GroupTag.byteCount else { return nil }
        return GroupTag(bytes: Data(payload.prefix(GroupTag.byteCount)))
    }

    /// For group frames: payload after the tag.
    var sealedBox: Data? {
        guard header.type.isGroupFrame, payload.count >= GroupTag.byteCount else { return nil }
        return Data(payload.dropFirst(GroupTag.byteCount))
    }
}
