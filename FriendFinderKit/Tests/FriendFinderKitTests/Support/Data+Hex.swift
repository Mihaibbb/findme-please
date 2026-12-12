import Foundation

/// Hex helpers shared by every test suite.
extension Data {
    /// Parses lowercase or uppercase hex; traps on malformed input (test fixtures only).
    init(hex: String) {
        let digits = Array(hex.utf8)
        precondition(digits.count % 2 == 0, "odd hex length")
        var bytes = [UInt8]()
        bytes.reserveCapacity(digits.count / 2)
        var index = 0
        while index < digits.count {
            guard let byte = UInt8(String(decoding: digits[index..<index + 2], as: UTF8.self), radix: 16) else {
                preconditionFailure("bad hex digit")
            }
            bytes.append(byte)
            index += 2
        }
        self.init(bytes)
    }

    var hex: String { map { String(format: "%02x", $0) }.joined() }

    /// The same bytes as a slice whose `startIndex` is not 0.
    var offsetSlice: Data {
        let padded = Data([0xEE, 0xEE, 0xEE]) + self
        return padded[padded.startIndex + 3..<padded.endIndex]
    }
}
