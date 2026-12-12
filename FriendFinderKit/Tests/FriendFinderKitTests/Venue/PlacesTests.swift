import Foundation
import Testing
@testable import FriendFinderKit

@Suite struct PlacesTests {
    private let here = Coordinate(latitude: 44.4268, longitude: 26.1025)

    private func place(_ id: String, _ name: String, count: Int, total: Int) -> Place {
        Place(id: id, name: name, category: .bar, coordinate: here, radiusMeters: 40, count: count, total: total)
    }

    // MARK: Place

    @Test func shareIsCountOverTotal() {
        #expect(place("a", "A", count: 30, total: 120).share == 0.25)
        #expect(place("a", "A", count: 0, total: 120).share == 0)
        #expect(place("a", "A", count: 200, total: 120).share == 1)
    }

    @Test func totalZeroGivesShareZeroAndQuiet() {
        let empty = place("a", "A", count: 5, total: 0)
        #expect(empty.share == 0)
        #expect(empty.level == .quiet)
    }

    @Test func negativeCountCountsAsZero() {
        let odd = place("a", "A", count: -3, total: 10)
        #expect(odd.count == 0)
        #expect(odd.share == 0)
    }

    @Test func levelIsTheCrowdLevelFunction() {
        for total in [0, 1, 10, 40, 100] {
            for count in 0...total {
                let made = place("a", "A", count: count, total: total)
                #expect(made.level == CrowdLevel.level(count: count, share: made.share))
            }
        }
        #expect(place("a", "A", count: 30, total: 100).level == .packed)
        #expect(place("a", "A", count: 1, total: 2).level == .quiet)
    }

    // MARK: Snapshot

    @Test func snapshotOrdersBusiestFirstThenByName() {
        let snapshot = PlacesSnapshot(
            places: [
                place("1", "bar", count: 5, total: 50),
                place("2", "Stage", count: 9, total: 50),
                place("3", "apple", count: 5, total: 50),
                place("4", "Cafe", count: 5, total: 50),
                place("6", "cafe", count: 5, total: 50),
                place("5", "cafe", count: 5, total: 50)
            ],
            total: 50,
            updatedAt: Date(timeIntervalSince1970: 10)
        )
        #expect(snapshot.places.map(\.id) == ["2", "3", "1", "4", "5", "6"])
        #expect(snapshot.total == 50)
    }

    @Test func emptySnapshot() {
        #expect(PlacesSnapshot.empty.places.isEmpty)
        #expect(PlacesSnapshot.empty.total == 0)
        #expect(PlacesSnapshot.empty.updatedAt == nil)
        #expect(PlacesSnapshot(places: [], total: -4, updatedAt: nil).total == 0)
    }

    // MARK: Draft

    private func draft(_ name: String, radius: Int = 50, coordinate: Coordinate? = nil) -> PlaceDraft {
        PlaceDraft(name: name, category: .restaurant, coordinate: coordinate ?? here, radiusMeters: radius)
    }

    @Test func validDraftComesBackTrimmed() throws {
        let valid = try draft("  Food court \n").validated()
        #expect(valid.name == "Food court")
        #expect(valid.category == .restaurant)
        #expect(valid.radiusMeters == 50)
    }

    @Test func nameLengthLimits() throws {
        #expect(throws: VenueError.invalidPlace) { try draft("").validated() }
        #expect(throws: VenueError.invalidPlace) { try draft("   \n ").validated() }
        try draft("x").validated()
        try draft(String(repeating: "ă", count: 60)).validated()
        #expect(throws: VenueError.invalidPlace) { try draft(String(repeating: "x", count: 61)).validated() }
        // 30 flags are 30 characters but 120 UTF-16 code units: too long for the server.
        #expect(throws: VenueError.invalidPlace) { try draft(String(repeating: "🇷🇴", count: 30)).validated() }
    }

    @Test func radiusLimits() throws {
        #expect(throws: VenueError.invalidPlace) { try draft("A", radius: 9).validated() }
        try draft("A", radius: 10).validated()
        try draft("A", radius: 500).validated()
        #expect(throws: VenueError.invalidPlace) { try draft("A", radius: 501).validated() }
    }

    @Test func coordinateMustBeReal() {
        for bad in [
            Coordinate(latitude: .nan, longitude: 0),
            Coordinate(latitude: 91, longitude: 0),
            Coordinate(latitude: 0, longitude: -180.5),
            Coordinate(latitude: 0, longitude: .infinity)
        ] {
            #expect(throws: VenueError.invalidPlace) { try draft("A", coordinate: bad).validated() }
        }
    }

    @Test func everyCategoryRoundTripsThroughItsWireWord() {
        #expect(PlaceCategory.allCases.map(\.rawValue) == ["restaurant", "bar", "stage", "entrance", "toilets", "medical", "other"])
    }
}
