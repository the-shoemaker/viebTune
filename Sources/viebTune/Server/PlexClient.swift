import Foundation

enum PlexError: LocalizedError {
    case status(Int), unreachable, badResponse

    var isServerFault: Bool { if case .status(500...) = self { true } else { false } }

    var errorDescription: String? {
        switch self {
        case .status(401): say("Your sign-in has expired. Sign in again in the settings.")
        case .status(403): say("Your account isn’t allowed to do that on this server.")
        case .status(404): say("It isn’t on the server any more.")
        case .status(let code): say("The server answered with an error (\(code)).")
        case .unreachable: say("Your server can’t be reached.")
        case .badResponse: say("The server sent something unexpected.")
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
        return URLSession(configuration: config, delegate: Redirects(), delegateQueue: nil)
    }()

    /// Keys, cookies and tokens are meant for one server. Sent on to another one, the request goes there without them.
    final class Redirects: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? {
            HTTP.redirected(request, from: response.url ?? task.originalRequest?.url)
        }
    }
    static func redirected(_ request: URLRequest, from old: URL?) -> URLRequest {
        guard let old, let new = request.url else { return request }
        func port(_ url: URL) -> Int { url.port ?? (url.scheme?.lowercased() == "https" ? 443 : 80) }
        // The same server, only encrypted from now on, may have them.
        let isSame = old.host?.lowercased() == new.host?.lowercased() && (new.scheme?.lowercased() == "https" || old.scheme?.lowercased() == "http") && (port(old) == port(new) || (port(old) == 80 && port(new) == 443))
        guard !isSame else { return request }
        var request = request
        for name in ["X-Plex-Token", "X-Api-Key", "Authorization", "Cookie", "CF-Access-Client-Id", "CF-Access-Client-Secret"] { request.setValue(nil, forHTTPHeaderField: name) }
        return request
    }

    /// In the house, or on a private network: an address that nobody outside can listen in on, and that rarely has a certificate.
    static func isLocal(_ host: String) -> Bool {
        let host = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host.contains(":") { return host == "::1" || host.hasPrefix("fe80") || host.hasPrefix("fc") || host.hasPrefix("fd") }
        let parts = host.split(separator: ".").map(String.init), numbers = parts.compactMap { UInt8($0) }
        if parts.count == 4, numbers.count == 4 {
            return numbers[0] == 10 || numbers[0] == 127 || (numbers[0] == 192 && numbers[1] == 168) || (numbers[0] == 172 && (16...31).contains(numbers[1]))
                || (numbers[0] == 169 && numbers[1] == 254) || (numbers[0] == 100 && (64...127).contains(numbers[1])) // Tailscale's
        }
        return parts.count == 1 || ["local", "lan", "home", "internal", "localdomain", "intranet", "box"].contains(parts.last ?? "") || host.hasSuffix(".home.arpa") || host.hasSuffix(".ts.net")
    }

    /// Asks over a connection of its own: one that died quietly would make a healthy server look gone.
    static func ask(_ url: URL?, headers: [String: String], timeout: TimeInterval) async throws -> Data {
        let own = URLSession(configuration: .ephemeral, delegate: Redirects(), delegateQueue: nil)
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
    static func data(_ method: String = "GET", _ url: URL?, headers: [String: String], timeout: TimeInterval? = nil, body: Data? = nil, type: String = "application/json", over session: URLSession = session) async throws -> Data {
        guard let url else { throw PlexError.badResponse }
        var request = URLRequest(url: url)
        request.httpMethod = method
        if let timeout { request.timeoutInterval = timeout }
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        if let body { request.httpBody = body; request.setValue(type, forHTTPHeaderField: "Content-Type") }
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
        let id: String, code: String
        let url: URL
    }

    static func requestPin() async throws -> Pin {
        #if os(watchOS)
        // Four letters, short enough to be typed in somewhere else.
        let kind: [(String, String)] = []
        #else
        let kind = [("strong", "true")]
        #endif
        let data = try await HTTP.data("POST", HTTP.url("https://plex.tv/api/v2/pins", kind), headers: PlexIdentity.headers(token: nil))
        let record = try JSONDecoder().decode(PlexRecord.self, from: data)
        guard let id = record.string("id"), let code = record.string("code") else { throw PlexError.badResponse }
        // No forwardUrl: with an app's own address Plex opens its web app instead of the approval page.
        let query = HTTP.url("https://x/", [("clientID", PlexIdentity.clientID), ("code", code), ("context[device][product]", PlexIdentity.product)])?.query(percentEncoded: true) ?? ""
        guard let url = URL(string: "https://app.plex.tv/auth#?\(query)") else { throw PlexError.badResponse }
        return Pin(id: id, code: code, url: url)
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
    /// True: only what the server says right now. For changing something, old answers are of no use.
    @TaskLocal static var fresh = false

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
            .appendingPathComponent("\(AppInfo.id)/\(AppInfo.isDemo ? "Demo" : "Library")", isDirectory: true))
    }()
    private static func file(_ key: String) -> URL { directory.appendingPathComponent(AudioCache.fileName(key) + ".json") }
    static func read(_ key: String) -> Data? { try? Data(contentsOf: file(key)) }
    static func write(_ data: Data, _ key: String) { try? data.write(to: file(key), options: .atomic) }

