import SwiftUI

enum Look: String, CaseIterable, Identifiable {
    case system, dark, light
    var id: String { rawValue }
    var title: String { switch self { case .system: say("System"); case .dark: say("Dark"); case .light: say("Light") } }
    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .dark: .dark
        case .light: .light
        }
    }
}

/// Neutral by default: colour comes from the covers. The others are there for people who want one.
enum Accent: String, CaseIterable, Identifiable {
    case neutral, red, orange, yellow, green, blue, purple, pink
    var id: String { rawValue }
    var title: String {
        switch self {
        case .neutral: say("Neutral")
        case .red: say("Red")
        case .orange: say("Orange")
        case .yellow: say("Yellow")
        case .green: say("Green")
        case .blue: say("Blue")
        case .purple: say("Purple")
        case .pink: say("Pink")
        }
    }
    var color: Color {
        switch self {
        case .neutral: .primary
        case .red: .red
        case .orange: .orange
        case .yellow: .yellow
        case .green: .green
        case .blue: .blue
        case .purple: .purple
        case .pink: .pink
        }
    }
}

enum SidePanel: String { case none, queue, lyrics }

enum Route: Hashable {
    case home, history, downloaded, artists, albums, playlists, artistCollections, albumCollections
    /// What you gave stars or a heart.
    case rated
    /// What was asked for from Lidarr.
    case requests
    case folder(id: String?, title: String)
    case tags(TagKind)
    case tag(TagKind, Tag)
    case artist(id: String, name: String)
    case album(id: String)
    case playlist(id: String)
    /// Playlists you've put together under a name.
    case playlistFolder(id: String)
    case collection(Item)
    /// Covers from a shelf or an artist page, on a page of their own.
    case covers(title: String, items: [Item], sort: SortOrder)
    case songs(title: String, items: [Item])
    /// Pinned to the sidebar. On the Mac, pressing it only plays it. On the iPad, where every entry is a tab, its album comes with it.
    case song(id: String, album: String?)

    /// A collection's page carries what was known of it when it was opened. It's the same page if that has changed since.
    func isSame(as other: Route) -> Bool {
        if case .collection(let a) = self, case .collection(let b) = other { return a.ratingKey == b.ratingKey }
        return self == other
    }

    init?(_ item: Item) {
        switch item.kind {
        case .artist: self = .artist(id: item.ratingKey, name: item.title)
        case .album: self = .album(id: item.ratingKey)
        case .playlist: self = .playlist(id: item.ratingKey)
        case .collection: self = .collection(item)
        case .track:
            guard let album = item.parentRatingKey else { return nil }
            self = .album(id: album)
        case .folder:
            let parent = URLComponents(string: item.key)?.queryItems?.first { $0.name == "parent" }?.value
            self = .folder(id: parent, title: item.title)
        case .other: return nil
        }
    }
}

