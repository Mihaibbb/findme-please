import SwiftUI

// THE ONE DOOR INTO FINDME. Read this first if you are embedding FindMe in the Nibiru app.
//
// WHAT TO PASS
//   `FindMeConfiguration(model:)`. `model` is the engine and the state of every FindMe screen
//   (`AppModel`). Create it ONCE, as early as the app launches (the demo does it in
//   `AppDelegate`, before the first scene), because Bluetooth and location state restoration
//   relaunches the app in the background and needs the engine to exist already. Never create
//   it inside a view. Everything else in the configuration is optional:
//     - `hostName`: the word shown on the way back ("Nibiru").
//     - `onExit`: what the "back to Nibiru" strip does. `nil` hides the strip (no way back is
//       drawn, use this when the host draws its own).
//     - `festivalName` and `shareHashtag` (defaults "NIBIRU" and "#NIBIRU"; `use(.beachPlease)`
//       for "Beach, Please!" / "#BeachPlease"): the festival's brand as the person's shared
//       Wrapped images show it, in the footer band and in the caption (docs/DECISIONS.md, 108).
//     - `presaleURL` (default `nil`): where the button of the last Wrapped screen goes, the
//       presale of next season's tickets. `nil` shows a labelled demo sheet instead (109).
//     - `onNeedsFront`: FindMe asks for the screen, because the person tapped a notification
//       (a ping, a search, an announcement). The host switches to the tab that holds FindMe.
//
// WHAT FINDME OWNS
//   Its four tabs (Hartă, Prieteni, Anunțuri, Profil) and their own tab bar; the onboarding
//   (name, permissions, group); every sheet and cover it opens; its banners and toasts; the
//   engine and its notifications (FindMe is the app's one notification delegate). The host
//   does not draw any of these and must not draw a second tab bar on top of them.
//
// HOW TO EMBED
//   1. Make FindMe one tab of the host's own `TabView`.
//   2. Hide the host's tab bar while that tab is in front, so the person never sees two bars:
//        FindMeRootView(configuration: configuration, isVisible: tab == .findMe)
//            .toolbar(tab == .findMe ? .hidden : .automatic, for: .tabBar)
//      (FindMe draws a thin strip at the top with the way back, see `onExit`.)
//   3. Pass `isVisible` truthfully. When it turns false FindMe closes its sheets and covers
//      (nothing half open is left behind a host screen) and lets announcements show their
//      system banner, because the in-app banner is no longer in view. Leaving loses NO state:
//      the selected friend, the tab, a compass on the stack, the map's camera and the engine
//      all stay as they were.
//   4. Call `configuration.installHostHooks()` once, when the host's root appears, so that a
//      tap on a FindMe notification brings the person to the FindMe tab (`onNeedsFront`).
//   5. Optional: `FindMeLineupView(configuration:)` is the programme with the organizer's
//      signed changes applied; the host may show it in its own line-up screen instead of
//      drawing the programme itself. It needs no network.
//
// WHAT THE HOST CAN READ: `unreadAnnouncements` and `friendsInGroup`, for a badge or a teaser.
//
// This file is the whole public surface the demo shell uses. When the FindMe screens move into
// a package (proposal in docs/HANDOFF.md) these three types are what the package makes public.

/// Everything FindMe needs from the app that embeds it. See the notes at the top of this file.
@MainActor
struct FindMeConfiguration {
    let model: AppModel
    var hostName = FestivalBrand.active.displayName
    var onExit: (() -> Void)?
    var onNeedsFront: (() -> Void)?
    /// The festival's name in display type on a shared Wrapped image.
    var festivalName = FestivalBrand.active.festivalName
    /// The hashtag printed on a shared Wrapped image and written in its caption.
    var shareHashtag = FestivalBrand.active.shareHashtag
    /// The presale of next season, opened by the last Wrapped screen. `nil`: a demo sheet.
    var presaleURL: URL?

    init(
        model: AppModel, hostName: String = FestivalBrand.active.displayName, onExit: (() -> Void)? = nil, onNeedsFront: (() -> Void)? = nil,
        festivalName: String = FestivalBrand.active.festivalName, shareHashtag: String = FestivalBrand.active.shareHashtag,
        presaleURL: URL? = nil
    ) {
        self.model = model
        self.hostName = hostName
        self.onExit = onExit
        self.onNeedsFront = onNeedsFront
        self.festivalName = festivalName
        self.shareHashtag = shareHashtag
        self.presaleURL = presaleURL
    }

