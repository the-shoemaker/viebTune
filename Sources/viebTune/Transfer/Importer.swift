import SwiftUI

/// Brings a file into this library: it looks for every song by its name, and makes the playlists and everything else anew.
/// It goes on while its window is closed.
@MainActor @Observable
final class Importer {
    static let shared = Importer()

    enum Taken: String, CaseIterable, Identifiable {
        case leave, fill, twice
        var id: String { rawValue }
        var title: String { switch self { case .leave: say("Leave Mine"); case .fill: say("Add What’s Missing"); case .twice: say("Make Another One") } }
    }
    /// What should be brought over.
    struct Choice: Equatable { var playlists = true, collections = true, ratings = true, look = true, settings = true, taken = Taken.leave }

    /// What's in the file, and what of it is here.
    struct Plan {
        let file: LibraryFile
        let songs: [Item?], albums: [Item?], artists: [Item?]
        /// Playlists and collections that are here under the same name.
        let playlists: [Int: Item], collections: [Int: Item]
        /// Things with a rating there and none here.
        let rated: [(id: String, stars: Double)]
        var found: Int { songs.count { $0 != nil } }
        var missing: Int { songs.count - found }
        /// Collections of which something is here.
        var fillable: [Int] { file.collections.indices.filter { i in file.collections[i].entries.contains { self.item(in: file.collections[i], $0) != nil } } }
        func item(in list: LibraryFile.List, _ entry: Int) -> Item? { let all = list.of == nil ? songs : list.of == "artist" ? artists : albums; return all.indices.contains(entry) ? all[entry] : nil }
    }
    struct Outcome {
        var playlists = 0, collections = 0, ratings = 0, missing = 0, left = 0
        var hasLook = false, wasStopped = false
        /// What didn't work, in words.
        var problems: [String] = []
    }
    enum Phase { case idle, reading, ready(Plan), working, done(Outcome), failed(String) }

    private(set) var phase = Phase.idle
    private(set) var share = 0.0
    private(set) var now = ""
    var choice = Choice()
    /// Its window is open, so the end needs no notice.
    @ObservationIgnored var isWatched = false
    @ObservationIgnored private var work: Task<Void, Never>?
    var isWorking: Bool { if case .working = phase { true } else { false } }

    func reset() { if !isWorking { work?.cancel(); phase = .idle } }
    func stop() { work?.cancel() }

    // MARK: Reading

    func open(_ urls: [URL]) {
        guard !isWorking, !urls.isEmpty else { return }
        work?.cancel(); phase = .reading
        work = Task {
            do {
                let file = try await Task.detached(priority: .userInitiated) { try Self.read(urls) }.value
                let plan = try await plan(file)
                try Task.checkCancellation()
                choice = Choice(); choice.taken = file.isWhole ? .leave : .twice
                phase = .ready(plan)
            } catch is CancellationError {} catch { phase = .failed(error.localizedDescription) }
        }
    }
    nonisolated private static func read(_ urls: [URL]) throws -> LibraryFile {
        var all: LibraryFile?
        for url in urls {
            let mayRead = url.startAccessingSecurityScopedResource()
            defer { if mayRead { url.stopAccessingSecurityScopedResource() } }
            let one = try LibraryFile(reading: url)
            if all == nil { all = one } else { all!.add(one) }
        }
        guard let all else { throw LibraryFile.Problem.empty }
        return all
    }

