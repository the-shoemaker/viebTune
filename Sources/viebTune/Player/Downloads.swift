import Foundation
import Observation

/// Music kept on this device for listening without a connection.
///
/// The system does the transferring, so it goes on while the app is in the background or closed.
@MainActor @Observable
final class Downloads {
    static let shared = Downloads()

    struct Song: Codable {
        var track: Item
        /// Which exact file this is, see `AudioCache`.
        var name: String
        /// Made smaller once it's here, "|aac-" in the name says it has been.
        var kbps: Int?
        var isWaitingToShrink: Bool { kbps != nil && size != nil && !name.contains("|") }
        /// Bytes, once it's here.
        var size: Int64?
        var problem: String?
    }
    /// Something you chose to download: an album, artist, playlist, collection or song.
    struct Pack: Codable, Identifiable {
        var item: Item
        var songs: [String]
        /// Including songs you've removed since, so they don't come back.
        var seen: Set<String>
        var added = Date()
        var checked = Date()
        var id: String { item.ratingKey }
    }
    enum State: Equatable { case none, loading(Double), failed, done }

    private(set) var songs: [String: Song] = [:]
    private(set) var packs: [Pack] = []
    /// Parts of songs on their way, 0…1.
    private(set) var fractions: [String: Double] = [:]
    private(set) var isPaused = UserDefaults.standard.bool(forKey: "downloadsPaused")
    private(set) var isFull = false
    /// Being looked up on the server.
    private(set) var preparing: Set<String> = []

    /// Joined ids consist of one per server; any of them finds the song.
    private var songIndex: [String: String] = [:]
    private var albumIndex: [String: Set<String>] = [:]
    private var packIndex: [String: Int] = [:]

    private let transfers = Transfers()
    private var active: Set<String> = []
    private var attempts: [String: Int] = [:]
    private var routes: [String: Int] = [:]
    private var started = false
    /// For how many looks each transfer, and all of them together, have been silent.
    @ObservationIgnored private var silence: [String: Int] = [:]
    @ObservationIgnored private var quiet = 0
    @ObservationIgnored private var patience = 3
    @ObservationIgnored private var watching: Task<Void, Never>?
    private var saving: Task<Void, Never>?
    private var warming: Task<Void, Never>?
    private var shrinking: Task<Void, Never>?
    var isShrinking: Bool { songs.values.contains { $0.isWaitingToShrink } }
    private var toWarm: [Pack] = []
    /// Known what's here and what's still on its way from last time. Starting anything before that would fetch it twice.
    @ObservationIgnored private var isSorted = false

    static var onMobileData: Bool { UserDefaults.standard.bool(forKey: "downloadsMobile") }

    private init() {
        if let data = try? Data(contentsOf: DownloadFiles.list), let kept = try? JSONDecoder().decode(Kept.self, from: data) { songs = kept.songs; packs = kept.packs }
        reindex()
        transfers.onEvent = { event in Task { @MainActor in Downloads.shared.handle(event) } }
    }

    /// Picks up transfers that went on while the app was closed.
    func start() {
        guard !started else { return }
        started = true
        Task {
            // Older versions had the server convert, which often broke off.
            var old = Set<String>()
            for (key, song) in songs where song.name.contains("|mp3-") {
                let whole = Int64(Double(song.kbps ?? 320) * 125 * song.track.seconds * 0.45)
                guard song.size.map({ $0 < whole }) ?? true else { continue }
                try? FileManager.default.removeItem(at: DownloadFiles.song(song.name))
                songs[key]?.name = song.name.components(separatedBy: "|mp3-")[0]; songs[key]?.size = nil; songs[key]?.problem = nil
                old.insert(key)
            }
            if !old.isEmpty { transfers.cancel(old, keepData: false); try? await Task.sleep(for: .milliseconds(500)) }
            // Files that arrived while nobody was looking, and files that went missing.
            let sizes = await Task.detached { DownloadFiles.sizes() }.value
            for (key, song) in songs { let size = sizes[AudioCache.fileName(song.name)]; if song.size != size { songs[key]?.size = size } }
            // Transfers nobody needs any more, or that were started twice, would only arrive again and again.
            active = await transfers.keepOnly(Set(songs.filter { $0.value.size == nil }.keys))
            isSorted = true
            for key in songs.keys where songs[key]?.problem != nil { songs[key]?.problem = nil }
            save()
            pump()
            shrink()
            tidy()
        }
    }

