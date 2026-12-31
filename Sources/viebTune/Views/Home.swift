import SwiftUI

/// One shelf on the start page: what it shows, where that comes from and in which order.
struct HomeShelf: Codable, Hashable, Identifiable {
    enum Content: String, Codable, CaseIterable, Identifiable {
        case albums, artists, playlists, songs
        /// Whatever you pinned, of all kinds.
        case pins
        var id: String { rawValue }
        var title: String { switch self { case .albums: say("Albums"); case .artists: say("Artists"); case .playlists: say("Playlists"); case .songs: say("Songs"); case .pins: say("Pinned") } }
        var kind: Item.Kind { self == .albums ? .album : self == .artists ? .artist : self == .songs ? .track : .playlist }
        var orders: [SortOrder] {
            switch self {
            case .albums: [.played, .added, .plays, .rating, .year, .oldest, .title, .artist, .quality, .random]
            case .artists: [.played, .added, .plays, .rating, .title, .random]
            case .playlists: [.played, .added, .title, .random]
            case .songs: [.own, .plays, .played, .added, .rating, .title, .random]
            case .pins: [.own]
            }
        }
        var displays: [Shelf.Display] { self == .pins ? [.cards, .row, .grid] : Shelf.Display.allCases.filter { $0 != .feature || self == .songs } }
    }
    enum Origin: Codable, Hashable {
        case everything, genre(String), collection(id: String, title: String)
        case album(id: String, title: String), artist(id: String, title: String), playlist(id: String, title: String)
        var title: String? {
            switch self {
            case .everything: nil
            case .genre(let name): name
            case .collection(_, let title), .album(_, let title), .artist(_, let title), .playlist(_, let title): title
            }
        }
        /// The one thing it stands for.
        @MainActor var item: Item? {
            let store = LibraryStore.shared
            switch self {
            case .album(let id, _): return store.albums?.first { $0.ratingKey == id }
            case .artist(let id, _): return store.artists?.first { $0.ratingKey == id }
            case .playlist(let id, _): return store.playlists?.first { $0.ratingKey == id }
            default: return nil
            }
        }
    }

    var id = UUID()
    var content = Content.albums
    var origin = Origin.everything
    var order = SortOrder.added
    /// Empty: named after what it shows.
    var name = ""
    var display = Shelf.Display.row
    var limit = Shelf.Display.row.usual
    static let limits = [4, 6, 8, 10, 12, 16, 24, 50]

    /// The standard shelf with playlists has always been saved with its English name.
    var title: String { name.isEmpty ? automaticTitle : name == "Playlists" ? say("Playlists") : name }
    private var orderName: String {
        switch order {
        case .added: say("Recently Added")
        case .played: say("Recently Played")
        case .plays: say("Most Played")
        case .rating: say("Top Rated")
        case .year: say("New Releases")
        case .oldest: say("Oldest")
        case .quality: say("Best Quality")
        case .random: say("Random")
        case .title, .artist, .own, .album, .length: ""
        }
    }
    /// What the list of shelves tells about it.
    var summary: String { [origin.title == nil ? "" : orderName, display.title, say("up to \(limit)")].filter { !$0.isEmpty }.joined(separator: " • ") }
    var automaticTitle: String {
        // Short: a shelf from a collection, genre or album goes by its name.
        if let title = origin.title { return title }
        // "Recently Added" alone has always meant albums.
        let what = content == .albums && !orderName.isEmpty && order != .random ? "" : content.title
        if content == .pins { return content.title }
        guard !orderName.isEmpty, !what.isEmpty else { return orderName + what }
        // "Most Played Artists". Other languages put it another way.
        return String(localized: "shelf title", defaultValue: "\(orderName) \(what)")
    }

    /// A fresh one that looks like the one you set up last.
    static func like(_ last: HomeShelf?) -> HomeShelf {
        guard let last else { return HomeShelf() }
        return HomeShelf(content: last.content, order: last.order, display: last.display, limit: last.limit)
    }

    static let pins = HomeShelf(content: .pins, order: .own, display: .cards, limit: 24)
    static let standard = [HomeShelf(order: .played), HomeShelf(order: .added), HomeShelf(content: .playlists, order: .played, name: "Playlists"), HomeShelf(order: .rating)]

    /// What has to be asked for before this shelf can be filled, and what it's kept under.
    var needs: String? {
        switch origin {
        case .collection(let id, _): id
        case .album(let id, _), .artist(let id, _), .playlist(let id, _): content == .songs ? "songs " + id : nil
        case .everything, .genre: content == .songs ? "songs" : nil
        }
    }
    func load(_ client: any MusicClient, library: String) async throws -> [Item] {
        switch origin {
        case .collection(let id, _): return try await client.collectionItems(id)
        case .album(let id, _): return try await client.tracks(ofAlbum: id)
        case .artist(let id, _): return try await client.tracks(ofArtist: id, library: library)
        case .playlist(let id, _): return try await client.tracks(ofPlaylist: id)
        case .everything, .genre: return try await client.lastPlayed(library)
        }
    }

