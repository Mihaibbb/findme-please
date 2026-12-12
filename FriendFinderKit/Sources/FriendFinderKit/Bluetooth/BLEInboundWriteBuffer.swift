// Adapted from Bitchat (Unlicense): bitchat/Services/BLE/BLEInboundWriteBuffer.swift @ 669d5ea
//
// Changes from Bitchat: frames are delimited by the mesh frame header
// (`MeshFrameHeader.encodedSize` + `payloadLength`) instead of decoded with
// `BinaryProtocol`; one append can yield several whole frames; a declared
// frame above `MeshFrame.maxEncodedSize` resets the buffer; a write at
// offset 0 starts a new value; a chunk that leaves a gap is rejected instead
// of zero-filled; a value written only at offset 0 (not a long write) must
// hold whole frames, and a partial frame left over is dropped instead of kept
// for the next write. See the comments on `append`.

import Foundation

struct BLEInboundWriteChunk: Equatable {
    let offset: Int
    let data: Data
}

struct BLEInboundWriteAppendMetadata: Equatable {
    let accumulatedBytes: Int
    let appendedBytes: Int
    let offsets: [Int]
}

/// Reassembles the values centrals write to our characteristic into whole mesh
/// frames, per central. One write normally carries one whole frame; this also
/// copes with offset-based long writes (`CBATTRequest.offset > 0`).
///
/// Between calls the buffer holds at most the prefix of one frame per central,
/// and only for a long write (one with chunks at offsets above 0) still in
/// progress. Bytes after the last whole frame of a value are dropped, never
/// kept as the start of the next frame: a central never splits a frame across
/// writes. For the same reason a value written only at offset 0 must hold
/// whole frames; a partial frame left at its end is dropped and counted in
/// `discardedBytes`.
struct BLEInboundWriteBuffer {
    static let defaultMaxTrackedCentrals = 64

    struct AppendResult: Equatable {
        enum Status: Equatable {
            /// Nothing is buffered for this central.
            case complete
            /// The prefix of one frame is buffered, waiting for more chunks.
            case waiting
            /// A chunk had a negative offset or ended past `capBytes`. The
            /// central's buffer was dropped.
            case oversized
            /// A chunk started past the end of the buffered bytes. The central's
            /// buffer was dropped.
            case discontiguous
            /// A header declared a frame larger than `MeshFrame.maxEncodedSize`
            /// (the associated value). The central's buffer was dropped.
            case invalidLength(Int)
        }

        /// Whole frames, in order, each exactly `22 + payloadLength` bytes.
        var frames: [Data]
        var status: Status
        /// Bytes dropped after the last whole frame, or a stale partial frame
        /// replaced by a new write at offset 0.
        var discardedBytes: Int
        var metadata: BLEInboundWriteAppendMetadata
    }

    private var buffersByCentralID: [String: Data] = [:]
    private var centralOrder: [String] = []

    var trackedCentralCount: Int { buffersByCentralID.count }

    mutating func removeAll() {
        buffersByCentralID.removeAll()
        centralOrder.removeAll()
    }

    mutating func remove(for centralID: String) {
        buffersByCentralID.removeValue(forKey: centralID)
        centralOrder.removeAll { $0 == centralID }
    }

