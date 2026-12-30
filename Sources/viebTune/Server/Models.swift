import Foundation

/// Any library entry: artist, album, track, playlist, collection or folder.
struct Item: Codable, Hashable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable {
        case artist, album, track, playlist, collection, folder, other
        var title: String {
            switch self {
            case .artist: say("Artist")
            case .album: say("Album")
            case .track: say("Song")
            case .playlist: say("Playlist")
            case .collection: say("Collection")
            case .folder: say("Folder")
            case .other: ""
            }
        }
    }

    var kind: Kind
    var ratingKey: String
    var key: String
    var title: String
    var titleSort: String?
    var parentTitle: String?
    var parentRatingKey: String?
    var grandparentTitle: String?
    var grandparentRatingKey: String?
    var originalTitle: String?
    var thumb: String?
    var index: Int?
    var discNumber: Int?
    /// Milliseconds.
    var duration: Double?
    var year: Int?
    var released: String?
    var addedAt: Int?
    var lastViewedAt: Int?
    var userRating: Double?
    var count: Int?
    var subtype: String?
    var smart: Bool
    /// This song's place in a playlist: Plex counts, Jellyfin has ids.
    var playlistItemID: Int?
    var playlistEntry: String?
    var summary: String?
    var genre: String?
    /// If there is more than one.
    var genres: [String]?
    var part: Part?
    /// How often you've played it.
    var plays: Int?
    /// How many listeners it has worldwide, if the server knows.
    var listeners: Int?
    /// The rating is a favourite's heart, not somebody's five stars.
    var hearted: Bool?

    struct Part: Codable, Hashable, Sendable {
        var key: String
        var size: Int64?
        var container: String?
        var codec: String?
        var bitrate: Int?
    }

    /// Folders have no rating key.
    var id: String { ratingKey.isEmpty ? key : ((playlistEntry ?? playlistItemID.map(String.init)).map { "\(ratingKey)-\($0)" } ?? ratingKey) }
    var seconds: Double { (duration ?? 0) / 1000 }
    /// The performer of a track (which may differ from the album's artist), or an album's artist.
    var artistName: String {
        switch kind {
        case .track: originalTitle ?? grandparentTitle ?? ""
        case .album: parentTitle ?? ""
        default: ""
        }
    }
    /// Place on the album, across discs.
    var place: Int? { index.map { (discNumber ?? 1) * 1000 + $0 } }
    var albumName: String { kind == .track ? parentTitle ?? "" : title }
    var sortKey: String { titleSort ?? title }
    /// Ratings go to 10, shown as 5 stars.
    var stars: Double { (userRating ?? 0) / 2 }
    var allGenres: [String] { genres ?? genre.map { [$0] } ?? [] }
    static func several(_ genres: [String]) -> [String]? { genres.count > 1 ? genres : nil }
    var formatLabel: String {
        guard let part else { return "" }
        let codec = (part.codec == "pcm" ? part.container : part.codec) ?? part.container ?? ""
        return codec.replacingOccurrences(of: "wmav2", with: "wma").uppercased()
    }
}

extension Item {
    static func albumOrder(_ a: Item, _ b: Item) -> Bool {
        if a.albumName != b.albumName { return a.albumName.localizedStandardCompare(b.albumName) == .orderedAscending }
        return (a.discNumber ?? 1, a.index ?? 0) < (b.discNumber ?? 1, b.index ?? 0)
    }
}

// MARK: - Decoding JSON

/// Servers mix numbers, strings and missing fields, so everything is read leniently: one odd entry
/// never takes a whole list down.
struct PlexRecord: Decodable {
    struct Key: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(_ s: String) { stringValue = s }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    private let c: KeyedDecodingContainer<Key>
    init(from decoder: Decoder) throws { c = try decoder.container(keyedBy: Key.self) }

