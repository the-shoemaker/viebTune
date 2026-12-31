import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Writes down a whole library, or a few playlists.
@MainActor enum Exporter {
    typealias Tell = @MainActor (_ share: Double, _ what: String) -> Void

    /// What the file knows by its place in a list, by the ids it has here. A song or an album on two servers has several.
    private struct Places {
        var all: [String: Int] = [:]
        mutating func add(_ id: String, _ place: Int) { for part in Downloads.parts(id) { all[part] = place } }
        subscript(_ id: String) -> Int? { Downloads.parts(id).lazy.compactMap { all[$0] }.first }
    }
    private struct Book {
        var file = LibraryFile(), songs = Places(), albums = Places(), artists = Places(), playlists = Places(), collections = Places()
        var paths: [String: String] = [:]
        let stars: (Item) -> Double

        mutating func place(_ item: Item) -> Int {
            func rating(_ item: Item) -> Double? { let n = stars(item); return n > 0 ? n : nil }
            switch item.kind {
            case .artist:
                if let at = artists[item.ratingKey] { return at }
                artists.add(item.ratingKey, file.artists.count)
                file.artists.append(.init(name: item.title, rating: rating(item)))
                return file.artists.count - 1
            case .album:
                if let at = albums[item.ratingKey] { return at }
                albums.add(item.ratingKey, file.albums.count)
                file.albums.append(.init(title: item.title, artist: item.artistName, year: item.year, rating: rating(item), genres: item.allGenres.isEmpty ? nil : item.allGenres, added: item.addedAt))
                return file.albums.count - 1
            default:
                if let at = songs[item.ratingKey] { return at }
                songs.add(item.ratingKey, file.songs.count)
                let path = Downloads.parts(item.ratingKey).compactMap { paths[$0] }.first
                file.songs.append(.init(title: item.title, artist: item.artistName, album: item.parentTitle, albumArtist: item.grandparentTitle, disc: item.discNumber, track: item.index, seconds: item.seconds > 0 ? item.seconds : nil,
                                        year: item.year, genres: item.allGenres.isEmpty ? nil : item.allGenres, rating: rating(item), plays: item.plays, lastPlayed: item.lastViewedAt, added: item.addedAt,
                                        file: path))
                return file.songs.count - 1
            }
        }
    }

    private static func newBook() -> Book {
        var book = Book(stars: MusicFilter.starsNow())
        book.file.version = AppInfo.version; book.file.made = Date()
        return book
    }

    /// Everything the app knows. `covers`: small ones too, for songs the other library doesn't have.
    static func library(covers: Bool, tell: Tell) async throws -> LibraryFile {
        let store = LibraryStore.shared
        guard let client = store.client, let library = store.library, store.canEdit else { throw PlexError.unreachable }
        var book = newBook()
        book.file.isWhole = true
        tell(0.02, say("Reading your songs…"))
        async let everyPath = try? client.paths(library.id, playlist: nil)
        let songs = try await client.songs(library.id)
        book.paths = await everyPath ?? [:]
        try Task.checkCancellation()
        tell(0.3, say("Reading your songs…"))
        for artist in store.artists ?? [] { _ = book.place(artist) }
        for album in store.albums ?? [] { _ = book.place(album) }
        for song in songs { _ = book.place(song) }

        let lists = store.playlists ?? [], sets = store.collections ?? []
        for (i, list) in (lists + sets).enumerated() {
            tell(0.32 + 0.3 * Double(i) / Double(max(lists.count + sets.count, 1)), say("Reading “\(list.title)”…"))
            try await add(list, to: &book, client)
        }
        if covers {
            // One for each album, wherever its songs say they're from.
            var wanted: [String: String] = [:]
            for song in songs { if let path = song.thumb { wanted[LibraryFile.coverName(song.parentTitle, song.grandparentTitle ?? song.artistName)] = path } }
            try await pictures(wanted, side: 160, client) { name, data in book.file.files[name] = data } tell: { tell(0.62 + 0.33 * $0, say("Collecting covers…")) }
        }
        book.file.look = look(book)
        return book.file
    }

    /// Only these playlists, with the songs in them.
    static func lists(_ lists: [Item], tell: Tell = { _, _ in }) async throws -> LibraryFile {
        guard let client = LibraryStore.shared.client else { throw PlexError.unreachable }
        var book = newBook()
        for (i, list) in lists.enumerated() {
            tell(Double(i) / Double(lists.count), say("Reading “\(list.title)”…"))
            if list.kind == .playlist, let paths = try? await client.paths("", playlist: list.ratingKey) { book.paths.merge(paths) { a, _ in a } }
            try await add(list, to: &book, client)
        }
        return book.file
    }

