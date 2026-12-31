import Compression
import Foundation

/// A whole library, or a few playlists, on paper: what an export writes and an import reads. Everything stands for itself by its name,
/// as nothing on another server has the same number. The words in it are plain, so other apps can read it too.
struct LibraryFile: Codable, Sendable {
    struct Song: Codable, Hashable, Sendable {
        var title: String, artist: String
        var album: String?, albumArtist: String?
        var disc: Int?, track: Int?
        var seconds: Double?
        var year: Int?
        var genres: [String]?
        /// One to five stars, with halves.
        var rating: Double?
        var plays: Int?
        /// Seconds since 1970.
        var lastPlayed: Int?, added: Int?
        /// Where the server has it.
        var file: String?
    }
    struct Album: Codable, Hashable, Sendable { var title: String, artist: String; var year: Int?; var rating: Double?; var genres: [String]?; var added: Int? }
    struct Artist: Codable, Hashable, Sendable { var name: String; var rating: Double? }
    /// A playlist (of songs) or a collection (of albums or artists).
    struct List: Codable, Sendable {
        var title: String
        var text: String?
        /// Places in `songs`, `albums` or `artists`.
        var entries: [Int]
        /// Of a collection: "album" or "artist".
        var of: String?
        /// A file beside this one.
        var picture: String?
        /// It fills itself.
        var rules: SmartRules?
        /// How its page sorts it, in viebTune's words.
        var order: String?
        /// From several servers: which one it was on.
        var server: String?
    }
    struct Folder: Codable, Sendable { var name: String, isOpen: Bool, lists: [Int] }
    /// An album, artist, song or collection in the sidebar.
    struct Pin: Codable, Sendable { var kind: String, at: Int }
    /// What only viebTune understands.
    struct Look: Codable, Sendable {
        var folders: [Folder] = []
        var pins: [Pin] = []
        /// The entries of the sidebar: "home", "folder 0", "playlist 3", "pin 2".
        var order: [String] = [], hidden: [String] = []
        /// The shelves of Home, with places in the lists above instead of the server's numbers.
        var shelves: Data?
        /// A property list with the settings.
        var settings: Data?
    }

    var app = "viebTune"
    var format = 1
    var version: String?
    var made: Date?
    /// Everything there was, not just what's in the lists.
    var isWhole = false
    var songs: [Song] = [], albums: [Album] = [], artists: [Artist] = []
    var playlists: [List] = [], collections: [List] = []
    var look: Look?

    /// Files beside it, by their names in it: pictures of lists, and small covers.
    var files: [String: Data] = [:]
    private enum CodingKeys: String, CodingKey { case app, format, version, made, isWhole, songs, albums, artists, playlists, collections, look }
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        app = try c.decodeIfPresent(String.self, forKey: .app) ?? app
        format = try c.decodeIfPresent(Int.self, forKey: .format) ?? 1
        version = try c.decodeIfPresent(String.self, forKey: .version); made = try c.decodeIfPresent(Date.self, forKey: .made)
        isWhole = try c.decodeIfPresent(Bool.self, forKey: .isWhole) ?? false
        songs = try c.decodeIfPresent([Song].self, forKey: .songs) ?? []; albums = try c.decodeIfPresent([Album].self, forKey: .albums) ?? []; artists = try c.decodeIfPresent([Artist].self, forKey: .artists) ?? []
        playlists = try c.decodeIfPresent([List].self, forKey: .playlists) ?? []; collections = try c.decodeIfPresent([List].self, forKey: .collections) ?? []
        // A look from a later version may be beyond this one. The music isn't.
        look = try? c.decodeIfPresent(Look.self, forKey: .look)
    }

    /// The same cover for every song of an album.
    static func coverName(_ album: String?, _ artist: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in (MergedClient.normal(album ?? "") + "|" + MergedClient.normal(artist)).utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        return "Covers/" + String(hash, radix: 16) + ".jpg"
    }

    enum Problem: LocalizedError {
        case unknown, empty, newer, broken
        var errorDescription: String? {
            switch self {
            case .unknown: say("viebTune can’t read this kind of file. It takes its own exports, M3U, CSV and XSPF playlists, and a library exported from Apple Music as XML.")
            case .empty: say("There’s no song in this file.")
            case .newer: say("This file was made with a newer version of viebTune. Update the app first.")
            case .broken: say("This file is damaged.")
            }
        }
    }
}

