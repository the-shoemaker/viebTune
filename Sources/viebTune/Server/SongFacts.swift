import Foundation

/// What the servers know about one song beyond what's in the lists: its files, where they come from and what it belongs to.
struct SongFacts: Sendable {
    struct File: Identifiable, Hashable, Sendable {
        var id: String
        /// The server it's on. Empty as long as there's only one.
        var server = ""
        var container: String?, codec: String?
        var bitrate: Int?, sampleRate: Int?, bits: Int?, channels: Int?
        var size: Int64?
        var path: String?
        /// In LUFS, if the server has listened to it.
        var loudness: Double?
        /// The one this app plays.
        var isPlayed = false

        static func isLossless(_ codec: String) -> Bool {
            let codec = codec.lowercased()
            return codec.hasPrefix("pcm") || codec.hasPrefix("dsd") || ["flac", "alac", "wav", "aiff", "aif", "ape", "wavpack", "wv", "tta", "dsf", "dff"].contains(codec)
        }
    }
    /// As the server has it now, with the latest number of plays.
    var song: Item?
    var files: [File] = []
    var genres: [String] = [], moods: [String] = [], styles: [String] = []
    var label: String?
    var released: String?
}

extension PlexRecord {
    fileprivate func tags(_ k: String) -> [String] { records(k).compactMap { $0.string("tag") } }
}

extension PlexClient {
    private func album(of track: Item) async -> PlexRecord? { if let id = track.parentRatingKey { try? await record(of: id) } else { nil } }

    func facts(_ track: Item) async throws -> SongFacts {
        async let about = record(of: track.ratingKey)
        // The label, the exact day and mostly the genres too are with the album.
        async let whole = album(of: track)
        guard let song = try await about else { throw PlexError.badResponse }
        let album = await whole
        var facts = SongFacts(song: song.item)
        for media in song.records("Media") {
            for part in media.records("Part") {
                guard let key = part.string("key") else { continue }
                let sound = part.records("Stream").first { $0.int("streamType") == 2 }
                facts.files.append(.init(id: serverID + key, container: part.string("container") ?? media.string("container"), codec: sound?.string("codec") ?? media.string("audioCodec"),
                                         bitrate: sound?.int("bitrate") ?? media.int("bitrate"), sampleRate: sound?.int("samplingRate"), bits: sound?.int("bitDepth"),
                                         channels: sound?.int("channels") ?? media.int("audioChannels"), size: part.number("size").map { Int64($0) }, path: part.string("file"),
                                         loudness: sound?.number("loudness"), isPlayed: key == track.part?.key))
            }
        }
        func both(_ k: String) -> [String] { let own = song.tags(k); return own.isEmpty ? album?.tags(k) ?? [] : own }
        facts.genres = both("Genre"); facts.moods = both("Mood"); facts.styles = both("Style")
        facts.label = album?.string("studio")
        facts.released = song.string("originallyAvailableAt") ?? album?.string("originallyAvailableAt")
        return facts
    }
}

extension JellyfinClient {
    private func album(of track: Item) async -> PlexRecord? { if let id = track.parentRatingKey { try? await record(of: id) } else { nil } }

    func facts(_ track: Item) async throws -> SongFacts {
        async let about = record(of: track.ratingKey)
        async let whole = album(of: track)
        guard let song = try await about else { throw PlexError.badResponse }
        let album = await whole
        var facts = SongFacts(song: Self.item(song))
        for media in song.records("MediaSources") {
            let sound = media.records("MediaStreams").first { $0.string("Type") == "Audio" }, id = media.string("Id") ?? track.ratingKey
            facts.files.append(.init(id: serverID + id, container: media.string("Container")?.components(separatedBy: ",").first, codec: sound?.string("Codec"),
                                     bitrate: (sound?.int("BitRate") ?? media.int("Bitrate")).map { $0 / 1000 }, sampleRate: sound?.int("SampleRate"), bits: sound?.int("BitDepth"),
                                     channels: sound?.int("Channels"), size: media.number("Size").map { Int64($0) }, path: media.string("Path"), isPlayed: id == track.part?.key))
        }
        let own = song.strings("Genres")
        facts.genres = own.isEmpty ? album?.strings("Genres") ?? [] : own
        facts.label = (album?.records("Studios").first ?? song.records("Studios").first)?.string("Name")
        facts.released = (song.string("PremiereDate") ?? album?.string("PremiereDate")).map { String($0.prefix(10)) }
        return facts
    }
}
