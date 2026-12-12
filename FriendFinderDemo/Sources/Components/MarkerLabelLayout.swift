import SwiftUI

/// Where the name labels go. Pure: disc centres and label sizes in, label frames out.
enum MarkerLabelPlacement {
    /// Space between a disc and its label.
    static let gap: CGFloat = 4

    /// The frames for labels of `sizes`, each for the disc at the same index in `anchors`, in
    /// priority order (the first label has the best choice). A label never overlaps another
    /// label, an `obstacle` (my own dot and its "Tu") or its own disc, when any position around
    /// its disc allows it. Of the positions that allow it, the one that covers the fewest other
    /// discs wins, then the nearest to its own disc. Only when no free position exists does a
    /// label cover other labels, as little as it can.
    ///
    /// Every frame lies inside `bounds` (shifted in when need be). A disc whose centre is outside
    /// `bounds` has no label (`nil`): a label is never drawn half off the screen.
    ///
    /// `radii` are the disc radii (halo included), one per anchor. `softObstacles` are things a
    /// label should avoid but may cover when nothing else is free, such as place pins.
    static func place(
        anchors: [CGPoint], sizes: [CGSize], radii: [CGFloat], obstacles: [CGRect],
        softObstacles: [CGRect] = [], bounds: CGRect? = nil
    ) -> [CGRect?] {
        let discs = zip(anchors, radii).map { CGRect(x: $0.x - $1, y: $0.y - $1, width: $1 * 2, height: $1 * 2) }
        var placed: [CGRect] = []
        var result: [CGRect?] = []
        for index in anchors.indices {
            if let bounds, !bounds.contains(anchors[index]) {
                result.append(nil)
                continue
            }
            let hard = obstacles + placed + [discs[index]]
            let soft = discs.enumerated().filter { $0.offset != index }.map(\.element) + softObstacles
            var best = CGRect.zero
            var bestScore = CGFloat.infinity
            for (rank, raw) in candidates(size: sizes[index], anchor: anchors[index], radius: radii[index]).enumerated() {
                let candidate = bounds.map { inside(raw, $0) } ?? raw
                let score = area(of: candidate, overlapping: hard) * 1000 + area(of: candidate, overlapping: soft) + CGFloat(rank) * 0.01
                if score < bestScore {
                    best = candidate
                    bestScore = score
                }
            }
            placed.append(best)
            result.append(best)
        }
        return result
    }

    /// `rect` moved the least that puts it inside `bounds` (as far as it fits).
    private static func inside(_ rect: CGRect, _ bounds: CGRect) -> CGRect {
        var moved = rect
        moved.origin.x = min(max(rect.minX, bounds.minX), max(bounds.minX, bounds.maxX - rect.width))
        moved.origin.y = min(max(rect.minY, bounds.minY), max(bounds.minY, bounds.maxY - rect.height))
        return moved
    }

    /// Positions around a disc, the nearest first: under, over, right, left, then ever further
    /// down, up, right and left, by whole label heights.
    private static func candidates(size: CGSize, anchor: CGPoint, radius: CGFloat) -> [CGRect] {
        let reach = radius + gap
        func rect(_ x: CGFloat, _ y: CGFloat) -> CGRect { CGRect(x: x, y: y, width: size.width, height: size.height) }
        var result = [
            rect(anchor.x - size.width / 2, anchor.y + reach),
            rect(anchor.x - size.width / 2, anchor.y - reach - size.height),
            rect(anchor.x + reach, anchor.y - size.height / 2),
            rect(anchor.x - reach - size.width, anchor.y - size.height / 2),
        ]
        for step in 1...6 {
            let shift = CGFloat(step) * (size.height + 2)
            result.append(rect(anchor.x - size.width / 2, anchor.y + reach + shift))
            result.append(rect(anchor.x - size.width / 2, anchor.y - reach - size.height - shift))
            result.append(rect(anchor.x + reach, anchor.y - size.height / 2 + shift))
            result.append(rect(anchor.x + reach, anchor.y - size.height / 2 - shift))
            result.append(rect(anchor.x - reach - size.width, anchor.y - size.height / 2 + shift))
            result.append(rect(anchor.x - reach - size.width, anchor.y - size.height / 2 - shift))
        }
        return result
    }

    private static func area(of rect: CGRect, overlapping others: [CGRect]) -> CGFloat {
        others.reduce(0) { total, other in
            let overlap = rect.intersection(other)
            return overlap.isNull ? total : total + overlap.width * overlap.height
        }
    }
}

/// Marks the point a label belongs to, in the coordinates of the `MarkerLabelLayout`.
private struct LabelAnchorKey: LayoutValueKey {
    static let defaultValue: CGPoint? = nil
}