// MARK: - Writing

extension LibraryFile {
    static let name = "Library.json"

    func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]; encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }

    /// The playlist format nearly every player reads. An app on the same computer as the music finds it by its path, others by the names.
    func m3u(_ list: List) -> String {
        func line(_ text: String) -> String { text.split(whereSeparator: \.isNewline).joined(separator: " ") }
        var out = ["#EXTM3U", "#PLAYLIST:" + line(list.title)]
        for song in list.entries.filter(songs.indices.contains).map({ songs[$0] }) {
            out.append("#EXTINF:\(Int((song.seconds ?? -1).rounded())),\(line(song.artist)) - \(line(song.title))")
            if let album = song.album { out.append("#EXTALB:" + line(album)) }
            if let artist = song.albumArtist { out.append("#EXTART:" + line(artist)) }
            out.append(line(song.file ?? "\(song.artist) - \(song.title)".replacingOccurrences(of: "/", with: "_")))
        }
        return out.joined(separator: "\n") + "\n"
    }

    private static func cell(_ text: String) -> String { text.contains { ",\"\n\r;".contains($0) } ? "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : text }
    /// A table with the words services use that move playlists from one place to another.
    func csv(_ chosen: [Song]) -> String {
        func number(_ n: Int?) -> String { n.map(String.init) ?? "" }
        func day(_ n: Int?) -> String { n.map { Date(timeIntervalSince1970: Double($0)).formatted(.iso8601) } ?? "" }
        var out = ["Track Name,Artist Name,Album Name,Album Artist,Disc Number,Track Number,Duration (ms),Year,Genres,Rating,Plays,Last Played,Added,File"]
        for s in chosen {
            out.append([s.title, s.artist, s.album ?? "", s.albumArtist ?? "", number(s.disc), number(s.track), number(s.seconds.map { Int(($0 * 1000).rounded()) }), number(s.year), (s.genres ?? []).joined(separator: "; "),
                        s.rating.map { $0.formatted(.number.locale(Locale(identifier: "en_US_POSIX"))) } ?? "", number(s.plays), day(s.lastPlayed), day(s.added), s.file ?? ""].map(Self.cell).joined(separator: ","))
        }
        return out.joined(separator: "\r\n") + "\r\n"
    }

    /// A name that's fine on every disk.
    static func fileName(_ title: String) -> String {
        var name = String(title.map { "/\\:*?\"<>|".contains($0) || $0.isNewline ? "-" : $0 }).trimmingCharacters(in: .whitespaces)
        while name.hasPrefix(".") { name.removeFirst() }
        return name.isEmpty ? "Playlist" : String(name.prefix(80))
    }

    /// A folder with everything in it: for viebTune, and beside that for all the others.
    func write(to folder: URL) throws {
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        try json().write(to: folder.appendingPathComponent(Self.name))
        for (name, data) in self.files {
            let file = folder.appendingPathComponent(name)
            try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file)
        }
        if !playlists.isEmpty {
            let place = folder.appendingPathComponent("Playlists", isDirectory: true)
            try files.createDirectory(at: place, withIntermediateDirectories: true)
            var used = Set<String>()
            for list in playlists {
                let title = Self.fileName(list.title)
                var name = title, n = 2
                while !used.insert(name.lowercased()).inserted { name = "\(title) \(n)"; n += 1 }
                try Data(m3u(list).utf8).write(to: place.appendingPathComponent(name + ".m3u8"))
            }
        }
        if isWhole {
            // Numbers and Excel only see the accents right with these three bytes in front.
            try (Data([0xEF, 0xBB, 0xBF]) + Data(csv(songs).utf8)).write(to: folder.appendingPathComponent("Songs.csv"))
        }
    }

    /// Everything in one file, put together by the system.
    static func zip(_ folder: URL, to file: URL) throws {
        var problem: NSError?, inner: Error?
        NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading, error: &problem) { made in
            do { try? FileManager.default.removeItem(at: file); try FileManager.default.copyItem(at: made, to: file) } catch { inner = error }
        }
        if let error = problem ?? inner { throw error }
    }
}

