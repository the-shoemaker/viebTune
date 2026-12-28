import AuthenticationServices
import AVKit
import SwiftUI
import WebKit

@main
struct PlayerApp: App {
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate
    @Environment(\.scenePhase) private var phase

    init() { CoverZoom.install(); _ = AppScreens.usedBefore }

    var body: some Scene {
        WindowGroup { RootView() }
            .onChange(of: phase) { if phase == .background { Player.shared.save(); Downloads.shared.finishSaving() }; if phase == .active { LibraryStore.shared.lookForNews(); AppScreens.shared.check() } }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, willFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        Keychain.openWhileLocked()
        TextScale.update()
        Storage.tidyLater()
        return true
    }

    /// Downloads finished while the app was closed. Opening the list again collects them.
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void) {
        guard identifier == Transfers.identifier else { completionHandler(); return }
        Transfers.woken = completionHandler
        Downloads.shared.start()
        LibraryStore.shared.start()
    }
}

/// A tap anywhere outside a text field puts the keyboard away, and still does what it was meant for.
@MainActor
private final class KeyboardCloser: NSObject, UIGestureRecognizerDelegate {
    static let shared = KeyboardCloser()
    private weak var window: UIWindow?

    func watch() {
        guard window == nil, let found = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.windows.first }).first else { return }
        let tap = UITapGestureRecognizer(target: self, action: #selector(close))
        tap.cancelsTouchesInView = false
        tap.delegate = self
        found.addGestureRecognizer(tap)
        window = found
    }
    @objc private func close() { window?.endEditing(true) }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        #if !STORE
        trace("touch at \(Int(touch.location(in: nil).x)),\(Int(touch.location(in: nil).y)) on \(touch.view.map { String(describing: type(of: $0)) } ?? "nothing")")
        #endif
        Departure.shared.follow(touch)
        var view = touch.view
        while let at = view { if at is UITextField || at is UITextView || at is UISearchBar { return false }; view = at.superview }
        // A question with a text field moves when the keyboard goes, away from under the finger: its button wouldn't hear the tap.
        var place: UIResponder? = touch.view
        while let at = place { if at is UIAlertController { return false }; place = at.next }
        return true
    }
    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

struct RootView: View {
    @AppStorage("look") private var look = Look.system
    @AppStorage("accent") private var accent = Accent.neutral
    /// Pages are built anew when the text size changes. Where you are is kept by the navigator.
    @Environment(\.dynamicTypeSize) private var textSize
    private var store: LibraryStore { .shared }

    var body: some View {
        // Before the pages are built with it.
        let _ = TextScale.update()
        Group {
            if store.isOpen { Tabs().id(textSize) } else { WelcomeView().transition(.opacity) }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .tint(accent.color)
        .animation(.smooth(duration: 0.45), value: store.isOpen)
        .preferredColorScheme(store.isOpen ? look.scheme : .dark)
        .modifier(Prompts(active: !Navigator.shared.stage))
        .appScreens(.shared)
        .onAppear { store.start(); KeyboardCloser.shared.watch(); AppScreens.welcome() }
    }
}

private struct Tabs: View {
    @Bindable private var nav = Navigator.shared

    var body: some View {
        TabView(selection: Binding(get: { nav.place }, set: { nav.tap($0) })) {
            Tab("Home", systemImage: "house", value: Navigator.Place.home) { Stack(place: .home) { HomePage().swipeableRows() } }
            Tab("Library", systemImage: "square.stack", value: Navigator.Place.library) { Stack(place: .library) { LibraryPage() } }
            Tab(value: Navigator.Place.search, role: .search) { Stack(place: .search) { SearchTab() } }
        }
        .tabViewBottomAccessory { MiniPlayer().modifier(PullsUp()) }
        .tabBarMinimizeBehavior(.onScrollDown)
        .overlay {
            // Right above the player, wherever it is: it moves down when the tabs fold up.
            GeometryReader { geo in
                Notice().padding(.bottom, max(0, geo.frame(in: .global).maxY - (nav.dockTop ?? .infinity)) + 12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .animation(.smooth(duration: 0.3), value: nav.dockTop)
            }
        }
        // Above every tab, so the gear stays put from one to the next and the bell grows out of its glass.
        .overlay(alignment: .topTrailing) { TopButtons().onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { nav.buttonsTop = $0 } }
        .onChange(of: nav.place) { Haptics.tick() }
        .sheet(isPresented: $nav.showsSettings) { SettingsSheet() }
    }
}

private struct Stack<Root: View>: View {
    let place: Navigator.Place
    @ViewBuilder let root: Root
    private var nav: Navigator { .shared }
    @Namespace private var space

