import FriendFinderKit
import SwiftUI

// Connects the ACUM card to the organizer's existing composers: the offer form and the
// announcement composer, prefilled. Nothing is sent from here.

extension View {
    /// `open` shows the announcements screen, which holds both composers.
    func regieAlerts(model: OrganizerModel, store: RegieStore, open: @escaping () -> Void) -> some View {
        environment(\.regieAlertOpen) { action in
            switch action {
            case let .offer(name):
                var draft = OfferDraft(text: RegieAlertStrings.offerText(name))
                if let place = model.places.places.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                    draft.placeChoice = .venue(place.id)
                } else if name.utf8.count <= Offer.maximumLabelBytes {
                    draft.placeChoice = .custom
                    draft.customPlace = name
                }
                model.offerDraft = draft
            case let .announcement(text):
                model.offerDraft = nil
                model.draftKind = .information
                model.draftText = text
                model.draftIsFromTemplate = false
            }
            model.sendResult = nil
            open()
        }
        #if DEBUG
        .task { RegieAlertDebugLaunch.apply(to: store) }
        #endif
    }
}

#if DEBUG
/// `-FFDemoData YES -FFOrgAlertsAt <minute>`: the Regie's LIVE page at that minute of the second
/// day. `1350` (22:30) fires two alerts: a bar to redirect and the food court to fill.
enum RegieAlertDebugLaunch {
    private static var done = false
    @MainActor static func apply(to store: RegieStore) {
        guard !done else { return }
        done = true
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: "FFDemoData"), defaults.object(forKey: "FFOrgAlertsAt") != nil else { return }
        store.dayIndex = 1
        store.seek(to: Double(defaults.integer(forKey: "FFOrgAlertsAt")))
    }
}
#endif
