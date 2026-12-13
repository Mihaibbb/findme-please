import FriendFinderKit
import SwiftUI
import UIKit

/// A window of its own above everything (sheets included), shown only during a drop, so the
/// colour covers the whole screen whatever the app was showing.
@MainActor
final class DropOverlayWindow {
    private var window: UIWindow?

    func show(center: DropSyncCenter) {
        guard window == nil else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else { return }
        let host = UIHostingController(rootView: DropOverlayView(center: center))
        host.view.backgroundColor = .clear
        let made = UIWindow(windowScene: scene)
        made.windowLevel = .alert + 1
        made.backgroundColor = .clear
        made.rootViewController = host
        made.isHidden = false
        window = made
    }

    func hide() {
        window?.isHidden = true
        window = nil
    }
}

/// What the overlay window shows while a drop is on: the colour, full screen, and a small "×".
struct DropOverlayView: View {
    let center: DropSyncCenter

    var body: some View {
        switch center.phase {
        case .idle:
            Color.clear
        case .firing(let drop):
            ZStack(alignment: .topTrailing) {
                DropFiringView(drop: drop)
                Button { center.dismiss(drop) } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(drop.color.isLight ? Color.black : Color.white)
                        .frame(width: 44, height: 44)
                        .overlay(Circle().strokeBorder((drop.color.isLight ? Color.black : Color.white).opacity(0.6), lineWidth: 1).padding(7))
                        .contentShape(Circle())
                }
                .padding(.trailing, 8)
                .accessibilityLabel(DropStrings.dismiss)
            }
        }
    }
}

/// The colour itself. Solid: full colour from `fireAt` to the end. Slow fade: in and out over at
/// most 1.5 s each, computed from the wall clock so every phone is at the same point of the
/// fade. Never a blink.
private struct DropFiringView: View {
    let drop: Drop

    var body: some View {
        TimelineView(.animation) { context in
            ZStack {
                Color.black.ignoresSafeArea()
                drop.color.swiftUIColor
                    .opacity(Self.opacity(of: drop, at: context.date))
                    .ignoresSafeArea()
                if !drop.message.isEmpty {
                    Text(drop.message)
                        .font(.system(size: 44, weight: .heavy, design: .rounded))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(drop.color.isLight ? Color.black : Color.white)
                        .padding(24)
                }
            }
        }
        .accessibilityLabel(drop.message.isEmpty ? DropStrings.dropNow : drop.message)
    }

    static func opacity(of drop: Drop, at date: Date) -> Double {
        guard drop.effect == .slowFade else { return 1 }
        let fade = DropSyncCenter.fadeDuration(for: drop)
        guard fade > 0 else { return 1 }
        let sinceStart = date.timeIntervalSince(drop.fireAt)
        let untilEnd = drop.endsAt.timeIntervalSince(date)
        let value = min(sinceStart / fade, untilEnd / fade, 1)
        return max(0, value)
    }
}

extension DropColor {
    /// From a SwiftUI colour, clamped to sRGB.
    init(_ color: Color) {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        func byte(_ value: CGFloat) -> UInt8 {
            UInt8((min(max(value, 0), 1) * 255).rounded())
        }
        self.init(red: byte(red), green: byte(green), blue: byte(blue))
    }

    var swiftUIColor: Color {
        Color(red: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255)
    }

    /// Whether dark text reads better on it.
    var isLight: Bool {
        (0.299 * Double(red) + 0.587 * Double(green) + 0.114 * Double(blue)) / 255 > 0.6
    }
}
