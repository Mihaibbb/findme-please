import FriendFinderKit
import SwiftUI
import UIKit

/// A window of its own above everything (sheets included), shown only during a countdown or a
/// drop, so the colour covers the whole screen whatever the app was showing.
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

/// What the overlay window shows: the countdown, then the colour.
struct DropOverlayView: View {
    let center: DropSyncCenter

    var body: some View {
        switch center.phase {
        case .idle:
            Color.clear
        case .countdown(let drop):
            DropCountdownView(drop: drop, center: center)
        case .firing(let drop):
            DropFiringView(drop: drop, lightsEnabled: center.lightsEnabled)
        }
    }
}

private struct DropCountdownView: View {
    let drop: Drop
    let center: DropSyncCenter

    var body: some View {
        ZStack {
            Color.black.opacity(0.9).ignoresSafeArea()
            VStack(spacing: 20) {
                Text(DropStrings.countdownFrom(drop.signer))
                    .font(.headline)
                    .foregroundStyle(.white.opacity(0.8))
                TimelineView(.periodic(from: .now, by: 0.1)) { context in
                    let remaining = max(0, drop.fireAt.timeIntervalSince(context.date))
                    Text("\(Int(remaining.rounded(.up)))")
                        .font(.system(size: 140, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(drop.color.swiftUIColor)
                        .contentTransition(.numericText(countsDown: true))
                        .accessibilityLabel("\(Int(remaining.rounded(.up))) secunde")
                }
                if !drop.message.isEmpty {
                    Text(drop.message)
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                }
                Text(DropStrings.countdownHint)
                    .font(.title3)
                    .foregroundStyle(.white.opacity(0.8))
                if !center.warningAcknowledged {
                    warningCard
                }
                Button(DropStrings.skip) { center.skip(drop) }
                    .buttonStyle(.bordered)
                    .tint(.white)
                    .padding(.top, 8)
            }
            .padding(24)
        }
    }

    private var warningCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(DropStrings.warningTitle, systemImage: "exclamationmark.triangle.fill")
                .font(.headline)
                .foregroundStyle(.yellow)
            Text(DropStrings.warningText)
                .font(.subheadline)
                .foregroundStyle(.white)
            HStack {
                Button(DropStrings.warningAccept) { center.acknowledgeWarning(disableLights: false) }
                    .buttonStyle(.borderedProminent)
                Button(DropStrings.warningDisable) { center.acknowledgeWarning(disableLights: true) }
                    .buttonStyle(.bordered)
                    .tint(.white)
            }
        }
        .padding(16)
        .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 16))
    }
}

/// The colour itself. Solid: full colour from `fireAt` to the end. Slow fade: in and out over at
/// most 1.5 s each, computed from the wall clock so every phone is at the same point of the
/// fade. Never a blink.
private struct DropFiringView: View {
    let drop: Drop
    let lightsEnabled: Bool

    var body: some View {
        if lightsEnabled {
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
        } else {
            ZStack {
                Color.black.ignoresSafeArea()
                VStack(spacing: 12) {
                    Text(DropStrings.dropNow)
                        .font(.system(size: 56, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white)
                    if !drop.message.isEmpty {
                        Text(drop.message)
                            .font(.title2)
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                    }
                }
                .padding(24)
            }
        }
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
