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
            ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    recapReadyCard
                    banner
                    HStack(spacing: 12) {
                        tile(ShellStrings.homeTicketTile, value: ShellStrings.homeTicketValue, symbol: "qrcode", target: .ticket)
                        tile(ShellStrings.homeCardTile, value: ShellStrings.homeCardValue, symbol: "creditcard", target: .card)
                    }
                    tile(ShellStrings.homeLineupTile, value: ShellStrings.homeLineupValue, symbol: "music.note.list", target: .lineup)
                        .id("homeLineup")
                    findMeTile
                    newsSection
                    Color.clear.frame(height: 1).id("homeEnd")
                }
                .padding(.horizontal)
                // The floating tab bar covers the last card without this.
                .padding(.bottom, 110)
            }
            #if DEBUG
            .task {
                // Screenshots: `-FFShellHomeScroll bottom`.
                // `-FFShellHomeScroll mid` scrolls the banner half under the bar.
                let scroll = UserDefaults.standard.string(forKey: "FFShellHomeScroll")
                try? await Task.sleep(for: .milliseconds(800))
                if scroll == "bottom" { proxy.scrollTo("homeEnd", anchor: .bottom) }
                if scroll == "mid" { proxy.scrollTo("homeLineup", anchor: .top) }
            }
            #endif
            }
            .background(ShellPalette.ground)
            .navigationTitle(ShellStrings.tabHome)
            .navigationBarTitleDisplayMode(.inline)
            // An opaque bar, so the banner never slides under the title and both read at once.
            .toolbarBackground(ShellPalette.ground, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .navigationDestination(for: ShellRoute.self) { route in
                switch route {
                case .news: ShellNewsScreen()
                }
            }
        }
    }

    // MARK: Banner

    private var banner: some View {
        let brand = configuration.brand
        return ZStack(alignment: .bottomLeading) {
            if let photo = FestivalPhoto.image(named: brand.photos.cover) {
                Color.black
                    .overlay { photo.resizable().scaledToFill() }
                    .clipped()
            } else {
                ShellPhoto(slot: ShellSlot.homeHero, symbol: "sun.haze")
            }
            // A dark scrim under the text, so it reads on any photo.
            LinearGradient(colors: [.black.opacity(0.45), .black.opacity(0.15), .black.opacity(0.78)], startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 4) {
                ShellLogo(height: 30)
                Text(ShellStrings.homeSubtitle)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(ShellPalette.onHeroSecondary)
            }
            .foregroundStyle(ShellPalette.onHero)
            .padding(18)
            if !brand.photoCredit.isEmpty, FestivalPhoto.image(named: brand.photos.cover) != nil {
                Text(brand.photoCredit.uppercased())
                    .font(FFFont.label())
                    .tracking(1)
                    .foregroundStyle(Color.white.opacity(0.85))
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(Color.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .padding(10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }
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
                    Text(title).ffHeading(15, relativeTo: .headline)
                    Text(value)
                        .ffLabel()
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
                        Text(ShellStrings.findMeTitle).ffHeading(18, relativeTo: .title3)
                        Text(ShellStrings.findMeModule.uppercased())
                            .ffLabel()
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
                        .ffLabel(large: true)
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

    private var recapReadyCard: some View {
        RecapReadyCard(brand: configuration.brand) { showsWrapped = true }
            .padding(.top, 8)
    }

    // MARK: News

    private var newsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(ShellStrings.newsTitle).ffHeading(18, relativeTo: .title3)
                Spacer()
                Button(ShellStrings.newsAll) { path = [.news] }
                    .ffLabel(large: true)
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