    @MainActor private func songs(_ loaded: [String: [Item]]) -> [Item]? {
        let store = LibraryStore.shared
        // All songs are known once the search is ready; until then, the last ones played.
        let every = SongIndex.shared.songs
        var found: [Item]
        switch origin {
        case .album, .artist, .playlist:
            guard let these = needs.flatMap({ loaded[$0] }) else { return nil }
            found = these
        case .everything:
            guard let these = every ?? loaded["songs"] else { return nil }
            found = these
        case .genre, .collection:
            var from = self
            from.content = .albums; from.order = .title
            guard let albums = from.items(collections: loaded), let these = every ?? loaded["songs"] else { return nil }
            let keys = Set(albums.map(\.ratingKey))
            found = these.filter { $0.parentRatingKey.map(keys.contains) ?? false }
        }
        switch order {
        case .played: found = found.filter { $0.lastViewedAt != nil }
        case .plays: found = found.filter { ($0.plays ?? 0) > 0 }
        case .rating: found = found.filter { store.stars($0) >= 4 }
        default: break
        }
        return order.sort(found)
    }

    /// Nil while something is still loading.
    @MainActor func items(collections: [String: [Item]]) -> [Item]? {
        if content == .songs { return songs(collections) }
        if content == .pins { return SidebarLayout.shared.pinned }
        let store = LibraryStore.shared
        guard let all = content == .albums ? store.albums : content == .artists ? store.artists : store.playlists else { return nil }
        var found = all
        switch origin {
        case .everything, .album, .playlist: break
        case .artist(let id, _): found = found.filter { $0.parentRatingKey == id }
        case .genre(let name): found = found.filter { $0.genre == name }
        case .collection(let id, _):
            guard let inside = collections[id] else { return nil }
            // Albums of a collection of artists are all their albums, and the other way round.
            let same = Set(inside.filter { $0.kind == content.kind }.map(\.ratingKey))
            let artists = Set(inside.filter { $0.kind == .artist }.map(\.ratingKey)), makers = Set(inside.compactMap { $0.kind == .album ? $0.parentRatingKey : nil })
            found = found.filter { same.contains($0.ratingKey) || (content == .albums ? $0.parentRatingKey.map(artists.contains) ?? false : makers.contains($0.ratingKey)) }
        }
        switch order {
        case .played: if content != .playlists { found = found.filter { $0.lastViewedAt != nil } }
        case .plays: found = found.filter { ($0.plays ?? 0) > 0 }
        case .rating: found = found.filter { store.stars($0) >= 4 }
        default: break
        }
        return order.sort(found)
    }
}

extension HomeShelf {
    /// Shelves saved by older versions lack some of this.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? id
        content = try c.decodeIfPresent(Content.self, forKey: .content) ?? content
        origin = try c.decodeIfPresent(Origin.self, forKey: .origin) ?? origin
        order = try c.decodeIfPresent(SortOrder.self, forKey: .order) ?? order
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? name
        display = try c.decodeIfPresent(Shelf.Display.self, forKey: .display) ?? display
        limit = try c.decodeIfPresent(Int.self, forKey: .limit) ?? limit
    }
}

@MainActor @Observable
final class HomeLayout {
    static let shared = HomeLayout()
    private var all: [HomeShelf] { didSet { if let data = try? JSONEncoder().encode(all) { UserDefaults.standard.set(data, forKey: "homeShelves") } } }
    /// Those by rating keep their place while ratings are switched off, but nobody sees them.
    var shelves: [HomeShelf] {
        get { Rating.isOn ? all : all.filter { $0.order != .rating } }
        set {
            var new = newValue
            if !Rating.isOn { for (i, shelf) in all.enumerated() where shelf.order == .rating { new.insert(shelf, at: min(i, new.count)) } }
            all = new
        }
    }
    var isStandard: Bool { all == HomeShelf.standard }
    /// For an export, and from an import.
    var everything: [HomeShelf] { all }
    func replaceAll(_ shelves: [HomeShelf]) { withAnimation(.smooth(duration: 0.3)) { all = shelves } }
    /// For the sync: all but the pins, which are a shelf only where there's no sidebar. Nil: as it is by itself.
    var shared: [HomeShelf]? {
        get {
            func plain(_ shelves: [HomeShelf]) -> [HomeShelf] { shelves.map { var one = $0; one.id = Self.nobody; return one } }
            let mine = all.filter { $0.content != .pins }
            return plain(mine) == plain(HomeShelf.standard) ? nil : mine
        }
        set {
            var new = newValue ?? HomeShelf.standard
            for (i, shelf) in all.enumerated() where shelf.content == .pins { new.insert(shelf, at: min(i, new.count)) }
            if new != all { replaceAll(new) }
        }
    }
    private static let nobody = UUID()
    func reset() { all = HomeShelf.standard }
    /// Something was pinned where there's no sidebar: it needs a shelf to stand on, right at the top.
    func showPins() { if !all.contains(where: { $0.content == .pins }) { all.insert(.pins, at: 0) } }
    var isEditing = false
    /// The same editor, over the settings.
    var editsFromSettings = false
    /// Opens the editor right at this shelf.
    var edited: UUID?
    /// What a new shelf starts with.
    var latest: HomeShelf? { didSet { UserDefaults.standard.set(latest.flatMap { try? JSONEncoder().encode($0) }, forKey: "latestShelf") } }

