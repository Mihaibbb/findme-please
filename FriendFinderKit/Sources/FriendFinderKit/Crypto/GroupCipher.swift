import CryptoKit
import Foundation

enum GroupCryptoError: Error, Equatable, Sendable {
    /// Too short to be a sealed box.
    case malformed
    /// Wrong key, wrong additional data, or modified data. Deliberately does not say which.
    case authenticationFailed
}

/// Seals and opens group payloads with ChaChaPoly (docs/WIRE_FORMAT.md §2–§4).
///
/// The sealed form is exactly `ChaChaPoly.SealedBox.combined`:
/// 12-byte random nonce ‖ ciphertext ‖ 16-byte Poly1305 tag.
/// The caller builds the additional authenticated data from the frame header.
struct GroupCipher: Sendable {
    /// Nonce (12) + Poly1305 tag (16).
    static let overhead = 28

    let tag: GroupTag

    private let encryptionKey: SymmetricKey

    /// Derives the group tag and the encryption key once.
    init(key: GroupKey) {
        self.tag = key.tag
        self.encryptionKey = key.encryptionKey
    }

    /// Returns `nonce ‖ ciphertext ‖ tag`, `plaintext.count + 28` bytes, with a fresh random nonce.
    func seal(_ plaintext: Data, authenticating aad: Data) throws -> Data {
        // `Data(...)` rebases slices to a zero start index before they reach CryptoKit.
        let box = try ChaChaPoly.seal(Data(plaintext), using: encryptionKey, authenticating: Data(aad))
        return Data(box.combined)
    }

    /// Opens a sealed box made by `seal`.
    ///
    /// Throws `GroupCryptoError.malformed` when `sealed` is shorter than 28 bytes, and
    /// `GroupCryptoError.authenticationFailed` for every other failure.
    func open(_ sealed: Data, authenticating aad: Data) throws -> Data {
        guard sealed.count >= Self.overhead else { throw GroupCryptoError.malformed }

        let box: ChaChaPoly.SealedBox
        do {
            box = try ChaChaPoly.SealedBox(combined: Data(sealed))
        } catch {
            throw GroupCryptoError.malformed
        }

        do {
            return Data(try ChaChaPoly.open(box, using: encryptionKey, authenticating: Data(aad)))
        } catch {
            throw GroupCryptoError.authenticationFailed
        }
    }
}
