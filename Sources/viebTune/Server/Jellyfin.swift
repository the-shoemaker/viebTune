import Foundation

enum JellyfinAccount {
    static func headers(token: String?) -> [String: String] {
        var parts = ["Client=\"\(PlexIdentity.product)\"", "Device=\"\(Platform.clientName)\"", "DeviceId=\"\(PlexIdentity.clientID)\"", "Version=\"\(AppInfo.version)\""]
        if let token { parts.insert("Token=\"\(token)\"", at: 0) }
        return ["Accept": "application/json", "User-Agent": "viebTune/\(AppInfo.version) (\(Platform.name))", "Authorization": "MediaBrowser " + parts.joined(separator: ", ")]
    }

    static func identify(_ address: String, timeout: TimeInterval) async -> (id: String, name: String)? {
        guard let data = try? await HTTP.data("GET", URL(string: address + "/System/Info/Public"), headers: ["Accept": "application/json"], timeout: timeout),
              let info = try? JSONDecoder().decode(PlexRecord.self, from: data), let id = info.string("Id") else { return nil }
        return (id, info.string("ServerName") ?? "Jellyfin")
    }

    /// People type "192.168.1.5" or "music.example.com"; the usual ports and encryption are tried in turn.
    static func find(_ typed: String) async throws -> (address: String, id: String, name: String) {
        var text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        guard !text.isEmpty else { throw Problem.notFound }
        var options = [text], local = true
        if !text.contains("://") {
            let host = text.split(separator: "/").first.map(String.init) ?? text
            let hasPort = host.hasPrefix("[") ? host.contains("]:") : host.contains(":")
            let name = host.hasPrefix("[") ? String(host.dropFirst().prefix { $0 != "]" }) : host.split(separator: ":").first.map(String.init) ?? host
            local = HTTP.isLocal(name)
            // Next comes the password: never without encryption to somewhere out there, unless "http://" was typed.
            options = local ? ["https://" + text, "http://" + text] : ["https://" + text]
            if !hasPort, !text.contains("/") { if local { options.insert("http://\(text):8096", at: 1) }; options.append("https://\(text):8920") }
        }
        let tries = options.map { option in Task { await identify(option, timeout: 6) } }
        for (option, task) in zip(options, tries) { if let found = await task.value { return (option, found.id, found.name) } }
        throw await !Connection.shared.isOnline ? Problem.offline : local ? Problem.notFound : Problem.notEncrypted
    }

    enum Problem: LocalizedError {
        case notFound, notEncrypted, offline, wrongPassword, noQuickConnect
        var errorDescription: String? {
            switch self {
            case .notFound:
                #if os(iOS)
                say("No Jellyfin server answers at this address. Is it running, and may viebTune use the local network? (Settings › Privacy & Security › Local Network)")
                #else
                say("No Jellyfin server answers at this address. Is it running, and may viebTune use the local network? (System Settings › Privacy & Security › Local Network)")
                #endif
            case .notEncrypted: "No Jellyfin server answers at this address over an encrypted connection. If yours has none, type http:// in front. Your password then travels unprotected."
            case .offline: say("You’re offline. Connect to the internet or your network, then try again.")
            case .wrongPassword: say("The name or password isn’t right.")
            case .noQuickConnect: say("Quick Connect is turned off on this server.")
            }
        }
    }

    private static func post(_ address: String, _ path: String, _ body: [String: String]) async throws -> PlexRecord {
        let data = try await HTTP.data("POST", URL(string: address + path), headers: headers(token: nil), body: JSONEncoder().encode(body))
        return try JSONDecoder().decode(PlexRecord.self, from: data)
    }

    private static func server(_ place: (address: String, id: String, name: String), _ answer: PlexRecord) throws -> MusicServer {
        guard let token = answer.string("AccessToken"), let user = answer.record("User")?.string("Id") else { throw PlexError.badResponse }
        return MusicServer(id: place.id, name: place.name, token: token,
                           connections: [.init(uri: place.address, address: "", port: 0, local: false, relay: false)], kind: .jellyfin, userID: user)
    }

    static func signIn(_ typed: String, name: String, password: String) async throws -> MusicServer {
        let place = try await find(typed)
        do { return try server(place, await post(place.address, "/Users/AuthenticateByName", ["Username": name, "Pw": password])) }
        catch PlexError.status(400...403) { throw Problem.wrongPassword }
    }

