import SwiftUI
import UIKit

/// "<Festival> Wrapped": the story of the person's festival as five full-screen cards (the
/// nights, the sets, the group, the map of where the person has been, the presale of next
/// season), in the manner of a year-in-review story. Tap the right side for the next card and the left for the one before;
/// hold to pause; the bars at the top show where you are; a swipe down closes. Each card can be
/// shared as an image with the festival's brand band and a caption with its hashtag (see
/// `WrappedShare`). All of it is computed on the phone (see `FestivalDiary`).
struct WrappedStoryView: View {
    let story: WrappedStory
    var brand: FestivalBrand = .active
    /// Where the presale button goes; `nil` shows a demo sheet.
    var presaleURL: URL?
    let onClose: () -> Void

    @Environment(\.openURL) private var openURL

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var index = 0
    /// Seconds the current card has been in front, while the clock runs.
    @State private var elapsed = 0.0
    @State private var isHolding = false
    @State private var pressTask: Task<Void, Never>?
    @State private var sharing: SharedCardImage?
    @State private var showsPresaleDemo = false
    /// DEBUG only: the clock stays still, for screenshots.
    @State private var clockFrozen = false

    private static let cardSeconds = 6.5
    /// Points; times `1080 / width` it is 1080 × 1920 pixels.
    private static let shareSize = CGSize(width: 390, height: 693.33)

