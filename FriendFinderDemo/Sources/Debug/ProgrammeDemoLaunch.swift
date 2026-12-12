#if DEBUG
import FriendFinderKit
import Foundation

/// DEBUG only, with `-FFDemoData YES` (see `DemoLaunch`), for screenshots of the programme:
///
/// - `-FFDemoProgramme YES`: opens the "Program" page.
/// - `-FFDemoProgrammeChanges YES`: 2 s after launch "the organizer" sends programme changes,
///   one after the other: one with an invalid machine line (shown whole, as plain text), the
///   four accepted vectors of the specification, and `@p1;a09;-;s1`, because `@p1;a04;-;s1`
///   names the stage a04 is already on and so moves nothing. The last one leaves its banner.
enum ProgrammeDemoLaunch {
    static let changes = [
        "@p1;a03;2530;-\nOra din acest anunț e greșită, așa că îl vezi întreg.",
        "@p1;a04;-;s1\nMarea Neagră Sound rămâne pe Scena Principală.",
        "@p1;a05;x;-\nDJ Faleză nu mai cântă în seara asta.",
        "@p1;a02;2100;s2\nOrchestra Farului cântă la 21:00 pe Scena Plajă.",
        "@p1;a09;-;s1\nNisip Fin se mută pe Scena Principală, la aceeași oră.",
        "@p1;a03;2330;-\nCorina Val începe la 23:30, nu la 21:15.",
    ]

    @MainActor
    static func prepare(_ model: AppModel, defaults: UserDefaults = .standard) {
        guard defaults.bool(forKey: "FFDemoData") else { return }
        if defaults.bool(forKey: "FFDemoProgramme") {
            Task { @MainActor [weak model] in
                try? await Task.sleep(for: .seconds(1))
                model?.showsProgramme = true
            }
        }
        if defaults.bool(forKey: "FFDemoProgrammeChanges"), let demo = model.finder as? DemoFriendFinder {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                for text in changes {
                    demo.announceNow(kind: .scheduleChange, text: text)
                    try? await Task.sleep(for: .milliseconds(200))
                }
            }
        }
    }
}
#endif
