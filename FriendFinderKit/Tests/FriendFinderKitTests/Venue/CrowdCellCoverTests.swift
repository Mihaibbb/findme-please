import Foundation
import Testing
@testable import FriendFinderKit

@Suite struct CrowdCellCoverTests {
    /// Independent of the implementation: the cell's rectangle from its corners, the point of
    /// it nearest to `center` by clamping, and the haversine distance to that point.
    private func intersects(_ cell: CrowdCell, _ center: Coordinate, _ radius: Double) -> Bool {
        let corners = cell.corners
        let nearest = Coordinate(
            latitude: min(corners[2].latitude, max(corners[0].latitude, center.latitude)),
            longitude: min(corners[1].longitude, max(corners[0].longitude, center.longitude))
        )
        return Geo.distanceMeters(from: center, to: nearest) <= radius + 1e-6
    }

    /// Every intersecting cell within `rows` rows of the centre's cell and, in each row,
    /// `cols` columns of the column holding the centre's longitude (column indices drift
    /// from row to row, as each row has its own width).
    private func bruteForce(_ center: Coordinate, _ radius: Double, rows: Int, cols: Int) -> [CrowdCell] {
        let own = CrowdCell.containing(center)
        var cells: [CrowdCell] = []
        for row in (own.row - rows)...(own.row + rows) {
            let middle = Int(floor(center.longitude / CrowdCell.longitudeStep(row: row)))
            for col in (middle - cols)...(middle + cols) {
                let cell = CrowdCell(row: row, col: col)
                if intersects(cell, center, radius) { cells.append(cell) }
            }
        }
        return cells
    }

    private func isSorted(_ cells: [CrowdCell]) -> Bool {
        zip(cells, cells.dropFirst()).allSatisfy { ($0.row, $0.col) < ($1.row, $1.col) }
    }

    @Test(arguments: [0.0, 1, -5, .nan, .infinity * -1])
    func tinyOrInvalidRadiusGivesTheCentreCell(radius: Double) {
        let center = Coordinate(latitude: 44.4268, longitude: 26.1025)
        let cells = CrowdCell.cells(covering: center, radiusMeters: radius)
        #expect(cells.contains(CrowdCell.containing(center)))
        #expect(!cells.isEmpty)
        if radius <= 0 || !radius.isFinite { #expect(cells == [CrowdCell.containing(center)]) }
    }

    @Test func sixtyMetersFromACellCentreCoversItAndItsEightNeighbours() {
        let own = CrowdCell.containing(Coordinate(latitude: 44.4268, longitude: 26.1025))
        let cells = CrowdCell.cells(covering: own.center, radiusMeters: 60)
        var expected: [CrowdCell] = []
        for row in (own.row - 1)...(own.row + 1) {
            for col in (own.col - 1)...(own.col + 1) { expected.append(CrowdCell(row: row, col: col)) }
        }
        #expect(cells == expected)
    }

    @Test func sixtyMetersNearACornerTouchesOnlyCellsTheCircleReaches() {
        // 5 m inside the south-west corner of a cell: the circle reaches one cell to the
        // south and west, two to the north and east (100 m away is out of reach).
        let own = CrowdCell.containing(Coordinate(latitude: 44.4268, longitude: 26.1025))
        let corner = own.corners[0]
        let center = Coordinate(
            latitude: corner.latitude + 5 / 111_320,
            longitude: corner.longitude + 5 / (111_320 * cos(corner.latitude * .pi / 180))
        )
        let cells = CrowdCell.cells(covering: center, radiusMeters: 60)
        #expect(cells.contains(own))
        #expect(cells == bruteForce(center, 60, rows: 4, cols: 4))
        #expect(cells.contains(CrowdCell(row: own.row - 1, col: own.col - 1)))
        #expect(!cells.contains(CrowdCell(row: own.row + 2, col: own.col + 2)))
        #expect(isSorted(cells))
    }

    @Test(arguments: [
        Coordinate(latitude: 44.4268, longitude: 26.1025),
        Coordinate(latitude: 0.0001, longitude: 0.0001),
        Coordinate(latitude: -33.8688, longitude: -70.6483),
        Coordinate(latitude: -0.00001, longitude: -0.00001)
    ])
    func fiveHundredMetersIsExactAndAtMostFourHundred(center: Coordinate) {
        let cells = CrowdCell.cells(covering: center, radiusMeters: 500)
        #expect(cells.count <= CrowdCell.maximumCoverCount)
        #expect(cells.count > 300)
        #expect(cells.allSatisfy { intersects($0, center, 500) })
        #expect(cells == bruteForce(center, 500, rows: 13, cols: 13))
        #expect(cells.contains(CrowdCell.containing(center)))
        #expect(isSorted(cells))
    }

    @Test func aRadiusAboveTheMaximumIsClamped() {
        let center = Coordinate(latitude: 44.4268, longitude: 26.1025)
        #expect(CrowdCell.cells(covering: center, radiusMeters: 5_000) == CrowdCell.cells(covering: center, radiusMeters: 500))
    }

    @Test func negativeCoordinatesUseFloorRowsAndColumns() {
        let center = Coordinate(latitude: -45.0001, longitude: -120.0001)
        let own = CrowdCell.containing(center)
        #expect(own.row < 0 && own.col < 0)
        let cells = CrowdCell.cells(covering: center, radiusMeters: 120)
        #expect(cells == bruteForce(center, 120, rows: 5, cols: 5))
        #expect(cells.contains(own))
    }

    @Test(arguments: [78.2232, 85.0, 89.9999, -89.9999])
    func highLatitudeStaysBoundedAndExact(latitude: Double) {
        let center = Coordinate(latitude: latitude, longitude: 15.6267)
        let cells = CrowdCell.cells(covering: center, radiusMeters: 500)
        #expect(!cells.isEmpty)
        #expect(cells.count <= CrowdCell.maximumCoverCount)
        #expect(cells.contains(CrowdCell.containing(center)))
        #expect(cells.allSatisfy { intersects($0, center, 500) })
        #expect(isSorted(cells))
        if abs(latitude) < 80 {
            #expect(cells == bruteForce(center, 500, rows: 13, cols: 13))
        }
    }
}
