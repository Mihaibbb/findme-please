import SwiftUI

/// "Acasă": the festival's front page. A banner, the ticket and card tiles, FindMe as the
/// module it is, Wrapped and the latest news.
struct ShellHomeScreen: View {
    let configuration: FindMeConfiguration
    @Binding var tab: ShellTab
    @Binding var path: [ShellRoute]
    @Binding var showsWrapped: Bool

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    recapReadyCard
                    banner
                    HStack(spacing: 12) {
                        tile(ShellStrings.homeTicketTile, value: ShellStrings.homeTicketValue, symbol: "qrcode", target: .ticket)
                        tile(ShellStrings.homeCardTile, value: ShellStrings.lei(ShellMock.openingBalance), symbol: "creditcard", target: .card)
                    }
                    tile(ShellStrings.homeLineupTile, value: ShellStrings.homeLineupValue, symbol: "music.note.list", target: .lineup)
                    findMeTile
                    newsSection
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
            }
            .background(ShellPalette.ground)
            .navigationTitle(ShellStrings.tabHome)
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: ShellRoute.self) { route in
                switch route {
                case .news: ShellNewsScreen()
                }
            }
        }
    }

    // MARK: Banner

    private var banner: some View {
        ZStack(alignment: .bottomLeading) {
            ShellPhoto(slot: ShellSlot.homeHero, symbol: "sun.haze")
            LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 4) {
                ShellLogo(height: 30)
                Text(ShellStrings.homeSubtitle)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(ShellPalette.onHeroSecondary)
            }
            .foregroundStyle(ShellPalette.onHero)
            .padding(18)
        }
        .frame(height: 190)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    // MARK: Tiles

    private func tile(_ title: String, value: String, symbol: String, target: ShellTab) -> some View {
        Button {
            tab = target
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: symbol)
                    .font(.title2)
                    .foregroundStyle(Color.white)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(value)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .shellCard(radius: 20)
        }
        .buttonStyle(.plain)
    }

    /// FindMe, shown as what it is: a module of the app, with a live line from the module itself.
    private var findMeTile: some View {
        Button {
            withAnimation(.smooth) { tab = .findMe }
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "mappin.and.ellipse")
                    .font(.title)
                    .frame(width: 52, height: 52)
                    .foregroundStyle(Color.white)
                    .background(ShellPalette.cardLow, in: Circle())
                    .overlay { Circle().strokeBorder(ShellPalette.hairline, lineWidth: 1) }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(ShellStrings.findMeTitle).font(.title3.bold())
                        Text(ShellStrings.findMeModule.uppercased())
                            .font(.caption2.weight(.bold))
                            .tracking(1)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .foregroundStyle(ShellPalette.accent)
                            .overlay { Capsule().strokeBorder(ShellPalette.accent, lineWidth: 1) }
                    }
                    Text(ShellStrings.findMeTagline)
                        .font(.subheadline)
                        .foregroundStyle(ShellPalette.onHeroSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(findMeStatus)
                        .font(.footnote.weight(.semibold))
                        .contentTransition(.numericText())
                        .animation(.smooth, value: findMeStatus)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.body.weight(.semibold))
            }
            .foregroundStyle(ShellPalette.onHero)
            .padding(16)
            .shellCard(radius: 22)
        }
        .buttonStyle(.plain)
        .accessibilityHint(ShellStrings.findMeOpen)
    }

    private var findMeStatus: String {
        guard configuration.isInGroup else { return ShellStrings.findMeNoGroup }
        let unread = configuration.unreadAnnouncements
        let friends = ShellStrings.findMeFriends(configuration.friendsInGroup)
        return unread > 0 ? "\(friends) · \(ShellStrings.findMeUnread(unread))" : friends
    }

    /// "Recap-ul tău e gata": the first thing on the screen, with the one pink button.
    private var recapReadyCard: some View {
        let brand = configuration.brand
        return ZStack(alignment: .topTrailing) {
            ArcField(corner: .topTrailing, rings: 4, ring: 9, color: ShellPalette.hairline)
                .frame(width: 84, height: 84)
            VStack(alignment: .leading, spacing: 10) {
                Text(brand.festivalName.uppercased())
                    .font(FFFont.label())
                    .tracking(2)
                    .foregroundStyle(ShellPalette.onHeroSecondary)
                Text(ShellStrings.recapReadyTitle)
                    .font(FFFont.display(26))
                    .tracking(-0.8)
                    .foregroundStyle(ShellPalette.onHero)
                    .fixedSize(horizontal: false, vertical: true)
                Text(ShellStrings.recapReadyText)
                    .font(.subheadline)
                    .foregroundStyle(ShellPalette.onHeroSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    showsWrapped = true
                } label: {
                    Text(ShellStrings.recapReadyButton).frame(maxWidth: .infinity)
                }
                .buttonStyle(.ffProminent)
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
        }
        .shellCard(radius: 22)
        .padding(.top, 8)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(ShellStrings.recapReadyAccessibility(brand.festivalName))
    }

    // MARK: News

    private var newsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(ShellStrings.newsTitle).font(.title3.bold())
                Spacer()
                Button(ShellStrings.newsAll) { path = [.news] }
                    .font(.subheadline.weight(.semibold))
            }
            VStack(spacing: 0) {
                ForEach(Array(ShellMock.news.prefix(3).enumerated()), id: \.element.id) { index, item in
                    if index > 0 { Divider().padding(.leading, 56) }
                    Button { path = [.news] } label: { ShellNewsRow(item: item, compact: true) }
                        .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 4)
            .shellCard(radius: 20)
        }
    }
}
