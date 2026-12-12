#if DEBUG
import FriendFinderKit
import Foundation

/// DEBUG only, with `-FFDemoData YES` and the announcements tab open (see
/// `OrganizerDebugLaunch`), for screenshots of the ready-made announcements and the programme
/// change screen. Read once, by `OrganizerPresetsSection`, on the demo finder only.
///
/// - `-FFOrgPreset scheduleChange|weather|lostChild|information`: as if that button was
///   touched; `scheduleChange` opens the programme change screen.
/// - `-FFOrgProgrammeAct a03`: opens the programme change screen on that act, with
///   `-FFOrgProgrammeTime 2330` (new time), `-FFOrgProgrammeOtherStage YES` and
///   `-FFOrgProgrammeCancelled YES` already chosen.
/// - `-FFOrgProgrammeLine @p1;a03;2330;-`: fills the composer with that change and its
///   written human text, as after "Pune în anunț".
struct OrganizerProgrammeDebugLaunch {
    var preset: OrganizerPreset?
    var choice: OrganizerProgrammeChoice?
    var line: String?

    @MainActor private static var taken = false

    /// The launch arguments the first time it is called, `nil` afterwards or without any.
    @MainActor
    static func takeOnce(_ defaults: UserDefaults = .standard) -> OrganizerProgrammeDebugLaunch? {
        guard !taken, defaults.bool(forKey: "FFDemoData") else { return nil }
        taken = true
        var launch = OrganizerProgrammeDebugLaunch()
        launch.preset = defaults.string(forKey: "FFOrgPreset").flatMap(OrganizerPreset.init(rawValue:))
        if let actID = defaults.string(forKey: "FFOrgProgrammeAct") {
            launch.choice = OrganizerProgrammeChoice(
                actID: actID,
                time: defaults.string(forKey: "FFOrgProgrammeTime").flatMap { ProgrammeTime.festivalMinutes(hhmm: $0) },
                otherStage: defaults.bool(forKey: "FFOrgProgrammeOtherStage"),
                cancelled: defaults.bool(forKey: "FFOrgProgrammeCancelled")
            )
        }
        launch.line = defaults.string(forKey: "FFOrgProgrammeLine")
        guard launch.preset != nil || launch.choice != nil || launch.line != nil else { return nil }
        return launch
    }
}

/// DEBUG only: checks the programme-change encoder against the parser, in place of unit tests,
/// and prints one `PASS` or `FAIL` line per check. Runs once, when organizer mode first opens,
/// with the launch argument `-FFOrganizerProgrammeSelfCheck YES`; without it nothing runs and
/// nothing is printed. Needs no organizer code: the send check uses the demo finder.
enum OrganizerProgrammeSelfCheck {
    @MainActor private static var done = false

    @MainActor
    static func runIfRequested(_ defaults: UserDefaults = .standard) {
        guard !done, defaults.bool(forKey: "FFOrganizerProgrammeSelfCheck") else { return }
        done = true
        Task { @MainActor in
            let failures = await run()
            print("ORGANIZER PROGRAMME SELF-CHECK \(failures == 0 ? "PASS" : "FAIL"): \(failures) failure(s)")
        }
    }

