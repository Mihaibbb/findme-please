import SwiftUI
import UIKit

/// The two halves of the QR screen.
enum QRMode: Hashable {
    /// The camera, to join a friend's group.
    case scan
    /// My group's code, for others to scan.
    case myCode
}

/// A two-segment switch in the manner of a payment app's "receive / pay" switch: one neutral
/// glass track holding both labels, and a filled capsule that slides under the chosen one.
///
/// Colours are fixed so the text always reads: the chosen label is `onPrimary` on the SOLID brand
/// colour (4.5:1 at least, see `BrandTheme`), the other label is the primary text colour on the
/// neutral track. The capsule
/// is not tinted glass on purpose: tinted glass takes on what is behind it, and a label in the
/// accent colour over it came out blue on blue.
/// With Reduce Motion on the capsule jumps. Each segment is at least 48 pt tall; at accessibility
/// text sizes the segments stack, so neither label is cut.
struct QRPillSwitch: View {
    @Binding var selection: QRMode
    @Namespace private var thumb
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    private let pills: [(mode: QRMode, title: String, symbol: String)] = [
        (.scan, Strings.qrPillScan, "qrcode.viewfinder"),
        (.myCode, Strings.qrPillMyCode, "qrcode"),
    ]

    var body: some View {
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))
        layout {
            ForEach(pills, id: \.mode) { pill in
                let isSelected = selection == pill.mode
                Button { select(pill.mode) } label: {
                    Label(pill.title, systemImage: pill.symbol)
                        .font(.headline)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(isSelected ? BrandTheme.active.onPrimary : Color.primary)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .padding(.horizontal, 12)
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(BrandTheme.active.primary)
                                    .shadow(color: BrandTheme.active.primary.opacity(0.35), radius: 8, y: 3)
                                    .matchedGeometryEffect(id: "thumb", in: thumb)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(4)
        .glassRounded(stacked ? 30 : 100)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Strings.qrSwitchLabel)
    }

    private func select(_ mode: QRMode) {
        guard mode != selection else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if reduceMotion {
            selection = mode
        } else {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) { selection = mode }
        }
    }
}

#Preview("Scanează") {
    @Previewable @State var mode = QRMode.scan
    QRPillSwitch(selection: $mode).padding()
}

#Preview("Codul meu, text mare") {
    @Previewable @State var mode = QRMode.myCode
    QRPillSwitch(selection: $mode).padding().environment(\.dynamicTypeSize, .accessibility3)
}
