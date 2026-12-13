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
                    banner
                    HStack(spacing: 12) {
                        tile(ShellStrings.homeTicketTile, value: ShellStrings.homeTicketValue, symbol: "qrcode", target: .ticket)
                        tile(ShellStrings.homeCardTile, value: ShellStrings.lei(ShellMock.openingBalance), symbol: "creditcard", target: .card)
                    }
                    tile(ShellStrings.homeLineupTile, value: ShellStrings.homeLineupValue, symbol: "music.note.list", target: .lineup)
                    findMeTile
                    wrappedTile
                    newsSection
                }
                .padding(.horizontal)
                // The floating tab bar covers the last card without this.
                .padding(.bottom, 110)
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
        .padding(.top, 8)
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

    private var wrappedTile: some View {
        Button {
            showsWrapped = true
        } label: {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(ShellStrings.wrappedTile).ffHeading(18, relativeTo: .title3)
                    Text(ShellStrings.wrappedTileText)
                        .font(.subheadline)
                        .foregroundStyle(ShellPalette.onHeroSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Label(ShellStrings.wrappedOpen, systemImage: "play.fill")
                        .ffHeading(12, relativeTo: .footnote)
                        .foregroundStyle(ShellPalette.accent)
                        .padding(.top, 2)
                }
                Spacer(minLength: 0)
                Image(systemName: "sparkles")
                    .font(.system(size: 40))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Color.white.opacity(0.6))
            }
            .foregroundStyle(.white)
            .padding(16)
            .shellCard(radius: 22)
        }
        .buttonStyle(.plain)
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
