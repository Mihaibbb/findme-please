#if DEBUG
import FriendFinderKit
import Foundation

/// DEBUG only, with `-FFDemoData YES` (see `DemoLaunch`), for screenshots of the offers:
///
/// - `-FFDemoOffers YES`: opens the Anunțuri tab and, 2 s after launch, "the organizer" sends four
///   offers (the last, a partner's advert for the food court, shows first), written as the organizer's phone writes them: one for anyone at Bar Universitate
///   (15 minutes), a group offer for 4 at Scena principală (30 minutes) and a group offer for 8
///   at a place the organizer typed (60 minutes). The demo group is smaller than 8.
/// - `-FFDemoOfferShort YES`: adds an offer of 1 minute, to watch one end.
enum OfferDemoLaunch {
    static let offers = [
        "@o1;p:a000000000000002;15;-\n2 la 1 la bere la Bar Universitate, cât ține numărătoarea.",
        "@o1;p:a000000000000001;30;g4\n4 beri pentru grupul tău, a patra e gratis, la Scena principală.",
        "@o1;t:Standul de la intrare;60;g8\n8 limonade pentru grup, două sunt gratis. Adu-ți prietenii.",
        // Sent last, so it is the newest and the first card: a partner's advert for the food court.
        "@o1;p:a000000000000003;15;-\nPartener: Meniu crispy cu 50% reducere la Cartofiserie.",
    ]

    @MainActor
    static func prepare(_ model: AppModel, defaults: UserDefaults = .standard) {
        guard defaults.bool(forKey: "FFDemoData"), defaults.bool(forKey: "FFDemoOffers"),
              let demo = model.finder as? DemoFriendFinder else { return }
        let short = defaults.bool(forKey: "FFDemoOfferShort")
        Task { @MainActor [weak model] in
            try? await Task.sleep(for: .seconds(1))
            model?.selectedTab = .announcements
            try? await Task.sleep(for: .seconds(1))
            for text in offers + (short ? ["@o1;-;1;-\nOfertă de un minut: dispare singură."] : []) {
                // The list is newest first, in whole seconds: the partner's advert, sent last,
                // needs a later second than the others to be the first card.
                if text.hasPrefix("@o1;p:a000000000000003;15;-") { try? await Task.sleep(for: .milliseconds(1100)) }
                demo.announceNow(kind: .information, text: text)
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }
}
#endif
