import CoreGraphics

/// Decides where each friend's disc is drawn, from where the friends really are on screen. Pure:
/// points in, placements out.
///
/// A disc is drawn at its true place, at every zoom. Two things can stop that, and each has a
/// ceiling in points that does not grow when the map zooms out:
///
/// - Discs that overlap each other (their centres closer than `mergeDistance`) become one count
///   bubble at their average place. Spreading them apart would put each farther from where it
///   really is the more the map zooms out.
/// - A disc that would sit under my dot or my "Tu" is moved just far enough to stand clear (the
///   shortest of straight away from me and straight along an axis, `NearMe`), but only as far
///   as `maxNudge`. A friend who needs more than that to clear me is, with the others in
///   the same case, one bubble beside my marker with a thin line to where they are. The bubble's
///   own move is the size of my marker and stays that, however far out the map is zoomed.
enum DiscArrangement {
    /// Discs whose centres are closer than this (points) overlap by more than a quarter of their
    /// width and are merged.
    static let mergeDistance: CGFloat = 28
    /// The most a disc is moved to clear my marker before the friends there are merged, in points.
    static let maxNudge: CGFloat = 12
    /// The count bubble's diameter, in points; smaller than a disc.
    static let bubbleSize: CGFloat = 32

    /// One disc or one count bubble.
    struct Placed: Equatable {
        /// Indices into the input points.
        let members: [Int]
        /// True for a bubble, which stands for its members instead of drawing a disc. More than one
        /// member is a count; one is a friend too close to me for her disc, shown small.
        let isBubble: Bool
        /// Where it really is (the average, for a bubble).
        let trueCenter: CGPoint
        /// Where it is drawn.
        let center: CGPoint
        /// True when `center` is not `trueCenter`: a leader line is due.
        let isDisplaced: Bool
        /// The unit direction from me toward it.
        let direction: CGVector
    }

    /// - Parameters:
    ///   - points: where each friend really is on screen.
    ///   - me: where my dot is, if drawn.
    ///   - discRadius: half of what a disc covers.
    static func arrange(points: [CGPoint], me: CGPoint?, discRadius: CGFloat) -> [Placed] {
        guard !points.isEmpty else { return [] }
        let bubbleRadius = bubbleSize / 2
        var placed = clusters(of: points).map { members in
            place(members, points: points, me: me, bubble: members.count > 1, radius: members.count > 1 ? bubbleRadius : discRadius)
        }
        guard let me else { return placed }
        // Everything that needs more than `maxNudge` to clear me is collapsed into one.
        let crowded = placed.indices.filter { placed[$0].isDisplaced && distance(placed[$0].center, placed[$0].trueCenter) > maxNudge }
        guard !crowded.isEmpty else { return placed }
        let members = crowded.flatMap { placed[$0].members }.sorted()
        let merged = place(members, points: points, me: me, bubble: true, radius: bubbleRadius)
        placed = placed.enumerated().filter { !crowded.contains($0.offset) }.map(\.element)
        placed.append(merged)
        return placed
    }

    /// Groups of indices whose points are linked by distances under `mergeDistance`, each group in
    /// ascending order, groups ordered by their first index.
    private static func clusters(of points: [CGPoint]) -> [[Int]] {
        var parent = Array(points.indices)
        func root(_ index: Int) -> Int {
            var current = index
            while parent[current] != current {
                parent[current] = parent[parent[current]]
                current = parent[current]
            }
            return current
        }
        for a in points.indices {
            for b in points.indices where b > a && distance(points[a], points[b]) < mergeDistance {
                parent[root(b)] = root(a)
            }
        }
        var groups: [Int: [Int]] = [:]
        for index in points.indices { groups[root(index), default: []].append(index) }
        return groups.values.map { $0.sorted() }.sorted { $0[0] < $1[0] }
    }

    private static func place(_ members: [Int], points: [CGPoint], me: CGPoint?, bubble: Bool, radius: CGFloat) -> Placed {
        let sum = members.reduce(CGPoint.zero) { CGPoint(x: $0.x + points[$1].x, y: $0.y + points[$1].y) }
        let center = CGPoint(x: sum.x / CGFloat(members.count), y: sum.y / CGFloat(members.count))
        guard let me else {
            return Placed(members: members, isBubble: bubble, trueCenter: center, center: center, isDisplaced: false, direction: CGVector(dx: 0, dy: 1))
        }
        let clearance = NearMe.cleared(marker: center, me: me, radius: radius)
        return Placed(
            members: members, isBubble: bubble, trueCenter: center, center: clearance.point,
            isDisplaced: clearance.isDisplaced, direction: clearance.direction
        )
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }
}
