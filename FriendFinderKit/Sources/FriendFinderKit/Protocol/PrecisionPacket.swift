import Foundation

/// "Precision" plaintext: one part of a UWB discovery-token exchange, or a control message.
/// 25 to 121 bytes. Carried in a sealed group payload, like `PingPacket`.
///
/// | Offset | Size | Field |
/// | --- | --- | --- |
/// | 0 | 1 | `version` = 1 |
/// | 1 | 8 | `from` member ID |
/// | 9 | 8 | `to` member ID |
/// | 17 | 1 | `kind`: 1 offer, 2 answer, 3 stop, 4 decline |
/// | 18 | 1 | `reason`: 0 none, 1 busy, 2 in background, 3 unsupported, 4 failed |
/// | 19 | 4 | `sessionNonce`: random per finding attempt, chosen by the offerer |
/// | 23 | 1 | `part`: high nibble index, low nibble count (1...8), index < count |
/// | 24 | 1 | `tokenLength`: 0...96, equal to the bytes that follow |
/// | 25 | n | token slice |
///
/// Size limit: a frame is at most 180 bytes; header 22, group tag 8, ChaChaPoly nonce 12 and
/// Poly1305 tag 16 leave 180 - 22 - 8 - 12 - 16 = 122 bytes of plaintext. The fixed fields are
/// 1 + 8 + 8 + 1 + 1 + 4 + 1 + 1 = 25 bytes, so a 96-byte slice gives 121 ≤ 122.
/// Eight parts carry a token of up to 768 bytes.
///
/// Offers and answers carry a token slice and reason 0. Stops and declines carry no token,
/// part 0 of 1, and any reason (a stop says 2 when the sender went to the background).
struct PrecisionPacket: Equatable, Sendable {
    enum Kind: UInt8, Sendable {
        case offer = 1
        case answer = 2
        case stop = 3
        case decline = 4

        var carriesToken: Bool { self == .offer || self == .answer }
    }

    enum Reason: UInt8, Sendable {
        case none = 0
        case busy = 1
        case inBackground = 2
        case unsupported = 3
        case failed = 4
    }

    static let fixedSize = 25
    static let maxSliceLength = 96
    static let maxPartCount = 8
    static let maxEncodedSize = fixedSize + maxSliceLength
    static let maxTokenLength = maxSliceLength * maxPartCount
    private static let version: UInt8 = 1

    let from: FriendID
    let to: FriendID
    let kind: Kind
    let reason: Reason
    let sessionNonce: UInt32
    let partIndex: Int
    let partCount: Int
    let tokenSlice: Data

    /// Fails with `invalidField` when the fields break a rule of the table above.
    init(
        from: FriendID,
        to: FriendID,
        kind: Kind,
        reason: Reason = .none,
        sessionNonce: UInt32,
        partIndex: Int = 0,
        partCount: Int = 1,
        tokenSlice: Data = Data()
    ) throws {
        self.from = from
        self.to = to
        self.kind = kind
        self.reason = reason
        self.sessionNonce = sessionNonce
        self.partIndex = partIndex
        self.partCount = partCount
        self.tokenSlice = Data(tokenSlice)
        try validate()
    }

    /// A stop or decline: no token.
    static func control(
        from: FriendID, to: FriendID, kind: Kind, reason: Reason, sessionNonce: UInt32
    ) -> PrecisionPacket {
        precondition(!kind.carriesToken, "offers and answers carry a token")
        // Valid by construction: a control kind, no token, part 0 of 1.
        return PrecisionPacket(control: kind, from: from, to: to, reason: reason, sessionNonce: sessionNonce)
    }

    private init(control kind: Kind, from: FriendID, to: FriendID, reason: Reason, sessionNonce: UInt32) {
        self.from = from
        self.to = to
        self.kind = kind
        self.reason = reason
        self.sessionNonce = sessionNonce
        partIndex = 0
        partCount = 1
        tokenSlice = Data()
    }

    /// Splits `token` into offer or answer parts of at most 96 bytes, in order.
    /// `nil` when the token is empty or longer than 768 bytes, or `kind` carries no token.
    static func parts(
        from: FriendID, to: FriendID, kind: Kind, sessionNonce: UInt32, token: Data
    ) -> [PrecisionPacket]? {
        guard kind.carriesToken, !token.isEmpty, token.count <= maxTokenLength else { return nil }
        let token = Data(token)
        let count = (token.count + maxSliceLength - 1) / maxSliceLength
        var packets: [PrecisionPacket] = []
        packets.reserveCapacity(count)
        for index in 0..<count {
            let start = index * maxSliceLength
            let end = min(start + maxSliceLength, token.count)
            guard let packet = try? PrecisionPacket(
                from: from, to: to, kind: kind, sessionNonce: sessionNonce,
                partIndex: index, partCount: count, tokenSlice: token[start..<end]
            ) else { return nil }
            packets.append(packet)
        }
        return packets
    }