    var body: some View {
        NavigationStack(path: Binding(get: { nav.paths[place] ?? [] }, set: { new in
            #if !STORE
            trace("the system sets the path to \(new.count), it was \(nav.paths[place]?.count ?? 0)")
            #endif
            nav.system(sets: new, in: place)
        })) {
            root.overlay { ButtonsBehind(place: place) }.navigationDestination(for: Route.self) { route in PageView(route: route).background { TellsWhenLeft(route: route, place: place) }.toolbarTitleDisplayMode(.inline).modifier(ZoomIn(route: route)) }
        }
        .environment(\.zoomSpace, space)
        // Pages fade away slowly behind the player and the tabs. Their glass would show every hard edge.
        .scrollEdgeEffectStyle(.soft, for: .all)
        .overlay {
            Color.clear.overlay(alignment: .bottom) { LinearGradient(stops: (0...10).map { i in let x = Double(i) / 10; return .init(color: Color(uiColor: .systemBackground).opacity(x * x * (3 - 2 * x) * 0.9), location: x) }, startPoint: .top, endPoint: .bottom)
                .frame(height: 210) }
                .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

/// The system tells the path only once a page has completely flown back into its cover, a second or two after you let go.
/// Until then the gear stayed away and nothing could be opened. This tells it the moment it's certain.
private struct TellsWhenLeft: UIViewControllerRepresentable {
    let route: Route
    let place: Navigator.Place
    func makeUIViewController(context: Context) -> Watcher { let new = Watcher(); new.left = left; new.hasLeft = hasLeft; new.isTop = isTop; new.view.isUserInteractionEnabled = false; return new }
    func updateUIViewController(_ watcher: Watcher, context: Context) { watcher.left = left; watcher.hasLeft = hasLeft; watcher.isTop = isTop }
    private func hasLeft() { Navigator.shared.hasLeft(route, in: place) }
    private func isTop() -> Bool { Navigator.shared.place == place && Navigator.shared.paths[place]?.last == route }
    /// `flies`: a way in that was called off. The system carries the page back by itself, as long as nobody takes it away.
    private func left(flies: Bool) {
        let nav = Navigator.shared
        #if !STORE
        trace("we tell the path, it is \(nav.paths[place]?.count ?? 0), on top \(nav.paths[place]?.last == route)")
        #endif
        guard nav.paths[place]?.last == route else { return }
        if flies { nav.leaves(route, in: place) } else { nav.paths[place]?.removeLast(); nav.wentBack(in: place) }
    }

    final class Watcher: UIViewController {
        var left: (Bool) -> Void = { _ in }
        /// It's off the screen.
        var hasLeft: () -> Void = {}
        /// On the screen, also while it comes and goes.
        private(set) var isShown = false
        private func shows(_ on: Bool) { isShown = on; Departure.shared.countPages() }
        /// The page you're looking at, as far as the path knows.
        var isTop: () -> Bool = { false }
        private weak var known: UINavigationController?
        /// The stack it's in or just was: once a page is leaving, it no longer says.
        var stack: UINavigationController? {
            if let now = whole.parent as? UINavigationController { known = now }
            return known
        }
        /// The whole page, as the system moves it.
        var whole: UIViewController {
            var page: UIViewController = self
            while let parent = page.parent, !(parent is UINavigationController) { page = parent }
            return page
        }
        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            Departure.shared.add(self)
            shows(true)
            #if !STORE
            trace("page will show")
            #endif
        }
        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            let page = whole
            #if !STORE
            trace("page will leave: in it \(stack?.viewControllers.contains(page) == true), trip \(stack?.transitionCoordinator != nil), by finger \(stack?.transitionCoordinator?.isInteractive == true)")
            stack?.transitionCoordinator?.animate(alongsideTransition: nil) { trace("the trip is over, cancelled \($0.isCancelled)") }
            #endif
            // Still in there: another page came on top of it.
            guard let stack, !stack.viewControllers.contains(page), let trip = stack.transitionCoordinator, Navigator.shared.leaving == nil else { return }
            guard trip.isInteractive else { return tell() }
            trip.notifyWhenInteractionChanges { [weak self] in if !$0.isCancelled { self?.tell() } }
        }
        /// Still flying in, or only just there: the system doesn't always hear a swipe back yet.
        var isNew: Bool { arrived.map { CACurrentMediaTime() - $0 < 0.5 } ?? true }
        private var arrived: Double?
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            if arrived == nil { arrived = CACurrentMediaTime() }
            #if !STORE
            trace("page is there")
            #endif
        }
        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            shows(false)
            if stack?.viewControllers.contains(whole) != true { hasLeft() }
            Navigator.shared.settle()
            #if !STORE
            trace("page has left")
            #endif
        }
        /// Not in the middle of what the system is doing.
        func tell(flies: Bool = false) { DispatchQueue.main.async { [left] in left(flies) } }
    }
}

/// Sees for itself that a page is on its way out. Go back before it has quite arrived, and the system says nothing at all until it's gone, more than a second later:
/// for it, that's not a way back but a way in that was called off.
@MainActor private final class Departure: NSObject {
    static let shared = Departure()
    private let pages = NSHashTable<TellsWhenLeft.Watcher>.weakObjects()
    private weak var page: TellsWhenLeft.Watcher?
    private weak var touch: UITouch?
    private var link: CADisplayLink?
    private var until = 0.0, last = ""
    /// Where the finger came down, where it is, and how fast it goes to the right, in points a second.
    private var from = 0.0, at = 0.0, seen = 0.0, speed = 0.0
    /// Where it came down from the top, and how far it strayed up or down.
    private var top = 0.0, strayed = 0.0
    private var wasEarly = false
    /// The system has taken up the swipe itself and decides whether it was enough.
    private var wasHeard = false

