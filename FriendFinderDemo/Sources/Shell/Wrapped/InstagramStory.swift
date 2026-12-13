import Foundation
import UIKit

// "Pune la story": the recap card as the background of an Instagram story, by Instagram's
// documented way for other apps (Sharing to Stories): the 1080 x 1920 PNG goes on the general
// pasteboard under `com.instagram.sharedSticker.backgroundImage`, with a short expiry, and the
// app opens `instagram-stories://share?source_application=<Meta app id>`. A story cannot carry a
// caption from another app, so the festival's name and the hashtag are printed on the image.
//
// `InstagramStory.Payload` is the pure part (what goes on the pasteboard and which URL opens);
// `share` is the UIKit call. When Instagram is not installed, or refuses the scheme, `open`
// reports failure and the caller shows the system share sheet at once.

enum InstagramStory {
    static let pasteboardKey = "com.instagram.sharedSticker.backgroundImage"
    static let scheme = "instagram-stories"
    /// How long the image stays on the pasteboard if Instagram never takes it.
    static let expiry: TimeInterval = 5 * 60

    struct Payload: Equatable {
        let items: [[String: Data]]
        let url: URL
        let expiry: TimeInterval
    }

    /// The Meta app id of the host app, from `FFInstagramAppID` in Info.plist (fed by
    /// `FF_INSTAGRAM_APP_ID` in the xcconfig). Without one, the bundle identifier is used, as
    /// Instagram's documentation allows.
    static func sourceApplication(bundle: Bundle = .main) -> String {
        let configured = (bundle.object(forInfoDictionaryKey: "FFInstagramAppID") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return configured.isEmpty ? (bundle.bundleIdentifier ?? "") : configured
    }

    static func payload(png: Data, source: String) -> Payload? {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "share"
        components.queryItems = [URLQueryItem(name: "source_application", value: source)]
        guard let url = components.url else { return nil }
        return Payload(items: [[pasteboardKey: png]], url: url, expiry: expiry)
    }

    /// Puts the card on the pasteboard and opens Instagram's story composer. `completion` gets
    /// `false` when Instagram did not open (not installed, scheme refused, no PNG): the caller
    /// then falls back to the system share sheet. Always called on the main actor.
    @MainActor
    static func share(image: UIImage, completion: @escaping @MainActor (Bool) -> Void) {
        guard let png = image.pngData(), let payload = payload(png: png, source: sourceApplication()) else {
            completion(false)
            return
        }
        UIPasteboard.general.setItems(payload.items, options: [.expirationDate: Date().addingTimeInterval(payload.expiry)])
        UIApplication.shared.open(payload.url, options: [:]) { opened in
            Task { @MainActor in completion(opened) }
        }
    }
}
