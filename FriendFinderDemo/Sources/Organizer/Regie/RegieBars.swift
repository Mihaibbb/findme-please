import SwiftUI

/// A horizontal bar whose length is a share of the card's width. Drawn by hand: the name of
/// what it measures goes on its own line above, so long names never collide with each other.
struct RegieBar: View {
    let fraction: Double
    var color: Color = .white
    var height: CGFloat = 10

    var body: some View {
        GeometryReader { proxy in
            Capsule().fill(Color.white.opacity(0.10))
                .overlay(alignment: .leading) {
                    Capsule().fill(color)
                        .frame(width: fraction <= 0 ? 0 : max(height, proxy.size.width * min(fraction, 1)))
                }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// The greys of a chart's other series, light to dark (the desktop's `seriesLight/Mid/Dim`).
enum RegieSeries {
    static let light = BrandTheme.color(hex: "#F2F2F2")
    static let mid = BrandTheme.color(hex: "#B8B8B8")
    static let dim = BrandTheme.color(hex: "#8A8A8A")
}

/// A figure and its bar, the name on its own line: "Livrate  4.321" over a bar.
struct RegieBarRow: View {
    let label: String
    let value: String
    var detail: String?
    let fraction: Double
    var color: Color = .white
    var labelColor: Color = .white

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.subheadline.weight(.semibold)).foregroundStyle(labelColor)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                RegieBar(fraction: fraction, color: color)
                Text(value).font(.subheadline.weight(.bold).monospacedDigit()).foregroundStyle(.white)
                    .frame(minWidth: 52, alignment: .trailing)
                if let detail {
                    Text(detail).font(.footnote.monospacedDigit()).foregroundStyle(ShellPalette.onHeroSecondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}
