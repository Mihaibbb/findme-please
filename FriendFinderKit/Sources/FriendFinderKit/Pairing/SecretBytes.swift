import Foundation

/// A small secret kept in memory the process allocated itself, overwritten with `memset_s`
/// when wiped or released.
///
/// Swift gives no guarantee about copies: a `Data` or `SymmetricKey` made from these bytes
/// lives in memory this class does not control. This type keeps the long-lived copy in one
/// place that can be erased; short-lived copies are left to the allocator.
final class SecretBytes {
    private var storage: UnsafeMutableRawPointer?
    let count: Int

    init(_ source: Data) {
        count = source.count
        if count > 0 {
            let pointer = UnsafeMutableRawPointer.allocate(byteCount: count, alignment: 1)
            source.withUnsafeBytes { pointer.copyMemory(from: $0.baseAddress!, byteCount: count) }
            storage = pointer
        }
    }

    var isWiped: Bool { storage == nil && count > 0 }

    /// Calls `body` with the bytes, or with an empty buffer once wiped.
    func withBytes<Result>(_ body: (UnsafeRawBufferPointer) throws -> Result) rethrows -> Result {
        guard let storage else { return try body(UnsafeRawBufferPointer(start: nil, count: 0)) }
        return try body(UnsafeRawBufferPointer(start: storage, count: count))
    }

    /// A copy of the bytes, for the moments a `Data` is unavoidable. Empty once wiped.
    var data: Data { withBytes { Data($0) } }

    func wipe() {
        guard let pointer = storage else { return }
        memset_s(pointer, count, 0, count)
        pointer.deallocate()
        storage = nil
    }

    deinit { wipe() }
}