    /// Applies `chunks` (in the order given) to the central's buffer and
    /// returns every whole frame now available.
    mutating func append(
        chunks: [BLEInboundWriteChunk],
        for centralID: String,
        capBytes: Int,
        maxTrackedCentrals: Int = BLEInboundWriteBuffer.defaultMaxTrackedCentrals
    ) -> AppendResult {
        // Remove before mutating so `combined` stays uniquely referenced (no O(N²) COW copies).
        let existed = buffersByCentralID[centralID] != nil
        if existed {
            centralOrder.removeAll { $0 == centralID }
        }
        var combined = buffersByCentralID.removeValue(forKey: centralID) ?? Data()
        var frames: [Data] = []
        var discardedBytes = 0
        var appendedBytes = 0
        var offsets: [Int] = []
        offsets.reserveCapacity(chunks.count)
        // Only a long write (prepare/execute) carries chunks past offset 0 and
        // may legitimately end mid-frame, to be continued by later chunks.
        let isLongWrite = chunks.contains { $0.offset > 0 && !$0.data.isEmpty }

        func result(_ status: AppendResult.Status, accumulated: Int) -> AppendResult {
            AppendResult(
                frames: frames,
                status: status,
                discardedBytes: discardedBytes,
                metadata: BLEInboundWriteAppendMetadata(
                    accumulatedBytes: accumulated,
                    appendedBytes: appendedBytes,
                    offsets: offsets
                )
            )
        }

        for chunk in chunks where !chunk.data.isEmpty {
            offsets.append(chunk.offset)
            let (end, overflow) = chunk.offset.addingReportingOverflow(chunk.data.count)

            guard chunk.offset >= 0, !overflow, end <= capBytes else {
                appendedBytes += chunk.data.count
                let reportedAccumulated = (chunk.offset < 0 || overflow)
                    ? max(combined.count, capBytes + 1)
                    : max(combined.count, end)
                return result(.oversized, accumulated: reportedAccumulated)
            }

            if chunk.offset == 0, !combined.isEmpty {
                // A write at offset 0 starts a new attribute value. Whole frames
                // already assembled are delivered; a partial one is stale. A bad
                // length in the stale value does not affect this chunk.
                _ = Self.extractFrames(from: &combined, into: &frames, discarded: &discardedBytes)
                discardedBytes += combined.count
                combined = Data()
            }

            if chunk.offset == combined.count {
                if combined.isEmpty {
                    combined = chunk.data.startIndex == 0 ? chunk.data : Data(chunk.data)
                } else {
                    combined.append(chunk.data)
                }
            } else if chunk.offset > combined.count {
                // Bitchat zero-filled the gap. A zero-filled gap would read as
                // a header here, so the value cannot be reassembled: drop it.
                appendedBytes += chunk.data.count
                return result(.discontiguous, accumulated: max(combined.count, end))
            } else {
                // Overlapping rewrite of bytes already buffered.
                if combined.count < end {
                    combined.count = end
                }
                let base = combined.startIndex
                combined.replaceSubrange((base + chunk.offset)..<(base + end), with: chunk.data)
            }
            appendedBytes += chunk.data.count
        }

        let accumulated = combined.count
        switch Self.extractFrames(from: &combined, into: &frames, discarded: &discardedBytes) {
        case .complete:
            return result(.complete, accumulated: accumulated)
        case .invalidLength(let declared):
            return result(.invalidLength(declared), accumulated: accumulated)
        case .waiting:
            break
        }

        guard isLongWrite else {
            // Plain writes at offset 0 each carry whole frames: a partial
            // frame here can never be completed, so it is not kept to corrupt
            // the next write.
            discardedBytes += combined.count
            return result(.complete, accumulated: accumulated)
        }

        if !existed {
            let cap = max(1, maxTrackedCentrals)
            while buffersByCentralID.count >= cap, !centralOrder.isEmpty {
                let oldest = centralOrder.removeFirst()
                buffersByCentralID.removeValue(forKey: oldest)
            }
        }
        centralOrder.append(centralID)
        buffersByCentralID[centralID] = combined
        return result(.waiting, accumulated: accumulated)
    }

    private enum Extraction {
        /// `data` is now empty.
        case complete
        /// `data` holds the prefix of one frame and nothing else.
        case waiting
        /// `data` was cleared because a header declared this many bytes.
        case invalidLength(Int)
    }

    /// Moves whole frames from the front of `data` into `frames`. Once at
    /// least one frame was taken, a trailing partial frame is discarded rather
    /// than kept: later offsets would no longer line up with it.
    private static func extractFrames(
        from data: inout Data,
        into frames: inout [Data],
        discarded: inout Int
    ) -> Extraction {
        var tookFrame = false
        while !data.isEmpty {
            guard let required = expectedFrameLength(for: data) else {
                break // Shorter than a header.
            }
            guard required <= MeshFrame.maxEncodedSize else {
                discarded += data.count
                data = Data()
                return .invalidLength(required)
            }
            guard data.count >= required else { break }
            let start = data.startIndex
            frames.append(Data(data[start..<start + required]))
            data = Data(data[(start + required)...])
            tookFrame = true
        }
        if data.isEmpty { return .complete }
        if tookFrame {
            discarded += data.count
            data = Data()
            return .complete
        }
        return .waiting
    }

    /// A mesh frame's total length read from its header, without decoding
    /// anything else: `MeshFrameHeader.encodedSize + payloadLength`, or nil
    /// while `data` is shorter than a header. `data` may be a slice with any
    /// `startIndex`. Stands in for Bitchat's `BinaryProtocol.expectedFrameLength`.
    static func expectedFrameLength(for data: Data) -> Int? {
        guard data.count >= MeshFrameHeader.encodedSize else { return nil }
        let offset = data.startIndex + MeshFrameHeader.Offset.payloadLength
        let payloadLength = Int(data[offset]) << 8 | Int(data[offset + 1])
        return MeshFrameHeader.encodedSize + payloadLength
    }
}
