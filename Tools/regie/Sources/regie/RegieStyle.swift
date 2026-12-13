import SwiftUI

// The Regie's look: the brand accent on a deep navy night, a slowly drifting network of
// connected dots behind everything, glossy spheres floating at the edges, and clear glass
// cards on top. Only drawing lives here; ContentView keeps the behaviour.

// MARK: - Palette

enum Brand {
    // ── Change the accent here: every highlight, line, dot, button and sphere follows it. ──
    /// The logo's blue (#1848D8).
    static let accent = Color(red: 0x18 / 255, green: 0x48 / 255, blue: 0xD8 / 255)
    /// A lighter blue for the top of gradients, the dots and text on the night (#5B84EE).
    static let accentLight = Color(red: 0x5B / 255, green: 0x84 / 255, blue: 0xEE / 255)
    /// The logo's light blue, for lines, labels and quiet details (#A8C0F0).
    static let accentSoft = Color(red: 0xA8 / 255, green: 0xC0 / 255, blue: 0xF0 / 255)
    /// The logo's navy, the background's lighter end (#0D1638).
    static let navy = Color(red: 0x0D / 255, green: 0x16 / 255, blue: 0x38 / 255)
    /// The background's darkest end (#050817).
    static let ink = Color(red: 0x05 / 255, green: 0x08 / 255, blue: 0x17 / 255)

    // States keep their meaning, in tones that sit well on the night background. "Live" is a
    // plain green so it never reads as the accent.
    static let live = Color(red: 0x5B / 255, green: 0xE3 / 255, blue: 0x7D / 255)
    static let warning = Color(red: 0xFF / 255, green: 0xB8 / 255, blue: 0x4D / 255)
    static let danger = Color(red: 0xFF / 255, green: 0x5C / 255, blue: 0x6C / 255)

    static let textDim = Color.white.opacity(0.64)
    static let textFaint = Color.white.opacity(0.42)

    static let buttonGradient = LinearGradient(
        colors: [accentLight, accent], startPoint: .top, endPoint: .bottom
    )
}

// MARK: - Background

