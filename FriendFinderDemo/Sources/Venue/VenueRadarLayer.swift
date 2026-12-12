import FriendFinderKit
import SwiftUI

/// The venues on the radar, with no map data at all: the outline and the halls drawn like the
/// crowd cells (each corner placed by distance and bearing from me, so the shapes follow the
/// radar's square-root distances), clipped to the radar's circle, with the venue's name. A venue
/// beyond the outer ring is a small arrow at the edge in its direction, with its name and distance.
struct VenueRadarLayer: View {
    let me: Coordinate
    let scale: Double
    let radius: CGFloat
    let center: CGPoint

    /// A venue is drawn when any of it is inside the outer ring.
    private var drawn: [VenuePlan] {
        VenueCatalog.plans.filter { $0.distanceToVenue(from: me) <= scale }
    }

    private var beyond: [(plan: VenuePlan, meters: Double, bearing: Double)] {
        VenueCatalog.plans.compactMap { plan in
            let meters = plan.distanceToVenue(from: me)
            guard meters > scale else { return nil }
            return (plan, meters, Geo.bearingDegrees(from: me, to: plan.centerCoordinate))
        }
    }

    var body: some View {
        ZStack {
            Canvas { context, _ in
                for plan in drawn { draw(plan, in: &context) }
            }
            .mask {
                Circle()
                    .frame(width: radius * 2, height: radius * 2)
                    .position(center)
            }
            ForEach(beyond, id: \.plan.id) { item in
                edgeHint(item.plan, meters: item.meters, bearing: item.bearing)
            }
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        let parts = drawn.map { Strings.venueRadarLabel($0.name) }
            + beyond.map { Strings.venueEdgeLabel(name: $0.plan.displayShortName, meters: $0.meters) }
        return parts.joined(separator: ". ")
    }

    // MARK: Drawing

    private func project(_ coordinate: Coordinate) -> CGPoint {
        let polar = RadarGeometry.polar(from: me, to: coordinate)
        return RadarGeometry.point(distance: polar.distance, bearing: polar.bearing, scale: scale, radius: radius, center: center).point
    }

    /// The ring of `polygon` as one path. Each side is cut into short pieces first: the radar
    /// bends distances, and a long straight side would cut across where the real wall curves.
    private func path(_ polygon: [Coordinate]) -> Path {
        var path = Path()
        guard polygon.count >= 3 else { return path }
        let step = max(2, scale / 24)
        for (index, from) in polygon.enumerated() {
            let to = polygon[(index + 1) % polygon.count]
            let pieces = min(40, max(1, Int((Geo.distanceMeters(from: from, to: to) / step).rounded(.up))))
            for piece in 0...pieces {
                let t = Double(piece) / Double(pieces)
                let point = project(Coordinate(
                    latitude: from.latitude + (to.latitude - from.latitude) * t,
                    longitude: from.longitude + (to.longitude - from.longitude) * t
                ))
                if index == 0, piece == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
        }
        path.closeSubpath()
        return path
    }

    private func draw(_ plan: VenuePlan, in context: inout GraphicsContext) {
        let accent = VenueStyle.accent
        let outline = path(plan.outlineCoordinates)
        context.fill(outline, with: .color(accent.opacity(VenueStyle.outlineFillOpacity + 0.08)))
        for (index, zone) in plan.zones.enumerated() {
            let shape = path(zone.polygon.map(\.coordinate))
            context.fill(shape, with: .color(VenueStyle.zoneColor(index: index).opacity(VenueStyle.zoneFillOpacity + 0.08)))
            context.stroke(shape, with: .color(accent.opacity(0.5)), lineWidth: 1)
        }
        context.stroke(outline, with: .color(accent.opacity(0.9)), lineWidth: 2)
        // The name, at the building's middle when that is on the radar.
        let middle = project(plan.centerCoordinate)
        if hypot(middle.x - center.x, middle.y - center.y) < radius * 0.92 {
            let name = context.resolve(
                Text(plan.displayShortName).font(.caption2.weight(.bold)).foregroundStyle(VenueStyle.text)
            )
            context.draw(name, at: middle)
        }
    }

    // MARK: Edge hint

    private func edgeHint(_ plan: VenuePlan, meters: Double, bearing: Double) -> some View {
        let radians = bearing * .pi / 180
        func place(_ distanceFromCenter: CGFloat) -> CGPoint {
            CGPoint(x: center.x + distanceFromCenter * sin(radians), y: center.y - distanceFromCenter * cos(radians))
        }
        return ZStack {
            Image(systemName: "chevron.up")
                .font(.system(size: 16, weight: .heavy))
                .foregroundStyle(VenueStyle.accent)
                .rotationEffect(.degrees(bearing))
                .position(place(radius + 12))
            Label(Strings.venueEdge(name: plan.displayShortName, meters: meters), systemImage: "building.2.fill")
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(VenueStyle.text)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(.regularMaterial, in: Capsule())
                .overlay { Capsule().strokeBorder(VenueStyle.accent.opacity(0.5), lineWidth: 0.5) }
                .position(place(radius - 24))
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}