    func add(_ page: TellsWhenLeft.Watcher) { pages.add(page) }
    func countPages() {
        let some = pages.allObjects.contains { $0.isShown }
        if Navigator.shared.showsPage != some { Navigator.shared.showsPage = some }
    }

    /// Every touch may be the one that leads back. Nothing is looked at without one.
    func follow(_ touch: UITouch) {
        guard let top = pages.allObjects.first(where: { $0.isTop() }) else { return }
        page = top; self.touch = touch
        from = touch.location(in: nil).x; self.top = touch.location(in: nil).y; strayed = 0; at = from; seen = touch.timestamp; speed = 0; wasEarly = top.isNew; wasHeard = false
        until = CACurrentMediaTime() + 1.5; last = ""
        guard link == nil else { return }
        link = CADisplayLink(target: self, selector: #selector(look))
        link?.add(to: .main, forMode: .common)
    }

    private func stop() { link?.invalidate(); link = nil; page = nil }

    @objc private func look() {
        guard let page, page.isTop(), let stack = page.stack else { return stop() }
        let now = CACurrentMediaTime(), isDown = touch.map { $0.phase != .ended && $0.phase != .cancelled } ?? false
        if let touch, touch.timestamp > seen {
            let x = touch.location(in: nil).x
            speed = (x - at) / (touch.timestamp - seen); at = x; seen = touch.timestamp
            strayed = max(strayed, abs(touch.location(in: nil).y - top))
        }
        if isDown { until = now + 1.5 } else if now > until { return stop() }
        let whole = page.whole, trip = stack.transitionCoordinator, isIn = stack.viewControllers.contains(whole), isWayIn = trip?.viewController(forKey: .to) === whole
        #if !STORE
        let state = "finger \(isDown) moved \(Int((at - from) / 40) * 40), in it \(isIn) of \(stack.viewControllers.count), \(trip.map { "way \(isWayIn ? "in" : "out") by finger \($0.isInteractive) called off \($0.isCancelled) \(Int($0.percentComplete * 10) * 10) %" } ?? "no trip")"
        if state != last { last = state; trace(state) }
        #endif
        if !isIn || trip.map({ !isWayIn && $0.isInteractive }) == true { wasHeard = true }
        guard !isDown else { return }
        let leaves = if let trip { isWayIn ? trip.isCancelled : !isIn && !trip.isInteractive && !trip.isCancelled }
            // Nobody to ask. A moment later it would have turned back.
            else { !isIn && now > until - 1.35 }
        // The same swipe that leads back later on. If the system missed it, it's made up for.
        // Now and then it misses one on a page that has long been there, too. Then only a clear one, from the very edge.
        let far = at - from > stack.view.bounds.width * 0.4
        let swiped = !wasHeard && isIn && (wasEarly ? from < 40 && (far || (at - from > 40 && speed > 300)) : from < 16 && far && strayed < (at - from) / 2)
        guard leaves || swiped else { return }
        #if !STORE
        trace("it's leaving: \(leaves ? "seen" : "the system missed it")")
        #endif
        page.tell(flies: leaves && isWayIn)
        stop()
    }
}

/// The bell and the gear, on one piece of glass where the bar's own buttons would be. On a page further in, that page's buttons take the place.
/// The glass and the gear are always there and keep their right edge; the others only grow and shrink beside them.
private struct TopButtons: View {
    /// The ones that lie on a tab's first page, see ButtonsBehind.
    var behind: Navigator.Place?
    private var nav: Navigator { .shared }
    private var store: LibraryStore { .shared }

    var body: some View {
        let place = behind ?? nav.place
        let shows = !(place == .search && nav.isSearching)
        let isMine = nav.showsPage || !nav.path.isEmpty ? behind != nil : behind == nil
        // While a page flies away, the ones behind it are what you see, but nothing in there can be pressed until it has landed.
        // The ones in front already take what's pressed, all but invisible.
        let takes = behind == nil && nav.isDown
        #if STORE
        let bell = false
        #else
        let bell = place == .home
        #endif
        HStack(spacing: 0) {
            ActivityBell().font(.system(size: 19)).modifier(Comes(shown: bell, width: 50))
            OfflineSign().modifier(Comes(shown: store.isOffline, width: 44))
            Button { Haptics.tap(); Navigator.shared.showsSettings = true } label: { Image(systemName: "gearshape").font(.system(size: 19)).frame(width: 44, height: 44).contentShape(Rectangle()) }
                .accessibilityLabel("Settings").accessibilityHidden(!shows || !takes)
        }
        .buttonStyle(.plain).foregroundStyle(Color.primary)
        .glassEffect(.regular.interactive(), in: .capsule)
        .geometryGroup()
        .padding(.trailing, 16)
        .animation(.spring(response: 0.36, dampingFraction: 0.88), value: bell)
        .animation(.spring(response: 0.36, dampingFraction: 0.88), value: store.isOffline)
        // Faded rather than taken away: glass that leaves can stay behind half seen.
        .opacity(shows ? 1 : 0)
        .allowsHitTesting(shows)
        .accessibilityHidden(!shows)
        .animation(.smooth(duration: 0.22), value: shows)
        // From one to the other without anybody noticing: they look the same and lie in the same place.
        .opacity(isMine ? 1 : takes ? 0.02 : 0).allowsHitTesting(takes).accessibilityHidden(!takes).animation(nil, value: isMine).animation(nil, value: takes)
        #if !STORE
        .onChange(of: isMine) { if behind == nil { trace("gear in \(isMine ? "front" : "the back")") } }
        #endif
    }
}

/// While a page is open, the bell and the gear lie on the tab's first page, behind it. So they're simply there again when the page is swiped away.
private struct ButtonsBehind: View {
    let place: Navigator.Place
    var body: some View {
        TopButtons(behind: place).padding(.top, Navigator.shared.buttonsTop)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .ignoresSafeArea()
    }
}

/// Beside the gear: takes up room only while it's needed.
private struct Comes: ViewModifier {
    let shown: Bool
    let width: CGFloat
    func body(content: Content) -> some View {
        content.fixedSize().frame(width: shown ? width : 0, alignment: .trailing).opacity(shown ? 1 : 0)
            .clipped().allowsHitTesting(shown).accessibilityHidden(!shown)
    }
}

/// Stays for as long as there's no connection, says why there's less music than usual, and what can be done about it.
private struct OfflineSign: View {
    private var store: LibraryStore { .shared }
    @State private var trying = false