/// The window's backdrop: a navy gradient, two glossy spheres and a network of dots that
/// drift and link up when they come near each other. Still when Reduce Motion is on.
struct MeshBackground: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, size in
                MeshPainter.paint(in: &context, size: size, time: time)
            }
        }
        .background(
            LinearGradient(colors: [Brand.ink, Brand.navy], startPoint: .topLeading, endPoint: .bottomTrailing)
        )
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private enum MeshPainter {
    static let nodeCount = 46
    static let linkDistance: CGFloat = 170

    static func paint(in context: inout GraphicsContext, size: CGSize, time: Double) {
        paintGlows(in: &context, size: size, time: time)
        let shortSide = min(size.width, size.height)
        let bigSphere = CGPoint(x: size.width * 0.93 + CGFloat(14 * sin(time * 0.21)),
                                y: size.height * 0.16 + CGFloat(18 * cos(time * 0.17)))
        let smallSphere = CGPoint(x: size.width * 0.05 + CGFloat(12 * cos(time * 0.19)),
                                  y: size.height * 0.94 + CGFloat(16 * sin(time * 0.23)))
        paintSphere(in: &context, center: bigSphere, radius: shortSide * 0.20)
        paintSphere(in: &context, center: smallSphere, radius: shortSide * 0.15)
        paintNetwork(in: &context, size: size, time: time)
    }

    /// Two large soft lights that slowly wander.
    private static func paintGlows(in context: inout GraphicsContext, size: CGSize, time: Double) {
        let firstX: Double = 0.30 + 0.05 * sin(time * 0.07)
        let firstY: Double = 0.25 + 0.06 * cos(time * 0.05)
        let secondX: Double = 0.75 + 0.05 * cos(time * 0.06)
        let secondY: Double = 0.80 + 0.05 * sin(time * 0.08)
        let glows: [(CGPoint, CGFloat, Color)] = [
            (CGPoint(x: size.width * firstX, y: size.height * firstY), size.width * 0.45, Brand.accent.opacity(0.28)),
            (CGPoint(x: size.width * secondX, y: size.height * secondY), size.width * 0.40, Brand.accentSoft.opacity(0.16))
        ]
        for (center, radius, color) in glows {
            let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
            context.fill(Path(ellipseIn: rect), with: .radialGradient(
                Gradient(colors: [color, color.opacity(0)]),
                center: center, startRadius: 0, endRadius: radius
            ))
        }
    }

    /// A glossy blue sphere lit from the upper left, with a halo and a small reflection.
    private static func paintSphere(in context: inout GraphicsContext, center: CGPoint, radius: CGFloat) {
        let halo = radius * 1.6
        context.fill(Path(ellipseIn: CGRect(x: center.x - halo, y: center.y - halo, width: halo * 2, height: halo * 2)),
                     with: .radialGradient(Gradient(colors: [Brand.accent.opacity(0.35), Brand.accent.opacity(0)]),
                                           center: center, startRadius: radius * 0.8, endRadius: halo))
        let body = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        let light = CGPoint(x: center.x - radius * 0.35, y: center.y - radius * 0.4)
        context.fill(Path(ellipseIn: body), with: .radialGradient(
            Gradient(stops: [
                .init(color: Color(red: 0.88, green: 0.92, blue: 1), location: 0),
                .init(color: Brand.accentLight, location: 0.25),
                .init(color: Brand.accent, location: 0.6),
                .init(color: Brand.navy, location: 1)
            ]),
            center: light, startRadius: 0, endRadius: radius * 1.5
        ))
        // Rim light at the bottom right, so it reads as glass and not as a flat disc.
        context.stroke(Path(ellipseIn: body.insetBy(dx: 1, dy: 1)), with: .linearGradient(
            Gradient(colors: [Color.white.opacity(0.05), Brand.accentSoft.opacity(0.55)]),
            startPoint: CGPoint(x: body.minX, y: body.minY), endPoint: CGPoint(x: body.maxX, y: body.maxY)
        ), lineWidth: 2)
        let shine = CGRect(x: light.x - radius * 0.28, y: light.y - radius * 0.16, width: radius * 0.42, height: radius * 0.24)
        context.fill(Path(ellipseIn: shine), with: .color(.white.opacity(0.55)))
    }

    /// The drifting dots, linked by lines that fade with distance, and a few that send a ring.
    private static func paintNetwork(in context: inout GraphicsContext, size: CGSize, time: Double) {
        var points: [CGPoint] = []
        points.reserveCapacity(nodeCount)
        for index in 0..<nodeCount {
            let baseX = random(index, 1), baseY = random(index, 2)
            let speed = 0.05 + random(index, 3) * 0.08
            let phase = random(index, 4) * 2 * .pi
            let x: Double = baseX + 0.035 * sin(time * speed + phase)
            let y: Double = baseY + 0.045 * cos(time * speed * 0.8 + phase)
            points.append(CGPoint(x: CGFloat(x) * size.width, y: CGFloat(y) * size.height))
        }
        for i in 0..<points.count {
            for j in (i + 1)..<points.count {
                let dx = points[i].x - points[j].x, dy = points[i].y - points[j].y
                let distance = (dx * dx + dy * dy).squareRoot()
                guard distance < linkDistance else { continue }
                var line = Path()
                line.move(to: points[i])
                line.addLine(to: points[j])
                let strength = 1 - distance / linkDistance
                context.stroke(line, with: .color(Brand.accentSoft.opacity(0.28 * strength)), lineWidth: 1)
            }
        }
        for (index, point) in points.enumerated() {
            let radius = CGFloat(1.6 + random(index, 5) * 2.2)
            let glow = radius * 4
            context.fill(Path(ellipseIn: CGRect(x: point.x - glow, y: point.y - glow, width: glow * 2, height: glow * 2)),
                         with: .radialGradient(Gradient(colors: [Brand.accentLight.opacity(0.35), Brand.accentLight.opacity(0)]),
                                               center: point, startRadius: 0, endRadius: glow))
            context.fill(Path(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)),
                         with: .color(Brand.accentSoft.opacity(0.9)))
            // Every seventh dot sends a ring now and then, like a phone passing a message on.
            if index % 7 == 0 {
                let cycle = (time * 0.35 + random(index, 6) * 3).truncatingRemainder(dividingBy: 3) / 3
                let ring = radius + CGFloat(cycle) * 34
                context.stroke(Path(ellipseIn: CGRect(x: point.x - ring, y: point.y - ring, width: ring * 2, height: ring * 2)),
                               with: .color(Brand.accentSoft.opacity(0.5 * (1 - cycle))), lineWidth: 1.2)
            }
        }
    }

    /// A fixed pseudo-random number in 0..<1 for a dot and a property, the same on every frame.
    private static func random(_ index: Int, _ salt: Int) -> Double {
        let value = sin(Double(index * 127 + salt * 311) * 12.9898) * 43758.5453
        return value - value.rounded(.down)
    }
}

// MARK: - Glass