/// Where you are in the window.
@MainActor @Observable
final class Navigator {
    static let shared = Navigator()
    var section: Route? = .home { didSet {
        guard section != oldValue else { return }
        #if os(macOS)
        before = oldValue
        #endif
        path = []; search = ""
        if stage { showStage(false) }
    } }
    #if os(macOS)
    /// Where you were before that.
    @ObservationIgnored private var before: Route?
    var path: [Route] = [] { didSet { if path != oldValue { CoverFlight.shared.pathChanged(path.count) } } }
    var finder: Finder?
    #else
    enum Place: Hashable {
        case home, library, search
        /// A page from the sidebar of a big window. Without one, it's a page inside the library.
        case page(Route)
        var route: Route? { if case .page(let route) = self { route } else { nil } }
    }
    var place = Place.home
    var showsSettings = false
    /// The search field has the keyboard or holds something: the gear makes room.
    var isSearching = false
    /// Tapping the tab you're on goes back to its first page, and from there into the search field.
    func tap(_ new: Place) {
        guard new == place else { place = new; return }
        if !path.isEmpty { path = [] } else if new == .search { callSearch() }
    }
    var paths: [Place: [Route]] = [:]
    /// The window got big enough for a sidebar, or too small for one: you stay on the page you're on.
    func sidebar(_ isThere: Bool, holds: (Route) -> Bool) {
        if isThere {
            guard place == .library, let first = paths[.library]?.first, holds(first) else { return }
            paths[.page(first)] = Array(paths[.library]?.dropFirst() ?? []); paths[.library] = []; place = .page(first)
        } else if let root = place.route {
            paths[.library] = [root] + (paths[place] ?? []); paths[place] = []; place = .library
        }
    }
    /// Taken out of the sidebar while it's open: you stay on the page, inside Home.
    func unpinned(_ route: Route) {
        guard place == .page(route) else { return }
        let page: Route? = if case .song(_, let album) = route { album.map { .album(id: $0) } } else { route }
        paths[.home] = [page].compactMap { $0 } + (paths[place] ?? []); paths[place] = []; place = .home
    }
    /// The cover each open page came from.
    @ObservationIgnored var zooms: [Route: UUID] = [:]
    var path: [Route] { get { paths[place] ?? [] } set { paths[place] = newValue } }
    /// Told before the system noticed that a page left, and how many were left then.
    @ObservationIgnored private var early: (place: Place, depth: Int)?
    func wentBack(in place: Place) { early = (place, paths[place]?.count ?? 0) }
    /// The page on top is certainly going and still flies back into its cover. What lies below can be used already.
    /// It stays in the path until it has arrived: taken out, the system would drop it on the spot.
    private(set) var leaving: (place: Place, route: Route)?
    /// Nothing is open here any more, even if the last page is still on its way out.
    var isDown: Bool { path.isEmpty || (path.count == 1 && leaving?.place == place && leaving?.route == path.last) }
    func leaves(_ route: Route, in place: Place) {
        leaving = (place, route)
        Task { try? await Task.sleep(for: .seconds(0.7)); hasLeft(route, in: place) }
    }
    func hasLeft(_ route: Route, in place: Place) {
        guard let gone = leaving, gone.place == place, gone.route == route else { return }
        leaving = nil
        if paths[place]?.last == route { paths[place]?.removeLast(); wentBack(in: place) }
    }
    /// When the last page was opened, and how many there were before it.
    @ObservationIgnored private var opened: (at: Double, depth: Int)?
    /// A page further in is on the screen, or still flies away. Until it's gone, the bell and the gear lie behind it.
    var showsPage = false
    /// Where the bell and the gear are, from the edges of the screen.
    var buttonsAt = EdgeInsets()
    /// The system takes back or adds pages itself. What it says late about a page long gone mustn't close the one opened since.
    func system(sets new: [Route], in place: Place) {
        let now = paths[place] ?? []
        if let early, early.place == place, now.count > early.depth, new == Array(now.prefix(early.depth)) { self.early = nil; return }
        if new.count > now.count { Haptics.tap() }
        // Opened while the last page still flies away: it takes that one's place.
        if let gone = leaving, gone.place == place, new.count > now.count, now.last == gone.route { leaving = nil; paths[place] = now.dropLast() + new.dropFirst(now.count); return }
        if new.last != leaving?.route { leaving = nil }
        paths[place] = new
    }
    /// The page has really left. The system says so about now.
    func settle() { let seen = early?.depth; Task { try? await Task.sleep(for: .seconds(0.2)); if early?.depth == seen { early = nil } } }
    #endif
    /// The page the path starts from.
    var sectionRoute: Route? {
        #if os(macOS)
        section
        #else
        nil
        #endif
    }
    /// Counts up when the search field should get the keyboard, the one for everything or the one of the page.
    private(set) var searchCalls = 0
    /// A widget wants the list of speakers. Whichever button has it takes this back and opens it.
    var asksForSpeaker = false
    private(set) var findCalls = 0
    func callSearch() { searchCalls += 1; calledAt = Date() }
    /// The page with the field may only come into being because of the call.
    @ObservationIgnored private var calledAt = Date.distantPast
    var wasJustCalled: Bool { Date() < calledAt + 1.5 }
    /// ⇧⌘F: looks through the whole library, from wherever you are.
    func searchEverything() {
        if info != nil { hideInfo() }
        if stage { showStage(false) }
        #if os(macOS)
        if columns == .detailOnly { withAnimation { columns = .all } }
        #else
        place = .search
        #endif
        callSearch()
    }
    #if os(macOS)
    /// The search of the page you see, if it has one.
    var pageFinder: Finder? {
        guard !stage, info == nil, let finder, finder.page == pageIDs.last else { return nil }
        return finder
    }
    /// Which pages are open, from the first to the one on top.
    var pageIDs: [String] {
        let first = search.trimmingCharacters(in: .whitespaces).isEmpty ? "0 \((section ?? .home).hashValue)" : "search"
        return [first] + path.enumerated().map { "\($0 + 1) \($1.hashValue)" }
    }
    /// ⌘F: on this page where that's possible, otherwise everywhere.
    func searchHere() { if pageFinder != nil { findCalls += 1 } else { searchEverything() } }
    #endif
    /// Typing shows the results, whatever was open before.
    var search = "" {
        didSet {
            guard search != oldValue, !search.isEmpty else { return }
            path = []
            if stage { showStage(false) }
        }
    }
    var panel = SidePanel.none
    /// The queue panel shows what you've heard instead.
    var queueHistory = false
    /// Cover, controls and lyrics over everything beside the sidebar.
    private(set) var stage = false
    /// Lyrics open on the stage unless you last chose the side panel.
    private var lyricsBeside = UserDefaults.standard.bool(forKey: "lyricsBeside") { didSet { if !AppInfo.isDemo { UserDefaults.standard.set(lyricsBeside, forKey: "lyricsBeside") } } }
    /// Covers as a list instead of a grid.
    var asList = UserDefaults.standard.bool(forKey: "asList") { didSet { UserDefaults.standard.set(asList, forKey: "asList") } }
    var columns = NavigationSplitViewVisibility.all
    /// Text prompts (new playlist, rename).
    var prompt: Prompt?
    /// The playlist editor, or what puts songs into one.
    var playlistSheet: PlaylistSheet?
    /// The song whose info is shown.
    var info: Item?
    func showInfo(_ track: Item) { Haptics.tap(); withAnimation(Self.panelMotion) { info = track } }
    func hideInfo() { withAnimation(.smooth(duration: 0.22)) { info = nil } }
    /// The Jellyfin sign-in sheet.
    var addsJellyfin = false

