import Foundation
import Testing
@testable import FriendFinderKit

@Suite struct CrowdGridTests {
    private let dLat = CrowdCell.sizeMeters / 111_320

    /// `meters` north of `coordinate`, in grid meters.
    private func north(_ coordinate: Coordinate, _ meters: Double) -> Coordinate {
        Coordinate(latitude: coordinate.latitude + meters / 111_320, longitude: coordinate.longitude)
    }

    private func contains(_ cell: CrowdCell, _ point: Coordinate) -> Bool {
        let corners = cell.corners
        return point.latitude >= corners[0].latitude && point.latitude < corners[2].latitude
            && point.longitude >= corners[0].longitude && point.longitude < corners[2].longitude
    }

    @Test(arguments: [
        Coordinate(latitude: 44.4268, longitude: 26.1025),
        Coordinate(latitude: -33.8688, longitude: 151.2093),
        Coordinate(latitude: 40.7128, longitude: -74.0060),
        Coordinate(latitude: -22.9068, longitude: -43.1729),
        Coordinate(latitude: 0.00001, longitude: -0.00001),
        Coordinate(latitude: 0, longitude: 0),
        Coordinate(latitude: 64.1466, longitude: -21.9426),
        Coordinate(latitude: 78.2232, longitude: 15.6267)
    ])
    func containingCellBoundsContainThePoint(_ point: Coordinate) {
        let cell = CrowdCell.containing(point)
        #expect(contains(cell, point))
        let corners = cell.corners
        #expect(corners.count == 4)
        // South-west, south-east, north-east, north-west.
        #expect(corners[0].latitude == corners[1].latitude)
        #expect(corners[2].latitude == corners[3].latitude)
        #expect(corners[0].longitude == corners[3].longitude)
        #expect(corners[1].longitude == corners[2].longitude)
        #expect(corners[0].latitude < corners[2].latitude)
        #expect(corners[0].longitude < corners[1].longitude)
        #expect(CrowdCell.containing(cell.center) == cell)
    }

    @Test func gridDefinitionIsExact() {
        let point = Coordinate(latitude: 44.4268, longitude: 26.1025)
        let row = Int(floor(point.latitude / dLat))
        let centre = (Double(row) + 0.5) * dLat
        let dLon = dLat / max(0.01, cos(centre * .pi / 180))
        let col = Int(floor(point.longitude / dLon))
        #expect(CrowdCell.containing(point) == CrowdCell(row: row, col: col))
        #expect(CrowdCell.containing(point).id == "\(row):\(col)")
    }

    @Test func pointsFortyNineMetersApartCanShareACell() {
        // Just inside the southern edge of a row.
        let cell = CrowdCell.containing(Coordinate(latitude: 44.4268, longitude: 26.1025))
        let south = Coordinate(latitude: cell.corners[0].latitude + 1e-9, longitude: cell.center.longitude)
        #expect(CrowdCell.containing(south) == cell)
        #expect(CrowdCell.containing(north(south, 49)) == cell)
        // East-west, from just inside the western edge.
        let west = Coordinate(latitude: cell.center.latitude, longitude: cell.corners[0].longitude + 1e-9)
        let eastDegrees = 49 / CrowdCell.sizeMeters * (cell.corners[1].longitude - cell.corners[0].longitude)
        #expect(CrowdCell.containing(west) == cell)
        #expect(CrowdCell.containing(Coordinate(latitude: west.latitude, longitude: west.longitude + eastDegrees)) == cell)
    }

    @Test(arguments: [0.0, 0.3, 0.77, 0.999])
    func pointsFiftyOneMetersApartNorthSouthAreInDifferentRows(_ fraction: Double) {
        for base in [Coordinate(latitude: 44.4268, longitude: 26.1025), Coordinate(latitude: -33.8688, longitude: 151.2093)] {
            let cell = CrowdCell.containing(base)
            let start = Coordinate(latitude: cell.corners[0].latitude + fraction * dLat, longitude: base.longitude)
            let a = CrowdCell.containing(start)
            let b = CrowdCell.containing(north(start, 51))
            #expect(a.row != b.row)
        }
    }

    @Test(arguments: [0.0, 44.4, 60.0, -33.0])
    func cellWidthEastWestIsFiftyMetersWithinTwoPercent(_ latitude: Double) {
        let cell = CrowdCell.containing(Coordinate(latitude: latitude, longitude: 12.345))
        let corners = cell.corners
        let middle = cell.center.latitude
        let width = Geo.distanceMeters(
            from: Coordinate(latitude: middle, longitude: corners[0].longitude),
            to: Coordinate(latitude: middle, longitude: corners[1].longitude)
        )
        let height = Geo.distanceMeters(from: corners[0], to: corners[3])
        #expect(abs(width - 50) / 50 < 0.02)
        #expect(abs(height - 50) / 50 < 0.02)
    }

