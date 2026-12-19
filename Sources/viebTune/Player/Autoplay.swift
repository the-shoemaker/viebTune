import Foundation

/// Finds what fits after the queue runs out.
enum Autoplay {
    /// What follows an album.
    enum AfterAlbum: String, CaseIterable, Identifiable {
        case next, previous, similar
        var id: String { rawValue }
        var title: String {
            switch self {
            case .next: "The Artist’s Next Album"
            case .previous: "The Artist’s Previous Album"
            case .similar: "Similar Music"
            }
        }
        static var chosen: AfterAlbum { UserDefaults.standard.string(forKey: "autoplayAfterAlbum").flatMap(AfterAlbum.init) ?? .next }
    }
    /// How similar music is added.
    enum Portion: String, CaseIterable, Identifiable {
        case songs, albums
        var id: String { rawValue }
        var title: String { self == .songs ? "Single Songs" : "Entire Albums" }
        static var chosen: Portion { UserDefaults.standard.string(forKey: "autoplayPortion").flatMap(Portion.init) ?? .songs }
    }

    /// Albums found on several servers have joined ids ("a+b"), songs may know only one of them.
    static func same(_ a: String?, _ b: String?) -> Bool {
        guard let a, let b else { return false }
        return a == b || !Set(a.split(separator: "+")).isDisjoint(with: b.split(separator: "+"))
    }

    /// The artist's next or previous album that isn't in the queue yet. Goes round once, so every album gets its turn.
    static func album(after seed: Item, queued: [Item], albums: [Item], forward: Bool, client: any MusicClient) async -> [Item] {
        guard let home = albums.first(where: { same($0.ratingKey, seed.parentRatingKey) }), let artist = home.parentRatingKey,
              !["various artists", "various"].contains(home.artistName.lowercased()) else { return [] }
        let order = albums.filter { same($0.parentRatingKey, artist) }.sorted {
            let a = $0.released ?? "\($0.year ?? 0)", b = $1.released ?? "\($1.year ?? 0)"
            return a == b ? $0.sortKey.localizedStandardCompare($1.sortKey) == .orderedAscending : a < b
        }
        guard let at = order.firstIndex(where: { $0.ratingKey == home.ratingKey }) else { return [] }
        let round = Array(order[(at + 1)...] + order[..<at])
        let done = Set(queued.compactMap(\.parentRatingKey))
        for album in forward ? round : round.reversed() where !done.contains(where: { same($0, album.ratingKey) }) {
            let tracks = ((try? await client.tracks(ofAlbum: album.ratingKey)) ?? []).filter { $0.part != nil }
            if !tracks.isEmpty { return tracks }
        }
        return []
    }

    /// The server's own idea of what sounds alike, if it has one; otherwise the same genre and era from the library.
    static func similar(to seed: Item, excluding heard: Set<String>, portion: Portion, client: any MusicClient, albums: [Item]) async -> [Item] {
        func pick(_ found: [Item], perArtist: Int) -> [Item] {
            var used: [String: Int] = [:], titles = Set<String>()
            return found.filter { track in
                guard track.part != nil, !heard.contains(track.ratingKey), track.ratingKey != seed.ratingKey else { return false }
                // The same song from a compilation isn't a new song.
                guard titles.insert("\(track.artistName)|\(track.title)".lowercased()).inserted else { return false }
                let artist = track.grandparentRatingKey ?? track.artistName
                used[artist, default: 0] += 1
                return used[artist]! <= perArtist
            }
        }
        /// Skips albums of which something was heard already.
        func whole(_ ids: [String]) async -> [Item] {
            for id in ids.prefix(8) {
                let tracks = ((try? await client.tracks(ofAlbum: id)) ?? []).filter { $0.part != nil }
                if tracks.count > 2, !tracks.contains(where: { heard.contains($0.ratingKey) }) { return tracks }
            }
            return []
        }

        if let near = try? await client.nearest(seed.ratingKey) {
            let songs = pick(near, perArtist: 2)
            if portion == .albums {
                var ids: [String] = []
                for song in songs where !same(song.grandparentRatingKey, seed.grandparentRatingKey) {
                    if let id = song.parentRatingKey, !ids.contains(id) { ids.append(id) }
                }
                let album = await whole(ids)
                if !album.isEmpty { return album }
            } else if songs.count >= 4 { return Array(songs.prefix(12)) }
        }

        let home = albums.first { same($0.ratingKey, seed.parentRatingKey) }
        let others = albums.filter { $0.ratingKey != home?.ratingKey }
        let genre = home?.genre
        var candidates = others.filter { genre != nil && $0.genre == genre }
        if let year = home?.year {
            let close = candidates.filter { abs(($0.year ?? 0) - year) <= 12 }
            if close.count >= 10 { candidates = close }
        }
        if portion == .albums {
            let new = candidates.filter { !same($0.parentRatingKey, home?.parentRatingKey) }.shuffled().prefix(6) + others.shuffled().prefix(6)
            return await whole(new.map(\.ratingKey))
        }
        let sameArtist = others.filter { $0.parentRatingKey != nil && $0.parentRatingKey == home?.parentRatingKey }.shuffled().prefix(2)
        if candidates.count < 6 { candidates += others.shuffled().prefix(12) }
        let chosen = Array(sameArtist) + candidates.shuffled().prefix(12)
        let songs = await withTaskGroup(of: Item?.self) { group in
            for album in chosen {
                group.addTask {
                    let tracks = (try? await client.tracks(ofAlbum: album.ratingKey)) ?? []
                    return tracks.filter { $0.part != nil && !heard.contains($0.ratingKey) }.randomElement()
                }
            }
            return await group.reduce(into: [Item]()) { all, song in if let song { all.append(song) } }
        }
        return Array(pick(songs.shuffled(), perArtist: 2).prefix(12))
    }
}
