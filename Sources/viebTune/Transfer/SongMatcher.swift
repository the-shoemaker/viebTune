import Foundation

/// Finds the same music in another library, where everything has other ids and names are written a little differently.
struct SongMatcher: Sendable {
    private struct Entry: Sendable { let item: Item, title: String, artists: Set<String>, album: String }
    private var byTitle: [String: [Entry]] = [:]
    /// By the last three parts of the file's path.
    private var byPath: [String: Item] = [:]

    init(_ songs: [Item], paths: [String: String] = [:]) {
        for song in songs {
            let entry = Entry(item: song, title: MergedClient.normal(song.title), artists: Self.artists(song.artistName).union(Self.artists(song.grandparentTitle ?? "")), album: Self.bare(song.albumName))
            byTitle[Self.bare(song.title), default: []].append(entry)
        }
        guard !paths.isEmpty else { return }
        for song in songs { for part in Downloads.parts(song.ratingKey) { if let path = paths[part] { byPath[Self.end(path)] = song } } }
    }

    private static func end(_ path: String) -> String {
        (path.removingPercentEncoding ?? path).replacingOccurrences(of: "\\", with: "/").precomposedStringWithCanonicalMapping.lowercased().split(separator: "/").suffix(3).joined(separator: "/")
    }

    private static let extras = ["feat", "ft", "featuring", "with", "remaster", "remastered", "explicit", "bonus", "deluxe", "expanded", "anniversary", "album version", "original version", "single version", "edition"]
    /// These make it another song.
    private static let others = ["live", "remix", "mix", "acoustic", "demo", "instrumental", "karaoke", "unplugged", "cover", "reprise", "edit"]
    /// Without what one shop adds to a title and another doesn't: "(feat. Somebody)", " - 2011 Remaster".
    static func bare(_ text: String) -> String {
        guard text.contains(where: { "([-".contains($0) }) || text.localizedCaseInsensitiveContains(" f") else { return MergedClient.normal(text) }
        func isExtra(_ part: some StringProtocol) -> Bool {
            let words = " " + MergedClient.normal(String(part)) + " "
            return extras.contains { words.contains(" \($0) ") } && !others.contains { words.contains(" \($0) ") }
        }
        var left = text
        for (open, close) in [("(", ")"), ("[", "]")] {
            var from = left.startIndex
            while let a = left.range(of: open, range: from..<left.endIndex) {
                guard let b = left.range(of: close, range: a.upperBound..<left.endIndex) else { break }
                if isExtra(left[a.upperBound..<b.lowerBound]) {
                    let at = left.distance(from: left.startIndex, to: a.lowerBound)
                    left.removeSubrange(a.lowerBound..<b.upperBound)
                    from = left.index(left.startIndex, offsetBy: at)
                } else { from = b.upperBound }
            }
        }
        if let cut = left.range(of: " - ", options: .backwards), isExtra(left[cut.upperBound...]) { left.removeSubrange(cut.lowerBound...) }
        for word in [" feat. ", " feat ", " ft. ", " featuring "] { if let cut = left.range(of: word, options: .caseInsensitive) { left.removeSubrange(cut.lowerBound...) } }
        let short = MergedClient.normal(left)
        return left.allSatisfy { !$0.isLetter && !$0.isNumber } ? MergedClient.normal(text) : short
    }

    /// Everyone named, and all of them together as it's written.
    static func artists(_ text: String) -> Set<String> {
        guard !text.isEmpty else { return [] }
        var parts = [text]
        for mark in [", ", ";", " / ", "/", " & ", " feat. ", " feat ", " ft. ", " featuring ", " x ", " and ", " with ", " vs. ", " vs ", " + "] {
            parts = parts.flatMap { one -> [String] in
                guard one.range(of: mark, options: .caseInsensitive) != nil else { return [one] }
                return one.replacingOccurrences(of: mark, with: "\u{1}", options: .caseInsensitive).split(separator: "\u{1}").map(String.init)
            }
        }
        return Set((parts + [text]).map(MergedClient.normal).filter { !$0.isEmpty && !["various artists", "various", "unknown artist"].contains($0) })
    }

    func find(_ song: LibraryFile.Song) -> Item? {
        let title = MergedClient.normal(song.title), makers = Self.artists(song.artist).union(Self.artists(song.albumArtist ?? "")), album = Self.bare(song.album ?? "")
        var best: (score: Double, item: Item)?
        for one in byTitle[Self.bare(song.title)] ?? [] {
            let sameArtist = !one.artists.isDisjoint(with: makers), sameAlbum = !album.isEmpty && one.album == album
            let off: Double? = song.seconds.flatMap { one.item.seconds > 0 ? abs($0 - one.item.seconds) : nil }
            // Compilations name their artists in many ways: there, the album and the length have to do.
            guard sameArtist || (sameAlbum && (off ?? 0) <= 4) || (makers.isEmpty && (off ?? 99) <= 4) else { continue }
            // As long as another one: that's another recording.
            if let off, off > 12, !sameAlbum { continue }
            var score = 0.0
            if sameArtist { score += 4 }
            if sameAlbum { score += 5 }
            if one.title == title { score += 2 }
            if let off { score += off <= 2 ? 3 : off <= 5 ? 2 : off <= 12 ? 0 : -4 }
            if let track = song.track, track == one.item.index { score += 1 }
            if let disc = song.disc, disc == one.item.discNumber ?? 1 { score += 0.5 }
            if score > best?.score ?? 0 { best = (score, one.item) }
        }
        return best?.item ?? song.file.flatMap { byPath.isEmpty ? nil : byPath[Self.end($0)] }
    }

    /// Albums and artists by their names.
    static func albums(_ all: [Item]) -> (LibraryFile.Album) -> Item? {
        var exact: [String: Item] = [:], loose: [String: [(Set<String>, Item)]] = [:]
        for album in all {
            exact[MergedClient.normal(album.title) + "|" + MergedClient.normal(album.artistName)] = album
            loose[bare(album.title), default: []].append((artists(album.artistName), album))
        }
        return { wanted in
            if let found = exact[MergedClient.normal(wanted.title) + "|" + MergedClient.normal(wanted.artist)] { return found }
            let makers = artists(wanted.artist)
            return loose[bare(wanted.title)]?.first { makers.isEmpty ? $0.0.isEmpty : !$0.0.isDisjoint(with: makers) }?.1
        }
    }
}