/// How the cards look.
///
/// On macOS 26 and later the cards are Apple's Liquid Glass (`glassEffect`): they bend and
/// light the moving dots behind them. On older macOS they fall back to `GlassBackground`, a
/// tinted clear glass drawn by hand.
enum GlassStyle {
    /// Liquid Glass variant: `true` = the clear variant (the dots show through the most),
    /// `false` = the regular variant (more frosted, text reads more easily on a projector).
    static let liquidIsClear = true
    /// How dark the glass is tinted, 0 = not at all, 1 = solid. Raise it if text is hard to read.
    static let tint: Double = 0.42
}

/// A card's glass: Liquid Glass on macOS 26 and later, `GlassBackground` before.
struct LiquidGlass: ViewModifier {
    var cornerRadius: CGFloat
    var isHighlighted: Bool

    #if compiler(>=6.2)
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            content
                .glassEffect(glass, in: shape)
                .overlay {
                    if isHighlighted {
                        shape.strokeBorder(Brand.accentSoft.opacity(0.85), lineWidth: 1.5)
                    }
                }
                .shadow(color: Brand.accent.opacity(isHighlighted ? 0.4 : 0), radius: 18)
        } else {
            content.background(GlassBackground(cornerRadius: cornerRadius, isHighlighted: isHighlighted))
        }
    }

    @available(macOS 26.0, *)
    private var glass: Glass {
        let base: Glass = GlassStyle.liquidIsClear ? .clear : .regular
        let tint = isHighlighted ? Brand.accent.opacity(0.22) : Brand.navy.opacity(GlassStyle.tint * 0.6)
        return base.tint(tint)
    }
    #else
    // Built with an SDK older than macOS 26 (Xcode before 26): no Liquid Glass to call.
    func body(content: Content) -> some View {
        content.background(GlassBackground(cornerRadius: cornerRadius, isHighlighted: isHighlighted))
    }
    #endif
}

/// Liquid Glass on any small control (buttons, pills, fields, the segmented control) on macOS 26
/// and later, so the whole window, not only the cards, bends and lights the dots behind it.
/// Before macOS 26 it draws the old flat fill and hairline instead.
struct ControlGlass<S: InsettableShape>: ViewModifier {
    var shape: S
    /// A colour mixed into the glass; nil keeps it neutral.
    var tint: Color?
    /// Whether the glass reacts to the pointer (scales and lights up), for things you click.
    var isInteractive: Bool
    var fallbackFill: Color
    var fallbackStroke: Color

    #if compiler(>=6.2)
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            let base: Glass = GlassStyle.liquidIsClear ? .clear : .regular
            content.glassEffect(base.tint(tint).interactive(isInteractive), in: shape)
        } else {
            fallback(content)
        }
    }
    #else
    func body(content: Content) -> some View { fallback(content) }
    #endif

    private func fallback(_ content: Content) -> some View {
        content
            .background(shape.fill(fallbackFill))
            .overlay(shape.strokeBorder(fallbackStroke, lineWidth: 1))
    }
}

extension View {
    /// Liquid Glass in `shape` on macOS 26 and later; the given flat fill and hairline before.
    func controlGlass<S: InsettableShape>(
        in shape: S,
        tint: Color? = nil,
        interactive: Bool = false,
        fallbackFill: Color,
        fallbackStroke: Color = Color.white.opacity(0.14)
    ) -> some View {
        modifier(ControlGlass(shape: shape, tint: tint, isInteractive: interactive,
                              fallbackFill: fallbackFill, fallbackStroke: fallbackStroke))
    }
}