    @Test func negativeLatitudesAndLongitudes() {
        let point = Coordinate(latitude: -0.0001, longitude: -0.0001)
        let cell = CrowdCell.containing(point)
        #expect(cell.row == -1)
        #expect(cell.col == -1)
        #expect(contains(cell, point))
        let southWest = CrowdCell.containing(Coordinate(latitude: -54.8019, longitude: -68.3030))
        #expect(southWest.row < 0 && southWest.col < 0)
        #expect(contains(southWest, Coordinate(latitude: -54.8019, longitude: -68.3030)))
        #expect(CrowdCell(id: southWest.id) == southWest)
        #expect(southWest.id.hasPrefix("-"))
    }

    @Test func idRoundTrips() {
        let points = [
            Coordinate(latitude: 44.4268, longitude: 26.1025),
            Coordinate(latitude: -89.9999, longitude: -179.9999),
            Coordinate(latitude: 90, longitude: 180),
            Coordinate(latitude: 0, longitude: 0)
        ]
        for point in points {
            let cell = CrowdCell.containing(point)
            #expect(CrowdCell(id: cell.id) == cell)
            #expect(cell.id.range(of: #"^-?[0-9]{1,7}:-?[0-9]{1,8}$"#, options: .regularExpression) != nil)
        }
        #expect(CrowdCell(id: "-1234567:-12345678") == CrowdCell(row: -1_234_567, col: -12_345_678))
        #expect(CrowdCell(id: "0:0") == CrowdCell(row: 0, col: 0))
    }

    @Test(arguments: [
        "", "1", "1:", ":1", "1:2:3", "a:1", "1:b", "12345678:1", "1:123456789",
        "+1:2", " 1:2", "1:2 ", "--1:2", "1.5:2", "-:1", "1:-", "1;2", "١:٢", "0x1:2"
    ])
    func malformedIDsAreRejected(_ id: String) {
        #expect(CrowdCell(id: id) == nil)
    }

    @Test func polesAndTheDateLineDoNotTrap() {
        let points = [
            Coordinate(latitude: 90, longitude: 0),
            Coordinate(latitude: -90, longitude: 0),
            Coordinate(latitude: 90, longitude: 180),
            Coordinate(latitude: -90, longitude: -180),
            Coordinate(latitude: 89.99999, longitude: 179.99999),
            Coordinate(latitude: 0, longitude: 180),
            Coordinate(latitude: 0, longitude: -180),
            Coordinate(latitude: 120, longitude: 540),
            Coordinate(latitude: -1e300, longitude: -1e300),
            Coordinate(latitude: .nan, longitude: .infinity),
            Coordinate(latitude: -.infinity, longitude: .nan)
        ]
        for point in points {
            let cell = CrowdCell.containing(point)
            #expect(cell.center.latitude.isFinite && cell.center.longitude.isFinite)
            #expect(cell.corners.allSatisfy { $0.latitude.isFinite && $0.longitude.isFinite })
            #expect(CrowdCell(id: cell.id) == cell)
        }
        // Either side of the date line are different cells.
        let east = CrowdCell.containing(Coordinate(latitude: 10, longitude: 179.9999))
        let west = CrowdCell.containing(Coordinate(latitude: 10, longitude: -179.9999))
        #expect(east != west)
        #expect(east.col > 0 && west.col < 0)
        // Near the poles the cosine is clamped, so cells stay finite and wide.
        let polar = CrowdCell.containing(Coordinate(latitude: 89.9999, longitude: 10))
        let width = polar.corners[1].longitude - polar.corners[0].longitude
        #expect(abs(width - dLat / 0.01) < 1e-9)
    }
}

@Suite struct CrowdLevelTests {
    @Test func levelsAtEachThreshold() {
        #expect(CrowdLevel.level(count: 10, share: 1) == .packed)
        #expect(CrowdLevel.level(count: 10, share: CrowdLevel.packedShare) == .packed)
        #expect(CrowdLevel.level(count: 10, share: CrowdLevel.packedShare.nextDown) == .busy)
        #expect(CrowdLevel.level(count: 10, share: CrowdLevel.busyShare) == .busy)
        #expect(CrowdLevel.level(count: 10, share: CrowdLevel.busyShare.nextDown) == .moderate)
        #expect(CrowdLevel.level(count: 10, share: CrowdLevel.moderateShare) == .moderate)
        #expect(CrowdLevel.level(count: 10, share: CrowdLevel.moderateShare.nextDown) == .quiet)
        #expect(CrowdLevel.level(count: 10, share: 0) == .quiet)
        #expect(CrowdLevel.packedShare == 0.25)
        #expect(CrowdLevel.busyShare == 0.12)
        #expect(CrowdLevel.moderateShare == 0.05)
    }

    @Test func fewerThanTwoPhonesIsNeverAboveQuiet() {
        #expect(CrowdLevel.level(count: 1, share: 1) == .quiet)
        #expect(CrowdLevel.level(count: 0, share: 1) == .quiet)
        #expect(CrowdLevel.level(count: 2, share: 1) == .packed)
        #expect(CrowdCellState(cell: CrowdCell(row: 0, col: 0), count: 1, total: 1).level == .quiet)
        #expect(CrowdCellState(cell: CrowdCell(row: 0, col: 0), count: 2, total: 2).level == .packed)
    }