    /// Shows a code to approve in another Jellyfin app, instead of typing a password.
    static func quickConnect(_ typed: String, show: @MainActor (String) -> Void) async throws -> MusicServer {
        let place = try await find(typed)
        guard let start = try? await post(place.address, "/QuickConnect/Initiate", [:]), let secret = start.string("Secret"), let code = start.string("Code") else { throw Problem.noQuickConnect }
        await show(code)
        while true {
            try await Task.sleep(for: .seconds(2))
            let data = try await HTTP.data("GET", HTTP.url(place.address + "/QuickConnect/Connect", [("secret", secret)]), headers: headers(token: nil))
            if try JSONDecoder().decode(PlexRecord.self, from: data).bool("Authenticated") { break }
        }
        return try server(place, await post(place.address, "/Users/AuthenticateWithQuickConnect", ["Secret": secret]))
    }

    static func signOut(_ server: MusicServer) async {
        guard let address = server.connections.first?.uri else { return }
        _ = try? await HTTP.data("POST", URL(string: address + "/Sessions/Logout"), headers: headers(token: server.token), timeout: 8)
    }
}

struct JellyfinClient: MusicClient {
    let baseURL: String
    let token: String
    let serverID: String
    let userID: String

    var headers: [String: String] { JellyfinAccount.headers(token: token) }
    var usesHearts: Bool { true }
    var tagKinds: [TagKind] { [.albumGenres, .artistGenres] }

    private func get(_ path: String, _ query: [(String, String)] = []) async throws -> PlexRecord {
        let data = try await AnswerCache.through("\(serverID)|\(userID)|\(path)|\(query)", keep: !query.contains { $0.0 == "searchTerm" || $0.0 == "EnableTotalRecordCount" || $0.0 == "StartIndex" } && path != "/UserViews") {
            try await HTTP.data("GET", HTTP.url(baseURL + path, [("userId", userID)] + query), headers: headers)
        }
        return try JSONDecoder().decode(PlexRecord.self, from: data)
    }

    private func items(_ path: String = "/Items", _ query: [(String, String)]) async throws -> [Item] {
        try await get(path, query).records("Items").compactMap(Self.item)
    }

    private func all(_ type: String, in library: String?, _ more: [(String, String)] = []) async throws -> [Item] {
        var query = [("IncludeItemTypes", type), ("Recursive", "true")]
        if let library { query.append(("ParentId", library)) }
        if !more.contains(where: { $0.0 == "SortBy" }) { query += [("SortBy", "SortName")] }
        let fields = type == "Audio" ? "MediaSources,Genres" : "Genres,DateCreated,SortName,ChildCount,Overview"
        return try await items("/Items", query + [("Fields", fields)] + more)
    }

    private func send(_ method: String, _ path: String, _ query: [(String, String)] = [], body: [String: Any]? = nil) async throws {
        try await HTTP.data(method, HTTP.url(baseURL + path, query), headers: headers, body: body.map { try JSONSerialization.data(withJSONObject: $0) })
    }

    // Settings of this app, in the place Jellyfin has for that

    private static let notesPath = "/DisplayPreferences/viebtune"
    func notes() async throws -> String? {
        let data = try await HTTP.data("GET", HTTP.url(baseURL + Self.notesPath, [("userId", userID), ("client", "viebTune")]), headers: headers)
        return try JSONDecoder().decode(PlexRecord.self, from: data).record("CustomPrefs")?.string("settings")
    }
    func keepNotes(_ text: String, library: String) async throws {
        try await send("POST", Self.notesPath, [("userId", userID), ("client", "viebTune")], body: ["Id": "viebtune", "Client": "viebTune", "CustomPrefs": ["settings": text]])
    }

    // Browsing

    func libraries() async throws -> [MusicLibrary] {
        try await get("/UserViews").records("Items").compactMap { r in
            guard r.string("CollectionType") == "music", let id = r.string("Id") else { return nil }
            return MusicLibrary(id: id, title: r.string("Name") ?? "Music")
        }
    }

    func artists(_ library: String) async throws -> [Item] {
        try await items("/Artists/AlbumArtists", [("ParentId", library), ("Fields", "Genres,DateCreated,SortName"), ("SortBy", "SortName")])
    }

