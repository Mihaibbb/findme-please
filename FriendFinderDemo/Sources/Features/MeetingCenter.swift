import FriendFinderKit
import MapKit
import Observation
import SwiftUI

/// A point the person is about to set, with the place it was asked for.
struct MeetingDraft: Identifiable, Equatable {
    let id = UUID()
    let coordinate: Coordinate
}

/// The longest label the package accepts, in bytes of UTF-8.
enum MeetingLabel {
    static let maxBytes = 32

    /// `text` cut to the limit, whole letters only.
    static func clamped(_ text: String) -> String {
        var result = text
        while result.utf8.count > maxBytes { result.removeLast() }
        return result
    }

    /// The label to send: trimmed, `nil` when empty.
    static func normalized(_ text: String) -> String? {
        let trimmed = clamped(text).trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// Owns the group's meeting point on the app side: mirrors the finder's stream, hides the point
/// once it expires, and keeps whether it is the thing selected on the map. The package shares
/// the point with the group; nothing here touches a transport.
@MainActor @Observable
final class MeetingCenter {
    /// The point to show: `nil` when there is none or it expired.
    private(set) var point: MeetingPoint?
    /// The point is what the map, the radar and the card are about. Never together with a friend
    /// or a place.
    var isSelected = false
    /// The placing mode: the pin at the centre of the map, and the bar with the name.
    let placer = MeetingPlacer()
    /// Grows with every `select()`, so the map frames the point again.
    private(set) var selectionRequest = 0
    /// When `select()` last ran; a tap on the map that lands on the flag must not clear it again.
    private var selectedAt = Date.distantPast

    /// Set by the model: a friend's name from the list.
    @ObservationIgnored var friendName: (FriendID) -> String? = { _ in nil }
    /// Set by the model: clears the selected friend or place.
    @ObservationIgnored var clearOtherSelection: () -> Void = {}
    /// Set by the model: starts placing mode with the pin at `coordinate`, for a long press.
    @ObservationIgnored var askLabel: (Coordinate) -> Void = { _ in }

    @ObservationIgnored private let finder: any FriendFinder
    @ObservationIgnored private var streamTask: Task<Void, Never>?
    @ObservationIgnored private var expiryTask: Task<Void, Never>?

    init(finder: any FriendFinder) {
        self.finder = finder
        streamTask = Task { [weak self, finder] in
            for await value in finder.meetingPoint { self?.receive(value) }
        }
    }

    /// Whether the card shows now.
    var showsCard: Bool { isSelected && point != nil }

    private func receive(_ value: MeetingPoint?) {
        expiryTask?.cancel()
        expiryTask = nil
        guard let value, value.expiresAt > Date() else {
            point = nil
            isSelected = false
            return
        }
        if point != value { point = value }
        expiryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, value.expiresAt.timeIntervalSinceNow) + 0.05))
            guard !Task.isCancelled, let self else { return }
            point = nil
            isSelected = false
        }
    }

    // MARK: Actions

    func set(_ coordinate: Coordinate, label: String?) {
        Task { [finder] in await finder.setMeetingPoint(coordinate, label: label) }
    }

    /// Sets the point and, once it is there, selects it so its card shows. A point that is not
    /// mine, or older than this call, is not the one just set (the package ignores the call
    /// without a group).
    func setAndSelect(_ coordinate: Coordinate, label: String?) {
        let started = Date().addingTimeInterval(-1)
        Task { [weak self, finder] in
            await finder.setMeetingPoint(coordinate, label: label)
            guard let new = await finder.currentMeetingPoint(), new.isMine, new.setAt >= started else { return }
            self?.receive(new)
            self?.select()
        }
    }

    func clear() {
        isSelected = false
        Task { [finder] in await finder.clearMeetingPoint() }
    }

    func select() {
        guard point != nil else { return }
        clearOtherSelection()
        isSelected = true
        selectedAt = Date()
        selectionRequest &+= 1
    }

    func deselect() {
        isSelected = false
    }

    /// Something else was selected, or the map was tapped. Ignored for a moment after `select()`:
    /// the tap that selects the flag also reaches the map.
    func selectionCleared() {
        guard Date().timeIntervalSince(selectedAt) > 0.4 else { return }
        isSelected = false
    }

    /// "pus de Ana", "pus de tine".
    func setByText(_ point: MeetingPoint) -> String {
        if point.isMine { return Strings.meetingSetByMe }
        let name = friendName(point.setBy)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? Strings.meetingSetByUnknown : Strings.meetingSetBy(name: name)
    }
}

// MARK: Environment

private struct MeetingCenterKey: EnvironmentKey {
    static let defaultValue: MeetingCenter? = nil
}

extension EnvironmentValues {
    /// The meeting point, for the map and the radar, which get no model of their own.
    var meetingCenter: MeetingCenter? {
        get { self[MeetingCenterKey.self] }
        set { self[MeetingCenterKey.self] = newValue }
    }
}

// MARK: Camera

enum MeetingFraming {
    /// The rectangle that shows me and the point, with room around them; `nil` without the point.
    static func rect(me: Coordinate?, point: Coordinate?) -> MKMapRect? {
        guard let point else { return nil }
        let points = ([me, point].compactMap { $0 }).map(MapFraming.point)
        let minX = points.map(\.x).min() ?? 0, maxX = points.map(\.x).max() ?? 0
        let minY = points.map(\.y).min() ?? 0, maxY = points.map(\.y).max() ?? 0
        let midX = (minX + maxX) / 2, midY = (minY + maxY) / 2
        let minimum = MapFraming.minimumMeters * MKMapPointsPerMeterAtLatitude(point.latitude)
        let width = max(maxX - minX, minimum), height = max(maxY - minY, minimum)
        let box = MKMapRect(x: midX - width / 2, y: midY - height / 2, width: width, height: height)
        return box.insetBy(dx: -width * MapFraming.padding, dy: -height * MapFraming.padding)
    }
}
