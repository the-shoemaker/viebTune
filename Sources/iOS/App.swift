import AuthenticationServices
import AVKit
import SwiftUI

@main
struct PlayerApp: App {
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate
    @Environment(\.scenePhase) private var phase

    init() { CoverZoom.install() }

    var body: some Scene {
        WindowGroup { RootView() }
            .onChange(of: phase) { if phase == .background { Player.shared.save() }; if phase == .active { LibraryStore.shared.lookForNews() } }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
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
        var view = touch.view
        while let at = view { if at is UITextField || at is UITextView || at is UISearchBar { return false }; view = at.superview }
        return true
    }
    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

struct RootView: View {
    @AppStorage("look") private var look = Look.system
    @AppStorage("accent") private var accent = Accent.neutral
    private var store: LibraryStore { .shared }

    var body: some View {
        Group {
            if store.isOpen { Tabs() } else { WelcomeView().transition(.opacity) }
        }
        .tint(accent.color)
        .animation(.smooth(duration: 0.45), value: store.isOpen)
        .preferredColorScheme(store.isOpen ? look.scheme : .dark)
        .modifier(Prompts(active: !Navigator.shared.stage))
        .onAppear { store.start(); KeyboardCloser.shared.watch() }
    }
}

private struct Tabs: View {
    @Bindable private var nav = Navigator.shared
    @Namespace private var space

    var body: some View {
        TabView(selection: Binding(get: { nav.place }, set: { nav.tap($0) })) {
            Tab("Home", systemImage: "house", value: Navigator.Place.home) { Stack(place: .home) { HomePage().swipeableRows().toolbar { HomeButton(); SettingsButton() } } }
            Tab("Library", systemImage: "square.stack", value: Navigator.Place.library) { Stack(place: .library) { LibraryPage().toolbar { SettingsButton() } } }
            Tab(value: Navigator.Place.search, role: .search) { Stack(place: .search) { SearchTab() } }
        }
        .tabViewBottomAccessory { MiniPlayer().onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { nav.dockTop = $0 }.matchedTransitionSource(id: "player", in: space) }
        .tabBarMinimizeBehavior(.onScrollDown)
        .overlay {
            // Right above the player, wherever it is: it moves down when the tabs fold up.
            GeometryReader { geo in
                Notice().padding(.bottom, max(0, geo.frame(in: .global).maxY - (nav.dockTop ?? .infinity)) + 12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .animation(.smooth(duration: 0.3), value: nav.dockTop)
            }
        }
        .fullScreenCover(isPresented: Binding(get: { nav.stage }, set: { nav.showStage($0) })) {
            NowPlaying().navigationTransition(.zoom(sourceID: "player", in: space))
        }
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
        NavigationStack(path: Binding(get: { nav.paths[place] ?? [] }, set: { nav.paths[place] = $0 })) {
            root.navigationDestination(for: Route.self) { PageView(route: $0).toolbarTitleDisplayMode(.inline).modifier(ZoomIn(route: $0)) }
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

private struct HomeButton: ToolbarContent {
    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) { Button("Customize Home", systemImage: "slider.horizontal.3") { HomeLayout.shared.isEditing = true } }
    }
}

private struct SettingsButton: ToolbarContent {
    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) { Button("Settings", systemImage: "gearshape") { Navigator.shared.showsSettings = true } }
    }
}

// MARK: - Pages

private struct LibraryPage: View {
    @State private var passed = false
    @AppStorage("coverWidth") private var size = CoverSize.standard
    private var store: LibraryStore { .shared }
    private var nav: Navigator { .shared }

    private func row(_ title: String, _ symbol: String, _ route: Route) -> some View {
        NavigationLink(value: route) { Label { Text(title).font(.system(size: 19)) } icon: { Image(systemName: symbol).foregroundStyle(.secondary) }.padding(.vertical, 5) }
    }

