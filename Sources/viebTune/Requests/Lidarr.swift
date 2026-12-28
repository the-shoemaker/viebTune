#if !STORE
import Foundation
import ImageIO
import UserNotifications
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Lidarr, if you have one: finds music that isn't on your server yet and fetches it there.
/// Your server picks it up from the music folder like everything else.
@MainActor @Observable
final class Lidarr {
    static let shared = Lidarr()

    struct Profile: Identifiable, Hashable { let id: Int; let name: String }
    struct Folder: Identifiable, Hashable { let id: Int; let path: String; let quality: Int?; let metadata: Int? }

    enum State: Equatable {
        case off, checking, connected(String), failed(String)
        /// Something in front of Lidarr, like Cloudflare Access, wants you to sign in in a browser first.
        case needsSignIn
    }

    /// An album or artist as Lidarr knows it from MusicBrainz.
    struct Found: Identifiable, Hashable, Sendable {
        enum Kind: Sendable { case album, artist }
        let kind: Kind
        /// MusicBrainz's id.
        let id: String
        let title: String, artist: String, year: String?, type: String?
        /// Where its picture may be, best first.
        let covers: [URL]
        /// Set when it's in Lidarr already.
        let lidarrID: Int?
        let monitored: Bool
        let have: Int, total: Int
        /// As Lidarr sent it: what goes back when asking for it.
        let raw: Data
    }

    /// What a request button says.
    enum Progress: Equatable { case none, asking, requested, downloading(Double), done, failed }

    private(set) var address = ""
    private(set) var state = State.off
    private(set) var folders: [Folder] = []
    private(set) var qualities: [Profile] = []
    private(set) var metadatas: [Profile] = []
    /// Asked for here, so buttons say so at once, before Lidarr has caught up.
    private(set) var progress: [String: Progress] = [:]
    /// Album ids in Lidarr and how far their downloads are, 0…1.
    private(set) var queue: [Int: Double] = [:]
    /// Lidarr's ids for what was added from here.
    private(set) var added: [String: Int] = [:]
    /// Album ids whose download has finished since they were seen in the queue.
    private(set) var finished: Set<Int> = []
    private(set) var lastError: String?
    /// What was asked for from here, newest first, and when it arrived in your library.
    private(set) var records: [Record] = []
    /// What Lidarr is downloading, and what it's still looking for.
    private(set) var downloading: [Entry] = []
    private(set) var wanted: [Entry] = []
    /// Until when the bell has been looked at.
    var seen: Date { didSet { defaults.set(seen.timeIntervalSince1970, forKey: "activitySeen") } }
    /// Until when What's New was cleared: what arrived or was added before stays out of it, so what's there is what changed since.
    var cleared: Date { didSet { defaults.set(cleared.timeIntervalSince1970, forKey: "activityCleared") } }
    func clearActivity() { cleared = .now; seen = .now }

    struct Record: Codable, Identifiable, Hashable {
        enum Kind: String, Codable { case album, artist }
        let id: String
        let kind: Kind
        let title: String, artist: String, year: String?
        var covers: [URL]
        var lidarrID: Int?
        let asked: Date
        var arrived: Date?
    }

    /// An album in Lidarr's queue or on its list of missing ones.
    struct Entry: Identifiable, Hashable {
        let id: Int
        let title: String, artist: String, year: String?
        let covers: [URL]
        /// 0…1 while downloading.
        var share: Double?
        var note: String
    }

    var folderPath: String { didSet { if !AppInfo.isDemo { defaults.set(folderPath, forKey: "lidarrFolder") } } }
    /// 0: the music folder's own default.
    var qualityID: Int { didSet { if !AppInfo.isDemo { defaults.set(qualityID, forKey: "lidarrQuality") } } }
    var metadataID: Int { didSet { if !AppInfo.isDemo { defaults.set(metadataID, forKey: "lidarrMetadata") } } }

