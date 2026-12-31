import AppIntents
import Foundation
import MediaIntents

// The words of the new Siri (iOS and macOS 27): "play this album in viebTune", with whatever name somebody says.

@available(iOS 27, macOS 27, *)
@AppEntity(schema: .audio.artist)
struct SiriArtist {
    static let defaultQuery = Query()
    let id: String
    var name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
    struct Query: EntityStringQuery {
        static let persistentIdentifier = "SiriArtistQuery"
        func entities(for ids: [String]) async throws -> [SiriArtist] { await Catalog.things(ids).map(SiriArtist.init) }
        func entities(matching text: String) async throws -> [SiriArtist] { await Catalog.find(text, .artist).map(SiriArtist.init) }
    }
    init(_ thing: MusicThing) { id = thing.id; name = thing.title }
}

@available(iOS 27, macOS 27, *)
@AppEntity(schema: .audio.album)
struct SiriAlbum {
    static let defaultQuery = Query()
    let id: String
    var title: String
    var artistName: String
    var artists: [SiriArtist]
    var universalProductCode: String?
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)", subtitle: "\(artistName)") }
    struct Query: EntityStringQuery {
        static let persistentIdentifier = "SiriAlbumQuery"
        func entities(for ids: [String]) async throws -> [SiriAlbum] { await Catalog.things(ids).map(SiriAlbum.init) }
        func entities(matching text: String) async throws -> [SiriAlbum] { await Catalog.find(text, .album).map(SiriAlbum.init) }
    }
    init(_ thing: MusicThing) { id = thing.id; title = thing.title; artistName = thing.artist; artists = [] }
}

@available(iOS 27, macOS 27, *)
@AppEntity(schema: .audio.playlist)
struct SiriPlaylist {
    static let defaultQuery = Query()
    let id: String
    var title: String
    var owner: Owner?
    var createdByMe: Bool?
    var curatedForMe: Bool?
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }
    @UnionValue enum Owner { case person(IntentPerson), name(String) }
    struct Query: EntityStringQuery {
        static let persistentIdentifier = "SiriPlaylistQuery"
        func entities(for ids: [String]) async throws -> [SiriPlaylist] { await Catalog.things(ids).map(SiriPlaylist.init) }
        func entities(matching text: String) async throws -> [SiriPlaylist] { await Catalog.find(text, .playlist).map(SiriPlaylist.init) }
    }
    init(_ thing: MusicThing) { id = thing.id; title = thing.title; createdByMe = true }
}

@available(iOS 27, macOS 27, *)
@AppEntity(schema: .audio.song)
struct SiriSong {
    static let defaultQuery = Query()
    let id: String
    var title: String
    var artistName: String
    var composerName: String?
    var albumTitle: String?
    var artists: [SiriArtist]
    var album: SiriAlbum?
    var composers: [SiriArtist]
    var internationalStandardRecordingCode: String?
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)", subtitle: "\(artistName)") }
    struct Query: EntityStringQuery {
        static let persistentIdentifier = "SiriSongQuery"
        func entities(for ids: [String]) async throws -> [SiriSong] { await Catalog.things(ids).map(SiriSong.init) }
        func entities(matching text: String) async throws -> [SiriSong] { await Catalog.find(text, .track).map(SiriSong.init) }
    }
    init(_ thing: MusicThing) { id = thing.id; title = thing.title; artistName = thing.artist; artists = []; composers = [] }
}

@available(iOS 27, macOS 27, *)
@AppEntity(schema: .audio.warmupAudioQueueResult)
struct SiriWarmQueue {
    static let defaultQuery = Query()
    let id: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "Queue") }
    struct Query: EntityStringQuery {
        static let persistentIdentifier = "SiriWarmQueueQuery"
        func entities(for ids: [String]) async throws -> [SiriWarmQueue] { [] }
        func entities(matching text: String) async throws -> [SiriWarmQueue] { [] }
    }
}

@available(iOS 27, macOS 27, *)
@UnionValue enum SiriAudioItem {
    case song(SiriSong), album(SiriAlbum), artist(SiriArtist), playlist(SiriPlaylist)
    var id: String { switch self { case .song(let one): one.id; case .album(let one): one.id; case .artist(let one): one.id; case .playlist(let one): one.id } }
}

@available(iOS 27, macOS 27, *)
@AppEnum(schema: .audio.playbackAttributes)
enum SiriPlayback: String {
    case shuffle, `repeat`
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [.shuffle: "Shuffle", .repeat: "Repeat"]
}
@available(iOS 27, macOS 27, *)
@AppEnum(schema: .audio.queueInsertionLocation)
enum SiriQueuePlace: String {
    case next, tail
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [.next: "Play Next", .tail: "Play Last"]
}

/// Looks for what was said.
@available(iOS 27, macOS 27, *)
struct SiriSearch: IntentValueQuery {
    @MainActor func values(for search: AudioSearch) async throws -> [SiriAudioItem] {
        let found: [Item] = switch search.criteria {
        case .searchQuery(let text): await Catalog.search(text, limit: 12)
        // "Play some music": what you like and heard last.
        default: await Catalog.suggested().prefix(8).asyncItems()
        }
        return found.compactMap { MusicThing($0) }.compactMap { thing -> SiriAudioItem? in
            switch thing.kind {
            case .track: .song(SiriSong(thing))
            case .album: .album(SiriAlbum(thing))
            case .artist: .artist(SiriArtist(thing))
            case .playlist: .playlist(SiriPlaylist(thing))
            case .collection: nil
            }
        }
    }
}
private extension Collection where Element == MusicThing {
    @MainActor func asyncItems() async -> [Item] { var all: [Item] = []; for one in self { if let item = await Catalog.item(one.id) { all.append(item) } }; return all }
}

@available(iOS 27, macOS 27, *)
@AppIntent(schema: .audio.playAudio)
struct SiriPlayIntent: AudioPlaybackIntent {
    var audioEntity: SiriAudioItem
    var playbackAttributes: Set<SiriPlayback>
    var warmupAudioQueueResult: SiriWarmQueue?
    var queueLocation: SiriQueuePlace?

    @MainActor func perform() async throws -> some IntentResult {
        guard await Headless.ready() else { throw Headless.problem }
        guard let item = await Catalog.item(audioEntity.id) else { throw SiriProblem.notFound("") }
        let player = Player.shared
        if let queueLocation, player.track != nil {
            let tracks = item.kind == .track ? [item] : try await LibraryStore.shared.tracks(for: item)
            if queueLocation == .next { player.playNext(tracks) } else { player.addToQueue(tracks) }
            return .result()
        }
        try await player.start(item, shuffled: playbackAttributes.contains(.shuffle))
        if playbackAttributes.contains(.repeat) { player.setRepeat(item.kind == .track ? .one : .all) }
        return .result()
    }
}