    enum Prompt: Identifiable {
        /// With these songs in it, on one of the servers if that was chosen.
        /// Or in a folder, with a name to begin with.
        case newPlaylist([Item], on: String? = nil, name: String = "", folder: String? = nil), newCollection(Item), rename(Item), delete(Item)
        /// With this playlist in it.
        case newFolder(Item?), renameFolder(PlaylistFolders.Folder)
        /// Anything else that can't be taken back.
        case ask(Question)
        var id: String {
            switch self {
            case .newPlaylist: "new"
            case .newCollection: "newCollection"
            case .newFolder: "newFolder"
            case .renameFolder(let f): "renameFolder" + f.id
            case .rename(let p): "rename" + p.id
            case .delete(let p): "delete" + p.id
            case .ask(let q): "ask" + q.title
            }
        }
    }

    func open(_ route: Route) {
        if stage { showStage(false) }
        #if os(iOS)
        #if !STORE
        trace("opens \(route.landing ?? "a page"), so far \(path.compactMap(\.landing))")
        #endif
        // Until the new page covers it, the one below still hears a second tap and would put another page on top.
        let now = CACurrentMediaTime()
        if let last = opened, last.depth < path.count, now - last.at < 0.4 { return }
        opened = (now, path.count - (leaving?.place == place ? 1 : 0))
        if let gone = leaving, gone.place == place {
            // First it has to be gone: the same page can't come and go at once.
            Haptics.tap()
            hasLeft(gone.route, in: place)
            Task { try? await Task.sleep(for: .milliseconds(30)); if path.last != route { path.append(route) } }
            return
        }
        #endif
        if path.last != route { Haptics.tap(); path.append(route) }
    }
    #if os(macOS)
    /// From the sidebar. What's open on top of the section you're already in closes, all at once.
    func choose(_ new: Route?) {
        if !search.isEmpty { search = "" }
        guard section == new else { section = new; return }
        if stage { showStage(false) }
        // One page deep, its cover flies back to where it came from.
        if path.count == 1 { back() } else if !path.isEmpty { path = [] }
    }
    #endif
    func back() {
        guard !path.isEmpty else { return }
        #if os(macOS)
        CoverFlight.shared.back(to: path.count - 1)
        #endif
        path.removeLast()
    }
    /// A page that's gone: nobody stays on it.
    func leave(_ route: Route) {
        #if os(macOS)
        if let last = before, last.isSame(as: route) { before = nil }
        if section?.isSame(as: route) == true { let last = before ?? .home; section = last; before = nil }
        if path.contains(where: route.isSame) { path.removeAll(where: route.isSame) }
        #else
        for place in paths.keys { paths[place]?.removeAll(where: route.isSame) }
        if place.route?.isSame(as: route) == true { place = .home }
        #endif
    }
    func open(_ item: Item) {
        aim(at: item)
        // Already there: only the song still has to come into sight.
        if item.kind == .track, let route = Route(item), isOnTop(route) { if stage { showStage(false) }; return }
        if let route = Route(item) { open(route) }
    }
    /// A song leads to its place in the album.
    func aim(at item: Item) { if item.kind == .track { SongAim.shared.lead(to: item) } else { SongAim.shared.forget() } }
    private func isOnTop(_ route: Route) -> Bool {
        #if os(macOS)
        search.trimmingCharacters(in: .whitespaces).isEmpty && (path.last ?? section) == route
        #else
        let first: Route? = if case .song(_, let album) = place.route { album.map { .album(id: $0) } } else { place.route }
        return (path.last ?? first) == route
        #endif
    }
    /// One that was just made. On the Mac it's chosen in the sidebar, if that has it.
    func show(playlist id: String) {
        #if os(macOS)
        if SidebarLayout.shared.rows(.playlists).contains(where: { $0.entry.route == .playlist(id: id) }) { return choose(.playlist(id: id)) }
        #endif
        open(.playlist(id: id))
    }
    /// The Requests page: in the sidebar on the Mac, under Library on iPhone.
    func openRequests() {
        #if os(macOS)
        choose(.requests)
        #else
        if SidebarLayout.shared.isThere { place = .page(.requests); paths[place] = [] } else { place = .library; paths[.library] = [.requests] }
        #endif
    }
    /// For names without a page of their own.
    func find(_ name: String) {
        #if os(iOS)
        Haptics.tap()
        place = .search
        #endif
        search = name
        if stage { showStage(false) }
    }
    func openArtist(of item: Item) {
        let id = item.kind == .track ? item.grandparentRatingKey : item.parentRatingKey
        let name = item.kind == .track ? item.grandparentTitle : item.parentTitle
        if let id { open(.artist(id: id, name: name ?? "")) }
    }

