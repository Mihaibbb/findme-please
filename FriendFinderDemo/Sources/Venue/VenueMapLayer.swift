import FriendFinderKit
import MapKit
import SwiftUI

/// How close the map camera is to a venue, in steps coarse enough that the map is rebuilt only
/// when a step changes, never on every frame of a pan or a pinch.
///
/// `FriendMapView` feeds it from the camera and reads it when it builds the map.
@MainActor @Observable
final class VenueZoom {
    static let shared = VenueZoom()

    /// How the camera looks at the ground, in steps coarse enough that the map is rebuilt only when
    /// one changes.
    struct Look: Equatable {
        /// The ground size of a screen point, in metres.
        let metresPerPoint: Double
        /// Degrees clockwise from north that the top of the screen faces.
        let heading: Double
        /// Degrees the camera is tilted from straight down.
        let pitch: Double
    }

    /// What the venue layer shows at the current zoom.
    enum Level: Equatable {
        /// Zoomed far out: the outline and the halls' tint only.
        case far
        /// Street level: also the venue's name and its car and parking markers.
        case street(Look)
        /// Close: also the halls' names.
        case close(Look)
    }

    private(set) var level = Level.far
    /// The camera looks at the ground at an angle, so the map draws buildings in relief.
    private(set) var isPitched = false

    /// Closer than this many metres per screen point the halls' names are readable.
    static let closeLimit = 0.45
    /// Closer than this the venue's name and markers are shown.
    static let streetLimit = 2.5
    /// A phone's width in points, for the rough size of a point on the ground.
    private static let screenWidthPoints = 390.0

    /// Looks at the camera the map just reported.
    func update(_ context: MapCameraUpdateContext) {
        let pitched = context.camera.pitch > 10
        if pitched != isPitched { isPitched = pitched }
        let latitude = context.camera.centerCoordinate.latitude
        let visibleMetres = context.rect.width / MKMapPointsPerMeterAtLatitude(latitude)
        let perPoint = visibleMetres / Self.screenWidthPoints
        // Steps of a factor of 1.4, so a small zoom does not rebuild the map.
        let stepped = pow(1.4, (log(perPoint) / log(1.4)).rounded())
        let look = Look(
            metresPerPoint: stepped,
            heading: (context.camera.heading / 5).rounded() * 5,
            pitch: (context.camera.pitch / 5).rounded() * 5
        )
        let next: Level
        if perPoint <= Self.closeLimit {
            next = .close(look)
        } else if perPoint <= Self.streetLimit {
            next = .street(look)
        } else {
            next = .far
        }
        if next != level { level = next }
    }

    /// The map style's relief: realistic while the camera is tilted, so Apple's 3D buildings
    /// show where it has them, and the usual flat map otherwise.
    var elevation: MapStyle.Elevation { isPitched ? .realistic : .automatic }
}

/// The venues on Apple's map: the building's outline, each hall tinted, the halls' names when the
/// map is close, and the car and parking markers.
///
/// Drawn beneath the crowd cells. A name or marker that would fall within reach of a friend or of
/// me is left out, so nothing of the venue ever covers a friend, and the friends keep every tap.
struct VenueMapContent: MapContent {
    let level: VenueZoom.Level
    /// Where friends and I are; names and markers keep away from these.
    let avoiding: [Coordinate]

    /// The size, in points, of the things the layer places: a hall's name is about this wide for
    /// each letter, plus padding; a marker is a small badge.
    private static func nameSize(_ name: String) -> CGSize { CGSize(width: Double(name.count) * 6.4 + 18, height: 20) }
    private static let badgeSize = CGSize(width: 26, height: 26)