    /// Asks the server and keeps the answer. Without a connection, the last answer has to do.
    static func through(_ key: String, keep: Bool, _ ask: () async throws -> Data) async throws -> Data {
        if only { if let kept = read(key) { AudioCache.touch(file(key)); return kept }; throw PlexError.unreachable }
        do {
            let data = try await ask()
            // The same answer again needn't be written again.
            let new = !keep || read(key) != data
            news?.heard(new)
            if keep { if new { write(data, key) } else { AudioCache.touch(file(key)) } }
            return data
        } catch {
            // A proxy in front of a server that's switched off answers in its place, with an error of its own.
            guard keep, !fresh, isAbsence(error) || isRefusal(error) || (error as? PlexError)?.isServerFault == true, let kept = read(key) else { throw error }
            return kept
        }
    }

    /// Nobody there, as opposed to a server that says no.
    static func isAbsence(_ error: Error) -> Bool {
        if let error = error as? URLError { return error.code != .cancelled }
        switch error as? PlexError { case .status(502...504), .status(520...530), .unreachable: return true; default: return false }
    }

    /// The sign-in has ended. What was there before stays on screen until it's renewed.
    static func isRefusal(_ error: Error) -> Bool { if case .status(401)? = error as? PlexError { true } else { false } }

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

    private static let leanLists = [("excludeElements", "Collection,Director,Image,UltraBlurColors"), ("excludeFields", "art,guid,studio,updatedAt")]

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

    // Settings of this app. Plex has no place for them, so they're what's written about a playlist, which every user has for themselves.

    static let notesTitle = "viebTune Settings"
    /// Which playlist it is, by server and sign-in. It's asked for often.
    private final class Known: @unchecked Sendable {
        private let lock = NSLock()
        private var ids: [String: String] = [:]
        subscript(_ place: String) -> String? { get { lock.withLock { ids[place] } } set { lock.withLock { ids[place] = newValue } } }
    }
    private static let known = Known()
    private func notesList() async throws -> PlexRecord? {
        let place = serverID + token
        if let id = Self.known[place], let one = try? await container("/playlists/" + id, keep: false).records("Metadata").first, one.string("title") == Self.notesTitle { return one }
        // Two devices may have made one at the same moment: all take the older one.
        let found = try await container("/playlists", [("playlistType", "audio")], keep: false).records("Metadata").filter { $0.string("title") == Self.notesTitle }.min { (Int($0.string("ratingKey") ?? "") ?? .max) < (Int($1.string("ratingKey") ?? "") ?? .max) }
        Self.known[place] = found?.string("ratingKey")
        return found
    }
    func notes() async throws -> String? { try await notesList()?.string("summary") }
    func keepNotes(_ text: String, library: String) async throws {
        var id = try await notesList()?.string("ratingKey")
        if id == nil {
            // A playlist needs something in it to begin with: whichever song comes first.
            guard let one = try await container("/library/sections/\(library)/all", [("type", "10"), ("X-Plex-Container-Start", "0"), ("X-Plex-Container-Size", "1")], keep: false).records("Metadata").first?.string("ratingKey") else { throw PlexError.badResponse }
            try await send("POST", "/playlists", [("type", "audio"), ("title", Self.notesTitle), ("smart", "0"), ("uri", uri([one]))])
            id = try await notesList()?.string("ratingKey")
        }
        guard let id else { throw PlexError.badResponse }
        try await send("PUT", "/playlists/\(id)", [("summary", text)])
        // A server that cut it short would hand every device half of it.
        guard try await notesList()?.string("summary") == text else { throw PlexError.badResponse }
    }