    func state(_ library: String) async throws -> String {
        var parts: [String] = []
        for type in ["MusicAlbum", "Audio"] {
            let box = try await get("/Items", [("IncludeItemTypes", type), ("Recursive", "true"), ("ParentId", library), ("SortBy", "DateCreated"), ("SortOrder", "Descending"), ("Limit", "1"), ("EnableTotalRecordCount", "true")])
            parts.append("\(type):\(box.int("TotalRecordCount") ?? 0)-\(box.records("Items").first?.string("Id") ?? "")")
        }
        return parts.joined(separator: " ")
    }

    /// Jellyfin remembers plays per song, so each album takes over its songs' last play.
    func albums(_ library: String) async throws -> [Item] {
        async let found = all("MusicAlbum", in: library)
        let played = (try? await all("Audio", in: library, [("SortBy", "DatePlayed"), ("SortOrder", "Descending"), ("Filters", "IsPlayed"), ("Limit", "400")])) ?? []
        let last = Dictionary(played.compactMap { t in t.parentRatingKey.flatMap { id in t.lastViewedAt.map { (id, $0) } } }, uniquingKeysWith: max)
        let plays = Dictionary(played.compactMap { t in t.parentRatingKey.flatMap { id in t.plays.map { (id, $0) } } }, uniquingKeysWith: +)
        return try await found.map { album in
            var album = album
            album.lastViewedAt = last[album.ratingKey] ?? album.lastViewedAt
            album.plays = plays[album.ratingKey] ?? album.plays
            return album
        }
    }

    func item(_ id: String) async throws -> Item? { Self.item(try await get("/Items/\(id)")) }
    /// A single one comes with everything there is.
    func record(of id: String) async throws -> PlexRecord? { try await get("/Items/\(id)") }

    func tracks(ofAlbum id: String) async throws -> [Item] {
        try await items("/Items", [("ParentId", id), ("IncludeItemTypes", "Audio"), ("Recursive", "true"), ("Fields", "MediaSources,Genres"), ("SortBy", "ParentIndexNumber,IndexNumber,SortName")])
    }
    func albums(ofArtist id: String, library: String) async throws -> [Item] { try await all("MusicAlbum", in: library, [("AlbumArtistIds", id)]) }
    func tracks(ofArtist id: String, library: String) async throws -> [Item] { try await all("Audio", in: library, [("AlbumArtistIds", id)]) }
    func appearances(of name: String, id: String, library: String) async throws -> [Item] {
        try await all("Audio", in: library, [("ContributingArtistIds", id)])
    }
    func nearest(_ id: String) async throws -> [Item] {
        try await items("/Items/\(id)/InstantMix", [("Limit", "40"), ("Fields", "MediaSources,Genres")]).filter { $0.ratingKey != id }
    }
    func lastPlayed(_ library: String) async throws -> [Item] {
        try await all("Audio", in: library, [("SortBy", "DatePlayed"), ("SortOrder", "Descending"), ("Filters", "IsPlayed"), ("Limit", "300")])
    }

    func folder(_ library: String, parent: String?) async throws -> [Item] {
        try await get("/Items", [("ParentId", parent ?? library), ("Fields", "MediaSources"), ("SortBy", "IsFolder,IndexNumber,SortName")]).records("Items").compactMap { r in
            guard var item = Self.item(r) else { return nil }
            if item.kind != .track {
                guard r.bool("IsFolder") else { return nil }
                item.key = "folder?parent=\(item.ratingKey)"; item.kind = .folder; item.ratingKey = ""
            }
            return item
        }
    }

    func tags(_ kind: TagKind, library: String) async throws -> [Tag] {
        guard tagKinds.contains(kind) else { return [] }
        return try await get("/MusicGenres", [("ParentId", library), ("IncludeItemTypes", kind.isArtist ? "MusicArtist" : "MusicAlbum"), ("SortBy", "SortName")]).records("Items")
            .compactMap { r in r.string("Name").map { Tag(id: $0, title: $0) } }
    }
    func tagItems(_ kind: TagKind, tag: String, library: String, limit: Int?) async throws -> [Item] {
        let more = [("Genres", tag)] + (limit.map { [("Limit", String($0))] } ?? [])
        if kind.isArtist { return try await items("/Artists/AlbumArtists", [("ParentId", library), ("Fields", "Genres,DateCreated,SortName"), ("SortBy", "SortName")] + more) }
        return try await all("MusicAlbum", in: library, more)
    }

