#if DEBUG
import FriendFinderKit
import Foundation

/// DEBUG only, with `-FFDemoData YES` and the composer open (see `ProgrammeDemoLaunch`), for
/// screenshots of the ready-made announcements and the programme change screen. Read once, by
/// `OrganizerPresetsSection`, on the demo finder only.
///
/// - `-FFOrgPreset scheduleChange|weather|lostChild|information`: as if that button was
///   touched; `scheduleChange` opens the programme change screen.
/// - `-FFOrgProgrammeAct a03`: opens the programme change screen on that act, with
///   `-FFOrgProgrammeTime 2330` (new time), `-FFOrgProgrammeStage s2` and
///   `-FFOrgProgrammeCancelled YES` already chosen.
/// - `-FFOrgProgrammeLine @p1;a03;2330;-`: fills the composer with that change and its
///   written human text, as after "Pune în anunț".
/// - `-FFOrgConfirm YES`: then shows the send confirmation, if the draft can be sent.
struct OrganizerProgrammeDebugLaunch {
    var preset: OrganizerPreset?
    var choice: OrganizerProgrammeChoice?
    var line: String?
    var confirm = false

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
                stageID: defaults.string(forKey: "FFOrgProgrammeStage"),
                cancelled: defaults.object(forKey: "FFOrgProgrammeCancelled") == nil ? nil : defaults.bool(forKey: "FFOrgProgrammeCancelled")
            )
        }
        launch.line = defaults.string(forKey: "FFOrgProgrammeLine")
        launch.confirm = defaults.bool(forKey: "FFOrgConfirm")
        guard launch.preset != nil || launch.choice != nil || launch.line != nil else { return nil }
        return launch
    }
}

/// DEBUG only: the checks of the organizer's composer that need the app (the draft on the model,
/// a send on the demo finder). The pure ones are `OrganizerProgrammeSelfCheck.runPure()`. Runs once,
/// when organizer mode first opens, with the launch argument `-FFOrganizerProgrammeSelfCheck YES`;
/// without it nothing runs and nothing is printed. Needs no organizer code: the send check uses the
/// demo finder.
enum OrganizerComposerSelfCheck {
    @MainActor private static var done = false

    @MainActor
    static func runIfRequested(_ defaults: UserDefaults = .standard) {
        guard !done, defaults.bool(forKey: "FFOrganizerProgrammeSelfCheck") else { return }
        done = true
        setvbuf(stdout, nil, _IOLBF, 0) // Lines reach a redirected console as they are printed.
        Task { @MainActor in
            let failures = OrganizerProgrammeSelfCheck.runPure() + (await run())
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
        let finder = DemoFriendFinder(name: "Test", inGroup: true, announcesAfter: nil)
        let model = OrganizerModel(finder: finder)
        let line = "@p1;a03;2330;-"
        let human = "Corina Val începe la 23:30, nu la 21:15. Nexus Hall."

        model.useProgrammeChange(machineLine: line, humanText: human)
        check("composer kind and validity", model.draftKind == .scheduleChange && model.draftValidity == .twelveHours)
        check("composer draft is line, newline, human text", model.draftText == line + "\n" + human)
        check("composer shows the line apart", model.draftProgrammeLine == line && model.draftHumanText == human)
        check("preview shows only the human text", model.draftPreviewText == human)
        model.draftHumanText = "Corina Val cântă mai târziu."
        check("editing the human text keeps the line", model.draftText == line + "\nCorina Val cântă mai târziu.")
        model.draftHumanText = ""
        check("empty human text still a programme change", model.draftProgrammeLine == line && model.draftPreviewText == "Corina Val: începe la 23:30")
        model.useProgrammeChange(machineLine: line, humanText: human)
        check("a programme change can be sent", model.canSend)

        // A template is never sendable as it is, and a typed draft is not lost without a question.
        model.draftText = "Text scris de mine"
        check("a typed draft is a draft to lose", model.hasDraftToLose)
        for preset in OrganizerPreset.allCases where preset.template != nil {
            model.apply(preset)
            check("preset \(preset.rawValue) fills kind and a template with blanks",
                  model.draftKind == preset.kind && model.draftValidity == preset.validity
                    && model.draftText == preset.template && model.draftHasBlank)
            check("preset \(preset.rawValue) cannot be sent as it is", !model.canSend)
        }
        model.apply(.lostChild)
        check("lost child is urgent", model.draftKind == .urgent)
        model.draftText = model.draftText.replacingOccurrences(of: "«", with: "").replacingOccurrences(of: "»", with: "")
        check("markers alone gone: the text can be sent", !model.draftHasBlank && model.canSend)
        model.draftText = "Text liber"
        model.draftKind = .information
        model.apply(.scheduleChange)
        check("preset programme change fills nothing by itself", model.draftText == "Text liber" && model.draftKind == .information)
        model.draftText = ""
        check("an empty draft is nothing to lose", !model.hasDraftToLose)

        // Sending: the usual path, the whole text, kind scheduleChange.
        model.useProgrammeChange(machineLine: line, humanText: human)
        _ = finder.unlockOrganizer(code: DemoFriendFinder.organizerCode)
        await model.send()
        let sent = await firstAnnouncement(of: finder, withPrefix: line)
        check("demo send carries the whole text, kind scheduleChange",
              model.sendResult == .sent && sent?.text == line + "\n" + human && sent?.kind == .scheduleChange)
        check("demo send reads back as the same change", sent.flatMap { ProgrammeChange.parse($0)?.change } == ProgrammeChange.parse(line: line))
        check("composer empty after sending", model.draftText.isEmpty && model.draftProgrammeLine == nil)
        finder.lockOrganizer()

        model.draftKind = .scheduleChange
        model.draftText = line + "\n" + human
        model.removeProgrammeLine()
        check("removing the line keeps the human text", model.draftText == human && model.draftProgrammeLine == nil)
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