    func plan(_ file: LibraryFile) async throws -> Plan {
        let store = LibraryStore.shared
        guard let client = store.client, let library = store.library, store.canEdit else { throw PlexError.unreachable }
        let here = if let known = SongIndex.shared.songs { known } else { try await client.songs(library.id) }
        // From elsewhere, a path sometimes says more than a name.
        let paths = file.version == nil && file.songs.contains { $0.file?.contains("/") == true || $0.file?.contains("\\") == true } ? (try? await client.paths(library.id, playlist: nil)) ?? [:] : [:]
        let albums = store.albums ?? [], artists = store.artists ?? [], lists = store.playlists ?? [], sets = store.collections ?? []
        let (a, b, c) = await Task.detached(priority: .userInitiated) {
            let songs = SongMatcher(here, paths: paths), findAlbum = SongMatcher.albums(albums), names = Dictionary(artists.map { (MergedClient.normal($0.title), $0) }, uniquingKeysWith: { a, _ in a })
            return (file.songs.map(songs.find), file.albums.map(findAlbum), file.artists.map { names[MergedClient.normal($0.name)] })
        }.value
        func same(_ mine: [Item], _ theirs: [LibraryFile.List]) -> [Int: Item] {
            let known = Dictionary(mine.map { ($0.title.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
            return Dictionary(uniqueKeysWithValues: theirs.enumerated().compactMap { i, list in known[list.title.lowercased()].map { (i, $0) } })
        }
        var rated: [(String, Double)] = [], seen = Set<String>()
        func rate(_ item: Item?, _ stars: Double?) { if let item, let stars, stars > 0, stars <= 5, store.stars(item) == 0, seen.insert(item.ratingKey).inserted, !store.usesHearts(item) || stars >= 4 { rated.append((item.ratingKey, stars)) } }
        for (i, song) in file.songs.enumerated() { rate(a[i], song.rating) }
        for (i, album) in file.albums.enumerated() { rate(b[i], album.rating) }
        for (i, artist) in file.artists.enumerated() { rate(c[i], artist.rating) }
        return Plan(file: file, songs: a, albums: b, artists: c, playlists: same(lists, file.playlists), collections: same(sets, file.collections), rated: rated)
    }

    // MARK: Doing it

    func start() {
        guard case .ready(let plan) = phase else { return }
        phase = .working; share = 0; now = ""
        work = Task {
            let outcome = await run(plan, choice) { self.share = $0; self.now = $1 }
            phase = .done(outcome)
            if !isWatched { announce(outcome) }
        }
    }
    private func announce(_ outcome: Outcome) {
        let store = LibraryStore.shared
        if outcome.missing > 0 { store.tell(outcome.missing == 1 ? say("The import is done. One song isn’t in your library.") : say("The import is done. \(outcome.missing.formatted()) songs aren’t in your library."), offer: say("Show"), leads: "transfer/missing") { AppSettings.show("transfer/missing") } }
        else { store.notice = say("The import is done. Every song is in your library.") }
    }

    func run(_ plan: Plan, _ choice: Choice, tell: @escaping @MainActor (Double, String) -> Void = { _, _ in }) async -> Outcome {
        var out = Outcome(), file = plan.file, wants: [Int: [MissingSongs.Want]] = [:]
        let store = LibraryStore.shared, lists = choice.playlists ? Array(file.playlists.indices) : [], sets = choice.collections ? plan.fillable : []
        guard let client = store.client, let library = store.library else { out.problems.append(PlexError.unreachable.localizedDescription); return out }
        let rated = choice.ratings ? plan.rated : [], total = Double(lists.count * 4 + sets.count * 4 + rated.count / 20 + 1)
        var steps = 0.0, playlists = plan.playlists.mapValues(\.ratingKey), collections = plan.collections.mapValues(\.ratingKey)
        func step(_ text: String, _ size: Double) { tell(steps / total, text); steps += size }
        func failed(_ title: String, _ error: Error) { if !(error is CancellationError) { out.problems.append("“\(title)”: \(error.localizedDescription)") } }

        for i in lists where !Task.isCancelled {
            let list = file.playlists[i]
            step(say("Making “\(list.title)”…"), 4)
            let there = plan.playlists[i]
            if there != nil, choice.taken == .leave { out.left += 1; continue }
            do {
                if let there, choice.taken == .fill {
                    guard !there.smart, list.rules == nil else { out.left += 1; continue }
                    let old = try await AnswerCache.$fresh.withValue(true) { try await client.tracks(ofPlaylist: there.ratingKey) }
                    var have = Set(old.map(\.ratingKey))
                    let new = list.entries.compactMap { plan.item(in: list, $0)?.ratingKey }.filter { have.insert($0).inserted }
                    if !new.isEmpty { try await client.add(new, toPlaylist: there.ratingKey); out.playlists += 1 } else { out.left += 1 }
                    for entry in list.entries where plan.item(in: list, entry) == nil { wants[entry, default: []].append(.init(list: there.ratingKey, place: .max / 2)) }
                    continue
                }
                guard let id = try await make(list, plan, client, library, &out) else { continue }
                playlists[i] = id; out.playlists += 1
                try await dress(list, id, .playlist, file, client)
                if list.rules == nil { for (place, entry) in list.entries.enumerated() where plan.item(in: list, entry) == nil { wants[entry, default: []].append(.init(list: id, place: place)) } }
            } catch { failed(list.title, error) }
        }

        for i in sets where !Task.isCancelled {
            let set = file.collections[i]
            step(say("Making “\(set.title)”…"), 4)
            if plan.collections[i] != nil, choice.taken != .fill { out.left += 1; continue }
            do {
                let items = set.entries.compactMap { plan.item(in: set, $0) }
                let known = Set(try await client.collections(library.id).map(\.ratingKey))
                var id = plan.collections[i]?.ratingKey, new = items
                if let id { let have = Set(try await client.collectionItems(id).map(\.ratingKey)); new.removeAll { have.contains($0.ratingKey) }; if new.isEmpty { out.left += 1; continue } }
                else {
                    try await client.createCollection(set.title, with: new.removeFirst(), library: library.id)
                    id = try await client.collections(library.id).first { !known.contains($0.ratingKey) && $0.title == set.title }?.ratingKey
                }
                guard let id else { throw PlexError.unreachable }
                for item in new { try Task.checkCancellation(); do { try await client.add(item, toCollection: id) } catch let error as MergedClient.Elsewhere { out.problems.append("“\(set.title)”: \(error.localizedDescription)") } }
                collections[i] = id; out.collections += 1
                guard plan.collections[i] == nil else { continue }
                if client.canSort(collection: id) {
                    // Only if it had an order by hand: otherwise it's in the right one by itself.
                    let there = try await AnswerCache.$fresh.withValue(true) { try await client.collectionItems(id) }, place = Dictionary(items.enumerated().map { ($1.ratingKey, $0) }, uniquingKeysWith: { a, _ in a })
                    for move in PlaylistChanges(from: there, to: there.sorted { (place[$0.ratingKey] ?? .max) < (place[$1.ratingKey] ?? .max) }).moves { try await client.move(move.track, after: move.after, inCollection: id) }
                }
                try await dress(set, id, .collection, file, client)
            } catch { failed(set.title, error) }
        }

        // A few ratings at a time, straight to the server.
        var next = rated.makeIterator(), bad = 0
        await withTaskGroup(of: Bool.self) { group in
            func more() { guard !Task.isCancelled, let one = next.next() else { return }; group.addTask { (try? await client.rate(one.id, stars: one.stars)) != nil } }
            for _ in 0..<4 { more() }
            for await worked in group {
                if worked { out.ratings += 1 } else { bad += 1 }
                if out.ratings % 20 == 0 { step(say("Setting your ratings…"), 1) }
                // The server is gone.
                if bad > 20, out.ratings == 0 { group.cancelAll(); break }
                more()
            }
        }
        if bad > 0 { out.problems.append(bad == 1 ? say("One rating couldn’t be saved.") : say("\(bad) ratings couldn’t be saved.")) }

        out.wasStopped = Task.isCancelled
        if !out.wasStopped {
            if let look = file.look, choice.look {
                // The new ones too, as some may be pinned.
                let sets = out.collections > 0 ? (try? await client.collections(library.id)) ?? store.collections ?? [] : store.collections ?? []
                let lists = out.playlists > 0 ? (try? await client.playlists(library.id)) ?? store.playlists ?? [] : store.playlists ?? []
                apply(look, plan, playlists, collections, sets, lists); out.hasLook = true
            }
            if choice.settings, let settings = file.look?.settings { KeptSettings.read(settings) }
            // Everything a whole library had, or what these playlists wait for.
            let gone: [MissingSongs.Song] = plan.songs.indices.filter { plan.songs[$0] == nil && (file.isWhole || wants[$0] != nil) }.map { i in
                let song = file.songs[i], cover = LibraryFile.coverName(song.album, song.albumArtist ?? song.artist)
                return .init(title: song.title, artist: song.artist, album: song.album, albumArtist: song.albumArtist, year: song.year, seconds: song.seconds, disc: song.disc, track: song.track,
                             cover: file.files[cover] == nil ? nil : String(cover.dropFirst("Covers/".count)), wants: wants[i] ?? [])
            }
            MissingSongs.shared.add(gone, covers: file.files)
            out.missing = gone.count
        }
        file.files = [:]
        tell(1, say("Almost done…"))
        store.listsChanged(); store.reload(quietly: true)
        try? await Task.sleep(for: .milliseconds(600))
        return out
    }

    /// The new playlist's id. Nil if there's nothing to put in it.
    private func make(_ list: LibraryFile.List, _ plan: Plan, _ client: any MusicClient, _ library: MusicLibrary, _ out: inout Outcome) async throws -> String? {
        if let rules = list.rules {
            let home = client.smartHomes.first { $0.title == list.server } ?? client.smartHomes.first
            do { if let id = try await client.createSmart(list.title, rules, library: home?.id ?? library.id) { return id } } catch is SmartRules.NotHere {
                let place = home?.id.split(separator: "/").first.map(String.init), songs = await rules.pick(from: SmartLists.songs(for: place.map { $0 + "~" }))
                guard let id = try await client.createPlaylist(list.title, tracks: songs.map(\.ratingKey), library: place ?? library.id) else { return nil }
                SmartLists.shared.set(rules, for: id)
                return id
            }
        }
        let ids = list.entries.compactMap { plan.item(in: list, $0)?.ratingKey }
        guard !ids.isEmpty else { out.problems.append(say("“\(list.title)” wasn’t made, as none of its songs are here.")); return nil }
        // On the server that has most of them.
        let homes = client.homes, tags = Dictionary(grouping: ids.flatMap(Downloads.parts), by: { String($0.prefix { $0 != "~" }) }).mapValues(\.count)
        let home = homes.max { tags[$0.id] ?? 0 < tags[$1.id] ?? 0 }?.id ?? library.id
        // With one song first, so its id is known even if others are on another server.
        guard let first = ids.first(where: { id in homes.isEmpty || Downloads.parts(id).contains { $0.hasPrefix(home + "~") } }), let id = try await client.createPlaylist(list.title, tracks: [first], library: home) else { return nil }
        let at = ids.firstIndex(of: first)!, rest = Array(ids[(at + 1)...]), before = Array(ids[..<at])
        do { if !rest.isEmpty || !before.isEmpty { try await client.add(rest + before, toPlaylist: id) } } catch let error as MergedClient.Elsewhere { out.problems.append("“\(list.title)”: \(error.localizedDescription)") }
        return id
    }

    /// Description, picture, and how it's sorted here.
    private func dress(_ list: LibraryFile.List, _ id: String, _ kind: Item.Kind, _ file: LibraryFile, _ client: any MusicClient) async throws {
        if let order = list.order { UserDefaults.standard.set(order, forKey: ListOrder.key(kind, id)) }
        let picture = list.picture.flatMap { file.files[$0] }
        guard list.text?.isEmpty == false || picture != nil, let library = LibraryStore.shared.library else { return }
        guard let item = try await (kind == .playlist ? client.playlists(library.id) : client.collections(library.id)).first(where: { $0.ratingKey == id }) else { return }
        if let text = list.text, !text.isEmpty { try await client.describe(item, as: text) }
        // Whatever it is, it goes out as a picture made here.
        if let picture, let jpeg = await Task.detached(operation: { Exporter.jpeg(picture, side: 1200) }).value { try await client.setPicture(jpeg, of: item) }
    }

    private func apply(_ look: LibraryFile.Look, _ plan: Plan, _ playlists: [Int: String], _ collections: [Int: String], _ sets: [Item], _ lists: [Item]) {
        let folders = PlaylistFolders.shared, bar = SidebarLayout.shared
        // One of the same name gets what isn't in it yet.
        var all = folders.all, ids: [Int: String] = [:]
        for (i, folder) in look.folders.enumerated() {
            let filed = Set(all.flatMap(\.lists)), lists = folder.lists.compactMap { playlists[$0] }.filter { !filed.contains($0) }
            if let at = all.firstIndex(where: { $0.name == folder.name }) { all[at].lists += lists; ids[i] = all[at].id }
            else { let new = PlaylistFolders.Folder(name: folder.name, lists: lists, isOpen: folder.isOpen); all.append(new); ids[i] = new.id }
        }
        if all != folders.all { folders.replaceAll(all) }

        func item(_ kind: Item.Kind, _ at: Int) -> Item? {
            let from = kind == .artist ? plan.artists : kind == .album ? plan.albums : plan.songs
            if kind == .playlist { return playlists[at].flatMap { id in lists.first { $0.ratingKey == id } } }
            return kind == .collection ? collections[at].flatMap { id in sets.first { $0.ratingKey == id } } : from.indices.contains(at) ? from[at] : nil
        }
        var pins: [Int: Item] = [:]
        for (i, pin) in look.pins.enumerated() { if let kind = Item.Kind(rawValue: pin.kind), let found = item(kind, pin.at) { pins[i] = found } }
        func own(_ id: String) -> String? {
            let parts = id.split(separator: " ")
            guard parts.count == 2, let n = Int(parts[1]) else { return id }
            switch parts[0] {
            case "folder": return ids[n].map { "folder " + $0 }
            case "playlist": return playlists[n].map { "playlist " + $0 }
            case "pin": return pins[n].map { "pin \($0.kind.rawValue) \($0.ratingKey)" }
            default: return nil
            }
        }
        bar.take(order: look.order.compactMap(own), hidden: look.hidden.compactMap(own), pins: look.pins.indices.compactMap { pins[$0] })
        if let shelves = look.shelves.flatMap({ try? JSONDecoder().decode([HomeShelf].self, from: $0) }), !shelves.isEmpty {
            HomeLayout.shared.replaceAll(shelves.compactMap { shelf in
                shelf.moved { kind, id in Int(id).flatMap { at in kind == .playlist ? playlists[at] : kind == .collection ? collections[at] : item(kind, at)?.ratingKey } }
            })
        }
    }
}
