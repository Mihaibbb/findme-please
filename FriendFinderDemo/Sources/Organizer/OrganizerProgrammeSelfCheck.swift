#if DEBUG
import FriendFinderKit
import Foundation

/// DEBUG only: checks the organizer's programme-change encoder against the parser and against the
/// programme page's own computation, and the rules for the ready-made announcements, in place of
/// unit tests. Prints one `PASS` or `FAIL` line per check. Pure: `scripts/programme-harness.sh`
/// runs it on a Mac; the app runs it, together with `OrganizerComposerSelfCheck`, with the launch
/// argument `-FFOrganizerProgrammeSelfCheck YES`.
enum OrganizerProgrammeSelfCheck {
    /// Returns the number of failed checks.
    static func runPure() -> Int {
        var failures = 0
        func check(_ name: String, _ ok: Bool) {
            print("\(ok ? "PASS" : "FAIL") \(name)")
            if !ok { failures += 1 }
        }
        let programme = Programme.demo
        let now = Date()
        func builtIn(_ id: String) -> ScheduledAct {
            programme.applying([], at: now).first { $0.id == id }!
        }
        func announcement(_ id: UInt64, _ text: String, minutesAgo: Double) -> Announcement {
            let issued = now.addingTimeInterval(-minutesAgo * 60)
            return Announcement(id: id, kind: .scheduleChange, text: text, issuedAt: issued, expiresAt: issued.addingTimeInterval(3600))
        }
        func shown(_ list: [Announcement], _ id: String) -> ScheduledAct {
            programme.applying(list, at: now).first { $0.id == id }!
        }

        // The four vectors of the format, from the built-in programme: line, whole text.
        let vectors: [(ProgrammeChange, String, String)] = [
            (ProgrammeChange(actID: "a03", start: .at(23 * 60 + 30), stageID: nil), "@p1;a03;2330;-",
             "Corina Val începe la 23:30, nu la 21:15. Nexus Hall."),
            (ProgrammeChange(actID: "a05", start: .cancelled, stageID: nil), "@p1;a05;x;-",
             "DJ Faleză nu mai cântă în seara asta."),
            (ProgrammeChange(actID: "a02", start: .at(21 * 60), stageID: "s2"), "@p1;a02;2100;s2",
             "Orchestra Farului se mută pe Glow LED 360, la 21:00."),
            (ProgrammeChange(actID: "a04", start: .unchanged, stageID: "s3"), "@p1;a04;-;s3",
             "Marea Neagră Sound se mută pe Aura Lounge, tot la 23:00."),
        ]
        for (change, line, human) in vectors {
            let act = programme.act(change.actID)!
            let target = ProgrammeTarget(applying: change, to: act)
            check("target of \(line) encodes to the same change", OrganizerProgrammeEncoder.change(for: target) == change)
            check("encode \(line)", OrganizerProgrammeEncoder.machineLine(for: target) == line)
            check("parse back \(line)", ProgrammeChange.parse(line: line) == change)
            let text = OrganizerProgrammeEncoder.announcementText(for: target, current: builtIn(act.id))
            check("full text \(line)", text == line + "\n" + human)
            let sent = announcement(1, text ?? "", minutesAgo: 1)
            let parsed = ProgrammeChange.parse(sent)
            check("announcement \(line) reads back with its human text", parsed?.change == change && parsed?.humanText == human)
        }

        // Every act, a few times across the festival day, on every stage, and cancelled: the line
        // is read back by the parser, and the page then shows exactly the target state.
        let times = [6 * 60, 18 * 60, 21 * 60 + 15, 23 * 60 + 30, 24 * 60, 24 * 60 + 30, 24 * 60 + 5 * 60 + 59]
        var longest = 0
        for act in programme.acts {
            var count = 0
            var bad: [String] = []
            var targets = [ProgrammeTarget(actID: act.id, isCancelled: true, start: act.start, stageID: act.stageID)]
            for stage in programme.stages {
                for start in times + [act.start] {
                    targets.append(ProgrammeTarget(actID: act.id, isCancelled: false, start: start, stageID: stage.id))
                }
            }
            for target in targets {
                count += 1
                // From the built-in state a target that equals it has no new text, but its line still
                // exists (the way back), so its text is checked from another state.
                let from = target.changesNothing(of: builtIn(act.id))
                    ? ScheduledAct(original: act, stageID: act.stageID, start: act.start + 15, end: act.end + 15, isCancelled: false, updatedAt: now)
                    : builtIn(act.id)
                guard let line = OrganizerProgrammeEncoder.machineLine(for: target),
                      let text = OrganizerProgrammeEncoder.announcementText(for: target, current: from),
                      text.hasPrefix(line + "\n"),
                      AnnouncementBudget.remaining(text) >= 0,
                      let change = ProgrammeChange.parse(line: line) else {
                    bad.append("\(target)")
                    continue
                }
                let result = shown([announcement(5, text, minutesAgo: 1)], act.id)
                let matches = target.isCancelled
                    ? result.isCancelled
                    : (!result.isCancelled && result.start == target.start && result.stageID == target.stageID)
                if !matches || !result.isChanged || change.actID != act.id { bad.append("\(target)") }
                longest = max(longest, AnnouncementBudget.bytes(text))
            }
            check("round trip \(act.id): \(count) targets\(bad.isEmpty ? "" : ", failed: \(bad)")", bad.isEmpty)
        }
        check("longest full text \(longest) bytes fits \(AnnouncementBudget.maximumBytes)", longest <= AnnouncementBudget.maximumBytes)

        // A second change to the same act, composed from the programme as it stands: the first
        // change is kept. (Composed from the built-in programme, as a delta, it would be undone.)
        let first = announcement(10, OrganizerProgrammeEncoder.announcementText(
            for: ProgrammeTarget(actID: "a03", isCancelled: false, start: 23 * 60 + 30, stageID: "s1"),
            current: builtIn("a03")) ?? "", minutesAgo: 10)
        check("first change applies", shown([first], "a03").start == 23 * 60 + 30 && shown([first], "a03").stageID == "s1")
        let afterFirst = shown([first], "a03")
        let toStage2 = ProgrammeTarget(actID: "a03", isCancelled: false, start: afterFirst.start, stageID: "s2")
        let secondText = OrganizerProgrammeEncoder.announcementText(for: toStage2, current: afterFirst) ?? ""
        let second = announcement(11, secondText, minutesAgo: 1)
        check("second change writes the whole state: time 23:30 stays", secondText.hasPrefix("@p1;a03;2330;s2\n"))
        check("second change on the same act keeps the first one's time",
              shown([first, second], "a03").start == 23 * 60 + 30 && shown([first, second], "a03").stageID == "s2")
        let delta = announcement(12, "@p1;a03;-;s2\nSchimbare scrisă doar ca diferență.", minutesAgo: 0.5)
        check("a delta line from the built-in programme would undo the first change",
              shown([first, delta], "a03").start == programme.act("a03")!.start)
        check("humanText of the second change says it moves, with the time of now",
              OrganizerProgrammeEncoder.humanText(for: toStage2, current: afterFirst) == "Corina Val se mută pe Glow LED 360, tot la 23:30.")
        let retime = OrganizerProgrammeEncoder.humanText(
            for: ProgrammeTarget(actID: "a03", isCancelled: false, start: 23 * 60 + 45, stageID: "s1"), current: afterFirst)
        check("a new time is told against the time shown now, not the built-in one",
              retime == "Corina Val începe la 23:45, nu la 23:30. Nexus Hall.")

        // The way back to the built-in programme, and the way back from "cancelled".
        let backTarget = ProgrammeTarget(actID: "a03", isCancelled: false, start: programme.act("a03")!.start, stageID: "s1")
        let backLine = OrganizerProgrammeEncoder.machineLine(for: backTarget)
        check("back to the built-in programme writes its start out", backLine == "@p1;a03;2115;-")
        let back = announcement(13, (backLine ?? "") + "\nNimic.", minutesAgo: 0.2)
        let backShown = shown([first, second, back], "a03")
        check("back to the built-in programme is what the page shows",
              backShown.start == programme.act("a03")!.start && backShown.stageID == "s1" && !backShown.isCancelled && backShown.isChanged)
        let cancelledAct = shown([announcement(14, "@p1;a05;x;-\nAnulat.", minutesAgo: 2)], "a05")
        let resumeTarget = ProgrammeTarget(actID: "a05", isCancelled: false, start: cancelledAct.start, stageID: cancelledAct.stageID)
        check("resuming a cancelled act has its own sentence",
              OrganizerProgrammeEncoder.humanText(for: resumeTarget, current: cancelledAct) == "DJ Faleză cântă totuși, la 01:00, pe Nexus Hall.")
        check("nothing to say when the target is what the page shows",
              OrganizerProgrammeEncoder.humanText(for: ProgrammeTarget(afterFirst), current: afterFirst) == nil
                && OrganizerProgrammeEncoder.humanText(for: ProgrammeTarget(cancelledAct), current: cancelledAct) == nil)

        // What the encoder refuses, because the parser would refuse it or read something else.
        let refusedChanges: [(String, ProgrammeChange)] = [
            ("nothing changed", ProgrammeChange(actID: "a03", start: .unchanged, stageID: nil)),
            ("cancelled with a stage", ProgrammeChange(actID: "a05", start: .cancelled, stageID: "s2")),
            ("unknown act", ProgrammeChange(actID: "zz9", start: .at(23 * 60), stageID: nil)),
            ("unknown stage", ProgrammeChange(actID: "a03", start: .unchanged, stageID: "s9")),
            ("05:59 as day time", ProgrammeChange(actID: "a03", start: .at(5 * 60 + 59), stageID: nil)),
            ("06:00 the next morning", ProgrammeChange(actID: "a03", start: .at(30 * 60), stageID: nil)),
        ]
        for (name, change) in refusedChanges {
            check("refuse \(name)", OrganizerProgrammeEncoder.machineLine(change) == nil)
        }
        check("refuse a target on an unknown stage",
              OrganizerProgrammeEncoder.machineLine(for: ProgrammeTarget(actID: "a03", isCancelled: false, start: 23 * 60, stageID: "s9")) == nil)
        check("clock 00:30 is festival 24:30", OrganizerProgrammeEncoder.festivalMinutes(hour: 0, minute: 30) == 24 * 60 + 30)
        check("clock 06:00 is festival 06:00", OrganizerProgrammeEncoder.festivalMinutes(hour: 6, minute: 0) == 6 * 60)

        // The draft is one string; its line and human part are read apart, and counted whole.
        let line = "@p1;a03;2330;-"
        let human = "Corina Val începe la 23:30, nu la 21:15. Nexus Hall."
        let draft = OrganizerProgrammeEncoder.announcementText(machineLine: line, humanText: human)
        check("draft is line, newline, human text", draft == line + "\n" + human)
        check("the line is found at the start of the draft", OrganizerProgrammeEncoder.leadingMachineLine(of: draft) == line)
        check("the human part is what follows the line", OrganizerProgrammeEncoder.humanPart(of: draft, machineLine: line) == human)
        check("the preview is the human text", OrganizerProgrammeEncoder.preview(of: draft, machineLine: line) == human)
        check("an empty human part is described by the phone's sentence",
              OrganizerProgrammeEncoder.preview(of: line + "\n", machineLine: line) == "Corina Val: începe la 23:30")
        check("no line: the preview is the whole draft, trimmed",
              OrganizerProgrammeEncoder.preview(of: "  Text liber \n", machineLine: nil) == "Text liber")
        check("a draft that is not a machine line has no line",
              OrganizerProgrammeEncoder.leadingMachineLine(of: "@p1;a03;2530;-\nOra e greșită.") == nil)
        check("the budget counts the line and the newline",
              AnnouncementBudget.remaining(draft) == AnnouncementBudget.maximumBytes - (line.utf8.count + 1 + human.utf8.count))

        // Ready-made announcements: never sendable as they are.
        let templates = [("weather", OrganizerPresetText.weather), ("lost child", OrganizerPresetText.lostChild),
                         ("information", OrganizerPresetText.information)]
        for (name, template) in templates {
            check("template \(name) has blanks", OrganizerPresetText.hasBlank(template))
            check("template \(name) cannot be sent as it is", !OrganizerPresetText.maySend(template, fromTemplate: true))
            check("template \(name) fits the byte budget", AnnouncementBudget.remaining(template) >= 0)
            let filled = fillBlanks(of: template, with: "ceva")
            check("template \(name) can be sent once every blank is replaced", !OrganizerPresetText.hasBlank(filled) && OrganizerPresetText.maySend(filled, fromTemplate: true))
            check("template \(name) is still blocked with one blank left",
                  !OrganizerPresetText.maySend(filled + " «încă unul»", fromTemplate: true))
        }
        check("a half of a blank still blocks a template", !OrganizerPresetText.maySend("Text cu o jumătate de semn »", fromTemplate: true))
        check("a free text with « or » may be sent", OrganizerPresetText.maySend("Intrarea «Nord» e deschisă.", fromTemplate: false))
        check("a plain text may be sent", OrganizerPresetText.maySend("Apă gratuită la punctul medical.", fromTemplate: false))
        check("an empty text may not be sent", !OrganizerPresetText.maySend("   \n", fromTemplate: false))
        check("a text over the budget may not be sent", !OrganizerPresetText.maySend(String(repeating: "a", count: 305), fromTemplate: false))
        check("a text of exactly the budget may be sent", OrganizerPresetText.maySend(String(repeating: "a", count: 304), fromTemplate: false))
        check("no template carries an invented specific that stays after filling the blanks",
              !templates.contains { fillBlanks(of: $0.1, with: "").contains("tricou") || fillBlanks(of: $0.1, with: "").contains("6 ani") })

        return failures
    }

    /// `text` with every « … » (and the markers) replaced by `word`.
    private static func fillBlanks(of text: String, with word: String) -> String {
        var result = ""
        var inBlank = false
        for character in text {
            if character == OrganizerPresetText.blankOpen {
                inBlank = true
                result += word
            } else if character == OrganizerPresetText.blankClose {
                inBlank = false
            } else if !inBlank {
                result.append(character)
            }
        }
        return result
    }
}
#endif