    func move(_ id: UUID, by steps: Int) {
        guard let i = shelves.firstIndex(where: { $0.id == id }), shelves.indices.contains(i + steps) else { return }
        shelves.swapAt(i, i + steps)
    }
    private init() {
        all = UserDefaults.standard.data(forKey: "homeShelves").flatMap { try? JSONDecoder().decode([HomeShelf].self, from: $0) } ?? HomeShelf.standard
        latest = UserDefaults.standard.data(forKey: "latestShelf").flatMap { try? JSONDecoder().decode(HomeShelf.self, from: $0) }
    }
}

struct HomePage: View {
    @Bindable private var layout = HomeLayout.shared
    private var store: LibraryStore { .shared }
    private struct Filled: Identifiable { let shelf: HomeShelf; let items: [Item]; var id: UUID { shelf.id } }
    @State private var filled: [Filled]?
    @State private var passed = false
    /// Nothing is known yet, not even from last time.
    @State private var waited = false
    @State private var collections: [String: [Item]] = [:]

    /// How the page looked last time, so coming back to it changes nothing.
    @MainActor private static var last: (server: String, filled: [Filled], collections: [String: [Item]])?
    @State private var settled = false

    init() {
        guard let last = Self.last, last.server == LibraryStore.shared.client?.serverID else { return }
        _filled = State(initialValue: last.filled); _collections = State(initialValue: last.collections)
    }

    private struct Needs: Equatable { var shelves: [HomeShelf]; var pins: [Item]; var albums, artists, playlists: [Item]?; var revision: Int }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                #if os(macOS)
                PageHeading(say("Home"))
                .padding(.horizontal, pageMargin)
                // Closer to its shelves than they are to each other.
                .padding(.bottom, -14)
                #else
                TabTitle(text: say("Home"), passed: $passed).padding(.horizontal, pageMargin).padding(.bottom, -20)
                #endif
                ZStack(alignment: .top) {
                if let filled {
                    VStack(alignment: .leading, spacing: 30) {
                    ForEach(filled) { one in
                        Shelf(title: one.shelf.title, items: Array(one.items.prefix(one.shelf.limit)), all: Array(one.items.prefix(400)), sort: one.shelf.order, display: one.shelf.display, source: one.shelf.content == .songs ? one.shelf.origin.item : nil, isPins: one.shelf.content == .pins)
                            .environment(\.shelfMenu, AnyView(menu(one.shelf)))
                    }
                    if !filled.isEmpty {
                        // At the end, out of the way: it's needed now and then, not every time the page opens.
                        // Liquid glass, as in GlassFin.
                        Button { layout.isEditing = true } label: { Label("Customize Home…", systemImage: "slider.horizontal.3") }
                            .buttonStyle(QuietButton(small: true))
                            .help("Choose which shelves Home shows, their order and look")
                            .frame(maxWidth: .infinity).padding(.top, 6)
                    }
                    if filled.isEmpty {
                        // In the middle of what's left below the title.
                        EmptyHome().frame(maxWidth: .infinity)
                            .containerRelativeFrame(.vertical) { height, _ in max(height * 0.72, 360) }
                    }
                    }
                    .transition(.opacity)
                } else {
                    WaitingShelves(shelves: layout.shelves).transition(.opacity)
                }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            #if os(macOS)
            .padding(.top, pageTopRoom)
            #else
            .padding(.top, 4)
            #endif
            // Clear of the fade under the play bar (and the tabs on iPhone) once it's scrolled to the end, so the last thing on the page is fully there.
            #if os(macOS)
            .padding(.bottom, 46).pageEnd().holdsPlace()
            #else
            .padding(.bottom, 64).pageEnd().holdsPlace()
            #endif
        }
        .background(alignment: .top) { CoverWash(paths: colors, strength: 1.2) }
        #if os(iOS)
        .tabTitle(say("Home"), passed: passed)
        #endif
        .sheet(isPresented: $layout.isEditing) { HomeEditor() }
        .onChange(of: Needs(shelves: layout.shelves, pins: SidebarLayout.shared.pinned, albums: store.albums, artists: store.artists, playlists: store.playlists, revision: store.ratings.hashValue ^ SongIndex.shared.revision ^ (store.problem == nil ? 0 : 1)), initial: true) { fill() }
        .task(id: [layout.shelves.compactMap(\.needs).joined(separator: ","), "\(store.playlistRevision)", store.client?.serverID ?? ""]) {
            guard let client = store.client, let library = store.library?.id else { return }
            var done = Set<String>()
            for shelf in layout.shelves {
                guard let id = shelf.needs, done.insert(id).inserted else { continue }
                // What we knew last time first.
                if collections[id] == nil, let kept = try? await AnswerCache.$only.withValue(true, operation: { try await shelf.load(client, library: library) }) { collections[id] = kept; fill() }
                if let items = try? await shelf.load(client, library: library) { collections[id] = items } else if collections[id] == nil { collections[id] = [] }
                fill()
            }
        }
    }

    /// The first covers on the page give it its colours.
    private var colors: [String] {
        var covers: [String] = []
        for item in (filled ?? []).flatMap({ $0.items.prefix(6) }) { if let thumb = item.thumb, !covers.contains(thumb) { covers.append(thumb) }; if covers.count == 3 { break } }
        return covers
    }

    /// On the heading of each shelf.
    @ViewBuilder private func menu(_ shelf: HomeShelf) -> some View {
        Button("Move Up", systemImage: "arrow.up") { Haptics.drop(); layout.move(shelf.id, by: -1) }.disabled(layout.shelves.first?.id == shelf.id)
        Button("Move Down", systemImage: "arrow.down") { Haptics.drop(); layout.move(shelf.id, by: 1) }.disabled(layout.shelves.last?.id == shelf.id)
        Picker("Show As", systemImage: shelf.display.symbol, selection: Binding(get: { shelf.display }, set: { new in
            guard let i = layout.shelves.firstIndex(where: { $0.id == shelf.id }) else { return }
            layout.shelves[i].display = new; layout.shelves[i].limit = new.usual; layout.latest = layout.shelves[i]
        })) { ForEach(shelf.content.displays) { Label($0.title, systemImage: $0.symbol).tag($0) } }.pickerStyle(.menu)
        if shelf.content == .pins { Button("Edit Pins…", systemImage: "pin") { Navigator.shared.playlistSheet = .pins } }
        Button("Edit Shelf…", systemImage: "slider.horizontal.3") { layout.edited = shelf.id; layout.isEditing = true }
        Divider()
        Button(role: .destructive) { Navigator.shared.prompt = .ask(shelf.deletion { layout.shelves.removeAll { $0.id == shelf.id } }) } label: { TrashLabel("Delete Shelf…") }
    }

    private func fill() {
        guard store.albums != nil else { filled = store.problem == nil ? nil : []; waited = true; return }
        var new = layout.shelves.compactMap { shelf in shelf.items(collections: collections).flatMap { $0.isEmpty ? nil : Filled(shelf: shelf, items: $0) } }
        // For pictures of the empty page.
        if AppInfo.isDemo, AppInfo.env["VIEBTUNE_SHOW"]?.contains("emptyhome") == true { new = [] }
        if let server = store.client?.serverID { Self.last = (server, new, collections) }
        defer { settled = true }
        if !settled, !waited { filled = new } else { withAnimation(.smooth(duration: 0.3)) { filled = new } }
    }
}

