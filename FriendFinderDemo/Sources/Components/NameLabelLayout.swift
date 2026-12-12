import SwiftUI

/// Where each name label goes on the map and the radar. Pure: rectangles in, centres out.
///
/// A label sits under its marker unless that would cover my dot or my "Tu": then it moves above
/// its marker, beside it, or is nudged clear of me. Among the places that keep me visible it takes
/// the one that overlaps the other labels and markers least, and it stays on screen with its marker.
enum LabelPlacement {
    struct Item {
        /// The centre of the marker the label belongs to.
        let anchor: CGPoint
        /// From the marker's centre to the nearest edge of its label.
        let gap: CGFloat
        let size: CGSize
        /// The selected marker's label is placed first, so it gets the best spot.
        let isPriority: Bool
    }

    /// Room kept between a label and the screen's edge.
    static let edgeInset: CGFloat = 4

    /// The centre of each label, in the order of `items`.
    /// - Parameters:
    ///   - me: what my marker covers (the dot and "Tu"); no label may overlap it.
    ///   - markers: every marker's disc or pin, which labels avoid when they can.
    static func place(_ items: [Item], me: CGRect?, markers: [CGRect], bounds: CGRect) -> [CGPoint] {
        var result = items.map(\.anchor)
        var placed: [CGRect] = []
        let order = items.indices.sorted { a, b in
            if items[a].isPriority != items[b].isPriority { return items[a].isPriority }
            // Nearer to me first: those are the ones fighting for room around my dot.
            return distance(items[a].anchor, to: me) < distance(items[b].anchor, to: me)
        }
        for index in order {
            let item = items[index]
            let own = CGRect(x: item.anchor.x - 1, y: item.anchor.y - 1, width: 2, height: 2)
            let others = markers.filter { !$0.intersects(own) }
            // A label pulled back on screen by `clamp` may land on its own marker: that hides the
            // very person it names, so it costs more than any other overlap.
            let ownMarkers = markers.filter { $0.intersects(own) }
            let options = candidates(for: item, me: me)
            var best = (center: item.anchor, cost: CGFloat.infinity)
            for (rank, candidate) in options.enumerated() {
                let center = clamp(candidate, size: item.size, anchor: item.anchor, into: bounds)
                let frame = rect(center: center, size: item.size)
                // Covering me rules a place out; another label is worse than a marker; and the
                // nearer to the usual place under the marker, the better.
                var cost = CGFloat(rank) + displacement(center, from: options[0]) * 0.5
                if let me { cost += overlap(frame, me) * 10_000 }
                cost += placed.reduce(0) { $0 + overlap(frame, $1) } * 20
                cost += others.reduce(0) { $0 + overlap(frame, $1) } * 2
                cost += ownMarkers.reduce(0) { $0 + overlap(frame, $1) } * 50
                if cost < best.cost { best = (center, cost) }
            }
            let center = best.center
            result[index] = center
            placed.append(rect(center: center, size: item.size))
        }
        return result
    }

    /// Below, above, right, left of the marker, then the same nudged clear of me.
    private static func candidates(for item: Item, me: CGRect?) -> [CGPoint] {
        let a = item.anchor, w = item.size.width, h = item.size.height, gap = item.gap
        let below = CGPoint(x: a.x, y: a.y + gap + h / 2)
        let above = CGPoint(x: a.x, y: a.y - gap - h / 2)
        var points = [
            below,
            above,
            CGPoint(x: a.x + gap + w / 2, y: a.y),
            CGPoint(x: a.x - gap - w / 2, y: a.y),
        ]
        guard let me else { return points }
        // Sideways out of my way, on the side of me the marker is on.
        let clearX = a.x >= me.midX ? me.maxX + 2 + w / 2 : me.minX - 2 - w / 2
        points.append(CGPoint(x: clearX, y: below.y))
        points.append(CGPoint(x: clearX, y: above.y))
        // Straight down past "Tu", or straight up past my dot.
        points.append(CGPoint(x: a.x, y: me.maxY + 2 + h / 2))
        points.append(CGPoint(x: a.x, y: me.minY - 2 - h / 2))
        return points
    }

    /// Keeps a label on screen while its marker is; the label of a marker off screen goes with it,
    /// so a name never stands where nobody is.
    private static func clamp(_ center: CGPoint, size: CGSize, anchor: CGPoint, into bounds: CGRect) -> CGPoint {
        let area = bounds.insetBy(dx: edgeInset, dy: edgeInset)
        guard area.contains(anchor), area.width > size.width, area.height > size.height else { return center }
        return CGPoint(
            x: min(max(center.x, area.minX + size.width / 2), area.maxX - size.width / 2),
            y: min(max(center.y, area.minY + size.height / 2), area.maxY - size.height / 2)
        )
    }

    static func rect(center: CGPoint, size: CGSize) -> CGRect {
        CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
    }

    private static func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let common = a.intersection(b)
        return common.isNull ? 0 : common.width * common.height
    }

    private static func displacement(_ a: CGPoint, from b: CGPoint) -> CGFloat {
        abs(a.x - b.x) + abs(a.y - b.y)
    }

    private static func distance(_ point: CGPoint, to rect: CGRect?) -> CGFloat {
        guard let rect else { return 0 }
        return hypot(point.x - rect.midX, point.y - rect.midY)
    }
}

/// Where a label's marker is, set on each label inside `NameLabelLayout`.
struct LabelAnchor: LayoutValueKey {
    struct Value: Equatable {
        var point: CGPoint
        var gap: CGFloat
        var isPriority = false
    }

    static let defaultValue = Value(point: .zero, gap: 0)
}

extension View {
    /// Marks this view as the name label of the marker at `point`, for `NameLabelLayout`.
    func labelAnchor(_ point: CGPoint, gap: CGFloat, isPriority: Bool = false) -> some View {
        layoutValue(key: LabelAnchor.self, value: LabelAnchor.Value(point: point, gap: gap, isPriority: isPriority))
    }
}

/// Lays out name labels with `LabelPlacement`. Fills the space it is given; points are in its own
/// coordinates. Draw my marker after this layout, so it is on top even of a label that had no
/// other room.
struct NameLabelLayout: Layout {
    /// The centre of my dot, if I am drawn.
    let me: CGPoint?
    /// The centres and sizes of every marker the labels should keep off.
    let markers: [CGRect]

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let shift = CGVector(dx: bounds.minX, dy: bounds.minY)
        func moved(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x + shift.dx, y: point.y + shift.dy) }
        let items = subviews.map { subview in
            let anchor = subview[LabelAnchor.self]
            return LabelPlacement.Item(
                anchor: moved(anchor.point), gap: anchor.gap,
                size: subview.sizeThatFits(.unspecified), isPriority: anchor.isPriority
            )
        }
        let meRect = me.map { MeMarker.occupiedRect(center: moved($0)) }
        let markerRects = markers.map { $0.offsetBy(dx: shift.dx, dy: shift.dy) }
        let centers = LabelPlacement.place(items, me: meRect, markers: markerRects, bounds: bounds)
        for (subview, center) in zip(subviews, centers) {
            subview.place(at: center, anchor: .center, proposal: .unspecified)
        }
    }
}