    private var cards: [WrappedCard] { story.cards }
    private var isRunning: Bool { !isHolding && sharing == nil && !showsPresaleDemo && !clockFrozen }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                if cards.indices.contains(index) {
                    WrappedCardView(card: cards[index], position: index, count: cards.count, brand: brand)
                        .id(index)
                        .transition(reduceMotion ? .opacity : .asymmetric(
                            insertion: .opacity.combined(with: .scale(scale: 0.96)),
                            removal: .opacity
                        ))
                }
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(pressGesture(width: proxy.size.width))
                    .accessibilityHidden(true)
                chrome
                if cards.indices.contains(index), cards[index].kind == .presale { presaleButton }
            }
        }
        .background(Color.black)
        .task(id: ClockKey(index: index, running: isRunning)) { await runClock() }
        .sheet(item: $sharing) { item in
            ActivityView(item: item)
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showsPresaleDemo) {
            PresaleDemoSheet { showsPresaleDemo = false }
        }
        .accessibilityAction(named: ShellStrings.wrappedNext) { go(to: index + 1) }
        .accessibilityAction(named: ShellStrings.wrappedPrevious) { go(to: index - 1) }
        .accessibilityAction(.escape, onClose)
        #if DEBUG
        .task { await applyDebugLaunch() }
        #endif
    }

    // MARK: Chrome

    private var chrome: some View {
        VStack(spacing: 10) {
            HStack(spacing: 4) {
                ForEach(cards.indices, id: \.self) { bar in
                    ProgressBar(fraction: bar < index ? 1 : (bar == index ? min(1, elapsed / Self.cardSeconds) : 0))
                }
            }
            .accessibilityHidden(true)
            HStack(spacing: 10) {
                Text(ShellStrings.wrappedTitle(brand.festivalName))
                    .font(.system(size: 15, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                if isHolding {
                    Label(ShellStrings.wrappedPaused, systemImage: "pause.fill")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(.white.opacity(0.22), in: Capsule())
                        .transition(.opacity)
                }
                Spacer()
                Button(action: share) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 40, height: 40)
                        .background(.white.opacity(0.14), in: Circle())
                }
                .accessibilityLabel(ShellStrings.wrappedShare)
                .accessibilityHint(ShellStrings.wrappedShareHint)
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 40, height: 40)
                        .background(.white.opacity(0.14), in: Circle())
                }
                .accessibilityLabel(ShellStrings.wrappedClose)
            }
            .foregroundStyle(.white)
            .animation(.smooth(duration: 0.2), value: isHolding)
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
    }

    /// The last screen's button: the organizer's presale page, or a labelled demo sheet when the
    /// host gave no URL. It sits above the tap layer so a tap on it does not turn the page.
    private var presaleButton: some View {
        VStack {
            Spacer()
            Button {
                if let presaleURL { openURL(presaleURL) } else { showsPresaleDemo = true }
            } label: {
                Label(ShellStrings.wrappedPresaleButton, systemImage: "ticket.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.ffProminent)
            .accessibilityHint(ShellStrings.wrappedPresaleHint)
            .padding(.horizontal, 28)
            .padding(.bottom, 78)
        }
        .transition(.opacity)
    }

    // MARK: Gestures and clock

    private func pressGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { _ in
                guard pressTask == nil else { return }
                pressTask = Task {
                    try? await Task.sleep(for: .milliseconds(220))
                    if !Task.isCancelled { isHolding = true }
                }
            }
            .onEnded { value in
                let wasHolding = isHolding
                pressTask?.cancel()
                pressTask = nil
                isHolding = false
                if value.translation.height > 120 {
                    onClose()
                    return
                }
                guard !wasHolding, hypot(value.translation.width, value.translation.height) < 14 else { return }
                go(to: value.location.x < width * 0.3 ? index - 1 : index + 1)
            }
    }

    private struct ClockKey: Equatable {
        let index: Int
        let running: Bool
    }

    private func runClock() async {
        guard isRunning else { return }
        var last = Date()
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(33))
            let now = Date()
            elapsed += now.timeIntervalSince(last)
            last = now
            if elapsed >= Self.cardSeconds {
                if index + 1 < cards.count {
                    go(to: index + 1)
                } else {
                    elapsed = Self.cardSeconds
                }
                return
            }
        }
    }

    private func go(to new: Int) {
        guard new >= 0 else { elapsed = 0; return }
        guard new < cards.count else { onClose(); return }
        withAnimation(.smooth(duration: 0.4)) {
            index = new
            elapsed = 0
        }
    }

    // MARK: Sharing

    private func share() {
        guard cards.indices.contains(index) else { return }
        let card = cards[index]
        sharing = SharedCardImage(
            image: Self.render(card, position: index, count: cards.count, brand: brand),
            caption: WrappedShare.caption(for: card, brand: brand, presaleURL: presaleURL)
        )
    }

    /// The card as a 1080 × 1920 image: the same view as on screen (laid out at 390 pt, the width
    /// of a phone), in its final state, with the festival's brand band, on a fixed dark appearance
    /// so it reads the same wherever it is sent.
    @MainActor
    static func render(_ card: WrappedCard, position: Int, count: Int, brand: FestivalBrand) -> UIImage {
        let content = WrappedCardView(card: card, position: position, count: count, brand: brand, mode: .share)
            .frame(width: Self.shareSize.width, height: Self.shareSize.height)
        let renderer = ImageRenderer(content: content)
        renderer.scale = 1080 / Self.shareSize.width
        return renderer.uiImage ?? UIImage()
    }

    #if DEBUG
    /// `-FFShellWrapped n` starts on card n with the clock still (`-FFShellWrappedPlay YES` lets
    /// it run); `-FFShellWrappedShare YES` opens the share sheet; `-FFShellWrappedPresale YES`
    /// opens the presale demo sheet; `-FFShellWrappedExport YES` writes every card's image to
    /// `Documents/wrapped-<n>.png`.
    private func applyDebugLaunch() async {
        let launch = ShellLaunch.fromArguments()
        if let card = launch.wrappedCard, cards.indices.contains(card) {
            index = card
            clockFrozen = !launch.wrappedPlays
        }
        if launch.wrappedExports, let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            for (position, card) in cards.enumerated() {
                let image = Self.render(card, position: position, count: cards.count, brand: brand)
                try? image.pngData()?.write(to: documents.appendingPathComponent("wrapped-\(position).png"))
            }
        }
        if launch.wrappedPresale {
            try? await Task.sleep(for: .seconds(2))
            showsPresaleDemo = true
        }
        if launch.wrappedShares {
            try? await Task.sleep(for: .seconds(3))
            share()
        }
    }
    #endif
}

private struct ProgressBar: View {
    let fraction: Double

    var body: some View {
        Capsule()
            .fill(.white.opacity(0.3))
            .frame(height: 3.5)
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    Capsule().fill(.white).frame(width: proxy.size.width * fraction)
                }
            }
            .clipShape(Capsule())
    }
}

#Preview("Wrapped") {
    WrappedStoryView(story: .demo(venue: VenueCatalog.plans.first), onClose: {})
}
