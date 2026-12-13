import SwiftUI

// The flat geometric decoration of the recap cards: checkers, concentric arcs, stripes, dots and
// squiggles, drawn in code in the theme's colours. No gradient, no randomness: the same card always
// gets the same drawing, and each card kind picks different pieces and corners. Drawn with
// `Canvas` and `Shape`, so `ImageRenderer` renders them for the shared image.

/// Which corner of its frame a piece of decoration grows from.
enum PatternCorner: Int, CaseIterable {
    case topLeading, topTrailing, bottomLeading, bottomTrailing

    var isTop: Bool { self == .topLeading || self == .topTrailing }
    var isLeading: Bool { self == .topLeading || self == .bottomLeading }
}

/// A chessboard of `columns` squares across, as many rows as fit; `first` is the colour of the
/// top-left square, `second` the other (`nil` leaves the other squares empty).
struct CheckerField: View {
    let columns: Int
    var first: Color
    var second: Color?

    var body: some View {
        Canvas { context, size in
            let cell = size.width / CGFloat(columns)
            let rows = Int((size.height / cell).rounded(.up))
            for row in 0..<rows {
                for column in 0..<columns {
                    let isFirst = (row + column).isMultiple(of: 2)
                    guard let color = isFirst ? first : second else { continue }
                    let rect = CGRect(x: CGFloat(column) * cell, y: CGFloat(row) * cell, width: cell + 0.5, height: cell + 0.5)
                    context.fill(Path(rect), with: .color(color))
                }
            }
        }
    }
}

/// Concentric quarter circles around a corner of the frame: `rings` rings, each `ring` wide with a
/// gap of the same size; the ring lines are `color`.
struct ArcField: View {
    let corner: PatternCorner
    let rings: Int
    let ring: CGFloat
    let color: Color

    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: corner.isLeading ? 0 : size.width, y: corner.isTop ? 0 : size.height)
            for index in stride(from: rings, through: 1, by: -1) {
                let radius = CGFloat(index) * ring * 2
                let circle = Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
                context.stroke(circle, with: .color(color), lineWidth: ring)
            }
        }
        .clipped()
    }
}

/// Parallel bands across the frame: `count` bands of `color`, each as thick as the gap after it.
struct StripeField: View {
    let count: Int
    let color: Color
    var vertical = false

    var body: some View {
        Canvas { context, size in
            let length = vertical ? size.width : size.height
            let step = length / CGFloat(count * 2)
            for index in 0..<count {
                let start = CGFloat(index) * step * 2
                let rect = vertical
                    ? CGRect(x: start, y: 0, width: step, height: size.height)
                    : CGRect(x: 0, y: start, width: size.width, height: step)
                context.fill(Path(rect), with: .color(color))
            }
        }
    }
}

/// A grid of dots, `columns` across and `rows` down.
struct DotGrid: View {
    let columns: Int
    let rows: Int
    let color: Color
    var radius: CGFloat = 2.5

    var body: some View {
        Canvas { context, size in
            let dx = size.width / CGFloat(max(1, columns))
            let dy = size.height / CGFloat(max(1, rows))
            for row in 0..<rows {
                for column in 0..<columns {
                    let center = CGPoint(x: (CGFloat(column) + 0.5) * dx, y: (CGFloat(row) + 0.5) * dy)
                    context.fill(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)),
                                 with: .color(color))
                }
            }
        }
    }
}

/// A thin wavy line across the frame's width, `waves` full waves.
struct Squiggle: Shape {
    var waves: Int

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let steps = max(8, waves * 16)
        for step in 0...steps {
            let t = CGFloat(step) / CGFloat(steps)
            let point = CGPoint(x: rect.minX + t * rect.width, y: rect.midY + sin(t * CGFloat(waves) * 2 * .pi) * rect.height / 2)
            if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        return path
    }
}
