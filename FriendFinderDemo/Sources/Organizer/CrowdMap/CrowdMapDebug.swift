#if DEBUG
import SwiftUI

/// DEBUG only, with `-FFDemoData YES`: where the live map opens, for screenshots.
///
/// - `-FFDemoOrgMap crowd|mesh`: opens the map on that layer (the Profil row and the organizer
///   panel card open it at launch when this is set).
/// - `-FFDemoOrgVenue halo|nibiru`: the venue.
/// - `-FFDemoOrgMinute <0...600>`: the simulated minute (310 is 21:10).
/// - `-FFDemoOrgZone <n>`: opens the card of the n-th zone.
/// - `-FFDemoOrgSearch YES`: presses "Caută" 1.5 s after the phones are ready.
/// - `-FFDemoOrgAdoption <5...60>`, `-FFDemoOrgRange <10...50>`: the two sliders.
/// - `-FFDemoOrgZoom <n>`: starts zoomed (not applied to the pan).
enum CrowdMapDebug {
    static var requestedLayer: String? {
        let d = UserDefaults.standard
        guard d.bool(forKey: "FFDemoData") else { return nil }
        return d.string(forKey: "FFDemoOrgMap")
    }

    @MainActor
    static func apply(to model: CrowdMapModel) {
        let d = UserDefaults.standard
        guard d.bool(forKey: "FFDemoData"), d.string(forKey: "FFDemoOrgMap") != nil else { return }
        if d.string(forKey: "FFDemoOrgVenue") == "halo", model.haloAvailable { model.venue = .halo }
        if d.string(forKey: "FFDemoOrgVenue") == "nibiru" { model.venue = .nibiru }
        if d.object(forKey: "FFDemoOrgMinute") != nil { model.minute = d.integer(forKey: "FFDemoOrgMinute") }
        if d.object(forKey: "FFDemoOrgAdoption") != nil { model.settings.adoption = Double(d.integer(forKey: "FFDemoOrgAdoption")) / 100 }
        if d.object(forKey: "FFDemoOrgRange") != nil { model.settings.rangeMetres = Double(d.integer(forKey: "FFDemoOrgRange")) }
        if d.string(forKey: "FFDemoOrgMap") == "mesh" { model.layer = .mesh }
        if d.object(forKey: "FFDemoOrgZone") != nil, model.layer == .crowd { model.selectedZone = d.integer(forKey: "FFDemoOrgZone") }
        if d.bool(forKey: "FFDemoOrgSearch") {
            model.settingsChanged()
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(1700))
                model.startSearch()
            }
        }
    }
}

struct CrowdMapDebugOpen: ViewModifier {
    @Binding var shown: Bool
    func body(content: Content) -> some View {
        content.task {
            if CrowdMapDebug.requestedLayer != nil {
                try? await Task.sleep(for: .milliseconds(600))
                shown = true
            }
        }
    }
}
#endif
