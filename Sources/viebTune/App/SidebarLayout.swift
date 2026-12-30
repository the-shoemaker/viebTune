import SwiftUI

/// What the sidebar shows and in which order, on the Mac and on a big iPad window.
@MainActor @Observable
final class SidebarLayout {
    static let shared = SidebarLayout()
    #if os(iOS)
    /// Only a big window has a sidebar.
    var isThere = false
    #endif

    struct Entry: Identifiable, Equatable {
        let id: String, title: String, symbol: String, route: Route
        var playlist: Item?
        /// An album, an artist, a song or a collection somebody put there.
        var pin: Item?
        /// It has no page. Pressing it plays it.
        var song: Item? { pin?.kind == .track ? pin : nil }
        static func == (a: Entry, b: Entry) -> Bool { a.id == b.id && a.title == b.title && a.playlist?.thumb == b.playlist?.thumb && a.pin?.thumb == b.pin?.thumb }
    }
    enum Part: String, CaseIterable, Identifiable { case library = "Library", browse = "Browse", pinned = "Pinned", playlists = "Playlists"
        var id: String { rawValue }
        /// The names above are saved, so only this one is translated.
        var title: String { switch self { case .library: say("Library"); case .browse: say("Browse"); case .pinned: say("Pinned"); case .playlists: say("Playlists") } }
    }

    /// Ids in your own order. What isn't in it yet comes last, the way it would stand anyway.
    private var order = UserDefaults.standard.stringArray(forKey: "sidebarOrder") ?? [] { didSet { UserDefaults.standard.set(order, forKey: "sidebarOrder") } }
    private var hidden = Set(UserDefaults.standard.stringArray(forKey: "sidebarHidden") ?? []) { didSet { UserDefaults.standard.set(Array(hidden), forKey: "sidebarHidden") } }
    private var closed = Set(UserDefaults.standard.stringArray(forKey: "sidebarClosed") ?? []) { didSet { UserDefaults.standard.set(Array(closed), forKey: "sidebarClosed") } }

    /// Albums, artists, songs and collections of your choice.
    private(set) var pins: [Item] = UserDefaults.standard.data(forKey: "sidebarPins").flatMap { try? JSONDecoder().decode([Item].self, from: $0) } ?? [] { didSet { UserDefaults.standard.set(try? JSONEncoder().encode(pins), forKey: "sidebarPins") } }
    static func canPin(_ item: Item) -> Bool { [.album, .artist, .track, .collection].contains(item.kind) }
    private static func route(_ item: Item) -> Route? { item.kind == .track ? .song(id: item.ratingKey, album: item.parentRatingKey) : Route(item) }
    func isPinned(_ item: Item) -> Bool { pins.contains { $0.kind == item.kind && $0.ratingKey == item.ratingKey } }
    func pin(_ item: Item, _ on: Bool) {
        #if os(iOS)
        if !on, let there = pins.first(where: { $0.kind == item.kind && $0.ratingKey == item.ratingKey }), let route = Self.route(there) { Navigator.shared.unpinned(route) }
        #endif
        withAnimation(.smooth(duration: 0.25)) {
            // As a song of its own, not as the one in a playlist.
            var item = item
            item.playlistItemID = nil; item.playlistEntry = nil
            if on, !isPinned(item) { pins.append(item); closed.remove(Part.pinned.id) }
            if !on { pins.removeAll { $0.kind == item.kind && $0.ratingKey == item.ratingKey } }
        }
    }
    /// Names and pictures as they are now.
    func freshen() {
        let store = LibraryStore.shared
        let new = pins.map { pin in pin.kind == .track ? pin : (pin.kind == .album ? store.albums : pin.kind == .artist ? store.artists : store.collections)?.first { $0.ratingKey == pin.ratingKey } ?? pin }
        if zip(new, pins).contains(where: { $0.title != $1.title || $0.thumb != $1.thumb }) { pins = new }
        // The library doesn't know every song by heart, so these are asked for, once per start.
        guard let client = store.client, !store.isOffline else { return }
        for song in pins where song.kind == .track && asked.insert(song.ratingKey).inserted {
            Task {
                guard let now = try? await client.item(song.ratingKey), now.kind == .track, let i = pins.firstIndex(where: { $0.kind == .track && $0.ratingKey == song.ratingKey }) else { return }
                pins[i] = now
            }
        }
    }
    @ObservationIgnored private var asked: Set<String> = []
    /// What came from servers you've left goes with them.
    func forget(servers: [String], all: Bool) {
        let tags = Set(servers.map(MergedClient.Part.tag))
        let left = all ? [] : pins.filter { pin in !Downloads.parts(pin.ratingKey).allSatisfy { tags.contains(String($0.prefix { $0 != "~" })) } }
        if left.count != pins.count { pins = left }
    }

