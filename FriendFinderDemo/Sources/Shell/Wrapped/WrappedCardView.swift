import SwiftUI

/// How a card is drawn: live in the story (animated, counting up) or as the image that is shared
/// (final state at once, no animation, nothing that needs a material or a timer).
enum WrappedMode: Equatable {
    case live
    case share
}

/// The type of the recap: Montserrat Black for the giant numbers and words, ExtraBold for the
/// labels on blocks, the system mono for the small meta lines. Fixed sizes (a shared image must
/// not change with the reader's Dynamic Type); the system font at the same weight when Montserrat
/// is not registered.
enum WrappedType {
    static func black(_ size: CGFloat) -> Font {
        FFTypography.isAvailable ? .custom(FFTypography.blackName, fixedSize: size) : .system(size: size, weight: .black)
    }

    static func extraBold(_ size: CGFloat) -> Font {
        FFTypography.isAvailable ? .custom(FFTypography.extraBoldName, fixedSize: size) : .system(size: size, weight: .heavy)
    }

    static func mono(_ size: CGFloat) -> Font { .system(size: size, weight: .medium, design: .monospaced) }
}

/// One recap card, drawn flat in the theme's colours: black, off-white, ONE accent (pink or green,
/// always with black type on it) and a rare yellow, with geometric decoration and the festival's
/// photo on some cards. The same view draws the card on screen and the image that is shared
/// (1080 x 1920, a 390 x 693 pt layout at 2.77x): the festival's name is the wordmark at the top,
/// the hashtag is printed above the bottom 252 px that Instagram covers, and nothing important
/// sits in them. On screen the story view puts its buttons in the bottom zone.
struct WrappedCardView: View {
    let card: WrappedCard
    let position: Int
    let count: Int
    var brand: FestivalBrand = .active
    var mode: WrappedMode = .live
    /// Where the card's content starts, from the top of the card (it reserves the wordmark above).
    var topInset: CGFloat = Self.shareTopInset
    /// The height kept free at the bottom: the hashtag line when shared, the buttons on screen.
    var bottomReserve: CGFloat = Self.shareBottomReserve
    /// Draw the live card in its final state at once (previews and screenshots; Reduce Motion does it too).
    var settled = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 0 while nothing is shown; one more for each group of lines that has appeared.
    @State private var step = 0
    @State private var shown = 0.0
    @State private var barsGrown = false
    @State private var chartStart = Date.distantFuture

    /// The shared layout: the wordmark at 64 pt, content from 100 pt, and the bottom 252 px of
    /// the 1920 (91 pt) plus the hashtag line (57 pt) kept for the footer.
    static let shareTopInset: CGFloat = 100
    static let shareBottomReserve: CGFloat = 148

    private var isShare: Bool { mode == .share }
    private var isStatic: Bool { isShare || reduceMotion || settled }
    private func revealed(_ n: Int) -> Bool { isStatic || step >= n }
    private var shownValue: Double { isStatic ? card.value : shown }
    private var detailText: String { isShare ? (card.shareDetail ?? card.detail) : card.detail }

