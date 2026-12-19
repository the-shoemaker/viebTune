import Foundation

enum PlexError: LocalizedError {
    case status(Int), unreachable, badResponse

    var errorDescription: String? {
        switch self {
        case .status(401): "Your sign-in has expired. Sign out and in again."
        case .status(let code): "The server answered with an error (\(code))."
        case .unreachable: "Your server can’t be reached."
        case .badResponse: "The server sent something unexpected."
        }
    }
}

/// How this device identifies itself to Plex.
enum PlexIdentity {
    static let product = "viebTune"
    static let session = UUID().uuidString.lowercased()
    static let clientID: String = {
        let key = "plexClientID"
        if let id = UserDefaults.standard.string(forKey: key) { return id }
        let id = UUID().uuidString.lowercased()
        UserDefaults.standard.set(id, forKey: key)
        return id
    }()

    static func headers(token: String?) -> [String: String] {
        var h = [
            "Accept": "application/json",
            "X-Plex-Client-Identifier": clientID,
            "X-Plex-Product": product,
            "X-Plex-Version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1",
            "X-Plex-Platform": Platform.name,
            "X-Plex-Device": Platform.device,
            "X-Plex-Device-Name": Platform.clientName,
            "User-Agent": "viebTune/\(AppInfo.version) (\(Platform.name))",
            "X-Plex-Session-Identifier": session,
        ]
        h["X-Plex-Token"] = token
        return h
    }
}

