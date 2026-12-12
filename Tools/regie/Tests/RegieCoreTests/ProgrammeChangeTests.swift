import Foundation
import Testing
@testable import RegieCore

@Suite struct ProgrammeChangeTests {
    /// The four accepted vectors of the specification, with the full text the phone organizer
    /// writes for each (branch `organizer-programme`, `OrganizerProgrammeSelfCheck`).
    static let phoneFullTexts: [(ProgrammeChange, String)] = [
        (ProgrammeChange(actID: "a03", start: .at(23 * 60 + 30), stageID: nil),
         "@p1;a03;2330;-\nCorina Val începe la 23:30, nu la 21:15. Scena Principală."),
        (ProgrammeChange(actID: "a05", start: .cancelled, stageID: nil),
         "@p1;a05;x;-\nDJ Faleză nu mai cântă în seara asta."),
        (ProgrammeChange(actID: "a02", start: .at(21 * 60), stageID: "s2"),
         "@p1;a02;2100;s2\nOrchestra Farului se mută pe Scena Plajă, la 21:00."),
        (ProgrammeChange(actID: "a04", start: .unchanged, stageID: "s1"),
         "@p1;a04;-;s1\nMarea Neagră Sound se mută pe Scena Principală, tot la 23:00."),
    ]

    @Test func fullTextsMatchThePhoneByteForByte() throws {
        for (change, expected) in Self.phoneFullTexts {
            let text = try #require(ProgrammeEncoder.announcementText(change))
            #expect(Array(text.utf8) == Array(expected.utf8))
            // And the composer sends exactly that text.
            var draft = ComposerDraft()
            let line = try #require(ProgrammeEncoder.machineLine(change))
            let human = try #require(ProgrammeEncoder.humanText(change))
            draft.useProgrammeChange(machineLine: line, humanText: human)
            #expect(Array(draft.text.utf8) == Array(expected.utf8))
            #expect(draft.kind == AnnouncementKindValue.scheduleChange)
            #expect(draft.validity == .twelveHours)
            #expect(draft.programmeLine == line)
            #expect(draft.bytes == expected.utf8.count)
        }
    }

    @Test(arguments: ["@p1;a03;2330;-", "@p1;a05;x;-", "@p1;a02;2100;s2", "@p1;a04;-;s1"])
    func acceptedVectorsRoundTrip(_ line: String) throws {
        let change = try #require(ProgrammeChange.parse(line: line))
        #expect(ProgrammeEncoder.machineLine(change) == line)
    }

    @Test(arguments: ["@p1;a03;2530;-", "@p1;a03;-;-", "@p2;a03;2330;-", "@p1;a03;2330", "@p1;zz9;2330;-"])
    func rejectedVectorsOfTheSpecification(_ line: String) {
        #expect(ProgrammeChange.parse(line: line) == nil)
        // The whole announcement is then plain text: no programme change, nothing applied.
        let announcement = Self.announcement(line + "\nText", issuedAt: Date())
        #expect(ProgrammeChange.parse(announcement) == nil)
        #expect(Programme.demo.applying([announcement], at: Date()).allSatisfy { !$0.isChanged })
    }

    @Test(arguments: ["@p1;a03;2330;-;", "@p1;a03;2360;-", "@p1;a03;233;-", "@p1;a03;2330;s3",
                      "@p1;a03;23:30;-", " @p1;a03;2330;-", "@p1;a03;2330;- ", "@p1;a03;２３３０;-", ""])
    func otherInvalidLines(_ line: String) {
        #expect(ProgrammeChange.parse(line: line) == nil)
    }

    @Test func encoderRefusesWhatTheParserWouldNotReadBack() {
        #expect(ProgrammeEncoder.machineLine(ProgrammeChange(actID: "zz9", start: .cancelled, stageID: nil)) == nil)
        #expect(ProgrammeEncoder.machineLine(ProgrammeChange(actID: "a03", start: .unchanged, stageID: "s9")) == nil)
        #expect(ProgrammeEncoder.machineLine(ProgrammeChange(actID: "a03", start: .unchanged, stageID: nil)) == nil)
        #expect(ProgrammeEncoder.machineLine(ProgrammeChange(actID: "a03", start: .cancelled, stageID: "s2")) == nil)
        #expect(ProgrammeEncoder.machineLine(ProgrammeChange(actID: "a03", start: .at(5 * 60), stageID: nil)) == nil)
    }

