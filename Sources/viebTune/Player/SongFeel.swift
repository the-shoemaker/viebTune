import Foundation

/// How a song feels in its middle: enough to tell which others go well before and after it.
struct SongFeel: Codable, Sendable {
    /// Beats a minute, 0 if there's no clear one.
    var tempo = 0.0
    /// How loud it is, in decibels, and how much of that is high or low.
    var loudness = 0.0, brightness = 0.0, bass = 0.0
    /// How much of each of the twelve notes is in it.
    var notes: [Float] = []

    init?(_ clip: Clip) {
        guard clip.count > AudioPlayer.rate * 12 else { return nil }
        let ear = Ear(clip), whole = 0..<clip.count
        guard ear.typical > 0.0005 else { return nil }
        let low = Self.mean(ear.low), mid = Self.mean(ear.mid), high = Self.mean(ear.high), all = max(low + mid + high, 1e-9)
        loudness = 20 * log10(Double(ear.typical))
        brightness = log10(Double(high / all) + 1e-4); bass = log10(Double(low / all) + 1e-4)
        if let beats = ear.beats(whole), beats.strength > 1.4 { tempo = beats.bpm }
        notes = ear.notes(whole)
    }
    private static func mean(_ x: [Float]) -> Float { x.isEmpty ? 0 : x.reduce(0, +) / Float(x.count) }

    /// 0: as if they belonged together. Around 1: you'd notice.
    static func distance(_ a: SongFeel, _ b: SongFeel) -> Double {
        var sum = min(abs(a.loudness - b.loudness) / 9, 1.4) * 0.8 + min(abs(a.brightness - b.brightness) / 0.7, 1.4) * 0.5 + min(abs(a.bass - b.bass) / 0.8, 1.4) * 0.25
        if a.tempo > 0, b.tempo > 0 {
            // Half and double the tempo go together, but not as well as the same.
            let way = log2(a.tempo / b.tempo), off = [(0.0, 0.0), (1, 0.12), (-1, 0.12)].map { abs(way - $0.0) + $0.1 }.min()!
            sum += min(off * 3.2, 1.3)
        } else { sum += a.tempo == b.tempo ? 0.2 : 0.6 }
        if a.notes.count == 12, b.notes.count == 12 { sum += Double(1 - Notes.likeness(a.notes, b.notes)) * 0.45 }
        return sum
    }
}

/// Listens to songs without playing them, and remembers what it heard.
actor SongFeels {
    static let shared = SongFeels()
    private lazy var file = Storage.folder("Song Feels").appendingPathComponent("feels.json")
    private lazy var known: [String: SongFeel] = Storage.read([String: SongFeel].self, file) ?? [:]
    private var isChanged = false

    func of(_ name: String) -> SongFeel? { known[name] }
    private func keep(_ feel: SongFeel, _ name: String) { known[name] = feel; isChanged = true }
    func save() { guard isChanged else { return }; isChanged = false; try? JSONEncoder().encode(known).write(to: file, options: .atomic) }

    /// Half a minute from the middle. Nil if it can't be read.
    func listen(_ item: AudioItem, name: String, length: Double) async -> SongFeel? {
        if let old = known[name] { return old }
        let heard = await Self.hear(item, length: length)
        if let heard { keep(heard, name) }
        return heard
    }

    nonisolated private static func hear(_ item: AudioItem, length: Double) async -> SongFeel? {
        let source = StreamSource(url: item.url, others: item.others, headers: item.headers, cacheName: item.cacheName)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { done in
                // Decoding waits for the network, which mustn't hold up anything else.
                Thread.detachNewThread {
                    defer { source.cancel() }
                    guard let decoder = try? AudioDecoder(source: source, hint: item.fileName, rate: AudioPlayer.rate) else { return done.resume(returning: nil) }
                    if length > 45 { _ = decoder.seek(length * 0.42) }
                    let l = UnsafeMutablePointer<Float>.allocate(capacity: 4096), r = UnsafeMutablePointer<Float>.allocate(capacity: 4096)
                    defer { l.deallocate(); r.deallocate() }
                    var clip = Clip()
                    while clip.count < AudioPlayer.rate * 28, let n = try? decoder.decode(l, r, frames: 4096), n > 0 { clip.append(l, r, n) }
                    done.resume(returning: SongFeel(clip))
                }
            }
        } onCancel: { source.cancel() }
    }
}

/// Puts songs that fit beside each other. The first one stays where it is.
enum SmoothOrder {
    /// More would take too long, and nobody hears that many in a row.
    static let most = 1500

    struct Song: Sendable { let item: Item, feel: SongFeel?, genres: Set<String> }

    /// By ear if both were heard, otherwise by what's known about them.
    static func distance(_ a: Song, _ b: Song) -> Double {
        var sum = 1.0
        if let x = a.feel, let y = b.feel { sum = SongFeel.distance(x, y) }
        else if let x = a.item.year, let y = b.item.year { sum = 0.6 + min(Double(abs(x - y)) / 25, 1) * 0.8 }
        if !a.genres.isEmpty, !b.genres.isEmpty { sum += a.genres.isDisjoint(with: b.genres) ? 0.35 : 0 }
        // The same one twice in a row sounds like an album that was forgotten in there.
        if a.item.artistName == b.item.artistName { sum += 0.7 }
        return sum
    }

    static func sorted(_ songs: [Song]) -> [Item] {
        let n = songs.count
        guard n > 2 else { return songs.map(\.item) }
        var far = [Float](repeating: 0, count: n * n)
        for i in 0..<n { for j in (i + 1)..<max(n, i + 1) { let d = Float(distance(songs[i], songs[j])); far[i * n + j] = d; far[j * n + i] = d } }
        // Always on to the closest one, then every stretch that's better the other way round is turned.
        var way = [0], left = Set(1..<n)
        while let last = way.last, !left.isEmpty { let next = left.min { (far[last * n + $0], $0) < (far[last * n + $1], $1) }!; way.append(next); left.remove(next) }
        for _ in 0..<30 {
            var better = false
            for i in 1..<(n - 1) {
                for j in (i + 1)..<n {
                    let a = way[i - 1], b = way[i], c = way[j], d = j + 1 < n ? way[j + 1] : -1
                    let gain = far[a * n + b] + (d < 0 ? 0 : far[c * n + d]) - far[a * n + c] - (d < 0 ? 0 : far[b * n + d])
                    if gain > 0.0001 { way[i...j].reverse(); better = true }
                }
            }
            // A single song that would do better somewhere else.
            for i in 1..<n {
                let song = way[i], before = way[i - 1], after = i + 1 < n ? way[i + 1] : -1
                let saved = far[before * n + song] + (after < 0 ? 0 : far[song * n + after] - far[before * n + after])
                var best = (gain: Float(0.0001), at: -1)
                for k in 0..<n where k != i && k != i - 1 {
                    let a = way[k], b = k + 1 < n ? way[k + 1] : -1
                    let cost = far[a * n + song] + (b < 0 ? 0 : far[song * n + b] - far[a * n + b])
                    if saved - cost > best.gain { best = (saved - cost, k) }
                }
                if best.at >= 0 { way.remove(at: i); way.insert(song, at: best.at < i ? best.at + 1 : best.at); better = true }
            }
            if !better { break }
        }
        return way.map { songs[$0].item }
    }

    /// How rough it is, from song to song on average.
    static func roughness(_ songs: [Song]) -> Double { songs.count < 2 ? 0 : zip(songs, songs.dropFirst()).reduce(0) { $0 + distance($1.0, $1.1) } / Double(songs.count - 1) }
}
