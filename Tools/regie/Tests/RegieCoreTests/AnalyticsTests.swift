import Foundation
import Testing
@testable import RegieCore

@Suite struct AnalyticsTests {
    static func load(_ bundled: DemoFileSource.Bundled) throws -> AnalyticsDataset {
        try DemoFileSource(bundled: bundled).load()
    }

    // MARK: Loading and coherence

    @Test(arguments: DemoFileSource.Bundled.allCases)
    func bundledSetsLoadAndAreCoherent(_ bundled: DemoFileSource.Bundled) throws {
        let dataset = try Self.load(bundled)
        #expect(Coherence.problems(in: dataset).isEmpty)
        #expect(!dataset.places.isEmpty)
        #expect(dataset.grid.cells.count == dataset.grid.rows * dataset.grid.columns)
        #expect(dataset.venue.outline.count >= 3)
    }

    @Test func theTwoSetsHaveTheAnnouncedSizes() throws {
        let halo = try Self.load(.haloOneDay)
        #expect(halo.days.count == 1)
        #expect(halo.festival.uniqueAttendance == 3600)
        let nibiru = try Self.load(.nibiruThreeDays)
        #expect(nibiru.days.count == 3)
        #expect(nibiru.festival.uniqueAttendance == 25000)
        #expect(nibiru.days.allSatisfy { $0.attendance <= 25000 && $0.peakPresent <= $0.attendance })
    }