    // MARK: Asking

    private static func parts(_ id: String) -> [String] { id.split(separator: "+").map(String.init) }

    private func reindex() {
        songIndex = [:]; albumIndex = [:]; packIndex = [:]
        for (key, song) in songs {
            for part in Self.parts(key) { songIndex[part] = key }
            for part in Self.parts(song.track.parentRatingKey ?? "") { albumIndex[part, default: []].insert(key) }
        }
        for (i, pack) in packs.enumerated() { for part in Self.parts(pack.id) { packIndex[part] = i } }
    }

    private func key(_ id: String) -> String? { Self.parts(id).lazy.compactMap { self.songIndex[$0] }.first }
    private func pack(_ id: String) -> Pack? { Self.parts(id).lazy.compactMap { self.packIndex[$0] }.first.map { packs[$0] } }

    /// The song if it's completely here.
    func local(_ track: Item) -> Song? { key(track.ratingKey).flatMap { songs[$0] }.flatMap { $0.size == nil ? nil : $0 } }

    private func keys(of item: Item) -> Set<String> {
        if item.kind == .track { return Set([key(item.ratingKey)].compactMap { $0 }) }
        if let pack = pack(item.ratingKey) { return Set(pack.songs) }
        guard item.kind == .album else { return [] }
        return Self.parts(item.ratingKey).reduce(into: []) { $0.formUnion(albumIndex[$1] ?? []) }
    }

    func state(of item: Item) -> State {
        if preparing.contains(item.ratingKey) { return .loading(0) }
        let keys = keys(of: item)
        guard !keys.isEmpty else { return .none }
        // Single songs of an album don't make the album downloaded.
        if item.kind == .album, pack(item.ratingKey) == nil, keys.count < item.count ?? .max { return .none }
        var sum = 0.0, missing = false, failed = false
        for key in keys {
            guard let song = songs[key] else { continue }
            if song.size != nil { sum += 1 } else { missing = true; if song.problem != nil { failed = true } else { sum += fractions[key] ?? 0 } }
        }
        return !missing ? .done : failed && !keys.contains(where: { songs[$0].map { $0.size == nil && $0.problem == nil } ?? false }) ? .failed : .loading(sum / Double(keys.count))
    }

    func size(of item: Item) -> Int64 { keys(of: item).reduce(0) { $0 + (songs[$1]?.size ?? 0) } }
    var totalSize: Int64 { songs.values.reduce(0) { $0 + ($1.size ?? 0) } }
    var progress: (done: Int, total: Int, failed: Int) {
        songs.values.reduce(into: (0, 0, 0)) { $0.1 += 1; if $1.size != nil { $0.0 += 1 } else if $1.problem != nil { $0.2 += 1 } }
    }
    var isBusy: Bool { !preparing.isEmpty || songs.values.contains { $0.size == nil && $0.problem == nil } }
    /// Bytes still to come, as far as the server told.
    var left: Int64 {
        songs.reduce(0) { sum, one in
            guard one.value.size == nil, one.value.problem == nil, let size = one.value.track.part?.size else { return sum }
            return sum + Int64(Double(size) * (1 - (fractions[one.key] ?? 0)))
        }
    }
    var isWaitingForWiFi: Bool { Connection.shared.isOnline && Connection.shared.isMobile && !Self.onMobileData }
    /// Why nothing is moving right now.
    var obstacle: String? {
        guard isBusy else { return nil }
        if isPaused { return "Paused" }
        if isFull { return "Not enough free space" }
        if !Connection.shared.isOnline { return "Waiting for a connection" }
        if isWaitingForWiFi { return "Waiting for Wi-Fi" }
        return nil
    }

