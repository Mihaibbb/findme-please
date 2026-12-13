import SwiftUI

// The app's motion language, taken from the reference site: things rise and fade in one after the
// other, large surfaces open like a curtain, long lines scroll, and nothing bounces. Every piece
// respects "Reduce Motion" (the rise and the wipe are dropped, a short fade stays) and does no work
// while it is off screen. Motion never holds an action back: a button under a revealing card is
// already live.

enum Motion {
    /// Content entering the screen: 0.9 s, fast start, long settle.
    static let reveal = Animation.timingCurve(0.2, 0.7, 0.2, 1, duration: 0.9)
    /// A large curtain opening: 1.25 s.
    static let wipe = Animation.timingCurve(0.76, 0, 0.24, 1, duration: 1.25)
    /// A curtain for a small surface (a sheet header): the same curve, 0.7 s.
    static let wipeShort = Animation.timingCurve(0.76, 0, 0.24, 1, duration: 0.7)
    /// A curtain closing: 0.75 s.
    static let wipeOut = Animation.timingCurve(0.7, 0, 0.2, 1, duration: 0.75)
    /// A small pop-in: 0.22 s, ease out.
    static let pop = Animation.easeOut(duration: 0.22)
    /// A change of colour, border or number: 0.3 s.
    static let state = Animation.easeInOut(duration: 0.3)
    /// The fade that stays when Reduce Motion is on.
    static let fade = Animation.easeOut(duration: 0.2)

    /// How much one item waits for the one before it, and how many items count: a long list
    /// does not take seconds to appear.
    static let stagger: Double = 0.06
    static let staggerCap = 5
}

// MARK: - Reveal

private struct RevealModifier: ViewModifier {
    let index: Int
    let rise: CGFloat
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : rise)
            .onAppear {
                guard !shown else { return }
                // Rows far down a list are not animated: they are shown as they scroll in.
                if reduceMotion {
                    withAnimation(Motion.fade) { shown = true }
                } else if index > Motion.staggerCap * 2 {
                    shown = true
                } else {
                    let step = min(max(index, 0), Motion.staggerCap)
                    withAnimation(Motion.reveal.delay(Double(step) * Motion.stagger)) { shown = true }
                }
            }
    }
}

private struct PopInModifier: ViewModifier {
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 8)
            .onAppear {
                withAnimation(reduceMotion ? Motion.fade : Motion.pop) { shown = true }
            }
    }
}

private struct WipeModifier: ViewModifier {
    let edge: Edge
    let isOpen: Bool
    let animation: Animation
    let delay: Double
    @State private var progress: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var anchor: UnitPoint {
        switch edge {
        case .leading: .leading
        case .trailing: .trailing
        case .top: .top
        case .bottom: .bottom
        }
    }

    private var horizontal: Bool { edge == .leading || edge == .trailing }

    func body(content: Content) -> some View {
        content
            .mask {
                Rectangle()
                    .scaleEffect(x: horizontal ? max(progress, 0.0001) : 1,
                                 y: horizontal ? 1 : max(progress, 0.0001),
                                 anchor: anchor)
            }
            .onAppear { move(to: isOpen ? 1 : 0) }
            .onChange(of: isOpen) { _, open in move(to: open ? 1 : 0) }
    }

    private func move(to target: CGFloat) {
        if reduceMotion {
            // No curtain: the content is simply there.
            progress = 1
        } else if target == 1 {
            withAnimation(animation.delay(delay)) { progress = 1 }
        } else {
            withAnimation(Motion.wipeOut) { progress = 0 }
        }
    }
}

extension View {
    /// Fades in and rises 14 pt when it appears, after `index` times 0.06 s (at most five steps).
    func reveal(index: Int = 0, rise: CGFloat = 14) -> some View {
        modifier(RevealModifier(index: index, rise: rise))
    }

    /// A short pop-in: 0.22 s, 8 pt.
    func popIn() -> some View {
        modifier(PopInModifier())
    }