    private static func add(_ list: Item, to book: inout Book, _ client: any MusicClient) async throws {
        try Task.checkCancellation()
        let isCollection = list.kind == .collection
        let inside = isCollection ? try await client.collectionItems(list.ratingKey) : try await AnswerCache.$fresh.withValue(true) { try await client.tracks(ofPlaylist: list.ratingKey) }
        var new = LibraryFile.List(title: list.title, text: list.summary, entries: inside.map { book.place($0) })
        if isCollection { new.of = inside.first?.kind == .artist || list.subtype == "artist" ? "artist" : "album" }
        else if list.smart { new.rules = if let kept = SmartLists.shared.kept[list.ratingKey] { kept } else { try? await client.rules(of: list) } }
        new.order = UserDefaults.standard.string(forKey: ListOrder.key(list.kind, list.ratingKey))
        if let homes = LibraryStore.shared.client?.homes, homes.count > 1 { new.server = homes.first { list.ratingKey.hasPrefix($0.id + "~") }?.title }
        let place = isCollection ? book.file.collections.count : book.file.playlists.count
        if list.hasOwnPicture, let path = list.thumb, let request = client.imageRequest(path, size: 1000), let (data, _) = try? await HTTP.session.data(for: request), let jpeg = await Task.detached(operation: { Self.jpeg(data, side: 1000) }).value {
            let name = "Pictures/\(isCollection ? "Collection" : "Playlist") \(place + 1).jpg"
            new.picture = name; book.file.files[name] = jpeg
        }
        if isCollection { book.collections.add(list.ratingKey, place); book.file.collections.append(new) } else { book.playlists.add(list.ratingKey, place); book.file.playlists.append(new) }
    }

