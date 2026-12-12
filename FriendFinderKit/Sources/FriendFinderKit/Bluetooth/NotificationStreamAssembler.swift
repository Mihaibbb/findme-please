// Adapted from Bitchat (Unlicense): bitchat/Services/NotificationStreamAssembler.swift @ 669d5ea
//
// Changes from Bitchat:
// - Frames are measured with OUR header (docs/WIRE_FORMAT.md §1): 22 bytes, version 1,
//   big-endian `payloadLength` at offset 12. A frame is `22 + payloadLength` bytes.
//   Nothing past the length field is decoded here.
// - A declared frame above `MeshFrame.maxEncodedSize` (180) resets the stream.
// - PKCS-style padding handling is removed: we never pad.
// - The buffer cap is separate from the frame cap (Bitchat used one 8 MiB cap for both).
// - Logging moved to the caller; `now` is injectable for tests.
import Foundation

struct NotificationStreamAssembler {
    struct AppendResult: Equatable {
        /// Whole frames, in stream order. Each one is `22 + payloadLength` bytes.
        var frames: [Data]
        /// Bytes skipped while looking for a frame start (not version 1).
        var droppedPrefixes: [UInt8]
        /// The stream was cleared: invalid length, overflow or a stalled partial frame.
        var reset: Bool
    }

    private var buffer = Data()
    private var readOffset: Int = 0
    private var pendingFrameStartedAt: DispatchTime?
    private var pendingFrameExpectedLength: Int = 0

    private let maxFrameLength: Int
    private let maxBufferedBytes: Int
    private let stallResetNanoseconds: UInt64

    init(
        maxFrameLength: Int = MeshFrame.maxEncodedSize,
        maxBufferedBytes: Int = BLEConfig.bleNotificationAssemblerBufferCapBytes,
        stallResetMs: Int = BLEConfig.bleAssemblerStallResetMs
    ) {
        self.maxFrameLength = maxFrameLength
        self.maxBufferedBytes = maxBufferedBytes
        self.stallResetNanoseconds = UInt64(max(0, stallResetMs)) * 1_000_000
    }

    private var availableCount: Int {
        buffer.count &- readOffset
    }

    /// Bytes held for a frame that has not completed yet.
    var bufferedByteCount: Int { availableCount }

    private mutating func resetState() {
        buffer.removeAll(keepingCapacity: false)
        readOffset = 0
        pendingFrameStartedAt = nil
        pendingFrameExpectedLength = 0
    }

    private mutating func compactIfNeeded() {
        guard readOffset > 0 else { return }
        if readOffset >= buffer.count {
            buffer.removeAll(keepingCapacity: true)
            readOffset = 0
        } else if readOffset >= 1024 && readOffset &* 2 >= buffer.count {
            buffer.removeFirst(readOffset)
            readOffset = 0
        }
    }

    /// Total frame length declared by the header at `start`, which must have at
    /// least `MeshFrameHeader.encodedSize` bytes available.
    private func declaredFrameLength(at start: Int) -> Int {
        let lengthStart = start &+ MeshFrameHeader.Offset.payloadLength
        let payloadLength = Int(buffer[lengthStart]) << 8 | Int(buffer[lengthStart &+ 1])
        return MeshFrameHeader.encodedSize + payloadLength
    }

    mutating func append(_ chunk: Data, now: DispatchTime = .now()) -> AppendResult {
        guard !chunk.isEmpty else { return AppendResult(frames: [], droppedPrefixes: [], reset: false) }

        if readOffset > 0 && readOffset >= buffer.count {
            buffer.removeAll(keepingCapacity: true)
            readOffset = 0
        }
        buffer.append(chunk)

        var frames: [Data] = []
        var dropped: [UInt8] = []
        var didReset = false
        let minimumFramePrefix = MeshFrameHeader.encodedSize

        if availableCount > maxBufferedBytes {
            resetState()
            return AppendResult(frames: [], droppedPrefixes: [], reset: true)
        }

        while availableCount >= minimumFramePrefix {
            let start = buffer.startIndex &+ readOffset
            let version = buffer[start]
            guard version == MeshFrameHeader.version else {
                dropped.append(version)
                readOffset &+= 1
                pendingFrameStartedAt = nil
                pendingFrameExpectedLength = 0
                continue
            }

            let frameLength = declaredFrameLength(at: start)

            guard frameLength > 0, frameLength <= maxFrameLength else {
                resetState()
                didReset = true
                break
            }

            if availableCount < frameLength {
                if pendingFrameStartedAt == nil || frameLength != pendingFrameExpectedLength {
                    pendingFrameStartedAt = now
                    pendingFrameExpectedLength = frameLength
                } else if let started = pendingFrameStartedAt {
                    let elapsed = now.uptimeNanoseconds &- started.uptimeNanoseconds
                    if now.uptimeNanoseconds >= started.uptimeNanoseconds && elapsed >= stallResetNanoseconds {
                        resetState()
                        didReset = true
                    }
                }
                break
            }

            pendingFrameStartedAt = nil
            pendingFrameExpectedLength = 0

            if readOffset == 0 && frameLength == buffer.count {
                frames.append(buffer)
                buffer.removeAll(keepingCapacity: true)
            } else {
                let frame = Data(buffer[start..<(start &+ frameLength)])
                frames.append(frame)
                readOffset &+= frameLength
            }
        }

        let avail = availableCount
        if avail > 0 {
            let start = buffer.startIndex &+ readOffset
            var allZero = true
            for i in 0..<avail {
                if buffer[start &+ i] != 0 {
                    allZero = false
                    break
                }
            }
            if allZero {
                resetState()
                return AppendResult(frames: frames, droppedPrefixes: dropped, reset: didReset)
            }
        }

        compactIfNeeded()
        return AppendResult(frames: frames, droppedPrefixes: dropped, reset: didReset)
    }
}
