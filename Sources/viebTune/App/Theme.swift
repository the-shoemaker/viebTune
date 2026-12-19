import SwiftUI

enum Look: String, CaseIterable, Identifiable {
    case system, dark, light
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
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
    case folder(id: String?, title: String)
    case tags(TagKind)
    case tag(TagKind, Tag)
    case artist(id: String, name: String)
    case album(id: String)
    case playlist(id: String)
    case collection(Item)
    /// Covers from a shelf or an artist page, on a page of their own.
    case covers(title: String, items: [Item], sort: SortOrder)
    case songs(title: String, items: [Item])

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
    var section: Route? = .home { didSet { if section != oldValue { path = []; search = ""; if stage { showStage(false) } } } }
    #if os(macOS)
    var path: [Route] = [] { didSet { if path != oldValue { CoverFlight.shared.pathChanged(path.count) } } }
    var finder: Finder?
    #else
    enum Place: Hashable { case home, library, search }
    var place = Place.home
    /// Counts up when the search field should get the keyboard.
    var searchCalls = 0
    var showsSettings = false
    /// Tapping the tab you're on goes back to its first page, and from there into the search field.
    func tap(_ new: Place) {
        guard new == place else { place = new; return }
        if !path.isEmpty { path = [] } else if new == .search { searchCalls += 1 }
    }
    var paths: [Place: [Route]] = [:]
    /// The cover each open page came from.
    @ObservationIgnored var zooms: [Route: UUID] = [:]
    var path: [Route] { get { paths[place] ?? [] } set { paths[place] = newValue } }
    #endif
    /// The page the path starts from.
    var sectionRoute: Route? {
        #if os(macOS)
        section
        #else
        nil
        #endif
    }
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
    /// The Jellyfin sign-in sheet.
    var addsJellyfin = false

    enum Prompt: Identifiable {
        case newPlaylist([Item]), newCollection(Item), rename(Item), delete(Item)
        /// Anything else that can't be taken back.
        case ask(Question)
        var id: String {
            switch self {
            case .newPlaylist: "new"
            case .newCollection: "newCollection"
            case .rename(let p): "rename" + p.id
            case .delete(let p): "delete" + p.id
            case .ask(let q): "ask" + q.title
            }
        }
    }

    func open(_ route: Route) {
        if stage { showStage(false) }
        if path.last != route { path.append(route) }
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
    func open(_ item: Item) { if let route = Route(item) { open(route) } }
    /// For names without a page of their own.
    func find(_ name: String) {
        #if os(iOS)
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
    static let panelMotion = Animation.spring(response: 0.55, dampingFraction: 0.86)
    /// The queue can stay open beside the big lyrics.
    func showStage(_ on: Bool) { animate { stage = on; if on, panel == .lyrics { panel = .none } } }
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
        animate { stage = !beside; if beside { panel = .lyrics } else if panel == .lyrics { panel = .none } }
    }
}
