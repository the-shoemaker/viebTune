import Foundation

/// What we know about the playing track, used for lookups and per-track memory.
struct TrackInfo: Equatable, Hashable {
    var title: String
    var artist: String
    var album: String
    var duration: Double
    var bundle: String?

    var isEmpty: Bool { title.trimmingCharacters(in: .whitespaces).isEmpty }

    /// Stable key for remembering local files / offsets for "this song".
    var storageKey: String {
        let base = TrackMatcher.key(TrackMatcher.cleanTitle(title)) + "|" + TrackMatcher.key(TrackMatcher.primaryArtist(artist))
        return base.isEmpty ? "unknown" : base
    }
}

// MARK: - Matching helpers

enum TrackMatcher {
    static func folded(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    static func key(_ s: String) -> String {
        folded(s).unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined()
    }

    static func tokens(_ s: String) -> Set<String> {
        Set(folded(s).components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty })
    }

    private static let noise = #"(?i)\s*[\(\[【](?:official\s*(?:music\s*)?(?:video|audio|lyric(?:s)?\s*video|visuali[sz]er)?|music\s*video|lyrics?(?:\s*video)?|audio|hd|hq|4k|mv|m/v|visuali[sz]er|explicit|clean|video\s*oficial|clip\s*officiel)[\)\]】]"#
    private static let featuring = #"(?i)\s*[\(\[](?:feat\.?|ft\.?|featuring|with)\s+[^\)\]]+[\)\]]|\s+(?:feat\.?|ft\.?|featuring)\s+.*$"#
    private static let remaster = #"(?i)\s*(?:[\(\[][^\)\]]*remaster[^\)\]]*[\)\]]|-\s*(?:\d{4}\s*)?remaster(?:ed)?(?:\s*\d{4})?(?:\s*version)?\s*$)"#