    @Test func sharesFromCountsHitTheThresholdsExactly() {
        let cell = CrowdCell(row: 1, col: 1)
        #expect(CrowdCellState(cell: cell, count: 25, total: 100).level == .packed)
        #expect(CrowdCellState(cell: cell, count: 24, total: 100).level == .busy)
        #expect(CrowdCellState(cell: cell, count: 12, total: 100).level == .busy)
        #expect(CrowdCellState(cell: cell, count: 11, total: 100).level == .moderate)
        #expect(CrowdCellState(cell: cell, count: 5, total: 100).level == .moderate)
        #expect(CrowdCellState(cell: cell, count: 4, total: 100).level == .quiet)
        #expect(CrowdCellState(cell: cell, count: 3, total: 25).share == 0.12)
        // A total below the count or zero never gives a share outside 0...1.
        #expect(CrowdCellState(cell: cell, count: 5, total: 2).share == 1)
        #expect(CrowdCellState(cell: cell, count: 5, total: 0).share == 0)
        #expect(CrowdCellState(cell: cell, count: 5, total: 0).level == .quiet)
    }

    @Test func levelsAreOrdered() {
        #expect(CrowdLevel.quiet < .moderate)
        #expect(CrowdLevel.moderate < .busy)
        #expect(CrowdLevel.busy < .packed)
    }

    @Test func snapshotIsBusiestFirst() {
        let counts = CrowdCounts(
            total: 20,
            cells: [
                .init(cell: CrowdCell(row: 1, col: 1), count: 3),
                .init(cell: CrowdCell(row: 0, col: 0), count: 5),
                .init(cell: CrowdCell(row: 0, col: 5), count: 3),
                .init(cell: CrowdCell(row: 0, col: 2), count: 3),
                .init(cell: CrowdCell(row: 9, col: 9), count: 0),
                .init(cell: CrowdCell(row: -4, col: 7), count: 1)
            ],
            serverTime: Date(timeIntervalSince1970: 1_000)
        )
        let updatedAt = Date(timeIntervalSince1970: 2_000)
        let snapshot = CrowdSnapshot(counts: counts, updatedAt: updatedAt)
        #expect(snapshot.cells.map(\.cell.id) == ["0:0", "0:2", "0:5", "1:1", "-4:7"])
        #expect(snapshot.cells.map(\.count) == [5, 3, 3, 3, 1])
        #expect(snapshot.cells.map(\.level) == [.packed, .busy, .busy, .busy, .quiet])
        #expect(snapshot.cells[0].share == 0.25)
        #expect(snapshot.cells[0].id == CrowdCell(row: 0, col: 0))
        #expect(snapshot.total == 20)
        #expect(snapshot.updatedAt == updatedAt)
        #expect(CrowdSnapshot.empty.cells.isEmpty && CrowdSnapshot.empty.total == 0 && CrowdSnapshot.empty.updatedAt == nil)
    }

    @Test func aWideAreaDoesNotMakeEveryCellLookQuiet() {
        // 3000 phones over a 4 km square: the busiest cell holds 1.3 % of them, which the plain
        // share would call quiet. Measured against four busiest cells it is still the hotspot.
        let counts = CrowdCounts(
            total: 3_000,
            cells: [40, 20, 8, 3].enumerated().map { .init(cell: CrowdCell(row: 0, col: $0.offset), count: $0.element) },
            serverTime: Date(timeIntervalSince1970: 1_000)
        )
        let snapshot = CrowdSnapshot(counts: counts, updatedAt: Date(timeIntervalSince1970: 2_000))
        #expect(snapshot.cells.map(\.level) == [.packed, .busy, .moderate, .quiet])
        // The count shown to the person stays the real total.
        #expect(snapshot.total == 3_000)
    }

    @Test func referenceTotalOnlyShrinksForWideAreas() {
        // Concentrated or small areas are judged against their whole total, as before.
        #expect(CrowdLevel.referenceTotal(areaTotal: 80, busiestCell: 22) == 80)
        #expect(CrowdLevel.referenceTotal(areaTotal: 20, busiestCell: 5) == 20)
        #expect(CrowdLevel.referenceTotal(areaTotal: 0, busiestCell: 0) == 0)
        // A wide area: four times the busiest cell, but never below four times the floor of 20.
        #expect(CrowdLevel.referenceTotal(areaTotal: 3_000, busiestCell: 40) == 160)
        #expect(CrowdLevel.referenceTotal(areaTotal: 3_000, busiestCell: 6) == 80)
        // The busiest cell of a wide, thin area is packed only when it holds the floor's worth.
        let thin = CrowdLevel.referenceTotal(areaTotal: 3_000, busiestCell: 6)
        #expect(CrowdCellState(cell: CrowdCell(row: 0, col: 0), count: 6, total: thin).level == .moderate)
        #expect(CrowdCellState(cell: CrowdCell(row: 0, col: 0), count: 20, total: thin).level == .packed)
    }
}