    func search(_ text: String, library: String) async throws -> [Item] {
        async let artists = items("/Artists", [("searchTerm", text), ("ParentId", library), ("Limit", "25")])
        async let albums = all("MusicAlbum", in: library, [("searchTerm", text), ("Limit", "25")])
        async let songs = all("Audio", in: library, [("searchTerm", text), ("Limit", "50")])
        async let playlists = all("Playlist", in: nil, [("searchTerm", text), ("Limit", "25")])
        return try await artists + albums + playlists + songs
    }

    func paths(_ library: String, playlist: String?) async throws -> [String: String] {
        var all: [String: String] = [:], read = 0
        while true {
            let page = [("Fields", "Path"), ("StartIndex", String(read)), ("Limit", "2000")]
            let (from, what) = playlist.map { ("/Playlists/\($0)/Items", page) } ?? ("/Items", [("IncludeItemTypes", "Audio"), ("Recursive", "true"), ("ParentId", library), ("SortBy", "SortName")] + page)
            let found = try await get(from, what).records("Items")
            for song in found { if let id = song.string("Id"), let path = song.string("Path") { all[id] = path } }
            read += found.count
            guard found.count >= 2000 else { return all }
        }
    }
    func songs(_ library: String) async throws -> [Item] {
        var all: [Item] = [], read = 0
        while true {
            let found = try await get("/Items", [("IncludeItemTypes", "Audio"), ("Recursive", "true"), ("ParentId", library), ("SortBy", "SortName"), ("Fields", "MediaSources,Genres,DateCreated"), ("StartIndex", String(read)), ("Limit", "2000")]).records("Items")
            all += found.compactMap(Self.item); read += found.count
            guard found.count >= 2000 else { return all }
        }
    }
    func ratedSongs(_ library: String) async throws -> [Item] { try await all("Audio", in: library, [("Filters", "IsFavorite")]) }

    // Playlists and collections