    // The theme, as the card reads it.
    private var accent: Color { ShellPalette.accentFill }
    private var onAccent: Color { ShellPalette.onAccent }
    private var isLight: Bool { card.kind == .top }
    private var ground: Color { isLight ? ShellPalette.paper : ShellPalette.ground }
    private var ink: Color { isLight ? Color.black : ShellPalette.onHero }
    private var inkSecondary: Color { isLight ? Color.black.opacity(0.62) : ShellPalette.onHeroSecondary }
    private var photoName: String {
        switch card.kind {
        case .cover: brand.photos.cover
        case .number: brand.photos.number
        case .photo: brand.photos.place
        case .group: brand.photos.group
        case .presale: brand.photos.presale
        default: ""
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let u = size.width / 390
            ZStack(alignment: .topLeading) {
                ground
                content(size: size, u: u)
                    .padding(.top, topInset)
                    .padding(.bottom, bottomReserve)
                    .frame(width: size.width, height: size.height, alignment: .topLeading)
                wordmark(u: u)
                    // Cards without a photo at the top: 12 pt lower, clear of the Dynamic Island.
                    .position(x: size.width / 2, y: topInset - 36 * u + (card.kind == .top || card.kind == .group ? 12 : 0))
                footer(u: u)
                    .frame(width: size.width, height: size.height, alignment: .bottomLeading)
            }
            .frame(width: size.width, height: size.height)
            .clipped()
        }
        .environment(\.colorScheme, isLight ? .light : .dark)
        .task { await play() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    // MARK: Furniture

    /// The festival's name where the reference has its mark: centred at the top of every card.
    private func wordmark(u: CGFloat) -> some View {
        Text(brand.festivalName.uppercased())
            .font(WrappedType.black(21 * u))
            .tracking(3 * u)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .foregroundStyle(card.kind == .cover ? ShellPalette.onHero : ink)
            .padding(.horizontal, 8 * u)
            .padding(.vertical, 3 * u)
            .background(card.kind == .cover ? Color.black : Color.clear)
            .frame(maxWidth: 300 * u)
    }

    /// The honest demo line on screen and in the image; in the image also the hashtag, so it
    /// travels with a story that cannot carry a caption.
    @ViewBuilder
    private func footer(u: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 4 * u) {
            Spacer(minLength: 0)
            if card.isDemo {
                Text(ShellStrings.wrappedMockNote.uppercased())
                    .font(WrappedType.mono(10 * u))
                    .tracking(1.2 * u)
                    .foregroundStyle(inkSecondary)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
            if isShare {
                HStack(alignment: .firstTextBaseline) {
                    Text(brand.hashtag)
                        .font(WrappedType.black(24 * u))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .foregroundStyle(isLight ? Color.black : accent)
                    Spacer(minLength: 8 * u)
                    Text(ShellStrings.wrappedMark.uppercased())
                        .font(WrappedType.mono(10 * u))
                        .tracking(1 * u)
                        .lineLimit(1)
                        .foregroundStyle(inkSecondary)
                }
            }
        }
        .padding(.horizontal, 24 * u)
        .padding(.bottom, isShare ? 91 * u + 6 * u : bottomReserve - 18 * u)
        .frame(height: isShare ? bottomReserve + 10 * u : bottomReserve, alignment: .bottom)
        .frame(maxHeight: .infinity, alignment: .bottom)
    }

    // MARK: Cards

    @ViewBuilder
    private func content(size: CGSize, u: CGFloat) -> some View {
        switch card.kind {
        case .cover: cover(size: size, u: u)
        case .number: number(size: size, u: u)
        case .top: top(size: size, u: u)
        case .photo: photoCard(size: size, u: u)
        case .map: mapCard(size: size, u: u)
        case .group: groupCard(size: size, u: u)
        case .presale: presale(size: size, u: u)
        }
    }

    /// The photo, filling `size`, or the card's pattern when the file is not there. The credit
    /// sits in a corner as a small mono line on a black chip.
    private func photoBlock(width: CGFloat, height: CGFloat, u: CGFloat, credit: Bool = true) -> some View {
        ZStack(alignment: .bottomTrailing) {
            if let image = FestivalPhoto.image(named: photoName) {
                image
                    .resizable()
                    .scaledToFill()
                    .frame(width: width, height: height)
                    .clipped()
                if credit && !brand.photoCredit.isEmpty {
                    Text(brand.photoCredit.uppercased())
                        .font(WrappedType.mono(9 * u))
                        .tracking(0.8 * u)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6 * u).padding(.vertical, 3 * u)
                        .background(Color.black)
                        .padding(8 * u)
                }
            } else {
                ZStack {
                    Color(white: 0.1)
                    CheckerField(columns: 10, first: ShellPalette.card, second: nil)
                    ArcField(corner: PatternCorner(rawValue: position % 4) ?? .topLeading, rings: 5, ring: 14 * u, color: ShellPalette.hairline)
                }
                .frame(width: width, height: height)
            }
        }
        .frame(width: width, height: height)
        .accessibilityHidden(true)
    }

    // 1. The cover: a checker and arc field, the photo, the edition as a giant numeral.
    private func cover(size: CGSize, u: CGFloat) -> some View {
        let fieldHeight = topInset + 150 * u
        let photoTop = fieldHeight
        let photoHeight = size.height - topInset - bottomReserve - photoTop + topInset - 0
        return ZStack(alignment: .topLeading) {
            // The pattern field behind the numeral: white checkers, rings from the corner.
            ZStack {
                CheckerField(columns: 13, first: Color.white.opacity(0.92), second: Color.black)
                    .frame(height: 130 * u)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                ArcField(corner: .topTrailing, rings: 3, ring: 10 * u, color: Color.white.opacity(0.9))
                    .frame(width: 60 * u, height: 60 * u)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(.top, topInset + 44 * u)
                // A long wordmark (Beach, Please!) starts at about 73 pt: a narrower column keeps clear of it.
                let wideMark = brand.festivalName.count > 8
                DotGrid(columns: wideMark ? 3 : 6, rows: 3, color: Color.white, radius: 3 * u)
                    .frame(width: (wideMark ? 48 : 96) * u, height: 36 * u)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.leading, 16 * u).padding(.top, max(36 * u, topInset - 100 * u))
            }
            .frame(width: size.width, height: fieldHeight)
            .offset(y: -topInset)
            photoBlock(width: size.width, height: max(0, photoHeight), u: u)
                .offset(y: photoTop - topInset)
            // The edition: a giant numeral with a flat black shadow, straddling the seam.
            ZStack {
                Text(brand.edition).foregroundStyle(Color.black).offset(x: 6 * u, y: 6 * u)
                Text(brand.edition).foregroundStyle(ShellPalette.onHero)
            }
            .font(WrappedType.black(138 * u))
            .tracking(-5 * u)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .frame(width: size.width, alignment: .center)
            .offset(y: photoTop - topInset - 78 * u)
            .modifier(Appear(shown: revealed(1), offset: 24))
            // The title on one accent block.
            VStack(alignment: .leading, spacing: 8 * u) {
                Text(card.title)
                    .font(WrappedType.black(34 * u))
                    .foregroundStyle(Color.black)
                    .padding(.horizontal, 14 * u).padding(.vertical, 8 * u)
                    .background(Color.white)
                    .modifier(Appear(shown: revealed(2), offset: 18))
                Text(ShellStrings.wrappedCoverSubtitle(brand.edition).uppercased())
                    .font(WrappedType.mono(11 * u))
                    .tracking(1 * u)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8 * u).padding(.vertical, 4 * u)
                    .background(Color.black)
                    .modifier(Appear(shown: revealed(3), offset: 12))
            }
            .padding(.leading, 20 * u)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .padding(.bottom, 22 * u)
        }
    }

    // 2. The one giant number.
    private func number(size: CGSize, u: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(card.kicker.uppercased())
                .font(WrappedType.mono(12 * u))
                .tracking(1.6 * u)
                .foregroundStyle(inkSecondary)
                .modifier(Appear(shown: revealed(1), offset: 12))
            Text(WrappedStory.text(shownValue, style: card.style))
                .font(WrappedType.black(200 * u))
                .tracking(-10 * u)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.4)
                .foregroundStyle(accent)
                .contentTransition(.numericText(value: shownValue))
                .padding(.top, 4 * u)
                .modifier(Appear(shown: revealed(2), offset: 26))
            Text(card.unit.uppercased())
                .font(WrappedType.black(30 * u))
                .tracking(1 * u)
                .foregroundStyle(ink)
                .padding(.top, -4 * u)
                .modifier(Appear(shown: revealed(2), offset: 20))
            Text(detailText)
                .font(.system(size: 19 * u, weight: .semibold, design: .rounded))
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 14 * u)
                .modifier(Appear(shown: revealed(3), offset: 16))
            Spacer(minLength: 14 * u)
            ZStack(alignment: .topTrailing) {
                photoBlock(width: size.width - 48 * u, height: 170 * u, u: u)
                DotGrid(columns: 5, rows: 3, color: Color.white, radius: 3 * u)
                    .frame(width: 70 * u, height: 40 * u)
                    .offset(x: -10 * u, y: -22 * u)
            }
            .modifier(Appear(shown: revealed(4), offset: 18))
        }
        .padding(.horizontal, 24 * u)
        .background(alignment: .bottomTrailing) {
            ArcField(corner: .bottomTrailing, rings: 4, ring: 11 * u, color: ShellPalette.hairline)
                .frame(width: 120 * u, height: 84 * u)
                .offset(x: 24 * u, y: bottomReserve)
        }
    }

    // 3. The ranked places, each name on its own solid block.
    private func top(size: CGSize, u: CGFloat) -> some View {
        let places = Array(card.bars.prefix(5))
        let best = Double(max(1, places.map(\.minutes).max() ?? 1))
        let width = size.width - 48 * u - 34 * u
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                Text(card.title.uppercased())
                    .font(WrappedType.black(44 * u))
                    .tracking(-1.5 * u)
                    .foregroundStyle(Color.black)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Spacer(minLength: 8 * u)
                DotGrid(columns: 4, rows: 3, color: Color.black, radius: 2.4 * u)
                    .frame(width: 52 * u, height: 36 * u)
                    .padding(.top, 8 * u)
            }
            .modifier(Appear(shown: revealed(1), offset: 14))
            Text(card.kicker.uppercased())
                .font(WrappedType.mono(11 * u))
                .tracking(1.4 * u)
                .foregroundStyle(inkSecondary)
                .padding(.top, 2 * u)
                .modifier(Appear(shown: revealed(1), offset: 10))
            VStack(alignment: .leading, spacing: 34 * u) {
                ForEach(Array(places.enumerated()), id: \.offset) { index, place in
                    let fraction = 0.52 + 0.48 * Double(place.minutes) / best
                    let isInk = index % 2 == 0
                    let blockWidth = width * CGFloat(fraction)
                    HStack(alignment: .center, spacing: 8 * u) {
                        Text("\(index + 1)")
                            .font(WrappedType.black(30 * u))
                            .foregroundStyle(Color.black)
                            .frame(width: 26 * u, alignment: .leading)
                        VStack(alignment: .leading, spacing: 3 * u) {
                            Text(place.name.uppercased())
                                .font(WrappedType.black(25 * u))
                                .tracking(-0.5 * u)
                                .lineLimit(1)
                                .minimumScaleFactor(0.45)
                                .foregroundStyle(isInk ? Color.white : onAccent)
                                .padding(.horizontal, 11 * u).padding(.vertical, 12 * u)
                                .frame(width: blockWidth, alignment: .leading)
                                .background(isInk ? Color.black : accent)
                            HStack(spacing: 8 * u) {
                                Text(WrappedStory.duration(place.minutes).uppercased())
                                    .font(WrappedType.mono(10.5 * u))
                                    .tracking(1 * u)
                                    .foregroundStyle(Color.black)
                                if width - blockWidth - 90 * u > 24 * u {
                                    Squiggle(waves: 2 + index)
                                        .stroke(Color.black, style: StrokeStyle(lineWidth: 1.6 * u, lineCap: .round))
                                        .frame(width: width - blockWidth - 90 * u, height: 7 * u)
                                }
                            }
                        }
                    }
                    .modifier(Appear(shown: revealed(2 + min(index, 2)), offset: 16))
                }
            }
            .padding(.top, 14 * u)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24 * u)
        .background(alignment: .bottomTrailing) {
            ArcField(corner: .bottomTrailing, rings: 4, ring: 11 * u, color: Color.black)
                .frame(width: 120 * u, height: 84 * u)
                .offset(x: 24 * u, y: bottomReserve)
        }
    }

    // 4. The favourite place: a photo, the title, one sentence with a number.
    private func photoCard(size: CGSize, u: CGFloat) -> some View {
        let photoHeight = min(size.height * 0.56, size.height - topInset - bottomReserve - 150 * u)
        return VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topLeading) {
                photoBlock(width: size.width, height: photoHeight, u: u)
                ArcField(corner: .topLeading, rings: 4, ring: 14 * u, color: Color.white.opacity(0.9))
                    .frame(width: 130 * u, height: 130 * u)
            }
            .frame(width: size.width, height: photoHeight)
            .modifier(Appear(shown: revealed(1), offset: 0))
            VStack(alignment: .leading, spacing: 6 * u) {
                Text(card.kicker.uppercased())
                    .font(WrappedType.mono(12 * u))
                    .tracking(1.6 * u)
                    .foregroundStyle(inkSecondary)
                    .modifier(Appear(shown: revealed(2), offset: 12))
                Text(card.title.uppercased())
                    .font(WrappedType.black(40 * u))
                    .tracking(-1.2 * u)
                    .lineLimit(2)
                    .minimumScaleFactor(0.5)
                    .foregroundStyle(accent)
                    .fixedSize(horizontal: false, vertical: true)
                    .modifier(Appear(shown: revealed(2), offset: 20))
                Text(detailText)
                    .font(.system(size: 19 * u, weight: .semibold, design: .rounded))
                    .foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .modifier(Appear(shown: revealed(3), offset: 14))
            }
            .padding(.horizontal, 24 * u)
            .padding(.top, 16 * u)
            Spacer(minLength: 0)
        }
        .frame(width: size.width, alignment: .leading)
    }

    // 5. Where the person has been: the existing map.
    private func mapCard(size: CGSize, u: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 10 * u) {
            HStack(alignment: .firstTextBaseline, spacing: 8 * u) {
                Text(WrappedStory.text(shownValue, style: card.style))
                    .font(WrappedType.black(40 * u))
                    .monospacedDigit()
                    .foregroundStyle(accent)
                Text(card.unit.uppercased())
                    .font(WrappedType.mono(12 * u)).tracking(1.4 * u)
                    .foregroundStyle(inkSecondary)
                Spacer(minLength: 6 * u)
                DotGrid(columns: 4, rows: 2, color: ShellPalette.hairline, radius: 3 * u)
                    .frame(width: 44 * u, height: 22 * u)
            }
            .modifier(Appear(shown: revealed(1), offset: 14))
            Text(ShellStrings.wrappedMapTitle.uppercased())
                .font(WrappedType.black(36 * u))
                .tracking(-1.2 * u)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .foregroundStyle(ink)
                .padding(.top, -6 * u)
                .modifier(Appear(shown: revealed(1), offset: 14))
            Text(detailText)
                .font(.system(size: 18 * u, weight: .semibold, design: .rounded))
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
                .modifier(Appear(shown: revealed(2), offset: 14))
            if let map = card.map {
                Group {
                    if isStatic {
                        WrappedMapView(map: map, highlight: accent, elapsed: 99, large: true)
                    } else {
                        TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                            WrappedMapView(map: map, highlight: accent, elapsed: context.date.timeIntervalSince(chartStart), large: false)
                        }
                    }
                }
                .frame(maxHeight: .infinity)
                .modifier(Appear(shown: revealed(3), offset: 18))
                Text(map.stops.map { "\($0.number) \($0.name)" }.joined(separator: "  ·  "))
                    .font(.system(size: 14 * u, weight: .semibold, design: .rounded))
                    .foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .modifier(Appear(shown: revealed(4), offset: 12))
            } else {
                placeBars(u: u)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 24 * u)
    }

    private func placeBars(u: CGFloat) -> some View {
        let shownBars = Array(card.bars.prefix(4))
        let best = Double(shownBars.map(\.minutes).max() ?? 1)
        return VStack(alignment: .leading, spacing: 10 * u) {
            ForEach(Array(shownBars.enumerated()), id: \.offset) { index, bar in
                VStack(alignment: .leading, spacing: 4 * u) {
                    HStack {
                        Text(bar.name).font(.system(size: 17 * u, weight: .semibold, design: .rounded))
                        Spacer()
                        Text(WrappedStory.duration(bar.minutes)).font(.system(size: 17 * u, weight: .semibold, design: .rounded)).monospacedDigit()
                    }
                    BarFill(fraction: Double(bar.minutes) / best, color: index == 0 ? accent : ShellPalette.onHeroSecondary, grown: isStatic || barsGrown, delay: Double(index) * 0.12)
                }
            }
        }
        .foregroundStyle(ink)
    }

    // 6. The group: a photo band, the size of the group, the friends by time near.
    private func groupCard(size: CGSize, u: CGFloat) -> some View {
        let ties = Array(card.ties.prefix(isShare ? 3 : 4))
        let best = Double(max(1, ties.map(\.minutes).max() ?? 1))
        let bandHeight = min(size.height * 0.17, 118 * u)
        return VStack(alignment: .leading, spacing: 0) {
            photoBlock(width: size.width, height: bandHeight, u: u)
                .modifier(Appear(shown: revealed(1), offset: 0))
            VStack(alignment: .leading, spacing: 8 * u) {
                Text(ShellStrings.wrappedGroupTitle.uppercased())
                    .font(WrappedType.mono(12 * u)).tracking(1.6 * u)
                    .foregroundStyle(inkSecondary)
                    .modifier(Appear(shown: revealed(2), offset: 12))
                HStack(alignment: .firstTextBaseline, spacing: 10 * u) {
                    Text(WrappedStory.text(shownValue, style: card.style))
                        .font(WrappedType.black(80 * u))
                        .tracking(-3 * u)
                        .monospacedDigit()
                        .foregroundStyle(accent)
                    Text(card.unit.uppercased())
                        .font(WrappedType.black(26 * u))
                        .foregroundStyle(ink)
                }
                .modifier(Appear(shown: revealed(2), offset: 20))
                Text(detailText)
                    .font(.system(size: 18 * u, weight: .semibold, design: .rounded))
                    .foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .modifier(Appear(shown: revealed(3), offset: 14))
                VStack(alignment: .leading, spacing: 20 * u) {
                    ForEach(Array(ties.enumerated()), id: \.offset) { index, tie in
                        let isIn = isStatic || barsGrown
                        HStack(spacing: 10 * u) {
                            Text(tie.initials)
                                .font(.system(size: 12 * u, weight: .bold, design: .rounded))
                                .foregroundStyle(Color.black)
                                .frame(width: 38 * u, height: 38 * u)
                                .background(accent, in: Circle())
                                .scaleEffect(isIn ? 1 : 0.2)
                                .opacity(isIn ? 1 : 0)
                                .animation(.bouncy(duration: 0.6).delay(Double(index) * 0.14), value: barsGrown)
                            BarFill(fraction: Double(tie.minutes) / best, color: index == 0 ? accent : ShellPalette.onHeroSecondary, grown: isIn, delay: Double(index) * 0.14 + 0.05)
                            Text(WrappedStory.duration(tie.minutes))
                                .font(WrappedType.mono(13 * u))
                                .monospacedDigit()
                                .foregroundStyle(ink)
                                .frame(minWidth: 72 * u, alignment: .trailing)
                        }
                    }
                }
                .padding(.top, 4 * u)
                .modifier(Appear(shown: revealed(4), offset: 14))
            }
            .padding(.horizontal, 24 * u)
            .padding(.top, 10 * u)
            Spacer(minLength: 0)
        }
        .frame(width: size.width, alignment: .leading)
    }

    // 7. The presale of next season.
    private func presale(size: CGSize, u: CGFloat) -> some View {
        let photoHeight = min(size.height * 0.42, size.height - topInset - bottomReserve - 230 * u)
        return VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                photoBlock(width: size.width, height: photoHeight, u: u)
                StripeField(count: 3, color: accent)
                    .frame(width: 70 * u, height: 40 * u)
                    .padding(.leading, 24 * u).padding(.bottom, -10 * u)
            }
            .frame(width: size.width, height: photoHeight)
            .modifier(Appear(shown: revealed(1), offset: 0))
            VStack(alignment: .leading, spacing: 8 * u) {
                Text(card.kicker.uppercased())
                    .font(WrappedType.mono(12 * u)).tracking(1.6 * u)
                    .foregroundStyle(inkSecondary)
                    .modifier(Appear(shown: revealed(2), offset: 12))
                Text(card.title.uppercased())
                    .font(WrappedType.black(40 * u))
                    .tracking(-1.2 * u)
                    .lineLimit(3)
                    .minimumScaleFactor(0.5)
                    .foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .modifier(Appear(shown: revealed(2), offset: 20))
                Text(detailText)
                    .font(.system(size: 19 * u, weight: .semibold, design: .rounded))
                    .foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .modifier(Appear(shown: revealed(3), offset: 14))
            }
            .padding(.horizontal, 24 * u)
            .padding(.top, 22 * u)
            Spacer(minLength: 0)
        }
        .frame(width: size.width, alignment: .leading)
    }

    private var accessibilityText: String {
        var parts = [card.kicker]
        if card.style == .text { parts.append(card.title) } else {
            if !card.title.isEmpty { parts.append(card.title) }
            parts.append("\(WrappedStory.text(card.value, style: card.style)) \(card.unit)")
        }
        parts.append(detailText)
        parts.append(card.footnote)
        parts.append(contentsOf: card.bars.prefix(5).enumerated().map { "\($0 + 1). \($1.name), \(WrappedStory.duration($1.minutes))" })
        parts.append(contentsOf: card.ties.map { "\(isShare ? $0.initials : $0.name): \(WrappedStory.duration($0.minutes))" })
        if let map = card.map {
            parts.append("\(ShellStrings.wrappedMapLegend): " + map.stops.map { "\($0.number) \($0.name)" }.joined(separator: ", "))
        }
        if card.isDemo { parts.append(ShellStrings.wrappedMockNote) }
        return parts.filter { !$0.isEmpty }.joined(separator: ". ")
    }

    // MARK: Entrance

    /// The entrance: the lines come one after the other, the number counts up, the bars grow.
    /// With Reduce Motion, or when shared, everything is there from the start.
    private func play() async {
        guard !isStatic else { shown = card.value; return }
        try? await Task.sleep(for: .milliseconds(150))
        for next in 1...5 {
            guard !Task.isCancelled else { return }
            withAnimation(.smooth(duration: 0.45)) { step = next }
            if next == 2 { Task { await countUp() } }
            if next == 3 {
                chartStart = Date()
                withAnimation(.smooth(duration: 0.6)) { barsGrown = true }
            }
            try? await Task.sleep(for: .milliseconds(next == 2 ? 420 : 240))
        }
    }

    private func countUp() async {
        let steps = 18
        for i in 1...steps {
            guard !Task.isCancelled else { return }
            let t = Double(i) / Double(steps)
            let eased = 1 - pow(1 - t, 3)
            withAnimation(.smooth(duration: 0.12)) { shown = card.value * eased }
            try? await Task.sleep(for: .milliseconds(55))
        }
        withAnimation(.smooth(duration: 0.12)) { shown = card.value }
    }
}

// MARK: - Pieces

/// A line that comes in: faded and moved a little, then settled.
private struct Appear: ViewModifier {
    let shown: Bool
    let offset: CGFloat

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : offset)
    }
}

/// A horizontal bar that grows from the left to `fraction` of the width, after `delay`.
private struct BarFill: View {
    let fraction: Double
    let color: Color
    let grown: Bool
    let delay: Double

    var body: some View {
        GeometryReader { proxy in
            Capsule()
                .fill(color)
                .frame(width: max(8, proxy.size.width * min(1, max(0, fraction))))
                .scaleEffect(x: grown ? 1 : 0.001, anchor: .leading)
                .animation(.smooth(duration: 0.7).delay(delay), value: grown)
        }
        .frame(height: 10)
    }
}