/// The hand-drawn glass for macOS before 26: a clear tint with no blur, so the moving dots stay
/// visible through every card.
struct GlassBackground: View {
    var cornerRadius: CGFloat = 24
    var isHighlighted = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        ZStack {
            shape.fill(LinearGradient(
                colors: [Brand.navy.opacity(GlassStyle.tint), Brand.ink.opacity(GlassStyle.tint * 0.75)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ))
            shape.fill(LinearGradient(
                colors: [Color.white.opacity(0.07), Color.white.opacity(0.015)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ))
            shape.strokeBorder(LinearGradient(
                colors: isHighlighted
                    ? [Brand.accentSoft.opacity(0.95), Brand.accent.opacity(0.6)]
                    : [Color.white.opacity(0.26), Color.white.opacity(0.04)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ), lineWidth: isHighlighted ? 1.5 : 1)
        }
        // Only the selected card glows; a dark drop shadow would show through the clear glass
        // and hide the dots again.
        .shadow(color: Brand.accent.opacity(isHighlighted ? 0.4 : 0), radius: 18)
    }
}

extension View {
    /// A glass card with padding.
    func glassCard(padding: CGFloat = 24, cornerRadius: CGFloat = 24, highlighted: Bool = false) -> some View {
        self
            .padding(padding)
            .liquidGlass(cornerRadius: cornerRadius, highlighted: highlighted)
    }

    /// Glass behind this view, in a rounded rectangle (no padding added).
    func liquidGlass(cornerRadius: CGFloat = 24, highlighted: Bool = false) -> some View {
        modifier(LiquidGlass(cornerRadius: cornerRadius, isHighlighted: highlighted))
    }

    /// A text field or editor on a dark well inside a card.
    func glassField(cornerRadius: CGFloat = 12) -> some View {
        self
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .controlGlass(
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous),
                tint: Color.black.opacity(0.35),
                fallbackFill: Color.black.opacity(0.28)
            )
    }
}

// MARK: - Section heading

/// A small spaced-out label over a bold title, like the brand sheet's "LOGO · 3 DIRECȚII".
struct SectionHeading: View {
    let eyebrow: String
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(eyebrow.uppercased())
                .font(.caption.weight(.bold))
                .tracking(2)
                .foregroundStyle(Brand.accentSoft)
            Text(title)
                .font(.title.weight(.heavy))
                .foregroundStyle(.white)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Buttons

/// The main action: a glowing blue capsule.
struct GlowButtonStyle: ButtonStyle {
    var color: Color = Brand.accent

    func makeBody(configuration: Configuration) -> some View {
        GlowButton(configuration: configuration, color: color)
    }

    private struct GlowButton: View {
        let configuration: ButtonStyleConfiguration
        let color: Color
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .font(.title3.weight(.bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 26)
                .padding(.vertical, 11)
                .controlGlass(
                    in: Capsule(),
                    tint: color.opacity(0.85),
                    interactive: true,
                    fallbackFill: color,
                    fallbackStroke: Color.white.opacity(0.35)
                )
                // A window that is not the active one (the presenter clicked the phone mirror)
                // draws tinted glass grey: the solid blue under it keeps the button blue.
                .background(Capsule().fill(color.opacity(0.9)))
                .shadow(color: color.opacity(isEnabled ? (isHovered ? 0.8 : 0.55) : 0), radius: isHovered ? 20 : 14)
                .scaleEffect(configuration.isPressed ? 0.97 : 1)
                .opacity(isEnabled ? 1 : 0.38)
                .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
                .animation(.easeOut(duration: 0.2), value: isHovered)
                .onHover { isHovered = $0 }
                .contentShape(Capsule())
        }
    }
}

/// A secondary action: a glass capsule that lights up under the pointer.
struct GlassButtonStyle: ButtonStyle {
    var isCompact = false

    func makeBody(configuration: Configuration) -> some View {
        GlassButton(configuration: configuration, isCompact: isCompact)
    }

    private struct GlassButton: View {
        let configuration: ButtonStyleConfiguration
        let isCompact: Bool
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .font(isCompact ? .body.weight(.semibold) : .title3.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, isCompact ? 14 : 18)
                .padding(.vertical, isCompact ? 6 : 10)
                .controlGlass(
                    in: Capsule(),
                    tint: isHovered ? Brand.accent.opacity(0.25) : nil,
                    interactive: true,
                    fallbackFill: Color.white.opacity(configuration.isPressed ? 0.2 : (isHovered ? 0.14 : 0.07)),
                    fallbackStroke: isHovered ? Brand.accentSoft.opacity(0.8) : Color.white.opacity(0.18)
                )
                .shadow(color: Brand.accent.opacity(isHovered ? 0.4 : 0), radius: 12)
                .opacity(isEnabled ? 1 : 0.4)
                .animation(.easeOut(duration: 0.15), value: isHovered)
                .onHover { isHovered = $0 }
                .contentShape(Capsule())
        }
    }
}

// MARK: - Segmented control

/// A glass segmented control whose blue pill slides to the chosen option.
struct GlassSegmented<Value: Hashable>: View {
    let options: [Value]
    @Binding var selection: Value
    let title: (Value) -> String
    @Environment(\.isEnabled) private var isEnabled
    @Namespace private var pill

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options, id: \.self) { option in
                let isSelected = option == selection
                Button {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) { selection = option }
                } label: {
                    Text(title(option))
                        .font(.body.weight(.semibold))
                        .lineLimit(1)
                        .foregroundStyle(isSelected ? Color.white : Brand.textDim)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .frame(maxWidth: .infinity)
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(Brand.buttonGradient)
                                    .shadow(color: Brand.accent.opacity(0.6), radius: 10)
                                    .matchedGeometryEffect(id: "pill", in: pill)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(4)
        .controlGlass(
            in: Capsule(),
            tint: Color.black.opacity(0.3),
            fallbackFill: Color.black.opacity(0.3),
            fallbackStroke: Color.white.opacity(0.12)
        )
        .opacity(isEnabled ? 1 : 0.45)
    }
}

