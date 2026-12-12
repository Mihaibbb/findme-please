import Foundation

/// One decoded, signature-checked part of an announcement.
///
/// Wire layout (all integers big-endian):
///
///     offset 0,  1 byte : version = 1
///     offset 1,  8 bytes: announcement ID (the same in every part)
///     offset 9,  4 bytes: issuedAt, seconds since the Unix epoch
///     offset 13, 2 bytes: validMinutes, 1...1440
///     offset 15, 1 byte : kind (AnnouncementKind)
///     offset 16, 1 byte : high nibble = part index (0-based), low nibble = part count (1...4)
///     offset 17, 1 byte : textLength, 0...76
///     offset 18, textLength bytes: this part's slice of the UTF-8 text
///     then 64 bytes: Ed25519 signature over "friendfinder/v1/announcement" + bytes 0..<18+textLength
struct AnnouncementPart: Sendable, Equatable {
    let id: UInt64
    /// Seconds since the Unix epoch.
    let issuedAtSeconds: UInt32
    /// 1...1440.
    let validMinutes: UInt16
    let kind: AnnouncementKind
    /// 0..<partCount.
    let partIndex: Int
    /// 1...4.
    let partCount: Int
    /// This part's slice of the UTF-8 text, zero-based indices.
    let textSlice: Data
    /// The whole part as received, signature included, zero-based indices.
    let rawValue: Data

    var issuedAt: Date { Date(timeIntervalSince1970: TimeInterval(issuedAtSeconds)) }

    var expiresAt: Date { issuedAt.addingTimeInterval(TimeInterval(validMinutes) * 60) }

    /// The bytes the signature covers after the domain prefix: header and text slice.
    var signedBody: Data { rawValue.prefix(AnnouncementCodec.headerSize + textSlice.count) }

    /// Whether `other` carries the same announcement-wide header fields.
    func sharesHeader(with other: AnnouncementPart) -> Bool {
        id == other.id
            && issuedAtSeconds == other.issuedAtSeconds
            && validMinutes == other.validMinutes
            && kind == other.kind
            && partCount == other.partCount
    }
}

/// Encodes and decodes signed announcement parts. Pure; no state.
enum AnnouncementCodec {
    static let version: UInt8 = 1
    /// Version through textLength.
    static let headerSize = 18
    static let signatureSize = 64
    /// Most text bytes in one part.
    static let maxSliceBytes = 76
    static let maxParts = 4
    /// Most UTF-8 bytes of a whole announcement's text.
    static let maxTextBytes = maxSliceBytes * maxParts
    static let minPartSize = headerSize + signatureSize
    static let maxPartSize = 158
    static let validMinutesRange: ClosedRange<Int> = 1...1440
    /// Prepended to header and slice to form the signed message.
    static let signatureDomain = Data("friendfinder/v1/announcement".utf8)

    // MARK: - Encoding

    /// Signs `text` as 1 to 4 parts.
    ///
    /// The text is trimmed of surrounding whitespace and newlines. It is cut between
    /// `Character`s into slices of at most 76 bytes, as few as possible; only a single
    /// `Character` longer than 76 bytes is cut between its Unicode scalars, so every slice
    /// is still valid UTF-8.
    ///
    /// - Throws: `AnnouncementError.emptyText`, `.textTooLong` (over 304 bytes or more than
    ///   4 parts after cutting), `.invalidDuration` (validMinutes outside 1...1440 or
    ///   `issuedAt` outside the 32-bit seconds range), or a CryptoKit signing error.
    static func makeParts(
        id: UInt64,
        kind: AnnouncementKind,
        text: String,
        issuedAt: Date,
        validMinutes: Int,
        credentials: OrganizerCredentials
    ) throws -> [Data] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw AnnouncementError.emptyText }
        guard trimmed.utf8.count <= maxTextBytes else { throw AnnouncementError.textTooLong }
        guard validMinutesRange.contains(validMinutes) else { throw AnnouncementError.invalidDuration }
        let seconds = issuedAt.timeIntervalSince1970.rounded(.down)
        guard seconds.isFinite, seconds >= 0, seconds <= Double(UInt32.max) else {
            throw AnnouncementError.invalidDuration
        }

        let slices = cut(trimmed)
        guard slices.count <= maxParts else { throw AnnouncementError.textTooLong }

        var parts: [Data] = []
        parts.reserveCapacity(slices.count)
        for (index, slice) in slices.enumerated() {
            var writer = ByteWriter(capacity: maxPartSize)
            writer.write(version)
            writer.write(id.bigEndianBytes)
            writer.write(UInt32(seconds))
            writer.write(UInt8(truncatingIfNeeded: validMinutes >> 8))
            writer.write(UInt8(truncatingIfNeeded: validMinutes))
            writer.write(kind.rawValue)
            writer.write(UInt8(index << 4 | slices.count))
            writer.write(UInt8(slice.count))
            writer.write(slice)
            let body = writer.data
            let signature = try credentials.sign(signatureDomain + body)
            parts.append(body + signature)
        }
        return parts
    }

    /// Greedy cut into slices of at most `maxSliceBytes`, between `Character`s.
    /// Greedy packing gives the fewest slices for a sequence cut only at allowed points.
    static func cut(_ text: String) -> [Data] {
        var slices: [Data] = []
        var current = Data()
        func append(_ piece: Data) {
            if current.count + piece.count > maxSliceBytes {
                slices.append(current)
                current = Data()
            }
            current.append(piece)
        }
        for character in text {
            let bytes = Data(String(character).utf8)
            if bytes.count <= maxSliceBytes {
                append(bytes)
            } else {
                for scalar in character.unicodeScalars {
                    append(Data(String(scalar).utf8))
                }
            }
        }
        if !current.isEmpty {
            slices.append(current)
        }
        return slices
    }

    // MARK: - Decoding

    /// Decodes one part and checks its signature with `key`.
    ///
    /// Every length and range is checked before anything is read; `nil` on any defect or a
    /// bad signature. Safe for slices with a non-zero `startIndex` and for hostile input.
    /// Whether the joined text is valid UTF-8 is checked once all parts are present
    /// (`AnnouncementStore`).
    static func decodePart(_ data: Data, key: OrganizerPublicKey) -> AnnouncementPart? {
        guard data.count >= minPartSize, data.count <= maxPartSize else { return nil }
        let bytes = Data(data) // zero-based from here on
        guard bytes[0] == version else { return nil }

        let id = bytes[1..<9].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        let issuedAt = bytes[9..<13].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        let validMinutes = UInt16(bytes[13]) << 8 | UInt16(bytes[14])
        guard validMinutesRange.contains(Int(validMinutes)),
              let kind = AnnouncementKind(rawValue: bytes[15]) else { return nil }

        let partIndex = Int(bytes[16] >> 4)
        let partCount = Int(bytes[16] & 0x0F)
        guard (1...maxParts).contains(partCount), partIndex < partCount else { return nil }

        let textLength = Int(bytes[17])
        guard textLength <= maxSliceBytes,
              bytes.count == headerSize + textLength + signatureSize else { return nil }

        let bodyEnd = headerSize + textLength
        let body = bytes[0..<bodyEnd]
        let signature = bytes[bodyEnd..<bytes.count]
        guard key.verifies(Data(signature), for: signatureDomain + body) else { return nil }

        return AnnouncementPart(
            id: id,
            issuedAtSeconds: issuedAt,
            validMinutes: validMinutes,
            kind: kind,
            partIndex: partIndex,
            partCount: partCount,
            textSlice: Data(bytes[headerSize..<bodyEnd]),
            rawValue: bytes
        )
    }
}
