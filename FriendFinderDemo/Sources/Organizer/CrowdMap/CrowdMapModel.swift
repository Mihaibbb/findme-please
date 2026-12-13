import FriendFinderKit
import Foundation
import Observation

enum CrowdVenue: String, CaseIterable, Identifiable {
    case halo, nibiru
    var id: String { rawValue }
}

enum CrowdLayer: String, CaseIterable, Identifiable {
    case crowd, mesh
    var id: String { rawValue }
}

/// The state of the organizer's live map: venue, layer, simulated time, the search.
///
/// Everything it computes is a simulation from counts; nothing here is a person or a position,
/// and nothing is logged. Decision 42 stands.
@MainActor @Observable
final class CrowdMapModel {
    var venue: CrowdVenue = .halo { didSet { if venue != oldValue { venueChanged() } } }
    var layer: CrowdLayer = .crowd { didSet { if layer != oldValue { selectedZone = nil; refreshMesh() } } }
    /// Simulated minute since 16:00.
    var minute = 310
    var isPlaying = false
    var selectedZone: Int?
    /// Festival peak the presenter can move (Nibiru only).
    var nibiruPeak = CrowdLayout.nibiru.defaultPeak
    /// Which page of the organizer's map screen is open: the map, "Trafic" or "Raport sponsor".
    var section: OrganizerMapSection = .map

    // Search
    var settings: MeshSettings
    var placing: Placing = .you
    private(set) var mesh: MeshResult?
    private(set) var meshRevision = 0
    /// Seconds of the search that have played; -1 before.
    private(set) var reveal: Float = -1
    private(set) var isSearching = false
    private(set) var searchDone = false

    enum Placing: String { case you, friend }

    private(set) var field: CrowdField
    private let haloLayout: CrowdLayout?
    private var fields: [String: CrowdField] = [:]
    @ObservationIgnored private var trafficCache: (field: CrowdField, traffic: CrowdTraffic)?
    private var playTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private var meshTask: Task<Void, Never>?
    /// The wave plays over about this many seconds, however fast the real thing is.
    static let waveSeconds: Float = 2.6
    /// One step of the wave: the blue layer redraws this often, about 33 times in all.
    static let waveStepMillis = 80

    init() {
        let halo = VenueCatalog.plans.first { $0.id == "halo-events" }.map(CrowdLayout.halo(from:))
        haloLayout = halo
        // The demo is held at HALO, so HALO opens first when its file is there.
        let layout = halo ?? CrowdLayout.nibiru
        field = CrowdField(layout: layout, peak: layout.defaultPeak)
        settings = MeshSettings(you: layout.defaultYou, friend: layout.defaultFriend)
        Self.applyDefaults(&settings, for: layout)
        fields["\(layout.id)-\(layout.defaultPeak)"] = field
        venue = halo == nil ? .nibiru : .halo
    }

    /// A festival ground starts at 40 % of the people with the app and a 40 m range (a network that
    /// spans the ground); an 80 m building at 25 % and 25 m, so that the request needs a few hops.
    static func applyDefaults(_ settings: inout MeshSettings, for layout: CrowdLayout) {
        settings.adoption = layout.isDemoLayout ? 0.40 : 0.25
        settings.rangeMetres = layout.isDemoLayout ? 40 : 25
    }

    var haloAvailable: Bool { haloLayout != nil }
    var layout: CrowdLayout { field.layout }

    // MARK: Numbers (all from the counts of the field)

    var totalNow: Int { field.total(minute: minute) }
    var dayPeak: Int { field.dayPeak }
    var zoneCounts: [Int] { field.zoneCounts(minute: minute) }
    var busiest: (name: String, count: Int)? {
        field.busiestZone(minute: minute).map { (layout.zones[$0.index].name, $0.count) }
    }

    /// The places of "Trafic" and "Raport sponsor", from the same field as the map (demo data).
    var traffic: CrowdTraffic {
        if let cache = trafficCache, cache.field === field { return cache.traffic }
        let capacities = VenueCatalog.plans.first { $0.id == layout.id }
            .map { Dictionary($0.zones.map { ($0.id, $0.capacity) }, uniquingKeysWith: { first, _ in first }) } ?? [:]
        let made = CrowdTraffic(field: field, realCapacity: capacities)
        trafficCache = (field, made)
        return made
    }

