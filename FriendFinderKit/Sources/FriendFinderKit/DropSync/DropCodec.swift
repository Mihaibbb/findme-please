import CryptoKit
import Foundation

// Wire layouts of Drop Sync (WIRE_FORMAT §14). All integers big-endian.
//
// Drop (frame type 0x31), 105...145 bytes:
//
//     offset 0,  1 byte : version = 1
//     offset 1,  8 bytes: drop ID (random)
//     offset 9,  8 bytes: sentAt, ms since the Unix epoch (mesh time: the signing phone's clock plus its offset)
//     offset 17, 8 bytes: fireAt, ms since the Unix epoch (mesh time: the signing phone's clock plus its offset)
//     offset 25, 2 bytes: duration in ms, 1000...30000
//     offset 27, 3 bytes: red, green, blue
//     offset 30, 1 byte : effect (DropEffect)
//     offset 31, 1 byte : signer: 0 organizer key, 1 DJ key from a pass
//     offset 32, 8 bytes: key ID: the first 8 bytes of the DJ public key; zero for the organizer
//     offset 40, 1 byte : messageLength, 0...40
//     offset 41, n bytes: message, UTF-8
//     then 64 bytes     : Ed25519 signature over "friendfinder/v1/drop" + bytes 0..<41+n
//
// DJ pass (frame type 0x32), 106...130 bytes, signed by the organizer:
//
//     offset 0,  1 byte  : version = 1
//     offset 1,  32 bytes: DJ Ed25519 public key
//     offset 33, 4 bytes : validFrom, seconds since the Unix epoch
//     offset 37, 4 bytes : validUntil, seconds since the Unix epoch
//     offset 41, 1 byte  : nameLength, 0...24
//     offset 42, n bytes : artist name, UTF-8
//     then 64 bytes      : Ed25519 signature over "friendfinder/v1/drop-pass" + bytes 0..<42+n
//
// DJ code (text given by the organizer to the DJ): "ffdj1:" followed by unpadded base64url of
// the 32-byte DJ private key seed and the signed pass.

/// A decoded drop whose signature has not been checked yet.
struct DropEnvelope: Sendable, Equatable {
    enum Signer: UInt8, Sendable {
        case organizer = 0
        case pass = 1
    }

    let id: UInt64
    let sentAtMillis: UInt64
    let fireAtMillis: UInt64
    let durationMillis: UInt16
    let color: DropColor
    let effect: DropEffect
    let signer: Signer
    let keyID: UInt64
    let message: String
    /// Version through message: what the signature covers after the domain.
    let body: Data
    let signature: Data
    /// The whole drop as received, zero-based.
    let rawValue: Data

    var fireAt: Date { Date(timeIntervalSince1970: Double(fireAtMillis) / 1000) }
    var sentAt: Date { Date(timeIntervalSince1970: Double(sentAtMillis) / 1000) }
    var duration: TimeInterval { Double(durationMillis) / 1000 }
    var endsAt: Date { fireAt.addingTimeInterval(duration) }

    func drop(signer: DropSigner) -> Drop {
        Drop(
            id: id,
            sentAt: sentAt,
            fireAt: fireAt,
            duration: duration,
            color: color,
            effect: effect,
            message: message,
            signer: signer
        )
    }
}

/// A decoded DJ pass whose organizer signature verified.
struct DropPass: Sendable, Equatable {
    let publicKey: Data
    let validFromSeconds: UInt32
    let validUntilSeconds: UInt32
    let artistName: String
    let rawValue: Data

    var validFrom: Date { Date(timeIntervalSince1970: TimeInterval(validFromSeconds)) }
    var validUntil: Date { Date(timeIntervalSince1970: TimeInterval(validUntilSeconds)) }
    /// The first 8 bytes of the DJ public key, as carried in a drop.
    var keyID: UInt64 { DropCodec.keyID(of: publicKey) }

    /// Whether a drop firing at `date` is covered: from `validFrom` (minus the usual 120 s of
    /// clock tolerance) up to `validUntil`.
    func covers(_ date: Date) -> Bool {
        date >= validFrom.addingTimeInterval(-DropCodec.clockTolerance) && date <= validUntil
    }

    func verifies(_ envelope: DropEnvelope) -> Bool {
        guard envelope.signer == .pass, envelope.keyID == keyID,
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKey) else { return false }
        return key.isValidSignature(envelope.signature, for: DropCodec.dropDomain + envelope.body)
    }
}

