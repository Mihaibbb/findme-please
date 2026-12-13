#if DEBUG
import FriendFinderKit
import Foundation

/// DEBUG only, with `-FFDemoData YES`: `-FFDemoQueue <place id or kind>` (kind: bar, restaurant,
/// toilets, entrance) selects that place on the map and starts a ticket at position 14 there.
enum QueueDemoLaunch {
    @MainActor
    static func prepare(_ model: AppModel, defaults: UserDefaults = .standard) {
        guard defaults.bool(forKey: "FFDemoData"), let key = defaults.string(forKey: "FFDemoQueue") else { return }
        Task { @MainActor [weak model] in
            for _ in 0..<20 {
                try? await Task.sleep(for: .seconds(1))
                guard let model else { return }
                if let place = model.venue.places.first(where: { $0.id == key || $0.category.rawValue == key }) {
                    QueueCenter.shared.join(place, startPosition: 14)
                    model.select(.place(place.id))
                    return
                }
            }
        }
    }
}
#endif
