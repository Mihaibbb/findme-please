import SwiftUI

/// The tabs of the Nibiru shell. FindMe is the second one, next to home: a module, not a screen
/// of the shell, but one tap away as soon as the festival app opens.
enum ShellTab: String, CaseIterable, Hashable {
    case home, findMe, ticket, card, lineup
}

/// Where a push from the home screen goes.
enum ShellRoute: Hashable {
    case news
}

/// The demo app's root: a stand-in for the Nibiru festival app, with FindMe as one tab.
///
/// NAVIGATION PATTERN (docs/DECISIONS.md, 95 and 136): the shell has its own tab bar (Acasă,
/// FindMe, Bilet, Card, Line-up). FindMe is the second tab and is a module with its OWN four tabs, so while it
/// is in front the shell's bar is hidden: never two bars. The way back is a thin strip at the
/// top of the module ("‹ Nibiru"), which is also the clearest sign that FindMe is a part of the
/// Nibiru app and not another app.
struct ShellRoot: View {
    let configuration: FindMeConfiguration
    @State private var tab: ShellTab
    @State private var homePath: [ShellRoute]
    @State private var showsWrapped: Bool
    #if DEBUG
    private let launch: ShellLaunch
    #endif

    init(model: AppModel) {
        #if DEBUG
        let launch = ShellLaunch.fromArguments()
        self.launch = launch
        _tab = State(initialValue: launch.tab)
        _homePath = State(initialValue: launch.opensNews ? [.news] : [])
        _showsWrapped = State(initialValue: launch.wrappedCard != nil)
        #else
        _tab = State(initialValue: .home)
        _homePath = State(initialValue: [])
        _showsWrapped = State(initialValue: false)
        #endif
        // `onExit` and `onNeedsFront` need the state; they are filled in `configured` below.
        var configuration = FindMeConfiguration(model: model)
        #if DEBUG
        if launch.usesBeachPlease { configuration.use(.beachPlease) }
        #endif
        self.configuration = configuration
    }

    /// The configuration with the closures that move this shell's own tab.
    private var configured: FindMeConfiguration {
        var configured = configuration
        configured.onExit = { withAnimation(.smooth) { tab = .home } }
        configured.onNeedsFront = { tab = .findMe }
        return configured
    }

    var body: some View {
        let findMe = configured
        TabView(selection: $tab) {
            ShellHomeScreen(configuration: findMe, tab: $tab, path: $homePath, showsWrapped: $showsWrapped)
                .tabItem { Label(ShellStrings.tabHome, systemImage: "house") }
                .tag(ShellTab.home)
            FindMeRootView(configuration: findMe, isVisible: tab == .findMe)
                .toolbar(tab == .findMe ? .hidden : .automatic, for: .tabBar)
                .tabItem { Label(ShellStrings.tabFindMe, systemImage: "mappin.and.ellipse") }
                .badge(findMe.unreadAnnouncements)
                .tag(ShellTab.findMe)
            ShellTicketScreen()
                .tabItem { Label(ShellStrings.tabTicket, systemImage: "qrcode") }
                .tag(ShellTab.ticket)
            ShellCardScreen()
                .tabItem { Label(ShellStrings.tabCard, systemImage: "creditcard") }
                .tag(ShellTab.card)
            ShellLineupScreen(configuration: findMe)
                .tabItem { Label(ShellStrings.tabLineup, systemImage: "music.note.list") }
                .tag(ShellTab.lineup)
        }
        .fullScreenCover(isPresented: $showsWrapped) {
            WrappedStoryView(
                story: .current(venue: VenueCatalog.focus(near: nil), presaleIsDemo: findMe.presaleURL == nil),
                brand: findMe.brand, presaleURL: findMe.presaleURL, onClose: { showsWrapped = false }
            )
        }
        .onAppear {
            findMe.installHostHooks()
            findMe.model.pings.openRecap = { showsWrapped = true }
            configuration.model.isHostShowingFindMe = tab == .findMe
        }
        #if DEBUG
        .task {
            // `-FFRecapNotify YES`: the "recap is ready" notification, a few seconds after launch.
            guard launch.recapNotifies else { return }
            await RecapNotice.schedule(festival: findMe.brand.displayName, in: 8, pings: findMe.model.pings)
        }
        .task { await launch.runSteps { newTab in withAnimation(.smooth) { tab = newTab } } }
        #endif
    }
}

