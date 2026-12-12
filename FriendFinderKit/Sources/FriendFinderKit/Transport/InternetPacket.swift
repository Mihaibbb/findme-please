import Foundation

/// The opaque packet handed to `InternetTransport` (docs/WIRE_FORMAT.md §7): one flags
/// byte, then the mesh frame with its `ttl` byte set to 0. Pure; never decrypts.
enum InternetPacket {
    /// Flags bit 0: uploaded by a bridge, not by the originator. Not authenticated.
    static let bridgedFlag: UInt8 = 0x01

    /// Largest valid packet: the flags byte and the largest mesh frame.
    static let maxEncodedSize = 1 + MeshFrame.maxEncodedSize

    enum DecodeError: Error, Equatable, Sendable {
        /// No flags byte.
        case empty
        /// The bytes after the flags byte are not one valid mesh frame.
        case malformedFrame(MeshFrameError)
        /// A `hello` frame, which is never published.
        case hello
        /// An announcement frame, which never travels as a group packet (announcements
        /// reach the backend through the venue service).
        case notAGroupFrame
        /// A group frame whose payload is too short to carry a `GroupTag`.
        case missingGroupTag
        /// A group frame that is for Bluetooth only (precision finding).
        case notForTheInternet
    }

    /// The flags byte, then `frame` with `ttl` forced to 0 and the length field taken from the
    /// payload. The caller passes a group frame;
    /// the courier never encodes `hello`.
    static func encode(frame: MeshFrame, bridged: Bool) -> Data {
        var header = frame.header
        header.ttl = 0
        header.payloadLength = UInt16(clamping: frame.payload.count)
        var data = Data(capacity: 1 + MeshFrameHeader.encodedSize + frame.payload.count)
        data.append(bridged ? bridgedFlag : 0)
        data.append(header.encoded())
        data.append(frame.payload)
        return data
    }

    /// Decodes one packet. Unknown flag bits are ignored. The returned frame always has
    /// `ttl` 0, whatever the wire said: nothing fetched is ever relayed.
    static func decode(_ data: Data) throws -> (frame: MeshFrame, bridged: Bool) {
        guard let flags = data.first else { throw DecodeError.empty }
        var frame: MeshFrame
        do {
            frame = try MeshFrame(decoding: data.dropFirst())
        } catch let error as MeshFrameError {
            throw DecodeError.malformedFrame(error)
        }
        guard frame.header.type != .hello else { throw DecodeError.hello }
        guard frame.header.type.isGroupFrame else { throw DecodeError.notAGroupFrame }
        guard frame.header.type.travelsOverInternet else { throw DecodeError.notForTheInternet }
        guard frame.groupTag != nil else { throw DecodeError.missingGroupTag }
        frame.header.ttl = 0
        return (frame, flags & bridgedFlag != 0)
    }
}
