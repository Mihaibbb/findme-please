import SwiftUI
import UIKit

/// "<Festival> Recap": the story of the person's festival as seven full-screen cards (the cover,
/// one big number, the top places, the favourite place, the map, the group, the presale of next
/// season), in the manner of a year-in-review story. Tap the right side for the next card and the
/// left for the one before; hold to pause; the bars at the top show where you are; a swipe down
/// closes. Every card has "Pune la story" (the card as an Instagram story, see `InstagramStory`)
/// and "Alte aplicații" (the system share sheet with a caption and the hashtag). All of it is
/// computed on the phone (see `FestivalDiary`).
struct WrappedStoryView: View {
    let story: WrappedStory
    var brand: FestivalBrand = .active
    /// Where the presale button goes; `nil` shows a demo sheet.
    var presaleURL: URL?
    let onClose: () -> Void

    @Environment(\.openURL) private var openURL

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var index = 0
    @State private var storyInFlight = false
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
            let safe = proxy.safeAreaInsets
            ZStack {
                if cards.indices.contains(index) {
                    WrappedCardView(
                        card: cards[index], position: index, count: cards.count, brand: brand, mode: .live,
                        topInset: safe.top + 100, bottomReserve: Self.buttonsHeight + 30 + safe.bottom
                    )
                    .id(index)
                    .transition(reduceMotion ? .opacity : .asymmetric(
                        insertion: .opacity.combined(with: .scale(scale: 0.97)),
                        removal: .opacity
                    ))
                }
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(pressGesture(width: proxy.size.width))
                    .accessibilityHidden(true)
                chrome(safeTop: safe.top)
                buttons(safeBottom: safe.bottom)
            }
        }
        .ignoresSafeArea()
        .background(Color.black)
        .statusBarHidden(true)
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

    /// The height of the two buttons and the space under them, without the safe area.
    private static let buttonsHeight: CGFloat = 54 + 6 + 38 + 12

    /// The card on screen is light (the top places): the bars and the close button turn black.
    private var chromeInk: Color { cards.indices.contains(index) && cards[index].kind == .top ? .black : .white }

    // MARK: Chrome

    private func chrome(safeTop: CGFloat) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 4) {
                ForEach(cards.indices, id: \.self) { bar in
                    ProgressBar(fraction: bar < index ? 1 : (bar == index ? min(1, elapsed / Self.cardSeconds) : 0), ink: chromeInk)
                }
            }
            .accessibilityHidden(true)
            HStack(spacing: 10) {
                if isHolding {
                    Label(ShellStrings.wrappedPaused, systemImage: "pause.fill")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(chromeInk)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(chromeInk.opacity(0.18), in: Capsule())
                        .transition(.opacity)
                }
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 40, height: 40)
                        .background(chromeInk.opacity(0.16), in: Circle())
                }
                .accessibilityLabel(ShellStrings.wrappedClose)
            }
            .foregroundStyle(chromeInk)
            .animation(.smooth(duration: 0.2), value: isHolding)
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.top, safeTop + 8)
    }

    /// On every card: the one primary button, the card as an Instagram story, and under it the
    /// system share sheet. On the last card, a small link to the presale above them. They sit
    /// above the tap layer so a tap on them does not turn the page.
    private func buttons(safeBottom: CGFloat) -> some View {
        VStack(spacing: 6) {
            Spacer()
            if cards.indices.contains(index), cards[index].kind == .presale {
                Button {
                    if let presaleURL { openURL(presaleURL) } else { showsPresaleDemo = true }
                } label: {
                    Label(ShellStrings.wrappedPresaleButton, systemImage: "ticket.fill")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .overlay(Capsule().strokeBorder(.white.opacity(0.6), lineWidth: 1))
                }
                .accessibilityHint(ShellStrings.wrappedPresaleHint)
                // Above the "Date demonstrative" line the card draws at its foot.
                .padding(.bottom, 34)
            }
            Button(action: putOnStory) {
                Text(ShellStrings.wrappedStoryButton)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.ffProminent)
            .disabled(storyInFlight)
            .accessibilityLabel(ShellStrings.wrappedStoryLabel)
            .accessibilityHint(ShellStrings.wrappedStoryHint)
            Button(action: share) {
                Text(ShellStrings.wrappedOthersButton)
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundStyle(chromeInk)
                    .frame(maxWidth: .infinity, minHeight: 38)
            }
            .accessibilityHint(ShellStrings.wrappedOthersHint)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, safeBottom + 12)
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

    /// The system share sheet with the card's image and its caption.
    private func share() {
        guard let item = sharedItem() else { return }
        sharing = item
    }

    /// The card as an Instagram story. When Instagram does not open (not installed, or it
    /// refused), the system share sheet opens with the same image and caption, so the button never
    /// does nothing.
    private func putOnStory() {
        guard !storyInFlight, let item = sharedItem() else { return }
        storyInFlight = true
        InstagramStory.share(image: item.image) { opened in
            storyInFlight = false
            if !opened { sharing = item }
        }
    }

    private func sharedItem() -> SharedCardImage? {
        guard cards.indices.contains(index) else { return nil }
        let card = cards[index]
        return SharedCardImage(
            image: Self.render(card, position: index, count: cards.count, brand: brand),
            caption: WrappedShare.caption(for: card, brand: brand, presaleURL: presaleURL)
        )
    }

    /// The card as a 1080 × 1920 image: the same view as on screen (laid out at 390 pt, the width
    /// of a phone), in its final state, with the festival's name at the top and its hashtag above
    /// the bottom 252 px that Instagram covers.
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
    let ink: Color

    var body: some View {
        Capsule()
            .fill(ink.opacity(0.3))
            .frame(height: 3.5)
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    Capsule().fill(ink).frame(width: proxy.size.width * fraction)
                }
            }
            .clipShape(Capsule())
    }
}

#Preview("Wrapped") {
    WrappedStoryView(story: .demo(venue: VenueCatalog.plans.first), onClose: {})
}