    private func animate(_ change: () -> Void) {
        withAnimation(Platform.reduceMotion ? .easeInOut(duration: 0.2) : Self.panelMotion, change)
    }
    /// How the side panels and the stage come and go.
    static let panelMotion = Animation.spring(response: 0.42, dampingFraction: 0.88)
    /// The queue can stay open beside the big lyrics.
    #if os(macOS)
    func showStage(_ on: Bool) { move(to: on) { if on, panel == .lyrics { panel = .none } } }
    /// While the big player comes or goes: what the title bar showed before. Building its buttons anew takes three pictures' time, so that waits until everything has arrived.
    private(set) var flight: (stage: Bool, panel: SidePanel)?
    @ObservationIgnored private var flights = 0
    private func move(to on: Bool, _ change: () -> Void) {
        guard on != stage, !Platform.reduceMotion else { return animate { stage = on; change() } }
        flights += 1
        let mine = flights
        var now = Transaction(animation: nil)
        now.disablesAnimations = true
        withTransaction(now) { if flight == nil { flight = (stage, panel) } }
        // The first picture takes this long to build. Without the wait, the movement would be a good part of the way along when it's finally seen.
        withAnimation(Self.panelMotion.delay(on ? 0.06 : 0.035), completionCriteria: .logicallyComplete) { stage = on; change() } completion: { [weak self] in
            guard let self, flights == mine else { return }
            withTransaction(now) { self.flight = nil }
        }
        // The cover waits for the end of this, so it has to come. A movement nobody sees may never say that it's done.
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            guard flights == mine, flight != nil else { return }
            withTransaction(now) { flight = nil }
        }
    }
    #else
    func showStage(_ on: Bool) { setStage(on, speed: 0) }
    /// The speed is that of a finger that lets go, downwards.
    func setStage(_ on: Bool, speed: CGFloat) {
        if on, !stage, panel == .lyrics { panel = .none }
        stage = on
        PlayerCard.shared.set(on, speed: speed)
    }
    /// From the wide player: straight to the lyrics or the queue.
    func openStage(with new: SidePanel) { showStage(true); panel = new }
    #endif
    #if os(iOS)
    /// Where the player above the tabs begins, on the screen.
    var dockTop: CGFloat?
    #endif
    func toggleQueue() { animate { panel = panel == .queue ? .none : .queue } }
    func toggleLyrics() {
        if stage { showStage(false) }
        else if panel == .lyrics { animate { panel = .none } }
        else if lyricsBeside { animate { panel = .lyrics } }
        else { showStage(true) }
    }
    /// Between the stage and the side panel.
    func moveLyrics(beside: Bool) {
        lyricsBeside = beside
        let change = { [self] in if beside { panel = .lyrics } else if panel == .lyrics { panel = .none } }
        #if os(macOS)
        move(to: !beside, change)
        #else
        animate { stage = !beside; change() }
        #endif
    }
}
