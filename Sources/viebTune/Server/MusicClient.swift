import Foundation

/// What the app needs from a music server. Everything outside this folder only knows this.
protocol MusicClient: Sendable {
    var baseURL: String { get }
    var token: String { get }
    var serverID: String { get }
    /// Sent with every request, including those for audio and images.
    var headers: [String: String] { get }
    /// Favourites instead of five stars.
    var usesHearts: Bool { get }
    var tagKinds: [TagKind] { get }
    /// The same for a single entry, which may live on another kind of server than the rest.
    func usesHearts(_ id: String) -> Bool
    /// Where a new playlist can go.
    var homes: [MusicLibrary] { get }

    func libraries() async throws -> [MusicLibrary]
    func artists(_ library: String) async throws -> [Item]
    func albums(_ library: String) async throws -> [Item]
    /// Changes whenever something is added or removed. Much cheaper to ask for than the lists.
    func state(_ library: String) async throws -> String
    func item(_ id: String) async throws -> Item?
    /// Everything about one song, for its info.
    func facts(_ track: Item) async throws -> SongFacts
    func tracks(ofAlbum id: String) async throws -> [Item]
    func albums(ofArtist id: String, library: String) async throws -> [Item]
    func tracks(ofArtist id: String, library: String) async throws -> [Item]
    /// Songs on other artists' albums where this artist performs.
    func appearances(of name: String, id: String, library: String) async throws -> [Item]
    /// Songs that sound alike.
    func nearest(_ id: String) async throws -> [Item]
    /// Songs you played last, on any device, newest first.
    func lastPlayed(_ library: String) async throws -> [Item]
    /// Every play the server knows of, from all devices, newest first: a song appears as often as it was played.
    func plays(_ library: String) async throws -> [Item]
    func folder(_ library: String, parent: String?) async throws -> [Item]
    func tags(_ kind: TagKind, library: String) async throws -> [Tag]
    func tagItems(_ kind: TagKind, tag: String, library: String, limit: Int?) async throws -> [Item]
    func search(_ text: String, library: String) async throws -> [Item]
    /// Every song there is, for searching.
    func songs(_ library: String) async throws -> [Item]
    /// Where the server has the files of all songs, or of those in one playlist, by their ids.
    func paths(_ library: String, playlist: String?) async throws -> [String: String]
    /// The songs you've rated or marked as favourites, best first.
    func ratedSongs(_ library: String) async throws -> [Item]

    func playlists(_ library: String) async throws -> [Item]
    func tracks(ofPlaylist id: String) async throws -> [Item]
    /// The new one's id, if the server tells.
    @discardableResult func createPlaylist(_ title: String, tracks: [String], library: String) async throws -> String?
    /// A playlist or collection.
    func rename(_ list: Item, to title: String) async throws
    /// A few words about a playlist or collection. An empty text takes them away.
    func describe(_ list: Item, as text: String) async throws
    /// A JPEG, instead of the one the server puts together from the covers.
    func setPicture(_ jpeg: Data, of list: Item) async throws
    /// Back to the server's own.
    func removePicture(of list: Item) async throws
    func add(_ tracks: [String], toPlaylist id: String) async throws
    func remove(_ tracks: [Item], fromPlaylist id: String) async throws
    /// Right behind another song of the list, or to its beginning. Some servers want the place it ends up at instead.
    func move(_ track: Item, after: Item?, to index: Int, inPlaylist id: String) async throws

    /// The libraries a playlist that fills itself can take its songs from.
    var smartHomes: [MusicLibrary] { get }
    /// Whether that library's server keeps such a list up to date by itself.
    func canFill(_ library: String) -> Bool
    @discardableResult func createSmart(_ title: String, _ rules: SmartRules, library: String) async throws -> String?
    func setRules(_ rules: SmartRules, of list: Item) async throws
    /// Nil if somebody made it elsewhere, with rules the app has no words for.
    func rules(of list: Item) async throws -> SmartRules?

    func collections(_ library: String) async throws -> [Item]
    func collectionItems(_ id: String) async throws -> [Item]
    func createCollection(_ title: String, with item: Item, library: String) async throws
    func add(_ item: Item, toCollection id: String) async throws
    func remove(_ item: Item, fromCollection id: String) async throws
    /// Whether a collection can have an order of its own.
    func canSort(collection id: String) -> Bool
    func move(_ item: Item, after: Item?, inCollection id: String) async throws
    /// A playlist or collection.
    func delete(_ list: Item) async throws

    func rate(_ id: String, stars: Double) async throws
    /// A place for this app's settings, only for the one who's signed in.
    func notes() async throws -> String?
    func keepNotes(_ text: String, library: String) async throws
    /// Tells the server what's playing (Now Playing, play counts, last played).
    func timeline(_ track: Item, state: String, position: Double) async

    func imageURL(_ path: String, size: Int) -> URL?
    func imageRequest(_ path: String, size: Int) -> URLRequest?
    /// Identifies the exact file, for the download cache.
    func cacheName(for track: Item) -> String?
    func audioItem(for track: Item, id: UUID) -> AudioItem?
    /// The song as an MP3 the server makes while sending it.
    func convertedURL(for track: Item, kbps: Int) -> URL?
}

