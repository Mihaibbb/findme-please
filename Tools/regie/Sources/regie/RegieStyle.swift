import AppKit
import CoreText
import SwiftUI

// The Regie's look, the festival's own: black ground, white type, near-black grey cards with a
// thin grey line, and one soft light pink used very little (the main action, the selected
// state, small labels, one line of a chart). A slowly drifting network of white dots sits
// behind everything. Only drawing lives here; ContentView keeps the behaviour.

// MARK: - Palette

/// The look of nibiru.net, measured from its stylesheet: #000 ground, white foreground, white at
/// 60 percent for quiet text, greys #111 / #1A1A1A / #222 for surfaces and #303030 for lines, one
/// accent #FFA0D1 with black text on it. Contrast of every text pair is in Tools/regie/README.md.
enum Brand {
    // ── Change the accent here: the main button, the selected marker and the main chart series follow it. ──
    /// The festival's soft light pink (#FFA0D1). Under BLACK text only (11.2:1); white on it is 1.9:1.
    static let accent = Color(red: 0xFF / 255, green: 0xA0 / 255, blue: 0xD1 / 255)
    /// The same pink for small text, thin rings and icons on the black (#FF93D9, 10.4:1 on black).
    static let accentText = Color(red: 0xFF / 255, green: 0x93 / 255, blue: 0xD9 / 255)
    /// The pink pressed or hovered (#E06AB8); black text on it is 6.9:1.
    static let accentPressed = Color(red: 0xE0 / 255, green: 0x6A / 255, blue: 0xB8 / 255)

    /// The ground: black, and the near-black it fades to (#000000, #0A0A0A).
    static let ink = Color(red: 0, green: 0, blue: 0)
    static let night = Color(red: 0x0A / 255, green: 0x0A / 255, blue: 0x0A / 255)
    /// Surfaces: cards (#111111), raised or selected rows (#1A1A1A), the line around them (#303030).
    static let card = Color(red: 0x11 / 255, green: 0x11 / 255, blue: 0x11 / 255)
    static let raised = Color(red: 0x1A / 255, green: 0x1A / 255, blue: 0x1A / 255)
    static let hairline = Color(red: 0x30 / 255, green: 0x30 / 255, blue: 0x30 / 255)

    // States keep their meaning and are used sparingly, always with a word or an icon next to
    // them. "Live" is a plain green so it never reads as the accent.
    static let live = Color(red: 0x5B / 255, green: 0xE3 / 255, blue: 0x7D / 255)
    static let warning = Color(red: 0xFF / 255, green: 0xB8 / 255, blue: 0x4D / 255)
    static let danger = Color(red: 0xFF / 255, green: 0x5C / 255, blue: 0x6C / 255)
    /// Danger as a fill under white text (#C9202A, 5.6:1).
    static let dangerFill = Color(red: 0xC9 / 255, green: 0x20 / 255, blue: 0x2A / 255)

    /// Secondary text: white at 60 percent. Quiet or inactive text: white at 50 percent.
    static let textDim = Color.white.opacity(0.6)
    static let textFaint = Color.white.opacity(0.5)

    /// The other series of a chart, in greys, from light to dark (#F2F2F2, #B8B8B8, #8A8A8A).
    static let seriesLight = Color(red: 0xF2 / 255, green: 0xF2 / 255, blue: 0xF2 / 255)
    static let seriesMid = Color(red: 0xB8 / 255, green: 0xB8 / 255, blue: 0xB8 / 255)
    static let seriesDim = Color(red: 0x8A / 255, green: 0x8A / 255, blue: 0x8A / 255)
}

// MARK: - Type

/// The same type roles as the phone app (FriendFinderDemo/Sources/Components/Typography.swift):
/// DISPLAY and big numbers in Montserrat Black, headings and button labels in Montserrat
/// ExtraBold, small labels in the system mono face, uppercase and spaced, and everything read
/// quickly (sentences, names) in the system font. The files are in Sources/regie/Fonts (SIL
/// OFL, OFL.txt) and are registered once; if that failed the roles fall back to the system
/// font at the same weight.
enum RegieFont {
    static let blackName = "Montserrat-Black"
    static let extraBoldName = "Montserrat-ExtraBold"

