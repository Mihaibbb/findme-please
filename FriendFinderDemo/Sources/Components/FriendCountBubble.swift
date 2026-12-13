import SwiftUI

/// Friends too close together, or too close to me, to draw as discs at this zoom: one round bubble
/// with how many they are, or, for a single friend, her initial in her colour. Not read by
/// VoiceOver: each friend's own marker still is.
struct FriendCountBubble: View {
    let text: String
    /// The friend's colour, for a bubble that stands for one friend.
    var tint: Color?
    let isSelected: Bool

    /// What the bubble covers on screen, selected ring included, for the label layout.
    static let footprint: CGFloat = DiscArrangement.bubbleSize + 6

    var body: some View {
        Text(text)
            .font(.system(size: 15, weight: .bold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(.primary)
            .frame(width: DiscArrangement.bubbleSize, height: DiscArrangement.bubbleSize)
            .background(.regularMaterial, in: Circle())
            .overlay {
                Circle().strokeBorder(isSelected ? BrandTheme.active.primary : (tint ?? Color.secondary).opacity(tint == nil ? 0.6 : 1), lineWidth: isSelected ? 3 : 2)
            }
            .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
            .dynamicTypeSize(...DynamicTypeSize.large)
            .accessibilityHidden(true)
    }
}
