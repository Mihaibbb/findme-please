import Foundation
import FriendFinderHTTP
import FriendFinderKit
import FriendFinderNostr

/// The one place where the app chooses which `FriendFinder` it runs on.
///
/// With a backend configured (Info.plist `FFBackendURL`, filled from the `FF_BACKEND_URL`
/// build setting), packets go through our own backend and crowd density is on offer.
/// Without one, packets go over public Nostr relays and there are no crowd counts.
enum Composition {
    static func makeFriendFinder() -> any FriendFinder {
        guard let backend = backendConfiguration() else {
            return FriendFinderFactory.make(internet: NostrInternetTransport(), crowd: nil)
        }
        return FriendFinderFactory.make(
            internet: HTTPInternetTransport(configuration: backend),
            crowd: HTTPCrowdService(configuration: backend)
        )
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