    /// Registers the two files from the bundle once; true when both load by PostScript name.
    static let isAvailable: Bool = {
        for file in ["Montserrat-Black", "Montserrat-ExtraBold"] {
            if let url = Bundle.module.url(forResource: file, withExtension: "ttf", subdirectory: "Fonts") {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }
        return NSFont(name: blackName, size: 12) != nil && NSFont(name: extraBoldName, size: 12) != nil
    }()

    /// Montserrat Black: page titles and big numbers.
    static func display(_ size: CGFloat) -> Font {
        isAvailable ? .custom(blackName, fixedSize: size) : .system(size: size, weight: .black)
    }

    /// Montserrat ExtraBold: card titles, sidebar items, button labels.
    static func heading(_ size: CGFloat) -> Font {
        isAvailable ? .custom(extraBoldName, fixedSize: size) : .system(size: size, weight: .heavy)
    }

    /// Big figures: Montserrat Black with tabular digits.
    static func numeric(_ size: CGFloat) -> Font { display(size).monospacedDigit() }

    /// Small labels and chips: system mono, bold; callers upper-case the text and add `labelTracking`.
    static func label(_ size: CGFloat = 12) -> Font { .system(size: size, weight: .semibold, design: .monospaced) }
    static let labelTracking: CGFloat = 1.4
}

// MARK: - Background

/// The window's backdrop: a black gradient, two dark grey glossy spheres and a network of dots that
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
            LinearGradient(colors: [Brand.ink, Brand.night], startPoint: .topLeading, endPoint: .bottomTrailing)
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

    /// Two large, barely visible grey lights that slowly wander (no colour, no glow).
    private static func paintGlows(in context: inout GraphicsContext, size: CGSize, time: Double) {
        let firstX: Double = 0.30 + 0.05 * sin(time * 0.07)
        let firstY: Double = 0.25 + 0.06 * cos(time * 0.05)
        let secondX: Double = 0.75 + 0.05 * cos(time * 0.06)
        let secondY: Double = 0.80 + 0.05 * sin(time * 0.08)
        let glows: [(CGPoint, CGFloat, Color)] = [
            (CGPoint(x: size.width * firstX, y: size.height * firstY), size.width * 0.45, Color.white.opacity(0.035)),
            (CGPoint(x: size.width * secondX, y: size.height * secondY), size.width * 0.40, Color.white.opacity(0.025))
        ]
        for (center, radius, color) in glows {
            let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
            context.fill(Path(ellipseIn: rect), with: .radialGradient(
                Gradient(colors: [color, color.opacity(0)]),
                center: center, startRadius: 0, endRadius: radius
            ))
        }
    }

