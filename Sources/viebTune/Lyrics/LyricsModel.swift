import Foundation

/// One timed word (or syllable). `text` keeps its trailing whitespace so a
/// line can be rebuilt exactly by concatenating its words.
struct LyricWord: Equatable, Codable {
    var text: String
    var start: Double
    var end: Double
}

/// Which side a vocal line belongs to. Duets alternate between `.primary`
/// (leading) and `.secondary` (trailing); `.together` is for lines sung by both.
enum LyricVoice: String, Codable {
    case primary, secondary, together
}

struct LyricLine: Identifiable, Equatable, Codable {
    var id: Int
    var start: Double
    var end: Double
    var text: String
    var words: [LyricWord] = []
    var voice: LyricVoice = .primary
    /// Background vocals ("(ooh, yeah)") rendered smaller under the main line.
    var background: String? = nil
    var backgroundWords: [LyricWord] = []

    var hasWords: Bool { !words.isEmpty }
}

struct Lyrics: Equatable, Codable {
    enum Source: String, Codable { case lrclib, local, cache }

    var lines: [LyricLine]
    /// Unsynced text (used when `lines` is empty).
    var plain: String?
    var instrumental: Bool = false
    var source: Source = .lrclib
    var sourceName: String = "LRCLIB"

    var isSynced: Bool { !lines.isEmpty }
    var hasWordTiming: Bool { lines.contains { $0.hasWords } }
    var hasDuet: Bool { lines.contains { $0.voice == .secondary } }
    var isEmpty: Bool { lines.isEmpty && (plain?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) && !instrumental }

    /// Index of the line that is active at `time` (already offset-adjusted), or -1 before the first line.
    func activeIndex(at time: Double) -> Int {
        guard !lines.isEmpty else { return -1 }
        var low = 0, high = lines.count - 1, result = -1
        while low <= high {
            let mid = (low + high) / 2
            if lines[mid].start <= time { result = mid; low = mid + 1 } else { high = mid - 1 }
        }
        return result
    }
}

enum LyricsPostProcess {
    /// Fills end times, splits trailing "(background)" vocals, sorts and re-numbers lines.
    static func finalize(_ input: [LyricLine], gapMarkers: [Double] = [], duration: Double? = nil, splitBackground: Bool = true) -> [LyricLine] {
        var lines = input.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty || !$0.words.isEmpty }
        lines.sort { $0.start < $1.start }
        let markers = gapMarkers.sorted()
        for index in lines.indices {
            let nextStart = index + 1 < lines.count ? lines[index + 1].start : (duration ?? lines[index].start + 6)
            let marker = markers.first { $0 > lines[index].start && $0 < nextStart }
            var end = lines[index].end
            if end <= lines[index].start || end > nextStart + 0.01 {
                let wordEnd = lines[index].words.last?.end ?? 0
                end = marker ?? (wordEnd > lines[index].start ? max(wordEnd, min(nextStart, wordEnd + 1)) : nextStart)
            }
            lines[index].end = max(end, lines[index].start + 0.05)
            // Word ends default to the next word start.
            for w in lines[index].words.indices where lines[index].words[w].end <= lines[index].words[w].start {
                let next = w + 1 < lines[index].words.count ? lines[index].words[w + 1].start : lines[index].end
                lines[index].words[w].end = max(next, lines[index].words[w].start + 0.05)
            }
            if splitBackground, lines[index].background == nil { splitTrailingBackground(&lines[index]) }
            lines[index].id = index
        }
        return lines
    }

    /// "Main words (backing words)" -> main + background, when the parenthesis closes the line.
    private static func splitTrailingBackground(_ line: inout LyricLine) {
        let text = line.text.trimmingCharacters(in: .whitespaces)
        guard text.hasSuffix(")"), let open = text.lastIndex(of: "("), open > text.startIndex else { return }
        let main = text[..<open].trimmingCharacters(in: .whitespaces)
        let bg = text[text.index(after: open)..<text.index(before: text.endIndex)].trimmingCharacters(in: .whitespaces)
        guard !main.isEmpty, !bg.isEmpty, main.count >= 3 else { return }
        line.text = main
        line.background = bg
        guard line.hasWords else { return }
        // Move the words that belong to the parenthesis.
        var mainWords: [LyricWord] = [], bgWords: [LyricWord] = []
        var inBackground = false
        for word in line.words {
            if word.text.contains("(") { inBackground = true }
            if inBackground { bgWords.append(word) } else { mainWords.append(word) }
        }
        guard !mainWords.isEmpty, !bgWords.isEmpty else { return }
        bgWords = bgWords.map { var w = $0; w.text = w.text.replacingOccurrences(of: "(", with: "").replacingOccurrences(of: ")", with: ""); return w }
        if var last = mainWords.last {
            last.text = last.text.trimmingCharacters(in: .whitespaces)
            mainWords[mainWords.count - 1] = last
        }
        line.words = mainWords
        line.backgroundWords = bgWords
    }
}

