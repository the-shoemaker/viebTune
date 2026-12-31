import AppIntents
import Foundation

extension MusicThing {
    init?(_ item: Item) {
        guard let kind = Kind(rawValue: item.kind.rawValue) else { return nil }
        self.init(kind: kind, key: item.ratingKey, title: item.title, artist: item.kind == .album || item.kind == .track ? item.artistName : "", thumb: item.thumb)
    }
}

/// What Siri and Shortcuts can find: the app's own lists.
enum Catalog {
    @MainActor static func things(_ ids: [String]) async -> [MusicThing] {
        guard await Headless.ready() else { return [] }
        var all: [MusicThing] = []
        for id in ids { if let item = await item(id) { MusicThing(item).map { all.append($0) } } }
        return all
    }
    @MainActor static func find(_ text: String) async -> [MusicThing] { await search(text).compactMap(MusicThing.init) }
    @MainActor static func find(_ text: String, _ kind: Item.Kind) async -> [MusicThing] { await search(text, kinds: [kind], limit: 20).compactMap(MusicThing.init) }
    @MainActor static func suggested() async -> [MusicThing] {
        guard await Headless.ready() else { return [] }
        let store = LibraryStore.shared
        let pins = SidebarLayout.shared.pinned, albums = SortOrder.played.sort(store.albums ?? []), artists = SortOrder.played.sort(store.artists ?? [])
        var seen = Set<String>()
        return (pins + (store.playlists ?? []).prefix(100) + albums.prefix(100) + artists.prefix(60)).compactMap(MusicThing.init).filter { seen.insert($0.id).inserted }
    }

    @MainActor static func item(_ id: String) async -> Item? {
        guard let (kind, key) = MusicThing.split(id) else { return nil }
        let store = LibraryStore.shared
        switch kind {
        case .album: if let known = store.albums?.first(where: { $0.ratingKey == key }) { return known }
        case .artist: return store.artists?.first { $0.ratingKey == key }
        case .playlist: return store.playlists?.first { $0.ratingKey == key }
        case .collection: return store.collections?.first { $0.ratingKey == key }
        case .track: if let known = SongIndex.shared.songs?.first(where: { $0.ratingKey == key }) ?? SidebarLayout.shared.pins.first(where: { $0.ratingKey == key }) { return known }
        }
        return try? await store.client?.item(key)
    }

    /// As in the app's search: also when it's spelled or heard wrong. The best first, whatever kind it is.
    @MainActor static func search(_ text: String, kinds: Set<Item.Kind> = [.album, .artist, .playlist, .collection, .track], limit: Int = 40) async -> [Item] {
        guard await Headless.ready() else { return [] }
        // All songs are read a moment after the start. The server helps out until then.
        for _ in 0..<30 where SongIndex.shared.index == nil && !LibraryStore.shared.isOffline { try? await Task.sleep(for: .milliseconds(50)) }
        var found = SongIndex.shared.lists().matches(text, limit: 200)
        if let songs = SongIndex.shared.index { found += songs.matches(text, limit: 200) }
        else if kinds.contains(.track), let client = LibraryStore.shared.client, let library = LibraryStore.shared.library, let songs = try? await client.search(text, library: library.id) { found += NameIndex(songs.filter { $0.kind == .track }).matches(text, limit: 60) }
        return found.filter { kinds.contains($0.item.kind) }.sorted { $0.score > $1.score }.prefix(limit).map(\.item)
    }
}

/// The app was woken without a window, by Siri, a shortcut or a widget.
@MainActor enum Headless {
    static func ready() async -> Bool {
        let store = LibraryStore.shared
        store.start()
        for _ in 0..<300 {
            if store.phase == .ready, store.client != nil, store.albums != nil { return true }
            if store.phase == .signedOut { return false }
            if case .failed = store.phase, store.starting == nil { return false }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return false
    }
    /// Why it isn't.
    static var problem: SiriProblem { LibraryStore.shared.isSignedIn ? .unreachable : .signedOut }
}

enum SiriProblem: Error, CustomLocalizedStringResourceConvertible {
    case signedOut, unreachable, notFound(String), nothingPlaying, failed(String)
    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .signedOut: "Open viebTune first and sign in to your server."
        case .unreachable: "None of your servers can be reached."
        case .notFound(let what): "“\(what)” isn’t in your library."
        case .nothingPlaying: "Nothing is playing."
        case .failed(let why): "\(why)"
        }
    }
}