    // Browsing

    func libraries() async throws -> [MusicLibrary] {
        // Never from memory: this is also how it's found out that a sign-in has ended.
        try await container("/library/sections", keep: false).records("Directory").compactMap { r in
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
        try await record(of: id)?.item
    }
    func record(of id: String) async throws -> PlexRecord? { try await container("/library/metadata/\(id)").records("Metadata").first }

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
        // With what's written about them, which other lists leave out.
        try await container("/playlists", [("playlistType", "audio"), ("sectionID", library)] + Self.leanLists).records("Metadata").compactMap(\.item).filter { $0.title != Self.notesTitle }
    }
    func tracks(ofPlaylist id: String) async throws -> [Item] { try await items("/playlists/\(id)/items").filter { $0.kind == .track } }

    func folder(_ library: String, parent: String?) async throws -> [Item] {
        let all = try await items("/library/sections/\(library)/folder", parent.map { [("parent", $0)] } ?? [])
        let folders = all.filter { $0.kind == .folder }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        return folders + all.filter { $0.kind == .track }.sorted(by: Item.albumOrder)
    }

    func collections(_ library: String) async throws -> [Item] {
        try await container("/library/sections/\(library)/collections", Self.leanLists).records("Metadata").compactMap(\.item).filter { $0.subtype == "artist" || $0.subtype == "album" }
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
        var all: [Item] = [], read = 0
        while true {
            let page = try await container("/library/sections/\(library)/all", [("type", "10"), ("excludeElements", "Collection,Director,Image,UltraBlurColors,Genre,Mood,Style,Guid"), ("excludeFields", "art,guid,summary,studio,updatedAt,parentThumb,grandparentThumb,grandparentArt"),
                                                                                  ("X-Plex-Container-Start", String(read)), ("X-Plex-Container-Size", "2000")], keep: false)
            // Counted before anything unreadable is left out, or one odd song would end the list there.
            let found = page.records("Metadata")
            all += found.compactMap(\.item); read += found.count
            guard found.count >= 2000, read < (page.int("totalSize") ?? 0) else { return all }
        }
    }

    func paths(_ library: String, playlist: String?) async throws -> [String: String] {
        var all: [String: String] = [:], read = 0
        while true {
            let page = try await container(playlist.map { "/playlists/\($0)/items" } ?? "/library/sections/\(library)/all", [("type", "10"), ("excludeElements", "Collection,Director,Image,UltraBlurColors,Genre,Mood,Style,Guid"), ("excludeFields", "art,guid,summary,studio,updatedAt,thumb,parentThumb,grandparentThumb,grandparentArt"),
                                                                                                     ("X-Plex-Container-Start", String(read)), ("X-Plex-Container-Size", "2000")], keep: false)
            let found = page.records("Metadata")
            for song in found { if let id = song.string("ratingKey"), let path = song.records("Media").first?.records("Part").first?.string("file") { all[id] = path } }
            read += found.count
            guard found.count >= 2000, read < (page.int("totalSize") ?? 0) else { return all }
        }
    }

    func ratedSongs(_ library: String) async throws -> [Item] {
        var all: [Item] = [], read = 0
        while true {
            let page = try await items("/library/sections/\(library)/all", [("type", "10"), ("sort", "userRating:desc"), ("X-Plex-Container-Start", String(read)), ("X-Plex-Container-Size", "500")])
            read += page.count
            let rated = page.filter { ($0.userRating ?? 0) > 0 }
            all += rated
            // Unrated ones come last.
            guard page.count >= 500, rated.count == page.count else { return all }
        }
    }