    func string(_ k: String) -> String? {
        if let s = try? c.decode(String.self, forKey: Key(k)) { return s.isEmpty ? nil : s }
        if let i = try? c.decode(Int.self, forKey: Key(k)) { return String(i) }
        return nil
    }
    func number(_ k: String) -> Double? {
        // "nan" and the like are numbers to Swift, but nothing that could be a size or a length.
        ((try? c.decode(Double.self, forKey: Key(k))) ?? (try? c.decode(String.self, forKey: Key(k))).flatMap(Double.init)).flatMap { $0.isFinite && abs($0) < 1e15 ? $0 : nil }
    }
    func int(_ k: String) -> Int? { number(k).flatMap { Int(exactly: $0.rounded()) } }
    func bool(_ k: String) -> Bool { (try? c.decode(Bool.self, forKey: Key(k))) ?? (int(k) == 1) }
    func strings(_ k: String) -> [String] { (try? c.decode([String].self, forKey: Key(k))) ?? [] }
    func records(_ k: String) -> [PlexRecord] { (try? c.decode([PlexRecord].self, forKey: Key(k))) ?? [] }
    func record(_ k: String) -> PlexRecord? { try? c.decode(PlexRecord.self, forKey: Key(k)) }

    var item: Item? {
        guard let title = string("title") else { return nil }
        let ratingKey = string("ratingKey") ?? ""
        let kind: Item.Kind = switch string("type") {
        case "artist": .artist
        case "album": .album
        case "track": .track
        case "playlist": .playlist
        case "collection": .collection
        default: ratingKey.isEmpty ? .folder : .other
        }
        guard kind != .other else { return nil }
        // The first version that actually has a file.
        var part: Item.Part?
        for media in records("Media") {
            if let file = media.records("Part").first(where: { $0.string("key") != nil }) {
                part = Item.Part(key: file.string("key")!, size: file.number("size").map { Int64($0) },
                                 container: file.string("container") ?? media.string("container"),
                                 codec: media.string("audioCodec"), bitrate: media.int("bitrate"))
                break
            }
        }
        return Item(
            kind: kind, ratingKey: ratingKey, key: string("key") ?? "", title: title, titleSort: string("titleSort"),
            parentTitle: string("parentTitle"), parentRatingKey: string("parentRatingKey"),
            grandparentTitle: string("grandparentTitle"), grandparentRatingKey: string("grandparentRatingKey"),
            originalTitle: string("originalTitle"),
            thumb: string("thumb") ?? string("parentThumb") ?? string("grandparentThumb") ?? string("composite"),
            index: int("index"), discNumber: int("parentIndex"), duration: number("duration"),
            year: int("year") ?? int("parentYear"), released: string("originallyAvailableAt"),
            addedAt: int("addedAt"), lastViewedAt: int("lastViewedAt"), userRating: number("userRating"),
            count: int("leafCount") ?? int("childCount"), subtype: string("subtype"), smart: bool("smart"),
            playlistItemID: int("playlistItemID"), playlistEntry: nil, summary: string("summary"),
            genre: records("Genre").first?.string("tag"), genres: Item.several(records("Genre").compactMap { $0.string("tag") }), part: part,
            plays: int("viewCount"), listeners: int("ratingCount"))
    }
}

struct MusicLibrary: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var title: String
}

/// Genres, moods and styles of artists or albums.
enum TagKind: String, CaseIterable, Hashable, Sendable {
    case artistGenres, albumGenres, artistMoods, albumMoods, artistStyles, albumStyles

    var field: String {
        switch self {
        case .artistGenres, .albumGenres: "genre"
        case .artistMoods, .albumMoods: "mood"
        case .artistStyles, .albumStyles: "style"
        }
    }
    var isArtist: Bool { self == .artistGenres || self == .artistMoods || self == .artistStyles }
    var title: String {
        switch self {
        case .artistGenres: say("Artist Genres")
        case .artistMoods: say("Artist Moods")
        case .artistStyles: say("Artist Styles")
        case .albumGenres: say("Album Genres")
        case .albumMoods: say("Album Moods")
        case .albumStyles: say("Album Styles")
        }
    }
    /// One of them: "Genre".
    var single: String { field == "genre" ? say("Genre") : field == "mood" ? say("Mood") : say("Style") }
    var symbol: String {
        switch field {
        case "genre": "guitars"
        case "mood": "theatermasks"
        default: "paintbrush"
        }
    }
}

struct Tag: Hashable, Identifiable, Sendable {
    var id: String
    var title: String
}
