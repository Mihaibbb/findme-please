import Foundation

/// Appends big-endian values to a buffer.
struct ByteWriter {
    private(set) var data = Data()

    init(capacity: Int = 0) {
        data.reserveCapacity(capacity)
    }

    mutating func write(_ value: UInt8) {
        data.append(value)
    }

    mutating func write(_ value: UInt32) {
        for shift in stride(from: 24, through: 0, by: -8) {
            data.append(UInt8(truncatingIfNeeded: value >> UInt32(shift)))
        }
    }

    mutating func write(_ value: Int32) {
        write(UInt32(bitPattern: value))
    }

    mutating func write(_ id: FriendID) {
        data.append(id.bytes)
    }

    mutating func write(_ bytes: Data) {
        data.append(bytes)
    }
}

/// Reads big-endian values from `Data`, safe for slices with a non-zero `startIndex`.
struct ByteReader {
    private let data: Data
    private var position: Data.Index

    init(_ data: Data) {
        self.data = data
        self.position = data.startIndex
    }

    var remaining: Int { data.endIndex - position }

    mutating func readUInt8() throws -> UInt8 {
        guard remaining >= 1 else { throw PacketCodingError.wrongLength }
        defer { position += 1 }
        return data[position]
    }

    mutating func readUInt32() throws -> UInt32 {
        guard remaining >= 4 else { throw PacketCodingError.wrongLength }
        var value: UInt32 = 0
        for _ in 0..<4 {
            value = (value << 8) | UInt32(data[position])
            position += 1
        }
        return value
    }

    mutating func readInt32() throws -> Int32 {
        Int32(bitPattern: try readUInt32())
    }

    mutating func readFriendID() throws -> FriendID {
        let bytes = try readBytes(FriendID.byteCount)
        guard let id = FriendID(bytes: bytes) else { throw PacketCodingError.wrongLength }
        return id
    }

    /// Returns a copy that starts at index 0.
    mutating func readBytes(_ count: Int) throws -> Data {
        guard count >= 0, remaining >= count else { throw PacketCodingError.wrongLength }
        defer { position += count }
        return Data(data[position..<position + count])
    }
}