    @Test func announcementWithKindOtherThanScheduleChangeIsPlain() {
        let text = "@p1;a03;2330;-\nCorina Val începe la 23:30, nu la 21:15. Scena Principală."
        let plain = ProgrammeAnnouncement(id: 1, kind: AnnouncementKindValue.information, text: text,
                                          issuedAt: Date(), expiresAt: Date().addingTimeInterval(600))
        #expect(ProgrammeChange.parse(plain) == nil)
        let parsed = ProgrammeChange.parse(Self.announcement(text, issuedAt: Date()))
        #expect(parsed?.humanText == "Corina Val începe la 23:30, nu la 21:15. Scena Principală.")
    }

    @Test func applyingMovesTheEndAndTheNewestDecides() throws {
        let now = Date()
        let older = Self.announcement("@p1;a03;2330;-\nx", issuedAt: now.addingTimeInterval(-60), id: 1)
        let newer = Self.announcement("@p1;a03;-;s2\ny", issuedAt: now, id: 2)
        let cancelled = Self.announcement("@p1;a05;x;-\nz", issuedAt: now, id: 3)
        let expired = Self.announcement("@p1;a01;2000;-\nw", issuedAt: now.addingTimeInterval(-7200), id: 4, minutes: 60)
        let acts = Programme.demo.applying([newer, older, cancelled, expired], at: now)
        let a03 = try #require(acts.first { $0.id == "a03" })
        // The newest decides alone: "-" is the printed time, not the older change's time.
        #expect(a03.start == Programme.demo.act("a03")?.start)
        #expect(a03.stageID == "s2")
        let a05 = try #require(acts.first { $0.id == "a05" })
        #expect(a05.isCancelled)
        let a01 = try #require(acts.first { $0.id == "a01" })
        #expect(!a01.isChanged)

        let moved = Programme.demo.applying([older], at: now).first { $0.id == "a03" }
        #expect(moved.map { ProgrammeTime.range($0.start, $0.end) } == "23:30–00:45")
        let byStage = Programme.demo.byStage(Programme.demo.applying([newer], at: now))
        #expect(byStage[1].acts.map(\.id).contains("a03"))
    }