    /// Returns the number of failed checks.
    @MainActor
    static func run() async -> Int {
        var failures = 0
        func check(_ name: String, _ ok: Bool) {
            print("\(ok ? "PASS" : "FAIL") \(name)")
            if !ok { failures += 1 }
        }
        let programme = Programme.demo

        // The four vectors of the specification, encoded, parsed back and written in full.
        let vectors: [(ProgrammeChange, String, String)] = [
            (ProgrammeChange(actID: "a03", start: .at(23 * 60 + 30), stageID: nil), "@p1;a03;2330;-",
             "Corina Val începe la 23:30, nu la 21:15. Scena Principală."),
            (ProgrammeChange(actID: "a05", start: .cancelled, stageID: nil), "@p1;a05;x;-",
             "DJ Faleză nu mai cântă în seara asta."),
            (ProgrammeChange(actID: "a02", start: .at(21 * 60), stageID: "s2"), "@p1;a02;2100;s2",
             "Orchestra Farului se mută pe Scena Plajă, la 21:00."),
            (ProgrammeChange(actID: "a04", start: .unchanged, stageID: "s1"), "@p1;a04;-;s1",
             "Marea Neagră Sound se mută pe Scena Principală, tot la 23:00."),
        ]
        for (change, line, human) in vectors {
            let encoded = OrganizerProgrammeEncoder.machineLine(change)
            check("encode \(line)", encoded == line)
            check("parse back \(line)", encoded.flatMap { ProgrammeChange.parse(line: $0) } == change)
            let text = OrganizerProgrammeEncoder.announcementText(change)
            check("full text \(line)", text == line + "\n" + human)
            print("  TEXT \(String(reflecting: text ?? "nil"))")
            let sent = Announcement(id: 1, kind: .scheduleChange, text: text ?? "", issuedAt: Date(),
                                    expiresAt: Date().addingTimeInterval(3600))
            let parsed = ProgrammeChange.parse(sent)
            check("announcement \(line) reads back with its human text", parsed?.change == change && parsed?.humanText == human)
        }

        // Every act, a few times across the festival day, both stages or none, and cancelled.
        let times = [6 * 60, 18 * 60, 21 * 60 + 15, 23 * 60 + 30, 24 * 60, 24 * 60 + 30, 24 * 60 + 5 * 60 + 59]
        let starts: [ProgrammeChange.Start] = [.unchanged] + times.map { .at($0) }
        let stageIDs: [String?] = [nil] + programme.stages.map { Optional($0.id) }
        var longest = 0
        for act in programme.acts {
            var count = 0
            var bad: [String] = []
            var changes = [ProgrammeChange(actID: act.id, start: .cancelled, stageID: nil)]
            for start in starts {
                for stageID in stageIDs where start != .unchanged || stageID != nil {
                    changes.append(ProgrammeChange(actID: act.id, start: start, stageID: stageID))
                }
            }
            for change in changes {
                count += 1
                guard let line = OrganizerProgrammeEncoder.machineLine(change),
                      ProgrammeChange.parse(line: line) == change,
                      let text = OrganizerProgrammeEncoder.announcementText(change),
                      text.hasPrefix(line + "\n"),
                      AnnouncementBudget.remaining(text) >= 0 else {
                    bad.append("\(change)")
                    continue
                }
                longest = max(longest, AnnouncementBudget.bytes(text))
            }
            check("round trip \(act.id): \(count) changes\(bad.isEmpty ? "" : ", failed: \(bad)")", bad.isEmpty)
        }
        check("longest full text \(longest) bytes fits \(AnnouncementBudget.maximumBytes)", longest <= AnnouncementBudget.maximumBytes)

        // What the encoder refuses, because the parser would refuse it or read something else.
        let refused: [(String, ProgrammeChange)] = [
            ("nothing changed", ProgrammeChange(actID: "a03", start: .unchanged, stageID: nil)),
            ("cancelled with a stage", ProgrammeChange(actID: "a05", start: .cancelled, stageID: "s2")),
            ("unknown act", ProgrammeChange(actID: "zz9", start: .at(23 * 60), stageID: nil)),
            ("unknown stage", ProgrammeChange(actID: "a03", start: .unchanged, stageID: "s9")),
            ("05:59 as day time", ProgrammeChange(actID: "a03", start: .at(5 * 60 + 59), stageID: nil)),
            ("06:00 the next morning", ProgrammeChange(actID: "a03", start: .at(30 * 60), stageID: nil)),
        ]
        for (name, change) in refused {
            check("refuse \(name)", OrganizerProgrammeEncoder.machineLine(change) == nil)
        }
        check("clock 00:30 is festival 24:30", OrganizerProgrammeEncoder.festivalMinutes(hour: 0, minute: 30) == 24 * 60 + 30)
        check("clock 06:00 is festival 06:00", OrganizerProgrammeEncoder.festivalMinutes(hour: 6, minute: 0) == 6 * 60)

        // The composer: one draft string, counted whole, sent on the usual path.
        let finder = DemoFriendFinder(name: "Test", inGroup: true, announcesAfter: nil)
        let model = OrganizerModel(finder: finder)
        let line = "@p1;a03;2330;-"
        let human = "Corina Val începe la 23:30, nu la 21:15. Scena Principală."
        model.useProgrammeChange(machineLine: line, humanText: human)
        check("composer kind and validity", model.draftKind == .scheduleChange && model.draftValidity == .twelveHours)
        check("composer draft is line, newline, human text", model.draftText == line + "\n" + human)
        check("composer shows the line apart", model.draftProgrammeLine == line && model.draftHumanText == human)
        check("budget counts line and newline",
              model.draftRemaining == AnnouncementBudget.maximumBytes - (line.utf8.count + 1 + human.utf8.count))
        check("preview shows only the human text", model.draftPreviewText == human)
        model.draftHumanText = "Corina Val cântă mai târziu."
        check("editing the human text keeps the line", model.draftText == line + "\nCorina Val cântă mai târziu.")
        model.draftHumanText = ""
        check("empty human text still a programme change", model.draftProgrammeLine == line && model.draftPreviewText == "Corina Val: începe la 23:30")
        model.useProgrammeChange(machineLine: line, humanText: human)
        _ = finder.unlockOrganizer(code: DemoFriendFinder.organizerCode)
        await model.send()
        let sent = await firstAnnouncement(of: finder, withPrefix: line)
        check("demo send carries the whole text, kind scheduleChange",
              model.sendResult == .sent && sent?.text == line + "\n" + human && sent?.kind == .scheduleChange)
        check("demo send reads back as the same change", sent.flatMap { ProgrammeChange.parse($0)?.change } == vectors[0].0)
        check("composer empty after sending", model.draftText.isEmpty && model.draftProgrammeLine == nil)
        finder.lockOrganizer()

        model.draftKind = .scheduleChange
        model.draftText = line + "\n" + human
        model.removeProgrammeLine()
        check("removing the line keeps the human text", model.draftText == human && model.draftProgrammeLine == nil)
        model.apply(.weather)
        check("preset weather", model.draftKind == .weather && model.draftText == OrganizerStrings.presetWeatherText && model.draftValidity == .hour)
        model.apply(.lostChild)
        check("preset lost child is urgent", model.draftKind == .urgent && model.draftRemaining >= 0)
        model.apply(.information)
        check("preset information", model.draftKind == .information && model.draftValidity == .threeHours)
        model.draftText = "Text liber"
        model.apply(.scheduleChange)
        check("preset programme change fills nothing by itself", model.draftText == "Text liber" && model.draftKind == .information)
        model.draftKind = .information
        model.draftText = line + "\nNu e schimbare de program."
        check("a machine line in another kind is plain text", model.draftProgrammeLine == nil && model.draftHumanText == model.draftText)

        return failures
    }

    @MainActor
    private static func firstAnnouncement(of finder: DemoFriendFinder, withPrefix prefix: String) async -> Announcement? {
        for await list in finder.announcements {
            return list.first { $0.text.hasPrefix(prefix) }
        }
        return nil
    }
}
#endif
