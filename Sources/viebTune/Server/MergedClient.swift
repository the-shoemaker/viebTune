import Foundation

/// Several libraries, on one server or many, that look like a single one.
///
/// Ids carry the server they belong to ("3fa9c01b~1234"). An artist or album that exists more than once
/// is shown once and its id lists every copy, joined with "+". Songs always point to one file: the best there is.
struct MergedClient: MusicClient {
    struct Part: Sendable {
        let client: any MusicClient
        let library: String
        let name: String
        let tag: String
        /// The server's own name.
        let server: String
        init(client: any MusicClient, library: String, name: String, server: String = "") {
            self.client = client; self.library = library; self.name = name; self.server = server.isEmpty ? name : server; tag = Self.tag(client.serverID)
        }
        static func tag(_ server: String) -> String { String(AudioCache.fileName(server).prefix(8)) }
    }

    /// The libraries that are shown.
    let parts: [Part]
    /// Every server we can still ask about a song, also when its libraries are switched off.
    private let clients: [String: any MusicClient]
    private let copies = Copies()

    init(parts: [Part], others: [any MusicClient] = []) {
        self.parts = parts
        var all: [String: any MusicClient] = [:]
        for client in others + parts.map(\.client) { all[Part.tag(client.serverID)] = client }
        clients = all
    }

    var baseURL: String { parts.first?.client.baseURL ?? "" }
    var token: String { "" }
    var serverID: String { "all" }
    var headers: [String: String] { [:] }
    var usesHearts: Bool { !parts.isEmpty && parts.allSatisfy(\.client.usesHearts) }
    func usesHearts(_ id: String) -> Bool { let copies = all(id); return copies.isEmpty ? usesHearts : copies.allSatisfy(\.client.usesHearts) }
    /// One for each server: playlists don't belong to a library.
    var homes: [MusicLibrary] {
        var seen = Set<String>()
        return parts.filter { seen.insert($0.tag).inserted }.map { MusicLibrary(id: $0.tag, title: $0.server) }
    }
    var tagKinds: [TagKind] { TagKind.allCases.filter { kind in parts.contains { $0.client.tagKinds.contains(kind) } } }

    // MARK: Ids

    /// Which merged entry a single copy belongs to.
    private final class Copies: @unchecked Sendable {
        private let lock = NSLock()
        private var merged: [String: String] = [:]
        func learn(_ items: [Item]) {
            lock.withLock { for item in items where item.ratingKey.contains("+") { for id in item.ratingKey.split(separator: "+") { merged[String(id)] = item.ratingKey } } }
        }
        func full(_ id: String) -> String { lock.withLock { merged[id] ?? id } }
    }

    /// Lists from the last time know which copies belong together.
    func learn(_ items: [Item]) { copies.learn(items) }

    static func add(_ tag: String, to id: String) -> String { id.contains("~") ? id : "\(tag)~\(id)" }

    private static func split(_ id: String) -> (tag: String, id: String) {
        guard let cut = id.firstIndex(of: "~") else { return ("", id) }
        return (String(id[..<cut]), String(id[id.index(after: cut)...]))
    }

    private func client(_ tag: String) -> (any MusicClient)? { tag.isEmpty ? parts.first?.client : clients[tag] }

    /// All copies of an entry, each with its server.
    private func all(_ id: String) -> [(client: any MusicClient, tag: String, id: String)] {
        copies.full(id).split(separator: "+").compactMap { one in
            let (tag, id) = Self.split(String(one))
            return client(tag).map { ($0, Part.tag($0.serverID), id) }
        }
    }

    private func one(_ id: String) throws -> (client: any MusicClient, tag: String, id: String) {
        guard let first = all(id).first else { throw PlexError.unreachable }
        return first
    }