    func playlists(_ library: String) async throws -> [Item] {
        try await get("/Items", [("IncludeItemTypes", "Playlist"), ("Recursive", "true"), ("Fields", "ChildCount,DateCreated,SortName,Overview"), ("SortBy", "SortName")])
            .records("Items").filter { $0.string("MediaType") != "Video" }.compactMap(Self.item)
    }
    func tracks(ofPlaylist id: String) async throws -> [Item] {
        try await items("/Playlists/\(id)/Items", [("Fields", "MediaSources,Genres")]).filter { $0.kind == .track }
    }
    func createPlaylist(_ title: String, tracks: [String], library: String) async throws -> String? {
        // Jellyfin shows new playlists to everyone on the server unless it's told not to.
        let body: [String: Any] = ["Name": title, "Ids": tracks, "UserId": userID, "MediaType": "Audio", "IsPublic": false]
        let data = try await HTTP.data("POST", HTTP.url(baseURL + "/Playlists"), headers: headers, body: JSONSerialization.data(withJSONObject: body))
        return (try? JSONDecoder().decode(PlexRecord.self, from: data))?.string("Id")
    }
    func rename(_ list: Item, to title: String) async throws {
        guard list.kind == .collection else { return try await send("POST", "/Playlists/\(list.ratingKey)", body: ["Name": title]) }
        try await change(list, "Name", to: title)
    }
    func describe(_ list: Item, as text: String) async throws { try await change(list, "Overview", to: text) }
    func removePicture(of list: Item) async throws { try await send("DELETE", "/Items/\(list.ratingKey)/Images/Primary") }
    /// Everything about it has to be sent back along with what's new.
    private func change(_ list: Item, _ key: String, to text: String) async throws {
        let data = try await HTTP.data("GET", HTTP.url(baseURL + "/Items/\(list.ratingKey)", [("userId", userID)]), headers: headers)
        guard var all = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw PlexError.badResponse }
        all[key] = text
        try await send("POST", "/Items/\(list.ratingKey)", body: all)
    }
    func setPicture(_ jpeg: Data, of list: Item) async throws {
        // Jellyfin wants pictures as text.
        try await HTTP.data("POST", HTTP.url(baseURL + "/Items/\(list.ratingKey)/Images/Primary"), headers: headers, body: jpeg.base64EncodedData(), type: "image/jpeg")
    }
    func add(_ tracks: [String], toPlaylist id: String) async throws {
        // Ids travel in the address, which can't get endlessly long.
        for start in stride(from: 0, to: tracks.count, by: 100) {
            try await send("POST", "/Playlists/\(id)/Items", [("ids", tracks[start..<min(start + 100, tracks.count)].joined(separator: ",")), ("userId", userID)])
        }
    }
    func remove(_ tracks: [Item], fromPlaylist id: String) async throws {
        let entries = tracks.compactMap(\.playlistEntry)
        for start in stride(from: 0, to: entries.count, by: 100) { try await send("DELETE", "/Playlists/\(id)/Items", [("entryIds", entries[start..<min(start + 100, entries.count)].joined(separator: ","))]) }
    }
    func move(_ track: Item, after: Item?, to index: Int, inPlaylist id: String) async throws {
        guard let entry = track.playlistEntry else { return }
        try await send("POST", "/Playlists/\(id)/Items/\(entry)/Move/\(index)")
    }

    /// Collections can hold anything, films too. Only those with music count.
    func collections(_ library: String) async throws -> [Item] {
        let sets = try await all("BoxSet", in: nil)
        return try await withThrowingTaskGroup(of: Item?.self) { group in
            for set in sets {
                group.addTask {
                    let first = try await items("/Items", [("ParentId", set.ratingKey), ("IncludeItemTypes", "MusicAlbum,MusicArtist"), ("Limit", "1")]).first
                    guard let first else { return nil }
                    var set = set
                    set.subtype = first.kind == .artist ? "artist" : "album"
                    if set.thumb == nil { set.thumb = first.thumb }
                    return set
                }
            }
            return try await group.reduce(into: [Item]()) { if let set = $1 { $0.append(set) } }.sorted { $0.sortKey.localizedStandardCompare($1.sortKey) == .orderedAscending }
        }
    }
    func collectionItems(_ id: String) async throws -> [Item] {
        try await items("/Items", [("ParentId", id), ("IncludeItemTypes", "MusicAlbum,MusicArtist"), ("Fields", "Genres,DateCreated,SortName")])
    }
    func createCollection(_ title: String, with item: Item, library: String) async throws { try await send("POST", "/Collections", [("name", title), ("ids", item.ratingKey)]) }
    func add(_ item: Item, toCollection id: String) async throws { try await send("POST", "/Collections/\(id)/Items", [("ids", item.ratingKey)]) }
    func remove(_ item: Item, fromCollection id: String) async throws { try await send("DELETE", "/Collections/\(id)/Items", [("ids", item.ratingKey)]) }
    func delete(_ list: Item) async throws { try await send("DELETE", "/Items/\(list.ratingKey)") }

    /// Next to a Plex server the same album gets stars there: only four or five make it a favourite here.
    func rate(_ id: String, stars: Double) async throws { try await send(stars >= 4 ? "POST" : "DELETE", "/UserFavoriteItems/\(id)", [("userId", userID)]) }

    // Now playing

    /// Jellyfin wants to hear about the start and the end of every song.
    private actor Reporter {
        static let shared = Reporter()
        private var playing: (id: String, position: Double)?

        func report(_ id: String, _ state: String, _ position: Double, _ send: (String, [String: Any]) async -> Void) async {
            func body(_ id: String, _ at: Double) -> [String: Any] { ["ItemId": id, "PositionTicks": Int64(max(0, at) * 10_000_000), "PlayMethod": "DirectPlay", "CanSeek": true, "IsPaused": state == "paused"] }
            let before = playing
            playing = state == "stopped" ? nil : (id, position)
            if let before, before.id != id { await send("/Sessions/Playing/Stopped", body(before.id, before.position)) }
            if state == "stopped" { if before?.id == id { await send("/Sessions/Playing/Stopped", body(id, position)) } }
            else if before?.id != id { await send("/Sessions/Playing", body(id, position)) }
            else { await send("/Sessions/Playing/Progress", body(id, position)) }
        }
    }

    func timeline(_ track: Item, state: String, position: Double) async {
        await Reporter.shared.report(track.ratingKey, state, position) { path, body in
            _ = try? await HTTP.data("POST", HTTP.url(baseURL + path), headers: headers, timeout: 10, body: JSONSerialization.data(withJSONObject: body))
        }
    }

    // Media

    func imageURL(_ path: String, size: Int) -> URL? { HTTP.url(baseURL + path, [("fillWidth", "\(size)"), ("fillHeight", "\(size)"), ("quality", "90")]) }
    func cacheName(for track: Item) -> String? { track.part.map { "\(serverID)|\($0.key)|\($0.size ?? 0)" } }

    func audioItem(for track: Item, id: UUID) -> AudioItem? {
        guard let part = track.part, let url = HTTP.url(baseURL + "/Audio/\(track.ratingKey)/stream", [("static", "true"), ("mediaSourceId", part.key)]) else { return nil }
        return AudioItem(id: id, url: url, others: [HTTP.url(baseURL + "/Items/\(track.ratingKey)/Download")].compactMap { $0 }, headers: headers,
                         fileName: "track.\(part.container ?? "")", cacheName: cacheName(for: track),
                         fallback: convertedURL(for: track, kbps: 320),
                         album: track.parentRatingKey, place: track.place)
    }

    func convertedURL(for track: Item, kbps: Int) -> URL? {
        HTTP.url(baseURL + "/Audio/\(track.ratingKey)/stream.mp3", [("static", "false"), ("audioCodec", "mp3"), ("audioBitRate", "\(kbps)000"), ("maxAudioChannels", "2")])
    }

    // Reading Jellyfin's JSON

    private static let dates: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f }()
    private static func seconds(_ text: String?) -> Int? {
        // "2024-03-01T12:00:00.1234567Z": more digits than the parser takes.
        text.flatMap { dates.date(from: String($0.prefix(19)) + "Z") }.map { Int($0.timeIntervalSince1970) }
    }

    static func item(_ r: PlexRecord) -> Item? {
        guard let id = r.string("Id"), let title = r.string("Name") else { return nil }
        let kind: Item.Kind = switch r.string("Type") {
        case "MusicArtist": .artist
        case "MusicAlbum": .album
        case "Audio": .track
        case "Playlist": .playlist
        case "BoxSet": .collection
        default: r.bool("IsFolder") ? .folder : .other
        }
        guard kind != .other else { return nil }
        let albumArtist = r.records("AlbumArtists").first
        let artists = r.records("ArtistItems").compactMap { $0.string("Name") }
        let performer = artists.isEmpty ? nil : artists.joined(separator: ", ")
        let owner = albumArtist?.string("Name") ?? r.string("AlbumArtist") ?? artists.first
        let ownerID = albumArtist?.string("Id") ?? r.records("ArtistItems").first?.string("Id")
        var thumb: String?
        if let tag = r.record("ImageTags")?.string("Primary") { thumb = "/Items/\(id)/Images/Primary?tag=\(tag)" }
        if thumb == nil || kind == .track, let album = r.string("AlbumId"), let tag = r.string("AlbumPrimaryImageTag") { thumb = "/Items/\(album)/Images/Primary?tag=\(tag)" }
        var part: Item.Part?
        if kind == .track {
            let media = r.records("MediaSources").first
            let audio = media?.records("MediaStreams").first { $0.string("Type") == "Audio" }
            part = Item.Part(key: media?.string("Id") ?? id, size: media?.number("Size").map { Int64($0) }, container: media?.string("Container")?.components(separatedBy: ",").first,
                             codec: audio?.string("Codec").map { $0.hasPrefix("pcm") ? "pcm" : $0 }, bitrate: media?.int("Bitrate").map { $0 / 1000 })
        }
        let user = r.record("UserData")
        let isTrack = kind == .track
        return Item(kind: kind, ratingKey: id, key: id, title: title, titleSort: r.string("SortName"),
                    parentTitle: isTrack ? r.string("Album") : owner, parentRatingKey: isTrack ? r.string("AlbumId") : kind == .album ? ownerID : nil,
                    grandparentTitle: isTrack ? owner : nil, grandparentRatingKey: isTrack ? ownerID : nil,
                    originalTitle: isTrack && performer != owner ? performer : nil,
                    thumb: thumb, index: r.int("IndexNumber"), discNumber: r.int("ParentIndexNumber"), duration: r.number("RunTimeTicks").map { $0 / 10_000 },
                    year: r.int("ProductionYear"), released: r.string("PremiereDate").map { String($0.prefix(10)) }, addedAt: seconds(r.string("DateCreated")),
                    lastViewedAt: seconds(user?.string("LastPlayedDate")), userRating: user?.bool("IsFavorite") == true ? 10 : nil,
                    count: r.int("ChildCount"), subtype: nil, smart: false, playlistItemID: nil, playlistEntry: r.string("PlaylistItemId"),
                    summary: r.string("Overview"), genre: r.strings("Genres").first, genres: Item.several(r.strings("Genres")), part: part,
                    plays: user?.int("PlayCount"), listeners: nil, hearted: user?.bool("IsFavorite") == true ? true : nil)
    }
}
