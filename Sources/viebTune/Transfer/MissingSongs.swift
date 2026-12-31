import SwiftUI

/// Songs an import asked for that aren't in the library: what they are, and which playlists wait for them.
/// Once one arrives, it goes to its place there and leaves this list.
@MainActor @Observable
final class MissingSongs {
    static let shared = MissingSongs()
    struct Want: Codable, Hashable {
        /// The playlist's id, and the song's place in it when nothing is missing.
        var list: String, place: Int
    }
    struct Song: Codable, Hashable, Identifiable {
        var id = UUID()
        var title: String, artist: String
        var album: String?, albumArtist: String?
        var year: Int?, seconds: Double?, disc: Int?, track: Int?
        /// A file in the folder of covers.
        var cover: String?
        var wants: [Want] = []
        var asked: Bool?
        var maker: String { albumArtist.flatMap { $0.isEmpty || MergedClient.normal($0) == "various artists" ? nil : $0 } ?? artist }
        var written: LibraryFile.Song { .init(title: title, artist: artist, album: album, albumArtist: albumArtist, disc: disc, track: track, seconds: seconds, year: year) }
        var key: String { [title, artist, album ?? ""].map(MergedClient.normal).joined(separator: "|") }
    }
    /// One album, or one song nobody knows the album of.
    struct Group: Identifiable, Hashable {
        let id: String, title: String, artist: String, year: Int?, cover: String?, isAlbum: Bool
        let songs: [Song]
        var isAsked: Bool { songs.contains { $0.asked == true } }
    }
    enum Request: Equatable { case asking, notFound, failed(String) }

    private(set) var songs: [Song] = [] { didSet { groups = Self.grouped(songs); save() } }
    private(set) var groups: [Group] = []
    /// By group, as long as the app runs.
    private(set) var requests: [String: Request] = [:]
    private(set) var isAskingForAll = false

    private static let folder = Storage.folder(AppInfo.isDemo ? "Missing.demo" : "Missing")
    private static let file = folder.appendingPathComponent("songs.json")
    private init() { songs = Storage.read([Song].self, Self.file) ?? []; groups = Self.grouped(songs) }
    private func save() { try? JSONEncoder().encode(songs).write(to: Self.file, options: .atomic) }

    private static func grouped(_ songs: [Song]) -> [Group] {
        var order: [String] = [], all: [String: [Song]] = [:]
        for song in songs {
            let key = song.album.map { "a" + MergedClient.normal($0) + "|" + MergedClient.normal(song.maker) } ?? "s" + song.id.uuidString
            if all[key] == nil { order.append(key) }
            all[key, default: []].append(song)
        }
        return order.map { key in
            let these = all[key]!, first = these[0]
            return Group(id: key, title: first.album ?? first.title, artist: first.maker, year: these.lazy.compactMap(\.year).first, cover: these.lazy.compactMap(\.cover).first, isAlbum: first.album != nil, songs: these.sorted { ($0.disc ?? 1, $0.track ?? 0) < ($1.disc ?? 1, $1.track ?? 0) })
        }
        .sorted { ($0.artist, $0.title).0 == ($1.artist, $1.title).0 ? $0.title.localizedStandardCompare($1.title) == .orderedAscending : $0.artist.localizedStandardCompare($1.artist) == .orderedAscending }
    }

    // MARK: Keeping them

    func add(_ new: [Song], covers: [String: Data]) {
        var all = songs, place = Dictionary(songs.enumerated().map { ($1.key, $0) }, uniquingKeysWith: { a, _ in a })
        for song in new {
            if let cover = song.cover, let data = covers["Covers/" + cover] { try? data.write(to: Self.folder.appendingPathComponent(cover)) }
            if let at = place[song.key] { all[at].wants += song.wants.filter { !all[at].wants.contains($0) } } else { place[song.key] = all.count; all.append(song) }
        }
        songs = all
    }
    func remove(_ gone: Group) { let ids = Set(gone.songs.map(\.id)); withAnimation(.smooth(duration: 0.3)) { songs.removeAll { ids.contains($0.id) } }; clean() }
    func remove(_ song: Song) { withAnimation(.smooth(duration: 0.3)) { songs.removeAll { $0.id == song.id } }; clean() }
    func clear() { withAnimation(.smooth(duration: 0.3)) { songs = [] }; requests = [:]; clean() }
    /// Covers nobody needs anymore.
    private func clean() {
        let used = Set(songs.compactMap(\.cover)), files = FileManager.default
        for name in (try? files.contentsOfDirectory(atPath: Self.folder.path)) ?? [] where name.hasSuffix(".jpg") && !used.contains(name) { try? files.removeItem(at: Self.folder.appendingPathComponent(name)) }
    }
    nonisolated static func picture(_ name: String) -> URL { Storage.folder(AppInfo.isDemo ? "Missing.demo" : "Missing").appendingPathComponent(name) }

    var asText: String { groups.map { g in g.isAlbum ? "\(g.artist) - \(g.title)" + g.songs.map { "\n    " + $0.title }.joined() : "\(g.artist) - \(g.title)" }.joined(separator: "\n") + "\n" }

    // MARK: When they arrive

