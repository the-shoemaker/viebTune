import Foundation

/// Smart playlists a server can't fill by itself: Jellyfin has none, and Plex doesn't know every rule. There they're ordinary playlists,
/// seen by every other app too, and this one brings them up to date.
@MainActor @Observable
final class SmartLists {
    static let shared = SmartLists()
    private(set) var kept: [String: SmartRules] = UserDefaults.standard.data(forKey: "smartLists").flatMap { try? JSONDecoder().decode([String: SmartRules].self, from: $0) } ?? [:] {
        didSet { UserDefaults.standard.set(kept.isEmpty ? nil : try? JSONEncoder().encode(kept), forKey: "smartLists") }
    }
    @ObservationIgnored private var doneAt: [String: Date] = [:]
    @ObservationIgnored private var work: Task<Void, Never>?

    func set(_ rules: SmartRules?, for id: String) { kept[id] = rules; doneAt[id] = nil }
    /// Nobody changes them by hand, so everywhere they count as smart.
    func marked(_ lists: [Item]) -> [Item] { kept.isEmpty ? lists : lists.map { list in var list = list; if kept[list.ratingKey] != nil { list.smart = true }; return list } }
    func forget(servers: [String], all: Bool) {
        let tags = Set(servers.map(MergedClient.Part.tag))
        // Your other devices may still have that server.
        if !all, SettingsSync.shared.isOn { return }
        kept = all ? [:] : kept.filter { !tags.contains(String($0.key.prefix { $0 != "~" })) }
    }

    /// The songs of the library this list lives in.
    static func songs(for id: String?) -> [Item] {
        let all = SongIndex.shared.songs ?? []
        guard let id, let cut = id.firstIndex(of: "~") else { return all }
        let tag = id[...cut]
        return all.filter { $0.ratingKey.hasPrefix(tag) }
    }

    /// One of them because its page was opened, or all because the library changed.
    func refresh(_ only: String? = nil) {
        let store = LibraryStore.shared
        guard !kept.isEmpty, store.canEdit, SongIndex.shared.songs != nil else { return }
        let ids = kept.keys.filter { id in (only == nil || id == only) && doneAt[id].map { Date().timeIntervalSince($0) > 60 } ?? true }
        guard !ids.isEmpty else { return }
        for id in ids { doneAt[id] = Date() }
        let before = work
        work = Task {
            await before?.value
            var changed = false
            for id in ids where store.playlists?.contains(where: { $0.ratingKey == id }) == true { if (try? await fill(id)) == true { changed = true } }
            if changed { store.listsChanged() }
        }
    }

    /// Takes out what no longer fits, puts in what's new, and sorts it. True if anything had to be done.
    @discardableResult func fill(_ id: String) async throws -> Bool {
        guard let rules = kept[id], let client = LibraryStore.shared.client else { return false }
        let wanted = await rules.pick(from: Self.songs(for: id)).map(\.ratingKey)
        let now = try await AnswerCache.$fresh.withValue(true) { try await client.tracks(ofPlaylist: id) }
        let want = Set(wanted), have = Set(now.map(\.ratingKey))
        var seen = Set<String>()
        let old = now.filter { !want.contains($0.ratingKey) || !seen.insert($0.ratingKey).inserted }, new = wanted.filter { !have.contains($0) }
        if !new.isEmpty { try await client.add(new, toPlaylist: id) }
        if !old.isEmpty { try await client.remove(old, fromPlaylist: id) }
        // By chance once is by chance enough: it isn't shuffled anew behind your back.
        guard rules.order.order != .random else { return !old.isEmpty || !new.isEmpty }
        let place = Dictionary(wanted.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        let there = old.isEmpty && new.isEmpty ? now : try await AnswerCache.$fresh.withValue(true) { try await client.tracks(ofPlaylist: id) }
        let moves = PlaylistChanges(from: there, to: there.sorted { (place[$0.ratingKey] ?? .max) < (place[$1.ratingKey] ?? .max) }).moves
        for move in moves { try await client.move(move.track, after: move.after, to: move.index, inPlaylist: id) }
        return !old.isEmpty || !new.isEmpty || !moves.isEmpty
    }
}

extension SmartRules {
    /// The songs that fit, in order. In the background: it can be tens of thousands.
    @MainActor func pick(from songs: [Item]) async -> [Item] {
        let fits = MusicFilter.kit(.track).plan(filter, songs), stars = MusicFilter.starsNow(), order = order, limit = limit
        return await Task.detached(priority: .userInitiated) {
            let found = Self.sorted(fits(songs), order, stars)
            return limit.map { Array(found.prefix($0)) } ?? found
        }.value
    }

    private static func sorted(_ songs: [Item], _ order: Sorting, _ stars: (Item) -> Double) -> [Item] {
        if order.order == .random { return SortOrder.shuffled(songs, seed: order.seed) }
        /// Those that are equal keep the order of their albums.
        func by<Value: Comparable>(_ value: (Item) -> Value, down: Bool) -> [Item] {
            songs.sorted(by: Item.albumOrder).map { (value($0), $0) }.enumerated().sorted { a, b in
                a.element.0 == b.element.0 ? a.offset < b.offset : (a.element.0 < b.element.0) != (down != order.reversed)
            }.map(\.element.1)
        }
        func byName(_ name: (Item) -> String) -> [Item] {
            songs.sorted(by: Item.albumOrder).map { (name($0), $0) }.enumerated().sorted { a, b in
                let way = a.element.0.localizedStandardCompare(b.element.0)
                return way == .orderedSame ? a.offset < b.offset : (way == .orderedAscending) != order.reversed
            }.map(\.element.1)
        }
        switch order.order {
        case .title: return byName(\.sortKey)
        case .artist: return byName { $0.grandparentTitle ?? $0.artistName }
        case .album: return byName(\.albumName)
        case .year, .oldest: return by({ $0.released ?? "\($0.year ?? 0)" }, down: true)
        case .played: return by({ $0.lastViewedAt ?? 0 }, down: true)
        case .plays: return by({ $0.plays ?? 0 }, down: true)
        case .rating: return by(stars, down: true)
        case .length: return by(\.seconds, down: false)
        default: return by({ $0.addedAt ?? 0 }, down: true)
        }
    }
}