enum HTTP {
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 25
        config.httpMaximumConnectionsPerHost = 8
        return URLSession(configuration: config)
    }()

    /// Asks over a connection of its own: one that died quietly would make a healthy server look gone.
    static func ask(_ url: URL?, headers: [String: String], timeout: TimeInterval) async throws -> Data {
        let own = URLSession(configuration: .ephemeral)
        defer { own.finishTasksAndInvalidate() }
        return try await data("GET", url, headers: headers, timeout: timeout, over: own)
    }

    static func url(_ string: String, _ query: [(String, String)] = []) -> URL? {
        guard var parts = URLComponents(string: string) else { return nil }
        if !query.isEmpty {
            // "+" means a space to Plex, so it has to be escaped too.
            var allowed = CharacterSet.urlQueryAllowed
            allowed.remove(charactersIn: "+&=?/")
            let encoded = query.map { name, value in
                "\(name.addingPercentEncoding(withAllowedCharacters: allowed.union(CharacterSet(charactersIn: "!"))) ?? name)=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value)"
            }
            parts.percentEncodedQuery = ([parts.percentEncodedQuery].compactMap { $0 } + encoded).joined(separator: "&")
        }
        return parts.url
    }

    @discardableResult
    static func data(_ method: String = "GET", _ url: URL?, headers: [String: String], timeout: TimeInterval? = nil, body: Data? = nil, over session: URLSession = session) async throws -> Data {
        guard let url else { throw PlexError.badResponse }
        var request = URLRequest(url: url)
        request.httpMethod = method
        if let timeout { request.timeoutInterval = timeout }
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        if let body { request.httpBody = body; request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        // Reading again after a dropped connection is harmless, changing something twice isn't.
        var attempt = 0
        while true {
            do {
                let (data, response) = try await session.data(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard (200..<300).contains(status) else { throw PlexError.status(status) }
                return data
            } catch let error as URLError where error.code != .cancelled {
                attempt += 1
                guard method == "GET", timeout == nil, attempt < 3 else { throw error }
                try await Task.sleep(for: .milliseconds(400 * attempt))
            }
        }
    }
}

// MARK: - plex.tv account

struct PlexUser: Identifiable, Equatable, Sendable { let id: String, name: String, needsPin: Bool; var picture: URL? }

enum PlexAccount {
    struct Pin: Sendable {
        let id: String
        let url: URL
    }

    static func requestPin() async throws -> Pin {
        let data = try await HTTP.data("POST", HTTP.url("https://plex.tv/api/v2/pins", [("strong", "true")]), headers: PlexIdentity.headers(token: nil))
        let record = try JSONDecoder().decode(PlexRecord.self, from: data)
        guard let id = record.string("id"), let code = record.string("code") else { throw PlexError.badResponse }
        // No forwardUrl: with an app's own address Plex opens its web app instead of the approval page.
        let query = HTTP.url("https://x/", [("clientID", PlexIdentity.clientID), ("code", code), ("context[device][product]", PlexIdentity.product)])?.query(percentEncoded: true) ?? ""
        guard let url = URL(string: "https://app.plex.tv/auth#?\(query)") else { throw PlexError.badResponse }
        return Pin(id: id, url: url)
    }

    /// The account token once the sign-in was approved in the browser.
    static func token(for pin: Pin) async throws -> String? {
        let data = try await HTTP.data("GET", URL(string: "https://plex.tv/api/v2/pins/\(pin.id)"), headers: PlexIdentity.headers(token: nil))
        return try JSONDecoder().decode(PlexRecord.self, from: data).string("authToken")
    }

    /// Everyone in the Plex Home.
    static func users(token: String) async throws -> [PlexUser] {
        let data = try await HTTP.data("GET", URL(string: "https://plex.tv/api/v2/home/users"), headers: PlexIdentity.headers(token: token))
        let answer = try JSONDecoder().decode(PlexRecord.self, from: data)
        return answer.records("users").compactMap { r in
            guard let id = r.string("uuid"), let name = r.string("friendlyName") ?? r.string("title") ?? r.string("username") else { return nil }
            return PlexUser(id: id, name: name, needsPin: r.bool("protected"), picture: r.string("thumb").flatMap { $0.hasPrefix("http") ? URL(string: $0) : nil })
        }
    }

    /// Whose token this is.
    static func user(token: String) async throws -> String? {
        try JSONDecoder().decode(PlexRecord.self, from: await HTTP.data("GET", URL(string: "https://plex.tv/api/v2/user"), headers: PlexIdentity.headers(token: token))).string("uuid")
    }

    /// Another user's token.
    static func become(_ user: PlexUser, pin: String?, token: String) async throws -> String {
        let data = try await HTTP.data("POST", HTTP.url("https://plex.tv/api/v2/home/users/\(user.id)/switch", pin.map { [("pin", $0)] } ?? []), headers: PlexIdentity.headers(token: token))
        guard let new = try JSONDecoder().decode(PlexRecord.self, from: data).string("authToken") else { throw PlexError.badResponse }
        return new
    }

    static func servers(token: String) async throws -> [MusicServer] {
        let url = HTTP.url("https://plex.tv/api/v2/resources", [("includeHttps", "1"), ("includeRelay", "1"), ("includeIPv6", "1")])
        let data = try await HTTP.data("GET", url, headers: PlexIdentity.headers(token: token))
        return try JSONDecoder().decode([PlexRecord].self, from: data).compactMap { r in
            guard r.string("provides")?.components(separatedBy: ",").contains("server") == true,
                  let id = r.string("clientIdentifier"), let access = r.string("accessToken") else { return nil }
            let connections = r.records("connections").compactMap { c -> MusicServer.Connection? in
                guard let uri = c.string("uri"), let address = c.string("address") else { return nil }
                return .init(uri: uri, address: address, port: c.int("port") ?? 32400, local: c.bool("local"), relay: c.bool("relay"))
            }
            return MusicServer(id: id, name: r.string("name") ?? "Plex Server", token: access, connections: connections)
        }
    }
}

// MARK: - Answers kept on disk

/// The server's last answers. Pages show them at once and then refresh; without a connection they're all there is.
enum AnswerCache {
    /// True: answer from disk or fail, without asking the server.
    @TaskLocal static var only = false

    /// Notes whether the server said anything new compared with what was kept.
    final class News: @unchecked Sendable {
        private let lock = NSLock()
        private var asked = 0, fresh = false
        func heard(_ new: Bool) { lock.withLock { asked += 1; if new { fresh = true } } }
        /// Only certain if every question went through here.
        var nothing: Bool { lock.withLock { asked > 0 && !fresh } }
    }
    @TaskLocal static var news: News?

    static let directory: URL = {
        // Not in the caches folder: iOS would empty it, and then nothing opens without a connection.
        Storage.folder("Library", movingFrom: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("\(Bundle.main.bundleIdentifier ?? "viebOmatics")/\(AppInfo.isDemo ? "Demo" : "Library")", isDirectory: true))
    }()
    private static func file(_ key: String) -> URL { directory.appendingPathComponent(AudioCache.fileName(key) + ".json") }
    static func read(_ key: String) -> Data? { try? Data(contentsOf: file(key)) }
    static func write(_ data: Data, _ key: String) { try? data.write(to: file(key), options: .atomic) }

    /// Asks the server and keeps the answer. Without a connection, the last answer has to do.
    static func through(_ key: String, keep: Bool, _ ask: () async throws -> Data) async throws -> Data {
        if only { if let kept = read(key) { return kept }; throw PlexError.unreachable }
        do {
            let data = try await ask()
            // The same answer again needn't be written again.
            let new = !keep || read(key) != data
            news?.heard(new)
            if keep, new { write(data, key) }
            return data
        } catch let error as URLError where error.code != .cancelled {
            guard let kept = read(key) else { throw error }
            return kept
        }
    }

    static func clear() {
        for url in (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [] { try? FileManager.default.removeItem(at: url) }
    }
}

// MARK: - Plex Media Server

struct PlexClient: MusicClient {
    let baseURL: String
    let token: String
    let serverID: String

    private static let leanItems = [("excludeElements", "Collection,Director,Image,UltraBlurColors"), ("excludeFields", "art,guid,summary,studio,updatedAt")]

    var headers: [String: String] { PlexIdentity.headers(token: token) }
    var usesHearts: Bool { false }
    var tagKinds: [TagKind] { TagKind.allCases }

    private func container(_ path: String, _ query: [(String, String)] = [], keep: Bool = true) async throws -> PlexRecord {
        let key = "\(serverID)|\(path)|\(query.map { "\($0.0)=\($0.1)" }.joined(separator: "&"))"
        let data = try await AnswerCache.through(key, keep: keep && !path.hasPrefix("/hubs/")) { try await HTTP.data("GET", HTTP.url(baseURL + path, query), headers: headers) }
        guard let box = try JSONDecoder().decode(PlexRecord.self, from: data).record("MediaContainer") else { throw PlexError.badResponse }
        return box
    }

    private func items(_ path: String, _ query: [(String, String)] = []) async throws -> [Item] {
        try await container(path, query + Self.leanItems).records("Metadata").compactMap(\.item)
    }

    private func send(_ method: String, _ path: String, _ query: [(String, String)] = []) async throws {
        try await HTTP.data(method, HTTP.url(baseURL + path, query), headers: headers)
    }

    // Browsing

    func libraries() async throws -> [MusicLibrary] {
        try await container("/library/sections").records("Directory").compactMap { r in
            guard r.string("type") == "artist", let id = r.string("key") else { return nil }
            return MusicLibrary(id: id, title: r.string("title") ?? "Music")
        }
    }

    func artists(_ library: String) async throws -> [Item] { try await items("/library/sections/\(library)/all", [("type", "8")]) }
    func albums(_ library: String) async throws -> [Item] { try await items("/library/sections/\(library)/all", [("type", "9")]) }
    func state(_ library: String) async throws -> String {
        // Songs too: they can join an album that's already there.
        try await withThrowingTaskGroup(of: String.self) { group in
            for type in ["8", "9", "10"] {
                group.addTask {
                    let box = try await container("/library/sections/\(library)/all", [("type", type), ("sort", "addedAt:desc"), ("X-Plex-Container-Start", "0"), ("X-Plex-Container-Size", "1")], keep: false)
                    let newest = box.records("Metadata").first
                    return "\(type):\(box.int("totalSize") ?? box.int("size") ?? 0)-\(newest?.string("ratingKey") ?? "")-\(newest?.int("addedAt") ?? 0)"
                }
            }
            return try await group.reduce(into: []) { $0.append($1) }.sorted().joined(separator: " ")
        }
    }
    func tracks(ofAlbum id: String) async throws -> [Item] { try await items("/library/metadata/\(id)/children").filter { $0.kind == .track } }

    func item(_ id: String) async throws -> Item? {
        try await container("/library/metadata/\(id)").records("Metadata").first?.item
    }

    func albums(ofArtist id: String, library: String) async throws -> [Item] {
        try await items("/library/sections/\(library)/all", [("type", "9"), ("artist.id", id)])
    }

    func tracks(ofArtist id: String, library: String) async throws -> [Item] {
        try await items("/library/sections/\(library)/all", [("type", "10"), ("artist.id", id)])
    }

    func appearances(of name: String, id: String, library: String) async throws -> [Item] {
        try await items("/library/sections/\(library)/all", [("type", "10"), ("track.originalTitle", name), ("artist.title!", name)]).filter { $0.grandparentTitle != name }
    }

    func lastPlayed(_ library: String) async throws -> [Item] {
        try await items("/library/sections/\(library)/all", [("type", "10"), ("viewCount>", "0"), ("sort", "lastViewedAt:desc"), ("X-Plex-Container-Start", "0"), ("X-Plex-Container-Size", "300")])
    }

    func plays(_ library: String) async throws -> [Item] {
        let last = try await lastPlayed(library)
        guard let log = try? await container("/status/sessions/history/all", [("librarySectionID", library), ("sort", "viewedAt:desc"), ("X-Plex-Container-Start", "0"), ("X-Plex-Container-Size", "1500")]).records("Metadata") else { return last }
        let songs = Dictionary(last.map { ($0.ratingKey, $0) }, uniquingKeysWith: { a, _ in a })
        let known = log.compactMap { r -> (song: Item, at: Int, account: Int)? in
            guard let song = r.string("ratingKey").flatMap({ songs[$0] }), let at = r.int("viewedAt") else { return nil }
            return (song, at, r.int("accountID") ?? 0)
        }
        // The owner is told about everybody's plays. Yours are the ones that agree with your own last plays.
        let votes = known.reduce(into: [Int: Int]()) { if abs($1.at - ($1.song.lastViewedAt ?? 0)) < 5 { $0[$1.account, default: 0] += 1 } }
        guard let me = votes.max(by: { $0.value < $1.value })?.key else { return last }
        let mine = known.filter { $0.account == me }.map { play in var song = play.song; song.lastViewedAt = play.at; return song }
        let told = Set(mine.map(\.ratingKey))
        return (mine + last.filter { !told.contains($0.ratingKey) }).sorted { ($0.lastViewedAt ?? 0) > ($1.lastViewedAt ?? 0) }
    }

    /// Only servers with sound analysis (Plex Pass) know this.
    func nearest(_ id: String) async throws -> [Item] {
        try await items("/library/metadata/\(id)/nearest", [("limit", "40"), ("maxDistance", "0.3")]).filter { $0.kind == .track }
    }

    func playlists(_ library: String) async throws -> [Item] {
        try await items("/playlists", [("playlistType", "audio"), ("sectionID", library)])
    }
    func tracks(ofPlaylist id: String) async throws -> [Item] { try await items("/playlists/\(id)/items").filter { $0.kind == .track } }

    func folder(_ library: String, parent: String?) async throws -> [Item] {
        let all = try await items("/library/sections/\(library)/folder", parent.map { [("parent", $0)] } ?? [])
        let folders = all.filter { $0.kind == .folder }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        return folders + all.filter { $0.kind == .track }.sorted(by: Item.albumOrder)
    }

    func collections(_ library: String) async throws -> [Item] {
        try await items("/library/sections/\(library)/collections").filter { $0.subtype == "artist" || $0.subtype == "album" }
    }
    func collectionItems(_ id: String) async throws -> [Item] { try await items("/library/collections/\(id)/children") }

    func tags(_ kind: TagKind, library: String) async throws -> [Tag] {
        try await container("/library/sections/\(library)/\(kind.field)", [("type", kind.isArtist ? "8" : "9")])
            .records("Directory").compactMap { r in r.string("key").map { Tag(id: $0, title: r.string("title") ?? $0) } }
    }
    func tagItems(_ kind: TagKind, tag: String, library: String, limit: Int?) async throws -> [Item] {
        // For a few examples, the ones you play most.
        let some = limit.map { [("sort", "viewCount:desc"), ("X-Plex-Container-Start", "0"), ("X-Plex-Container-Size", String($0))] } ?? []
        return try await items("/library/sections/\(library)/all", [("type", kind.isArtist ? "8" : "9"), (kind.field, tag)] + some)
    }

    func search(_ text: String, library: String) async throws -> [Item] {
        let box = try await container("/hubs/search", [("query", text), ("limit", "25"), ("includeCollections", "1"), ("contentDirectoryID", library), ("excludeFields", "summary")])
        return box.records("Hub").flatMap { $0.records("Metadata") }.compactMap(\.item)
    }

    func songs(_ library: String) async throws -> [Item] {
        var all: [Item] = []
        while true {
            let page = try await container("/library/sections/\(library)/all", [("type", "10"), ("excludeElements", "Collection,Director,Image,UltraBlurColors,Genre,Mood,Style,Guid"), ("excludeFields", "art,guid,summary,studio,updatedAt,parentThumb,grandparentThumb,grandparentArt"),
                                                                                  ("X-Plex-Container-Start", String(all.count)), ("X-Plex-Container-Size", "2000")], keep: false)
            let found = page.records("Metadata").compactMap(\.item)
            all += found
            guard found.count >= 2000, all.count < (page.int("totalSize") ?? 0) else { return all }
        }
    }

    // Changes

    private func uri(_ ids: [String]) -> String {
        "server://\(serverID)/com.plexapp.plugins.library/library/metadata/\(ids.joined(separator: ","))"
    }

    func rate(_ id: String, stars: Double) async throws {
        try await send("GET", "/:/rate", [("identifier", "com.plexapp.plugins.library"), ("key", id), ("rating", String(stars > 0 ? stars * 2 : -1))])
    }
    func createPlaylist(_ title: String, tracks: [String], library: String) async throws {
        let target = tracks.isEmpty ? "server://\(serverID)/com.plexapp.plugins.library/library/sections/\(library)" : uri(tracks)
        try await send("POST", "/playlists", [("type", "audio"), ("title", title), ("smart", "0"), ("uri", target)])
    }
    func rename(playlist id: String, to title: String) async throws { try await send("PUT", "/playlists/\(id)", [("title", title)]) }
    func delete(_ list: Item) async throws { try await send("DELETE", (list.kind == .collection ? "/library/collections/" : "/playlists/") + list.ratingKey) }
    func add(_ tracks: [String], toPlaylist id: String) async throws { try await send("PUT", "/playlists/\(id)/items", [("uri", uri(tracks))]) }
    func remove(_ track: Item, fromPlaylist id: String) async throws {
        guard let entry = track.playlistItemID else { return }
        try await send("DELETE", "/playlists/\(id)/items/\(entry)")
    }

    func createCollection(_ title: String, with item: Item, library: String) async throws {
        try await send("POST", "/library/collections", [("type", item.kind == .artist ? "8" : "9"), ("title", title), ("smart", "0"), ("sectionId", library), ("uri", uri([item.ratingKey]))])
    }
    func add(_ item: Item, toCollection id: String) async throws { try await send("PUT", "/library/collections/\(id)/items", [("uri", uri([item.ratingKey]))]) }
    func remove(_ item: Item, fromCollection id: String) async throws { try await send("DELETE", "/library/collections/\(id)/items/\(item.ratingKey)") }

    func timeline(_ track: Item, state: String, position: Double) async {
        try? await send("GET", "/:/timeline", [
            ("type", "music"), ("key", track.key), ("ratingKey", track.ratingKey), ("state", state),
            ("time", String(Int(position * 1000))), ("playbackTime", String(Int(position * 1000))),
            ("duration", String(Int(track.duration ?? 0))), ("context", "source:content.library"), ("hasMDE", "1"),
        ])
    }

    // Media

    func imageURL(_ path: String, size: Int) -> URL? {
        HTTP.url(baseURL + "/photo/:/transcode", [("width", "\(size)"), ("height", "\(size)"), ("minSize", "1"), ("upscale", "1"), ("url", path)])
    }

    func cacheName(for track: Item) -> String? { track.part.map { "\(serverID)|\($0.key)|\($0.size ?? 0)" } }

    /// The original file, straight from the server.
    func audioItem(for track: Item, id: UUID) -> AudioItem? {
        guard let part = track.part, let url = URL(string: baseURL + part.key) else { return nil }
        // Some files get a 500 from the normal address although they're fine; as a download they arrive.
        return AudioItem(id: id, url: url, others: [HTTP.url(baseURL + part.key, [("download", "1")])].compactMap { $0 }, headers: headers,
                         fileName: "track.\(part.container ?? URL(string: part.key)?.pathExtension ?? "")",
                         cacheName: cacheName(for: track),
                         fallback: convertedURL(for: track, kbps: 320), album: track.parentRatingKey, place: track.place)
    }

    func convertedURL(for track: Item, kbps: Int) -> URL? {
        HTTP.url(baseURL + "/music/:/transcode/universal/start.mp3", [
            ("path", track.key), ("mediaIndex", "0"), ("partIndex", "0"), ("protocol", "http"),
            ("directPlay", "0"), ("directStream", "0"), ("directStreamAudio", "0"), ("hasMDE", "1"), ("musicBitrate", "\(kbps)"),
            ("session", UUID().uuidString),
            ("X-Plex-Client-Profile-Extra", "add-transcode-target(type=musicProfile&context=streaming&protocol=http&container=mp3&audioCodec=mp3)"),
        ])
    }
}
