#if DEBUG
import SwiftUI
import UIKit

/// DEBUG only, with `-FFDemoData YES -FFDemoPickup YES` (or `menu`): 1.5 s after launch an order is placed 8 s
/// ago at the food court and the pickup card opens over the app, in progress (ready 16 s later).
enum PickupDemoLaunch {
    @MainActor
    static func prepare(_ model: AppModel, defaults: UserDefaults = .standard) {
        guard defaults.bool(forKey: "FFDemoData"), defaults.string(forKey: "FFDemoPickup") != nil else { return }
        PickupCenter.shared.showWay = { model.select(.place($0)) }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            // `-FFDemoPickup menu` opens the menu with no order yet.
            if defaults.string(forKey: "FFDemoPickup") != "menu" {
                PickupCenter.shared.place(placeID: "a000000000000003", startedAt: Date().addingTimeInterval(-8))
            }
            let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            guard var top = scene?.keyWindow?.rootViewController else { return }
            while let next = top.presentedViewController { top = next }
            top.present(UIHostingController(rootView: PickupSheet(placeID: "a000000000000003")), animated: true)
        }
    }
}
#endif