    /// Edits the encoded file and decodes it again, so a contradiction can be made on purpose.
    private func tamper(_ dataset: AnalyticsDataset, _ edit: (inout [String: Any]) -> Void) throws -> AnalyticsDataset {
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(dataset)) as? [String: Any])
        edit(&object)
        return try JSONDecoder().decode(AnalyticsDataset.self, from: JSONSerialization.data(withJSONObject: object))
    }

    private func editDay(_ object: inout [String: Any], _ edit: (inout [String: Any]) -> Void) {
        var days = object["days"] as! [[String: Any]]
        edit(&days[0])
        object["days"] = days
    }

    @Test func contradictoryNumbersAreCaught() throws {
        let dataset = try Self.load(.haloOneDay)
        let cases: [(String, (inout [String: Any]) -> Void)] = [
            ("more present than came", { day in
                var present = day["present"] as! [Int]
                present[20] = (day["attendance"] as! Int) + 1
                day["present"] = present
            }),
            ("groups not the attendance", { day in
                var groups = day["groups"] as! [[String: Any]]
                groups[0]["persons"] = (groups[0]["persons"] as! Int) + 1
                day["groups"] = groups
            }),
            ("a funnel that grows", { day in
                var campaigns = day["campaigns"] as! [[String: Any]]
                campaigns[0]["opened"] = (campaigns[0]["shown"] as! Int) + 1
                day["campaigns"] = campaigns
            }),
            ("a cell that is not the curve", { day in
                var heat = day["heat"] as! [[Int]]
                heat[10][0] += 1
                day["heat"] = heat
            }),
        ]
        for (name, edit) in cases {
            let broken = try tamper(dataset) { object in editDay(&object, edit) }
            #expect(!Coherence.problems(in: broken).isEmpty, Comment(rawValue: name))
        }
    }

    @Test func aFileWithBrokenNumbersIsRefused() throws {
        let dataset = try Self.load(.haloOneDay)
        let broken = try tamper(dataset) { object in
            editDay(&object) { day in day["attendance"] = 1 }
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("regie-broken-\(UUID().uuidString).json")
        try JSONEncoder().encode(broken).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(throws: AnalyticsLoadError.self) { try DemoFileSource(url: url).load() }
    }

    @Test func aMissingFileIsAnErrorNotACrash() {
        #expect(throws: AnalyticsLoadError.self) {
            try DemoFileSource(url: URL(fileURLWithPath: "/nonexistent/regie.json")).load()
        }
    }

    // MARK: Privacy

    @Test func underTenIsNeverShown() {
        #expect(Privacy.text(0) == "sub 10")
        #expect(Privacy.text(9) == "sub 10")
        #expect(Privacy.text(10) == "10")
        #expect(Privacy.text(2612) == "2.612")
        #expect(Privacy.text(25000) == "25.000")
        #expect(!Privacy.isShown(9) && Privacy.isShown(10))
    }

    @Test func flowsUnderTenAreNotListed() throws {
        let day = try Self.load(.haloOneDay).days[0]
        let shown = day.shownFlows()
        #expect(!shown.isEmpty)
        #expect(shown.allSatisfy { $0.count >= Privacy.minimumShown })
        #expect(shown == shown.sorted { $0.count > $1.count })
    }

    // MARK: Derived numbers

    @Test func presentBetweenBucketsIsBetweenTheirValues() throws {
        let day = try Self.load(.haloOneDay).days[0]
        for k in [0, 5, 12, 20, 30] {
            #expect(day.present(at: Double(day.minute(ofBucket: k))) == day.present[k])
        }
        let a = day.present[10], b = day.present[11]
        let middle = day.present(at: Double(day.minute(ofBucket: 10)) + Double(day.bucketMinutes) / 2)
        #expect(middle >= min(a, b) && middle <= max(a, b))
        // Outside the day it holds the end values.
        #expect(day.present(at: -100) == day.present[0])
        #expect(day.present(at: 100_000) == day.present.last)
    }

    @Test func cellsAndPlacesAddUpAtAnyMinute() throws {
        let day = try Self.load(.haloOneDay).days[0]
        for minute in stride(from: Double(day.openMinute), through: Double(day.closeMinute), by: 15) {
            #expect(day.heat(at: minute).reduce(0, +) == day.present(at: minute))
            #expect(day.occupancy(at: minute).reduce(0, +) == day.present(at: minute))
        }
    }

    @Test func groupsAreCountedInPersons() throws {
        for dataset in [try Self.load(.haloOneDay), try Self.load(.nibiruThreeDays)] {
            for day in dataset.days {
                #expect(day.groups.map(\.label) == ["1", "2", "3–5", "6+"])
                #expect(day.groups.reduce(0) { $0 + $1.persons } == day.attendance)
                #expect(day.alonePersons + day.withFriendsPersons == day.attendance)
                #expect(day.averageGroupSize >= 1)
            }
        }
    }

    @Test func hoursAndPeaks() throws {
        let dataset = try Self.load(.haloOneDay)
        let day = dataset.days[0]
        let nexus = try #require(dataset.placeIndex("nexus"))
        let hours = day.hourlyOccupancy(placeIndex: nexus)
        #expect(hours.count == (day.closeMinute - day.openMinute) / 60)
        let peak = try #require(day.peakHour(placeIndex: nexus))
        #expect(hours.first { $0.hour == peak }?.mean == hours.map(\.mean).max())
        // A medical point nobody visits in numbers has no peak hour to show.
        let medical = try #require(dataset.placeIndex("medical"))
        #expect(day.peakHour(placeIndex: medical) == nil)
    }

    @Test func campaignRatesAgainstDelivered() throws {
        let campaign = try #require(Self.load(.haloOneDay).days[0].campaigns.first)
        #expect(campaign.shownRate >= campaign.openedRate)
        #expect(campaign.openedRate >= campaign.conversionRate)
        #expect(campaign.shownRate <= 1)
    }

    @Test func clockWrapsPastMidnight() {
        #expect(Format.clock(1260) == "21:00")
        #expect(Format.clock(1560) == "02:00")
        #expect(Format.clock(1440) == "00:00")
        #expect(Format.hour(25) == "01:00")
    }

    // MARK: The simulated counter

    private let launch = CampaignLaunch(id: "live-1", title: "Test", text: "Text", startedAt: Date(timeIntervalSinceReferenceDate: 1000),
                                        audience: 2500, wasTransmitted: false)

    @Test func theSimulationClimbsAndNeverBreaksTheFunnel() {
        let source = SimulatedCampaignCounts()
        #expect(source.isSimulated)
        var previous = CampaignCounts.zero
        for tenth in 0...450 {
            let counts = source.counts(for: launch, at: launch.startedAt.addingTimeInterval(Double(tenth) / 10))
            #expect(counts.isMonotonic)
            #expect(counts.delivered >= previous.delivered && counts.shown >= previous.shown
                    && counts.opened >= previous.opened && counts.conversions >= previous.conversions)
            #expect(counts.delivered <= launch.audience)
            previous = counts
        }
        #expect(previous.delivered > 2000 && previous.conversions > 0)
    }

    @Test func nothingBeforeTheSendAndTheSameCurveEveryTime() {
        let source = SimulatedCampaignCounts()
        #expect(source.counts(for: launch, at: launch.startedAt.addingTimeInterval(-5)) == .zero)
        #expect(source.counts(for: launch, at: launch.startedAt) == .zero)
        let at = launch.startedAt.addingTimeInterval(12)
        #expect(source.counts(for: launch, at: at) == source.counts(for: launch, at: at))
        let settled = source.counts(for: launch, at: launch.startedAt.addingTimeInterval(SimulatedCampaignCounts.settleSeconds + 1))
        #expect(source.counts(for: launch, at: launch.startedAt.addingTimeInterval(500)) == settled)
    }

    // MARK: CSV

    @Test func csvHasNumbersOnlyAndSaysDemo() throws {
        let dataset = try Self.load(.haloOneDay)
        let day = dataset.days[0]
        for table in CSVTable.allCases {
            let text = CSVExport.text(table, dataset: dataset, day: day, isDemo: true)
            let rows = text.components(separatedBy: "\r\n").filter { !$0.isEmpty }
            #expect(rows.count > 1, Comment(rawValue: table.rawValue))
            #expect(rows.dropFirst().allSatisfy { $0.hasPrefix("date demo,") })
            let columns = rows[0].components(separatedBy: ",").count
            #expect(rows.allSatisfy { CSVExport.parse($0).count == columns })
        }
        let data = CSVExport.data(.curve, dataset: dataset, day: day, isDemo: false)
        #expect(Array(data.prefix(3)) == [0xEF, 0xBB, 0xBF])
        #expect(String(decoding: data.dropFirst(3), as: UTF8.self).contains("date reale"))
    }

    @Test func csvNeverCarriesACountUnderTen() throws {
        let dataset = try Self.load(.haloOneDay)
        let day = dataset.days[0]
        let heat = CSVExport.text(.heat, dataset: dataset, day: day, isDemo: true)
        #expect(heat.contains("sub 10"))
        for row in heat.components(separatedBy: "\r\n").dropFirst().filter({ !$0.isEmpty }) {
            let last = CSVExport.parse(row).last ?? ""
            if let n = Int(last.replacingOccurrences(of: ".", with: "")) { #expect(n >= 10) }
        }
        let curve = CSVExport.text(.curve, dataset: dataset, day: day, isDemo: true)
        #expect(curve.contains("sub 10"), "the first quarter of an hour holds fewer than ten people")
    }

    @Test func csvEscapesCommasAndQuotes() {
        #expect(CSVExport.escape("simplu") == "simplu")
        #expect(CSVExport.escape("a,b") == "\"a,b\"")
        #expect(CSVExport.escape("a \"b\"") == "\"a \"\"b\"\"\"")
    }
}
