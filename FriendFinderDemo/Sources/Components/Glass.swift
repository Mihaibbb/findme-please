import SwiftUI

// The one place where the app's Liquid Glass look is decided. The deployment target is iOS 17;
// from iOS 26 the system's glass is used (`glassEffect`, `GlassEffectContainer`), before that a thin material with a hairline edge. With "Reduce Transparency"
// on, every surface is opaque. Nothing outside this file asks `#available(iOS 26, *)` for looks.

// MARK: - Surfaces

private struct GlassSurface<S: Shape>: ViewModifier {
    let shape: S
    let tint: Color?
    let interactive: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(tint ?? Color(.secondarySystemBackground), in: shape)
                .overlay { shape.stroke(Color.primary.opacity(tint == nil ? 0.3 : 0), lineWidth: 1) }
        } else if #available(iOS 26, *) {
            if let tint {
                // Tinted glass takes on what is behind it: over a bright map a blue button came
                // out pale and its white label was lost. The colour is laid solid under the label
                // and the glass only gives the edge and the touch highlight.
                content
                    .background(tint, in: shape)
                    .glassEffect(Self.glass(tint: tint, interactive: interactive), in: shape)
            } else {
                content.glassEffect(Self.glass(tint: nil, interactive: interactive), in: shape)
            }
        } else {
            // The tint goes on top of the material: behind it, the material would wash it out.
            content
                .background {
                    ZStack {
                        shape.fill(.thinMaterial)
                        if let tint { shape.fill(tint) }
                    }
                }
                .overlay { shape.stroke(Color.primary.opacity(0.14), lineWidth: 0.5) }
                .shadow(color: .black.opacity(0.16), radius: 4, y: 1)
        }
    }

    @available(iOS 26, *)
    private static func glass(tint: Color?, interactive: Bool) -> Glass {
        var glass = Glass.regular
        if let tint { glass = glass.tint(tint) }
        if interactive { glass = glass.interactive() }
        return glass
    }
}

extension View {
    /// A glass capsule behind the view: a pill that floats over the map or over a list.
    func glassCapsule(tint: Color? = nil, interactive: Bool = false) -> some View {
        modifier(GlassSurface(shape: Capsule(), tint: tint, interactive: interactive))
    }

    /// A glass circle behind the view: a round button.
    func glassCircle(tint: Color? = nil, interactive: Bool = false) -> some View {
        modifier(GlassSurface(shape: Circle(), tint: tint, interactive: interactive))
    }

    /// A glass rounded rectangle behind the view: a small card or a legend.
    func glassRounded(_ radius: CGFloat = 16, tint: Color? = nil, interactive: Bool = false) -> some View {
        modifier(GlassSurface(shape: RoundedRectangle(cornerRadius: radius, style: .continuous), tint: tint, interactive: interactive))
    }
}

/// Lets glass shapes inside it share one sampling pass and, from iOS 26, flow into each other
/// when they move close. Before iOS 26 it only groups.
struct GlassContainer<Content: View>: View {
    var spacing: CGFloat?
    @ViewBuilder var content: Content

    var body: some View {
        if #available(iOS 26, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

// MARK: - Buttons

/// The app's two button looks, so no screen styles a button by hand: `.ffProminent` for the one
/// action a screen is about, `.ffGlass` for the others. At least 44 pt tall, a light haptic tap
/// when pressed, dimmed when disabled; a destructive button is red.
struct FFButtonStyle: ButtonStyle {
    enum Kind { case prominent, plain, outlined }
    let kind: Kind

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlSize) private var controlSize

    func makeBody(configuration: Configuration) -> some View {
        let destructive = configuration.role == .destructive
        let prominent = kind == .prominent
        // Prominent: a label on the SOLID brand colour (`onPrimary`: white or near-black, 4.5:1
        // at least) or white on red. Plain: primary text on neutral glass, never brand-coloured
        // text on glass, so no theme can leave a label below 4.5:1.
        let fill = configuration.isPressed ? BrandTheme.active.pressed : BrandTheme.active.primary
        let greyed = prominent && !isEnabled
        let tint: Color? = prominent ? (destructive ? .red : (greyed ? Color(white: 0.17) : fill)) : nil
        let label: Color = prominent ? (destructive ? .white : BrandTheme.active.onPrimary) : (destructive ? .red : (kind == .outlined ? .white : .primary))
        configuration.label
            .font(FFFont.heading(15, relativeTo: .headline))
            .minimumScaleFactor(0.8)
            .foregroundStyle(greyed ? Color.white.opacity(0.4) : label)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 22)
            .frame(minHeight: controlSize == .large ? 56 : 50)
            .modifier(OutlinedOrGlass(outlined: kind == .outlined, tint: tint))
            .contentShape(Capsule())
            .opacity(isEnabled || prominent ? 1 : 0.45)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.snappy(duration: 0.15), value: configuration.isPressed)
            .sensoryFeedback(.impact(weight: .light), trigger: configuration.isPressed) { _, pressed in pressed }
    }
}

/// Glass for the usual buttons; for `.ffOutlined` only a thin light line on the card behind it.
private struct OutlinedOrGlass: ViewModifier {
    let outlined: Bool
    let tint: Color?

    func body(content: Content) -> some View {
        if outlined {
            content.overlay { Capsule().strokeBorder(Color.white.opacity(0.55), lineWidth: 1.2) }
        } else {
            content.glassCapsule(tint: tint, interactive: true)
        }
    }
}

extension ButtonStyle where Self == FFButtonStyle {
    /// A secondary button with a thin outline and no fill, for a card that already has one
    /// prominent button.
    static var ffOutlined: FFButtonStyle { FFButtonStyle(kind: .outlined) }
    /// The prominent button: the action the screen is about.
    static var ffProminent: FFButtonStyle { FFButtonStyle(kind: .prominent) }
    /// The plain glass button: every other action.
    static var ffGlass: FFButtonStyle { FFButtonStyle(kind: .plain) }
}

/// The look of the controls that float over the map: "Eu", "Toți", the heading and venue buttons.
/// Glass, 44 pt at least, a light haptic tap when pressed. `tint` marks a control that is on.
struct FFFloatingButtonStyle: ButtonStyle {
    var isCircle = false
    var tint: Color?

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let label = configuration.label
            .font(FFFont.heading(13, relativeTo: .subheadline))
            .padding(.horizontal, isCircle ? 0 : 16)
            .frame(minWidth: 46, minHeight: 46)
        Group {
            if isCircle {
                label.glassCircle(tint: tint, interactive: true)
            } else {
                label.glassCapsule(tint: tint, interactive: true)
            }
        }
        .contentShape(isCircle ? AnyShape(Circle()) : AnyShape(Capsule()))
        .opacity(isEnabled ? 1 : 0.45)
        .scaleEffect(configuration.isPressed ? 0.94 : 1)
        .animation(.snappy(duration: 0.15), value: configuration.isPressed)
        .sensoryFeedback(.impact(weight: .light), trigger: configuration.isPressed) { _, pressed in pressed }
    }
}

extension ButtonStyle where Self == FFFloatingButtonStyle {
    /// A pill over the map ("Eu", "Toți").
    static var ffFloating: FFFloatingButtonStyle { FFFloatingButtonStyle() }
    /// A round button over the map; `tint` when it is switched on.
    static func ffFloatingCircle(tint: Color? = nil) -> FFFloatingButtonStyle {
        FFFloatingButtonStyle(isCircle: true, tint: tint)
    }
}