    @ObservationIgnored private var looking = false
    /// Called whenever the list of all songs was read again.
    func look() {
        guard !looking, !songs.isEmpty, !Importer.shared.isWorking, let all = SongIndex.shared.songs, let client = LibraryStore.shared.client, LibraryStore.shared.canEdit else { return }
        looking = true
        Task {
            defer { looking = false }
            let waiting = songs
            let found = await Task.detached(priority: .utility) { let matcher = SongMatcher(all); return waiting.compactMap { song in matcher.find(song.written).map { (song, $0) } } }.value
            guard !found.isEmpty else { return }
            var failed = Set<UUID>(), given: [UUID: Set<Want>] = [:], filled = Set<String>()
            let lists = Set((LibraryStore.shared.playlists ?? []).map(\.ratingKey)), byID = Dictionary(found.map { ($0.0.id, $0.1) }, uniquingKeysWith: { a, _ in a })
            for list in Set(found.flatMap { $0.0.wants.map(\.list) }) where lists.contains(list) {
                // From the front: each place counts what's still missing before it.
                let here = waiting.flatMap { song in song.wants.filter { $0.list == list }.map { (song: song.id, want: $0) } }.sorted { $0.want.place < $1.want.place }
                var gaps = 0
                for (song, want) in here {
                    guard let item = byID[song] else { gaps += 1; continue }
                    do { try await Self.put(item, at: want.place - gaps, into: list, client); given[song, default: []].insert(want); filled.insert(list) } catch { failed.insert(song); gaps += 1 }
                }
            }
            // One a playlist didn't take is tried again next time, but only there.
            let done = found.filter { !failed.contains($0.0.id) }, ids = Set(done.map(\.0.id))
            withAnimation(.smooth(duration: 0.3)) {
                songs = songs.compactMap { song in
                    if ids.contains(song.id) { return nil }
                    var song = song; song.wants.removeAll { given[song.id]?.contains($0) == true }; return song
                }
            }
            clean()
            if !filled.isEmpty { LibraryStore.shared.listsChanged() }
            guard !done.isEmpty else { return }
            let text = done.count == 1 ? say("“\(done[0].1.title)” isn’t missing anymore.") : say("\(done.count) songs aren’t missing anymore.")
            LibraryStore.shared.notice = filled.isEmpty ? text : text + " " + (filled.count == 1 ? say("It’s in its playlist now.") : say("They’re in their playlists now."))
        }
    }
    private static func put(_ item: Item, at place: Int, into list: String, _ client: any MusicClient) async throws {
        try await client.add([item.ratingKey], toPlaylist: list)
        let now = try await AnswerCache.$fresh.withValue(true) { try await client.tracks(ofPlaylist: list) }
        guard place < now.count - 1, let new = now.last else { return }
        try await client.move(new, after: place <= 0 ? nil : now[place - 1], to: max(place, 0), inPlaylist: list)
    }

    #if !STORE
    // MARK: Asking for them

    /// The album they're on. Lidarr doesn't know single songs.
    @discardableResult func request(_ group: Group) async -> Bool {
        requests[group.id] = .asking
        let lidarr = Lidarr.shared
        guard let results = await lidarr.find(group.artist + " " + group.title, leavingOut: ([], [])) else { requests[group.id] = .failed(say("Lidarr can’t be reached.")); return false }
        let title = SongMatcher.bare(group.title), makers = SongMatcher.artists(group.artist)
        let fits = results.albums.filter { SongMatcher.bare($0.title) == title && (makers.isEmpty || !SongMatcher.artists($0.artist).isDisjoint(with: makers)) }
        // An album rather than the single of the same name.
        guard let best = fits.first(where: { $0.type == nil && MergedClient.normal($0.title) == MergedClient.normal(group.title) }) ?? fits.first(where: { $0.type == nil }) ?? fits.first else { requests[group.id] = .notFound; return false }
        await lidarr.request(best)
        if case .failed = lidarr.progress(of: best) { requests[group.id] = .failed(lidarr.lastError ?? say("That didn’t work.")); return false }
        requests[group.id] = nil
        let ids = Set(group.songs.map(\.id))
        withAnimation(.smooth(duration: 0.25)) { for i in songs.indices where ids.contains(songs[i].id) { songs[i].asked = true } }
        return true
    }
    var open: [Group] { groups.filter { !$0.isAsked } }
    func requestAll() {
        guard !isAskingForAll else { return }
        isAskingForAll = true
        asking = Task {
            defer { isAskingForAll = false }
            var asked = 0, not = 0
            for group in open {
                guard !Task.isCancelled else { break }
                if await request(group) { asked += 1 } else { not += 1 }
                if case .failed = requests[group.id], Lidarr.shared.state != .off, !Lidarr.shared.isConnected { break }
                // One after another: the service Lidarr asks doesn't like it when everything comes at once.
                try? await Task.sleep(for: .milliseconds(700))
            }
            LibraryStore.shared.notice = not == 0 ? say("Requested \(asked)") : say("Requested \(asked). \(not) couldn’t be found.")
        }
    }
    func stopAsking() { asking?.cancel() }
    @ObservationIgnored private var asking: Task<Void, Never>?
    #endif
}