private struct LabelRadiusKey: LayoutValueKey {
    static let defaultValue: CGFloat = 30
}

private struct LabelSelectedKey: LayoutValueKey {
    static let defaultValue = false
}

extension View {
    /// The centre of the disc this label names, and the radius that disc takes (halo included).
    /// The selected one is placed first, so its name gets the best spot whatever its z-order.
    func labelAnchor(_ point: CGPoint, radius: CGFloat = 30, isSelected: Bool = false) -> some View {
        layoutValue(key: LabelAnchorKey.self, value: point)
            .layoutValue(key: LabelRadiusKey.self, value: radius)
            .layoutValue(key: LabelSelectedKey.self, value: isSelected)
    }
}

/// Lays name labels out in one layer above the discs. Each label goes where it covers no disc,
/// no `obstacles` (such as my own dot) and no label placed before it; the first subview has the
/// best choice, so list the selected friend and the nearest ones first.
struct MarkerLabelLayout: Layout {
    /// Areas the labels keep off, in the layout's own coordinates.
    var obstacles: [CGRect] = []
    /// Areas the labels keep off when they can (place pins).
    var softObstacles: [CGRect] = []

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        // The selected label first (best choice), then the others in the order given; the views
        // keep their own order, which is their z-order.
        let all = subviews.filter { $0[LabelAnchorKey.self] != nil }
        let placeable = all.filter { $0[LabelSelectedKey.self] } + all.filter { !$0[LabelSelectedKey.self] }
        let anchors = placeable.compactMap { $0[LabelAnchorKey.self] }
        let sizes = placeable.map { $0.sizeThatFits(.unspecified) }
        let radii = placeable.map { $0[LabelRadiusKey.self] }
        // The layout's own area: on the map it is the part inside the safe-area insets, that is,
        // what the bars, the card and the panel leave free, so a disc under them has no label.
        let free = CGRect(origin: .zero, size: bounds.size)
        let frames = MarkerLabelPlacement.place(
            anchors: anchors, sizes: sizes, radii: radii, obstacles: obstacles,
            softObstacles: softObstacles, bounds: free.insetBy(dx: 4, dy: 4)
        )
        for (subview, frame) in zip(placeable, frames) {
            if let frame {
                subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), anchor: .topLeading, proposal: .unspecified)
            } else {
                // Its disc is off the screen: the label goes too, far away.
                subview.place(at: CGPoint(x: bounds.minX - 10_000, y: bounds.minY - 10_000), anchor: .topLeading, proposal: .unspecified)
            }
        }
    }
}

extension MarkerLabelLayout {
    /// The area my own dot and its "Tu" label take around `center`, for `obstacles`.
    static func meObstacle(at center: CGPoint) -> CGRect {
        CGRect(x: center.x - 18, y: center.y - 14, width: 36, height: 48)
    }
}

#if DEBUG
#Preview("Cinci prieteni la 20 m") {
    // Five discs within a few tens of points of my dot: no label may touch another or my dot.
    let me = CGPoint(x: 150, y: 150)
    let anchors = [CGPoint(x: 155, y: 160), CGPoint(x: 165, y: 130), CGPoint(x: 175, y: 140), CGPoint(x: 140, y: 170), CGPoint(x: 135, y: 175)]
    let names = ["Ana 5 m", "Ioana 14 m", "Cristi 16 m", "Radu 15 m", "Vlad 18 m"]
    let sizes = names.map { CGSize(width: CGFloat($0.count) * 7 + 14, height: 20) }
    let obstacle = MarkerLabelLayout.meObstacle(at: me)
    let frames = MarkerLabelPlacement.place(
        anchors: anchors, sizes: sizes, radii: anchors.map { _ in 30 }, obstacles: [obstacle],
        bounds: CGRect(x: 4, y: 4, width: 312, height: 312)
    ).compactMap { $0 }
    let overlaps = frames.indices.contains { i in
        frames.indices.contains { j in j > i && frames[i].intersects(frames[j]) } || frames[i].intersects(obstacle)
    }
    return ZStack(alignment: .topLeading) {
        Color(.systemGray6)
        ForEach(anchors.indices, id: \.self) { i in
            Circle().fill(.pink).frame(width: 38, height: 38).position(anchors[i])
            Text(names[i]).font(.caption).frame(width: sizes[i].width, height: sizes[i].height)
                .background(.white, in: Capsule()).position(x: frames[i].midX, y: frames[i].midY)
        }
        Circle().fill(.blue).frame(width: 20, height: 20).position(me)
        Text(overlaps ? "LABELS OVERLAP" : "no label overlap").font(.caption2).foregroundStyle(.red)
    }
    .frame(width: 320, height: 320)
}
#endif