    var body: some View {
        List {
            TabTitle(text: "Library", passed: $passed).listRowInsets(EdgeInsets(top: 4, leading: pageMargin, bottom: 8, trailing: pageMargin)).listRowSeparator(.hidden).listRowBackground(Color.clear)
            Section {
                row("Playlists", "music.note.list", .playlists)
                row("Artists", "music.microphone", .artists)
                row("Albums", "square.stack", .albums)
                row("Genres", "guitars", .tags(.albumGenres))
                if store.client?.tagKinds.contains(.albumMoods) == true {
                    row("Moods", "theatermasks", .tags(.albumMoods))
                    row("Styles", "paintpalette", .tags(.albumStyles))
                }
                row("Album Collections", "rectangle.stack", .albumCollections)
                row("Artist Collections", "person.2", .artistCollections)
                row("Folders", "folder", .folder(id: nil, title: "Folders"))
                row("History", "clock", .history)
                NavigationLink(value: Route.downloaded) {
                    HStack {
                        Label { Text("Downloaded").font(.system(size: 19)) } icon: { DownloadIcon(filled: false).frame(width: 21, height: 21).foregroundStyle(.secondary) }.padding(.vertical, 5)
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
        .refreshable { store.reload(); try? await Task.sleep(for: .seconds(1)) }
        .tabTitle("Library", passed: passed)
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
        // Our own title in the bar: the system's large one comes back late, or not at all, after another page.
        .navigationTitle("Search").toolbarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) }
            ToolbarItem(placement: .topBarLeading) { Text("Search").font(.largeTitle.bold()).fixedSize().accessibilityAddTraits(.isHeader) }.sharedBackgroundVisibility(.hidden)
        }
        // Always there, not only after pulling the page down.
        .searchable(text: $nav.search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Artists, albums, songs")
        .searchFocused($typing)
        .onChange(of: nav.searchCalls) { typing = true }
    }
}

private struct SettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    private var store: LibraryStore { .shared }

    var body: some View {
        NavigationStack {
            SettingsList { action in dismiss(); after(action) }
            .navigationTitle("Settings")
            .toolbarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done", systemImage: "checkmark") { dismiss() }.tint(.primary) } }
        }
    }

    /// One sheet has to be gone before the next can come.
    private func after(_ action: @escaping @MainActor () -> Void) { Task { try? await Task.sleep(for: .milliseconds(500)); action() } }
}

// MARK: - Player

private struct MiniPlayer: View {
    private var player: Player { .shared }
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 10) {
                Melting(key: player.track?.thumb, isPicture: true) { Artwork(path: player.track?.thumb, pixels: 160, shape: .rounded(6)) }.frame(width: 32, height: 32)
                Melting(key: player.track?.id) { VStack(alignment: .leading, spacing: 0) {
                    Text(player.track?.title ?? "Not Playing").font(.system(size: 14, weight: .semibold))
                    if let artist = player.track?.artistName, !artist.isEmpty, placement != .inline { Text(artist).font(.system(size: 12)).foregroundStyle(.secondary) }
                } }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
            .onTapGesture { if player.track != nil { Haptics.tap(); Navigator.shared.showStage(true) } }
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton).accessibilityHint("Opens the player")
            .itemMenu { if let track = player.track { ItemMenu(item: track, isPlaying: true) } }
            if player.isWaiting, player.fading == nil { ProgressView().frame(width: 37) }
            else { PlayButton(size: 20) }
            if placement != .inline { MixButton(forward: true, size: 17) }
        }
        .disabled(player.track == nil)
        .padding(.horizontal, 12)
        // Swiping across changes the song.
        .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { g in
            guard abs(g.translation.width) > 60, abs(g.translation.width) > abs(g.translation.height) * 2 else { return }
            Haptics.drop()
            if g.translation.width < 0 { player.next() } else { player.previous() }
        })
    }
}