    @Test func choicesBuildThePhoneChanges() throws {
        let a03 = try #require(Programme.demo.act("a03"))
        let a02 = try #require(Programme.demo.act("a02"))
        let retimed = ProgrammeChoice(changesTime: true, time: 23 * 60 + 30)
        #expect(ProgrammeEncoder.machineLine(retimed.change(for: a03)) == "@p1;a03;2330;-")
        let both = ProgrammeChoice(changesTime: true, time: 21 * 60, changesStage: true)
        #expect(ProgrammeEncoder.machineLine(both.change(for: a02)) == "@p1;a02;2100;s2")
        let cancelled = ProgrammeChoice(changesTime: true, time: 23 * 60, changesStage: true, cancelled: true)
        #expect(ProgrammeEncoder.machineLine(cancelled.change(for: a03)) == "@p1;a03;x;-")
        // The printed time again is no change.
        let same = ProgrammeChoice(changesTime: true, time: a03.start)
        #expect(ProgrammeEncoder.machineLine(same.change(for: a03)) == nil)

        // Selecting an act already changed starts from what the phones show.
        let now = Date()
        let current = try #require(Programme.demo.applying([Self.announcement("@p1;a02;2100;s2\nx", issuedAt: now)], at: now)
            .first { $0.id == "a02" })
        let restored = ProgrammeChoice(current: current)
        #expect(restored.changesTime && restored.changesStage && !restored.cancelled && restored.time == 21 * 60)
    }

    @Test func presetsAreThePhones() {
        #expect(OrganizerPreset.allCases.map(\.title) == ["Schimbare de program", "Vreme rea, adăpostiți-vă", "Copil pierdut", "Informare generală"])
        #expect(OrganizerPreset.allCases.map(\.kind) == [1, 2, 3, 0])
        #expect(OrganizerPreset.allCases.map(\.validity.minutes) == [720, 60, 60, 180])
        #expect(OrganizerPreset.scheduleChange.text == nil)
        #expect(OrganizerPreset.weather.text == "Vine o furtună. Adăpostiți-vă în corturile de lângă intrare și stați departe de scene și de stâlpi. Revenim cu vești.")
        #expect(OrganizerPreset.lostChild.text == "Căutăm un copil pierdut: băiat de 6 ani, tricou galben, șapcă albastră. Dacă îl vedeți, rămâneți cu el și anunțați orice voluntar sau punctul medical.")
        #expect(OrganizerPreset.information.text == "Apa potabilă e gratuită la punctele de lângă baruri. Vă rugăm să păstrați plaja curată.")
        var draft = ComposerDraft()
        draft.apply(.lostChild)
        #expect(draft.kind == AnnouncementKindValue.urgent && draft.validity == .hour && draft.programmeLine == nil)
    }

    @Test func composerCountsTheWholeTextAndLocksTheLine() {
        var draft = ComposerDraft()
        draft.useProgrammeChange(machineLine: "@p1;a05;x;-", humanText: "DJ Faleză nu mai cântă în seara asta.")
        draft.humanText = String(repeating: "ă", count: 150)
        #expect(draft.text.hasPrefix("@p1;a05;x;-\n"))
        #expect(draft.bytes == "@p1;a05;x;-\n".utf8.count + 300)
        #expect(!draft.canSend)
        draft.removeProgrammeLine()
        #expect(draft.programmeLine == nil && draft.bytes == 300 && draft.canSend)
    }

    @Test func budgetCountsTheCodecsSlicesNotPlainBytes() {
        // 76 bytes of two-byte letters fill one slice exactly: nothing is lost.
        #expect(AnnouncementBudget.sliceSizes(String(repeating: "ă", count: 38)) == [76])
        // 37 x "ă" + "a" is 75 bytes; the next "ă" does not fit and starts the next slice.
        let unit = String(repeating: "ă", count: 37) + "a"
        let fourFull = String(repeating: unit, count: 4)
        #expect(AnnouncementBudget.sliceSizes(fourFull) == [75, 75, 75, 75])
        #expect(AnnouncementBudget.bytes(fourFull) == 300)
        #expect(AnnouncementBudget.remaining(fourFull) == 1)
        // One more plain letter still fits in the last slice.
        #expect(AnnouncementBudget.remaining(fourFull + "a") == 0)
        // One more diacritic needs a fifth slice: 302 bytes, under 304, yet refused.
        let over = fourFull + "ă"
        #expect(AnnouncementBudget.bytes(over) == 302)
        #expect(AnnouncementBudget.remaining(over) == -2)
        // Three-byte characters lose a byte per slice: 101 of them are 303 bytes, 5 slices.
        let euros = String(repeating: "€", count: 101)
        #expect(AnnouncementBudget.bytes(euros) == 303)
        #expect(AnnouncementBudget.remaining(euros) == -3)
        #expect(AnnouncementBudget.remaining(String(repeating: "€", count: 100)) == 1)
        // Whitespace around the text is not counted.
        #expect(AnnouncementBudget.remaining("  \n" + fourFull + " \n") == 1)
        #expect(AnnouncementBudget.remaining("") == 304)
    }

    @Test func draftIsRefusedAtTheSliceEdgeEvenUnder304Bytes() {
        var draft = ComposerDraft()
        let unit = String(repeating: "ă", count: 37) + "a"
        draft.text = String(repeating: unit, count: 4)
        #expect(draft.canSend && draft.remaining == 1)
        draft.text += "ă"
        #expect(draft.bytes == 302 && draft.remaining == -2 && !draft.canSend)
    }

    @Test func fakeAnnouncementsAlwaysSayTheyAreFake() {
        #expect(Strings.fakeTagged("festivalul se oprește") == "ANUNȚ FALS: festivalul se oprește")
        #expect(Strings.fakeTagged("  \(Strings.fakeDefaultText) ") == Strings.fakeDefaultText)
        #expect(Strings.fakeTagged(Strings.fakeTagged("x")) == Strings.fakePrefix + "x")
    }

    @Test func typedTimes() {
        #expect(ProgrammeTime.festivalMinutes(typed: "23:30") == 23 * 60 + 30)
        #expect(ProgrammeTime.festivalMinutes(typed: " 1:05 ") == 25 * 60 + 5)
        #expect(ProgrammeTime.festivalMinutes(typed: "2330") == 23 * 60 + 30)
        #expect(ProgrammeTime.festivalMinutes(typed: "23.30") == 23 * 60 + 30)
        #expect(ProgrammeTime.festivalMinutes(typed: "24:00") == nil)
        #expect(ProgrammeTime.festivalMinutes(typed: "abc") == nil)
        #expect(ProgrammeTime.festivalMinutes(typed: "23:3") == nil)
    }

    @Test func programmeIsTheAgreedDemoData() {
        #expect(Programme.demo.acts.count == 10)
        #expect(Programme.demo.stages.map(\.name) == ["Scena Principală", "Scena Plajă"])
        #expect(Programme.demo.act("a10")?.name == "After cu DJ Dig")
        #expect(Programme.demo.act("a04")?.duration == 90)
    }

    private static func announcement(_ text: String, issuedAt: Date, id: UInt64 = 7, minutes: Double = 720) -> ProgrammeAnnouncement {
        ProgrammeAnnouncement(id: id, kind: AnnouncementKindValue.scheduleChange, text: text,
                              issuedAt: issuedAt, expiresAt: issuedAt.addingTimeInterval(minutes * 60))
    }
}