    /// A few at a time. One that doesn't come is left out.
    private static func pictures(_ wanted: [String: String], side: Int, _ client: any MusicClient, got: (String, Data) -> Void, tell: (Double) -> Void) async throws {
        var next = wanted.sorted { $0.key < $1.key }.makeIterator(), done = 0
        await withTaskGroup(of: (String, Data?).self) { group in
            func more() {
                guard let (name, path) = next.next() else { return }
                group.addTask {
                    guard let request = client.imageRequest(path, size: side), let (data, _) = try? await HTTP.session.data(for: request) else { return (name, nil) }
                    return (name, jpeg(data, side: side))
                }
            }
            for _ in 0..<6 { more() }
            for await (name, data) in group {
                if Task.isCancelled { group.cancelAll(); break }
                if let data { got(name, data) }
                done += 1
                if done % 10 == 0 { tell(Double(done) / Double(wanted.count)) }
                more()
            }
        }
        try Task.checkCancellation()
    }
    nonisolated static func jpeg(_ data: Data, side: Int) -> Data? {
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: side] as CFDictionary, out = NSMutableData()
        guard let image = CGImageSourceCreateWithData(data as CFData, nil).flatMap({ CGImageSourceCreateThumbnailAtIndex($0, 0, options) }), let to = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(to, image, [kCGImageDestinationLossyCompressionQuality: 0.75] as CFDictionary)
        return CGImageDestinationFinalize(to) ? out as Data : nil
    }

    /// Folders, sidebar, Home and settings, with places in the file instead of the server's ids.
    private static func look(_ book: Book) -> LibraryFile.Look {
        var look = LibraryFile.Look(), book = book
        let folders = PlaylistFolders.shared.all, bar = SidebarLayout.shared
        look.folders = folders.map { .init(name: $0.name, isOpen: $0.isOpen, lists: $0.lists.compactMap { book.playlists[$0] }) }
        var pins: [String: Int] = [:]
        for item in bar.pins {
            guard let at = item.kind == .collection ? book.collections[item.ratingKey] : item.kind == .playlist ? book.playlists[item.ratingKey] : book.place(item) else { continue }
            pins["pin \(item.kind.rawValue) \(item.ratingKey)"] = look.pins.count
            look.pins.append(.init(kind: item.kind.rawValue, at: at))
        }
        func plain(_ id: String) -> String? {
            if id.hasPrefix("folder ") { return folders.firstIndex { "folder " + $0.id == id }.map { "folder \($0)" } }
            if id.hasPrefix("playlist ") { return book.playlists[String(id.dropFirst(9))].map { "playlist \($0)" } }
            if id.hasPrefix("pin ") { return pins[id].map { "pin \($0)" } }
            return id
        }
        look.order = bar.arrangement.order.compactMap(plain); look.hidden = bar.arrangement.hidden.compactMap(plain)
        let shelves = HomeLayout.shared.everything.compactMap { shelf in
            shelf.moved { kind, id in (kind == .album ? book.albums[id] : kind == .artist ? book.artists[id] : kind == .playlist ? book.playlists[id] : book.collections[id]).map(String.init) }
        }
        look.shelves = try? JSONEncoder().encode(shelves)
        look.settings = KeptSettings.write()
        return look
    }

    // MARK: Files

    enum Format: String, CaseIterable, Identifiable {
        case own, m3u, csv
        var id: String { rawValue }
        var title: String { switch self { case .own: say("viebTune"); case .m3u: say("M3U Playlist"); case .csv: say("Table (CSV)") } }
        var note: String {
            switch self {
            case .own: say("With everything: description, picture, rules and order. For viebTune on another device or with another server.")
            case .m3u: say("Nearly every music player reads this. It has the names of the songs and where their files are on your server.")
            case .csv: say("For spreadsheets, and for websites that move playlists from one service to another.")
            }
        }
    }

    /// A place of its own for each export. What's left of earlier ones goes.
    nonisolated private static func fresh() throws -> URL {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("Export", isDirectory: true)
        try? FileManager.default.removeItem(at: base)
        let new = base.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: new, withIntermediateDirectories: true)
        return new
    }
    /// The whole library in one zip, readable without viebTune too.
    static func save(_ file: LibraryFile) async throws -> URL {
        let day = Date().formatted(.iso8601.year().month().day())
        return try await Task.detached(priority: .userInitiated) {
            let base = try fresh(), folder = base.appendingPathComponent("viebTune Library", isDirectory: true), zip = base.appendingPathComponent("viebTune Library \(day).zip")
            try file.write(to: folder)
            try LibraryFile.zip(folder, to: zip)
            try? FileManager.default.removeItem(at: folder)
            return zip
        }.value
    }
    static func save(_ file: LibraryFile, as format: Format) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            let base = try fresh(), name = file.playlists.count == 1 ? LibraryFile.fileName(file.playlists[0].title) : "Playlists"
            func one(_ list: LibraryFile.List) -> Data { format == .m3u ? Data(file.m3u(list).utf8) : Data([0xEF, 0xBB, 0xBF]) + Data(file.csv(list.entries.filter(file.songs.indices.contains).map { file.songs[$0] }).utf8) }
            let ending = format == .m3u ? "m3u8" : "csv"
            if format != .own, file.playlists.count == 1 {
                let to = base.appendingPathComponent(name + "." + ending)
                try one(file.playlists[0]).write(to: to)
                return to
            }
            let folder = base.appendingPathComponent(name, isDirectory: true), zip = base.appendingPathComponent(name + ".zip")
            if format == .own { try file.write(to: folder) } else {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                for (i, list) in file.playlists.enumerated() { try one(list).write(to: folder.appendingPathComponent(LibraryFile.fileName(list.title) + (file.playlists[..<i].contains { $0.title == list.title } ? " \(i + 1)" : "") + "." + ending)) }
            }
            try LibraryFile.zip(folder, to: zip)
            try? FileManager.default.removeItem(at: folder)
            return zip
        }.value
    }
}

extension HomeShelf {
    /// The same shelf where its album, artist, playlist or collection is known by another id. Nil if it isn't there.
    func moved(_ find: (Item.Kind, String) -> String?) -> HomeShelf? {
        var new = self
        switch origin {
        case .everything, .genre: break
        case .collection(let id, let title): guard let id = find(.collection, id) else { return nil }; new.origin = .collection(id: id, title: title)
        case .album(let id, let title): guard let id = find(.album, id) else { return nil }; new.origin = .album(id: id, title: title)
        case .artist(let id, let title): guard let id = find(.artist, id) else { return nil }; new.origin = .artist(id: id, title: title)
        case .playlist(let id, let title): guard let id = find(.playlist, id) else { return nil }; new.origin = .playlist(id: id, title: title)
        }
        return new
    }
}