// MARK: - Reading

extension LibraryFile {
    /// Whatever it is: an export (also unpacked), or a playlist from somewhere else.
    init(reading url: URL) throws {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) else { throw Problem.broken }
        if isFolder.boolValue {
            let all = (FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey])?.compactMap { $0 as? URL } ?? []).filter { !$0.lastPathComponent.hasPrefix(".") }
            var found: [String: Data] = [:]
            let base = url.standardizedFileURL.path + "/"
            for file in all where (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true { found[String(file.standardizedFileURL.path.dropFirst(base.count))] = try? Data(contentsOf: file, options: .mappedIfSafe) }
            try self.init(files: found)
        } else { try self.init(try Data(contentsOf: url, options: .mappedIfSafe), named: url.lastPathComponent) }
    }

    /// From an unpacked folder. The library may lie one folder further down.
    init(files: [String: Data]) throws {
        if let main = files.keys.filter({ ($0 as NSString).lastPathComponent == Self.name && !$0.hasPrefix("__MACOSX") }).min(by: { $0.count < $1.count }), let data = files[main] {
            self = try Self.decode(data)
            let base = String(main.dropLast(Self.name.count))
            for (name, data) in files where name.hasPrefix(base) && (name.hasSuffix(".jpg") || name.hasSuffix(".jpeg")) { self.files[String(name.dropFirst(base.count))] = data }
            return
        }
        // Several playlists from elsewhere, all at once.
        self.init()
        for (name, data) in files.sorted(by: { $0.key.localizedStandardCompare($1.key) == .orderedAscending }) where !name.hasPrefix("__MACOSX") {
            if let one = try? LibraryFile(data, named: (name as NSString).lastPathComponent) { add(one) }
        }
        if songs.isEmpty { throw Problem.unknown }
    }

    init(_ data: Data, named name: String) throws {
        let title = (name as NSString).deletingPathExtension, kind = (name as NSString).pathExtension.lowercased()
        if data.starts(with: [0x50, 0x4B, 0x03, 0x04]) { try self.init(files: Zip.read(data)); return }
        if kind == "json" || data.first == UInt8(ascii: "{") { self = try Self.decode(data); if songs.isEmpty, albums.isEmpty, artists.isEmpty { throw Problem.empty }; return }
        let text = Self.text(data)
        if kind.hasPrefix("m3u") || text.hasPrefix("#EXTM3U") { self = Self.m3u(text, title) }
        else if data.starts(with: Data("bplist".utf8)) || text.prefix(600).contains("<plist") { self = try Self.music(data) }
        else if kind == "xspf" || text.prefix(600).contains("<playlist") { self = Self.xspf(data, title) }
        else if ["csv", "tsv", "txt"].contains(kind), let read = Self.csv(text, title) { self = read }
        else { throw Problem.unknown }
        if songs.isEmpty { throw Problem.empty }
    }

    private static func decode(_ data: Data) throws -> LibraryFile {
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        guard let read = try? decoder.decode(LibraryFile.self, from: data) else { throw Problem.broken }
        if read.format > 1 { throw Problem.newer }
        return read
    }
    private static func text(_ data: Data) -> String {
        var data = data
        if data.starts(with: [0xEF, 0xBB, 0xBF]) { data = data.dropFirst(3) }
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) { return String(data: data, encoding: .utf16) ?? "" }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) ?? String(decoding: data, as: UTF8.self)
    }

    /// Another file's songs and playlists behind these.
    mutating func add(_ other: LibraryFile) {
        let from = songs.count
        songs += other.songs
        playlists += other.playlists.map { var list = $0; list.entries = list.entries.map { $0 + from }; return list }
    }

    private static func m3u(_ text: String, _ name: String) -> LibraryFile {
        var file = LibraryFile(), title = name, next: (seconds: Double?, names: String)?, album: String?, artist: String?
        for line in text.split(whereSeparator: \.isNewline).map({ $0.trimmingCharacters(in: .whitespaces) }) where !line.isEmpty {
            if line.hasPrefix("#") {
                func rest(_ tag: String) -> String? { line.uppercased().hasPrefix(tag) ? line.dropFirst(tag.count).trimmingCharacters(in: .whitespaces) : nil }
                if let text = rest("#PLAYLIST:"), !text.isEmpty { title = text } else if let text = rest("#EXTALB:") { album = text } else if let text = rest("#EXTART:") { artist = text }
                else if let text = rest("#EXTINF:") {
                    // Some put more between the length and the name: -1 tvg-id="x",Artist - Title
                    let cut = text.firstIndex(of: ",") ?? text.endIndex
                    next = (Double(text[..<cut].prefix { $0.isNumber || $0 == "-" || $0 == "." }).flatMap { $0 > 0 ? $0 : nil }, cut < text.endIndex ? String(text[text.index(after: cut)...]).trimmingCharacters(in: .whitespaces) : "")
                }
                continue
            }
            // What the names don't tell is in the path: …/Artist/Album/03 Title.flac
            let path = (line.removingPercentEncoding ?? line).replacingOccurrences(of: "\\", with: "/"), parts = path.split(separator: "/").map(String.init)
            var bare = ((parts.last ?? path) as NSString).deletingPathExtension
            if let from = bare.range(of: #"^(\d{1,2}[-.])?\d{1,3}[ ._-]+(?=\S)"#, options: .regularExpression) { bare.removeSubrange(from) }
            let told = next?.names.isEmpty == false ? next!.names : bare
            var song = Song(title: told, artist: artist ?? (parts.count >= 3 ? parts[parts.count - 3] : ""))
            if let cut = told.range(of: " - ") { song.artist = String(told[..<cut.lowerBound]).trimmingCharacters(in: .whitespaces); song.title = String(told[cut.upperBound...]).trimmingCharacters(in: .whitespaces) }
            song.album = album ?? (parts.count >= 3 ? parts[parts.count - 2] : nil); song.albumArtist = artist; song.seconds = next?.seconds; song.file = line
            file.songs.append(song)
            next = nil; album = nil; artist = nil
        }
        file.playlists = [List(title: title, entries: Array(file.songs.indices))]
        return file
    }

    static func table(_ text: String) -> [[String]] {
        let first = text.prefix { !$0.isNewline }
        let mark = [",", ";", "\t"].map { (Character($0), first.components(separatedBy: $0).count) }.max { $0.1 < $1.1 }!.0
        var rows: [[String]] = [], row: [String] = [], cell = "", isQuoted = false, wasQuote = false
        for c in text {
            if isQuoted {
                if wasQuote { wasQuote = false; if c == "\"" { cell.append(c); continue }; isQuoted = false } else if c == "\"" { wasQuote = true; continue } else { cell.append(c); continue }
            }
            if c == "\"", cell.isEmpty { isQuoted = true }
            else if c == mark { row.append(cell); cell = "" }
            else if c.isNewline { row.append(cell); cell = ""; if row.contains(where: { !$0.isEmpty }) { rows.append(row) }; row = [] }
            else { cell.append(c) }
        }
        row.append(cell); if row.contains(where: { !$0.isEmpty }) { rows.append(row) }
        return rows
    }

    /// "3:45", "225" or "225000".
    private static func seconds(_ text: String) -> Double? {
        var sum = 0.0
        for part in text.split(separator: ":") { guard let n = Double(part) else { return nil }; sum = sum * 60 + n }
        return sum > 10_000 ? sum / 1000 : sum
    }

    /// Nil if it isn't about songs.
    private static func csv(_ text: String, _ name: String) -> LibraryFile? {
        let rows = table(text)
        guard let head = rows.first?.map({ $0.lowercased().trimmingCharacters(in: .whitespaces) }) else { return nil }
        func column(_ names: String...) -> Int? { names.lazy.compactMap { head.firstIndex(of: $0) }.first }
        guard let title = column("track name", "title", "song", "song name", "name", "track", "titel") else { return nil }
        let artist = column("artist name(s)", "artist name", "artist names", "artist", "artists", "performer", "künstler", "interpret"), album = column("album name", "album", "album title"), albumArtist = column("album artist", "album artist name(s)", "albumartist")
        let ms = column("duration (ms)", "track duration (ms)", "duration_ms", "length (ms)"), length = column("duration", "length", "seconds", "time"), playlist = column("playlist name", "playlist"), year = column("year", "album release date", "release date"), file = column("file", "path", "location")
        let rating = column("rating")
        var out = LibraryFile(), lists: [(String, [Int])] = []
        for row in rows.dropFirst() {
            func at(_ i: Int?) -> String? { i.flatMap { row.indices.contains($0) ? row[$0].trimmingCharacters(in: .whitespaces) : nil }.flatMap { $0.isEmpty ? nil : $0 } }
            guard let name = at(title) else { continue }
            var song = Song(title: name, artist: at(artist) ?? at(albumArtist) ?? "", album: at(album), albumArtist: at(albumArtist))
            song.seconds = at(ms).flatMap(Double.init).map { $0 / 1000 } ?? at(length).flatMap(Self.seconds)
            song.year = at(year).flatMap { Int($0.prefix(4)) }; song.file = at(file); song.rating = at(rating).flatMap(Double.init).flatMap { (0.5...5).contains($0) ? $0 : nil }
            let to = at(playlist) ?? ""
            if let i = lists.firstIndex(where: { $0.0 == to }) { lists[i].1.append(out.songs.count) } else { lists.append((to, [out.songs.count])) }
            out.songs.append(song)
        }
        out.playlists = lists.map { List(title: $0.0.isEmpty ? name : $0.0, entries: $0.1) }
        return out
    }

    private static func xspf(_ data: Data, _ name: String) -> LibraryFile {
        final class Reader: NSObject, XMLParserDelegate {
            var file = LibraryFile(), title = "", note: String?, song: Song?, text = ""
            func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) { text = ""; if name == "track" { song = Song(title: "", artist: "") } }
            func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
            func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
                let value = text.trimmingCharacters(in: .whitespacesAndNewlines); text = ""
                guard song != nil else { if name == "title", title.isEmpty { title = value } else if name == "annotation" { note = value }; return }
                switch name {
                case "title": song?.title = value
                case "creator": song?.artist = value
                case "album": song?.album = value
                case "duration": song?.seconds = Double(value).map { $0 / 1000 }
                case "location": song?.file = value.removingPercentEncoding
                case "track": if let song, !song.title.isEmpty { file.songs.append(song) }; song = nil
                default: break
                }
            }
        }
        let reader = Reader(), parser = XMLParser(data: data)
        parser.delegate = reader; parser.shouldResolveExternalEntities = false
        parser.parse()
        reader.file.playlists = [List(title: reader.title.isEmpty ? name : reader.title, text: reader.note, entries: Array(reader.file.songs.indices))]
        return reader.file
    }

    /// The library Apple Music and iTunes export as XML, with all playlists or just one.
    private static func music(_ data: Data) throws -> LibraryFile {
        guard let all = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any], let tracks = all["Tracks"] as? [String: [String: Any]] else { throw Problem.unknown }
        var file = LibraryFile(), place: [Int: Int] = [:]
        for (key, track) in tracks.sorted(by: { (Int($0.key) ?? 0) < (Int($1.key) ?? 0) }) {
            guard let title = track["Name"] as? String, track["Podcast"] == nil, track["Has Video"] == nil else { continue }
            place[Int(key) ?? 0] = file.songs.count
            func when(_ key: String) -> Int? { (track[key] as? Date).map { Int($0.timeIntervalSince1970) } }
            file.songs.append(Song(title: title, artist: track["Artist"] as? String ?? "", album: track["Album"] as? String, albumArtist: track["Album Artist"] as? String, disc: track["Disc Number"] as? Int, track: track["Track Number"] as? Int,
                                   seconds: (track["Total Time"] as? Double).map { $0 / 1000 }, year: track["Year"] as? Int, genres: (track["Genre"] as? String).map { [$0] },
                                   rating: track["Rating Computed"] == nil ? (track["Rating"] as? Double).flatMap { $0 > 0 ? $0 / 20 : nil } : nil, plays: track["Play Count"] as? Int, lastPlayed: when("Play Date UTC"), added: when("Date Added")))
        }
        for list in all["Playlists"] as? [[String: Any]] ?? [] where list["Master"] == nil && list["Distinguished Kind"] == nil && list["Folder"] == nil {
            let entries = (list["Playlist Items"] as? [[String: Any]] ?? []).compactMap { ($0["Track ID"] as? Int).flatMap { place[$0] } }
            if let title = list["Name"] as? String, !entries.isEmpty { file.playlists.append(List(title: title, text: list["Description"] as? String, entries: entries)) }
        }
        return file
    }
}