struct MusicServer: Codable, Hashable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable { case plex, jellyfin }
    struct Connection: Codable, Hashable, Sendable {
        var uri: String
        var address: String
        var port: Int
        var local: Bool
        var relay: Bool
    }
    var id: String
    var name: String
    var token: String
    var connections: [Connection]
    private var type: Kind?
    /// Jellyfin only.
    var userID: String?
    var kind: Kind { type ?? .plex }

    init(id: String, name: String, token: String, connections: [Connection], kind: Kind = .plex, userID: String? = nil) {
        self.id = id; self.name = name; self.token = token; self.connections = connections; type = kind; self.userID = userID
    }

    func client(at address: String) -> any MusicClient {
        switch kind {
        case .plex: PlexClient(baseURL: address, token: token, serverID: id)
        case .jellyfin: JellyfinClient(baseURL: address, token: token, serverID: id, userID: userID ?? "")
        }
    }

    /// Also proves it's the right server, not just something on that address.
    func answers(at uri: String, timeout: TimeInterval) async -> Bool {
        switch kind {
        case .plex:
            guard let data = try? await HTTP.ask(URL(string: uri + "/identity"), headers: ["Accept": "application/json"], timeout: timeout),
                  let box = try? JSONDecoder().decode(PlexRecord.self, from: data).record("MediaContainer") else { return false }
            return box.string("machineIdentifier") == id
        case .jellyfin: return await JellyfinAccount.identify(uri, timeout: timeout)?.id == id
        }
    }

    /// Plex's detour for servers that can't be reached directly. Slow, limited, and quick to fall asleep.
    func isRelay(_ uri: String) -> Bool { connections.contains { $0.relay && $0.uri == uri } }

    /// The fastest address that answers: local first, then remote, then Plex's relay.
    /// Unencrypted addresses are only tried when no encrypted one works.
    func connect() async -> String? {
        var plan: [(uri: String, delay: Double)] = []
        func add(_ uris: [String], after delay: Double) {
            for uri in uris where !plan.contains(where: { $0.uri == uri }) { plan.append((uri, delay)) }
        }
        let local = connections.filter { $0.local && !$0.relay }
        add(local.map(\.uri), after: 0)
        if kind == .plex { add(local.map { "http://\($0.address.contains(":") ? "[\($0.address)]" : $0.address):\($0.port)" }, after: 0) }
        add(connections.filter { !$0.local && !$0.relay }.map(\.uri), after: 1.2)
        add(connections.filter(\.relay).map(\.uri), after: 3)
        let secure = plan.filter { $0.uri.hasPrefix("https") }
        let plain = plan.filter { !$0.uri.hasPrefix("https") }
        if let uri = await race(secure) { return uri }
        return await race(plain)
    }

    private func race(_ plan: [(uri: String, delay: Double)]) async -> String? {
        await withTaskGroup(of: String?.self) { group in
            let start = plan.map(\.delay).min() ?? 0
            for (uri, delay) in plan {
                group.addTask {
                    try? await Task.sleep(for: .seconds(delay - start))
                    guard !Task.isCancelled else { return nil }
                    return await answers(at: uri, timeout: 6) ? uri : nil
                }
            }
            for await uri in group { if let uri { group.cancelAll(); return uri } }
            return nil
        }
    }
}

extension MusicClient {
    func usesHearts(_ id: String) -> Bool { usesHearts }
    var smartHomes: [MusicLibrary] { [] }
    func canFill(_ library: String) -> Bool { false }
    func createSmart(_ title: String, _ rules: SmartRules, library: String) async throws -> String? { throw SmartRules.NotHere() }
    func setRules(_ rules: SmartRules, of list: Item) async throws { throw SmartRules.NotHere() }
    func rules(of list: Item) async throws -> SmartRules? { nil }
    func canSort(collection id: String) -> Bool { false }
    func move(_ item: Item, after: Item?, inCollection id: String) async throws { throw SmartRules.NotHere() }
    var homes: [MusicLibrary] { [] }
    func notes() async throws -> String? { throw PlexError.badResponse }
    func keepNotes(_ text: String, library: String) async throws { throw PlexError.badResponse }

    /// Jellyfin only keeps the last time of each song.
    func plays(_ library: String) async throws -> [Item] { try await lastPlayed(library) }
}

/// How to get from one order of a playlist to another with as few requests as possible.
struct PlaylistChanges {
    struct Move { let track: Item, after: Item?, index: Int }
    let removed: [Item]
    let moves: [Move]
    var isEmpty: Bool { removed.isEmpty && moves.isEmpty }

    /// `new` holds the same entries as `old`, in another order or with some missing.
    init(from old: [Item], to new: [Item]) {
        let kept = Set(new.map(\.id))
        removed = old.filter { !kept.contains($0.id) }
        var now = old.filter { kept.contains($0.id) }
        let place = Dictionary(now.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        // The longest run that's in order already stays where it is.
        let ranks = new.map { place[$0.id] ?? 0 }
        var tails: [Int] = [], before = [Int?](repeating: nil, count: ranks.count)
        for (i, rank) in ranks.enumerated() {
            var low = 0, high = tails.count
            while low < high { let mid = (low + high) / 2; if ranks[tails[mid]] < rank { low = mid + 1 } else { high = mid } }
            before[i] = low > 0 ? tails[low - 1] : nil
            if low == tails.count { tails.append(i) } else { tails[low] = i }
        }
        var stays = Set<Int>(), at = tails.last
        while let i = at { stays.insert(i); at = before[i] }
        var moves: [Move] = []
        for (i, track) in new.enumerated() where !stays.contains(i) {
            now.removeAll { $0.id == track.id }
            let index = i == 0 ? 0 : (now.firstIndex { $0.id == new[i - 1].id } ?? i - 1) + 1
            now.insert(track, at: index)
            moves.append(Move(track: track, after: i == 0 ? nil : new[i - 1], index: index))
        }
        self.moves = moves
    }
}