    /// Marks everything in an item as belonging to a server.
    static func tagged(_ item: Item, _ tag: String) -> Item {
        var item = item
        if !item.ratingKey.isEmpty { item.ratingKey = add(tag, to: item.ratingKey) }
        item.parentRatingKey = item.parentRatingKey.map { add(tag, to: $0) }
        item.grandparentRatingKey = item.grandparentRatingKey.map { add(tag, to: $0) }
        item.thumb = item.thumb.map { add(tag, to: $0) }
        if item.kind == .folder, let parent = URLComponents(string: item.key)?.queryItems?.first(where: { $0.name == "parent" })?.value {
            item.key = HTTP.url("/folder", [("parent", add(tag, to: parent))])?.absoluteString ?? item.key
        }
        return item
    }

    private func plain(_ item: Item) -> Item {
        var item = item
        item.ratingKey = Self.split(item.ratingKey).id
        item.parentRatingKey = item.parentRatingKey.map { Self.split($0).id }
        item.grandparentRatingKey = item.grandparentRatingKey.map { Self.split($0).id }
        return item
    }

    // MARK: Asking everyone

    /// True: an answer that isn't complete is an error. For whatever would be thrown away because it seems to be gone.
    @TaskLocal static var needsAll = false

    /// One answer per library, in order. One that can't be reached is left out; only if none answers is it an error.
    private func gather(_ who: [Part]? = nil, _ ask: @escaping @Sendable (Part) async throws -> [Item]) async throws -> [[Item]] {
        let who = who ?? parts
        return try await withThrowingTaskGroup(of: (Int, Result<[Item], Error>).self) { group in
            for (i, part) in who.enumerated() {
                group.addTask {
                    do { return (i, .success(try await ask(part).map { Self.tagged($0, part.tag) })) } catch { return (i, .failure(error)) }
                }
            }
            var answers = [[Item]?](repeating: nil, count: who.count), problem: Error?
            for try await (i, answer) in group {
                switch answer { case .success(let items): answers[i] = items; case .failure(let error): problem = error }
            }
            if let problem, Self.needsAll || answers.allSatisfy({ $0 == nil }) { throw problem }
            return answers.map { $0 ?? [] }
        }
    }

    // MARK: Finding duplicates

