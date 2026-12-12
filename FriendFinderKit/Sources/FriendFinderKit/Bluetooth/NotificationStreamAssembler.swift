// Adapted from Bitchat (Unlicense): bitchat/Services/NotificationStreamAssembler.swift @ 669d5ea
//
// Changes from Bitchat:
// - Frames are measured with OUR header (docs/WIRE_FORMAT.md §1): 22 bytes, version 1,
//   big-endian `payloadLength` at offset 12. A frame is `22 + payloadLength` bytes.
//   Nothing past the length field is decoded here.
// - A declared frame above `MeshFrame.maxEncodedSize` (180) ends the notification.
// - PKCS-style padding handling is removed: we never pad.
// - Nothing is carried from one notification into the next. Our senders never
//   split a frame across notifications (docs/WIRE_FORMAT.md §1: no
//   fragmentation), so a notification holds whole frames only; any partial
//   frame or short tail is dropped and counted. Bitchat buffered it and
//   prepended it to the next notification, so one malformed notification could
//   eat the next valid frame. The stall timer and buffer cap went with the buffer.
// - Logging moved to the caller.
import Foundation

/// Splits one notification value into whole mesh frames. Stateless: every
/// notification is decoded on its own.
struct NotificationStreamAssembler {
    struct AppendResult: Equatable {
        /// Whole frames, in order. Each one is `22 + payloadLength` bytes.
        var frames: [Data]
        /// Bytes skipped while looking for a frame start (not version 1).
        var droppedPrefixes: [UInt8]
        /// A header declared a frame larger than the maximum; the rest of the
        /// notification was dropped.
        var invalidLength: Bool
        /// Bytes dropped after the last whole frame: a partial frame, a tail
        /// shorter than a header, or everything after an invalid length.
        var discardedBytes: Int
    }

    private let maxFrameLength: Int

    init(maxFrameLength: Int = MeshFrame.maxEncodedSize) {
        self.maxFrameLength = maxFrameLength
    }

    func append(_ chunk: Data) -> AppendResult {
        var result = AppendResult(frames: [], droppedPrefixes: [], invalidLength: false, discardedBytes: 0)
        let headerSize = MeshFrameHeader.encodedSize
        var offset = chunk.startIndex
        let end = chunk.endIndex

        while end &- offset >= headerSize {
            let version = chunk[offset]
            guard version == MeshFrameHeader.version else {
                result.droppedPrefixes.append(version)
                offset &+= 1
                continue
            }

            let lengthStart = offset &+ MeshFrameHeader.Offset.payloadLength
            let payloadLength = Int(chunk[lengthStart]) << 8 | Int(chunk[lengthStart &+ 1])
            let frameLength = headerSize &+ payloadLength

            guard frameLength <= maxFrameLength else {
                result.invalidLength = true
                break
            }
            guard end &- offset >= frameLength else { break }

            result.frames.append(Data(chunk[offset..<(offset &+ frameLength)]))
            offset &+= frameLength
        }

        result.discardedBytes = end &- offset
        return result
    }
}