    /// A glossy dark grey sphere lit from the upper left, with a halo and a small reflection.
    private static func paintSphere(in context: inout GraphicsContext, center: CGPoint, radius: CGFloat) {
        let halo = radius * 1.6
        context.fill(Path(ellipseIn: CGRect(x: center.x - halo, y: center.y - halo, width: halo * 2, height: halo * 2)),
                     with: .radialGradient(Gradient(colors: [Color.white.opacity(0.05), Color.white.opacity(0)]),
                                           center: center, startRadius: radius * 0.8, endRadius: halo))
        let body = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        let light = CGPoint(x: center.x - radius * 0.35, y: center.y - radius * 0.4)
        context.fill(Path(ellipseIn: body), with: .radialGradient(
            Gradient(stops: [
                // Greys only (#4A4A4A, #303030, #161616), dark enough for text on a card over them.
                .init(color: Color(white: 0.29), location: 0),
                .init(color: Color(white: 0.19), location: 0.25),
                .init(color: Color(white: 0.09), location: 0.6),
                .init(color: Brand.ink, location: 1)
            ]),
            center: light, startRadius: 0, endRadius: radius * 1.5
        ))
        // Rim light at the bottom right, so it reads as glass and not as a flat disc.
        context.stroke(Path(ellipseIn: body.insetBy(dx: 1, dy: 1)), with: .linearGradient(
            Gradient(colors: [Color.white.opacity(0.04), Color.white.opacity(0.28)]),
            startPoint: CGPoint(x: body.minX, y: body.minY), endPoint: CGPoint(x: body.maxX, y: body.maxY)
        ), lineWidth: 2)
        let shine = CGRect(x: light.x - radius * 0.28, y: light.y - radius * 0.16, width: radius * 0.42, height: radius * 0.24)
        context.fill(Path(ellipseIn: shine), with: .color(.white.opacity(0.22)))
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
                context.stroke(line, with: .color(Color.white.opacity(0.16 * strength)), lineWidth: 1)
            }
        }
        for (index, point) in points.enumerated() {
            let radius = CGFloat(1.6 + random(index, 5) * 2.2)
            let glow = radius * 4
            context.fill(Path(ellipseIn: CGRect(x: point.x - glow, y: point.y - glow, width: glow * 2, height: glow * 2)),
                         with: .radialGradient(Gradient(colors: [Color.white.opacity(0.10), Color.white.opacity(0)]),
                                               center: point, startRadius: 0, endRadius: glow))
            context.fill(Path(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)),
                         with: .color(Color.white.opacity(0.55)))
            // Every seventh dot sends a ring now and then, like a phone passing a message on.
            if index % 7 == 0 {
                let cycle = (time * 0.35 + random(index, 6) * 3).truncatingRemainder(dividingBy: 3) / 3
                let ring = radius + CGFloat(cycle) * 34
                context.stroke(Path(ellipseIn: CGRect(x: point.x - ring, y: point.y - ring, width: ring * 2, height: ring * 2)),
                               with: .color(Color.white.opacity(0.3 * (1 - cycle))), lineWidth: 1.2)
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
/// near-black card drawn by hand. On both, the card is #111111 with a #303030 line.
enum GlassStyle {
    /// Liquid Glass variant: `true` = the clear variant (the dots show through the most),
    /// `false` = the regular variant (more frosted, text reads more easily on a projector).
    static let liquidIsClear = true
    /// How dark the glass is tinted, 0 = not at all, 1 = solid. Raise it if text is hard to read.
    static let tint: Double = 0.92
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
                // A near-solid #111 under the glass, so the card is the festival's black grey
                // and every text pair on it keeps its measured contrast.
                .background(shape.fill(Brand.card.opacity(GlassStyle.tint)))
                .glassEffect(glass, in: shape)
                .overlay {
                    shape.strokeBorder(isHighlighted ? Brand.accentText : Brand.hairline, lineWidth: isHighlighted ? 1.5 : 1)
                }
        } else {
            content.background(GlassBackground(cornerRadius: cornerRadius, isHighlighted: isHighlighted))
        }
    }

    @available(macOS 26.0, *)
    private var glass: Glass {
        let base: Glass = GlassStyle.liquidIsClear ? .clear : .regular
        return base.tint(Brand.card.opacity(0.5))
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
        fallbackStroke: Color = Brand.hairline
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
            shape.fill(Brand.card.opacity(GlassStyle.tint))
            shape.strokeBorder(isHighlighted ? Brand.accentText : Brand.hairline, lineWidth: isHighlighted ? 1.5 : 1)
        }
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
                .font(RegieFont.label(13))
                .tracking(RegieFont.labelTracking)
                .foregroundStyle(Brand.accentText)
            Text(title)
                .font(RegieFont.display(32))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(.white)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Buttons

/// The main action: a pink capsule with a black label (11.2:1). A danger button passes its own
/// fill and a white label.
struct GlowButtonStyle: ButtonStyle {
    var color: Color = Brand.accent
    var label: Color = .black

    func makeBody(configuration: Configuration) -> some View {
        GlowButton(configuration: configuration, color: color, label: label)
    }

    private struct GlowButton: View {
        let configuration: ButtonStyleConfiguration
        let color: Color
        let label: Color
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovered = false