/// Encodes and decodes drops, passes and DJ codes. Pure; no state.
enum DropCodec {
    static let version: UInt8 = 1
    static let dropDomain = Data("friendfinder/v1/drop".utf8)
    static let passDomain = Data("friendfinder/v1/drop-pass".utf8)
    static let codePrefix = "ffdj1:"
    static let signatureSize = 64
    static let publicKeySize = 32
    static let clockTolerance: TimeInterval = 120

    static let dropHeaderSize = 41
    static let minDropSize = dropHeaderSize + signatureSize
    static let maxDropSize = minDropSize + DropRules.maxMessageBytes
    static let passHeaderSize = 42
    static let minPassSize = passHeaderSize + signatureSize
    static let maxPassSize = minPassSize + DropRules.maxArtistNameBytes

    static let durationMillisRange: ClosedRange<UInt16> = 1000...30000

    // MARK: - Drop

    /// The signed bytes of a drop.
    /// - Throws: `DropError.invalidDuration`, `.messageTooLong`, or a CryptoKit signing error.
    static func makeDrop(
        id: UInt64,
        sentAtMillis: UInt64,
        fireAtMillis: UInt64,
        duration: TimeInterval,
        color: DropColor,
        effect: DropEffect,
        message: String,
        signer: DropEnvelope.Signer,
        keyID: UInt64,
        sign: (Data) throws -> Data
    ) throws -> Data {
        guard duration.isFinite else { throw DropError.invalidDuration }
        let millis = (duration * 1000).rounded()
        guard millis >= Double(durationMillisRange.lowerBound), millis <= Double(durationMillisRange.upperBound) else {
            throw DropError.invalidDuration
        }
        let text = Data(cleanedText(message).utf8)
        guard text.count <= DropRules.maxMessageBytes else { throw DropError.messageTooLong }

        var writer = ByteWriter(capacity: maxDropSize)
        writer.write(version)
        writer.write(id.bigEndianBytes)
        writer.write(sentAtMillis.bigEndianBytes)
        writer.write(fireAtMillis.bigEndianBytes)
        let durationValue = UInt16(millis)
        writer.write(UInt8(truncatingIfNeeded: durationValue >> 8))
        writer.write(UInt8(truncatingIfNeeded: durationValue))
        writer.write(color.red)
        writer.write(color.green)
        writer.write(color.blue)
        writer.write(effect.rawValue)
        writer.write(signer.rawValue)
        writer.write(keyID.bigEndianBytes)
        writer.write(UInt8(text.count))
        writer.write(text)
        let body = writer.data
        let signature = try sign(dropDomain + body)
        return body + signature
    }

    /// Decodes a drop without checking its signature. `nil` on any defect. Safe for slices with
    /// a non-zero `startIndex` and for hostile input.
    static func decodeDrop(_ data: Data) -> DropEnvelope? {
        guard data.count >= minDropSize, data.count <= maxDropSize else { return nil }
        let bytes = Data(data) // zero-based from here on
        guard bytes[0] == version else { return nil }

        let id = uint64(bytes, at: 1)
        let sentAt = uint64(bytes, at: 9)
        let fireAt = uint64(bytes, at: 17)
        let duration = UInt16(bytes[25]) << 8 | UInt16(bytes[26])
        guard durationMillisRange.contains(duration),
              let effect = DropEffect(rawValue: bytes[30]),
              let signer = DropEnvelope.Signer(rawValue: bytes[31]) else { return nil }
        let keyID = uint64(bytes, at: 32)
        if signer == .organizer, keyID != 0 { return nil }

        let messageLength = Int(bytes[40])
        guard messageLength <= DropRules.maxMessageBytes,
              bytes.count == dropHeaderSize + messageLength + signatureSize else { return nil }
        let bodyEnd = dropHeaderSize + messageLength
        guard let message = String(data: bytes[dropHeaderSize..<bodyEnd], encoding: .utf8) else { return nil }

        return DropEnvelope(
            id: id,
            sentAtMillis: sentAt,
            fireAtMillis: fireAt,
            durationMillis: duration,
            color: DropColor(red: bytes[27], green: bytes[28], blue: bytes[29]),
            effect: effect,
            signer: signer,
            keyID: keyID,
            message: cleanedText(message),
            body: Data(bytes[0..<bodyEnd]),
            signature: Data(bytes[bodyEnd..<bytes.count]),
            rawValue: bytes
        )
    }

    /// Whether an organizer-signed drop verifies against `key`.
    static func verifiesOrganizerDrop(_ envelope: DropEnvelope, key: OrganizerPublicKey) -> Bool {
        envelope.signer == .organizer && key.verifies(envelope.signature, for: dropDomain + envelope.body)
    }

    // MARK: - Pass

