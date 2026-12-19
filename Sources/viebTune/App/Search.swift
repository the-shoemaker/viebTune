import Foundation

/// Finds things by name, also when they're spelled wrong, best match first.
///
/// All words of all names are kept once. A search first compares its words with those, which is quick even for
/// a big library, and then only adds up the results.
struct NameIndex: Sendable {
    private struct Entry: Sendable { let item: Item; let title: [Int32], artist: [Int32], album: [Int32]; let whole: String; let bonus: Float }
    private struct Word: Sendable { let letters: [Unicode.Scalar]; let sound: String }
    private var entries: [Entry] = []
    private var words: [Word] = []
    var count: Int { entries.count }
    var items: [Item] { entries.map(\.item) }

    init(_ items: [Item]) {
        var known: [String: Int32] = [:]
        var split: [String: [Int32]] = [:]
        func number(_ word: String) -> Int32 {
            if let n = known[word] { return n }
            let n = Int32(words.count)
            known[word] = n
            words.append(Word(letters: Array(word.unicodeScalars), sound: Self.sound(word)))
            return n
        }
        func parts(_ text: String) -> [Int32] {
            if let done = split[text] { return done }
            let names = Self.words(text)
            var all = names.map(number)
            // "AC/DC" is also found as "acdc", "Day Light" as "daylight".
            if names.count > 1, names.count < 5 { all += zip(names, names.dropFirst()).map { number($0 + $1) } }
            split[text] = all
            return all
        }
        entries.reserveCapacity(items.count)
        for item in items {
            let isSong = item.kind == .track
            var bonus: Float = switch item.kind { case .artist: 0.12; case .album: 0.05; case .playlist, .collection: 0.04; default: 0 }
            bonus += min(0.05 * log10(1 + Float(item.plays ?? 0)), 0.12) + (item.stars >= 4 ? 0.03 : 0)
            entries.append(Entry(item: item, title: parts(item.title), artist: item.artistName.isEmpty ? [] : parts(item.artistName), album: isSong ? parts(item.albumName) : [],
                                 whole: Self.words(item.title).joined(separator: " "), bonus: bonus))
        }
    }

    /// The best first. What fits much worse than that is left out.
    func find(_ text: String, limit: Int = 400) -> [Item] { matches(text, limit: limit).map(\.item) }

    func matches(_ text: String, limit: Int = 400) -> [(item: Item, score: Float)] {
        var asked = Self.words(text)
        guard !asked.isEmpty else { return [] }
        // Little words only count when there's nothing else.
        let small: Set<String> = ["the", "a", "an", "and", "of", "der", "die", "das", "und", "le", "la", "les"]
        let weights = asked.map { asked.count > 1 && small.contains($0) ? Float(0.15) : 1 }
        let whole = asked.joined(separator: " "), joined = asked.joined()
        let open = !(text.last?.isWhitespace ?? true)
        if asked.count > 8 { asked = Array(asked.prefix(8)) }
        let tables = asked.enumerated().map { table($1, open: open && $0 == asked.count - 1) }
        // Two words that are really one.
        let pairs = asked.count > 1 ? zip(asked, asked.dropFirst()).enumerated().map { i, two in table(two.0 + two.1, open: open && i == asked.count - 2) } : []
        let total = zip(asked.indices, weights).map(\.1).reduce(0, +)

        var found: [(Item, Float)] = []
        for entry in entries {
            func best(_ table: [Float]) -> Float {
                var top: Float = 0
                for w in entry.title { top = max(top, table[Int(w)]) }
                for w in entry.artist { top = max(top, table[Int(w)] * 0.9) }
                for w in entry.album { top = max(top, table[Int(w)] * 0.6) }
                return top
            }
            var single = tables.map(best)
            for (i, pair) in pairs.enumerated() { let both = best(pair) * 0.95; if both > 0.5 { single[i] = max(single[i], both); single[i + 1] = max(single[i + 1], both) } }
            var sum: Float = 0, missing: Float = 0
            for (i, x) in single.enumerated() { sum += x * weights[i]; if x < 0.3 { missing += weights[i] } }
            // Every word has to be there; of four or more, one may be wrong altogether.
            guard missing < 0.5 || (asked.count >= 4 && missing <= 1) else { continue }
            var score = sum / total - missing * 0.15
            if entry.whole == whole || entry.whole.replacingOccurrences(of: " ", with: "") == joined { score += 0.5 }
            else if entry.whole.hasPrefix(whole) { score += 0.22 * Float(whole.count) / Float(entry.whole.count) + 0.08 }
            found.append((entry.item, score + entry.bonus))
        }
        guard let top = found.map(\.1).max(), top > 0.4 else { return [] }
        return found.filter { $0.1 > max(0.42, top * 0.55) }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.sortKey.localizedStandardCompare($1.0.sortKey) == .orderedAscending }
            .prefix(limit).map { ($0.0, $0.1) }
    }

    /// How well each known word fits the one that was typed, 0…1. `open`: it may not be finished yet.
    private func table(_ word: String, open: Bool) -> [Float] {
        let q = Array(word.unicodeScalars), sound = Self.sound(word), n = q.count
        let allowed = n < 3 ? 0 : n < 5 ? 1 : n < 9 ? 2 : 3
        var rows = [[Int]](repeating: .init(repeating: 0, count: 48), count: 3)
        return words.map { known in
            let w = known.letters, m = w.count
            if q == w { return 1 }
            if m > n, w.starts(with: q) { return n > 1 || open ? 0.72 + 0.22 * Float(n) / Float(m) : 0 }
            guard n > 2, m < 47 else { return 0 }
            if n > 3, known.sound == sound { return 0.82 }
            var best: Float = 0
            if m > n, w.indices.dropLast(n - 1).contains(where: { w[$0] == q[0] && w[$0..<($0 + n)].elementsEqual(q) }) { best = 0.5 }
            guard m >= n - allowed, open || m <= n + allowed else { return best }
            // Letters missing, too many, wrong or swapped. `rows` are the last three lines of the usual table.
            for j in 0...m { rows[0][j] = j }
            var now = 0
            for i in 1...n {
                let last = now, before = (now + 2) % 3
                now = (now + 1) % 3
                rows[now][0] = i
                var least = i
                for j in 1...max(m, 1) where j <= m {
                    var cost = min(rows[last][j] + 1, rows[now][j - 1] + 1, rows[last][j - 1] + (q[i - 1] == w[j - 1] ? 0 : 1))
                    if i > 1, j > 1, q[i - 1] == w[j - 2], q[i - 2] == w[j - 1] { cost = min(cost, rows[before][j - 2] + 1) }
                    rows[now][j] = cost
                    least = min(least, cost)
                }
                if least > allowed { return best }
            }
            let distance = rows[now][m]
            if distance <= allowed, abs(m - n) <= allowed {
                // A wrong first letter is rarer than a wrong one later on.
                best = max(best, 0.9 * (1 - Float(distance) / Float(max(m, n))) - (q[0] == w[0] ? 0 : 0.08))
            }
            if open, m > n, n > 3 {
                let begun = rows[now][(n - 1)...min(n + 1, m)].min()!
                if begun < allowed || begun == 1 { best = max(best, 0.74 * (1 - Float(begun) / Float(n))) }
            }
            return best >= 0.4 ? best : 0
        }
    }

    static func words(_ text: String) -> [String] {
        var t = text.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil).replacingOccurrences(of: "&", with: " and ").replacingOccurrences(of: "$", with: "s")
        t.removeAll { "'’‘`´.".contains($0) }
        let parts = t.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        // A name of nothing but signs ("÷", "★") stays as it is.
        return parts.isEmpty ? [t.trimmingCharacters(in: .whitespaces)].filter { !$0.isEmpty } : parts
    }

    /// Roughly how it sounds: "fisics" and "physics", "kween" and "queen".
    private static func sound(_ word: String) -> String {
        var t = word
        for (a, b) in [("ph", "f"), ("sch", "s"), ("sh", "s"), ("ck", "k"), ("qu", "kw"), ("wh", "w"), ("x", "ks"), ("c", "k"), ("z", "s"), ("y", "i"), ("v", "f"), ("ee", "i"), ("ea", "i"), ("oo", "u"), ("ou", "u")] { t = t.replacingOccurrences(of: a, with: b) }
        var out = ""
        for c in t where c != out.last && !(c == "h" && !out.isEmpty) { out.append(c) }
        if out.count > 3, out.last == "e" { out.removeLast() }
        return out
    }
}