    /// The name and hashtag as one value, for the screens that draw the brand.
    /// The photos, edition and credit are those of the preset with this name (else of the theme's).
    var brand: FestivalBrand {
        var brand = [FestivalBrand.nibiru, .beachPlease].first { $0.festivalName == festivalName } ?? .active
        brand.festivalName = festivalName
        brand.shareHashtag = shareHashtag
        return brand
    }

    /// Takes a preset's name and hashtag (`.nibiru`, `.beachPlease`).
    mutating func use(_ brand: FestivalBrand) {
        festivalName = brand.festivalName
        shareHashtag = brand.shareHashtag
    }

    /// Announcements the person has not opened yet. Zero when announcements are not configured.
    var unreadAnnouncements: Int {
        model.status.announcementsAvailable ? model.announcements.unreadCount : 0
    }

    /// Friends in the group right now (those with a place on the list), not counting the person.
    var friendsInGroup: Int { model.friends.count }

    /// True once the person is in a group, so a teaser can say more than "open FindMe".
    var isInGroup: Bool { model.status.group != nil }

    private static var hooked: ObjectIdentifier?

    /// Makes a tap on a FindMe notification call `onNeedsFront`. Safe to call again.
    func installHostHooks() {
        guard Self.hooked != ObjectIdentifier(model) else { return }
        Self.hooked = ObjectIdentifier(model)
        let pings = model.pings
        let openFriend = pings.openFriend
        let openAnnouncements = pings.openAnnouncements
        let needsFront = onNeedsFront
        pings.openFriend = { id in
            openFriend(id)
            needsFront?()
        }
        pings.openAnnouncements = {
            openAnnouncements()
            needsFront?()
        }
    }
}

/// FindMe as a module: today's `RootView` (onboarding, the four tabs, the sheets, the banners)
/// under a thin strip with the way back to the host app.
struct FindMeRootView: View {
    let configuration: FindMeConfiguration
    /// The host's tab that holds FindMe is the one in front.
    var isVisible = true

    var body: some View {
        // A real stack, not a `safeAreaInset`: the tab view and its navigation bars sit at the
        // top of the screen whatever the inset says, so the strip drew over the map's pill and
        // the QR button. In a stack the strip owns its row and FindMe starts below it.
        VStack(spacing: 0) {
            if let onExit = configuration.onExit {
                HostStrip(hostName: configuration.hostName, onExit: onExit)
            }
            RootView(model: configuration.model)
        }
            .onChange(of: isVisible, initial: true) { _, visible in
                configuration.model.hostVisibilityChanged(visible)
            }
    }
}

/// The programme as FindMe knows it: the built-in programme with the organizer's signed changes
/// applied, and nothing to configure. Works without a network.
struct FindMeLineupView: View {
    let configuration: FindMeConfiguration

    var body: some View {
        ProgrammePage(center: configuration.model.announcements)
    }
}

/// "‹ Nibiru" on the left, "FindMe" on the right: the person always sees whose screen this is
/// and how to go back. Thin, so the map keeps its room.
private struct HostStrip: View {
    let hostName: String
    let onExit: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onExit) {
                Label(ShellStrings.backToHost(hostName), systemImage: "chevron.backward")
                    .font(.subheadline.weight(.semibold))
                    .labelStyle(.titleAndIcon)
                    .frame(minHeight: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(ShellStrings.backToHostHint(hostName))
            Spacer(minLength: 8)
            Label(ShellStrings.moduleName, systemImage: "mappin.and.ellipse")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(ShellPalette.accent)
                .accessibilityHidden(true)
        }
        .foregroundStyle(ShellPalette.accent)
        .padding(.horizontal, 16)
        .padding(.vertical, 2)
        // One solid colour on every screen (the material took the colour of what was behind it).
        .background { ShellPalette.cardLow.ignoresSafeArea(edges: .top) }
        .overlay(alignment: .bottom) { ShellPalette.hairline.frame(height: 1) }
    }
}

extension AppModel {
    /// The host moved FindMe in or out of view. Out of view: nothing of FindMe stays open over a
    /// host screen, and announcements get their system banner. Selection, tab and compass stay.
    func hostVisibilityChanged(_ visible: Bool) {
        isHostShowingFindMe = visible
        guard !visible else { return }
        shownQR = nil
        showsDiagnostics = false
        showsOrganizer = false
        showsOrganizerComposer = false
        showsNearbyPairing = false
        pings.dismissBanner()
    }
}