    var body: some View {
        Menu {
            Section(store.offlineMode ? say("Offline Mode is on. You see what’s downloaded.") : say("Your server can’t be reached. You see what’s downloaded.")) {
                if store.offlineMode { Button("Go Online", systemImage: "wifi") { store.offlineMode = false } }
                else { Button("Try Again", systemImage: "arrow.clockwise") { Task { trying = true; await store.loadAgain(); trying = false } } }
                Button("Show Downloads", systemImage: "arrow.down.circle") { Navigator.shared.open(.downloaded) }
            }
        } label: {
            Image(systemName: store.offlineMode ? "airplane" : "wifi.slash").font(.system(size: 17)).foregroundStyle(.orange)
                .symbolEffect(.pulse, isActive: trying).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(store.offlineMode ? say("Offline Mode") : say("Offline"))
    }
}

// MARK: - Pages

private struct LibraryPage: View {
    @State private var passed = false
    @AppStorage("coverWidth") private var size = CoverSize.standard
    private var store: LibraryStore { .shared }
    private var nav: Navigator { .shared }

    private func row(_ title: String, _ symbol: String, _ route: Route) -> some View {
        NavigationLink(value: route) { Label { Text(title).font(.scaled(size: 19)) } icon: { Image(systemName: symbol).foregroundStyle(.secondary) }.padding(.vertical, 5) }
    }

    var body: some View {
        List {
            TabTitle(text: say("Library"), passed: $passed).listRowInsets(EdgeInsets(top: 4, leading: pageMargin, bottom: 8, trailing: pageMargin)).listRowSeparator(.hidden).listRowBackground(Color.clear)
            Section {
                row(say("Playlists"), "music.note.list", .playlists)
                if Rating.isOn { row(Rating.title, Rating.symbol, .rated) }
                row(say("Artists"), "music.microphone", .artists)
                row(say("Albums"), "square.stack", .albums)
                row(say("Genres"), "guitars", .tags(.albumGenres))
                if store.client?.tagKinds.contains(.albumMoods) == true {
                    row(say("Moods"), "theatermasks", .tags(.albumMoods))
                    row(say("Styles"), "paintpalette", .tags(.albumStyles))
                }
                row(say("Album Collections"), "rectangle.stack", .albumCollections)
                row(say("Artist Collections"), "person.2", .artistCollections)
                row(say("Folders"), "folder", .folder(id: nil, title: say("Folders")))
                row(say("History"), "clock", .history)
                if Lidarr.shared.isOn { row(say("Requests"), "tray.and.arrow.down", .requests) }
                NavigationLink(value: Route.downloaded) {
                    HStack {
                        Label { Text("Downloaded").font(.scaled(size: 19)) } icon: { DownloadIcon(filled: false).frame(width: 21, height: 21).foregroundStyle(.secondary) }.padding(.vertical, 5)
                        Spacer()
                        if Downloads.shared.isBusy { DownloadBadge() }
                    }
                }
            }
            .listRowBackground(Color.clear)
            if let albums = store.albums, !albums.isEmpty {
                Section {
                    // Part of the row: as the section's header it would stay stuck to the top.
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Recently Added").font(.system(size: 20, weight: .bold)).accessibilityAddTraits(.isHeader)
                        LazyVGrid(columns: size.columns, alignment: .leading, spacing: size.rowSpacing) { ForEach(SortOrder.added.sort(albums).prefix(20)) { Card(item: $0) } }
                    }
                    .listRowInsets(EdgeInsets(top: 18, leading: pageMargin, bottom: 20, trailing: pageMargin))
                }
                .listRowSeparator(.hidden).listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain).listSectionSpacing(0)
        .refreshable { await store.loadAgain() }
        .tabTitle(say("Library"), passed: passed)
    }
}

/// Results while you type; genres to browse before that.
private struct SearchTab: View {
    @Bindable private var nav = Navigator.shared
    @FocusState private var typing: Bool
    private var store: LibraryStore { .shared }