    var tracks: [Item] { songs.values.filter { $0.size != nil }.map(\.track) }
    /// Whether an album, artist… has anything that plays without a connection.
    func holds(_ item: Item) -> Bool { !available(in: item).isEmpty }
    private func available(in item: Item) -> Set<String> { keys(of: item).filter { songs[$0]?.size != nil } }

    // MARK: Choosing

    func add(_ item: Item) {
        guard state(of: item) == .none || state(of: item) == .failed else { return }
        if state(of: item) == .failed { retry(); return }
        preparing.insert(item.ratingKey)
        Task {
            defer { preparing.remove(item.ratingKey) }
            do {
                let found = try await LibraryStore.shared.tracks(for: item).filter { $0.part != nil }
                guard !found.isEmpty else { LibraryStore.shared.notice = "There’s nothing to download here."; return }
                let keys = register(found)
                let pack = Pack(item: item, songs: keys, seen: Set(keys))
                packs.removeAll { $0.id == pack.id }
                packs.insert(pack, at: 0)
                changed()
                warm(pack)
                if isWaitingForWiFi { LibraryStore.shared.notice = "Downloads start as soon as you’re on Wi-Fi." }
            } catch { LibraryStore.shared.notice = error.localizedDescription }
        }
    }

    /// Adds songs to the list, in order and without duplicates.
    private func register(_ tracks: [Item]) -> [String] {
        guard let client = LibraryStore.shared.client else { return [] }
        var keys: [String] = [], had = Set<String>()
        for track in tracks {
            if let known = key(track.ratingKey) {
                if had.insert(known).inserted { keys.append(known) }
                if songs[known]?.problem != nil { songs[known]?.problem = nil }
                continue
            }
            guard let original = client.cacheName(for: track), had.insert(track.ratingKey).inserted else { continue }
            let kbps = Quality.download.target(for: track)
            songs[track.ratingKey] = Song(track: track, name: original, kbps: kbps)
            for part in Self.parts(track.ratingKey) { songIndex[part] = track.ratingKey }
            keys.append(track.ratingKey)
        }
        return keys
    }

    func remove(_ item: Item) {
        let gone = keys(of: item)
        if pack(item.ratingKey) != nil {
            packs.removeAll { pack in Self.parts(item.ratingKey).contains { Self.parts(pack.id).contains($0) } }
            // Songs that other downloads need stay.
            sweep()
        } else {
            for i in packs.indices { packs[i].songs.removeAll { gone.contains($0) } }
            packs.removeAll { $0.songs.isEmpty }
            sweep()
        }
    }

    func removeAll() { packs = []; sweep() }

    /// A server was removed: its songs can't be told apart from strangers any more.
    func forget(servers: [String]) {
        let tags = Set(servers.map(MergedClient.Part.tag))
        func belongs(_ id: String) -> Bool { Self.parts(id).allSatisfy { tags.contains(String($0.prefix { $0 != "~" })) } }
        for i in packs.indices { packs[i].songs.removeAll(where: belongs) }
        packs.removeAll { $0.songs.isEmpty }
        sweep()
    }

    private func sweep() {
        let needed = Set(packs.flatMap(\.songs))
        let gone = songs.filter { !needed.contains($0.key) }
        transfers.cancel(Set(gone.keys), keepData: false)
        for (key, song) in gone {
            songs[key] = nil; fractions[key] = nil; active.remove(key); attempts[key] = nil; routes[key] = nil
            try? FileManager.default.removeItem(at: DownloadFiles.song(song.name))
        }
        isFull = false
        changed()
        let covers = Set((packs.map(\.item) + songs.values.map(\.track)).compactMap(\.thumb).map(DownloadFiles.coverName))
        Task.detached(priority: .utility) { DownloadFiles.keepCovers(covers) }
    }