/// Reads what the system packed, as it only offers to pack.
enum Zip {
    static func read(_ data: Data) throws -> [String: Data] {
        let bytes = [UInt8](data), broken = LibraryFile.Problem.broken
        func n(_ at: Int, _ size: Int) throws -> Int {
            guard at >= 0, at + size <= bytes.count else { throw broken }
            return (0..<size).reduce(0) { $0 | Int(bytes[at + $1]) << (8 * $1) }
        }
        // The list of what's in it is at the end.
        guard bytes.count > 22, let end = stride(from: bytes.count - 22, through: max(0, bytes.count - 66_000), by: -1).first(where: { bytes[$0] == 0x50 && bytes[$0 + 1] == 0x4B && bytes[$0 + 2] == 5 && bytes[$0 + 3] == 6 }) else { throw broken }
        var at = try n(end + 16, 4), out: [String: Data] = [:], whole = 0
        for _ in 0..<(try n(end + 10, 2)) {
            guard try n(at, 4) == 0x02014B50 else { throw broken }
            let way = try n(at + 10, 2), packed = try n(at + 20, 4), size = try n(at + 24, 4), nameLength = try n(at + 28, 2), local = try n(at + 42, 4)
            guard at + 46 + nameLength <= bytes.count else { throw broken }
            let name = String(decoding: bytes[(at + 46)..<(at + 46 + nameLength)], as: UTF8.self)
            at += 46 + nameLength + (try n(at + 30, 2)) + (try n(at + 32, 2))
            guard !name.hasSuffix("/"), !name.hasPrefix("__MACOSX") else { continue }
            whole += size
            // Nobody's library is that big. A file that says so wants to fill the memory.
            guard whole < 1_500_000_000 else { throw broken }
            let start = local + 30 + (try n(local + 26, 2)) + (try n(local + 28, 2))
            guard start + packed <= bytes.count else { throw broken }
            if way == 0 { out[name] = Data(bytes[start..<(start + packed)]); continue }
            guard way == 8 else { throw broken }
            if size == 0 { out[name] = Data(); continue }
            var plain = Data(count: size)
            let made = plain.withUnsafeMutableBytes { to in
                bytes.withUnsafeBufferPointer { compression_decode_buffer(to.bindMemory(to: UInt8.self).baseAddress!, size, $0.baseAddress! + start, packed, nil, COMPRESSION_ZLIB) }
            }
            guard made == size else { throw broken }
            out[name] = plain
        }
        return out
    }
}