    // MARK: Venue

    private func venueChanged() {
        stopPlaying()
        selectedZone = nil
        let next: CrowdLayout
        let peak: Int
        switch venue {
        case .nibiru: next = .nibiru; peak = nibiruPeak
        case .halo: next = haloLayout ?? .nibiru; peak = next.defaultPeak
        }
        field = makeField(next, peak: peak)
        settings.you = next.defaultYou
        settings.friend = next.defaultFriend
        Self.applyDefaults(&settings, for: next)
        resetSearch()
        refreshMesh()
    }

    private func makeField(_ layout: CrowdLayout, peak: Int) -> CrowdField {
        let key = "\(layout.id)-\(peak)"
        if let cached = fields[key] { return cached }
        let made = CrowdField(layout: layout, peak: peak)
        if fields.count > 6 { fields.removeAll() }
        fields[key] = made
        return made
    }

    func commitPeak() {
        guard venue == .nibiru else { return }
        field = makeField(.nibiru, peak: nibiruPeak)
        resetSearch()
        refreshMesh()
    }

    // MARK: Time

    func togglePlaying() {
        if isPlaying { stopPlaying(); return }
        isPlaying = true
        if minute >= CrowdField.minuteCount - 2 { minute = 0 }
        playTask = Task { [weak self] in
            while let self, !Task.isCancelled, self.isPlaying {
                try? await Task.sleep(for: .milliseconds(110))
                guard !Task.isCancelled else { return }
                if self.minute >= CrowdField.minuteCount - 1 { self.stopPlaying(); return }
                self.minute += 2
            }
        }
    }

    func stopPlaying() {
        isPlaying = false
        playTask?.cancel()
        playTask = nil
    }

    // MARK: Search

    func place(_ point: CrowdPoint) {
        let b = layout.bounds
        let clamped = CrowdPoint(min(max(point.x, Float(b.minX)), Float(b.maxX)), min(max(point.y, Float(b.minY)), Float(b.maxY)))
        switch placing {
        case .you: settings.you = clamped
        case .friend: settings.friend = clamped
        }
        resetSearch()
        refreshMesh()
    }

    func settingsChanged() {
        resetSearch()
        refreshMesh()
    }

    private func resetSearch() {
        searchTask?.cancel()
        isSearching = false
        searchDone = false
        reveal = -1
    }

    /// Recomputes the phones, off the main actor; the result replaces the old one when ready.
    func refreshMesh() {
        meshTask?.cancel()
        guard layer == .mesh else { return }
        var draft = settings
        draft.minute = min(max(minute, 0), CrowdField.minuteCount - 1)
        let s = draft
        let field = field
        meshTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            let result = await Task.detached(priority: .userInitiated) { CrowdMapMesh.run(field: field, settings: s) }.value
            guard !Task.isCancelled, let self else { return }
            self.mesh = result
            self.meshRevision &+= 1
        }
    }

    /// Plays the search. The wave steps every 80 ms (it used to be 40 ms); with `animated` false
    /// (Reduce Motion) the end state shows at once.
    func startSearch(animated: Bool = true) {
        guard let mesh, !isSearching else { return }
        searchTask?.cancel()
        let end = max(mesh.lastArrival, 0.05)
        guard animated else {
            reveal = end + 0.01
            isSearching = false
            searchDone = true
            return
        }
        isSearching = true
        searchDone = false
        reveal = 0
        let started = Date()
        searchTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(CrowdMapModel.waveStepMillis))
                let t = Float(Date().timeIntervalSince(started)) / CrowdMapModel.waveSeconds * end
                if t >= end {
                    self.reveal = end + 0.01
                    self.isSearching = false
                    self.searchDone = true
                    return
                }
                self.reveal = t
            }
        }
    }

    /// The line after the search, once the request has arrived (or can no longer).
    var resultLine: String? {
        guard searchDone, let mesh else { return nil }
        return mesh.delivered
            ? CrowdMapStrings.delivered(hops: mesh.hops, seconds: mesh.seconds, share: mesh.reachedShare)
            : CrowdMapStrings.notDelivered
    }

    func stop() {
        stopPlaying()
        searchTask?.cancel()
        meshTask?.cancel()
    }
}