    func pause(_ on: Bool) {
        isPaused = on
        UserDefaults.standard.set(on, forKey: "downloadsPaused")
        if on { transfers.cancel(nil, keepData: true); active = []; fractions = [:] } else { pump() }
    }

    func retry() {
        for key in songs.keys where songs[key]?.problem != nil { songs[key]?.problem = nil; attempts[key] = nil; routes[key] = nil }
        isFull = false
        changed()
    }

    /// Wi-Fi or mobile data, or another address of the server: running transfers start over with the new rules, from where they were.
    func rulesChanged() {
        guard isSorted else { return }
        Task { await restart(nil) }
    }

    /// The system waits for days when an address stops answering, without a word. This notices and starts over, if need be at another address.
    private func watch() {
        guard watching == nil else { return }
        watching = Task {
            defer { watching = nil }
            while !active.isEmpty {
                // Counted in looks, not in time: while the app sleeps, nothing is heard either.
                try? await Task.sleep(for: .seconds(15))
                guard obstacle == nil else { quiet = 0; silence = [:]; continue }
                quiet += 1
                // The system runs a few at once; the rest rightly waits.
                for key in active where silence[key] != nil || active.count <= 6 { silence[key, default: 0] += 1 }
                if quiet >= patience {
                    quiet = 0; patience = min(patience * 2, 20)
                    await LibraryStore.shared.reconnect()
                    await restart(active)
                } else {
                    let stuck = active.filter { silence[$0, default: 0] >= 5 }
                    guard !stuck.isEmpty else { continue }
                    for key in stuck {
                        routes[key, default: 0] += 1; attempts[key, default: 0] += 1
                        if attempts[key]! >= 8 { songs[key]?.problem = "The server stopped sending it." }
                    }
                    save()
                    await restart(stuck)
                }
            }
        }
    }

    /// Nil: everything. They count as active until they've really stopped, so nothing starts beside them.
    private func restart(_ some: Set<String>?) async {
        let keys = some ?? active
        await transfers.stop(some)
        try? await Task.sleep(for: .milliseconds(400))
        active.subtract(keys)
        for key in keys { silence[key] = nil; fractions[key] = nil }
        pump()
    }

    /// What broken-off transfers left behind.
    private func tidy() {
        guard active.isEmpty, !isBusy else { return }
        transfers.forgetPartial()
        Task.detached(priority: .utility) { DownloadFiles.removeLeftovers() }
    }

    /// After the server moved to another address.
    func addressesChanged() {
        guard isSorted else { return }
        Task {
            let hosts = await transfers.hosts()
            // Those that are getting something right now keep going.
            let old = active.filter { key in
                guard let host = hosts[key], let song = songs[key], let new = request(for: song, key: key)?.url?.host() else { return false }
                return host != new && silence[key] != 0
            }
            if old.isEmpty { pump() } else { await restart(old) }
        }
    }