    func all(_ part: Part) -> [Entry] {
        let store = LibraryStore.shared
        let natural: [Entry] = switch part {
        case .library: [
            Entry(id: "home", title: say("Home"), symbol: "house", route: .home), Entry(id: "history", title: say("History"), symbol: "clock", route: .history),
            Entry(id: "artists", title: say("Artists"), symbol: "music.microphone", route: .artists), Entry(id: "albums", title: say("Albums"), symbol: "square.stack", route: .albums),
            Entry(id: "playlists", title: say("Playlists"), symbol: "music.note.list", route: .playlists)]
            + (Rating.isOn ? [Entry(id: "rated", title: Rating.title, symbol: Rating.symbol, route: .rated)] : [])
            + [Entry(id: "downloaded", title: say("Downloaded"), symbol: "arrow.down.circle", route: .downloaded),
            Entry(id: "folders", title: say("Folders"), symbol: "folder", route: .folder(id: nil, title: say("Folders")))]
            + (Lidarr.shared.isOn ? [Entry(id: "requests", title: say("Requests"), symbol: "tray.and.arrow.down", route: .requests)] : [])
        case .browse: [Entry(id: "genres", title: say("Genres"), symbol: "guitars", route: .tags(.albumGenres))]
            + (store.client?.tagKinds.contains(.albumMoods) == true ? [Entry(id: "moods", title: say("Moods"), symbol: "theatermasks", route: .tags(.albumMoods)), Entry(id: "styles", title: say("Styles"), symbol: "paintpalette", route: .tags(.albumStyles))] : [])
            + [Entry(id: "albumCollections", title: say("Album Collections"), symbol: "rectangle.stack", route: .albumCollections), Entry(id: "artistCollections", title: say("Artist Collections"), symbol: "person.2", route: .artistCollections)]
        case .pinned: pins.compactMap { item in
            Self.route(item).map { Entry(id: "pin \(item.kind.rawValue) \(item.ratingKey)", title: item.title, symbol: item.kind == .artist ? "music.microphone" : item.kind == .album ? "square.stack" : item.kind == .track ? "music.note" : "rectangle.stack", route: $0, pin: item) } }
        case .playlists: (store.playlists ?? []).map { p in
            Entry(id: "playlist " + p.ratingKey, title: p.parentTitle.map { "\(p.title) (\($0))" } ?? p.title, symbol: p.smart ? "gearshape" : "music.note.list", route: .playlist(id: p.ratingKey), playlist: p) }
        }
        let place = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        return natural.enumerated().sorted { (place[$0.element.id] ?? .max, $0.offset) < (place[$1.element.id] ?? .max, $1.offset) }.map(\.element)
    }
    func shown(_ part: Part) -> [Entry] { all(part).filter { !hidden.contains($0.id) } }

    /// What ⌘1 to ⌘9 lead to: the first ones you see, from the top.
    var numbered: [Entry] {
        #if os(macOS)
        Array(Part.allCases.filter(isOpen).flatMap(shown).prefix(9))
        #else
        Array(Part.allCases.flatMap(shown).prefix(9))
        #endif
    }
    func press(_ entry: Entry) {
        if let song = entry.song { Player.shared.press(song) }
        #if os(macOS)
        if entry.song == nil { Navigator.shared.choose(entry.route) }
        #else
        if let song = entry.song { SongAim.shared.lead(to: song) }
        Navigator.shared.tap(entry.route == .home ? .home : .page(entry.route))
        #endif
    }

    func isShown(_ id: String) -> Bool { !hidden.contains(id) }
    func show(_ id: String, _ on: Bool) { withAnimation(.smooth(duration: 0.25)) { if on { hidden.remove(id) } else { hidden.insert(id) } } }
    func isOpen(_ part: Part) -> Bool { !closed.contains(part.id) }
    func toggle(_ part: Part) { withAnimation(.smooth(duration: 0.25)) { if closed.remove(part.id) == nil { closed.insert(part.id) } } }
    var isStandard: Bool { order.isEmpty && hidden.isEmpty }
    func reset() { withAnimation(.smooth(duration: 0.25)) { order = []; hidden = [] } }

    /// Places among the rows you see; hidden ones keep theirs.
    func move(_ id: String, to target: Int, in part: Part) {
        var ids = all(part).map(\.id)
        let seen = shown(part).map(\.id).filter { $0 != id }
        ids.removeAll { $0 == id }
        let at = seen.indices.contains(target) ? ids.firstIndex(of: seen[target]) ?? ids.count : seen.last.flatMap { ids.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
        ids.insert(id, at: at)
        let mine = Set(ids)
        order = order.filter { !mine.contains($0) } + ids
    }
}
