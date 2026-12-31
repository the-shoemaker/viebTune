import Intents
import UIKit

/// "Hey Siri, play … in viebTune" on every iPhone, with any name. The newer Siri goes by Siri/SiriAudio.swift instead.
final class PlayMedia: NSObject, INPlayMediaIntentHandling {
    @MainActor static let shared = PlayMedia()

    nonisolated func resolveMediaItems(for intent: INPlayMediaIntent) async -> [INPlayMediaMediaItemResolutionResult] {
        if let known = intent.mediaItems, !known.isEmpty { return INPlayMediaMediaItemResolutionResult.successes(with: known) }
        let asked = intent.mediaSearch.map(Asked.init) ?? Asked()
        guard let found = await Self.find(asked) else { return [.unsupported(forReason: .loginRequired)] }
        return found.isEmpty ? [.unsupported()] : INPlayMediaMediaItemResolutionResult.successes(with: found)
    }

    nonisolated func handle(intent: INPlayMediaIntent) async -> INPlayMediaIntentResponse {
        guard let id = intent.mediaItems?.first?.identifier else { return INPlayMediaIntentResponse(code: .failureUnknownMediaType, userActivity: nil) }
        let shuffled = intent.playShuffled ?? false, later = intent.playbackQueueLocation, again = intent.playbackRepeatMode
        let worked = await Self.play(id, shuffled: shuffled, later: later, again: again)
        return INPlayMediaIntentResponse(code: worked ? .success : .failure, userActivity: nil)
    }

    /// What was said, taken apart by Siri.
    private struct Asked: Sendable {
        var name: String?, artist: String?, album: String?, genre: String?, type = INMediaItemType.unknown, isMine = false
        init() {}
        init(_ search: INMediaSearch) { name = search.mediaName; artist = search.artistName; album = search.albumName; genre = search.genreNames?.first; type = search.mediaType; isMine = search.reference == .my || search.reference == .currentlyPlaying }
    }

    @MainActor private static func item(_ item: Item) -> INMediaItem? {
        MusicThing(item).map { INMediaItem(identifier: $0.id, title: item.title, type: item.kind == .album ? .album : item.kind == .artist ? .artist : item.kind == .playlist ? .playlist : .song, artwork: nil, artist: item.artistName.isEmpty ? nil : item.artistName) }
    }

    /// Nil: not signed in.
    @MainActor private static func find(_ asked: Asked) async -> [INMediaItem]? {
        guard await Headless.ready() else { return nil }
        let kinds: Set<Item.Kind> = switch asked.type {
        case .song: [.track]
        case .album: [.album]
        case .artist: [.artist]
        case .playlist: [.playlist, .collection]
        default: [.track, .album, .artist, .playlist, .collection]
        }
        let words = [asked.name, asked.album, asked.artist].compactMap { $0 }
        if words.isEmpty {
            if let genre = asked.genre, let tagged = LibraryStore.shared.albums?.filter({ $0.genre?.localizedCaseInsensitiveContains(genre) == true }).randomElement() { return [item(tagged)].compactMap { $0 } }
            // "Play viebTune", "play my music": everything, in any order.
            return [INMediaItem(identifier: "library", title: say("Library"), type: .music, artwork: nil)]
        }
        // Only an artist was named: then it's about them, not about a song that's called the same.
        if asked.name == nil, asked.album == nil, let artist = asked.artist { return await Catalog.search(artist, kinds: [.artist], limit: 3).compactMap(item) }
        if asked.name == nil, asked.album != nil { return await Catalog.search(words.joined(separator: " "), kinds: [.album], limit: 3).compactMap(item) }
        var found = await Catalog.search(words.joined(separator: " "), kinds: kinds, limit: 5)
        // The kind Siri heard isn't always right.
        if found.isEmpty { found = await Catalog.search(words.joined(separator: " "), limit: 5) }
        return found.compactMap(item)
    }

    @MainActor private static func play(_ id: String, shuffled: Bool, later: INPlaybackQueueLocation, again: INPlaybackRepeatMode) async -> Bool {
        do {
            if id == "library" { _ = try await ShuffleLibraryIntent().perform(); return true }
            guard await Headless.ready(), let item = await Catalog.item(id) else { return false }
            let player = Player.shared
            if later == .next || later == .later, player.track != nil {
                let tracks = item.kind == .track ? [item] : try await LibraryStore.shared.tracks(for: item)
                if later == .next { player.playNext(tracks) } else { player.addToQueue(tracks) }
                return true
            }
            try await player.start(item, shuffled: shuffled)
            if again == .all || again == .one { player.setRepeat(again == .one ? .one : .all) }
            return true
        } catch { return false }
    }
}
