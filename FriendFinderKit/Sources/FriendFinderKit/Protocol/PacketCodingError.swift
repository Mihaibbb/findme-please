import Foundation

/// Why a plaintext packet could not be encoded or decoded.
enum PacketCodingError: Error, Equatable, Sendable {
    case wrongLength
    case unsupportedVersion
    /// A field is out of range, inconsistent with the data, or not valid UTF-8.
    case invalidField
}
