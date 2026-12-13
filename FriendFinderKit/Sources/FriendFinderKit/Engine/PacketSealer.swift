import Foundation

/// A decrypted and decoded group packet.
enum GroupPacket: Equatable, Sendable {
    case position(PositionPacket)
    case profile(ProfilePacket)
    case ping(PingPacket)
    /// A meeting point record, set by `setBy` but possibly carried by any member.
    case meetingPoint(MeetingPointPacket)
    /// A search notice between two members.
    case seek(SeekPacket)
    /// One part of a precision finding exchange; Bluetooth only.
    case precision(PrecisionPacket)

    /// The member who built the packet.
    var memberID: FriendID {
        switch self {
        case .position(let packet): return packet.memberID
        case .profile(let packet): return packet.memberID
        case .ping(let packet): return packet.from
        case .meetingPoint(let packet): return packet.setBy
        case .seek(let packet): return packet.from
        case .precision(let packet): return packet.from
        }
    }

    var frameType: MeshFrameType {
        switch self {
        case .position: return .position
        case .profile: return .profile
        case .ping: return .ping
        case .meetingPoint: return .meetingPoint
        case .seek: return .seek
        case .precision: return .precision
        }
    }

    /// The plaintext, as sealed into the frame.
    func encoded() throws -> Data {
        switch self {
        case .position(let packet): return try packet.encoded()
        case .profile(let packet): return packet.encoded()
        case .ping(let packet): return packet.encoded()
        case .meetingPoint(let packet): return try packet.encoded()
        case .seek(let packet): return packet.encoded()
        case .precision(let packet): return packet.encoded()
        }
    }
}

/// Builds and opens group frames (docs/WIRE_FORMAT.md §2–§5). Pure given a header: it
/// does not know where a frame goes to or comes from.
enum PacketSealer {
    enum OpenResult: Equatable, Sendable {
        /// The frame carries another group's tag, or is not a group frame.
        case notOurGroup
        /// Our tag, but the sealed box does not open: forged, damaged, or a tag collision.
        case authenticationFailed
        /// Opened, but the plaintext does not decode for the frame type.
        case malformed
        case packet(GroupPacket)
    }

    /// Payload length of a group frame for a plaintext of `plaintextCount` bytes: tag + sealed box.
    static func payloadLength(plaintextCount: Int) -> Int {
        GroupTag.byteCount + plaintextCount + GroupCipher.overhead
    }

    /// Seals `plaintext` into a frame with `header`. The header's `payloadLength` must be
    /// `payloadLength(plaintextCount: plaintext.count)`.
    static func seal(_ plaintext: Data, header: MeshFrameHeader, cipher: GroupCipher) throws -> MeshFrame {
        precondition(
            Int(header.payloadLength) == payloadLength(plaintextCount: plaintext.count),
            "header payloadLength does not match the plaintext"
        )
        let sealed = try cipher.seal(plaintext, authenticating: header.authenticatedData(with: cipher.tag))
        return MeshFrame(header: header, payload: cipher.tag.bytes + sealed)
    }

    /// Opens a frame with this group's cipher and decodes it by frame type.
    static func open(_ frame: MeshFrame, cipher: GroupCipher) -> OpenResult {
        guard let tag = frame.groupTag, tag == cipher.tag, let sealed = frame.sealedBox else {
            return .notOurGroup
        }
        let plaintext: Data
        do {
            plaintext = try cipher.open(sealed, authenticating: frame.header.authenticatedData(with: tag))
        } catch {
            return .authenticationFailed
        }
        do {
            switch frame.header.type {
            case .position: return .packet(.position(try PositionPacket(decoding: plaintext)))
            case .profile: return .packet(.profile(try ProfilePacket(decoding: plaintext)))
            case .ping: return .packet(.ping(try PingPacket(decoding: plaintext)))
            case .meetingPoint: return .packet(.meetingPoint(try MeetingPointPacket(decoding: plaintext)))
            case .seek: return .packet(.seek(try SeekPacket(decoding: plaintext)))
            case .precision: return .packet(.precision(try PrecisionPacket(decoding: plaintext)))
            case .hello, .announcement, .drop, .dropPass, .timeSync: return .notOurGroup
            }
        } catch {
            return .malformed
        }
    }
}