private struct NowPlaying: View {
    private var showsRatings: Bool { Extras.shared.ratings }
    @AppStorage("screenStaysOn") private var staysOn = ScreenStaysOn.lyrics
    private var player: Player { .shared }
    private var nav: Navigator { .shared }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            Group { if size.width > size.height * 1.15, size.width > 600 { wide(size) } else { tall(size) } }
                .frame(width: size.width, height: size.height)
        }
        .background { ArtworkBackdrop(path: player.track?.thumb).ignoresSafeArea() }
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
            .simultaneousGesture(pullDown)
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
            if !open { Color.clear.contentShape(Rectangle()).simultaneousGesture(pullDown) }
            extras.padding(.horizontal, 28).padding(.top, open ? 12 : 0).padding(.bottom, 8)
        }
    }

    /// The system's own swipe down gives up easily when it starts on a button or a bit sideways.
    private var pullDown: some Gesture {
        DragGesture(minimumDistance: 16, coordinateSpace: .global).onEnded { drag in
            let down = drag.translation.height, side = abs(drag.translation.width)
            guard nav.stage, down > 30, down > side * 1.2, down > 120 || drag.predictedEndTranslation.height > 260 else { return }
            nav.showStage(false)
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
            .simultaneousGesture(pullDown)
            Group { if nav.panel == .queue { QueueView() } else { LyricsPanel(topInset: low ? 40 : 60, bottomInset: low ? 40 : 60, padding: 0, maxFont: low ? 28 : 40) } }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, 24).padding(.vertical, 8)
    }

    private func artwork(radius: CGFloat, small: Bool = false) -> some View {
        Melting(key: player.track?.thumb, isPicture: true) { Artwork(path: player.track?.thumb, pixels: 1200, shape: .rounded(0)) }
            .clipShape(.rect(cornerRadius: radius, style: .continuous))
            // As deep as the cover is big: the large one's shadow would drown a small one.
            .shadow(color: .black.opacity(small ? 0.18 : 0.35), radius: small ? 6 : 18, y: small ? 3 : 10)
    }

    private func title(_ size: CGFloat) -> some View {
        Melting(key: player.track?.id) { VStack(alignment: .leading, spacing: 2) {
            LinkText(player.track?.title ?? "Not Playing") { if let track = player.track { nav.open(track) } }.font(.system(size: size, weight: .bold))
            if let track = player.track {
                CreditLine(track: track)
                .font(.system(size: size > 20 ? 17 : 14)).foregroundStyle(.white.opacity(0.65))
            }
        } }
        .lineLimit(1)
    }

    private var more: some View {
        HStack(spacing: 8) {
            if nav.panel == .lyrics { LyricsMenu() }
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
            TransportButton(symbol: "quote.bubble", label: "Lyrics", size: 19, active: nav.panel == .lyrics, raised: true) { show(.lyrics) }
            Spacer()
            KaraokeButton(size: 19)
            Spacer()
            RoutePicker().frame(width: 44, height: 44)
            Spacer()
            TransportButton(symbol: "list.bullet", label: "Queue", size: 19, active: nav.panel == .queue, raised: true) { show(.queue) }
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

/// Opens pages of the demo library for screenshots, see README.
enum DevTools {
    @MainActor static func showDemo() {
        guard AppInfo.isDemo, let steps = ProcessInfo.processInfo.environment["VIEBTUNE_SHOW"] else { return }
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
                case "folders": nav.open(.folder(id: nil, title: "Folders"))
                case "library": nav.place = .library
                case "search": nav.place = .search; if parts.count > 1 { nav.search = parts[1] }
                case "album": nav.open(.album(id: parts[1]))
                case "artist": nav.open(.artist(id: parts[1], name: ""))
                case "playlist": nav.open(.playlist(id: parts[1]))
                case "history": nav.open(.history)
                case "artists": nav.open(.artists)
                case "albums": nav.open(.albums)
                case "settings": nav.showsSettings = true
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
                case "play":
                    if let tracks = try? await LibraryStore.shared.client?.tracks(ofAlbum: "200") {
                        Player.shared.play(tracks, startingAt: 0, context: "200", title: "Neon Tides")
                        if parts.count > 1, let at = Double(parts[1]) { Player.shared.seek(to: at) }
                    }
                default: break
                }
                try? await Task.sleep(for: .milliseconds(300))
            }
        }
    }
}