    private var key: String?
    /// What the browser got past Cloudflare with: its cookies, and how it named itself, which a pass is tied to.
    private var pass: String?
    private var agent: String?
    private let defaults = UserDefaults.standard
    private static let keyName = AppInfo.isDemo ? "lidarr-demo" : "lidarr"
    private static let passName = AppInfo.isDemo ? "lidarr-pass-demo" : "lidarr-pass"
    private static let tokenName = AppInfo.isDemo ? "lidarr-token-demo" : "lidarr-token"
    /// A Cloudflare Access service token: lets the app through without a browser.
    private var token: (id: String, secret: String)?
    var hasToken: Bool { token != nil }
    private static let recordsFile = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent(AppInfo.folder, isDirectory: true).appendingPathComponent("requests.json")

    var isOn: Bool { !address.isEmpty && key != nil }
    var isConnected: Bool { if case .connected = state { true } else { false } }

    private init() {
        folderPath = defaults.string(forKey: "lidarrFolder") ?? ""
        let seenAt = defaults.double(forKey: "activitySeen")
        seen = seenAt > 0 ? Date(timeIntervalSince1970: seenAt) : .now
        cleared = Date(timeIntervalSince1970: defaults.double(forKey: "activityCleared"))
        records = Storage.read([Record].self, Self.recordsFile) ?? []
        qualityID = defaults.integer(forKey: "lidarrQuality")
        metadataID = defaults.integer(forKey: "lidarrMetadata")
        // Development: VIEBTUNE_LIDARR="http://127.0.0.1:32495 key".
        if AppInfo.isDemo {
            if let both = AppInfo.env["VIEBTUNE_LIDARR"]?.split(separator: " "), both.count == 2 { address = String(both[0]); key = String(both[1]) }
        } else {
            address = defaults.string(forKey: "lidarrAddress") ?? ""
            key = address.isEmpty ? nil : Keychain.read(Self.keyName)
        }
        pass = address.isEmpty ? nil : Keychain.read(Self.passName)
        agent = defaults.string(forKey: "lidarrAgent")
        if let both = Keychain.read(Self.tokenName)?.split(separator: "\n", maxSplits: 1), both.count == 2 { token = (String(both[0]), String(both[1])) }
        // Versions before this one kept Lidarr's key in the address of its pictures.
        for i in records.indices where records[i].covers.contains(where: { $0.query?.contains("apikey=") == true }) {
            records[i].covers = records[i].covers.map { url in
                guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false), parts.queryItems?.contains(where: { $0.name == "apikey" }) == true else { return url }
                parts.queryItems = parts.queryItems.flatMap { let left = $0.filter { $0.name != "apikey" }; return left.isEmpty ? nil : left }
                return parts.url ?? url
            }
        }
        if isOn { Task { await refresh() } }
    }

    // MARK: Connecting

    /// Tries what was typed: "192.168.1.5", "lidarr.example.com", "http://nas:8686/lidarr".
    func connect(_ typed: String, key typedKey: String) async {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let newKey = typedKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !newKey.isEmpty else { return }
        var tries: [String] = [], isPublic = false
        if text.contains("://") { tries = [text] } else {
            let hasPort = text.split(separator: "/").first?.contains(":") == true
            // A name like lidarr.example.com is usually behind a proxy with encryption; an address in the house isn't.
            let host = String(text.split(separator: "/").first ?? "")
            let local = HTTP.isLocal(host.split(separator: ":").first.map(String.init) ?? host)
            // The key goes along with every try, so never without encryption to somewhere out there, unless "http://" was typed.
            tries = !local ? ["https://\(text)"] : hasPort ? ["http://\(text)", "https://\(text)"] : ["http://\(text):8686", "https://\(text)", "http://\(text)"]
            isPublic = !local
        }
        state = .checking
        var why: String?
        for base in tries {
            do {
                let status = try await call("GET", "/api/v1/system/status", base: base, key: newKey, timeout: 6)
                guard let info = try? JSONSerialization.jsonObject(with: status) as? [String: Any], (info["appName"] as? String)?.lowercased() == "lidarr" else { why = say("That’s not Lidarr."); continue }
                address = base; key = newKey
                if !AppInfo.isDemo { defaults.set(base, forKey: "lidarrAddress"); Keychain.write(newKey, Self.keyName) }
                state = .connected(info["version"] as? String ?? "")
                await loadChoices()
                return
            } catch Problem.status(401) {
                why = say("Lidarr doesn’t accept this API key."); break
            } catch Problem.gate {
                // Kept, so signing in in the browser is all that's left.
                address = base; key = newKey
                if !AppInfo.isDemo { defaults.set(base, forKey: "lidarrAddress"); Keychain.write(newKey, Self.keyName) }
                state = .needsSignIn
                return
            } catch {}
        }
        state = .failed(why ?? say("Lidarr can’t be reached at this address.") + (isPublic ? " " + say("If it only answers without encryption, type http:// in front.") : ""))
    }

    func disconnect() {
        if !AppInfo.isDemo { defaults.removeObject(forKey: "lidarrAddress"); Keychain.write(nil, Self.keyName) }
        Keychain.write(nil, Self.passName); defaults.removeObject(forKey: "lidarrAgent"); Keychain.write(nil, Self.tokenName)
        address = ""; key = nil; pass = nil; agent = nil; token = nil; state = .off
        LidarrSignIn.forget()
        downloading = []; wanted = []
        folders = []; qualities = []; metadatas = []; progress = [:]; queue = [:]; added = [:]; finished = []
    }

    /// Whether it's still there, and its folders and profiles.
    func refresh() async {
        guard isOn else { return }
        if !isConnected { state = .checking }
        do {
            let status = try await call("GET", "/api/v1/system/status", timeout: 8)
            let info = try? JSONSerialization.jsonObject(with: status) as? [String: Any]
            state = .connected(info?["version"] as? String ?? "")
            await loadChoices()
        } catch Problem.status(401) {
            state = .failed(say("Lidarr doesn’t accept the API key anymore."))
        } catch Problem.gate {
            state = .needsSignIn
        } catch {
            state = .failed(say("Lidarr can’t be reached right now."))
        }
    }

    private func loadChoices() async {
        func list(_ path: String) async -> [[String: Any]] {
            guard let data = try? await call("GET", path) else { return [] }
            return (try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]) ?? []
        }
        folders = await list("/api/v1/rootfolder").compactMap { f in
            guard let id = f["id"] as? Int, let path = f["path"] as? String else { return nil }
            return Folder(id: id, path: path, quality: f["defaultQualityProfileId"] as? Int, metadata: f["defaultMetadataProfileId"] as? Int)
        }
        qualities = await list("/api/v1/qualityprofile").compactMap { p in (p["id"] as? Int).map { Profile(id: $0, name: p["name"] as? String ?? "\($0)") } }
        metadatas = await list("/api/v1/metadataprofile").compactMap { p in (p["id"] as? Int).map { Profile(id: $0, name: p["name"] as? String ?? "\($0)") } }
        if !folders.contains(where: { $0.path == folderPath }) { folderPath = folders.first?.path ?? "" }
        if qualityID != 0, !qualities.contains(where: { $0.id == qualityID }) { qualityID = 0 }
        if metadataID != 0, !metadatas.contains(where: { $0.id == metadataID }) { metadataID = 0 }
    }

    // MARK: Finding

    struct Results: Sendable { var artists: [Found] = [], albums: [Found] = []; var isEmpty: Bool { artists.isEmpty && albums.isEmpty } }

    /// What Lidarr finds for a search, without what's in your library already.
    func find(_ text: String, leavingOut library: (albums: [Item], artists: [Item])) async -> Results? {
        guard isOn, !text.isEmpty else { return nil }
        async let albums = try? call("GET", "/api/v1/album/lookup", query: [("term", text)], timeout: 20)
        async let artists = try? call("GET", "/api/v1/artist/lookup", query: [("term", text)], timeout: 20)
        let (albumData, artistData) = await (albums, artists)
        if albumData == nil, artistData == nil { return nil }
        await loadQueue()
        let base = address, key = key ?? ""
        return await Task.detached(priority: .userInitiated) {
            let haveAlbums = Set(library.albums.map { Self.plain($0.artistName) + "|" + Self.plain($0.title) })
            let haveArtists = Set(library.artists.map { Self.plain($0.title) })
            var results = Results()
            results.albums = Self.parse(albumData, as: .album, base: base).filter { !haveAlbums.contains(Self.plain($0.artist) + "|" + Self.plain($0.title)) }.prefix(16).map { $0 }
            results.artists = Self.parse(artistData, as: .artist, base: base).filter { !haveArtists.contains(Self.plain($0.title)) }.prefix(6).map { $0 }
            return results
        }.value
    }

    nonisolated private static func parse(_ data: Data?, as kind: Found.Kind, base: String) -> [Found] {
        guard let data, let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        var seen = Set<String>()
        return list.compactMap { one in
            let id = (kind == .album ? one["foreignAlbumId"] : one["foreignArtistId"]) as? String ?? ""
            guard !id.isEmpty, seen.insert(id).inserted, let raw = try? JSONSerialization.data(withJSONObject: one) else { return nil }
            let artist = (one["artist"] as? [String: Any])?["artistName"] as? String ?? one["artistName"] as? String ?? ""
            let stats = one["statistics"] as? [String: Any]
            let images = one["images"] as? [[String: Any]] ?? []
            let wanted = kind == .album ? ["cover"] : ["poster", "headshot", "fanart"]
            let image = wanted.lazy.compactMap { type in images.first { ($0["coverType"] as? String)?.lowercased() == type } }.first ?? images.first
            let covers = Self.covers(of: one, id: kind == .album ? id : nil, base: base)
            let type = one["albumType"] as? String
            return Found(kind: kind, id: id, title: (kind == .album ? one["title"] : one["artistName"]) as? String ?? "", artist: artist,
                         year: (one["releaseDate"] as? String).map { String($0.prefix(4)) }.flatMap { $0 == "0001" ? nil : $0 },
                         type: type == "Album" ? nil : type, covers: covers, lidarrID: (one["id"] as? Int).flatMap { $0 > 0 ? $0 : nil },
                         monitored: one["monitored"] as? Bool ?? false,
                         have: stats?["trackFileCount"] as? Int ?? 0, total: stats?["totalTrackCount"] as? Int ?? stats?["trackCount"] as? Int ?? 0, raw: raw)
        }
    }

    /// The Cover Art Archive's small picture of the release group first: quick, and there for nearly everything.
    /// Then whatever Lidarr names, which may be a big original or a picture of its own.
    nonisolated static func covers(of one: [String: Any], id album: String?, base: String) -> [URL] {
        var urls: [URL] = []
        if let album, album.count >= 32 { urls.append(URL(string: "https://coverartarchive.org/release-group/\(album)/front-500")!) }
        let images = one["images"] as? [[String: Any]] ?? []
        let wanted = album != nil ? ["cover"] : ["poster", "headshot", "fanart"]
        let ordered = wanted.compactMap { type in images.first { ($0["coverType"] as? String)?.lowercased() == type } } + images
        for image in ordered {
            if let remote = (image["remoteUrl"] as? String).flatMap(URL.init(string:)) { urls.append(remote) }
            if let path = image["url"] as? String, let url = path.hasPrefix("http") ? URL(string: path) : URL(string: base + path) { urls.append(url) }
        }
        var seen = Set<URL>()
        return urls.filter { seen.insert($0).inserted }
    }

    /// Lowercase, without accents, spaces or punctuation: "Sgt. Pepper’s" and "sgt peppers" are the same.
    nonisolated static func plain(_ text: String) -> String {
        String(text.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil).unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }

    /// Whether anything asked for here is still on its way.
    var waits: Bool { added.values.contains { !finished.contains($0) } }

    func loadQueue() async {
        guard let data = try? await call("GET", "/api/v1/queue", query: [("pageSize", "200")]),
              let page = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let records = page["records"] as? [[String: Any]] else { return }
        var now: [Int: Double] = [:]
        for record in records {
            guard let album = record["albumId"] as? Int else { continue }
            let size = record["size"] as? Double ?? 0, left = record["sizeleft"] as? Double ?? 0
            now[album] = max(now[album] ?? 0, size > 0 ? 1 - left / size : 0)
        }
        finished.formUnion(queue.keys.filter { now[$0] == nil })
        queue = now
    }

    /// Where it stands, as far as this app knows.
    func progress(of found: Found) -> Progress {
        if let known = progress[found.id], known != .requested { return known }
        if let id = found.lidarrID ?? added[found.id] {
            if let share = queue[id] { return .downloading(share) }
            if finished.contains(id) { return .done }
            if found.total > 0, found.have >= found.total { return .done }
            if found.monitored { return .requested }
        }
        return progress[found.id] ?? .none
    }

    func clearError() { lastError = nil }

    // MARK: Keeping track

    private func remember(_ found: Found) {
        records.removeAll { $0.id == found.id }
        records.insert(Record(id: found.id, kind: found.kind == .album ? .album : .artist, title: found.title, artist: found.artist, year: found.year,
                              covers: found.covers, lidarrID: found.lidarrID ?? added[found.id], asked: .now), at: 0)
        save()
        // Asked once, the first time something is requested: so it can say when it's there.
        if !AppInfo.isDemo { AppScreens.askAboutArrivals() }
    }

    func forget(_ record: Record) { records.removeAll { $0.id == record.id }; save() }
    /// What has arrived drops off the list: it's in the library now.
    func forgetArrived() { records.removeAll { $0.arrived != nil }; save() }

    private func save() {
        try? FileManager.default.createDirectory(at: Self.recordsFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(records).write(to: Self.recordsFile, options: .atomic)
    }

    /// Requests that have reached your library: noted once, with a notification.
    func checkArrivals(albums: [Item], artists: [Item]) {
        let haveAlbums = Set(albums.map { Self.plain($0.artistName) + "|" + Self.plain($0.title) })
        let haveArtists = Set(artists.map { Self.plain($0.title) })
        var changed = false
        for i in records.indices where records[i].arrived == nil {
            let record = records[i]
            let there = record.kind == .album ? haveAlbums.contains(Self.plain(record.artist) + "|" + Self.plain(record.title)) : haveArtists.contains(Self.plain(record.title))
            guard there else { continue }
            records[i].arrived = .now; changed = true
            let note = UNMutableNotificationContent()
            note.title = record.title
            note.body = record.kind == .album ? say("\(record.artist): now in your library.") : say("Now in your library.")
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "arrived-" + record.id, content: note, trigger: nil))
        }
        if changed { save() }
    }

    /// What's new since the bell was last opened.
    func unseen(newAlbums: [Item]) -> Int {
        records.filter { ($0.arrived ?? .distantPast) > seen }.count + newAlbums.filter { Double($0.addedAt ?? 0) > seen.timeIntervalSince1970 }.count
    }

    /// The queue and the missing list, with their albums.
    func loadActivity() async {
        guard isOn, isConnected || state == .checking else { return }
        let base = address, key = key ?? ""
        func entry(_ album: [String: Any], share: Double?, note: String) -> Entry? {
            guard let id = album["id"] as? Int else { return nil }
            return Entry(id: id, title: album["title"] as? String ?? "", artist: (album["artist"] as? [String: Any])?["artistName"] as? String ?? "",
                         year: (album["releaseDate"] as? String).map { String($0.prefix(4)) }.flatMap { $0 == "0001" ? nil : $0 },
                         covers: Self.covers(of: album, id: album["foreignAlbumId"] as? String, base: base), share: share, note: note)
        }
        if let data = try? await call("GET", "/api/v1/queue", query: [("pageSize", "200"), ("includeAlbum", "true"), ("includeArtist", "true")]),
           let page = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let rows = page["records"] as? [[String: Any]] {
            var byAlbum: [Int: Entry] = [:], order: [Int] = []
            var shares: [Int: Double] = [:]
            for row in rows {
                guard var album = row["album"] as? [String: Any], let id = row["albumId"] as? Int else { continue }
                if album["artist"] == nil, let artist = row["artist"] { album["artist"] = artist }
                let size = row["size"] as? Double ?? 0, left = row["sizeleft"] as? Double ?? 0
                let share = size > 0 ? 1 - left / size : 0
                shares[id] = max(shares[id] ?? 0, share)
                let state = (row["trackedDownloadState"] as? String ?? row["status"] as? String ?? "").lowercased()
                let note = state.contains("import") ? say("Putting it in your music folder") : state.contains("warn") || state.contains("fail") ? say("Stuck, see Lidarr") : state.contains("queue") || state.contains("delay") ? say("Waiting to download") : say("Downloading")
                if byAlbum[id] == nil, let one = entry(album, share: share, note: note) { byAlbum[id] = one; order.append(id) }
                byAlbum[id]?.share = shares[id]
            }
            finished.formUnion(queue.keys.filter { shares[$0] == nil })
            queue = shares
            downloading = order.compactMap { byAlbum[$0] }
        }
        if let data = try? await call("GET", "/api/v1/wanted/missing", query: [("pageSize", "100"), ("includeArtist", "true"), ("monitored", "true"), ("sortKey", "albums.releaseDate"), ("sortDirection", "descending")]),
           let page = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let rows = page["records"] as? [[String: Any]] {
            let busy = Set(downloading.map(\.id))
            wanted = rows.compactMap { entry($0, share: nil, note: say("Looking for a release")) }.filter { !busy.contains($0.id) }
        }
    }

    /// Asks Lidarr to look again for something it hasn't found.
    func searchAgain(_ entry: Entry) async {
        _ = try? await call("POST", "/api/v1/command", body: ["name": "AlbumSearch", "albumIds": [entry.id]])
        Haptics.tick()
    }

    // MARK: Pictures

    @ObservationIgnored private var pictures = NSCache<NSURL, PlatformImage>()

    /// The first of these that loads. From Lidarr itself with its key and pass, from elsewhere as it is.
    func picture(_ urls: [URL]) async -> PlatformImage? {
        for url in urls {
            if let kept = pictures.object(forKey: url as NSURL) { return kept }
        }
        let host = URL(string: address)?.host
        for url in urls {
            let file = "request|" + url.absoluteString
            if let data = PictureFiles.read(file), let image = await Task.detached(priority: .utility, operation: { Self.decode(data) }).value { pictures.setObject(image, forKey: url as NSURL); return image }
            var request = URLRequest(url: url, timeoutInterval: 12)
            if url.host == host {
                request.setValue(key ?? "", forHTTPHeaderField: "X-Api-Key")
                if let pass { request.setValue(pass, forHTTPHeaderField: "Cookie"); request.httpShouldHandleCookies = false }
                if let agent { request.setValue(agent, forHTTPHeaderField: "User-Agent") }
                if let token { request.setValue(token.id, forHTTPHeaderField: "CF-Access-Client-Id"); request.setValue(token.secret, forHTTPHeaderField: "CF-Access-Client-Secret") }
            }
            guard let (data, response) = try? await HTTP.session.data(for: request), ((response as? HTTPURLResponse)?.statusCode ?? 0) < 300,
                  let image = await Task.detached(priority: .utility, operation: { Self.decode(data) }).value else { continue }
            pictures.setObject(image, forKey: url as NSURL)
            PictureFiles.write(data, file)
            return image
        }
        return nil
    }

    /// Made small once, off the main thread: some originals are thousands of pixels wide.
    nonisolated private static func decode(_ data: Data) -> PlatformImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 600, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else { return nil }
        #if os(macOS)
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        #else
        return UIImage(cgImage: image)
        #endif
    }

    // MARK: Service token

    func useToken(id: String, secret: String) async {
        let id = id.trimmingCharacters(in: .whitespacesAndNewlines), secret = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty, !secret.isEmpty else { return }
        token = (id, secret)
        Keychain.write(id + "\n" + secret, Self.tokenName)
        state = .checking
        await refresh()
        if state == .needsSignIn { lastTokenFailed = true }
    }
    var lastTokenFailed = false

    // MARK: Asking for it

    /// An album: just that one. An artist: everything by them, and what comes out later.
    func request(_ found: Found) async {
        progress[found.id] = .asking
        lastError = nil
        do {
            switch (found.kind, found.lidarrID) {
            case (.album, let id?):
                added[found.id] = id
                _ = try await call("PUT", "/api/v1/album/monitor", body: ["albumIds": [id], "monitored": true])
                _ = try await call("POST", "/api/v1/command", body: ["name": "AlbumSearch", "albumIds": [id]])
            case (.album, nil):
                guard var album = try JSONSerialization.jsonObject(with: found.raw) as? [String: Any] else { throw Problem.badAnswer }
                album["monitored"] = true
                album["addOptions"] = ["searchForNewAlbum": true]
                album["artist"] = settings(for: album["artist"] as? [String: Any] ?? [:], everything: false)
                let answer = try await call("POST", "/api/v1/album", body: album)
                if let id = (try? JSONSerialization.jsonObject(with: answer) as? [String: Any])?["id"] as? Int { added[found.id] = id }
            case (.artist, let id?):
                guard var artist = try JSONSerialization.jsonObject(with: found.raw) as? [String: Any] else { throw Problem.badAnswer }
                artist["monitored"] = true
                _ = try await call("PUT", "/api/v1/artist/\(id)", body: artist)
                _ = try await call("POST", "/api/v1/command", body: ["name": "ArtistSearch", "artistId": id])
            case (.artist, nil):
                guard let artist = try JSONSerialization.jsonObject(with: found.raw) as? [String: Any] else { throw Problem.badAnswer }
                _ = try await call("POST", "/api/v1/artist", body: settings(for: artist, everything: true))
            }
            progress[found.id] = .requested
            Haptics.drop()
            remember(found)
        } catch Problem.gate {
            // The shelf asks to sign in instead.
            progress[found.id] = Progress.none
        } catch {
            progress[found.id] = .failed
            lastError = (error as? Problem)?.text ?? error.localizedDescription
        }
    }

    /// Where it goes and in what quality.
    private func settings(for artist: [String: Any], everything: Bool) -> [String: Any] {
        var artist = artist
        let folder = folders.first { $0.path == folderPath } ?? folders.first
        artist["rootFolderPath"] = folder?.path ?? folderPath
        artist["qualityProfileId"] = qualityID != 0 ? qualityID : folder?.quality ?? qualities.first?.id ?? 1
        artist["metadataProfileId"] = metadataID != 0 ? metadataID : folder?.metadata ?? metadatas.first?.id ?? 1
        artist["monitored"] = true
        artist["monitorNewItems"] = everything ? "all" : "none"
        artist["addOptions"] = ["monitor": everything ? "all" : "none", "searchForMissingAlbums": everything]
        return artist
    }

    /// Back from the browser, past whatever was in front.
    func signedIn(cookies: String, agent: String) async {
        pass = cookies.isEmpty ? nil : cookies; self.agent = agent.isEmpty ? nil : agent
        Keychain.write(pass, Self.passName); defaults.set(self.agent, forKey: "lidarrAgent")
        await refresh()
    }

    // MARK: Talking to it

    enum Problem: Error {
        case status(Int), said(String), badAnswer, gate
        var text: String {
            switch self {
            case .said(let text): text
            case .status(let code): say("Lidarr answered with error \(code).")
            case .badAnswer: say("Lidarr’s answer couldn’t be read.")
            case .gate: say("Lidarr wants you to sign in again, under Settings › Requests.")
            }
        }
    }

    private func call(_ method: String, _ path: String, query: [(String, String)] = [], body: Any? = nil, base: String? = nil, key: String? = nil, timeout: TimeInterval = 15) async throws -> Data {
        guard let url = HTTP.url((base ?? address) + path, query) else { throw Problem.badAnswer }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        request.setValue(key ?? self.key ?? "", forHTTPHeaderField: "X-Api-Key")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(agent ?? "\(AppInfo.name)/\(AppInfo.version)", forHTTPHeaderField: "User-Agent")
        if let pass { request.setValue(pass, forHTTPHeaderField: "Cookie"); request.httpShouldHandleCookies = false }
        if let token { request.setValue(token.id, forHTTPHeaderField: "CF-Access-Client-Id"); request.setValue(token.secret, forHTTPHeaderField: "CF-Access-Client-Secret") }
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await HTTP.session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        // Sent somewhere else to sign in, or a page instead of an answer: Cloudflare or the like is in front.
        let type = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type") ?? ""
        if let final = response.url, final.host != url.host || final.path.hasPrefix("/cdn-cgi/") || (type.contains("text/html") && path.hasPrefix("/api/")) {
            if base == nil { state = .needsSignIn }
            throw Problem.gate
        }
        guard (200..<300).contains(status) else {
            // Lidarr explains itself: [{"errorMessage": "…"}] or {"message": "…"}.
            let said = try? JSONSerialization.jsonObject(with: data)
            if let text = ((said as? [[String: Any]])?.first?["errorMessage"] ?? (said as? [String: Any])?["message"]) as? String, status != 401 { throw Problem.said(text) }
            throw Problem.status(status)
        }
        return data
    }
}
#endif