// MARK: - Status pill

/// A glass pill with a glowing dot that breathes while the state is live.
struct StatusPill: View {
    let label: String
    let value: String
    let color: Color
    var isLive = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isBreathing = false

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle().fill(color.opacity(0.3))
                    .frame(width: 20, height: 20)
                    .scaleEffect(isLive && isBreathing ? 1.25 : 0.7)
                    .opacity(isLive ? (isBreathing ? 0 : 0.9) : 0)
                Circle().fill(color)
                    .frame(width: 10, height: 10)
                    .shadow(color: color.opacity(0.9), radius: 6)
            }
            .frame(width: 20, height: 20)
            Text(label).foregroundStyle(Brand.textDim)
            Text(value).font(.title3.weight(.bold).monospacedDigit()).foregroundStyle(.white)
        }
        .font(.body)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .controlGlass(
            in: Capsule(),
            fallbackFill: Color.white.opacity(0.06),
            fallbackStroke: Color.white.opacity(0.12)
        )
        .accessibilityElement(children: .combine)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeOut(duration: 1.6).repeatForever(autoreverses: false)) { isBreathing = true }
        }
    }
}

/// A small coloured tag ("PROGRAM", "FALS", a kind of announcement).
struct RegieTag: View {
    let text: String
    let color: Color

    init(_ text: String, color: Color) {
        self.text = text
        self.color = color
    }

    var body: some View {
        Text(text)
            .font(.callout.weight(.bold))
            .foregroundStyle(color)
            .padding(.horizontal, 10)
            .padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.16)))
            .overlay(Capsule().strokeBorder(color.opacity(0.45), lineWidth: 1))
    }
}

// MARK: - Logo

/// The "Rețeaua" mark: an upside-down triangle drawn as phones linked together; the dark tip
/// is you, found.
struct LogoMark: View {
    var size: CGFloat = 44

    var body: some View {
        Canvas { context, canvasSize in
            let s = canvasSize.width
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * s, y: y * s) }
            let top = [p(0.14, 0.16), p(0.5, 0.16), p(0.86, 0.16)]
            let middle = [p(0.32, 0.48), p(0.68, 0.48)]
            let tip = p(0.5, 0.82)
            let links: [(CGPoint, CGPoint)] = [
                (top[0], top[1]), (top[1], top[2]),
                (top[0], middle[0]), (top[1], middle[0]), (top[1], middle[1]), (top[2], middle[1]),
                (middle[0], middle[1]), (middle[0], tip), (middle[1], tip)
            ]
            for (a, b) in links {
                var line = Path()
                line.move(to: a)
                line.addLine(to: b)
                context.stroke(line, with: .color(Brand.accentSoft.opacity(0.85)), lineWidth: max(1.5, s * 0.04))
            }
            let dot = s * 0.085
            for point in top + middle {
                context.fill(Path(ellipseIn: CGRect(x: point.x - dot, y: point.y - dot, width: dot * 2, height: dot * 2)),
                             with: .color(Brand.accentLight))
            }
            let tipDot = s * 0.11
            let tipRect = CGRect(x: tip.x - tipDot, y: tip.y - tipDot, width: tipDot * 2, height: tipDot * 2)
            context.fill(Path(ellipseIn: tipRect), with: .color(.white))
            context.fill(Path(ellipseIn: tipRect.insetBy(dx: tipDot * 0.45, dy: tipDot * 0.45)), with: .color(Brand.accent))
        }
        .frame(width: size, height: size)
        .shadow(color: Brand.accent.opacity(0.7), radius: 10)
        .accessibilityHidden(true)
    }
}

/// The mark with "Find Me, Please!" and the word "Regie" under it.
struct Wordmark: View {
    var markSize: CGFloat = 44
    var titleSize: CGFloat = 22

    var body: some View {
        HStack(spacing: 12) {
            LogoMark(size: markSize)
            VStack(alignment: .leading, spacing: 0) {
                (Text("Find Me, ").foregroundStyle(Color.white) + Text("Please!").foregroundStyle(Brand.accentLight))
                    .font(.system(size: titleSize, weight: .heavy))
                Text("REGIE")
                    .font(.system(size: titleSize * 0.5, weight: .bold))
                    .tracking(titleSize * 0.18)
                    .foregroundStyle(Brand.textFaint)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Find Me, Please! Regie")
    }
}
