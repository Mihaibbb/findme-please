import SwiftUI

/// The "…" menu row that turns the Live Activity (lock screen and Dynamic Island) on or off.
/// The friend's first name is on the lock screen, so the person can switch it off.
struct LiveSearchMenuRow: View {
    let model: AppModel

    var body: some View {
        @Bindable var search = model.liveSearch
        Toggle(isOn: $search.isEnabled) {
            Label(Strings.liveSearchSetting, systemImage: "platter.filled.top.iphone")
        }
    }
}