    /// "The Beatles" and "beatles", "Sgt. Pepper’s" and "Sgt Peppers" are the same. "(Deluxe)" isn't.
    static func normal(_ text: String) -> String {
        var t = text.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil).replacingOccurrences(of: "&", with: " and ")
        t.removeAll { "'’‘`´.".contains($0) }
        let words = t.split { !$0.isLetter && !$0.isNumber }
        let kept = words.first == "the" && words.count > 1 ? words.dropFirst() : words[...]
        // A title of nothing but signs ("÷", "★") stays as it is.
        return kept.isEmpty ? text : kept.joined(separator: " ")
    }

    /// Stars say more than a heart, which stands for all five.
    private static func rating(_ a: Item, _ b: Item) -> (Double?, Bool?) {
        let rated = [a, b].filter { ($0.userRating ?? 0) > 0 }, stars = rated.filter { $0.hearted != true }
        return stars.isEmpty ? (rated.first?.userRating, rated.isEmpty ? nil : true) : (stars.compactMap(\.userRating).max(), nil)
    }

    private static func join(_ a: Item, _ b: Item) -> Item {
        var item = a
        item.ratingKey = a.ratingKey + "+" + b.ratingKey
        item.thumb = a.thumb ?? b.thumb
        item.summary = a.summary ?? b.summary
        item.genre = a.genre ?? b.genre
        item.genres = Item.several(a.allGenres + b.allGenres.filter { !a.allGenres.contains($0) })
        item.year = a.year ?? b.year
        item.released = a.released ?? b.released
        (item.userRating, item.hearted) = rating(a, b)
        item.lastViewedAt = [a.lastViewedAt, b.lastViewedAt].compactMap { $0 }.max()
        item.addedAt = [a.addedAt, b.addedAt].compactMap { $0 }.min()
        item.count = [a.count, b.count].compactMap { $0 }.max()
        item.listeners = a.listeners ?? b.listeners
        if a.plays != nil || b.plays != nil { item.plays = (a.plays ?? 0) + (b.plays ?? 0) }
        return item
    }

    /// Never joins two entries of the same library: there they're meant to be two.
    static func merge(_ lists: [[Item]]) -> [Item] {
        guard lists.count > 1 else { return lists.first ?? [] }
        func name(_ item: Item) -> String { item.kind == .album ? normal(item.artistName) + "|" + normal(item.title) : normal(item.title) }
        var all = lists[0], places: [String: [Int]] = [:]
        for (i, item) in all.enumerated() { places[name(item), default: []].append(i) }
        for list in lists.dropFirst() {
            let same = Dictionary(grouping: list, by: name)
            var taken = Set<Int>(), added: [(String, Int)] = []
            for item in list {
                let name = name(item)
                let open = (places[name] ?? []).filter { !taken.contains($0) }
                let twin: Int?
                if item.kind != .album { twin = open.first }
                else if let exact = open.first(where: { all[$0].year == item.year }) { twin = exact }
                // Servers disagree about years (first release or remaster). With only one candidate on each side it's still the same album.
                else if let only = open.first, places[name]?.count == 1, same[name]?.count == 1 { twin = only }
                else { twin = open.first { i in if let a = all[i].year, let b = item.year { abs(a - b) <= 1 } else { true } } }
                if let twin { all[twin] = join(all[twin], item); taken.insert(twin) }
                else { added.append((name, all.count)); all.append(item) }
            }
            for (name, i) in added { places[name, default: []].append(i) }
        }
        return all
    }

    /// Lossless beats lossy, then the bitrate decides.
    static func quality(_ item: Item) -> Int {
        guard let part = item.part else { return -1 }
        let lossless = SongFacts.File.isLossless(part.codec ?? part.container ?? "")
        return (lossless ? 1_000_000 : 0) + (part.bitrate ?? 0)
    }

    /// Songs of several copies: each once, in the best quality.
    static func mergeSongs(_ lists: [[Item]], album: Bool = false) -> [Item] {
        let lists = lists.filter { !$0.isEmpty }
        guard lists.count > 1 else { return lists.first ?? [] }
        func name(_ t: Item) -> String { (album ? "" : normal(t.artistName) + "|" + normal(t.albumName) + "|") + normal(t.title) }
        var all = lists[0], places = Dictionary(grouping: all.indices, by: { name(all[$0]) })
        for list in lists.dropFirst() {
            var taken = Set<Int>(), added: [Int] = []
            for song in list {
                let twin = places[name(song)]?.first { i in !taken.contains(i) && (all[i].seconds == 0 || song.seconds == 0 || abs(all[i].seconds - song.seconds) < 8) }
                // The same place on the album and the same length, only spelled differently.
                    ?? (album && song.place != nil ? all.indices.first { i in !taken.contains(i) && all[i].place == song.place && abs(all[i].seconds - song.seconds) < 3 } : nil)
                if let twin {
                    taken.insert(twin)
                    let (rating, hearted) = rating(all[twin], song)
                    defer { all[twin].userRating = rating; all[twin].hearted = hearted }
                    if quality(song) > quality(all[twin]) {
                        var better = song
                        better.index = all[twin].index; better.discNumber = all[twin].discNumber
                        better.lastViewedAt = [song.lastViewedAt, all[twin].lastViewedAt].compactMap { $0 }.max()
                        all[twin] = better
                    }
                } else { taken.insert(all.count); added.append(all.count); all.append(song) }
            }
            for i in added { places[name(all[i]), default: []].append(i) }
        }
        return album ? all.sorted { ($0.place ?? .max) < ($1.place ?? .max) } : all
    }

    /// Albums and artists found some other way get the id that stands for all their copies.
    private func known(_ items: [Item]) -> [Item] {
        items.map { item in var item = item; if !item.ratingKey.contains("+") { item.ratingKey = copies.full(item.ratingKey) }; return item }
    }

    /// Joined across libraries, whatever kind they are.
    private func joined(_ lists: [[Item]]) -> [Item] {
        guard lists.count > 1 else { return known(lists.first ?? []) }
        let kinds: [Item.Kind] = [.artist, .album, .playlist, .collection, .folder, .track]
        return kinds.flatMap { kind -> [Item] in
            let some = lists.map { $0.filter { $0.kind == kind } }
            switch kind {
            case .artist, .album:
                var seen = Set<String>()
                return known(Self.merge(some)).filter { seen.insert($0.ratingKey).inserted }
            case .track: return Self.mergeSongs(some)
            default: return some.flatMap { $0 }
            }
        }
    }

    // MARK: Browsing

    func libraries() async throws -> [MusicLibrary] { [] }

    /// One part per library. A server that doesn't answer right now only has its name in there.
    func state(_ library: String) async throws -> String {
        await withTaskGroup(of: String.self) { group in
            for part in parts { group.addTask { "\(part.tag)/\(part.library)" + ((try? await part.client.state(part.library)).map { " " + $0 } ?? "") } }
            return await group.reduce(into: []) { $0.append($1) }.sorted().joined(separator: "|")
        }
    }

    func artists(_ library: String) async throws -> [Item] { try await whole { try await $0.client.artists($0.library) } }
    func albums(_ library: String) async throws -> [Item] { try await whole { try await $0.client.albums($0.library) } }

    private func whole(_ ask: @escaping @Sendable (Part) async throws -> [Item]) async throws -> [Item] {
        let merged = Self.merge(try await gather(nil, ask))
        copies.learn(merged)
        return parts.count > 1 ? merged.sorted { $0.sortKey.localizedStandardCompare($1.sortKey) == .orderedAscending } : merged
    }

    func item(_ id: String) async throws -> Item? {
        var found: Item?, problem: Error?
        for copy in all(id) {
            do { if let item = try await copy.client.item(copy.id).map({ Self.tagged($0, copy.tag) }) { found = found.map { Self.join($0, item) } ?? item } } catch { problem = error }
        }
        if found == nil, let problem { throw problem }
        if found?.kind == .track { return found }
        found?.ratingKey = copies.full(id)
        return found
    }

    /// The song itself, and its files on other servers as well: there it's on the same album, under the same name.
    func facts(_ track: Item) async throws -> SongFacts {
        let (own, tag, _) = try one(track.ratingKey)
        @Sendable func name(_ tag: String) -> String { parts.first { $0.tag == tag }?.server ?? "" }
        let albums = track.parentRatingKey.map(all) ?? []
        // The same server can have it twice, in two libraries.
        let others = albums.filter { copy in !(copy.tag == tag && Self.add(copy.tag, to: copy.id) == track.parentRatingKey) }
        async let more = withTaskGroup(of: [SongFacts.File].self) { group in
            for copy in others {
                group.addTask {
                    guard let songs = try? await copy.client.tracks(ofAlbum: copy.id),
                          let twin = songs.first(where: { Self.normal($0.title) == Self.normal(track.title) && ($0.seconds == 0 || track.seconds == 0 || abs($0.seconds - track.seconds) < 8) }),
                          let facts = try? await copy.client.facts(twin) else { return [] }
                    return facts.files.map { file in var file = file; file.server = name(copy.tag); file.isPlayed = false; return file }
                }
            }
            return await group.reduce(into: []) { $0 += $1 }
        }
        var facts = try await own.facts(plain(track))
        facts.song = facts.song.map { Self.tagged($0, tag) }
        for i in facts.files.indices { facts.files[i].server = name(tag) }
        facts.files += await more
        return facts
    }

    /// The same question to every copy.
    private func each(_ id: String, _ ask: @escaping @Sendable (any MusicClient, String) async throws -> [Item]) async throws -> [[Item]] {
        let copies = all(id)
        guard !copies.isEmpty else { throw PlexError.unreachable }
        return try await gather(copies.map { Part(client: $0.client, library: $0.id, name: "") }) { try await ask($0.client, $0.library) }
    }

    /// The libraries on a copy's server: an artist lives in only one of them, the others answer with nothing.
    private func within(_ client: any MusicClient, _ ask: (String) async throws -> [Item]) async throws -> [Item] {
        var all: [Item] = []
        let mine = parts.filter { $0.client.serverID == client.serverID }
        for part in mine { all += try await ask(part.library) }
        return all
    }

    func tracks(ofAlbum id: String) async throws -> [Item] { Self.mergeSongs(try await each(id) { try await $0.tracks(ofAlbum: $1) }, album: true) }
    func albums(ofArtist id: String, library: String) async throws -> [Item] {
        known(Self.merge(try await each(id) { client, id in try await within(client) { try await client.albums(ofArtist: id, library: $0) } }))
    }
    func tracks(ofArtist id: String, library: String) async throws -> [Item] {
        Self.mergeSongs(try await each(id) { client, id in try await within(client) { try await client.tracks(ofArtist: id, library: $0) } })
    }
    func appearances(of name: String, id: String, library: String) async throws -> [Item] {
        let own = all(id)
        return Self.mergeSongs(try await gather { part in
            try await part.client.appearances(of: name, id: own.first { $0.tag == part.tag }?.id ?? "", library: part.library)
        })
    }
    func nearest(_ id: String) async throws -> [Item] {
        let copy = try one(id)
        return try await copy.client.nearest(copy.id).map { Self.tagged($0, copy.tag) }
    }
    func lastPlayed(_ library: String) async throws -> [Item] {
        let lists = try await gather { try await $0.client.lastPlayed($0.library) }
        return lists.count == 1 ? lists[0] : lists.flatMap { $0 }.sorted { ($0.lastViewedAt ?? 0) > ($1.lastViewedAt ?? 0) }
    }

    func plays(_ library: String) async throws -> [Item] {
        let lists = try await gather { try await $0.client.plays($0.library) }
        return lists.count == 1 ? lists[0] : lists.flatMap { $0 }.sorted { ($0.lastViewedAt ?? 0) > ($1.lastViewedAt ?? 0) }
    }

    func folder(_ library: String, parent: String?) async throws -> [Item] {
        if let parent {
            // "tag~!library" is the top folder of one library.
            let (tag, id) = Self.split(parent)
            guard let client = client(tag) else { throw PlexError.unreachable }
            let top = id.hasPrefix("!")
            let library = top ? String(id.dropFirst()) : parts.first { $0.tag == Part.tag(client.serverID) }?.library ?? ""
            return try await client.folder(library, parent: top ? nil : id).map { Self.tagged($0, Part.tag(client.serverID)) }
        }
        if parts.count == 1 { return try await gather { try await $0.client.folder($0.library, parent: nil) }[0] }
        return parts.compactMap { part in
            guard let key = HTTP.url("/folder", [("parent", "\(part.tag)~!\(part.library)")])?.absoluteString else { return nil }
            return Item(kind: .folder, ratingKey: "", key: key, title: part.name, smart: false)
        }
    }

    // A genre's id lists its id on every server.

    func tags(_ kind: TagKind, library: String) async throws -> [Tag] {
        let lists = try await gather(parts.filter { $0.client.tagKinds.contains(kind) }) { part in
            try await part.client.tags(kind, library: part.library).map { Item(kind: .other, ratingKey: $0.id, key: "", title: $0.title, smart: false) }
        }
        return Self.merge(lists).map { Tag(id: $0.ratingKey, title: $0.title) }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
    func tagItems(_ kind: TagKind, tag: String, library: String, limit: Int?) async throws -> [Item] {
        let ids = Dictionary(tag.split(separator: "+").map { Self.split(String($0)) }.map { ($0.tag, $0.id) }, uniquingKeysWith: { a, _ in a })
        return joined(try await gather(parts.filter { ids[$0.tag] != nil }) { try await $0.client.tagItems(kind, tag: ids[$0.tag]!, library: $0.library, limit: limit) })
    }

    func search(_ text: String, library: String) async throws -> [Item] { joined(try await gather { try await $0.client.search(text, library: $0.library) }) }

    func songs(_ library: String) async throws -> [Item] { joined(try await gather { try await $0.client.songs($0.library) }) }
    func paths(_ library: String, playlist: String?) async throws -> [String: String] {
        if let playlist { let l = try list(playlist); return Dictionary(try await l.client.paths("", playlist: l.id).map { (Self.add(l.tag, to: $0), $1) }, uniquingKeysWith: { a, _ in a }) }
        var all: [String: String] = [:]
        for part in parts { for (id, path) in (try? await part.client.paths(part.library, playlist: nil)) ?? [:] { all[Self.add(part.tag, to: id)] = path } }
        return all
    }
    func ratedSongs(_ library: String) async throws -> [Item] { Self.mergeSongs(try await gather { try await $0.client.ratedSongs($0.library) }) }

    // MARK: Playlists and collections stay on the server they're on

    struct Elsewhere: LocalizedError {
        let what: [String], place: String
        /// The rest was done.
        var isPart = false
        var errorDescription: String? {
            let text = what.count > 1 ? say("\(what.count) songs aren’t on \(place), where the list is.") : say("“\(what.first ?? "")” isn’t on \(place), where the list is.")
            return isPart ? text + " " + say("Everything else was added.") : text
        }
    }

    /// The same song or album on the server that's asked for.
    private func match(_ id: String, on tag: String) async throws -> String {
        if let here = all(id).first(where: { $0.tag == tag }) { return here.id }
        guard let wanted = try await item(id), let part = parts.first(where: { $0.tag == tag }) else { throw PlexError.unreachable }
        let like = try await part.client.search(wanted.title, library: part.library).filter {
            $0.kind == wanted.kind && Self.normal($0.title) == Self.normal(wanted.title) && Self.normal($0.artistName) == Self.normal(wanted.artistName)
        }
        // The one from the same album before a live version of it.
        guard let found = like.first(where: { Self.isSame($0, wanted) }) ?? like.min(by: { abs($0.seconds - wanted.seconds) < abs($1.seconds - wanted.seconds) }) else { throw Elsewhere(what: [wanted.title], place: part.name) }
        return found.ratingKey
    }
    /// Those that are there, and what to say about the others afterwards.
    private func match(_ ids: [String], on tag: String) async throws -> (found: [String], missing: Elsewhere?) {
        var all: [String] = [], missing: Elsewhere?
        for id in ids {
            do { all.append(try await match(id, on: tag)) }
            catch let problem as Elsewhere { missing = Elsewhere(what: (missing?.what ?? []) + problem.what, place: problem.place, isPart: true) }
        }
        if all.isEmpty, let missing { throw Elsewhere(what: missing.what, place: missing.place) }
        return (all, missing)
    }
    private func list(_ id: String) throws -> (client: any MusicClient, tag: String, id: String) {
        let (tag, id) = Self.split(id)
        guard let client = client(tag) else { throw PlexError.unreachable }
        return (client, Part.tag(client.serverID), id)
    }

    func playlists(_ library: String) async throws -> [Item] {
        // Jellyfin's belong to the whole server, so two libraries there would list them twice.
        var seen = Set<String>()
        let all = try await gather { try await $0.client.playlists($0.library) }.flatMap { $0 }.filter { seen.insert($0.ratingKey).inserted }
        // Two with the same name: say which is where.
        let names = Dictionary(grouping: all, by: \.title)
        return all.map { item in
            guard names[item.title]!.count > 1 else { return item }
            let tag = Self.split(item.ratingKey).tag
            var item = item
            item.parentTitle = parts.first { $0.tag == tag }?.name
            return item
        }
    }
    func tracks(ofPlaylist id: String) async throws -> [Item] { let l = try list(id); return noted(try await l.client.tracks(ofPlaylist: l.id).map { Self.tagged($0, l.tag) }, id) }
    private func noted(_ items: [Item], _ list: String) -> [Item] {
        #if !os(watchOS)
        ListMembers.note(items, in: list)
        #endif
        return items
    }
    /// `library`: one of the `homes`, or anything else to have it chosen.
    func createPlaylist(_ title: String, tracks: [String], library: String) async throws -> String? {
        // Where most of its songs are.
        let votes = Dictionary(grouping: tracks.map { Self.split($0).tag }, by: { $0 }).mapValues(\.count)
        guard let part = parts.max(by: { votes[$0.tag] ?? 0 < votes[$1.tag] ?? 0 }) else { return nil }
        let home = parts.first { $0.tag == library } ?? (votes.isEmpty ? parts[0] : part)
        let songs = try await match(tracks, on: home.tag)
        let id = try await home.client.createPlaylist(title, tracks: songs.found, library: home.library).map { Self.add(home.tag, to: $0) }
        if let missing = songs.missing { throw missing }
        return id
    }
    func rename(_ list: Item, to title: String) async throws { let l = try self.list(list.ratingKey); try await l.client.rename(plain(list), to: title) }
    func setPicture(_ jpeg: Data, of list: Item) async throws { let l = try self.list(list.ratingKey); try await l.client.setPicture(jpeg, of: plain(list)) }
    func describe(_ list: Item, as text: String) async throws { let l = try self.list(list.ratingKey); try await l.client.describe(plain(list), as: text) }
    func removePicture(of list: Item) async throws { let l = try self.list(list.ratingKey); try await l.client.removePicture(of: plain(list)) }

    /// "tag/library", for every library that's shown.
    var smartHomes: [MusicLibrary] { parts.map { MusicLibrary(id: $0.tag + "/" + $0.library, title: $0.name) } }
    func canFill(_ library: String) -> Bool { parts.first { $0.tag + "/" + $0.library == library }.map { $0.client.canFill($0.library) } ?? false }
    func createSmart(_ title: String, _ rules: SmartRules, library: String) async throws -> String? {
        guard let part = parts.first(where: { $0.tag + "/" + $0.library == library }) ?? parts.first else { throw PlexError.unreachable }
        return try await part.client.createSmart(title, rules, library: part.library).map { Self.add(part.tag, to: $0) }
    }
    func setRules(_ rules: SmartRules, of list: Item) async throws { let l = try self.list(list.ratingKey); try await l.client.setRules(rules, of: plain(list)) }
    func rules(of list: Item) async throws -> SmartRules? { let l = try self.list(list.ratingKey); return try await l.client.rules(of: plain(list)) }

    func add(_ tracks: [String], toPlaylist id: String) async throws {
        let l = try list(id), songs = try await match(tracks, on: l.tag)
        try await l.client.add(songs.found, toPlaylist: l.id)
        if let missing = songs.missing { throw missing }
    }
    func remove(_ tracks: [Item], fromPlaylist id: String) async throws { let l = try list(id); try await l.client.remove(tracks.map(plain), fromPlaylist: l.id) }
    func move(_ track: Item, after: Item?, to index: Int, inPlaylist id: String) async throws { let l = try list(id); try await l.client.move(plain(track), after: after.map(plain), to: index, inPlaylist: l.id) }

    func collections(_ library: String) async throws -> [Item] {
        var seen = Set<String>()
        return try await gather { try await $0.client.collections($0.library) }.flatMap { $0 }.filter { seen.insert($0.ratingKey).inserted }
    }
    func collectionItems(_ id: String) async throws -> [Item] { let l = try list(id); return noted(known(try await l.client.collectionItems(l.id).map { Self.tagged($0, l.tag) }), id) }
    func createCollection(_ title: String, with item: Item, library: String) async throws {
        let copy = try one(item.ratingKey)
        var plain = plain(item); plain.ratingKey = copy.id
        try await copy.client.createCollection(title, with: plain, library: parts.first { $0.tag == copy.tag }?.library ?? "")
    }
    func add(_ item: Item, toCollection id: String) async throws {
        let l = try list(id)
        var plain = plain(item); plain.ratingKey = try await match(item.ratingKey, on: l.tag)
        try await l.client.add(plain, toCollection: l.id)
    }
    func remove(_ item: Item, fromCollection id: String) async throws {
        let l = try list(id)
        var plain = plain(item); plain.ratingKey = try await match(item.ratingKey, on: l.tag)
        try await l.client.remove(plain, fromCollection: l.id)
    }
    func canSort(collection id: String) -> Bool { (try? list(id))?.client.canSort(collection: id) ?? false }
    func move(_ item: Item, after: Item?, inCollection id: String) async throws {
        let l = try list(id)
        /// Its own copy: a collection never holds one from another server.
        func own(_ item: Item) throws -> Item {
            guard let here = all(item.ratingKey).first(where: { $0.tag == l.tag }) else { throw PlexError.unreachable }
            var plain = plain(item); plain.ratingKey = here.id; return plain
        }
        try await l.client.move(own(item), after: after.map(own), inCollection: l.id)
    }
    func delete(_ item: Item) async throws { let l = try list(item.ratingKey); try await l.client.delete(plain(item)) }

    /// Every copy gets the rating, so it doesn't depend on which one you look at.
    func rate(_ id: String, stars: Double) async throws {
        // One server that's away mustn't keep the others from hearing about it.
        var problem: Error?
        for copy in all(id) + (await twins(of: id)) { do { try await copy.client.rate(copy.id, stars: stars) } catch { problem = error } }
        if let problem { throw problem }
    }

    /// Songs carry the id of only one copy. The same song from the same album on the other servers:
    private func twins(of id: String) async -> [(client: any MusicClient, tag: String, id: String)] {
        let here = Set(all(id).map(\.tag))
        guard parts.contains(where: { !here.contains($0.tag) }), let song = try? await item(id), song.kind == .track else { return [] }
        var twins: [(client: any MusicClient, tag: String, id: String)] = []
        for part in parts where !here.contains(part.tag) && !twins.contains(where: { $0.tag == part.tag }) {
            let found = (try? await part.client.search(song.title, library: part.library)) ?? []
            if let twin = found.first(where: { Self.isSame($0, song) }) { twins.append((part.client, part.tag, twin.ratingKey)) }
        }
        return twins
    }
    private static func isSame(_ a: Item, _ b: Item) -> Bool {
        a.kind == .track && normal(a.title) == normal(b.title) && normal(a.artistName) == normal(b.artistName) && normal(a.albumName) == normal(b.albumName)
            && (a.seconds == 0 || b.seconds == 0 || abs(a.seconds - b.seconds) < 8)
    }
    func timeline(_ track: Item, state: String, position: Double) async {
        guard let l = try? list(track.ratingKey) else { return }
        await l.client.timeline(plain(track), state: state, position: position)
    }

    // MARK: Media

    func imageRequest(_ path: String, size: Int) -> URLRequest? {
        let (tag, path) = Self.split(path)
        return client(tag)?.imageRequest(path, size: size)
    }
    func imageURL(_ path: String, size: Int) -> URL? { imageRequest(path, size: size)?.url }
    func cacheName(for track: Item) -> String? { (try? list(track.ratingKey))?.client.cacheName(for: plain(track)) }
    func audioItem(for track: Item, id: UUID) -> AudioItem? { (try? list(track.ratingKey))?.client.audioItem(for: plain(track), id: id) }
    func convertedURL(for track: Item, kbps: Int) -> URL? { (try? list(track.ratingKey))?.client.convertedURL(for: plain(track), kbps: kbps) }
}

extension MusicClient {
    func imageRequest(_ path: String, size: Int) -> URLRequest? {
        guard let url = imageURL(path, size: size) else { return nil }
        var request = URLRequest(url: url)
        for (name, value) in headers where name != "Accept" { request.setValue(value, forHTTPHeaderField: name) }
        return request
    }
}
