#if DEBUG
import FriendFinderKit
import Foundation

/// DEBUG only: checks the programme-change parser and its application at launch, in place of
/// unit tests, and prints one `PASS` or `FAIL` line per check. Runs only with the launch
/// argument `-FFProgrammeSelfCheck YES`; without it nothing runs and nothing is printed.
enum ProgrammeSelfCheck {
    static func runIfRequested(_ defaults: UserDefaults = .standard) {
        guard defaults.bool(forKey: "FFProgrammeSelfCheck") else { return }
        setvbuf(stdout, nil, _IOLBF, 0) // Lines reach a redirected console as they are printed.
        let failures = run()
        print("PROGRAMME SELF-CHECK \(failures == 0 ? "PASS" : "FAIL"): \(failures) failure(s)")
    }

    /// Returns the number of failed checks.
    @discardableResult
    static func run() -> Int {
        var failures = 0
        func check(_ name: String, _ ok: Bool) {
            print("\(ok ? "PASS" : "FAIL") \(name)")
            if !ok { failures += 1 }
        }

        // The vectors of the specification.
        let accepted: [(String, ProgrammeChange)] = [
            ("@p1;a03;2330;-", ProgrammeChange(actID: "a03", start: .at(23 * 60 + 30), stageID: nil)),
            ("@p1;a05;x;-", ProgrammeChange(actID: "a05", start: .cancelled, stageID: nil)),
            ("@p1;a02;2100;s2", ProgrammeChange(actID: "a02", start: .at(21 * 60), stageID: "s2")),
            ("@p1;a04;-;s1", ProgrammeChange(actID: "a04", start: .unchanged, stageID: "s1")),
        ]
        for (line, expected) in accepted {
            check("accept \(line)", ProgrammeChange.parse(line: line) == expected)
        }
        let rejected = [
            "@p1;a03;2530;-", "@p1;a03;-;-", "@p2;a03;2330;-", "@p1;a03;2330", "@p1;zz9;2330;-",
            // Beyond the specification's list.
            "@p1;a03;2330;-;", "@p1;a03;2360;-", "@p1;a03;930;-", "@p1;a03;2330;s9", "@p1;a03;２３３０;-", "",
        ]
        for line in rejected {
            check("reject \(line.isEmpty ? "<empty>" : line)", ProgrammeChange.parse(line: line) == nil)
        }

        let now = Date()
        func announcement(_ id: UInt64, _ kind: AnnouncementKind, _ text: String, minutesAgo: Double = 1) -> Announcement {
            let issued = now.addingTimeInterval(-minutesAgo * 60)
            return Announcement(id: id, kind: kind, text: text, issuedAt: issued, expiresAt: issued.addingTimeInterval(3600))
        }
        for kind in AnnouncementKind.allCases where kind != .scheduleChange {
            let other = announcement(1, kind, "@p1;a03;2330;-\nCorina Val începe la 23:30.")
            check("reject kind \(kind)", ProgrammeChange.parse(other) == nil && AnnouncementText.shown(other) == other.text)
        }

        // Every vector as a whole scheduleChange announcement: an accepted one shows only its
        // human text and changes the programme; a rejected one shows whole and changes nothing.
        for (line, _) in accepted {
            let whole = announcement(20, .scheduleChange, "\(line)\nText pentru om.")
            check("accept as announcement \(line)",
                  AnnouncementText.shown(whole) == "Text pentru om." && AnnouncementText.isProgrammeChange(whole))
        }
        for line in rejected {
            let whole = announcement(21, .scheduleChange, "\(line)\nText pentru om.")
            let untouched = Programme.demo.applying([whole], at: now).allSatisfy { !$0.isChanged }
            check("reject as announcement \(line.isEmpty ? "<empty>" : line)",
                  AnnouncementText.shown(whole) == whole.text && !AnnouncementText.isProgrammeChange(whole) && untouched)
        }

        // Shown text: human text only for a valid machine line, the whole text otherwise.
        let valid = announcement(2, .scheduleChange, "@p1;a03;2330;-\nCorina Val începe la 23:30.")
        check("shown text: human text only", AnnouncementText.shown(valid) == "Corina Val începe la 23:30.")
        let invalid = announcement(3, .scheduleChange, "@p1;a03;2530;-\nOră greșită.")
        check("shown text: invalid machine line shown whole", AnnouncementText.shown(invalid) == invalid.text)
        let plain = announcement(4, .scheduleChange, "Concertul începe la 22:30.")
        check("shown text: ordinary announcement unchanged", AnnouncementText.shown(plain) == plain.text)
        let bare = announcement(5, .scheduleChange, "@p1;a05;x;-")
        check("shown text: machine line alone is described", AnnouncementText.shown(bare) == "DJ Faleză: anulat")

        // Applying.
        let programme = Programme.demo
        let applied = programme.applying([
            valid,
            announcement(6, .scheduleChange, "@p1;a05;x;-\nAnulat."),
            announcement(7, .scheduleChange, "@p1;a02;2100;s2\nMutat."),
            announcement(8, .scheduleChange, "@p1;a04;-;s1\nRămâne."),
            invalid,
        ], at: now)
        func act(_ id: String) -> ScheduledAct? { applied.first { $0.id == id } }
        check("apply a03 starts 23:30, ends 00:45",
              act("a03").map { ProgrammeTime.range($0.start, $0.end) == "23:30–00:45" && $0.isTimeChanged && !$0.isCancelled } == true)
        check("apply a05 cancelled", act("a05")?.isCancelled == true)
        check("apply a02 21:00 on s2, ends 22:15",
              act("a02").map { $0.stageID == "s2" && ProgrammeTime.range($0.start, $0.end) == "21:00–22:15" && $0.isStageChanged } == true)
        check("apply a04 on s1, time unchanged", act("a04").map { $0.stageID == "s1" && $0.start == $0.original.start && $0.isChanged } == true)
        check("apply untouched act unchanged", act("a01").map { !$0.isChanged && !$0.isTimeChanged && !$0.isStageChanged } == true)

        // The newest announcement for an act decides alone; its "-" means the built-in value.
        // Checked in both orders of the list: a rule that only looks at the order passes one.
        let older = announcement(9, .scheduleChange, "@p1;a08;2330;s1\nVechi.", minutesAgo: 10)
        let newer = announcement(10, .scheduleChange, "@p1;a08;2200;-\nNou.", minutesAgo: 2)
        for (name, list) in [("older first", [older, newer]), ("newer first", [newer, older])] {
            let briza = programme.applying(list, at: now).first { $0.id == "a08" }
            check("newest wins, '-' is built-in (\(name))",
                  briza.map { $0.stageID == "s2" && ProgrammeTime.clock($0.start) == "22:00" } == true)
        }
        // The same moment: the larger id decides, in either order.
        let tieA = Announcement(id: 30, kind: .scheduleChange, text: "@p1;a07;2030;-\nA.", issuedAt: now, expiresAt: now.addingTimeInterval(3600))
        let tieB = Announcement(id: 31, kind: .scheduleChange, text: "@p1;a07;2045;-\nB.", issuedAt: now, expiresAt: now.addingTimeInterval(3600))
        for (name, list) in [("A first", [tieA, tieB]), ("B first", [tieB, tieA])] {
            let tied = programme.applying(list, at: now).first { $0.id == "a07" }
            check("same time: larger id wins (\(name))", tied.map { ProgrammeTime.clock($0.start) == "20:45" } == true)
        }

        // The first line ends at "\n" only: a "\r\n" text is not a machine line and is shown whole.
        let crlf = announcement(13, .scheduleChange, "@p1;a03;2330;-\r\nText pentru om.")
        check("CRLF text is not a programme change",
              !AnnouncementText.isProgrammeChange(crlf) && AnnouncementText.shown(crlf) == crlf.text
                && programme.applying([crlf], at: now).allSatisfy { !$0.isChanged })

        // The built-in programme is consistent: unique ids, every act on a known stage, ends after starts.
        check("demo programme: unique act ids", Set(programme.acts.map(\.id)).count == programme.acts.count)
        check("demo programme: every act on a known stage and ending after it starts",
              programme.acts.allSatisfy { programme.stage($0.stageID) != nil && $0.end > $0.start })

        // An expired announcement's change is gone.
        let expired = Announcement(id: 11, kind: .scheduleChange, text: "@p1;a01;x;-\nAnulat.",
                                   issuedAt: now.addingTimeInterval(-7200), expiresAt: now.addingTimeInterval(-60))
        check("expired change ignored", programme.applying([expired], at: now).first { $0.id == "a01" }?.isChanged == false)

        // Night times sort after 23:59.
        let night = programme.byStage(programme.applying([announcement(12, .scheduleChange, "@p1;a01;0030;-\nNoaptea.")], at: now))
        check("00:30 sorts after 23:00 and before 01:00", night.first?.acts.map(\.id) == ["a02", "a03", "a04", "a01", "a05"])

        return failures
    }
}
#endif
