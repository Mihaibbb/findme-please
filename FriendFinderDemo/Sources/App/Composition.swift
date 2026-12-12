import Foundation
import FriendFinderHTTP
import FriendFinderKit
import FriendFinderNostr

/// The one place where the app chooses which `FriendFinder` it runs on.
///
/// With a backend configured (Info.plist `FFBackendURL`, filled from the `FF_BACKEND_URL`
/// build setting), packets go through our own backend and crowd density is on offer.
/// Without one, packets go over public Nostr relays and there are no crowd counts, places or
/// organizer statistics. Announcements need the organizer public key (`FFOrganizerPublicKey`).
enum Composition {
    static func makeFriendFinder() -> any FriendFinder {
        var configuration = FriendFinderConfiguration()
        configuration.organizerPublicKeyHex = organizerPublicKeyHex()
        guard let backend = backendConfiguration() else {
            return FriendFinderFactory.make(
                configuration: configuration, internet: NostrInternetTransport(), crowd: nil, venue: nil
            )
        }
        return FriendFinderFactory.make(
            configuration: configuration,
            internet: HTTPInternetTransport(configuration: backend),
            crowd: HTTPCrowdService(configuration: backend),
            venue: HTTPVenueService(configuration: backend)
        )
    }

    /// Info.plist `FFOrganizerPublicKey`, lowercased; empty, missing or not 64 hex characters
    /// means none.
    static func organizerPublicKeyHex(bundle: Bundle = .main) -> String? {
        let text = (bundle.object(forInfoDictionaryKey: "FFOrganizerPublicKey") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() ?? ""
        guard text.utf8.count == 64, text.allSatisfy(\.isHexDigit) else { return nil }
        return text
    }

    /// Info.plist `FFDemoOrganizerCode`, trimmed; empty or missing means none. A throwaway code
    /// for showing organizer mode at a demo: with it the Profil switch unlocks without asking.
    /// Never the real organizer code; never shown, stored or logged.
    static func demoOrganizerCode(bundle: Bundle = .main) -> String? {
        let text = (bundle.object(forInfoDictionaryKey: "FFDemoOrganizerCode") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? nil : text
    }

    /// The backend from Info.plist: `FFBackendURL` (empty or missing means none) and the
    /// optional `FFBackendKey`. A URL that does not parse as http(s) with a host counts as none.
    static func backendConfiguration(bundle: Bundle = .main) -> BackendConfiguration? {
        let text = (bundle.object(forInfoDictionaryKey: "FFBackendURL") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty,
              let url = URL(string: text),
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              url.host?.isEmpty == false else {
            return nil
        }
        let key = (bundle.object(forInfoDictionaryKey: "FFBackendKey") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return BackendConfiguration(baseURL: url, apiKey: key?.isEmpty == false ? key : nil)
    }
}