/// Two voices at once. The sources know only one word after the other: what's sung behind a line is always timed after it, and where both were
/// sung together, one of them is squeezed into what little time was left. Nobody sings that fast, so there they run side by side instead.
enum SungTogether {
    /// Seconds per letter. Below this it can't have been sung one after the other.
    private static let tooFast = 0.07

    private static func letters(_ text: String) -> Double { Double(text.reduce(0) { $0 + ($1.isLetter || $1.isNumber ? 1 : 0) }) }
    private static func pace(_ words: [LyricWord]) -> Double? {
        let count = words.reduce(0) { $0 + letters($1.text) }
        guard count >= 6, let first = words.first, let last = words.last else { return nil }
        return (last.end - first.start) / count
    }

    /// The same words over another stretch of time, each as long as it is wide.
    private static func spread(_ words: [LyricWord], from start: Double, to end: Double) -> [LyricWord] {
        let shares = words.map { max(letters($0.text), 1.5) }, whole = shares.reduce(0, +)
        var at = start
        return zip(words, shares).map { word, share in
            var word = word
            word.start = at; at += (end - start) * share / whole; word.end = at
            return word
        }
    }

    static func untangled(_ lyrics: Lyrics) -> Lyrics {
        guard lyrics.lines.contains(where: { !$0.backgroundWords.isEmpty }) else { return lyrics }
        // How fast this song is sung where there's only one voice.
        let alone = lyrics.lines.filter { $0.backgroundWords.isEmpty }.compactMap { pace($0.words) }.sorted()
        let usual = alone.count > 3 ? alone[alone.count / 2] : 0.085
        var lyrics = lyrics
        for i in lyrics.lines.indices {
            let line = lyrics.lines[i]
            guard let mainEnd = line.words.last?.end, let first = line.backgroundWords.first?.start, let end = line.backgroundWords.last?.end,
                  abs(first - mainEnd) < 0.08, let main = pace(line.words), let behind = pace(line.backgroundWords),
                  behind < tooFast, behind < usual * 0.8 else { continue }
            let count = line.backgroundWords.reduce(0) { $0 + letters($1.text) }
            let start = max(line.start, end - count * min(max(main, usual), usual * 2))
            if start < first { lyrics.lines[i].backgroundWords = spread(line.backgroundWords, from: start, to: end) }
            // The other way round: the line itself had to hurry.
            if main < tooFast, main < usual * 0.8, let begin = line.words.first?.start {
                let own = line.words.reduce(0) { $0 + letters($1.text) }, until = min(max(line.end, end), begin + own * usual)
                if until > mainEnd { lyrics.lines[i].words = spread(line.words, from: begin, to: until) }
            }
        }
        return lyrics
    }
}

/// A displayed row: a lyric line, or an instrumental gap ("• • •").
enum LyricsRow: Identifiable, Equatable {
    case line(LyricLine)
    case gap(id: Int, start: Double, end: Double)

    var id: Int {
        switch self {
        case .line(let line): line.id
        case .gap(let id, _, _): 100_000 + id
        }
    }

    var start: Double {
        switch self {
        case .line(let line): line.start
        case .gap(_, let start, _): start
        }
    }

    static let minimumGap = 6.0

    static func build(_ lyrics: Lyrics?) -> [LyricsRow] {
        guard let lyrics, lyrics.isSynced else { return [] }
        var rows: [LyricsRow] = []
        var gapID = 0
        if let first = lyrics.lines.first, first.start >= minimumGap {
            rows.append(.gap(id: gapID, start: 0, end: first.start)); gapID += 1
        }
        for (index, line) in lyrics.lines.enumerated() {
            rows.append(.line(line))
            if index + 1 < lyrics.lines.count {
                let next = lyrics.lines[index + 1].start
                if next - line.end >= minimumGap {
                    rows.append(.gap(id: gapID, start: line.end, end: next)); gapID += 1
                }
            }
        }
        return rows
    }

    static func activeRow(in rows: [LyricsRow], at time: Double) -> Int {
        var low = 0, high = rows.count - 1, result = -1
        while low <= high {
            let mid = (low + high) / 2
            if rows[mid].start <= time { result = mid; low = mid + 1 } else { high = mid - 1 }
        }
        return result
    }
}