    private struct Kept: Codable { var songs: [String: Song]; var packs: [Pack] }
    private func save() {
        saving?.cancel()
        saving = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            writeList()
        }
    }
    private func writeList() { if let data = try? JSONEncoder().encode(Kept(songs: songs, packs: packs)) { try? data.write(to: DownloadFiles.list, options: .atomic) } }
    private func changed() {
        reindex(); save(); pump()
        LibraryStore.shared.downloadsChanged()
    }

    // MARK: Transferring

    private func request(for song: Song, key: String) -> URLRequest? {
        guard let client = LibraryStore.shared.client, let item = client.audioItem(for: song.track, id: UUID()) else { return nil }
        let ways = [item.url] + item.others
        guard !ways.isEmpty else { return nil }
        var request = URLRequest(url: ways[(routes[key] ?? 0) % ways.count])
        for (name, value) in item.headers { request.setValue(value, forHTTPHeaderField: name) }
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        request.allowsCellularAccess = Self.onMobileData
        request.allowsExpensiveNetworkAccess = Self.onMobileData
        request.allowsConstrainedNetworkAccess = Self.onMobileData
        return request
    }

    /// Hands the system as much as is sensible at once: it works through that on its own, with the app closed too.
    func pump() {
        guard isSorted, !isPaused, !isFull, LibraryStore.shared.client != nil else { return }
        let room = 300 - active.count
        guard room > 0 else { return }
        // In the order things were added, album after album.
        let waiting = packs.reversed().flatMap(\.songs).filter { key in
            guard !active.contains(key), let song = songs[key] else { return false }
            return song.size == nil && song.problem == nil
        }
        guard !waiting.isEmpty else { return }
        guard Storage.free > 400_000_000 else {
            isFull = true
            LibraryStore.shared.notice = "There isn’t enough free space to go on downloading."
            return
        }
        for key in waiting.prefix(room) {
            guard !active.contains(key), let song = songs[key] else { continue }
            // Played before: it only has to move.
            if DownloadFiles.adopt(song.name) { finished(key, size: DownloadFiles.size(song.name)); continue }
            guard let request = request(for: song, key: key) else { continue }
            active.insert(key)
            transfers.start(request, key: key, file: AudioCache.fileName(song.name), expected: song.track.part?.size)
        }
        watch()
    }

    private func finished(_ key: String, size: Int64) {
        active.remove(key); fractions[key] = nil; attempts[key] = nil; silence[key] = nil; quiet = 0; patience = 3
        // One that was here already isn't news.
        guard let song = songs[key], song.size == nil else { return }
        songs[key]?.size = size
        songs[key]?.problem = nil
        save()
        shrink()
        tidy()
        LibraryStore.shared.downloadsChanged()
        if !isBusy, let last = packs.first { LibraryStore.shared.notice = packs.count == 1 || progress.total == last.songs.count ? "“\(last.item.title)” is downloaded" : "All downloads are finished" }
    }

    /// One after the other, while the app is running. Until then the original plays.
    private func shrink() {
        guard shrinking == nil else { return }
        shrinking = Task {
            defer { shrinking = nil }
            while let (key, song) = songs.first(where: { $0.value.isWaitingToShrink }), let kbps = song.kbps {
                let name = "\(song.name)|aac-\(kbps)"
                let size = await Task.detached(priority: .utility) { try? Shrinker.shrink(song.name, to: name, kbps: kbps) }.value
                guard songs[key] != nil else { try? FileManager.default.removeItem(at: DownloadFiles.song(name)); continue }
                if let size, size < song.size ?? 0 {
                    songs[key]?.name = name; songs[key]?.size = size
                    writeList()
                    try? FileManager.default.removeItem(at: DownloadFiles.song(song.name))
                } else {
                    // It stays as it came.
                    try? FileManager.default.removeItem(at: DownloadFiles.song(name))
                    songs[key]?.kbps = nil
                    save()
                }
            }
        }
    }

    private func handle(_ event: Transfers.Event) {
        switch event {
        case .progress(let new): for (key, fraction) in new where active.contains(key) { fractions[key] = fraction; silence[key] = 0; quiet = 0; patience = 3 }
        case .finished(let key, let size): finished(key, size: size); pump()
        case .failed(let key, let problem, let wrongWay):
            active.remove(key); fractions[key] = nil; silence[key] = nil
            guard songs[key]?.size == nil, songs[key] != nil else { return }
            if Storage.free < 400_000_000 { isFull = true; return }
            if wrongWay { routes[key, default: 0] += 1 }
            let tries = (attempts[key] ?? 0) + 1
            attempts[key] = tries
            if tries >= 8 { songs[key]?.problem = problem; save(); return }
            // Another address right away; the same one after a break.
            Task { try? await Task.sleep(for: .seconds(wrongWay && tries < 3 ? 0.1 : min(pow(2, Double(tries)), 30))); pump() }
        case .allDelivered: writeList(); pump()
        }
    }

    // MARK: Pages, covers and lyrics

    /// Keeps what the pages of these songs need, so they open without a connection.
    private func warm(_ pack: Pack) {
        toWarm.append(pack)
        guard warming == nil else { return }
        warming = Task {
            while !toWarm.isEmpty {
                let pack = toWarm.removeFirst()
                guard let client = LibraryStore.shared.client, let library = LibraryStore.shared.library else { break }
                let tracks = pack.songs.compactMap { songs[$0]?.track }
                await Self.keepCovers((([pack.item] + tracks).compactMap(\.thumb)), client)
                var albums: [String] = [], artists: [(String, String)] = []
                for track in tracks {
                    if let id = track.parentRatingKey, !albums.contains(id) { albums.append(id) }
                    if let id = track.grandparentRatingKey, !artists.contains(where: { $0.0 == id }) { artists.append((id, track.grandparentTitle ?? "")) }
                }
                for id in albums {
                    let full = LibraryStore.shared.albums?.first { Autoplay.same($0.ratingKey, id) }?.ratingKey ?? id
                    _ = try? await client.item(full); _ = try? await client.tracks(ofAlbum: full)
                }
                for (id, name) in artists {
                    let artist = try? await client.item(id)
                    _ = try? await client.albums(ofArtist: id, library: library.id); _ = try? await client.tracks(ofArtist: id, library: library.id); _ = try? await client.appearances(of: name, id: id, library: library.id)
                    if let thumb = artist?.thumb { await Self.keepCovers([thumb], client) }
                }
                if pack.item.kind == .playlist { _ = try? await client.tracks(ofPlaylist: pack.item.ratingKey) }
                if pack.item.kind == .collection { _ = try? await client.collectionItems(pack.item.ratingKey) }
                for track in tracks where songs[track.ratingKey] != nil {
                    _ = await LyricsProvider.shared.lyrics(for: TrackInfo(title: track.title, artist: track.artistName, album: track.albumName, duration: track.seconds, bundle: nil))
                    // The lyrics sites are free; no reason to hurry them.
                    try? await Task.sleep(for: .milliseconds(300))
                }
            }
            warming = nil
        }
    }

    private nonisolated static func keepCovers(_ paths: [String], _ client: any MusicClient) async {
        for path in Set(paths) where !DownloadFiles.hasCover(path) {
            guard let request = client.imageRequest(path, size: 1000), let (data, response) = try? await HTTP.session.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200 else { continue }
            try? data.write(to: DownloadFiles.cover(path), options: .atomic)
        }
    }

    /// Playlists, artists and collections grow: new songs are fetched too.
    func lookForNews() {
        let due = packs.filter { [.playlist, .artist, .collection].contains($0.item.kind) && Date().timeIntervalSince($0.checked) > 3 * 3600 }
        guard !due.isEmpty else { return }
        Task {
            for old in due {
                guard let found = try? await LibraryStore.shared.tracks(for: old.item).filter({ $0.part != nil }), !found.isEmpty, let i = packs.firstIndex(where: { $0.id == old.id }) else { continue }
                let keys = register(found), removed = packs[i].seen.subtracting(packs[i].songs)
                let new = keys.filter { !packs[i].seen.contains($0) }
                packs[i].songs = keys.filter { !removed.contains($0) }
                packs[i].seen.formUnion(keys)
                packs[i].checked = Date()
                if !new.isEmpty { var part = packs[i]; part.songs = new; warm(part) }
            }
            sweep()
        }
    }
}