    /// Opens like a curtain from `edge` when it appears; closes with the faster curve when
    /// `isOpen` turns false. With Reduce Motion there is no curtain.
    func wipeIn(edge: Edge = .leading, isOpen: Bool = true, animation: Animation = Motion.wipeShort, delay: Double = 0) -> some View {
        modifier(WipeModifier(edge: edge, isOpen: isOpen, animation: animation, delay: delay))
    }
}

extension AnyTransition {
    /// Appears with the pop (0.22 s, 8 pt rise) and leaves with a fade.
    static var ffPop: AnyTransition {
        .asymmetric(insertion: .opacity.combined(with: .offset(y: 8)), removal: .opacity)
    }
}

// MARK: - Pressed state

/// The pressed look of a button: a slight shrink and dim in 0.15 s. For row and card buttons that
/// are not a pill (the pills have their own in `FFButtonStyle`).
struct FFPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.7 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == FFPressStyle {
    static var ffPress: FFPressStyle { FFPressStyle() }
}

// MARK: - Ticker

/// A line that scrolls like a marquee, but only when it does not fit: a line that fits stays
/// still. Endless, linear, at a constant speed; stops when off screen, when the app is not active
/// and with Reduce Motion (then the line is cut at the end, as a plain line would be).
struct Ticker<Content: View>: View {
    /// Points per second.
    var speed: CGFloat = 28
    var gap: CGFloat = 36
    @ViewBuilder var content: Content

    @State private var contentWidth: CGFloat = 0
    @State private var containerWidth: CGFloat = 0
    @State private var onScreen = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    private var overflows: Bool { containerWidth > 0 && contentWidth > containerWidth + 0.5 }
    private var runs: Bool { onScreen && scenePhase == .active }

    var body: some View {
        // The invisible copy gives the height and measures the width; the visible one is drawn on top.
        content
            .fixedSize(horizontal: true, vertical: false)
            .hidden()
            .background(WidthReader(width: $contentWidth))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(WidthReader(width: $containerWidth))
            .overlay(alignment: .leading) { scroller }
            .clipped()
            .onAppear { onScreen = true }
            .onDisappear { onScreen = false }
    }

    @ViewBuilder
    private var scroller: some View {
        if overflows && !reduceMotion {
            let loop = contentWidth + gap
            TimelineView(.animation(paused: !runs)) { context in
                let seconds = context.date.timeIntervalSinceReferenceDate
                let shift = CGFloat(seconds * Double(speed)).truncatingRemainder(dividingBy: loop)
                HStack(spacing: gap) {
                    content.fixedSize()
                    content.fixedSize()
                }
                .offset(x: -shift)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            content
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct WidthReader: View {
    @Binding var width: CGFloat

    var body: some View {
        GeometryReader { proxy in
            Color.clear
                .onAppear { width = proxy.size.width }
                .onChange(of: proxy.size.width) { _, new in width = new }
        }
    }
}

// MARK: - Rolling label

/// A short text that rolls up to the next one in a list, every `interval` seconds: the old line
/// leaves at the top while the new one comes in from below. One text stays still. With Reduce
/// Motion the lines swap with a fade. A timeline only ticks while it is on screen.
struct RollingLabel: View {
    let texts: [String]
    var interval: Double = 5

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if texts.count < 2 {
            Text(texts.first ?? "")
        } else {
            TimelineView(.periodic(from: Date(timeIntervalSinceReferenceDate: 0), by: interval)) { context in
                let index = Int(context.date.timeIntervalSinceReferenceDate / interval) % texts.count
                ZStack {
                    Text(texts[index])
                        .id(index)
                        .transition(reduceMotion
                            ? .opacity
                            : .asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity),
                                          removal: .move(edge: .top).combined(with: .opacity)))
                }
                .animation(Motion.wipeOut, value: index)
            }
            .clipped()
        }
    }
}