    func encoded() -> Data {
        var writer = ByteWriter(capacity: Self.fixedSize + tokenSlice.count)
        writer.write(Self.version)
        writer.write(from)
        writer.write(to)
        writer.write(kind.rawValue)
        writer.write(reason.rawValue)
        writer.write(sessionNonce)
        writer.write(UInt8(partIndex << 4 | partCount))
        writer.write(UInt8(tokenSlice.count))
        writer.write(tokenSlice)
        return writer.data
    }

    init(decoding data: Data) throws {
        guard data.count >= Self.fixedSize, data.count <= Self.maxEncodedSize else {
            throw PacketCodingError.wrongLength
        }
        var reader = ByteReader(data)
        guard try reader.readUInt8() == Self.version else { throw PacketCodingError.unsupportedVersion }
        from = try reader.readFriendID()
        to = try reader.readFriendID()
        guard let kind = Kind(rawValue: try reader.readUInt8()) else { throw PacketCodingError.invalidField }
        self.kind = kind
        guard let reason = Reason(rawValue: try reader.readUInt8()) else { throw PacketCodingError.invalidField }
        self.reason = reason
        sessionNonce = try reader.readUInt32()
        let part = try reader.readUInt8()
        partIndex = Int(part >> 4)
        partCount = Int(part & 0x0F)
        let length = Int(try reader.readUInt8())
        guard length <= Self.maxSliceLength else { throw PacketCodingError.invalidField }
        guard length == reader.remaining else { throw PacketCodingError.invalidField }
        tokenSlice = try reader.readBytes(length)
        try validate()
    }

    private func validate() throws {
        guard (1...Self.maxPartCount).contains(partCount),
              partIndex >= 0, partIndex < partCount,
              tokenSlice.count <= Self.maxSliceLength else { throw PacketCodingError.invalidField }
        if kind.carriesToken {
            guard reason == .none, !tokenSlice.isEmpty else { throw PacketCodingError.invalidField }
        } else {
            guard partCount == 1, tokenSlice.isEmpty else { throw PacketCodingError.invalidField }
        }
    }
}

/// Puts token parts back together, keyed by (sender, session nonce, kind).
///
/// Bounded: at most `maxInProgress` tokens in progress (the oldest is dropped to make room),
/// each kept at most `lifetime` seconds after its first part. A part whose count disagrees
/// with the parts already held restarts that token. A completed token is forgotten, so the
/// same parts sent again complete it again.
struct PrecisionTokenReassembler {
    struct Key: Hashable {
        let member: FriendID
        let sessionNonce: UInt32
        let kind: UInt8
    }

    private struct Entry {
        let firstSeen: Date
        let count: Int
        var slices: [Int: Data]
    }

    let maxInProgress: Int
    let lifetime: TimeInterval
    private var entries: [Key: Entry] = [:]

    init(maxInProgress: Int = 4, lifetime: TimeInterval = 30) {
        self.maxInProgress = max(1, maxInProgress)
        self.lifetime = lifetime
    }

    var inProgressCount: Int { entries.count }

    /// Adds one offer or answer part. Returns the whole token when this part completes it.
    mutating func add(_ packet: PrecisionPacket, now: Date) -> Data? {
        guard packet.kind.carriesToken else { return nil }
        entries = entries.filter { now.timeIntervalSince($0.value.firstSeen) < lifetime }
        if packet.partCount == 1 { return packet.tokenSlice }

        let key = Key(member: packet.from, sessionNonce: packet.sessionNonce, kind: packet.kind.rawValue)
        var entry: Entry
        if let existing = entries[key], existing.count == packet.partCount {
            entry = existing
        } else {
            entries[key] = nil
            if entries.count >= maxInProgress,
               let oldest = entries.min(by: { $0.value.firstSeen < $1.value.firstSeen })?.key {
                entries[oldest] = nil
            }
            entry = Entry(firstSeen: now, count: packet.partCount, slices: [:])
        }
        entry.slices[packet.partIndex] = packet.tokenSlice
        guard entry.slices.count == entry.count else {
            entries[key] = entry
            return nil
        }
        entries[key] = nil
        var token = Data()
        for index in 0..<entry.count {
            guard let slice = entry.slices[index] else { return nil }
            token.append(slice)
        }
        return token
    }

    mutating func removeAll() {
        entries.removeAll()
    }
}