/// Home with nothing on it, and why: no connection, an empty library, or shelves that find nothing.
private struct EmptyHome: View {
    private var store: LibraryStore { .shared }
    @State private var trying = false

    private enum Why { case offline, offlineMode, failed, emptyLibrary, emptyShelves }
    private var why: Why {
        if store.offlineMode { return .offlineMode }
        if store.isOffline { return .offline }
        if store.problem != nil { return .failed }
        return store.albums?.isEmpty == true ? .emptyLibrary : .emptyShelves
    }

    var body: some View {
        let why = why
        VStack(spacing: 0) {
            Image(systemName: symbol(why))
                .font(.scaled(size: 30, weight: .medium))
                .foregroundStyle(.secondary)
                .symbolEffect(.pulse, isActive: trying)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 76, height: 76)
                .glassEffect(.regular, in: .circle)
                .padding(.bottom, 20)
            Text(title(why)).font(.title3.weight(.semibold))
                .padding(.bottom, 6)
            Text(detail(why)).font(.callout).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).frame(maxWidth: 340)
                .padding(.bottom, 22)
            action(why)
        }
        .animation(.smooth(duration: 0.3), value: why)
        .transition(.opacity)
    }

    private func symbol(_ why: Why) -> String {
        switch why {
        case .offline, .failed: "wifi.exclamationmark"
        case .offlineMode: "airplane"
        case .emptyLibrary: "music.note.house"
        case .emptyShelves: "square.stack"
        }
    }
    private func title(_ why: Why) -> String {
        switch why {
        case .offline: say("Your Server Can’t Be Reached")
        case .offlineMode: say("You’re Offline")
        case .failed: say("Your Music Didn’t Load")
        case .emptyLibrary: say("Your Library Is Empty")
        case .emptyShelves: say("Nothing on Your Shelves")
        }
    }
    private func detail(_ why: Why) -> String {
        switch why {
        case .offline, .offlineMode: Downloads.shared.tracks.isEmpty ? say("Without a connection, Home shows only downloaded music, and nothing is downloaded yet.") : say("Without a connection, Home shows only downloaded music, and none of it is on your shelves.")
        case .failed: store.problem ?? ""
        case .emptyLibrary: say("Once there’s music in your library, it shows up here.")
        case .emptyShelves: say("Your shelves found nothing to show. Choose others, or go back to the standard ones.")
        }
    }

    @ViewBuilder private func action(_ why: Why) -> some View {
        switch why {
        case .offline:
            Button {
                Task { trying = true; await store.reconnect(); trying = false }
            } label: { Label(trying ? "Trying…" : "Try Again", systemImage: "arrow.clockwise") }
                .buttonStyle(QuietButton()).disabled(trying)
        case .offlineMode:
            Button { store.offlineMode = false } label: { Label("Go Online", systemImage: "wifi") }.buttonStyle(QuietButton())
        case .failed:
            Button { store.reload() } label: { Label("Try Again", systemImage: "arrow.clockwise") }.buttonStyle(QuietButton())
        case .emptyLibrary:
            EmptyView()
        case .emptyShelves:
            Button { HomeLayout.shared.isEditing = true } label: { Label("Customize Home…", systemImage: "slider.horizontal.3") }.buttonStyle(QuietButton())
        }
    }
}

