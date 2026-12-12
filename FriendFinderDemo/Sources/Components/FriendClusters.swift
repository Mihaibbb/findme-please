import FriendFinderKit
import SwiftUI

/// Friends whose discs would overlap on screen, drawn as one bubble with their number, as in
/// Find My. Pure: screen points in, groups out. The groups follow the zoom: zoom in and they come
/// apart by themselves.
struct FriendCluster: Identifiable, Equatable {
    /// At least two friends, nearest the first in the list's order.
    let members: [FriendID]
    /// Where the bubble is drawn: the middle of its members' discs.
    let center: CGPoint

    var id: FriendID { members[0] }
}

@MainActor enum FriendClusters {
    /// Two discs closer than this, in points, overlap, and are one bubble.
    static let overlapDistance: CGFloat = FriendMarker.discSize
    /// The bubble's diameter.
    static let bubbleSize: CGFloat = 40

    /// The groups of two or more discs that overlap, each friend in at most one. A friend in
    /// `apart` (the selected one) is never grouped, so her disc and name stay in view.
    static func make(points: [(id: FriendID, point: CGPoint)], apart: FriendID? = nil) -> [FriendCluster] {
        let items = points.filter { $0.id != apart }
        guard items.count > 1 else { return [] }
        // Union-find over the pairs that overlap.
        var parent = Array(items.indices)
        func root(_ index: Int) -> Int {
            var index = index
            while parent[index] != index {
                parent[index] = parent[parent[index]]
                index = parent[index]
            }
            return index
        }
        for i in items.indices {
            for j in items.indices where j > i {
                let dx = items[i].point.x - items[j].point.x
                let dy = items[i].point.y - items[j].point.y
                if hypot(dx, dy) < overlapDistance {
                    parent[root(j)] = root(i)
                }
            }
        }
        var groups: [Int: [Int]] = [:]
        for index in items.indices { groups[root(index), default: []].append(index) }
        return groups.values
            .filter { $0.count > 1 }
            .map { indices in
                let x = indices.map { items[$0].point.x }.reduce(0, +) / CGFloat(indices.count)
                let y = indices.map { items[$0].point.y }.reduce(0, +) / CGFloat(indices.count)
                return FriendCluster(members: indices.map { items[$0].id }, center: CGPoint(x: x, y: y))
            }
            .sorted { $0.members[0].rawValue < $1.members[0].rawValue }
    }
}

/// The bubble: the number of friends in it.
struct FriendClusterBubble: View {
    let count: Int

    /// A deep indigo in both modes, so the white number keeps its contrast on a dark map too.
    private static let fill = Color(red: 0.29, green: 0.27, blue: 0.78)

    var body: some View {
        Text("\(count)")
            .font(.system(size: 17, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: FriendClusters.bubbleSize, height: FriendClusters.bubbleSize)
            .background(Self.fill, in: Circle())
            .overlay { Circle().strokeBorder(.white, lineWidth: 3) }
            .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
            .dynamicTypeSize(...DynamicTypeSize.large)
    }
}
