import CryptoKit
import Foundation

/// One phone's contribution to a pairing, as it enters the transcript.
struct PairingSide: Equatable, Sendable {
    var publicKey: Data
    var nonce: Data
    /// The display name, UTF-8, as sent in the hello.
    var name: Data
}

/// The hashes and keys of pairing (docs/WIRE_FORMAT.md section 16). Pure functions, CryptoKit only.
///
/// Every label starts with `friendfinder/v1/pairing` and carries its own suffix, so a value made
/// for one purpose can never be valid for another.
enum PairingCrypto {
    private static let domain = "friendfinder/v1/pairing"
    static let codeDigits = 4

    private static func label(_ suffix: String) -> Data { Data((domain + suffix).utf8) }

    /// `SHA256("friendfinder/v1/pairing/commit" ‖ role ‖ publicKey ‖ nonce ‖ nameLength ‖ name)`.
    /// Sent in the hello, before the key and nonce are revealed: it fixes them without showing them.
    static func commitment(role: PairingRole, side: PairingSide) -> Data {
        var hash = SHA256()
        hash.update(data: label("/commit"))
        hash.update(data: [role.wireByte])
        hash.update(data: encode(side))
        return Data(hash.finalize())
    }

    /// First 8 bytes of `SHA256("…/session" ‖ inviterCommitment ‖ joinerCommitment)`. Names the
    /// exchange in every later packet, so packets of another exchange are told apart at once.
    static func sessionID(inviterCommitment: Data, joinerCommitment: Data) -> Data {
        var hash = SHA256()
        hash.update(data: label("/session"))
        hash.update(data: inviterCommitment)
        hash.update(data: joinerCommitment)
        return Data(hash.finalize().prefix(PairingPacket.sessionSize))
    }

    /// `SHA256("…/transcript" ‖ version ‖ inviter side ‖ joiner side)`: both public keys, both
    /// nonces and both names, in role order, so both phones compute the same bytes.
    static func transcript(inviter: PairingSide, joiner: PairingSide) -> Data {
        var hash = SHA256()
        hash.update(data: label("/transcript"))
        hash.update(data: [PairingPacket.version])
        hash.update(data: encode(inviter))
        hash.update(data: encode(joiner))
        return Data(hash.finalize())
    }

    /// The four digits both people compare: the first 4 bytes of `SHA256("…/code" ‖ transcript)`
    /// as a big-endian integer, modulo 10 000, zero-padded.
    static func code(transcript: Data) -> String {
        var hash = SHA256()
        hash.update(data: label("/code"))
        hash.update(data: transcript)
        let bytes = Array(hash.finalize().prefix(4))
        let value = bytes.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        let digits = String(value % 10_000)
        return String(repeating: "0", count: codeDigits - digits.count) + digits
    }

    /// Keys derived from the X25519 secret. `salt = inviterNonce ‖ joinerNonce`;
    /// `info = label ‖ transcript`.
    struct Keys {
        let confirm: SecretBytes
        let invite: SecretBytes
    }

    /// `nil` when the secret is all zero (a low-order public key): nobody should use that.
    static func deriveKeys(
        secret: SharedSecret, inviterNonce: Data, joinerNonce: Data, transcript: Data
    ) -> Keys? {
        let isZero = secret.withUnsafeBytes { $0.allSatisfy { $0 == 0 } }
        guard !isZero else { return nil }
        func derive(_ suffix: String) -> SecretBytes {
            let key = secret.hkdfDerivedSymmetricKey(
                using: SHA256.self,
                salt: inviterNonce + joinerNonce,
                sharedInfo: label(suffix) + transcript,
                outputByteCount: 32
            )
            return SecretBytes(key.withUnsafeBytes { Data($0) })
        }
        return Keys(confirm: derive("/confirm-key"), invite: derive("/invite-key"))
    }

    // MARK: Authentication codes

    enum MacPurpose: String {
        case confirm, ack, cancel
    }

    /// `HMAC-SHA256(confirmKey, "…/<purpose>" ‖ role ‖ extra ‖ transcript)`. The role keeps a
    /// phone from replaying the other's message back at it.
    static func mac(
        key: SecretBytes, purpose: MacPurpose, role: PairingRole, extra: Data = Data(), transcript: Data
    ) -> Data {
        key.withBytes { bytes in
            var hmac = HMAC<SHA256>(key: SymmetricKey(data: bytes))
            hmac.update(data: macInput(purpose: purpose, role: role, extra: extra, transcript: transcript))
            return Data(hmac.finalize())
        }
    }

    /// Constant-time check.
    static func isValidMac(
        _ candidate: Data, key: SecretBytes, purpose: MacPurpose, role: PairingRole,
        extra: Data = Data(), transcript: Data
    ) -> Bool {
        key.withBytes { bytes in
            HMAC<SHA256>.isValidAuthenticationCode(
                candidate,
                authenticating: macInput(purpose: purpose, role: role, extra: extra, transcript: transcript),
                using: SymmetricKey(data: bytes)
            )
        }
    }

    private static func macInput(purpose: MacPurpose, role: PairingRole, extra: Data, transcript: Data) -> Data {
        label("/" + purpose.rawValue) + [role.wireByte] + extra + transcript
    }

    // MARK: Invite

    /// The authenticated header of an invite packet: `version ‖ kind 4 ‖ role 1 ‖ session ‖ transcript`.
    static func inviteAuthenticatedData(session: Data, transcript: Data) -> Data {
        Data([PairingPacket.version, 4, PairingRole.inviter.wireByte]) + session + transcript
    }

    /// ChaChaPoly, key from `deriveKeys`, nonce from `nonce`, bound to the packet header and the
    /// transcript. Returns `nonce ‖ ciphertext ‖ tag`.
    static func sealInvite(text: Data, key: SecretBytes, nonce: Data, session: Data, transcript: Data) -> Data? {
        key.withBytes { bytes in
            guard let nonce = try? ChaChaPoly.Nonce(data: nonce),
                  let box = try? ChaChaPoly.seal(
                    text, using: SymmetricKey(data: bytes), nonce: nonce,
                    authenticating: inviteAuthenticatedData(session: session, transcript: transcript))
            else { return nil }
            return box.combined
        }
    }

    /// The invite text, or `nil` when the box is not authentic for this key, header and transcript.
    static func openInvite(sealed: Data, key: SecretBytes, session: Data, transcript: Data) -> Data? {
        key.withBytes { bytes in
            guard let box = try? ChaChaPoly.SealedBox(combined: sealed),
                  let text = try? ChaChaPoly.open(
                    box, using: SymmetricKey(data: bytes),
                    authenticating: inviteAuthenticatedData(session: session, transcript: transcript))
            else { return nil }
            return text
        }
    }

    // MARK: Helpers

    private static func encode(_ side: PairingSide) -> Data {
        side.publicKey + side.nonce + [UInt8(truncatingIfNeeded: side.name.count)] + side.name
    }
}