    var body: some View {
        let query = nav.search.trimmingCharacters(in: .whitespaces)
        Group {
            if !query.isEmpty { SearchPage(text: query).swipeableRows() }
            else if let client = store.client, let library = store.library {
                Loading(id: library.id) { try await client.tags(.albumGenres, library: library.id) } content: { TagsPage(kind: .albumGenres, tags: $0, client: client, library: library.id) }
            }
        }
        // The large title scrolls up into the bar, and the field below it stays at the top.
        .navigationTitle("Search").toolbarTitleDisplayMode(.large)
        // Always there, not only after pulling the page down.
        .searchable(text: $nav.search, placement: .navigationBarDrawer(displayMode: .always), prompt: say("Artists, albums, songs"))
        .searchFocused($typing)
        .onChange(of: nav.searchCalls) { typing = true }
        .onChange(of: typing || !query.isEmpty, initial: true) { _, now in nav.isSearching = now }
    }
}

private struct SettingsSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SettingsPages()
            .overlay(alignment: .bottom) { Notice().padding(.bottom, 12) }
            .appScreens(.shared)
            .onAppear { AppSettings.leave = { action in dismiss(); after(action) } }
            .onDisappear { AppSettings.nav.path = []; AppSettings.nav.text = "" }
    }

    /// One sheet has to be gone before the next can come.
    private func after(_ action: @escaping @MainActor () -> Void) { Task { try? await Task.sleep(for: .milliseconds(500)); action() } }
}

// MARK: - Player

struct MiniPlayer: View {
    /// On the big player as it lands, where it has to look the same.
    var isCopy = false
    /// The text stays beside the big one's cover while that's still bigger.
    var aside: CGFloat = 0
    private var player: Player { .shared }
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    private var isInline: Bool { isCopy ? PlayerCard.shared.isInline : placement == .inline }

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 10) {
                Melting(key: player.track?.thumb, isPicture: true) { Artwork(path: player.track?.thumb, pixels: 160, shape: .rounded(6)) }.frame(width: 32, height: 32)
                    .opacity(isCopy ? 0 : 1) // The big one's cover is on its way to this place.
                Melting(key: player.track?.id) { VStack(alignment: .leading, spacing: 0) {
                    Text(player.track?.title ?? say("Not Playing")).font(.system(size: 14, weight: .semibold))
                    if let artist = player.track?.artistName, !artist.isEmpty, !isInline { Text(artist).font(.system(size: 12)).foregroundStyle(.secondary) }
                } }
                .lineLimit(1)
                .padding(.leading, aside)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
            .onTapGesture { if player.track != nil { Haptics.tap(); Navigator.shared.showStage(true) } }
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton).accessibilityHint("Opens the player").accessibilityIdentifier("small player")
            .itemMenu { if let track = player.track { ItemMenu(item: track, isPlaying: true) } }
            if player.isWaiting, player.fading == nil { ProgressView().frame(width: 37) }
            else { PlayButton(size: 20) }
            if !isInline { MixButton(forward: true, size: 17) }
        }
        .disabled(player.track == nil)
        .padding(.horizontal, 12)
        .onChange(of: isInline, initial: true) { if !isCopy { PlayerCard.shared.isInline = isInline } }
        // Swiping across changes the song.
        .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { g in
            guard abs(g.translation.width) > 60, abs(g.translation.width) > abs(g.translation.height) * 2 else { return }
            Haptics.drop()
            if g.translation.width < 0 { player.next() } else { player.previous() }
        })
    }
}