    /// Removes video noise, featuring credits and remaster tags (version qualifiers like "live" stay).
    static func cleanTitle(_ title: String) -> String {
        var t = title
        for pattern in [noise, featuring, remaster] {
            t = t.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        t = t.replacingOccurrences(of: #"\s*[-–—]\s*(?:single|radio)\s*(?:version|edit)?\s*$"#, with: "", options: [.regularExpression, .caseInsensitive])
        return t.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "-–—|")))
    }

    /// Title without any bracketed qualifier, for loose comparison.
    static func baseTitle(_ title: String) -> String {
        cleanTitle(title)
            .replacingOccurrences(of: #"\s*[\(\[][^\)\]]*[\)\]]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s+[-–—]\s+.*$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    static func artists(_ artist: String) -> [String] {
        artist.replacingOccurrences(of: #"(?i)\s*(?:,|&|;|\sx\s|\sand\s|\bfeat\.?(?=\s)|\bft\.?(?=\s)|\bfeaturing\b|\swith\s|/|•|、)\s*"#, with: "\n", options: .regularExpression)
            .components(separatedBy: "\n")
            .map { $0.replacingOccurrences(of: #"(?i)\s*(?:-\s*topic|vevo)$"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    static func primaryArtist(_ artist: String) -> String { artists(artist).first ?? artist }

    static let qualifierWords = ["live", "remix", "acoustic", "instrumental", "karaoke", "demo", "unplugged", "orchestral", "piano", "sped", "slowed", "reverb", "nightcore", "cover", "edit", "extended", "mix", "version", "session", "rework"]

    static func qualifiers(_ text: String) -> Set<String> {
        let words = tokens(text)
        return Set(qualifierWords.filter { words.contains($0) })
    }

    /// Splits "Artist - Title (Official Video)" style browser titles.
    static func browserVariants(_ track: TrackInfo) -> [(title: String, artist: String)] {
        var result: [(String, String)] = []
        let cleaned = cleanTitle(track.title)
        let separators = [" - ", " – ", " — ", " | "]
        for separator in separators {
            let parts = cleaned.components(separatedBy: separator)
            guard parts.count >= 2 else { continue }
            let left = parts[0].trimmingCharacters(in: .whitespaces)
            let right = parts[1...].joined(separator: separator).trimmingCharacters(in: .whitespaces)
            result.append((cleanTitle(right), left))
            result.append((cleanTitle(left), right))
            break
        }
        return result
    }
}

// MARK: - Provider

actor LyricsProvider {
    static let shared = LyricsProvider()

    /// Whether songs may be looked up on the internet.
    static let setting = "lyricsOnline"
    // The watch is always built without requests, and with this source where the iPhone has it too.
    #if STORE && !NETEASE
    /// Asked first: the names of songs go to somebody else's server.
    static let standard = false, places = "LRCLIB"
    #else
    static let standard = true, places = say("LRCLIB and NetEase")
    #endif
    static var isOn: Bool { UserDefaults.standard.object(forKey: setting) as? Bool ?? standard }

    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.httpAdditionalHeaders = ["User-Agent": "\(AppInfo.name)/\(AppInfo.version) (\(AppInfo.home.absoluteString))"]
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()
    private var memory: [String: Lyrics] = [:]

    private let cacheDirectory = Storage.folder("Found Lyrics", movingFrom: AppInfo.isDemo ? nil : FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("\(Bundle.main.bundleIdentifier ?? AppInfo.folder)/Lyrics", isDirectory: true))

    private func cacheKey(_ track: TrackInfo) -> String {
        "\(track.storageKey)|\(Int(track.duration.rounded()))|\(TrackMatcher.key(track.album))"
    }

    private func cacheURL(_ key: String) -> URL {
        // FNV-1a: stable across launches (Hasher is not).
        let stable = key.utf8.reduce(UInt64(1469598103934665603)) { ($0 ^ UInt64($1)) &* 1099511628211 }
        return cacheDirectory.appendingPathComponent(String(stable, radix: 36) + ".json")
    }

    /// Returns lyrics for the track, or nil when nothing suitable exists.
    func lyrics(for track: TrackInfo, bypassCache: Bool = false) async -> Lyrics? {
        let key = cacheKey(track)
        if !bypassCache {
            if let hit = memory[key] { return hit }
            if let data = try? Data(contentsOf: cacheURL(key)), let cached = try? JSONDecoder().decode(Lyrics.self, from: data) {
                AudioCache.touch(cacheURL(key))
                memory[key] = cached
                return cached.isEmpty ? nil : cached
            }
        }
        guard let found = await search(track) else {
            // Remember misses briefly in memory only (a retry button bypasses it).
            return nil
        }
        memory[key] = found
        if let data = try? JSONEncoder().encode(found) { try? data.write(to: cacheURL(key), options: .atomic) }
        return found
    }

    private struct Record: Decodable {
        let id: Int
        let trackName: String?
        let artistName: String?
        let albumName: String?
        let duration: Double?
        let instrumental: Bool?
        let plainLyrics: String?
        let syncedLyrics: String?
        let lyricsfile: String?
        let hasWordSync: Bool?
    }

    /// Both sources in parallel; the richest valid result wins (LRCLIB on ties).
    private func search(_ track: TrackInfo) async -> Lyrics? {
        guard Self.isOn else { return nil }
        #if STORE && !NETEASE
        return await searchLRCLIB(track)
        #else
        async let netease = NetEaseProvider.lyrics(for: track, session: session)
        let primary = await searchLRCLIB(track)
        if let primary, rank(primary) >= 4 { return primary } // word-synced already: done
        let secondary = await netease
        return rank(secondary) > rank(primary) ? secondary : primary
        #endif
    }

    private func rank(_ lyrics: Lyrics?) -> Int {
        guard let lyrics else { return -1 }
        if lyrics.hasWordTiming { return 4 }
        if lyrics.instrumental { return 3 }
        if lyrics.isSynced { return 2 }
        return lyrics.isEmpty ? -1 : 1
    }

    private func searchLRCLIB(_ track: TrackInfo) async -> Lyrics? {
        let title = TrackMatcher.cleanTitle(track.title)
        let artist = TrackMatcher.primaryArtist(track.artist)

        // Round 1 (parallel): exact /get and a structured /search.
        async let exact = get(title: title, artist: track.artist, album: track.album, duration: track.duration)
        async let structured = searchRecords(["track_name": title, "artist_name": artist])
        var candidates = await structured
        if let record = await exact { candidates.insert(record, at: 0) }
        if let best = pick(candidates, for: track) { return best }

        // Round 2: browser style titles ("Artist - Song (Official Video)") and free text.
        var queries: [[String: String]] = []
        for variant in TrackMatcher.browserVariants(track) {
            queries.append(["track_name": variant.title, "artist_name": TrackMatcher.primaryArtist(variant.artist)])
        }
        let base = TrackMatcher.baseTitle(track.title)
        queries.append(["q": "\(base) \(artist)"])
        if base != title { queries.append(["track_name": base, "artist_name": artist]) }
        candidates = []
        await withTaskGroup(of: [Record].self) { group in
            for query in queries.prefix(4) { group.addTask { await self.searchRecords(query) } }
            for await records in group { candidates.append(contentsOf: records) }
        }
        var variants = [track]
        for variant in TrackMatcher.browserVariants(track) {
            variants.append(TrackInfo(title: variant.title, artist: variant.artist, album: "", duration: track.duration, bundle: track.bundle))
        }
        var best: (Lyrics, Double)?
        for variant in variants {
            if let scored = score(candidates, for: variant), scored.1 > (best?.1 ?? -Double.infinity) { best = scored }
        }
        return best?.0
    }

    private func pick(_ records: [Record], for track: TrackInfo) -> Lyrics? { score(records, for: track)?.0 }

    /// Picks the record that best matches this exact version of the song.
    private func score(_ records: [Record], for track: TrackInfo) -> (Lyrics, Double)? {
        let wantTitle = TrackMatcher.key(TrackMatcher.baseTitle(track.title))
        let wantTitleTokens = TrackMatcher.tokens(TrackMatcher.baseTitle(track.title))
        let wantArtists = Set(TrackMatcher.artists(track.artist).map(TrackMatcher.key))
        let wantQualifiers = TrackMatcher.qualifiers(TrackMatcher.cleanTitle(track.title) + " " + track.album)
        let wantAlbum = TrackMatcher.key(track.album.replacingOccurrences(of: #"(?i)\s*-\s*(single|ep)$"#, with: "", options: .regularExpression))

        var best: (Record, Double)?
        for record in records {
            guard let name = record.trackName, let recordArtist = record.artistName else { continue }
            let hasContent = (record.syncedLyrics?.isEmpty == false) || (record.plainLyrics?.isEmpty == false) || record.instrumental == true
            guard hasContent else { continue }
            var score = 0.0

            let gotTitle = TrackMatcher.key(TrackMatcher.baseTitle(name))
            if gotTitle == wantTitle { score += 40 }
            else if !wantTitle.isEmpty, gotTitle.contains(wantTitle) || wantTitle.contains(gotTitle), min(gotTitle.count, wantTitle.count) >= 4 { score += 20 }
            else {
                let overlap = Double(TrackMatcher.tokens(TrackMatcher.baseTitle(name)).intersection(wantTitleTokens).count) / Double(max(1, wantTitleTokens.count))
                guard overlap >= 0.75 else { continue }
                score += 10
            }

            let gotArtists = Set(TrackMatcher.artists(recordArtist).map(TrackMatcher.key))
            if !wantArtists.isEmpty {
                if gotArtists == wantArtists { score += 30 }
                else if !gotArtists.isDisjoint(with: wantArtists) { score += 22 }
                else if wantArtists.contains(where: { a in gotArtists.contains { $0.contains(a) || a.contains($0) } }) { score += 12 }
                else { continue }
            }

            if track.duration > 0, let duration = record.duration {
                let diff = abs(duration - track.duration)
                switch diff {
                case ..<1.5: score += 30
                case ..<3: score += 22
                case ..<6: score += 8
                case ..<15: score -= 5
                default: score -= 25 + min(diff, 60)
                }
            }

            let gotQualifiers = TrackMatcher.qualifiers(name + " " + (record.albumName ?? ""))
            score += gotQualifiers == wantQualifiers ? 10 : -20

            if !wantAlbum.isEmpty, let album = record.albumName, TrackMatcher.key(album) == wantAlbum { score += 8 }
            if record.syncedLyrics?.isEmpty == false { score += 15 }
            if record.hasWordSync == true { score += 6 }
            if record.instrumental == true && !(wantQualifiers.contains("instrumental")) { score -= 10 }

            if score > (best?.1 ?? -Double.infinity) { best = (record, score) }
        }
        guard let (record, score) = best, score >= 40 else { return nil }
        return (lyrics(from: record, duration: track.duration), score)
    }

    private func lyrics(from record: Record, duration: Double) -> Lyrics {
        if record.instrumental == true {
            return Lyrics(lines: [], plain: nil, instrumental: true, source: .lrclib, sourceName: "LRCLIB")
        }
        let length = duration > 0 ? duration : record.duration
        if record.hasWordSync == true, let file = record.lyricsfile, var parsed = LyricsfileParser.parse(file, duration: length), parsed.isSynced {
            parsed.source = .lrclib; parsed.sourceName = "LRCLIB"
            if let plain = record.plainLyrics, !plain.isEmpty { parsed.plain = plain }
            return parsed
        }
        if let synced = record.syncedLyrics, !synced.isEmpty {
            var parsed = LRCParser.parse(synced, duration: length)
            if parsed.isSynced {
                parsed.source = .lrclib; parsed.sourceName = "LRCLIB"
                parsed.plain = record.plainLyrics ?? parsed.plain
                return parsed
            }
        }
        return Lyrics(lines: [], plain: record.plainLyrics, source: .lrclib, sourceName: "LRCLIB")
    }

    private func get(title: String, artist: String, album: String, duration: Double) async -> Record? {
        guard duration > 0 else { return nil }
        var items = [URLQueryItem(name: "track_name", value: title.precomposedStringWithCanonicalMapping),
                     URLQueryItem(name: "artist_name", value: artist.precomposedStringWithCanonicalMapping),
                     URLQueryItem(name: "duration", value: String(Int(duration.rounded())))]
        if !album.isEmpty { items.append(URLQueryItem(name: "album_name", value: album.precomposedStringWithCanonicalMapping)) }
        var components = URLComponents(string: "https://lrclib.net/api/get")!
        components.queryItems = items
        guard let url = components.url, let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(Record.self, from: data)
    }

    private func searchRecords(_ query: [String: String]) async -> [Record] {
        var components = URLComponents(string: "https://lrclib.net/api/search")!
        components.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value.precomposedStringWithCanonicalMapping) }
        guard let url = components.url, let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return [] }
        return (try? JSONDecoder().decode([Record].self, from: data)) ?? []
    }

    func forget(_ track: TrackInfo) {
        let key = cacheKey(track)
        memory[key] = nil
        try? FileManager.default.removeItem(at: cacheURL(key))
    }
}

// MARK: - Per-track memory (local lyrics files and offsets)

@MainActor
final class TrackMemory {
    static let shared = TrackMemory()

    private struct Entry: Codable {
        var file: String?
        var offset: Double?
        var auto: Double?
        var noAuto: [String]?   // playback apps for which auto-sync was turned off for this song
        var used: Double?
    }

    /// On disk: per-song entries plus recent offsets per playback app.
    private struct Store: Codable {
        var tracks: [String: Entry] = [:]
        var sources: [String: [Double]] = [:]
    }

    private var entries: [String: Entry] = [:]
    private var sources: [String: [Double]] = [:]
    private static let maxEntries = 4000
    private let directory: URL
    private let indexURL: URL

    private init() {
        directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(AppInfo.folder, isDirectory: true)
        try? FileManager.default.createDirectory(at: directory.appendingPathComponent("Lyrics"), withIntermediateDirectories: true)
        indexURL = directory.appendingPathComponent("tracks.json")
        if let data = try? Data(contentsOf: indexURL) {
            if let store = try? JSONDecoder().decode(Store.self, from: data) {
                entries = store.tracks; sources = store.sources
            } else if let legacy = try? JSONDecoder().decode([String: Entry].self, from: data) {
                entries = legacy
            }
        }
    }

    private func save() {
        if entries.count > Self.maxEntries {
            // Keep the store small: drop the least recently used songs (never ones with a local file).
            let removable = entries.filter { $0.value.file == nil }.sorted { ($0.value.used ?? 0) < ($1.value.used ?? 0) }
            for (key, _) in removable.prefix(entries.count - Self.maxEntries) { entries[key] = nil }
        }
        if let data = try? JSONEncoder().encode(Store(tracks: entries, sources: sources)) { try? data.write(to: indexURL, options: .atomic) }
    }

    /// Song offset if you set one; otherwise what you usually need for this app.
    func offset(for track: TrackInfo) -> Double {
        if let offset = entries[track.storageKey]?.offset { return offset }
        guard let bundle = track.bundle, let recent = sources[bundle], recent.count >= 2 else { return 0 }
        let sorted = recent.sorted()
        return (sorted[sorted.count / 2] * 100).rounded() / 100
    }

    func hasSongOffset(for track: TrackInfo) -> Bool { entries[track.storageKey]?.offset != nil }

    func isAutoSyncDisabled(for track: TrackInfo) -> Bool {
        entries[track.storageKey]?.noAuto?.contains(track.bundle ?? "*") == true
    }

    func disableAutoSync(for track: TrackInfo) {
        var entry = entries[track.storageKey] ?? Entry()
        var list = entry.noAuto ?? []
        let source = track.bundle ?? "*"
        if !list.contains(source) { list.append(source) }
        entry.noAuto = list
        entry.used = Date().timeIntervalSince1970
        entries[track.storageKey] = entry
        save()
    }

    /// The part of the offset that auto-sync (listening / Shazam) measured.
    func autoOffset(for track: TrackInfo) -> Double { entries[track.storageKey]?.auto ?? 0 }

    func setAutoOffset(_ value: Double?, for track: TrackInfo) {
        var entry = entries[track.storageKey] ?? Entry()
        entry.auto = value.flatMap { abs($0) < 0.001 ? nil : $0 }
        entry.used = Date().timeIntervalSince1970
        entries[track.storageKey] = entry
        save()
    }

    func setOffset(_ value: Double, for track: TrackInfo) {
        var entry = entries[track.storageKey] ?? Entry()
        entry.offset = abs(value) < 0.001 ? nil : value
        entry.used = Date().timeIntervalSince1970
        entries[track.storageKey] = entry.file == nil && entry.offset == nil && entry.auto == nil && entry.noAuto == nil ? nil : entry
        if let bundle = track.bundle {
            var recent = sources[bundle] ?? []
            recent.append(value)
            sources[bundle] = Array(recent.suffix(9))
        }
        save()
    }

    /// Back to the default: forget this song's offset (the app default still applies).
    func resetOffset(for track: TrackInfo) {
        guard var entry = entries[track.storageKey] else { return }
        entry.offset = nil
        entries[track.storageKey] = entry.file == nil ? nil : entry
        save()
    }

    func resetSourceOffset(for bundle: String) {
        sources[bundle] = nil
        save()
    }

    func localLyrics(for track: TrackInfo) -> Lyrics? {
        guard let name = entries[track.storageKey]?.file else { return nil }
        let url = directory.appendingPathComponent("Lyrics").appendingPathComponent(name)
        guard let text = Self.readText(url), var lyrics = LyricsParser.parse(text, duration: track.duration > 0 ? track.duration : nil) else { return nil }
        lyrics.source = .local
        lyrics.sourceName = "Local file"
        return lyrics
    }

    func hasLocalLyrics(for track: TrackInfo) -> Bool { entries[track.storageKey]?.file != nil }

    /// Copies the file into the app's library and remembers it for this song.
    @discardableResult
    func importLyrics(from url: URL, for track: TrackInfo) throws -> Lyrics {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let text = Self.readText(url), var lyrics = LyricsParser.parse(text, duration: track.duration > 0 ? track.duration : nil), !lyrics.isEmpty else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let ext = url.pathExtension.isEmpty ? "txt" : url.pathExtension.lowercased()
        let name = String(track.storageKey.utf8.reduce(UInt64(1469598103934665603)) { ($0 ^ UInt64($1)) &* 1099511628211 }, radix: 36) + "." + ext
        let destination = directory.appendingPathComponent("Lyrics").appendingPathComponent(name)
        try? FileManager.default.removeItem(at: destination)
        try text.write(to: destination, atomically: true, encoding: .utf8)
        var entry = entries[track.storageKey] ?? Entry()
        entry.file = name
        entries[track.storageKey] = entry
        save()
        lyrics.source = .local
        lyrics.sourceName = "Local file"
        return lyrics
    }

    func removeLocalLyrics(for track: TrackInfo) {
        guard var entry = entries[track.storageKey], let name = entry.file else { return }
        try? FileManager.default.removeItem(at: directory.appendingPathComponent("Lyrics").appendingPathComponent(name))
        entry.file = nil
        entries[track.storageKey] = entry.offset == nil ? nil : entry
        save()
    }

    static func readText(_ url: URL) -> String? {
        guard let data = try? Data(contentsOf: url), data.count < 4_000_000 else { return nil }
        for encoding in [String.Encoding.utf8, .utf16, .windowsCP1252, .isoLatin1] {
            if let s = String(data: data, encoding: encoding) { return s }
        }
        return nil
    }
}