/// Every song of the library, so searching is instant and forgives typos. Loaded once a day in the background.
@MainActor @Observable
final class SongIndex {
    static let shared = SongIndex()
    /// Counts up when there's more to search in.
    private(set) var revision = 0
    @ObservationIgnored private(set) var index: NameIndex? { didSet { songs = index?.items } }
    /// All of them, for shelves.
    @ObservationIgnored private(set) var songs: [Item]?
    @ObservationIgnored private var covers: (items: [[Item]], index: NameIndex)?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var key = ""
    @ObservationIgnored private var loadedAt: Date?

    private static let file = AnswerCache.directory.appendingPathComponent("songs.index")
    private struct Kept: Codable { var key: String; var at: Date; var songs: [Item] }

    /// Artists, albums, playlists and collections.
    func lists() -> NameIndex {
        let store = LibraryStore.shared
        let now = [store.artists, store.albums, store.playlists, store.collections].map { $0 ?? [] }
        if let covers, covers.items == now { return covers.index }
        let made = NameIndex(now.flatMap { $0 })
        covers = (now, made)
        return made
    }

    /// `key` stands for the libraries that are on, and what's new in them.
    func prepare(_ client: any MusicClient, library: String, key: String) {
        guard work == nil, key != self.key || loadedAt.map({ Date().timeIntervalSince($0) > 86_400 }) ?? true else { return }
        work = Task(priority: .utility) {
            defer { work = nil }
            let file = Self.file
            if index == nil, let kept = await Task.detached(priority: .utility, operation: { (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Kept.self, from: $0) } }).value,
               kept.key.split(separator: "|").first == key.split(separator: "|").first {
                use(await Task.detached(priority: .utility) { NameIndex(kept.songs) }.value, key: kept.key, at: kept.at)
                if kept.key == key, Date().timeIntervalSince(kept.at) < 86_400 { return }
            } else if index != nil, self.key.split(separator: "|").first != key.split(separator: "|").first { index = nil; revision += 1 }
            // The pages you open come first, and a mobile plan isn't for this.
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, !Connection.shared.isMobile, let songs = try? await client.songs(library), !songs.isEmpty else { return }
            let made = await Task.detached(priority: .utility) {
                if let data = try? JSONEncoder().encode(Kept(key: key, at: Date(), songs: songs)) { try? data.write(to: file, options: .atomic) }
                return NameIndex(songs)
            }.value
            use(made, key: key, at: Date())
        }
    }

    private func use(_ new: NameIndex, key: String, at: Date) { index = new; self.key = key; loadedAt = at; revision += 1 }
    func clear() { work?.cancel(); work = nil; index = nil; key = ""; loadedAt = nil; covers = nil; try? FileManager.default.removeItem(at: Self.file); revision += 1 }
}