struct NowPlaying: View {
    private var showsRatings: Bool { Extras.shared.ratings }
    @AppStorage("screenStaysOn") private var staysOn = ScreenStaysOn.lyrics
    private var player: Player { .shared }
    private var nav: Navigator { .shared }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            Group { if size.width > size.height * 1.15, size.width > 600 || size.height < 420 { wide(size) } else { tall(size) } }
                .frame(width: size.width, height: size.height)
        }
        .foregroundStyle(.white)
        .tint(.white)
        .environment(\.colorScheme, .dark)
        .overlay(alignment: .bottom) { Notice().padding(.bottom, 150) }
        .modifier(Prompts(active: true))
        .persistentSystemOverlays(nav.panel == .lyrics ? .hidden : .automatic)
        .onChange(of: staysOn == .always || (staysOn == .lyrics && nav.panel == .lyrics), initial: true) { _, on in UIApplication.shared.isIdleTimerDisabled = on }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private func show(_ panel: SidePanel) {
        Haptics.tick()
        withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) { nav.panel = nav.panel == panel ? .none : panel }
    }

    /// What goes is gone before the new comes, so no two texts lie on top of each other.
    private static let takingTurns = AnyTransition.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.28).delay(0.12)), removal: .opacity.animation(.easeOut(duration: 0.12)))

    private func tall(_ size: CGSize) -> some View {
        let open = nav.panel != .none, side = min(size.width - 48, size.height * 0.46)
        // What's left over is shared out: most above the cover, so it sits a little above the middle, and the buttons at the bottom stay with the thumb.
        let left = max(size.height - side - (showsRatings ? 290 : 258), 30)
        return VStack(spacing: 0) {
            VStack(spacing: 0) {
                Capsule().fill(.white.opacity(0.35)).frame(width: 38, height: 5).padding(.top, 6).padding(.bottom, open ? 14 : 0)
                    .accessibilityElement().accessibilityLabel("Close").accessibilityAddTraits(.isButton).accessibilityAction { nav.showStage(false) }
                if open {
                    HStack(spacing: 12) {
                        Color.clear.frame(width: 62, height: 62)
                        title(17)
                        Spacer(minLength: 0)
                        more
                    }
                    .padding(.horizontal, 24)
                    .transition(Self.takingTurns)
                } else {
                    Color.clear.frame(height: left * 0.36)
                    Color.clear.frame(width: side, height: side)
                    Color.clear.frame(height: min(left * 0.24, 44))
                    HStack(alignment: .center, spacing: 12) { title(22); Spacer(minLength: 0); more }.padding(.horizontal, 28).transition(Self.takingTurns)
                    if showsRatings, let track = player.track { Stars(item: track, size: 17).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 27).padding(.top, 8).transition(Self.takingTurns) }
                }
            }
            // One cover that moves and shrinks. Two that take turns would shine through each other on the way.
            .overlay(alignment: .topLeading) {
                artwork(radius: open ? 8 : 14, small: open)
                    .frame(width: open ? 62 : side, height: open ? 62 : side)
                    .scaleEffect(player.isPlaying || open ? 1 : 0.88)
                    .animation(.spring(response: 0.5, dampingFraction: 0.7), value: player.isPlaying)
                    .offset(x: open ? 24 : (size.width - side) / 2, y: open ? 25 : 11 + left * 0.36)
            }
            .contentShape(Rectangle())
            // The cover passes over the list, not under it.
            .zIndex(1)
            if nav.panel == .lyrics {
                LyricsPanel(topInset: 22, bottomInset: 24, padding: 24, maxFont: 34).transition(Self.takingTurns)
            } else if open {
                QueueView().padding(.top, 10).transition(Self.takingTurns)
            }
            VStack(spacing: 14) {
                Scrubber(tint: .white, stacked: true)
                // Scaled as a picture: other symbol sizes would fade over each other.
                transport(1.75).scaleEffect(open ? 0.86 : 1).padding(.vertical, open ? -4 : 0)
            }
            .padding(.horizontal, 28).padding(.top, open ? 6 : min(left * 0.14, 26))
            // The cover and title keep their place, the buttons that open something stay within reach of the thumb.
            if !open { Color.clear }
            extras.padding(.horizontal, 28).padding(.top, open ? 12 : 0).padding(.bottom, 8)
        }
    }

    /// Lyrics or the queue beside the player. A phone on its side is low: the cover moves next to the title there.
    private func wide(_ size: CGSize) -> some View {
        let low = size.height < 520
        let side = low ? min(size.height * 0.28, 104) : min(size.width * 0.36, size.height - 290)
        return HStack(spacing: low ? 28 : 36) {
            VStack(spacing: low ? 10 : 18) {
                Spacer(minLength: 0)
                if low {
                    HStack(spacing: 14) { artwork(radius: 10, small: true).frame(width: side, height: side); title(17); Spacer(minLength: 0); VStack(spacing: 10) { more } }
                } else {
                    artwork(radius: 14).frame(width: side, height: side)
                    HStack(spacing: 12) { title(20); Spacer(minLength: 0); more }
                }
                Scrubber(tint: .white, stacked: true)
                transport(low ? 1.35 : 1.6)
                extras.padding(.top, low ? 0 : 6)
                Spacer(minLength: 0)
            }
            .frame(width: size.width * 0.42)
            .contentShape(Rectangle())
            Group { if nav.panel == .queue { QueueView() } else { LyricsPanel(topInset: low ? 40 : 60, bottomInset: low ? 40 : 60, padding: 0, maxFont: low ? 28 : 40) } }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, 24).padding(.vertical, 8)
        // No handle at the top here, and a short way to pull.
        .overlay(alignment: .topLeading) {
            Button { nav.showStage(false) } label: { Image(systemName: "chevron.down").font(.system(size: 16, weight: .semibold)).frame(width: 44, height: 44).contentShape(Circle()) }
                .buttonStyle(.plain).foregroundStyle(.white.opacity(0.75)).accessibilityLabel("Close").padding(.leading, 12).padding(.top, low ? 0 : 6)
        }
    }

    private func artwork(radius: CGFloat, small: Bool = false) -> some View {
        Melting(key: player.track?.thumb, isPicture: true) { Artwork(path: player.track?.thumb, pixels: 1200, shape: .rounded(0)) }
            .clipShape(.rect(cornerRadius: radius, style: .continuous))
            // As deep as the cover is big: the large one's shadow would drown a small one.
            .shadow(color: .black.opacity(small ? 0.18 : 0.35), radius: small ? 6 : 18, y: small ? 3 : 10)
            // While the player opens or closes, its cover travels on the card.
            .opacity(PlayerCard.shared.isMoving && !Platform.reduceMotion ? 0 : 1)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("player")) } action: { PlayerCard.shared.cover = $0 }
    }

    private func title(_ size: CGFloat) -> some View {
        Melting(key: player.track?.id) { VStack(alignment: .leading, spacing: 2) {
            LinkText(player.track?.title ?? say("Not Playing")) { if let track = player.track { nav.open(track) } }.font(.system(size: size, weight: .bold))
            if let track = player.track {
                CreditLine(track: track)
                .font(.system(size: size > 20 ? 17 : 14)).foregroundStyle(.white.opacity(0.65))
            }
        } }
        .lineLimit(1)
    }

    private var more: some View {
        HStack(spacing: 8) {
            // Its place stays while the queue is open, so the title keeps its width and the year doesn't come and go.
            if nav.panel != .none {
                let lyrics = nav.panel == .lyrics
                LyricsMenu().opacity(lyrics ? 1 : 0).allowsHitTesting(lyrics).accessibilityHidden(!lyrics)
            }
            if let track = player.track {
                Menu { ItemMenu(item: track, isPlaying: true) } label: { Image(systemName: "ellipsis") }.accessibilityLabel("More")
            }
        }
        .menuIndicator(.hidden).buttonStyle(BareButton())
        // The dots themselves end where everything else does.
        .offset(x: 7)
    }

    private func transport(_ scale: CGFloat) -> some View { Transport(scale: scale, spacing: scale > 1.6 ? 18 : 16) }

    private var extras: some View {
        HStack {
            TransportButton(symbol: "quote.bubble", label: say("Lyrics"), size: 19, active: nav.panel == .lyrics, raised: true) { show(.lyrics) }
            Spacer()
            KaraokeButton(size: 19)
            Spacer()
            RoutePicker().frame(width: 44, height: 44)
            Spacer()
            TransportButton(symbol: "list.bullet", label: say("Queue"), size: 19, active: nav.panel == .queue, raised: true) { show(.queue) }
        }
        .padding(.horizontal, 14)
    }
}