/// Where everything is. Safe to ask from any thread.
enum DownloadFiles {
    static let directory = Storage.folder("Downloads")
    static let covers = Storage.folder("Downloads/Covers")
    static let list = directory.appendingPathComponent("downloads.json")

    static func song(_ name: String) -> URL { directory.appendingPathComponent(AudioCache.fileName(name)) }
    static func has(_ name: String) -> Bool { FileManager.default.fileExists(atPath: song(name).path) }
    static func size(_ name: String) -> Int64 { Int64((try? song(name).resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }

    /// Takes a song from the cache of played songs.
    static func adopt(_ name: String) -> Bool {
        if has(name) { return true }
        let cached = AudioCache.directory.appendingPathComponent(AudioCache.fileName(name))
        guard FileManager.default.fileExists(atPath: cached.path) else { return false }
        return (try? FileManager.default.moveItem(at: cached, to: song(name))) != nil
    }

    static func sizes() -> [String: Int64] {
        var all: [String: Int64] = [:]
        for url in (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])) ?? [] where url.pathExtension.isEmpty {
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]), values.isRegularFile == true else { continue }
            all[url.lastPathComponent] = Int64(values.fileSize ?? 0)
        }
        return all
    }

    /// The system keeps pieces of cancelled transfers for good.
    static func removeLeftovers() {
        guard let id = Bundle.main.bundleIdentifier, let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return }
        let folder = caches.appendingPathComponent("com.apple.nsurlsessiond/Downloads/\(id)")
        for url in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] where url.lastPathComponent.hasPrefix("CFNetworkDownload_") {
            guard let changed = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, changed.timeIntervalSinceNow < -600 else { continue }
            try? FileManager.default.removeItem(at: url)
        }
    }

    static func coverName(_ path: String) -> String { AudioCache.fileName(path) }
    static func cover(_ path: String) -> URL { covers.appendingPathComponent(coverName(path)) }
    static func hasCover(_ path: String) -> Bool { FileManager.default.fileExists(atPath: cover(path).path) }
    static func keepCovers(_ wanted: Set<String>) {
        for url in (try? FileManager.default.contentsOfDirectory(at: covers, includingPropertiesForKeys: nil)) ?? [] where !wanted.contains(url.lastPathComponent) { try? FileManager.default.removeItem(at: url) }
    }
}

