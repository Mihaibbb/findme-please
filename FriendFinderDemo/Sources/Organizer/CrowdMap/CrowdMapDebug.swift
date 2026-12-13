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
/// - `-FFDemoOrgSection map|traffic|sponsor`: the page of the map screen that opens.
/// - `-FFDemoOrgScroll end`: "Trafic" and "Raport sponsor" scroll to their end after a moment.
/// - `-FFDemoOrgReportImage YES`: "Raport sponsor" writes the share image to the app's Documents.
enum CrowdMapDebug {
    static var requestedLayer: String? {
        let d = UserDefaults.standard
        guard d.bool(forKey: "FFDemoData") else { return nil }
        return d.string(forKey: "FFDemoOrgMap")
    }

    /// "Trafic" and "Raport sponsor" scroll to their end.
    static var scrollsToEnd: Bool {
        let d = UserDefaults.standard
        return d.bool(forKey: "FFDemoData") && d.string(forKey: "FFDemoOrgScroll") == "end"
    }

    /// "Raport sponsor" writes the image it would share, to Documents.
    static var exportsReportImage: Bool {
        let d = UserDefaults.standard
        return d.bool(forKey: "FFDemoData") && d.bool(forKey: "FFDemoOrgReportImage")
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
        if let section = d.string(forKey: "FFDemoOrgSection").flatMap(OrganizerMapSection.init(rawValue:)) { model.section = section }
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