        /// The solid fill: the pink goes to its pressed tone while the button is held down.
        private var fill: Color {
            configuration.isPressed && color == Brand.accent ? Brand.accentPressed : color
        }

        var body: some View {
            configuration.label
                .font(RegieFont.heading(18))
                .foregroundStyle(label)
                .padding(.horizontal, 22)
                .padding(.vertical, 10)
                .controlGlass(
                    in: Capsule(),
                    tint: color.opacity(0.85),
                    interactive: true,
                    fallbackFill: color,
                    fallbackStroke: Color.clear
                )
                // A window that is not the active one (the presenter clicked the phone mirror)
                // draws tinted glass grey: the solid fill under it keeps the button its colour.
                // No glow.
                .background(Capsule().fill(fill))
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
                .font(isCompact ? RegieFont.heading(14) : RegieFont.heading(17))
                .foregroundStyle(.white)
                .padding(.horizontal, isCompact ? 14 : 18)
                .padding(.vertical, isCompact ? 6 : 10)
                .controlGlass(
                    in: Capsule(),
                    tint: isHovered ? Color.white.opacity(0.10) : nil,
                    interactive: true,
                    fallbackFill: Color.white.opacity(configuration.isPressed ? 0.2 : (isHovered ? 0.14 : 0.07)),
                    fallbackStroke: isHovered ? Color.white.opacity(0.5) : Brand.hairline
                )
                .opacity(isEnabled ? 1 : 0.4)
                .animation(.easeOut(duration: 0.15), value: isHovered)
                .onHover { isHovered = $0 }
                .contentShape(Capsule())
        }
    }
}

// MARK: - Segmented control

/// A glass segmented control whose pink pill (black label) slides to the chosen option.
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
                        .font(RegieFont.heading(14))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .foregroundStyle(isSelected ? Color.black : Brand.textDim)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .frame(maxWidth: .infinity)
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(Brand.accent)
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
        // A solid surface behind the glass, so a sphere or a dot of the backdrop never shows
        // through the unselected labels.
        .background(Capsule().fill(Brand.card))
        .controlGlass(
            in: Capsule(),
            tint: Color.black.opacity(0.3),
            fallbackFill: Color.clear,
            fallbackStroke: Brand.hairline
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
            }
            .frame(width: 20, height: 20)
            Text(label).foregroundStyle(Brand.textDim)
            Text(value).font(RegieFont.heading(18).monospacedDigit()).foregroundStyle(.white)
        }
        .font(.body)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .controlGlass(
            in: Capsule(),
            fallbackFill: Brand.card,
            fallbackStroke: Brand.hairline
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
        Text(text.uppercased())
            .font(RegieFont.label(12))
            .tracking(1)
            .lineLimit(1)
            .fixedSize()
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
                context.stroke(line, with: .color(Color.white.opacity(0.6)), lineWidth: max(1.5, s * 0.04))
            }
            let dot = s * 0.085
            for point in top + middle {
                context.fill(Path(ellipseIn: CGRect(x: point.x - dot, y: point.y - dot, width: dot * 2, height: dot * 2)),
                             with: .color(.white))
            }
            let tipDot = s * 0.11
            let tipRect = CGRect(x: tip.x - tipDot, y: tip.y - tipDot, width: tipDot * 2, height: tipDot * 2)
            context.fill(Path(ellipseIn: tipRect), with: .color(.white))
            context.fill(Path(ellipseIn: tipRect.insetBy(dx: tipDot * 0.45, dy: tipDot * 0.45)), with: .color(Brand.accent))
        }
        .frame(width: size, height: size)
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
                (Text("Find Me, ").foregroundStyle(Color.white) + Text("Please!").foregroundStyle(Brand.accentText))
                    .font(RegieFont.display(titleSize))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text("REGIE")
                    .font(RegieFont.label(titleSize * 0.5))
                    .tracking(titleSize * 0.18)
                    .foregroundStyle(Brand.textFaint)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Find Me, Please! Regie")
    }
}