/// The shelves before their music is there: the headings and empty covers, so nothing jumps when it comes.
private struct WaitingShelves: View {
    let shelves: [HomeShelf]
    @AppStorage("coverWidth") private var size = CoverSize.standard
    @State private var visible = false
    @State private var slow = false

    var body: some View {
        VStack(alignment: .leading, spacing: 30) {
            ForEach(shelves.prefix(4)) { shelf in
                VStack(alignment: .leading, spacing: 12) {
                    SectionLink(shelf.title) {}.padding(.horizontal, pageMargin)
                    if shelf.display == .row || shelf.display == .grid { covers } else { rows }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .overlay(alignment: .top) {
            if slow {
                HStack(spacing: 10) { ProgressView().controlSize(.small); Text("Connecting to your server…") }
                    .font(.callout).padding(.horizontal, 18).frame(height: 44).glassEffect(.regular, in: .capsule).padding(.top, 110).transition(.opacity)
            }
        }
        .opacity(visible ? 1 : 0)
        // Mostly it's only a blink: then better nothing than something that flashes.
        .task {
            try? await Task.sleep(for: .milliseconds(250))
            withAnimation(.easeOut(duration: 0.3)) { visible = true }
            try? await Task.sleep(for: .seconds(4))
            withAnimation(.smooth) { slow = true }
        }
    }

    private var covers: some View {
        HStack(alignment: .top, spacing: 18) {
            ForEach(0..<10, id: \.self) { i in
                VStack(alignment: .leading, spacing: 7) {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).frame(width: size.shelf, height: size.shelf)
                    Capsule().frame(width: size.shelf * (i % 2 == 0 ? 0.7 : 0.55), height: 9).padding(.top, 2)
                    Capsule().frame(width: size.shelf * (i % 3 == 0 ? 0.35 : 0.45), height: 8)
                }
            }
        }
        .foregroundStyle(.quaternary.opacity(0.5))
        .padding(.horizontal, pageMargin).padding(.bottom, 12)
        .fixedSize()
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .clipped()
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(0..<4, id: \.self) { i in
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: 6, style: .continuous).frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 7) { Capsule().frame(width: i % 2 == 0 ? 150 : 110, height: 9); Capsule().frame(width: 80, height: 8) }
                }
            }
        }
        .foregroundStyle(.quaternary.opacity(0.5))
        .padding(.horizontal, pageMargin)
    }
}

// MARK: - Choosing the shelves

extension HomeShelf {
    @MainActor func deletion(_ run: @escaping @MainActor () -> Void) -> Question {
        Question(title: say("Delete the shelf “\(title)”?"), message: say("Only the shelf goes. Your music stays."), verb: say("Delete")) { Haptics.drop(); run() }
    }
}
extension Question {
    @MainActor static var standardShelves: Question {
        Question(title: say("Go back to the standard shelves?"), message: say("Your own shelves are removed from Home."), verb: say("Back to Standard")) { withAnimation { HomeLayout.shared.reset() } }
    }
}

struct HomeEditor: View {
    @Bindable private var layout = HomeLayout.shared
    @Environment(\.dismiss) private var dismiss
    private enum Step: Hashable { case edit(UUID), origin(UUID) }
    /// Right at the shelf that was asked for. Going there only once the list is on the screen, it would slide away in the middle of opening.
    @State private var path: [Step] = HomeLayout.shared.edited.map { [.edit($0)] } ?? []
    @State private var draft = HomeShelf()
    @State private var choosing = false

    var body: some View {
        DialogStack(path: $path, title: title, confirm: { _ in (say("Done"), { dismiss() }) }) { step in
            switch step {
            case nil: list.partLands().environmentObject(AppSettings.nav)
            case .edit(let id):
                ShelfEditor(shelf: shelf(id), chooseOrigin: { path.append(.origin(id)) }) { path = []; remove(id) }
                    .partLands().environmentObject(AppSettings.nav)
            case .origin(let id):
                let one = shelf(id)
                OriginForm(content: one.wrappedValue.content, chosen: one.wrappedValue.origin) { one.wrappedValue.come(from: $0); path = [.edit(id)] }
            }
        } extra: { step in
            if step == nil {
                Button("Add Shelf…", systemImage: "plus", action: new).buttonStyle(QuietButton()).spot("Add Shelf…")
                AskButton(say("Back to Standard…"), .standardShelves).buttonStyle(QuietButton()).disabled(layout.isStandard).spot("home/Back to Standard…")
            }
        }
        // On top, where you see it. From there it can be moved.
        .sheet(isPresented: $choosing) { ShelfWizard(shelf: draft) { new in withAnimation(.smooth(duration: 0.35)) { layout.shelves.insert(new, at: 0) }; layout.latest = new; Haptics.drop() } }
        #if os(macOS)
        .frame(width: 500, height: 580)
        #endif
        .onAppear { layout.edited = nil }
    }