    var body: some MapContent {
        ForEach(VenueCatalog.plans) { plan in
            MapPolygon(coordinates: plan.outline.map(Self.location))
                .foregroundStyle(VenueStyle.accent.opacity(VenueStyle.outlineFillOpacity))
                .stroke(VenueStyle.accent.opacity(0.9), lineWidth: 2)
            ForEach(Array(plan.zones.enumerated()), id: \.element.id) { index, zone in
                MapPolygon(coordinates: zone.polygon.map(Self.location))
                    .foregroundStyle(VenueStyle.zoneColor(index: index).opacity(VenueStyle.zoneFillOpacity))
                    .stroke(VenueStyle.accent.opacity(0.55), lineWidth: 1)
            }
            if let look = level.look {
                ForEach(plan.points) { point in
                    if isClear(point.coordinate.coordinate, size: Self.badgeSize, look: look) {
                        Annotation(point.name, coordinate: Self.location(point.coordinate), anchor: .center) {
                            VenuePointMarker(kind: point.kind)
                        }
                        .annotationTitles(.hidden)
                    }
                }
                if case .close = level {
                    ForEach(plan.zones) { zone in
                        if isClear(zone.label.coordinate, size: Self.nameSize(zone.name), look: look) {
                            Annotation(zone.name, coordinate: Self.location(zone.label), anchor: .center) {
                                VenueZoneLabel(zone: zone)
                            }
                            .annotationTitles(.hidden)
                        }
                    }
                } else if isClear(plan.centerCoordinate, size: Self.nameSize(plan.displayShortName + "    "), look: look) {
                    Annotation(plan.displayShortName, coordinate: Self.location(plan.center), anchor: .center) {
                        VenueNameLabel(plan: plan)
                    }
                    .annotationTitles(.hidden)
                }
            }
        }
    }

    /// True when a label of `size` points centred on `coordinate` would touch nobody: not the
    /// disc of a friend or of me, and not the name drawn under it. Worked out in screen points
    /// from the camera's zoom, heading and tilt.
    private func isClear(_ coordinate: Coordinate, size: CGSize, look: VenueZoom.Look) -> Bool {
        let projection = LocalProjection(origin: coordinate)
        let heading = look.heading * .pi / 180
        let foreshortening = max(0.35, cos(look.pitch * .pi / 180))
        return !avoiding.contains { other in
            let m = projection.metres(other)
            // The other's offset from the label, along the screen's right and down.
            let right = (m.east * cos(heading) - m.north * sin(heading)) / look.metresPerPoint
            let down = -(m.east * sin(heading) + m.north * cos(heading)) * foreshortening / look.metresPerPoint
            // From the label's centre to the other's centre: the label overlaps the disc (38 pt) or its name
            // (about 110 pt wide, from 25 to 45 pt under the disc centre).
            let dx = -right, dy = -down
            let overlapsDisc = abs(dx) < size.width / 2 + 21 && abs(dy) < size.height / 2 + 21
            let overlapsName = abs(dx) < size.width / 2 + 58 && dy > 25 - size.height / 2 - 2 && dy < 47 + size.height / 2
            return overlapsDisc || overlapsName
        }
    }

    private static func location(_ point: VenuePoint) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: point.latitude, longitude: point.longitude)
    }
}

extension VenueZoom.Level {
    /// The camera's look, when names and markers are shown.
    var look: VenueZoom.Look? {
        switch self {
        case .far: nil
        case let .street(look), let .close(look): look
        }
    }
}

/// A hall's name over the map. Never takes a touch.
private struct VenueZoneLabel: View {
    let zone: VenuePlan.Zone

    var body: some View {
        Text(zone.name)
            .font(.caption2.weight(.semibold))
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(VenueStyle.text)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.regularMaterial, in: Capsule())
            .overlay { Capsule().strokeBorder(VenueStyle.accent.opacity(0.5), lineWidth: 0.5) }
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .allowsHitTesting(false)
            .accessibilityLabel(Strings.venueZoneLabel(zone: zone.name, estimated: zone.estimated))
    }
}

/// The venue's short name with a building icon, for the street-level zoom.
private struct VenueNameLabel: View {
    let plan: VenuePlan

    var body: some View {
        Label(plan.displayShortName, systemImage: "building.2.fill")
            .font(.caption.weight(.semibold))
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(VenueStyle.text)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(.regularMaterial, in: Capsule())
            .overlay { Capsule().strokeBorder(VenueStyle.accent.opacity(0.5), lineWidth: 0.5) }
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .allowsHitTesting(false)
            .accessibilityLabel(Strings.venueRadarLabel(plan.name))
    }
}

/// A car entrance or a car park: a small round badge with its symbol.
private struct VenuePointMarker: View {
    let kind: VenuePlan.Point.Kind

    var body: some View {
        Image(systemName: kind.symbol)
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 24, height: 24)
            .background(VenueStyle.badge, in: Circle())
            .overlay { Circle().strokeBorder(.white, lineWidth: 1.5) }
            .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
            .allowsHitTesting(false)
    }
}