    // Changes

    private func uri(_ ids: [String]) -> String {
        "server://\(serverID)/com.plexapp.plugins.library/library/metadata/\(ids.joined(separator: ","))"
    }

    func rate(_ id: String, stars: Double) async throws {
        try await send("GET", "/:/rate", [("identifier", "com.plexapp.plugins.library"), ("key", id), ("rating", String(stars > 0 ? stars * 2 : -1))])
    }
    /// Ids travel in the address, which can't get endlessly long.
    private static let atOnce = 100

    func createPlaylist(_ title: String, tracks: [String], library: String) async throws -> String? {
        func create(_ uri: String?) async throws -> PlexRecord? {
            let data = try await HTTP.data("POST", HTTP.url(baseURL + "/playlists", [("type", "audio"), ("title", title), ("smart", "0")] + (uri.map { [("uri", $0)] } ?? [])), headers: headers)
            return (try? JSONDecoder().decode(PlexRecord.self, from: data))?.record("MediaContainer")?.records("Metadata").first
        }
        guard tracks.isEmpty else {
            let id = try await create(uri(Array(tracks.prefix(Self.atOnce))))?.string("ratingKey")
            if tracks.count > Self.atOnce, let id { try await add(Array(tracks.dropFirst(Self.atOnce)), toPlaylist: id) }
            return id
        }
        // Without songs it's empty. Servers that insist on some get their library's address, and lose whatever they made of it.
        do { return try await create(nil)?.string("ratingKey") } catch PlexError.status(400) {
            let made = try await create("server://\(serverID)/com.plexapp.plugins.library/library/sections/\(library)")
            guard let id = made?.string("ratingKey") else { return nil }
            if (made?.int("leafCount") ?? 0) > 0 { try await send("DELETE", "/playlists/\(id)/items") }
            return id
        }
    }
    func rename(_ list: Item, to title: String) async throws {
        if list.kind == .collection { try await send("PUT", "/library/metadata/\(list.ratingKey)", [("title.value", title), ("title.locked", "1")]) }
        else { try await send("PUT", "/playlists/\(list.ratingKey)", [("title", title)]) }
    }
    func describe(_ list: Item, as text: String) async throws {
        if list.kind == .collection { try await send("PUT", "/library/metadata/\(list.ratingKey)", [("summary.value", text), ("summary.locked", text.isEmpty ? "0" : "1")]) }
        else { try await send("PUT", "/playlists/\(list.ratingKey)", [("summary", text)]) }
    }
    func removePicture(of list: Item) async throws { try await send("DELETE", "/library/metadata/\(list.ratingKey)/thumb") }
    func setPicture(_ jpeg: Data, of list: Item) async throws {
        try await HTTP.data("POST", HTTP.url(baseURL + "/library/metadata/\(list.ratingKey)/posters"), headers: headers, body: jpeg, type: "image/jpeg")
    }
    func delete(_ list: Item) async throws { try await send("DELETE", (list.kind == .collection ? "/library/collections/" : "/playlists/") + list.ratingKey) }
    func add(_ tracks: [String], toPlaylist id: String) async throws {
        for start in stride(from: 0, to: tracks.count, by: Self.atOnce) { try await send("PUT", "/playlists/\(id)/items", [("uri", uri(Array(tracks[start..<min(start + Self.atOnce, tracks.count)])))]) }
    }
    func remove(_ tracks: [Item], fromPlaylist id: String) async throws {
        for entry in tracks.compactMap(\.playlistItemID) { try await send("DELETE", "/playlists/\(id)/items/\(entry)") }
    }
    func move(_ track: Item, after: Item?, to index: Int, inPlaylist id: String) async throws {
        guard let entry = track.playlistItemID else { return }
        try await send("PUT", "/playlists/\(id)/items/\(entry)/move", after?.playlistItemID.map { [("after", String($0))] } ?? [])
    }

    #if !os(watchOS)
    // Playlists that fill themselves

    func canFill(_ library: String) -> Bool { true }

