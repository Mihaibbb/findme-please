import SwiftUI

/// The two halves of the QR screen.
enum QRMode: Hashable {
    /// The camera, to join a friend's group.
    case scan
    /// My group's code, for others to scan.
    case myCode
}

/// A two-pill switch in the manner of a payment app's "receive / pay" switch: both pills are
/// outlined, and a filled capsule slides from one to the other (a matched geometry effect).
/// With Reduce Motion on the capsule jumps. Each pill is at least 52 pt tall; at accessibility
/// text sizes the pills stack, so neither label is cut.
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
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 8))
            : AnyLayout(HStackLayout(spacing: 8))
        layout {
            ForEach(pills, id: \.mode) { pill in
                Button { select(pill.mode) } label: {
                    Label(pill.title, systemImage: pill.symbol)
                        .font(.headline)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(selection == pill.mode ? Color.white : Color.accentColor)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .padding(.horizontal, 12)
                        .background {
                            ZStack {
                                Capsule().strokeBorder(Color.accentColor, lineWidth: 1.5)
                                if selection == pill.mode {
                                    Capsule()
                                        .fill(Color.accentColor)
                                        .matchedGeometryEffect(id: "thumb", in: thumb)
                                }
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == pill.mode ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Strings.qrSwitchLabel)
    }

    private func select(_ mode: QRMode) {
        guard mode != selection else { return }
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