    /// The organizer-signed bytes of a pass for `publicKey`.
    /// - Throws: `DropError.invalidPass`, or a CryptoKit signing error.
    static func makePass(
        publicKey: Data,
        validFrom: Date,
        validUntil: Date,
        artistName: String,
        credentials: OrganizerCredentials
    ) throws -> Data {
        let name = Data(cleanedText(artistName).utf8)
        guard publicKey.count == publicKeySize, name.count <= DropRules.maxArtistNameBytes else {
            throw DropError.invalidPass
        }
        let from = validFrom.timeIntervalSince1970.rounded(.down)
        let until = validUntil.timeIntervalSince1970.rounded(.down)
        guard from.isFinite, until.isFinite, from >= 0, until <= Double(UInt32.max), until > from else {
            throw DropError.invalidPass
        }
        var writer = ByteWriter(capacity: maxPassSize)
        writer.write(version)
        writer.write(publicKey)
        writer.write(UInt32(from))
        writer.write(UInt32(until))
        writer.write(UInt8(name.count))
        writer.write(name)
        let body = writer.data
        let signature = try credentials.sign(passDomain + body)
        return body + signature
    }

    /// Decodes a pass and checks the organizer's signature. `nil` on any defect.
    static func decodePass(_ data: Data, key: OrganizerPublicKey) -> DropPass? {
        guard data.count >= minPassSize, data.count <= maxPassSize else { return nil }
        let bytes = Data(data)
        guard bytes[0] == version else { return nil }
        let publicKey = Data(bytes[1..<33])
        let validFrom = bytes[33..<37].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        let validUntil = bytes[37..<41].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        guard validUntil > validFrom,
              TimeInterval(validUntil - validFrom) <= DropRules.passValidityRange.upperBound else { return nil }
        let nameLength = Int(bytes[41])
        guard nameLength <= DropRules.maxArtistNameBytes,
              bytes.count == passHeaderSize + nameLength + signatureSize else { return nil }
        let bodyEnd = passHeaderSize + nameLength
        guard let name = String(data: bytes[passHeaderSize..<bodyEnd], encoding: .utf8),
              (try? Curve25519.Signing.PublicKey(rawRepresentation: publicKey)) != nil else { return nil }
        let signature = Data(bytes[bodyEnd..<bytes.count])
        guard key.verifies(signature, for: passDomain + bytes[0..<bodyEnd]) else { return nil }
        return DropPass(
            publicKey: publicKey,
            validFromSeconds: validFrom,
            validUntilSeconds: validUntil,
            artistName: cleanedText(name),
            rawValue: bytes
        )
    }

    // MARK: - DJ code

    /// `ffdj1:` + base64url(seed ‖ pass).
    static func makeCode(seed: Data, pass: Data) -> String {
        codePrefix + base64URL(seed + pass)
    }

    /// The private key and verified pass of a DJ code; `nil` when it does not parse, the pass
    /// does not verify, or the key does not match the pass.
    static func decodeCode(_ code: String, key: OrganizerPublicKey) -> (key: Curve25519.Signing.PrivateKey, pass: DropPass)? {
        let text = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasPrefix(codePrefix),
              let data = data(base64URL: String(text.dropFirst(codePrefix.count))),
              data.count > publicKeySize else { return nil }
        let seed = Data(data.prefix(publicKeySize))
        guard let privateKey = try? Curve25519.Signing.PrivateKey(rawRepresentation: seed),
              let pass = decodePass(Data(data.dropFirst(publicKeySize)), key: key),
              privateKey.publicKey.rawRepresentation == pass.publicKey else { return nil }
        return (key: privateKey, pass: pass)
    }

    // MARK: - Helpers

    static func keyID(of publicKey: Data) -> UInt64 {
        publicKey.prefix(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
    }

    /// Control characters, line and paragraph separators and bidirectional marks removed,
    /// white space trimmed at both ends. Idempotent.
    static func cleanedText(_ text: String) -> String {
        var kept = String.UnicodeScalarView()
        for scalar in text.unicodeScalars where !isDropped(scalar) { kept.append(scalar) }
        return String(kept).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isDropped(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control, .lineSeparator, .paragraphSeparator:
            return true
        default:
            break
        }
        switch scalar.value {
        case 0x061C, 0x200E, 0x200F, 0x202A...0x202E, 0x2066...0x2069:
            return true // bidirectional marks and overrides
        default:
            return false
        }
    }

    private static func uint64(_ bytes: Data, at offset: Int) -> UInt64 {
        bytes[offset..<offset + 8].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func data(base64URL text: String) -> Data? {
        var base64 = text
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder == 1 { return nil }
        if remainder > 0 { base64 += String(repeating: "=", count: 4 - remainder) }
        return Data(base64Encoded: base64)
    }
}
