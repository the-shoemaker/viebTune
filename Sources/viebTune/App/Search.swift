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
        var wordsOf: [String: [String]] = [:]
        func wordsIn(_ text: String) -> [String] {
            if let done = wordsOf[text] { return done }
            let made = Self.words(text)
            wordsOf[text] = made
            return made
        }
        func parts(_ text: String) -> [Int32] {
            if let done = split[text] { return done }
            let names = wordsIn(text)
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
                                 whole: wordsIn(item.title).joined(separator: " "), bonus: bonus))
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
        // Plain letters, digits and signs: the same, in a fraction of the time. Most names are.
        if let fast = asciiWords(text) { return fast }
        return foldedWords(text)
    }

    /// `words` for text of plain ASCII, without the round trip through Foundation. Nil for anything else.
    private static func asciiWords(_ text: String) -> [String]? {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(text.utf8.count + 8)
        for b in text.utf8 {
            switch b {
            case 0x80...: return nil
            case UInt8(ascii: "A")...UInt8(ascii: "Z"): bytes.append(b + 32)
            case UInt8(ascii: "&"): bytes.append(contentsOf: Array(" and ".utf8))
            case UInt8(ascii: "$"): bytes.append(UInt8(ascii: "s"))
            case UInt8(ascii: "'"), UInt8(ascii: "."), UInt8(ascii: "`"): break
            default: bytes.append(b)
            }
        }
        var parts: [String] = [], start = -1
        for (i, b) in bytes.enumerated() {
            let kept = (b >= UInt8(ascii: "a") && b <= UInt8(ascii: "z")) || (b >= UInt8(ascii: "0") && b <= UInt8(ascii: "9"))
            if kept { if start < 0 { start = i } } else if start >= 0 { parts.append(String(decoding: bytes[start..<i], as: UTF8.self)); start = -1 }
        }
        if start >= 0 { parts.append(String(decoding: bytes[start...], as: UTF8.self)) }
        guard parts.isEmpty else { return parts }
        // Only signs: kept as they are, as the slow way does. Leaves the odd cases (control characters) to it.
        guard bytes.allSatisfy({ $0 >= 0x20 && $0 < 0x7F }) else { return nil }
        let rest = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? [] : [rest]
    }

    static func foldedWords(_ text: String) -> [String] {
        var t = text.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil).replacingOccurrences(of: "&", with: " and ").replacingOccurrences(of: "$", with: "s")
        t.removeAll { "'’‘`´.".contains($0) }
        let parts = t.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        // A name of nothing but signs ("÷", "★") stays as it is.
        return parts.isEmpty ? [t.trimmingCharacters(in: .whitespaces)].filter { !$0.isEmpty } : parts
    }

    static func soundForTiming(_ word: String) -> String { sound(word) }

    private static let soundRules: [(String, String)] = [("ph", "f"), ("sch", "s"), ("sh", "s"), ("ck", "k"), ("qu", "kw"), ("wh", "w"), ("x", "ks"), ("c", "k"), ("z", "s"), ("y", "i"), ("v", "f"), ("ee", "i"), ("ea", "i"), ("oo", "u"), ("ou", "u")]
    private static let soundRuleBytes: [([UInt8], [UInt8])] = soundRules.map { (Array($0.0.utf8), Array($0.1.utf8)) }

    /// Roughly how it sounds: "fisics" and "physics", "kween" and "queen".
    private static func sound(_ word: String) -> String {
        guard word.utf8.allSatisfy({ $0 < 0x80 }) else { return foldedSound(word) }
        // The same rules on plain bytes, one after the other, each from left to right as replacingOccurrences does.
        var t = Array(word.utf8)
        for (a, b) in soundRuleBytes where t.count >= a.count {
            var out: [UInt8] = [], i = 0
            out.reserveCapacity(t.count + 4)
            while i < t.count {
                if i + a.count <= t.count, t[i] == a[0], a.count == 1 || t[i + 1] == a[1], a.count < 3 || t[i + 2] == a[2] { out += b; i += a.count } else { out.append(t[i]); i += 1 }
            }
            t = out
        }
        var out: [UInt8] = []
        for c in t where c != out.last && !(c == UInt8(ascii: "h") && !out.isEmpty) { out.append(c) }
        if out.count > 3, out.last == UInt8(ascii: "e") { out.removeLast() }
        return String(decoding: out, as: UTF8.self)
    }

    static func foldedSound(_ word: String) -> String {
        var t = word
        for (a, b) in soundRules { t = t.replacingOccurrences(of: a, with: b) }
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
        let now = Self.listsNow
        if let covers, covers.items == now { return covers.index }
        let made = NameIndex(now.flatMap { $0 })
        covers = (now, made)
        return made
    }

    private static var listsNow: [[Item]] {
        let store = LibraryStore.shared
        return [store.artists, store.albums, store.playlists, store.collections].map { $0 ?? [] }
    }

    @ObservationIgnored private var warming: Task<Void, Never>?
    /// Builds what `lists()` needs in the background whenever the library changes, so the first search doesn't wait for it.
    func warmLists() {
        let now = Self.listsNow
        guard now.contains(where: { !$0.isEmpty }), covers?.items != now else { return }
        warming?.cancel()
        warming = Task {
            let made = await Task.detached(priority: .utility) { NameIndex(now.flatMap { $0 }) }.value
            // Still the same lists, and nobody built it in the meantime.
            guard !Task.isCancelled, Self.listsNow == now, covers?.items != now else { return }
            covers = (now, made)
        }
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

    /// For the development checks: how long a kept file takes to come back, step by step, and in other formats.
    nonisolated static func timeLoading(_ url: URL) -> String {
        func ms(_ start: ContinuousClock.Instant) -> String { let d = ContinuousClock.now - start; return String(format: "%6.0f ms", Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15) }
        var out: [String] = []
        var t = ContinuousClock.now
        guard let data = try? Data(contentsOf: url) else { return "no file" }
        out.append("read \(data.count / 1024) KB      \(ms(t))")
        t = .now
        guard let kept = try? JSONDecoder().decode(Kept.self, from: data) else { return "can't decode" }
        out.append("JSON decode \(kept.songs.count) songs \(ms(t))")
        t = .now
        let index = NameIndex(kept.songs)
        out.append("search index         \(ms(t))  (\(index.count))")
        // The quick ways have to give exactly what the slow ones do.
        var texts = Set<String>()
        for song in kept.songs { texts.insert(song.title); texts.insert(song.artistName); texts.insert(song.albumName) }
        var words = Set<String>(), differ: [String] = []
        for text in texts {
            let quick = NameIndex.words(text), slow = NameIndex.foldedWords(text)
            if quick != slow, differ.count < 5 { differ.append("words “\(text)”: \(quick) vs \(slow)") }
            words.formUnion(slow)
        }
        var soundsDiffer = 0
        for w in words where NameIndex.soundForTiming(w) != NameIndex.foldedSound(w) { soundsDiffer += 1; if differ.count < 8 { differ.append("sound “\(w)”: \(NameIndex.soundForTiming(w)) vs \(NameIndex.foldedSound(w))") } }
        out.append("checked \(texts.count) names and \(words.count) words: \(differ.isEmpty ? "all the same" : "\(differ.count)+ differ, sounds \(soundsDiffer)")")
        out += differ
        return out.joined(separator: "\n")
    }

    private func use(_ new: NameIndex, key: String, at: Date) { index = new; self.key = key; loadedAt = at; revision += 1; SmartLists.shared.refresh(); MissingSongs.shared.look() }
    func clear() { work?.cancel(); work = nil; index = nil; key = ""; loadedAt = nil; covers = nil; try? FileManager.default.removeItem(at: Self.file); revision += 1 }
}