    private func title(_ step: Step?) -> String {
        switch step {
        case nil: say("Customize Home")
        case .edit(let id): shelf(id).wrappedValue.title
        case .origin: say("From")
        }
    }

    private func shelf(_ id: UUID) -> Binding<HomeShelf> {
        Binding(get: { layout.shelves.first { $0.id == id } ?? HomeShelf() }, set: { new in
            if let i = layout.shelves.firstIndex(where: { $0.id == id }) { layout.shelves[i] = new; layout.latest = new }
        })
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if !layout.shelves.isEmpty {
                    ReorderList(entries: layout.shelves, rowHeight: Self.rowHeight) { from, to in
                        layout.shelves.insert(layout.shelves.remove(at: from), at: to)
                    } row: { row($0).spot("shelf/" + $0.id.uuidString) }
                    .background(.primary.opacity(0.06), in: .rect(cornerRadius: 18, style: .continuous))
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 10)
        }
        #if os(iOS)
        // Within reach of the thumb; a long list blurs away behind it.
        .scrollEdgeEffectStyle(.soft, for: .bottom)
        .safeAreaBar(edge: .bottom, spacing: 0) {
            VStack(spacing: 4) {
                Button(action: new) { Label("Add Shelf…", systemImage: "plus").frame(maxWidth: .infinity).padding(.vertical, 5) }.buttonStyle(.glass).controlSize(.large).fontWeight(.semibold).spot("Add Shelf…")
                AskButton(say("Back to Standard…"), .standardShelves).buttonStyle(.plain).font(.scaled(size: 15)).foregroundStyle(.secondary).padding(8).disabled(layout.isStandard).spot("home/Back to Standard…")
            }
            .padding(.horizontal, 20).padding(.top, 10)
        }
        #endif
    }

    #if os(macOS)
    private static let rowHeight: CGFloat = 50
    #else
    private static var rowHeight: CGFloat { 62 * TextScale.now }
    #endif

    private func row(_ shelf: HomeShelf) -> some View {
        Button { path = [.edit(shelf.id)] } label: {
            HStack(spacing: 12) {
                Image(systemName: shelf.content.symbol).foregroundStyle(.secondary).frame(width: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(shelf.title).foregroundStyle(.primary)
                    Text(shelf.summary).font(.scaled(size: rowFont - 2)).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.scaled(size: 11, weight: .semibold)).foregroundStyle(.tertiary)
            }
            .padding(.leading, 14).frame(maxHeight: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func new() { draft = HomeShelf.like(layout.latest ?? layout.shelves.last); choosing = true }
    private func remove(_ id: UUID) { withAnimation(.smooth(duration: 0.3)) { layout.shelves.removeAll { $0.id == id } } }
}

extension HomeShelf.Content {
    var symbol: String { self == .albums ? "square.stack" : self == .artists ? "music.microphone" : self == .songs ? "music.note" : self == .pins ? "pin" : "music.note.list" }
}

/// Three short questions, then "Add" and you're back at the list.
private struct ShelfWizard: View {
    @State var shelf: HomeShelf
    let add: (HomeShelf) -> Void
    @Environment(\.dismiss) private var dismiss
    private enum Step: Hashable { case origin, look }
    @State private var path: [Step] = []

    var body: some View {
        DialogStack(path: $path, title: { $0 == nil ? say("New Shelf") : $0 == .origin ? shelf.content.title : say("Look and Order") }, cancel: { dismiss() },
                    confirm: { $0 == .look ? (say("Add"), { add(shelf); dismiss() }) : nil }) { step in
            switch step {
            case nil:
                Form {
                    Section {
                        ForEach(HomeShelf.Content.allCases) { content in
                            choice(content.title, content.symbol, isOn: shelf.content == content) {
                                if shelf.content != content { shelf.turn(into: content) }
                                path = [content == .playlists || content == .pins ? .look : .origin]
                            }
                        }
                    } header: { Text("What should it show?") }
                }
                .formStyle(.grouped)
            case .origin: OriginForm(content: shelf.content, chosen: shelf.origin, pick: pick)
            case .look: Form { ShelfLook(shelf: $shelf) }.formStyle(.grouped)
            }
        }
        #if os(macOS)
        .frame(width: 500, height: 580)
        #endif
    }

    private func pick(_ origin: HomeShelf.Origin) { shelf.come(from: origin); path = [.origin, .look] }

    private func choice(_ title: String, _ symbol: String, isOn: Bool, _ action: @escaping () -> Void) -> some View { ChoiceRow(title: title, symbol: symbol, isOn: isOn && !path.isEmpty, action: action) }
}

private struct ChoiceRow: View {
    let title: String, symbol: String, isOn: Bool
    let action: () -> Void
    var body: some View {
        Button { Haptics.tick(); action() } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 26)
                Text(title).foregroundStyle(.primary).lineLimit(1)
                Spacer(minLength: 0)
                if isOn { Image(systemName: "checkmark").font(.scaled(size: 12, weight: .semibold)) }
                Image(systemName: "chevron.right").font(.scaled(size: 11, weight: .semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

extension HomeShelf {
    /// Something else, keeping what still makes sense.
    mutating func turn(into new: Content) {
        let wasPins = content == .pins
        content = new
        if new == .pins { origin = .everything; order = .own; display = .cards; limit = 24; return }
        if wasPins { order = .played; display = .row; limit = Shelf.Display.row.usual }
        switch origin {
        case .everything: break
        case .genre, .collection, .artist: if new == .playlists || (new == .artists && { if case .artist = origin { true } else { false } }()) { origin = .everything }
        case .album, .playlist: if new != .songs { origin = .everything }
        }
        if !new.orders.contains(order) || (order == .own && origin == .everything) { order = new == .songs ? .plays : .played }
        if !new.displays.contains(display) { display = .row; limit = Shelf.Display.row.usual }
    }
    mutating func come(from new: Origin) {
        origin = new
        // A collection is meant as a whole, not only what you've played of it.
        if case .collection = new, content != .songs, order == .played || order == .plays { order = .added }
        guard content == .songs else { return }
        switch new {
        // One album or playlist: the way it is, with its cover.
        case .album, .playlist: order = .own; display = .feature; limit = Shelf.Display.feature.usual
        case .artist: order = .plays; display = .feature; limit = Shelf.Display.feature.usual
        default: if order == .own { order = .plays }
        }
    }
}

/// "From where?", the same for new shelves and for changing one.
private struct OriginForm: View {
    let content: HomeShelf.Content
    let chosen: HomeShelf.Origin
    let pick: (HomeShelf.Origin) -> Void
    private struct Choosing: Identifiable { let kind: Item.Kind; var id: String { kind.rawValue } }
    @State private var choosing: Choosing?

    private func one(_ title: String, _ symbol: String, _ kind: Item.Kind, isOn: Bool) -> some View {
        ChoiceRow(title: isOn ? chosen.title ?? title : title, symbol: symbol, isOn: isOn) { choosing = Choosing(kind: kind) }
    }

    var body: some View {
        Form {
            Section {
                ChoiceRow(title: say("Whole Library"), symbol: "music.note.house", isOn: chosen == .everything) { pick(.everything) }
                if content != .artists { one(say("An Artist…"), "music.microphone", .artist, isOn: { if case .artist = chosen { true } else { false } }()) }
                if content == .songs {
                    one(say("An Album…"), "square.stack", .album, isOn: { if case .album = chosen { true } else { false } }())
                    one(say("A Playlist…"), "music.note.list", .playlist, isOn: { if case .playlist = chosen { true } else { false } }())
                }
            } header: { Text("From where?") }
            if let collections = LibraryStore.shared.collections, !collections.isEmpty {
                Section("A Collection") {
                    ForEach(collections) { c in
                        let origin = HomeShelf.Origin.collection(id: c.ratingKey, title: c.title)
                        ChoiceRow(title: c.title, symbol: "rectangle.stack", isOn: chosen == origin) { pick(origin) }
                    }
                }
            }
            Section("A Genre") {
                ForEach(ShelfEditor.genres(for: content), id: \.self) { name in ChoiceRow(title: name, symbol: "guitars", isOn: chosen == .genre(name)) { pick(.genre(name)) } }
            }
        }
        .formStyle(.grouped)
        .sheet(item: $choosing) { what in
            ItemChooser(kind: what.kind) { item in
                pick(what.kind == .artist ? .artist(id: item.ratingKey, title: item.title) : what.kind == .album ? .album(id: item.ratingKey, title: item.title) : .playlist(id: item.ratingKey, title: item.title))
            }
        }
    }
}

/// How a shelf looks, with a live preview.
private struct ShelfLook: View {
    @Binding var shelf: HomeShelf
    @State private var loaded: [String: [Item]] = [:]
    private var picker: some View { Picker("Show As", selection: $shelf.display) { ForEach(shelf.content.displays) { Label($0.title, systemImage: $0.symbol).tag($0) } } }

    var body: some View {
        Section {
            #if os(iOS)
            // The system's own label puts the symbol right against the text.
            LabeledContent("Show As") {
                Menu { picker.pickerStyle(.inline) } label: {
                    HStack(spacing: 0) {
                        Image(systemName: shelf.display.symbol).padding(.trailing, 9)
                        Text(shelf.display.title)
                        Image(systemName: "chevron.up.chevron.down").font(.scaled(size: 12, weight: .medium)).padding(.leading, 6)
                    }
                    .foregroundStyle(.primary).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .spot("Show As")
            #else
            picker.spot("Show As")
            #endif
            Picker("Show at Most", selection: $shelf.limit) { ForEach(HomeShelf.limits, id: \.self) { Text("\($0)").tag($0) } }
                .onChange(of: shelf.display) { old, new in if shelf.limit == old.usual { shelf.limit = new.usual } }
                .spot("Show at Most")
            if shelf.content != .pins { Picker("Order", selection: $shelf.order) { ForEach(SortOrder.allowed(shelf.content.orders).filter { $0 != .own || shelf.needs != "songs" }) { Text($0.title).tag($0) } }.spot("Order") }
            NameField(shelf: $shelf).spot("Name")
        } footer: {
            Text(shelf.order == .rating ? (LibraryStore.shared.onlyHearts ? "Only your favorites." : "Only what you’ve rated with four stars or more.") : shelf.order == .played || shelf.order == .plays ? "Only what you’ve played." : shelf.content == .pins ? "Pin anything you like in its menu. Press the shelf’s heading to sort them." : "")
        }
        Section("Preview") {
            let items = shelf.items(collections: loaded)
            ZStack {
                if let items, !items.isEmpty {
                    ShelfPreview(shelf: shelf, items: Array(items.prefix(min(shelf.limit, 12)))).transition(.opacity)
                } else {
                    Group { if items == nil { ProgressView() } else { Text("Nothing to show yet.").foregroundStyle(.secondary) } }.frame(maxWidth: .infinity, minHeight: 90).transition(.opacity)
                }
            }
            .animation(.smooth(duration: 0.35), value: items == nil)
            .listRowInsets(EdgeInsets())
            .task(id: shelf.needs) {
                guard let id = shelf.needs, loaded[id] == nil, let client = LibraryStore.shared.client, let library = LibraryStore.shared.library?.id else { return }
                loaded[id] = (try? await shelf.load(client, library: library)) ?? []
            }
        }
    }
}

/// Starts with the automatic name as real text, so it can be changed instead of typed again.
private struct NameField: View {
    @Binding var shelf: HomeShelf
    @State private var text = ""
    @FocusState private var focused: Bool
    var body: some View {
        LabeledContent("Name") {
            TextField("Name", text: $text, prompt: Text(shelf.automaticTitle)).labelsHidden().focused($focused)
                #if os(macOS)
                .textFieldStyle(.roundedBorder).frame(maxWidth: 260)
                #else
                .multilineTextAlignment(.trailing)
                #endif
        }
        .onAppear { text = shelf.title }
        .onChange(of: text) { shelf.name = text == shelf.automaticTitle ? "" : text }
        .onChange(of: shelf.automaticTitle) { if shelf.name.isEmpty { text = shelf.automaticTitle } }
        .onChange(of: focused) { if !focused, text.isEmpty { text = shelf.automaticTitle } }
    }
}

/// The real shelf, laid out as wide as on the page and then made smaller as a whole. Nothing is arranged differently just because there's less room here.
private struct ShelfPreview: View {
    let shelf: HomeShelf
    let items: [Item]
    @State private var width: CGFloat = 360
    @State private var height: CGFloat = 200
    var body: some View {
        let page = Platform.page.width, scale = width / page
        Color.clear
            .frame(height: height * scale)
            .frame(maxWidth: .infinity)
            .overlay(alignment: .topLeading) {
                Shelf(title: shelf.title, items: items, sort: shelf.order, display: shelf.display, source: shelf.content == .songs ? shelf.origin.item : nil, isPins: shelf.content == .pins)
                    .padding(.vertical, 18)
                    .frame(width: page)
                    .fixedSize(horizontal: false, vertical: true)
                    // One look fades into the next.
                    .id("\(shelf.display) \(shelf.content)").transition(.opacity)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { new in withAnimation(.smooth(duration: 0.35)) { height = new } }
                    .scaleEffect(scale, anchor: .topLeading)
                    .frame(width: width, alignment: .topLeading)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .background(.background)
            .clipped()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .animation(.smooth(duration: 0.35), value: "\(shelf.display) \(shelf.content) \(shelf.order) \(shelf.limit) \(shelf.origin)")
    }
}

private struct ShelfEditor: View {
    @Binding var shelf: HomeShelf
    let chooseOrigin: () -> Void
    let remove: () -> Void

    @MainActor static func genres(for content: HomeShelf.Content) -> [String] {
        let store = LibraryStore.shared
        return Set(((content == .artists ? store.artists : store.albums) ?? []).compactMap(\.genre)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    var body: some View {
        Form {
            Section {
                Picker("Show", selection: Binding(get: { shelf.content }, set: { shelf.turn(into: $0) })) { ForEach(HomeShelf.Content.allCases) { Text($0.title).tag($0) } }
                if shelf.content != .playlists, shelf.content != .pins {
                    Button(action: chooseOrigin) {
                        LabeledContent("From") { HStack(spacing: 8) { Text(shelf.origin.title ?? say("Whole Library")); Image(systemName: "chevron.right").font(.scaled(size: 11, weight: .semibold)).foregroundStyle(.tertiary) } }.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .spot("From")
                }
            }
            ShelfLook(shelf: $shelf)
            #if os(iOS)
            Section { DeleteButton(title: say("Delete Shelf"), question: shelf.deletion(remove)) }
            #else
            // Down here it has no card around it.
            Section {} footer: { DeleteButton(title: say("Delete Shelf"), question: shelf.deletion(remove)) }
            #endif
        }
        .formStyle(.grouped)
    }
}