/// AirPlay and Bluetooth speakers.
private struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .white
        view.activeTintColor = .white
        return view
    }
    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}

// MARK: - Sign-in

/// Plex's sign-in page inside the app. Approval arrives by asking plex.tv, the page only has to close again.
@MainActor
final class WebSignIn: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = WebSignIn()
    private var session: ASWebAuthenticationSession?

    func open(_ url: URL) {
        let new = ASWebAuthenticationSession(url: url, callbackURLScheme: "viebtune") { [weak self] _, error in
            Task { @MainActor in
                // Closed by hand, not by us.
                if self?.session != nil, (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin { LibraryStore.shared.signInPageClosed() }
                self?.session = nil
            }
        }
        new.presentationContextProvider = self
        // Without Safari's cookies: someone already signed in there never gets to the page that approves this app.
        new.prefersEphemeralWebBrowserSession = true
        session = new
        new.start()
    }

    func close() {
        let old = session
        session = nil
        old?.cancel()
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? ASPresentationAnchor()
    }
}

#if DEV
/// Opens pages of the demo library for screenshots, see README.
enum DevTools {
    @MainActor static func showDemo() {
        guard AppInfo.isDemo, let steps = AppInfo.env["VIEBTUNE_SHOW"] else { return }
        let nav = Navigator.shared
        Task {
            for step in steps.split(separator: " ").map(String.init) {
                let parts = step.components(separatedBy: ":")
                switch parts[0] {
                case "landscape":
                    try? await Task.sleep(for: .seconds(2))
                    if let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene { scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight)) }
                case "scrolled":
                    try? await Task.sleep(for: .seconds(2))
                    func all(_ v: UIView) -> [UIScrollView] { ((v as? UIScrollView).map { [$0] } ?? []) + v.subviews.flatMap(all) }
                    let window = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.keyWindow
                    if let list = window.map(all)?.filter({ $0.contentSize.height > $0.bounds.height }).last { list.setContentOffset(CGPoint(x: 0, y: list.contentOffset.y + (Double(parts.last ?? "") ?? 200)), animated: true) }
                case "folders": nav.open(.folder(id: nil, title: say("Folders")))
                case "library": nav.place = .library
                case "tabs": for place in [Navigator.Place.library, .home, .search, .home] { try? await Task.sleep(for: .seconds(1.5)); nav.tap(place) }
                case "search": nav.place = .search; if parts.count > 1 { nav.search = parts[1] }
                case "album": nav.open(.album(id: parts[1]))
                case "artist": nav.open(.artist(id: parts[1], name: ""))
                case "playlist": nav.open(.playlist(id: parts[1]))
                case "history": nav.open(.history)
                case "artists": nav.open(.artists)
                case "rated": nav.open(.rated)
                case "home": nav.place = .home
                case "offline": try? await Task.sleep(for: .seconds(1.5)); LibraryStore.shared.offlineMode = true
                case "albums": nav.open(.albums)
                case "settings":
                    if parts.count > 1 { AppSettings.nav.open(parts[1]) }
                    nav.showsSettings = true
                case "find": AppSettings.nav.text = parts[1].replacingOccurrences(of: "_", with: " ")
                case "pick": let hits = AppSettings.nav.hits, n = Int(parts.last ?? "") ?? 0; if hits.indices.contains(n) { AppSettings.nav.open(hits[n].entry) }
                case "findall": try? await Task.sleep(for: .seconds(3)); print(await AppSettings.openAll(parts.count > 1 ? parts[1] : nil))
                case "requests": nav.openRequests()
                #if !STORE
                case "gatetest": // signs in through the pretend Cloudflare of mock-lidarr.py --gate, as the sheet does
                    try? await Task.sleep(for: .seconds(2))
                    print("before", Lidarr.shared.state)
                    let root = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.keyWindow?.rootViewController
                    root?.present(UIHostingController(rootView: LidarrSignIn()), animated: true)
                    try? await Task.sleep(for: .seconds(4))
                    func all(_ v: UIView) -> [UIView] { [v] + v.subviews.flatMap(all) }
                    guard let shown = root?.presentedViewController?.view, let web = all(shown).first(where: { $0 is WKWebView }) as? WKWebView else { print("no web view"); break }
                    print("page", web.url?.absoluteString ?? "-", (try? await web.evaluateJavaScript("document.title")) as? String ?? "", web.customUserAgent ?? "")
                    print("SHOOT"); try? await Task.sleep(for: .seconds(3))
                    _ = try? await web.evaluateJavaScript("document.getElementById('go').click()")
                    try? await Task.sleep(for: .seconds(1))
                    print("SHOOT"); try? await Task.sleep(for: .seconds(3))
                    print("after", Lidarr.shared.state, "page", web.url?.absoluteString ?? "-", "shown", root?.presentedViewController != nil)
                    let found = await Lidarr.shared.find("juniper", leavingOut: ([], []))
                    print("found", found?.albums.map(\.title) ?? [], found?.artists.map(\.title) ?? [])
                #endif
                case "downloaded": nav.open(.downloaded)
                case "moods": nav.open(.tags(.albumMoods))
                case "genres": nav.open(.tags(.albumGenres))
                case "wizard": HomeLayout.shared.isEditing = true
                case "shelves":
                    for (i, look) in Shelf.Display.allCases.enumerated() where HomeLayout.shared.shelves.indices.contains(i) { HomeLayout.shared.shelves[i].display = look; HomeLayout.shared.shelves[i].limit = look.usual }
                case "customize": HomeLayout.shared.isEditing = true
                case "tap": nav.tap(nav.place)
                case "download": // an album, by its title
                    for _ in 0..<60 where LibraryStore.shared.albums == nil { try? await Task.sleep(for: .milliseconds(100)) }
                    if let album = LibraryStore.shared.albums?.first(where: { $0.title == parts[1].replacingOccurrences(of: "_", with: " ") }) { Downloads.shared.add(album); nav.open(album) }
                case "editshelf": HomeLayout.shared.edited = HomeLayout.shared.shelves[Int(parts[1]) ?? 0].id; HomeLayout.shared.isEditing = true
                case "list": nav.asList = true
                case "grid": nav.asList = false
                case "collections": nav.open(.albumCollections)
                case "collection":
                    for _ in 0..<40 where LibraryStore.shared.collections == nil { try? await Task.sleep(for: .milliseconds(100)) }
                    if let first = LibraryStore.shared.collections?.first { nav.open(.collection(first)) }
                case "player": nav.showStage(true)
                case "toqueue": try? await Task.sleep(for: .seconds(3)); for _ in 0..<4 { withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) { nav.panel = nav.panel == .queue ? .none : .queue }; try? await Task.sleep(for: .seconds(1.5)) }
                case "lyrics": nav.panel = .lyrics; nav.showStage(true); nav.panel = .lyrics
                case "queue": nav.showStage(true); nav.panel = .queue
                case "queuehistory": nav.queueHistory = true
                case "nudge": // even lists too short to scroll, by pulling them up
                    try? await Task.sleep(for: .seconds(2))
                    func all(_ v: UIView) -> [UIScrollView] { ((v as? UIScrollView).map { [$0] } ?? []) + v.subviews.flatMap(all) }
                    let window = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.keyWindow
                    for list in window.map(all) ?? [] where list.bounds.width > 300 && list.bounds.height > 200 { list.setContentOffset(CGPoint(x: 0, y: list.contentOffset.y + (Double(parts.last ?? "") ?? 100)), animated: false) }
                case "star": UserDefaults.standard.set(parts.last == "on", forKey: "lockFavorite"); Player.shared.updateLockButton()
                case "play":
                    if let tracks = try? await LibraryStore.shared.client?.tracks(ofAlbum: "200") {
                        Player.shared.play(tracks, startingAt: 0, context: "200", title: tracks.first?.parentTitle ?? "")
                        if parts.count > 1, let at = Double(parts[1]) { Player.shared.seek(to: at) }
                    }
                case "next": try? await Task.sleep(for: .seconds(1)); Player.shared.next()
                default: break
                }
                try? await Task.sleep(for: .milliseconds(300))
            }
        }
    }
}
#endif