#if DEBUG
/// DEBUG only, for screenshots (see `ShellLaunch.fromArguments`).
///
/// - `-FFShell NO`: no shell, the app starts directly in FindMe, as before the shell existed.
/// - `-FFShellTab home|ticket|card|lineup|findme|news`: opens that tab (`news` is the news
///   screen pushed on the home tab).
/// - `-FFShellWrapped <n>`: opens Wrapped on its n-th card, paused (`-FFShellWrappedPlay YES`
///   lets it run), and `-FFShellWrappedShare YES` opens the share sheet on it.
/// - `-FFShellWrappedPresale YES`: opens the presale demo sheet of the last card.
/// - `-FFRecapNotify YES`: schedules the notification "Recap-ul tău <festival> e gata" 8 seconds
///   after launch; a tap on it opens the recap.
/// - `-FFShellBrand beach`: the host brand "Beach, Please!" / "#BeachPlease" instead of NIBIRU.
/// - `-FFShellWrappedExport YES`: writes the PNG of every card to `Documents/wrapped-<n>.png`.
/// - `-FFShellSteps "findme@0,home@6,findme@10"`: moves between tabs at those seconds.
struct ShellLaunch {
    var enabled = true
    var tab = ShellTab.home
    var opensNews = false
    var wrappedCard: Int?
    var wrappedPlays = false
    var wrappedShares = false
    var wrappedExports = false
    var wrappedPresale = false
    var recapNotifies = false
    var usesBeachPlease = false
    var steps: [(tab: ShellTab, at: Double)] = []

    static func fromArguments(_ defaults: UserDefaults = .standard) -> ShellLaunch {
        var launch = ShellLaunch()
        launch.enabled = defaults.string(forKey: "FFShell") != "NO"
        switch defaults.string(forKey: "FFShellTab") {
        case "ticket": launch.tab = .ticket
        case "card": launch.tab = .card
        case "lineup": launch.tab = .lineup
        case "findme": launch.tab = .findMe
        case "news": launch.opensNews = true
        default: break
        }
        if defaults.object(forKey: "FFShellWrapped") != nil {
            launch.wrappedCard = defaults.integer(forKey: "FFShellWrapped")
        }
        launch.wrappedPlays = defaults.bool(forKey: "FFShellWrappedPlay")
        launch.wrappedShares = defaults.bool(forKey: "FFShellWrappedShare")
        launch.wrappedExports = defaults.bool(forKey: "FFShellWrappedExport")
        launch.wrappedPresale = defaults.bool(forKey: "FFShellWrappedPresale")
        launch.recapNotifies = defaults.bool(forKey: "FFRecapNotify")
        launch.usesBeachPlease = defaults.string(forKey: "FFShellBrand") == "beach"
        if let text = defaults.string(forKey: "FFShellSteps") {
            launch.steps = text.split(separator: ",").compactMap { part in
                let pair = part.split(separator: "@")
                guard pair.count == 2, let seconds = Double(pair[1]),
                      let tab = ShellTab.allCases.first(where: { $0.rawValue.lowercased() == pair[0].lowercased() })
                else { return nil }
                return (tab, seconds)
            }
        }
        return launch
    }

    /// Reads once, for the app's entry point.
    static var enabledAtLaunch: Bool { fromArguments().enabled }

    @MainActor
    func runSteps(_ go: @MainActor (ShellTab) -> Void) async {
        var elapsed = 0.0
        for step in steps.sorted(by: { $0.at < $1.at }) {
            try? await Task.sleep(for: .seconds(max(0, step.at - elapsed)))
            elapsed = max(elapsed, step.at)
            if Task.isCancelled { return }
            go(step.tab)
        }
    }
}
#endif