/// Karaoke shows two-line blocks; an instrumental break is a block of its own.
struct KaraokeBlock: Identifiable, Equatable {
    let id: Int
    /// Indices into `rows`.
    let rows: [Int]

    static func build(_ rows: [LyricsRow]) -> [KaraokeBlock] {
        var blocks: [KaraokeBlock] = []
        var pending: [Int] = []
        func flush() { if !pending.isEmpty { blocks.append(KaraokeBlock(id: blocks.count, rows: pending)); pending = [] } }
        for (index, row) in rows.enumerated() {
            if case .gap = row {
                flush()
                blocks.append(KaraokeBlock(id: blocks.count, rows: [index]))
            } else {
                pending.append(index)
                if pending.count == 2 { flush() }
            }
        }
        flush()
        return blocks
    }

    static func index(of row: Int, in blocks: [KaraokeBlock]) -> Int {
        guard row >= 0 else { return 0 }
        return blocks.firstIndex { $0.rows.contains(row) } ?? 0
    }
}

/// One entry of the unsynced reading list: a line, or a stanza break.
enum PlainEntry: Equatable {
    case line(text: String, background: String?, voice: LyricVoice)
    case spacer

    var isLine: Bool { if case .line = self { return true }; return false }

    /// Synced lyrics read as plain text (breaks where the music pauses), or the plain text itself.
    static func build(_ lyrics: Lyrics?) -> [PlainEntry] {
        guard let lyrics else { return [] }
        if lyrics.isSynced {
            return LyricsRow.build(lyrics).map { row in
                switch row {
                case .line(let line): .line(text: line.text, background: line.background, voice: line.voice)
                case .gap: .spacer
                }
            }
        }
        var entries: [PlainEntry] = []
        for raw in (lyrics.plain ?? "").components(separatedBy: "\n") {
            let text = raw.trimmingCharacters(in: .whitespaces)
            if text.isEmpty {
                if let last = entries.last, last != .spacer { entries.append(.spacer) }
            } else {
                entries.append(.line(text: text, background: nil, voice: .primary))
            }
        }
        while entries.last == .spacer { entries.removeLast() }
        return entries
    }
}

/// Writes lyrics back out as a file: enhanced LRC (word timing, duet voices, backing vocals) when synced,
/// plain text otherwise. Re-importing the file gives exactly the same lyrics.
enum LyricsExporter {
    static func lrc(_ lyrics: Lyrics, track: TrackInfo?) -> String {
        var out: [String] = []
        if let track {
            if !track.title.isEmpty { out.append("[ti:\(track.title)]") }
            if !track.artist.isEmpty { out.append("[ar:\(track.artist)]") }
            if !track.album.isEmpty { out.append("[al:\(track.album)]") }
            if track.duration > 0 { out.append("[length:\(stamp(track.duration))]") }
        }
        out.append("[by:viebTune (\(lyrics.sourceName))]")
        let duet = lyrics.hasDuet
        for (index, line) in lyrics.lines.enumerated() {
            var body = ""
            if duet {
                switch line.voice {
                case .primary: body += "v1: "
                case .secondary: body += "v2: "
                case .together: body += "v3: "
                }
            }
            body += line.hasWords ? words(line.words) : line.text
            out.append("[\(stamp(line.start))]\(body)")
            if let background = line.background {
                out.append("[bg: \(line.backgroundWords.isEmpty ? background : words(line.backgroundWords))]")
            }
            // A clear end marker where the music pauses, so breaks survive the round trip.
            let next = index + 1 < lyrics.lines.count ? lyrics.lines[index + 1].start : nil
            if next.map({ $0 - line.end >= LyricsRow.minimumGap }) ?? true {
                out.append("[\(stamp(line.end))]")
            }
        }
        return out.joined(separator: "\n") + "\n"
    }

    static func fileContents(_ lyrics: Lyrics, track: TrackInfo?) -> (text: String, fileExtension: String) {
        if lyrics.isSynced { return (lrc(lyrics, track: track), "lrc") }
        return ((lyrics.plain ?? "") + "\n", "txt")
    }

    private static func words(_ words: [LyricWord]) -> String {
        var s = ""
        for (i, word) in words.enumerated() {
            s += "<\(stamp(word.start))>\(word.text)"
            let nextStart = i + 1 < words.count ? words[i + 1].start : nil
            if nextStart.map({ abs($0 - word.end) > 0.02 }) ?? true { s += "<\(stamp(word.end))>" }
        }
        return s
    }

    static func stamp(_ t: Double) -> String {
        let t = max(t, 0)
        let minutes = Int(t / 60)
        return String(format: "%02d:%05.2f", minutes, t - Double(minutes) * 60)
    }
}
