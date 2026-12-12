import SwiftUI

// The one place where the app's Liquid Glass look is decided. The deployment target is iOS 17;
// from iOS 26 the system's glass is used (`glassEffect`, `GlassEffectContainer`,
// `glassEffectID`), before that a thin material with a hairline edge. With "Reduce Transparency"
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
            content.glassEffect(Self.glass(tint: tint, interactive: interactive), in: shape)
        } else {
            // The tint goes on top of the material: behind it, the material would wash it out.
            content
                .background {
                    ZStack {
                        shape.fill(.thinMaterial)
                        if let tint { shape.fill(tint.opacity(0.85)) }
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

// MARK: - Morphing thumb

extension View {
    /// The thumb of a pill switch: a tinted glass capsule that, from iOS 26, slides and morphs
    /// from the pill it left to the pill it arrives at (all pills under one `GlassContainer`,
    /// the same `namespace`, and the selection changed inside `withAnimation`). Before iOS 26,
    /// and with Reduce Transparency, it is an opaque capsule that slides by matched geometry.
    func glassThumb(_ isSelected: Bool, tint: Color, in namespace: Namespace.ID) -> some View {
        modifier(GlassThumb(isSelected: isSelected, tint: tint, namespace: namespace))
    }
}

private struct GlassThumb: ViewModifier {
    let isSelected: Bool
    let tint: Color
    let namespace: Namespace.ID
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if #available(iOS 26, *), !reduceTransparency {
            content.background {
                if isSelected {
                    Capsule()
                        .fill(.clear)
                        .glassEffect(.regular.tint(tint).interactive(), in: Capsule())
                        .glassEffectID("thumb", in: namespace)
                }
            }
        } else {
            content.background {
                if isSelected {
                    Capsule().fill(tint).matchedGeometryEffect(id: "thumb", in: namespace)
                }
            }
        }
    }
}

// MARK: - Buttons

/// The app's two button looks, so no screen styles a button by hand: `.ffProminent` for the one
/// action a screen is about, `.ffGlass` for the others. At least 44 pt tall, a light haptic tap
/// when pressed, dimmed when disabled; a destructive button is red.
struct FFButtonStyle: ButtonStyle {
    enum Kind { case prominent, plain }
    let kind: Kind

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlSize) private var controlSize

    func makeBody(configuration: Configuration) -> some View {
        let destructive = configuration.role == .destructive
        let prominent = kind == .prominent
        let tint: Color? = prominent ? (destructive ? .red : .accentColor) : nil
        configuration.label
            .font(.headline)
            .foregroundStyle(prominent ? Color.white : (destructive ? Color.red : Color.accentColor))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 18)
            .frame(minHeight: controlSize == .large ? 52 : 44)
            .glassCapsule(tint: tint, interactive: true)
            .contentShape(Capsule())
            .opacity(isEnabled ? 1 : 0.45)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.snappy(duration: 0.15), value: configuration.isPressed)
            .sensoryFeedback(.impact(weight: .light), trigger: configuration.isPressed) { _, pressed in pressed }
    }
}

extension ButtonStyle where Self == FFButtonStyle {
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
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, isCircle ? 0 : 14)
            .frame(minWidth: 44, minHeight: 44)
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
