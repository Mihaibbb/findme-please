import Foundation
import Testing
@testable import FriendFinderKit

struct BLEPeripheralWriteGroupingTests {
    private let a = UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!
    private let b = UUID(uuidString: "00000000-0000-0000-0000-00000000000B")!

    private func write(_ central: UUID, _ offset: Int, _ hex: String?) -> BLEPeripheralWrite {
        BLEPeripheralWrite(centralID: central, offset: offset, value: hex.map { Data(hex: $0) })
    }

    @Test
    func singleWriteBecomesOneChunk() {
        let groups = BLEPeripheralWrite.groupByCentral([write(a, 0, "0102")])

        #expect(groups == [
            BLEPeripheralWrite.Group(centralID: a, chunks: [BLEInboundWriteChunk(offset: 0, data: Data(hex: "0102"))])
        ])
    }

    @Test
    func writesAreGroupedPerCentralInFirstAppearanceOrder() {
        let groups = BLEPeripheralWrite.groupByCentral([
            write(b, 0, "b0"),
            write(a, 0, "a0"),
            write(b, 1, "b1")
        ])

        #expect(groups.map(\.centralID) == [b, a])
        #expect(groups[0].chunks.map(\.offset) == [0, 1])
        #expect(groups[1].chunks.map(\.data) == [Data(hex: "a0")])
    }

    @Test
    func chunksAreSortedByOffsetAndTiesKeepDeliveryOrder() {
        let groups = BLEPeripheralWrite.groupByCentral([
            write(a, 4, "44"),
            write(a, 0, "01"),
            write(a, 0, "02"),
            write(a, 2, "22")
        ])

        #expect(groups.count == 1)
        #expect(groups[0].chunks == [
            BLEInboundWriteChunk(offset: 0, data: Data(hex: "01")),
            BLEInboundWriteChunk(offset: 0, data: Data(hex: "02")),
            BLEInboundWriteChunk(offset: 2, data: Data(hex: "22")),
            BLEInboundWriteChunk(offset: 4, data: Data(hex: "44"))
        ])
    }

    @Test
    func emptyAndMissingValuesAreDropped() {
        let groups = BLEPeripheralWrite.groupByCentral([
            write(a, 0, nil),
            write(a, 0, ""),
            write(b, 0, nil)
        ])

        // The central still gets a group (so the role can check its subscription),
        // with no chunks.
        #expect(groups.map(\.centralID) == [a, b])
        #expect(groups.allSatisfy { $0.chunks.isEmpty })
    }

    @Test
    func noRequestsMeansNoGroups() {
        #expect(BLEPeripheralWrite.groupByCentral([]).isEmpty)
    }
}