/// The system's background downloads. Its callbacks arrive on their own queue.
final class Transfers: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    enum Event: Sendable {
        case progress([String: Double]), finished(String, Int64), allDelivered
        /// `wrongWay`: the server answered, but not with the file. Another address may have it.
        case failed(String, String, wrongWay: Bool)
    }
    var onEvent: (@Sendable (Event) -> Void)?
    static let identifier = "app.viebomatics.downloads" + (AppInfo.isDemo ? ".demo" : "")
    /// iOS wakes the app with this when everything has arrived, and wants to hear back.
    @MainActor static var woken: (() -> Void)?

    private let lock = NSLock()
    private var partial: [String: Data] = [:]
    private var fractions: [String: Double] = [:]
    private var reported = Date.distantPast
    private var quiet: Set<Int> = []
    private var session: URLSession!

    override init() {
        super.init()
        let config = URLSessionConfiguration.background(withIdentifier: Self.identifier)
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = true
        config.httpMaximumConnectionsPerHost = 8
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 7 * 24 * 3600
        config.urlCache = nil
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        session = URLSession(configuration: config, delegate: self, delegateQueue: queue)
    }

    private struct Label: Codable { var key: String; var file: String; var expected: Int64? }
    private func label(_ task: URLSessionTask) -> Label? { task.taskDescription.flatMap { try? JSONDecoder().decode(Label.self, from: Data($0.utf8)) } }

    func start(_ request: URLRequest, key: String, file: String, expected: Int64?) {
        // Carry on where it stopped, if it's still the same address and the same rules.
        let data = lock.withLock { partial.removeValue(forKey: key + "|" + (request.url?.absoluteString ?? "") + "|\(request.allowsCellularAccess)") }
        let task = data.map(session.downloadTask(withResumeData:)) ?? session.downloadTask(with: request)
        task.taskDescription = (try? JSONEncoder().encode(Label(key: key, file: file, expected: expected))).map { String(decoding: $0, as: UTF8.self) }
        if let expected { task.countOfBytesClientExpectsToReceive = expected }
        task.priority = URLSessionTask.highPriority
        task.resume()
    }

    /// Ends everything but one transfer, the furthest along, for each of these. Tells which of them are on their way.
    func keepOnly(_ wanted: Set<String>) async -> Set<String> {
        var kept = Set<String>()
        for task in await session.allTasks.sorted(by: { $0.countOfBytesReceived > $1.countOfBytesReceived }) where task.state == .running || task.state == .suspended {
            if let key = label(task)?.key, wanted.contains(key), kept.insert(key).inserted { continue }
            _ = lock.withLock { quiet.insert(task.taskIdentifier) }
            task.cancel()
        }
        return kept
    }

    /// Nil stops everything. What arrived so far is used again.
    func stop(_ keys: Set<String>?) async {
        for task in await session.allTasks {
            guard let label = label(task), keys?.contains(label.key) ?? true, let download = task as? URLSessionDownloadTask else { continue }
            _ = lock.withLock { quiet.insert(task.taskIdentifier) }
            download.cancel { data in if let data { self.remember(data, label.key, task) } }
        }
    }
    func hosts() async -> [String: String] {
        await session.allTasks.reduce(into: [:]) { all, task in if let key = label(task)?.key, let host = task.originalRequest?.url?.host() { all[key] = host } }
    }
    func forgetPartial() { lock.withLock { partial = [:] } }

    /// Nil cancels everything.
    func cancel(_ keys: Set<String>?, keepData: Bool) {
        if keys?.isEmpty == true { return }
        session.getAllTasks { [self] tasks in
            for task in tasks {
                guard let label = label(task), keys?.contains(label.key) ?? true else { continue }
                _ = lock.withLock { quiet.insert(task.taskIdentifier) }
                if keepData, let download = task as? URLSessionDownloadTask {
                    download.cancel { data in if let data { self.remember(data, label.key, task) } }
                } else { task.cancel() }
            }
        }
    }

    private func remember(_ data: Data, _ key: String, _ task: URLSessionTask) {
        guard let request = task.originalRequest else { return }
        lock.withLock { partial[key + "|" + (request.url?.absoluteString ?? "") + "|\(request.allowsCellularAccess)"] = data }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let label = label(downloadTask) else { return }
        let total = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : label.expected ?? 0
        let news: [String: Double]? = lock.withLock {
            fractions[label.key] = total > 0 ? min(Double(totalBytesWritten) / Double(total), 1) : 0.5
            guard Date().timeIntervalSince(reported) > 0.4 else { return nil }
            reported = Date()
            defer { fractions = [:] }
            return fractions
        }
        if let news { onEvent?(.progress(news)) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let label = label(downloadTask), let http = downloadTask.response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return }
        let size = Int64((try? location.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        // An error page or half a file isn't a song.
        guard size > 4096, http.mimeType?.hasPrefix("text/") != true, http.expectedContentLength <= 0 || http.statusCode == 206 || size >= http.expectedContentLength else { return }
        let target = DownloadFiles.directory.appendingPathComponent(label.file)
        try? FileManager.default.removeItem(at: target)
        do {
            try FileManager.default.moveItem(at: location, to: target)
            // Readable while the phone is locked, so music goes on.
            #if os(iOS)
            try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: target.path)
            #endif
            onEvent?(.finished(label.key, size))
            _ = lock.withLock { quiet.insert(downloadTask.taskIdentifier) }
        } catch {}
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let label = label(task) else { return }
        // Finished or cancelled on purpose: nothing to report.
        if lock.withLock({ quiet.remove(task.taskIdentifier) }) != nil { return }
        if let error = error as NSError? {
            if let data = error.userInfo[NSURLSessionDownloadTaskResumeData] as? Data { remember(data, label.key, task) }
            onEvent?(.failed(label.key, error.localizedDescription, wrongWay: false))
        } else {
            let status = (task.response as? HTTPURLResponse)?.statusCode ?? 0
            onEvent?(.failed(label.key, (200..<300).contains(status) ? "The file didn’t arrive completely." : "The server answered with error \(status).", wrongWay: true))
        }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        onEvent?(.allDelivered)
        Task { @MainActor in
            // After the list has been written.
            try? await Task.sleep(for: .milliseconds(600))
            Self.woken?(); Self.woken = nil
        }
    }
}
