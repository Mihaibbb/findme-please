#if DEBUG
import FriendFinderKit
import SwiftUI

/// DEBUG only: puts organizer mode in a given state for screenshots, from launch arguments read
/// by `OrganizerEntryView`. Only acts on the demo finder (`-FFDemoData YES`).
///
/// - `-FFOrgUnlocked YES`: unlocks with the demo code.
/// - `-FFOrgTab dashboard|places|announcements`: opens that tab.
/// - `-FFOrgSheet addPlace|editPlace`: opens the place editor, new or on the busiest place.
/// - `-FFOrgDraft <text>`, `-FFOrgKind information|scheduleChange|weather|urgent`,
///   `-FFOrgValidity 30|60|180|720`: fills the composer.
/// - `-FFOrgSheet sponsor`: opens the announcement composer with the "Ofertă sponsor" preset (use
///   with `-FFDemoOrganizer YES -FFOrgSection tools`, which opens the organizer).
/// - `-FFOrgRules YES`: opens the list of Regie rules (UNELTE).
/// - `-FFOrgOffer YES`: opens the offer template, filled with a demo offer at the first place;
///   `-FFOrgOfferGroup YES` makes it a group offer for at least 4.
/// - `-FFOrgConfirm YES`: shows the send confirmation.
/// - `-FFOrgSend YES`: sends the draft, to show the line after sending.
/// - `-FFOrgStatsFail YES`: the dashboard's refreshes after the first fail (pull to refresh).
/// - `-FFOrgOffline YES`: after the first statistics arrive the phone loses the internet and
///   every later refresh fails, as without signal; announcements still go over Bluetooth.
/// - `-FFOrgScroll inForce|send|zones|local`: scrolls the announcements tab to the ones in
///   force or to the send button, or the dashboard to the busiest zones or to what is known
///   over Bluetooth.
/// - `-FFOrgShow YES`: with `organizerDebugSheet(finder:)` on the root view, presents this
///   screen in a sheet at launch.
struct OrganizerDebugLaunch {
    var unlocked = false
    var tab: OrganizerTab?
    var sheet: String?
    var draft: String?
    var kind: AnnouncementKind?
    var validity: AnnouncementValidity?
    var offer = false
    var offerGroup = false
    var confirm = false
    var send = false
    var statsFail = false
    var offline = false
    var scroll: String?
    /// Applied once, the first time the entry view appears.
    private var applied = false

    static var showsAtLaunch: Bool {
        let defaults = UserDefaults.standard
        return defaults.bool(forKey: "FFDemoData") && defaults.bool(forKey: "FFOrgShow")
    }

    static func fromArguments(_ defaults: UserDefaults = .standard) -> OrganizerDebugLaunch? {
        guard defaults.bool(forKey: "FFDemoData") else { return nil }
        var launch = OrganizerDebugLaunch()
        launch.unlocked = defaults.bool(forKey: "FFOrgUnlocked")
        launch.tab = defaults.string(forKey: "FFOrgTab").flatMap(OrganizerTab.init(rawValue:))
        launch.sheet = defaults.string(forKey: "FFOrgSheet")
        launch.draft = defaults.string(forKey: "FFOrgDraft")
        launch.kind = switch defaults.string(forKey: "FFOrgKind") {
        case "information": .information
        case "scheduleChange": .scheduleChange
        case "weather": .weather
        case "urgent": .urgent
        default: nil
        }
        launch.validity = AnnouncementValidity(rawValue: defaults.integer(forKey: "FFOrgValidity"))
        launch.offer = defaults.bool(forKey: "FFOrgOffer")
        launch.offerGroup = defaults.bool(forKey: "FFOrgOfferGroup")
        launch.confirm = defaults.bool(forKey: "FFOrgConfirm")
        launch.send = defaults.bool(forKey: "FFOrgSend")
        launch.statsFail = defaults.bool(forKey: "FFOrgStatsFail")
        launch.offline = defaults.bool(forKey: "FFOrgOffline")
        launch.scroll = defaults.string(forKey: "FFOrgScroll")
        return launch
    }

    @MainActor
    mutating func apply(to model: OrganizerModel) {
        guard !applied, model.finder is DemoFriendFinder else { return }
        applied = true
        if unlocked { _ = model.finder.unlockOrganizer(code: DemoFriendFinder.organizerCode) }
        if let tab { model.tab = tab }
        if let draft { model.draftText = draft }
        if let kind { model.draftKind = kind }
        if let validity { model.draftValidity = validity }
        model.debugStatsFailAfterFirst = statsFail
        let offer = offer
        let offerGroup = offerGroup
        let sheet = sheet
        let confirm = confirm
        let send = send
        let statsFail = statsFail
        let offline = offline
        Task { @MainActor [weak model] in
            // After the first places, position and layout, so sheets and alerts can present.
            try? await Task.sleep(for: .milliseconds(800))
            guard let model else { return }
            if offer {
                var draft = OfferDraft(
                    text: offerGroup ? "4 beri pentru grupul tău, a patra e gratis." : "2 la 1 la bere, cât ține numărătoarea.",
                    isGroup: offerGroup
                )
                if let place = model.places.places.first(where: { $0.name == "Bar Universitate" }) ?? model.places.places.first {
                    draft.placeChoice = .venue(place.id)
                }
                model.offerDraft = draft
            }
            switch sheet {
            case "addPlace": model.placeEditor = .new
            case "editPlace": model.placeEditor = model.places.places.first.map { .edit($0) }
            case "sponsor":
                model.openSponsorOffer()
                // The Regie opens its announcements screen, where the offer form is shown.
                model.tab = .announcements
            default: break
            }
            if confirm { model.confirmsSend = true }
            if send { await model.send() }
            if offline {
                await model.refreshStats()
                (model.finder as? DemoFriendFinder)?.setInternetReachable(false)
                model.debugStatsFailAfterFirst = true
                try? await Task.sleep(for: .milliseconds(300))
                await model.refreshStats()
            }
            if statsFail {
                // A second refresh, which fails, without waiting 30 s.
                try? await Task.sleep(for: .seconds(2))
                await model.refreshStats()
            }
        }
    }
}

private struct OrganizerDebugSheet: ViewModifier {
    let finder: any FriendFinder
    @State private var shown = OrganizerDebugLaunch.showsAtLaunch

    func body(content: Content) -> some View {
        content.sheet(isPresented: $shown) {
            OrganizerEntryView(finder: finder)
        }
    }
}

extension View {
    /// DEBUG only: presents organizer mode in a sheet at launch with `-FFOrgShow YES`, for
    /// screenshots before the user screens offer their own way in.
    func organizerDebugSheet(finder: any FriendFinder) -> some View {
        modifier(OrganizerDebugSheet(finder: finder))
    }
}
#endif
