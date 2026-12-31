#if !STORE || NETEASE
import Foundation

/// Second lyrics source: NetEase Cloud Music has a very large catalog (incl. many
/// smaller artists) with line-synced LRC and often word-synced "YRC" lyrics.
/// Its search is fuzzy, so every result is strictly validated (title, artist, duration).
enum NetEaseProvider {
    private struct SearchResponse: Decodable {
        struct Result: Decodable { let songs: [Song]? }
        struct Song: Decodable {
            struct Artist: Decodable { let name: String }
            struct Album: Decodable { let name: String? }
            let id: Int
            let name: String
            let artists: [Artist]
            let album: Album?
            let duration: Double?
        }
        let result: Result?
    }

    private struct LyricResponse: Decodable {
        struct Body: Decodable { let lyric: String? }
        let lrc: Body?
        let yrc: Body?
    }

    static func lyrics(for track: TrackInfo, session: URLSession) async -> Lyrics? {
        let title = TrackMatcher.baseTitle(track.title)
        let artist = TrackMatcher.primaryArtist(track.artist)
        guard !title.isEmpty else { return nil }
        var components = URLComponents(string: "https://music.163.com/api/search/get")!
        components.queryItems = [URLQueryItem(name: "s", value: "\(title) \(artist)".precomposedStringWithCanonicalMapping), URLQueryItem(name: "type", value: "1"),
                                 URLQueryItem(name: "limit", value: "10")]
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url)
        request.setValue("https://music.163.com", forHTTPHeaderField: "Referer")
        let debug = AppInfo.env["VIEBTUNE_DEBUG"] != nil
        guard let (data, _) = try? await session.data(for: request) else { if debug { print("netease: request failed") }; return nil }
        let decoded: SearchResponse
        do { decoded = try JSONDecoder().decode(SearchResponse.self, from: data) } catch { if debug { print("netease: decode", error) }; return nil }
        guard let songs = decoded.result?.songs else { if debug { print("netease: no songs") }; return nil }
        if debug { print("netease: \(songs.count) results:", songs.map { "\($0.name) – \($0.artists.map(\.name))" }) }

        let wantTitle = TrackMatcher.key(title)
        let wantArtists = Set(TrackMatcher.artists(track.artist).map(TrackMatcher.key))
        let wantQualifiers = TrackMatcher.qualifiers(TrackMatcher.cleanTitle(track.title))
        let match = songs.first { song in
            guard TrackMatcher.key(TrackMatcher.baseTitle(song.name)) == wantTitle else { return false }
            let artists = Set(song.artists.flatMap { TrackMatcher.artists($0.name) }.map(TrackMatcher.key))
            guard !artists.isDisjoint(with: wantArtists) || wantArtists.isEmpty else { return false }
            guard TrackMatcher.qualifiers(song.name) == wantQualifiers else { return false }
            if track.duration > 0, let ms = song.duration, abs(ms / 1000 - track.duration) > 4 { return false }
            return true
        }
        guard let match else { return nil }

        var lyricComponents = URLComponents(string: "https://music.163.com/api/song/lyric/v1")!
        lyricComponents.queryItems = [URLQueryItem(name: "id", value: String(match.id)), URLQueryItem(name: "lv", value: "0"),
                                      URLQueryItem(name: "yv", value: "0"), URLQueryItem(name: "tv", value: "-1")]
        guard let lyricURL = lyricComponents.url else { return nil }
        var lyricRequest = URLRequest(url: lyricURL)
        lyricRequest.setValue("https://music.163.com", forHTTPHeaderField: "Referer")
        guard let (lyricData, _) = try? await session.data(for: lyricRequest),
              let body = try? JSONDecoder().decode(LyricResponse.self, from: lyricData) else { return nil }

        let duration = track.duration > 0 ? track.duration : (match.duration ?? 0) / 1000
        if let yrc = body.yrc?.lyric, !yrc.isEmpty {
            let lines = LyricsPostProcess.finalize(parseYRC(yrc), duration: duration > 0 ? duration : nil)
            if lines.count >= 3 {
                return Lyrics(lines: lines, plain: lines.map(\.text).joined(separator: "\n"), source: .lrclib, sourceName: "NetEase")
            }
        }
        if let lrc = body.lrc?.lyric, !lrc.isEmpty {
            var parsed = LRCParser.parse(stripCredits(lrc), duration: duration > 0 ? duration : nil)
            guard parsed.lines.count >= 3 else { return nil }
            parsed.source = .lrclib
            parsed.sourceName = "NetEase"
            return parsed
        }
        return nil
    }

    /// Credit lines ("作词 : …", "Composer: …") at the start are not lyrics.
    private static let creditPattern = try! NSRegularExpression(
        pattern: #"^\[[\d:.]+\]\s*(作词|作曲|编曲|制作|制作人|混音|母带|和声|吉他|贝斯|鼓|录音|监制|出品|发行|词|曲|Lyricist|Lyrics|Composer|Producer|Arranger|Written by|Mixed by|Mastered by)\s*[:：]"#,
        options: [.caseInsensitive])

    private static func stripCredits(_ lrc: String) -> String {
        lrc.components(separatedBy: .newlines).filter { line in
            !line.hasPrefix("{") && creditPattern.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) == nil
        }.joined(separator: "\n")
    }

    /// YRC: `[lineStartMs,lineDurMs](wordStartMs,wordDurMs,0)word(…)word`
    static func parseYRC(_ text: String) -> [LyricLine] {
        let lineHeader = try! NSRegularExpression(pattern: #"^\[(\d+),(\d+)\]"#)
        let wordTag = try! NSRegularExpression(pattern: #"\((\d+),(\d+),\d+\)"#)
        var lines: [LyricLine] = []
        for raw in text.components(separatedBy: .newlines) {
            guard !raw.hasPrefix("{"),
                  let header = lineHeader.firstMatch(in: raw, range: NSRange(raw.startIndex..., in: raw)),
                  let startRange = Range(header.range(at: 1), in: raw), let durRange = Range(header.range(at: 2), in: raw),
                  let headerRange = Range(header.range, in: raw),
                  let start = Double(raw[startRange]), let dur = Double(raw[durRange]) else { continue }
            let body = String(raw[headerRange.upperBound...])
            let tags = wordTag.matches(in: body, range: NSRange(body.startIndex..., in: body))
            var words: [LyricWord] = []
            for (i, tag) in tags.enumerated() {
                guard let full = Range(tag.range, in: body), let s = Range(tag.range(at: 1), in: body), let d = Range(tag.range(at: 2), in: body),
                      let ws = Double(body[s]), let wd = Double(body[d]) else { continue }
                let next = i + 1 < tags.count ? (Range(tags[i + 1].range, in: body)?.lowerBound ?? body.endIndex) : body.endIndex
                let word = String(body[full.upperBound..<next])
                guard !word.isEmpty else { continue }
                words.append(LyricWord(text: word, start: ws / 1000, end: (ws + wd) / 1000))
            }
            let textLine = words.map(\.text).joined().trimmingCharacters(in: .whitespaces)
            guard !textLine.isEmpty, creditPattern.firstMatch(in: "[0:0]" + textLine, range: NSRange(location: 0, length: ("[0:0]" + textLine).utf16.count)) == nil else { continue }
            lines.append(LyricLine(id: 0, start: start / 1000, end: (start + dur) / 1000, text: textLine, words: words))
        }
        return lines
    }
}
#endif