    private func genres(_ library: String) async throws -> [String: String] { Dictionary(try await tags(.albumGenres, library: library).map { ($0.title, $0.id) }, uniquingKeysWith: { a, _ in a }) }

    /// The songs that fit, as an address inside the server.
    private func uri(_ rules: SmartRules, library: String) async throws -> String {
        let asksGenre = !rules.filter["genre"].isEmpty || rules.filter.rules.contains { $0.field == "genre" }
        guard let query = PlexRules.write(rules, genres: asksGenre ? try await genres(library) : [:]) else { throw SmartRules.NotHere() }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        let text = query.map { "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0.1)" }.joined(separator: "&")
        return "server://\(serverID)/com.plexapp.plugins.library/library/sections/\(library)/all?type=10&\(text)"
    }
    func createSmart(_ title: String, _ rules: SmartRules, library: String) async throws -> String? {
        let data = try await HTTP.data("POST", HTTP.url(baseURL + "/playlists", [("type", "audio"), ("title", title), ("smart", "1"), ("uri", try await uri(rules, library: library))]), headers: headers)
        return (try? JSONDecoder().decode(PlexRecord.self, from: data))?.record("MediaContainer")?.records("Metadata").first?.string("ratingKey")
    }
    /// The library and the question in a smart playlist's address, which arrives as `library://…/directory/…` from some servers, escaped once more.
    private func content(of list: Item) async throws -> (library: String, query: String)? {
        guard var text = try await AnswerCache.$fresh.withValue(true, operation: { try await container("/playlists/\(list.ratingKey)", keep: false) }).records("Metadata").first?.string("content") else { return nil }
        if !text.contains("/library/sections/") || !text.contains("?") { text = text.removingPercentEncoding ?? text }
        guard let start = text.range(of: "/library/sections/"), let cut = text[start.upperBound...].firstIndex(of: "?") else { return nil }
        return (String(text[start.upperBound..<cut].prefix { $0 != "/" }), String(text[text.index(after: cut)...]))
    }
    func rules(of list: Item) async throws -> SmartRules? {
        guard let (library, query) = try await content(of: list) else { return nil }
        return PlexRules.read(query, genres: query.contains("genre") ? try await genres(library) : [:])
    }
    func setRules(_ rules: SmartRules, of list: Item) async throws {
        guard let library = try await content(of: list)?.library else { throw PlexError.badResponse }
        try await send("PUT", "/playlists/\(list.ratingKey)/items", [("uri", try await uri(rules, library: library))])
    }
    #endif

    func canSort(collection id: String) -> Bool { true }
    func move(_ item: Item, after: Item?, inCollection id: String) async throws {
        // Until it's told to keep one of its own, the server sorts a collection by date.
        try await send("PUT", "/library/metadata/\(id)/prefs", [("collectionSort", "2")])
        try await send("PUT", "/library/collections/\(id)/items/\(item.ratingKey)/move", after.map { [("after", $0.ratingKey)] } ?? [])
    }

    func createCollection(_ title: String, with item: Item, library: String) async throws {
        try await send("POST", "/library/collections", [("type", item.kind == .artist ? "8" : "9"), ("title", title), ("smart", "0"), ("sectionId", library), ("uri", uri([item.ratingKey]))])
    }
    func add(_ item: Item, toCollection id: String) async throws { try await send("PUT", "/library/collections/\(id)/items", [("uri", uri([item.ratingKey]))]) }
    func remove(_ item: Item, fromCollection id: String) async throws { try await send("DELETE", "/library/collections/\(id)/items/\(item.ratingKey)") }

    func timeline(_ track: Item, state: String, position: Double) async {
        _ = try? await HTTP.data("GET", HTTP.url(baseURL + "/:/timeline", [
            ("type", "music"), ("key", track.key), ("ratingKey", track.ratingKey), ("state", state),
            ("time", String(Int(position * 1000))), ("playbackTime", String(Int(position * 1000))),
            ("duration", String(Int(track.duration ?? 0))), ("context", "source:content.library"), ("hasMDE", "1"),
        ]), headers: headers, timeout: 10)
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
