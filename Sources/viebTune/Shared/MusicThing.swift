import AppIntents
import Foundation

/// An album, artist, playlist, collection or song, as Siri, the Shortcuts app and the widgets see it.
/// This folder also belongs to the widgets, which know nothing of the rest of the app.
struct MusicThing: AppEntity, Codable, Hashable {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Music"
    static let defaultQuery = MusicQuery()
    enum Kind: String, Codable, Sendable, CaseIterable { case album, artist, playlist, collection, track }

    var kind: Kind
    /// As the app knows it.
    var key: String
    var title: String
    var artist = ""
    /// Its picture, by the name the server gives it.
    var thumb: String?

    var id: String { kind.rawValue + "|" + key }
    static func split(_ id: String) -> (Kind, String)? { let parts = id.split(separator: "|", maxSplits: 1); return parts.count == 2 ? Kind(rawValue: String(parts[0])).map { ($0, String(parts[1])) } : nil }

    var kindName: LocalizedStringResource { switch kind { case .album: "Album"; case .artist: "Artist"; case .playlist: "Playlist"; case .collection: "Collection"; case .track: "Song" } }
    var displayRepresentation: DisplayRepresentation {
        let what = String(localized: kindName)
        return DisplayRepresentation(title: "\(title)", subtitle: "\(artist.isEmpty ? what : "\(what) • \(artist)")", image: Board.cover(thumb).map { .init(url: $0) } ?? .init(systemName: symbol))
    }
    var symbol: String { switch kind { case .album: "square.stack"; case .artist: "music.microphone"; case .playlist: "music.note.list"; case .collection: "rectangle.stack"; case .track: "music.note" } }
}

struct MusicQuery: EntityStringQuery {
    func entities(for ids: [String]) async throws -> [MusicThing] { await Catalog.things(ids) }
    func entities(matching text: String) async throws -> [MusicThing] { await Catalog.find(text) }
    func suggestedEntities() async throws -> [MusicThing] { await Catalog.suggested() }
}
