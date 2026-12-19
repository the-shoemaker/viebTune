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

    func libraries() async throws -> [MusicLibrary]
    func artists(_ library: String) async throws -> [Item]
    func albums(_ library: String) async throws -> [Item]
    /// Changes whenever something is added or removed. Much cheaper to ask for than the lists.
    func state(_ library: String) async throws -> String
    func item(_ id: String) async throws -> Item?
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

    func playlists(_ library: String) async throws -> [Item]
    func tracks(ofPlaylist id: String) async throws -> [Item]
    func createPlaylist(_ title: String, tracks: [String], library: String) async throws
    func rename(playlist id: String, to title: String) async throws
    func add(_ tracks: [String], toPlaylist id: String) async throws
    func remove(_ track: Item, fromPlaylist id: String) async throws

    func collections(_ library: String) async throws -> [Item]
    func collectionItems(_ id: String) async throws -> [Item]
    func createCollection(_ title: String, with item: Item, library: String) async throws
    func add(_ item: Item, toCollection id: String) async throws
    func remove(_ item: Item, fromCollection id: String) async throws
    /// A playlist or collection.
    func delete(_ list: Item) async throws

    func rate(_ id: String, stars: Double) async throws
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
    /// Jellyfin only keeps the last time of each song.
    func plays(_ library: String) async throws -> [Item] { try await lastPlayed(library) }
}
