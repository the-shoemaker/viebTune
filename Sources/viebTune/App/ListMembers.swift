import SwiftUI

/// What's in your playlists and collections, so a menu can say what something is in already without asking the server first.
/// Looked up quietly once the library is there, and again when one of them changed.
@MainActor @Observable final class ListMembers {
    static let shared = ListMembers()

    private struct Kept: Codable {
        var songs: Set<String>
        /// How many different songs of an album or by an artist are in it.
        var albums: [String: Int], artists: Set<String>
        /// How the list looked then, and when that was.
        var stamp: String, at: Date
    }
    private var lists: [String: Kept] = [:]
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var isStale = false
    private nonisolated static let file = AnswerCache.directory.appendingPathComponent("lists.members")

    private init() { lists = (try? Data(contentsOf: Self.file)).flatMap { try? JSONDecoder().decode([String: Kept].self, from: $0) } ?? [:] }
    func clear() { work?.cancel(); work = nil; lists = [:]; try? FileManager.default.removeItem(at: Self.file) }

    // MARK: Asking

    enum Share { case none, some, all }
    /// How much of it the list has. An album is in a playlist once all of its songs are.
    func share(of items: [Item], in list: Item) -> Share {
        guard let kept = lists[list.ratingKey], !items.isEmpty else { return .none }
        let each = items.map { share(of: $0, in: kept, isCollection: list.kind == .collection) }
        return each.allSatisfy { $0 == .all } ? .all : each.contains { $0 != .none } ? .some : .none
    }
    private func share(of item: Item, in list: Kept, isCollection: Bool) -> Share {
        let ids = Downloads.parts(item.ratingKey)
        if ids.contains(where: list.songs.contains) { return .all }
        guard !isCollection else { return .none }
        switch item.kind {
        case .album:
            let there = ids.compactMap { list.albums[$0] }.max() ?? 0
            guard there > 0 else { return .none }
            // Not every page knows how many songs its albums have.
            return there >= item.count ?? LibraryStore.shared.albums?.first { $0.ratingKey == item.ratingKey }?.count ?? .max ? .all : .some
        case .artist: return ids.contains(where: list.artists.contains) ? .some : .none
        case .playlist:
            guard let songs = lists[item.ratingKey]?.songs, !songs.isEmpty else { return .none }
            let there = songs.intersection(list.songs).count
            return there == songs.count ? .all : there > 0 ? .some : .none
        default: return .none
        }
    }

    // MARK: Looking

    /// Whoever asks the server what's in a list, it's noted here.
    nonisolated static func note(_ items: [Item], in list: String) {
        guard !AnswerCache.only else { return }
        let kept = read(items)
        Task { @MainActor in
            guard let old = shared.lists[list] else { return }
            if old.songs != kept.songs || old.albums != kept.albums { shared.lists[list] = Kept(songs: kept.songs, albums: kept.albums, artists: kept.artists, stamp: old.stamp, at: old.at) }
        }
    }
    private nonisolated static func read(_ items: [Item]) -> Kept {
        var kept = Kept(songs: [], albums: [:], artists: [], stamp: "", at: Date())
        for item in items where kept.songs.isDisjoint(with: Downloads.parts(item.ratingKey)) {
            kept.songs.formUnion(Downloads.parts(item.ratingKey))
            guard item.kind == .track else { continue }
            for album in Downloads.parts(item.parentRatingKey ?? "") { kept.albums[album, default: 0] += 1 }
            kept.artists.formUnion(Downloads.parts(item.grandparentRatingKey ?? ""))
        }
        return kept
    }

    private static func stamp(_ list: Item) -> String { "\(list.count ?? -1)|\(Int(list.duration ?? 0))" }
    /// The lists were loaded again, or something was added to one.
    func refresh() {
        guard work == nil else { isStale = true; return }
        isStale = false
        work = Task(priority: .utility) {
            await look()
            guard !Task.isCancelled else { return }
            work = nil
            if isStale { refresh() }
        }
    }
    private func look() async {
        let store = LibraryStore.shared
        guard let client = store.client, let library = store.library, !store.isOffline, let playlists = store.playlists, let collections = store.collections else { return }
        let all = (playlists + collections).filter { !$0.smart }, ids = Set(all.map(\.ratingKey))
        if lists.keys.contains(where: { !ids.contains($0) }) { lists = lists.filter { ids.contains($0.key) } }
        // Twice a day all of them: one song for another of the same length wouldn't show.
        var due = all.filter { list in lists[list.ratingKey].map { $0.stamp != Self.stamp(list) || $0.at.timeIntervalSinceNow < -43200 } ?? true }
        // The ones you use come first, and away from home that has to do.
        let recent = store.recentPlaylists
        due.sort { (recent.firstIndex(of: $0.ratingKey) ?? .max) < (recent.firstIndex(of: $1.ratingKey) ?? .max) }
        if Connection.shared.isMobile { due = Array(due.prefix(4)) }
        guard !due.isEmpty else { return }
        for list in due {
            // Two or three at a time would be quicker, but nobody is waiting for it.
            let id = list.ratingKey, isCollection = list.kind == .collection
            guard let items = try? await AnswerCache.$fresh.withValue(true, operation: { isCollection ? try await client.collectionItems(id) : try await client.tracks(ofPlaylist: id) }) else {
                if Task.isCancelled || store.isOffline { return }
                continue
            }
            guard !Task.isCancelled, store.library == library else { return }
            var kept = await Task.detached(priority: .utility) { Self.read(items) }.value
            kept.stamp = Self.stamp(list)
            if !Task.isCancelled { lists[id] = kept }
        }
        let now = lists
        await Task.detached(priority: .utility) { try? JSONEncoder().encode(now).write(to: Self.file, options: .atomic) }.value
    }
}
