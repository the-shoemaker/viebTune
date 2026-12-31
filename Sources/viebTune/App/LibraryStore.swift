import Observation
import SwiftUI
#if os(macOS)
import AppKit
#endif

/// Sign-ins, the servers and what's in the libraries you've switched on, as one collection.
@MainActor @Observable
final class LibraryStore {
    static let shared = LibraryStore()

    enum Phase: Equatable { case signedOut, waitingForSignIn, connecting, ready, failed(String) }
    /// One library that's switched on.
    struct Source: Codable, Hashable { var server: String; var library: MusicLibrary }

    private(set) var phase = Phase.connecting
    /// From your Plex account and your Jellyfin sign-ins.
    var servers: [MusicServer] { plexServers + jellyfin }
    private var plexServers: [MusicServer] = []
    private var jellyfin: [MusicServer] = [] { didSet { Keychain.write(jellyfin.isEmpty ? nil : (try? JSONEncoder().encode(jellyfin)).map { String(decoding: $0, as: UTF8.self) }, "jellyfin") } }

    private(set) var sources: [Source] = [] { didSet { if !isDemo { defaults.set(try? JSONEncoder().encode(sources), forKey: "sources") } } }
    /// By server: how to reach it, what it has, and whether we're trying or failed to reach it.
    private var clients: [String: any MusicClient] = [:]
    private(set) var libraries: [String: [MusicLibrary]] = [:]
    private(set) var checking: Set<String> = []
    private(set) var unreachable: Set<String> = [] {
        didSet {
            guard unreachable != oldValue else { return }
            offlineChanged()
            if !oldValue.isSubset(of: unreachable) { Downloads.shared.pump() }
        }
    }

    /// Everything that's switched on, seen as one server with one library.
    private(set) var client: (any MusicClient)?
    private(set) var library: MusicLibrary?

    /// What's shown: without a connection only what's downloaded.
    private(set) var artists: [Item]? { didSet { names = nil } }
    @ObservationIgnored private var names: [String: Item]?
    /// For finding the people named on a song.
    var artistsByName: [String: Item] {
        if let names { return names }
        let new = Dictionary((artists ?? []).map { (MergedClient.normal($0.title), $0) }, uniquingKeysWith: { a, _ in a })
        names = new
        return new
    }
    private(set) var albums: [Item]?
    private(set) var playlists: [Item]?
    private(set) var collections: [Item]?
    /// Everything there is.
    private struct Lists { var artists: [Item]?, albums: [Item]?, playlists: [Item]?, collections: [Item]? }
    private var all = Lists() { didSet { show() } }
    private(set) var isOffline = false
    /// Chosen in the settings: act as if there were no connection.
    var offlineMode = UserDefaults.standard.bool(forKey: "offlineMode") { didSet { defaults.set(offlineMode, forKey: "offlineMode"); offlineChanged(); if !offlineMode { Task { await reconnect(); reload() } } } }
    /// Counts up when a playlist or collection changes, so open pages reload.
    private(set) var playlistRevision = 0
    /// Counts up when music was added or removed, so open pages look again.
    private(set) var libraryRevision = 0
    /// Ratings set here, until the server's own lists have them.
    private(set) var ratings: [String: Double] = [:]
    @ObservationIgnored private var ratedAt: [String: Date] = [:]
    /// Songs with a rating, as the server has them. Nil until they're known.
    private(set) var ratedSongs: [Item]? { didSet { songRatings = Dictionary((ratedSongs ?? []).map { ($0.ratingKey, $0.stars) }, uniquingKeysWith: max) } }
    @ObservationIgnored private(set) var songRatings: [String: Double] = [:]
    /// Those the server hasn't heard of yet, because it was away.
    @ObservationIgnored private var unsent: [String: Double] = [:] { didSet { if unsent != oldValue { defaults.set(unsent, forKey: isDemo ? "unsentRatings.demo" : "unsentRatings") } } }

    /// Sign-ins that have ended: "plex", or a Jellyfin server's id. What's downloaded stays, and so does everything else until you sign in again.
    private(set) var expired: Set<String> = []
    /// Why the lists couldn't be loaded, as long as there are none.
    private(set) var problem: String?

    var notice: String? { didSet { offer = nil } }
    /// A button on the notice.
    private(set) var offer: Offer?
    /// `leads`: the page in the settings it opens.
    struct Offer { let title: String; var leads: String?; let run: @MainActor () -> Void }
    func tell(_ text: String, offer title: String, leads: String? = nil, _ run: @escaping @MainActor () -> Void) { notice = text; offer = Offer(title: title, leads: leads, run: run) }

    private var token: String?
    private var signIn: Task<Void, Never>?
    private let defaults = UserDefaults.standard
    private let isDemo: Bool

    private init() {
        let env = AppInfo.env
        isDemo = env["VIEBTUNE_SERVER"] != nil
        if let urls = env["VIEBTUNE_SERVER"] {
            // Development: servers without a Plex account (scripts/dev/mock-plex.py), separated by commas.
            for (i, url) in urls.split(separator: ",").map(String.init).enumerated() {
                let demo = MusicServer(id: i == 0 ? "demo" : "demo\(i + 1)", name: i == 0 ? "Demo" : "Demo \(i + 1)", token: "demo", connections: [])
                plexServers.append(demo)
                clients[demo.id] = demo.client(at: url)
            }
        } else {
            token = Keychain.read("plex")
            if let kept = Keychain.read("jellyfin") { jellyfin = (try? JSONDecoder().decode([MusicServer].self, from: Data(kept.utf8))) ?? [] }
            sources = defaults.data(forKey: "sources").flatMap { try? JSONDecoder().decode([Source].self, from: $0) } ?? []
        }
        unsent = defaults.dictionary(forKey: isDemo ? "unsentRatings.demo" : "unsentRatings") as? [String: Double] ?? [:]
        ratings = unsent
    }

    /// Signed in: the app opens right away, and your music fills in as soon as it's there.
    var isOpen: Bool { phase == .ready || phase == .connecting && (isSignedIn || isDemo) }
    var isSignedIn: Bool { token != nil || !jellyfin.isEmpty }
    var hasPlex: Bool { token != nil || isDemo }

    func start() {
        Downloads.shared.start()
        offlineChanged()
        watchForNews()
        #if !os(watchOS)
        SettingsSync.shared.look()
        #endif
        if isDemo, AppInfo.env["VIEBTUNE_SHOW"]?.hasPrefix("welcome") == true { phase = .signedOut; DevTools.showDemo() }
        else if isDemo { if starting == nil { starting = Task { await openDemo() } } }
        else if !isSignedIn { phase = .signedOut }
        // Siri may have woken the app a moment before its window comes.
        else if phase != .ready, starting == nil {
            starting = Task {
                defer { starting = nil }
                if await restore() { if !offlineMode { await refresh() } } else { await connect() }
            }
        }
    }
    #if os(watchOS)
    /// For plex.tv/link.
    private(set) var signInCode: String?
    #endif
    @ObservationIgnored private(set) var starting: Task<Void, Never>?

    // MARK: Without a connection

    func offlineChanged() {
        let used = used
        let now = offlineMode || !Connection.shared.isOnline || (!used.isEmpty && unreachable.isSuperset(of: used))
        guard now != isOffline else { return }
        isOffline = now
        show()
        Player.shared.offlineChanged()
    }

    func downloadsChanged() { if isOffline { show() } }

    private func show() {
        #if !os(watchOS)
        // The watch only does this once somebody searches.
        defer { SongIndex.shared.warmLists(); ViebTuneShortcuts.learn(); WidgetNotes.shared.start() }
        #endif
        guard isOffline else { artists = all.artists; albums = all.albums; playlists = all.playlists; collections = all.collections; return }
        let downloads = Downloads.shared
        let songs = downloads.tracks
        let makers = Set(songs.compactMap(\.grandparentRatingKey).flatMap { $0.split(separator: "+") })
        artists = all.artists?.filter { $0.ratingKey.split(separator: "+").contains(where: makers.contains) }
        albums = all.albums?.filter(downloads.holds)
        playlists = all.playlists?.filter(downloads.holds)
        collections = all.collections?.filter(downloads.holds)
    }

    /// Puts the parts together again after anything about them changed.
    private func assemble() {
        let parts = sources.compactMap { source -> MergedClient.Part? in
            guard let client = clients[source.server] else { return nil }
            let alone = sources.filter { $0.server == source.server }.count == 1
            let server = servers.first { $0.id == source.server }?.name ?? ""
            return .init(client: client, library: source.library.id, name: alone && !server.isEmpty ? server : server.isEmpty ? source.library.title : "\(source.library.title) (\(server))", server: server)
        }
        guard !parts.isEmpty else { client = nil; library = nil; return }
        let merged = MergedClient(parts: parts, others: Array(clients.values))
        merged.learn((all.artists ?? []) + (all.albums ?? []))
        client = merged
        Player.shared.serverMoved()
        Downloads.shared.addressesChanged()
        library = MusicLibrary(id: sources.map { "\($0.server)/\($0.library.id)" }.joined(separator: "+"), title: sources.map(\.library.title).joined(separator: ", "))
    }

    /// The server a song is on and the way there, for its info.
    enum Way { case home, away, relay }
    func way(to track: Item) -> (server: String, way: Way, secure: Bool)? {
        let tag = track.ratingKey.contains("~") ? String(track.ratingKey.prefix { $0 != "~" }) : nil
        guard let (id, client) = clients.first(where: { tag == nil || MergedClient.Part.tag($0.key) == tag }) else { return nil }
        let uri = client.baseURL, server = servers.first { $0.id == id }, host = URLComponents(string: uri)?.host ?? ""
        let near = server?.connections.first { $0.uri == uri }?.local ?? (host.hasSuffix(".local") || ["10.", "192.168.", "127.", "localhost"].contains { host.hasPrefix($0) })
        return (server?.name ?? "", server?.isRelay(uri) == true ? .relay : near ? .home : .away, uri.hasPrefix("https"))
    }

    // MARK: Opening from the last time

    /// Everything the main pages need. The servers' own tokens stay in the Keychain.
    private struct Snapshot: Codable {
        var sources: [Source], addresses: [String: String], libraries: [String: [MusicLibrary]]
        var artists: [Item], albums: [Item], playlists: [Item], collections: [Item]?, rated: [Item]?
    }
    private static let snapshotFile = AnswerCache.directory.appendingPathComponent("library.snapshot")

    private func saveSnapshot() {
        // Lists of an earlier choice of libraries mustn't be kept for this one.
        guard !isDemo, let library, listsOf == library.id, let artists = all.artists, let albums = all.albums, let playlists = all.playlists else { return }
        let snapshot = Snapshot(sources: sources, addresses: clients.mapValues(\.baseURL), libraries: libraries, artists: artists, albums: albums, playlists: playlists, collections: all.collections, rated: ratedSongs)
        // Several changes shortly after one another are written once.
        savingSnapshot?.cancel()
        savingSnapshot = Task.detached(priority: .utility) {
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled else { return }
            try? JSONEncoder().encode(snapshot).write(to: Self.snapshotFile, options: .atomic)
        }
    }
    @ObservationIgnored private var savingSnapshot: Task<Void, Never>?
    /// Which libraries the lists are from.
    @ObservationIgnored private var listsOf: String?

    private func restore() async -> Bool {
        guard !sources.isEmpty else { return false }
        // Nothing there with only Jellyfin servers.
        let known = Keychain.read("plexServers").flatMap { try? JSONDecoder().decode([MusicServer].self, from: Data($0.utf8)) } ?? []
        guard !known.isEmpty || !jellyfin.isEmpty else { return false }
        let snapshot = await Task.detached(priority: .userInitiated) {
            (try? Data(contentsOf: Self.snapshotFile)).flatMap { try? JSONDecoder().decode(Snapshot.self, from: $0) }
        }.value
        guard let snapshot, snapshot.sources == sources else { return false }
        plexServers = known
        for server in servers { if let address = snapshot.addresses[server.id] { clients[server.id] = server.client(at: address) } }
        libraries = snapshot.libraries
        all = Lists(artists: snapshot.artists, albums: snapshot.albums, playlists: snapshot.playlists, collections: snapshot.collections)
        ratedSongs = snapshot.rated
        assemble()
        guard client != nil else { reset(); return false }
        listsOf = library?.id
        phase = .ready
        Player.shared.serverReady()
        return true
    }

    private func rememberServers() {
        guard !isDemo else { return }
        Keychain.write(plexServers.isEmpty ? nil : (try? JSONEncoder().encode(plexServers)).map { String(decoding: $0, as: UTF8.self) }, "plexServers")
    }

    /// Behind the restored library: find the servers again, then load what's new.
    private func refresh() async {
        async let account: Void = updateAccount()
        await withTaskGroup(of: Void.self) { group in for id in used { group.addTask { await self.reach(id) } } }
        await account
        // New addresses from the account may help with the ones that didn't answer.
        for id in used where unreachable.contains(id) { await reach(id) }
        guard phase == .ready, client != nil else { return }
        reload()
        guard !unreachable.isDisjoint(with: used) else { return }
        let missing = servers.filter { used.contains($0.id) && unreachable.contains($0.id) && !hasExpired($0) }.map(\.name)
        if !missing.isEmpty { notice = missing.count == used.count ? say("Your server can’t be reached. You see what’s downloaded.") : say("\(missing.formatted()) can’t be reached.") }
        keepTrying()
    }

    /// Servers that went away are looked for again, ever less often, as long as somebody could want them. Without a word: that was said when they went.
    private func keepTrying() {
        guard trying == nil, !isDemo || AppInfo.triesAgain else { return }
        trying = Task {
            defer { trying = nil }
            var pause = 8.0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(pause))
                let missing = servers.filter { used.contains($0.id) && unreachable.contains($0.id) && !hasExpired($0) }.map(\.id)
                guard !missing.isEmpty else { return }
                guard Connection.shared.isOnline, !offlineMode, Platform.isInFront || Player.shared.isPlaying || Downloads.shared.isBusy else { continue }
                await withTaskGroup(of: Void.self) { group in for id in missing { group.addTask { await self.reach(id) } } }
                if missing.contains(where: { !unreachable.contains($0) }) { returned() }
                #if os(watchOS)
                // Out for a run without a phone: once in a while is enough. Coming back to the app looks at once.
                pause = min(pause * 1.6, 900)
                #else
                pause = min(pause * 1.6, 120)
                #endif
            }
        }
    }
    @ObservationIgnored private var trying: Task<Void, Never>?

    /// A server is back: what was put off is done now.
    private func returned() {
        reload(quietly: true)
        Player.shared.connectionReturned()
        Downloads.shared.pump()
    }

    /// What marks the songs of servers that don't answer.
    var awayTags: Set<String> { Set(unreachable.map(MergedClient.Part.tag)) }

    func hasExpired(_ server: MusicServer) -> Bool { expired.contains(server.kind == .plex ? "plex" : server.id) }

    private var used: [String] { sources.reduce(into: []) { if !$0.contains($1.server) { $0.append($1.server) } } }

    private func updateAccount() async {
        guard let token else { return }
        do {
            plexServers = try await PlexAccount.servers(token: token)
            rememberServers()
            expired.remove("plex")
        } catch PlexError.status(401) { ended("plex", name: "Plex") } catch {}
    }

    /// Nothing is taken away: the server may only have been set up anew, and downloads take hours.
    private func ended(_ id: String, name: String) {
        guard expired.insert(id).inserted else { return }
        notice = say("Your sign-in for \(name) has ended. Sign in again in the settings.")
    }

    /// Finds a server's best address and what's on it. The last address gets the first try.
    private func reach(_ id: String) async {
        guard !isDemo || AppInfo.triesAgain, !checking.contains(id), var server = servers.first(where: { $0.id == id }) else { return }
        checking.insert(id)
        defer { checking.remove(id) }
        var address: String?
        if let last = clients[id]?.baseURL, !server.isRelay(last), await server.answers(at: last, timeout: 3) { address = last }
        if address == nil, !isDemo { address = await server.connect() }
        // Nothing, or only the detour: the server may have a new address that Plex knows about.
        if address.map(server.isRelay) ?? true, server.kind == .plex, !isDemo, let token, Date().timeIntervalSince(askedPlex) > 30 {
            askedPlex = Date()
            if let fresh = try? await PlexAccount.servers(token: token), !fresh.isEmpty {
                plexServers = fresh
                rememberServers()
                if let new = fresh.first(where: { $0.id == id }), new.connections != server.connections { server = new; address = await server.connect() ?? address }
            }
        }
        if let address, server.isRelay(address) { lookForDirectWay(id) }
        guard let address else { unreachable.insert(id); return }
        let new = server.client(at: address)
        do {
            // What it said last time would hide that the sign-in has ended.
            let found = try await AnswerCache.$fresh.withValue(true) { try await new.libraries() }
            guard servers.contains(where: { $0.id == id }) else { return }
            unreachable.remove(id)
            libraries[id] = found
            let changed = clients[id]?.baseURL != address || clients[id]?.token != new.token
            clients[id] = new
            let gone = sources.filter { source in source.server == id && !found.contains { $0.id == source.library.id } }
            if !gone.isEmpty, !found.isEmpty { sources.removeAll { gone.contains($0) } }
            if changed || !gone.isEmpty { assemble() }
        } catch PlexError.status(401) where server.kind == .jellyfin || isDemo {
            ended(server.kind == .plex ? "plex" : id, name: "“\(server.name)”")
            unreachable.insert(id)
        } catch PlexError.status(401) {
            // The account knows whether it's over, or whether the server only wants a new key.
            unreachable.insert(id)
            await updateAccount()
            if !hasExpired(server), let now = servers.first(where: { $0.id == id }), now.client(at: address).token != new.token { Task { await self.reach(id) } }
        } catch { unreachable.insert(id) }
    }

    private var askedPlex = Date.distantPast
    private var searching: Set<String> = []
    /// On the detour: keep trying for a direct connection.
    private func lookForDirectWay(_ id: String) {
        guard searching.insert(id).inserted else { return }
        Task {
            try? await Task.sleep(for: .seconds(45))
            searching.remove(id)
            await reach(id)
        }
    }

    /// For the settings: what every server has to offer.
    func lookAround() async {
        guard !isDemo else { return }
        await withTaskGroup(of: Void.self) { group in for server in servers where libraries[server.id] == nil || unreachable.contains(server.id) { group.addTask { await self.reach(server.id) } } }
    }

    // MARK: Account

    func beginSignIn() {
        signIn?.cancel()
        let before = phase
        phase = .waitingForSignIn
        signIn = Task {
            do {
                let pin = try await PlexAccount.requestPin()
                #if os(macOS)
                NSWorkspace.shared.open(pin.url)
                #elseif os(iOS)
                WebSignIn.shared.open(pin.url)
                defer { WebSignIn.shared.close() }
                #else
                // The watch has no browser: the code is typed in on another device.
                signInCode = pin.code
                defer { signInCode = nil }
                #endif
                // Plex codes are valid for a while; keep asking until it's approved or cancelled.
                let deadline = Date().addingTimeInterval(15 * 60)
                while Date() < deadline {
                    try await Task.sleep(for: .seconds(2))
                    if let token = try? await PlexAccount.token(for: pin) {
                        forgetUsers()
                        #if os(watchOS)
                        signedInHere = true
                        #endif
                        self.token = token
                        expired.remove("plex")
                        Keychain.write(token, "plex")
                        #if os(macOS)
                        NSApp.activate()
                        #endif
                        await connect(adding: true)
                        return
                    }
                }
                phase = before == .ready ? .ready : .signedOut
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled else { return }
                if before == .ready { phase = .ready; notice = say("Plex can’t be reached right now.") }
                else { phase = .failed(say("Plex can’t be reached right now. Check your internet connection.")) }
            }
        }
    }

    /// Closed by hand, perhaps right after approving: ask a little longer before giving up.
    func signInPageClosed() {
        let asking = signIn
        Task {
            try? await Task.sleep(for: .seconds(6))
            if phase == .waitingForSignIn, signIn == asking { cancelSignIn() }
        }
    }

    func cancelSignIn() {
        signIn?.cancel()
        if client != nil { phase = .ready } else { phase = isSignedIn ? .failed(say("None of your servers can be reached.")) : .signedOut }
    }

    /// Adds a signed-in Jellyfin server; its first music library joins the others.
    func add(_ new: MusicServer) async {
        let before = sources.contains { $0.server == new.id }
        #if os(watchOS)
        signedInHere = true
        #endif
        jellyfin = jellyfin.filter { $0.id != new.id } + [new]
        expired.remove(new.id)
        clients[new.id] = nil
        if client == nil { phase = .connecting }
        await reach(new.id)
        // Signed in again: everything is as it was.
        if before, client != nil, !unreachable.contains(new.id) { phase = .ready; reload(); Player.shared.serverReady(); return }
        guard let first = libraries[new.id]?.first else {
            jellyfin.removeAll { $0.id == new.id }
            notice = say("“\(new.name)” has no music library you can open.")
            phase = client != nil ? .ready : .signedOut
            return
        }
        set(first, on: new, to: true)
    }

    func remove(_ server: MusicServer) {
        if server.kind == .jellyfin {
            Task { await JellyfinAccount.signOut(server) }
            jellyfin.removeAll { $0.id == server.id }
        }
        leave([server.id])
    }

    // MARK: iPhone and Apple Watch

    #if !os(macOS)
    /// All it takes to listen like here. The iPhone gives it to the watch that belongs to it, and to nobody else.
    struct Account: Codable, Equatable {
        var token: String?, main: String?
        var plex: [MusicServer], jellyfin: [MusicServer], sources: [Source]
        /// Where each server answered last.
        var addresses: [String: String]
    }
    var account: Account? {
        guard isSignedIn, !sources.isEmpty else { return nil }
        return Account(token: token, main: Self.mainToken, plex: plexServers, jellyfin: jellyfin, sources: sources, addresses: clients.mapValues(\.baseURL))
    }
    #endif
    #if os(watchOS)
    /// Signed in on the watch itself, perhaps with another account: then it stays that way.
    private(set) var signedInHere = UserDefaults.standard.bool(forKey: "signedInHere") { didSet { defaults.set(signedInHere, forKey: "signedInHere") } }

    /// The iPhone's servers, libraries and sign-ins become the watch's.
    func adopt(_ new: Account) async {
        await starting?.value
        guard !signedInHere else { return }
        let old = account
        func same(_ a: [MusicServer], _ b: [MusicServer]) -> Bool { a.map { $0.id + $0.token } == b.map { $0.id + $0.token } }
        if let old, client != nil, old.token == new.token, same(old.plex, new.plex), same(old.jellyfin, new.jellyfin), old.sources == new.sources { return }
        signIn?.cancel()
        let kept = Set((new.plex + new.jellyfin).map(\.id)), gone = servers.map(\.id).filter { !kept.contains($0) }
        // Another account or user: what the servers said, and what was rated, belongs to the one before.
        let isOther = !gone.isEmpty || old != nil && old?.token != new.token
        if isOther { Player.shared.clear(); AnswerCache.clear(); reset() }
        jellyfin = new.jellyfin; plexServers = new.plex; token = new.token
        Keychain.write(new.token, "plex"); Keychain.write(new.main, "plexMain")
        rememberServers()
        expired = []
        for id in gone { clients[id] = nil; libraries[id] = nil; unreachable.remove(id) }
        if !gone.isEmpty { Downloads.shared.forget(servers: gone) }
        sources = new.sources
        for server in servers { if let address = new.addresses[server.id] ?? clients[server.id]?.baseURL { clients[server.id] = server.client(at: address) } }
        assemble()
        guard client != nil else { await connect(); return }
        phase = .ready
        Player.shared.serverReady()
        await withTaskGroup(of: Void.self) { group in for id in used { group.addTask { await self.reach(id) } } }
        reload()
        if !unreachable.isDisjoint(with: used) { keepTrying() }
    }
    #endif

    #if !os(watchOS)
    /// Servers in use that answer, for SettingsSync. A Jellyfin sign-in belongs to whoever set this up, not to others of the Plex Home.
    var keepers: [(id: String, library: String, client: any MusicClient)] {
        guard phase == .ready, !isOffline, !offlineMode else { return [] }
        let isGuest = defaults.bool(forKey: "listensAsOther")
        return used.compactMap { id in
            guard !unreachable.contains(id), !(isGuest && servers.first { $0.id == id }?.kind == .jellyfin), let client = clients[id], let library = sources.first(where: { $0.server == id })?.library.id else { return nil }
            return (id, library, client)
        }
    }
    #endif
    /// Whether something is from a server you're signed in to here.
    func knows(_ id: String) -> Bool {
        let tags = Set(servers.map { MergedClient.Part.tag($0.id) })
        return tags.isEmpty || Downloads.parts(id).contains { part in !part.contains("~") || tags.contains(String(part.prefix { $0 != "~" })) }
    }

    // MARK: Users of one Plex account

    private(set) var plexUsers: [PlexUser] = []
    /// The one you're listening as.
    private(set) var plexUser: String?
    private(set) var switchingTo: String?
    /// The account that signed in. Only its sign-in opens the other users.
    private static var mainToken: String? { Keychain.read("plexMain") }

    func loadUsers() async {
        if isDemo { plexUsers = [PlexUser(id: "1", name: "Alex", needsPin: false), PlexUser(id: "2", name: "Kids", needsPin: true)]; plexUser = "1" }
        guard !isDemo, let token else { return }
        async let all = PlexAccount.users(token: Self.mainToken ?? token)
        async let me = PlexAccount.user(token: token)
        if let all = try? await all { plexUsers = all }
        if let me = try? await me, switchingTo == nil { plexUser = me }
    }

    func switchUser(to user: PlexUser, pin: String?) {
        guard let token, switchingTo == nil else { return }
        switchingTo = user.id
        Task {
            defer { switchingTo = nil }
            do {
                let main = Self.mainToken ?? token
                let new = try await PlexAccount.become(user, pin: pin, token: main)
                let found = try await PlexAccount.servers(token: new)
                guard !found.isEmpty else { notice = say("No server is shared with \(user.name)."); return }
                #if !os(watchOS)
                let handedOver = await SettingsSync.shared.handOver()
                #endif
                if Self.mainToken == nil { defaults.set(plexUser, forKey: "plexMainUser") }
                defaults.set(user.id != defaults.string(forKey: "plexMainUser"), forKey: "listensAsOther")
                Keychain.write(main, "plexMain")
                Keychain.write(new, "plex")
                self.token = new
                let old = plexServers.map(\.id)
                plexServers = found
                // The queue may hold songs this one has no access to, and the history isn't theirs.
                Player.shared.clear()
                PlayHistory.shared.belongs(to: user.id)
                plexUser = user.id
                rememberServers()
                // Answers, ratings and playlists belong to the one before.
                AnswerCache.clear()
                SongIndex.shared.clear()
                #if !os(watchOS)
                ListMembers.shared.clear()
                #endif
                forgetRatings()
                for id in old { clients[id] = nil; libraries[id] = nil }
                await withTaskGroup(of: Void.self) { group in for server in found { group.addTask { await self.reach(server.id) } } }
                let known = Set(servers.map(\.id))
                sources.removeAll { !known.contains($0.server) }
                assemble()
                #if !os(watchOS)
                SettingsSync.shared.beginAnew(clean: handedOver)
                #endif
                guard client != nil, !sources.isEmpty else { await connect(); return }
                playlistRevision += 1
                reload()
                notice = say("Listening as \(user.name)")
            } catch PlexError.status(401), PlexError.status(403) {
                notice = pin == nil ? say("Plex didn’t allow switching to \(user.name).") : say("That PIN isn’t right.")
            } catch { notice = say("Plex can’t be reached right now.") }
        }
    }

    private func forgetUsers() { Keychain.write(nil, "plexMain"); defaults.removeObject(forKey: "listensAsOther"); defaults.removeObject(forKey: "plexMainUser"); plexUsers = []; plexUser = nil }

    func signOutOfPlex() {
        endPlexSession()
        forgetUsers()
        let gone = plexServers.map(\.id)
        Keychain.write(nil, "plex"); token = nil; plexServers = []
        rememberServers()
        leave(gone)
    }

    /// The sign-in is worth nothing afterwards, wherever a copy of it may be.
    private func endPlexSession() {
        expired.remove("plex")
        let tokens = Set([token, Self.mainToken].compactMap { $0 })
        guard !isDemo, !tokens.isEmpty else { return }
        Task { for token in tokens { _ = try? await HTTP.data("DELETE", URL(string: "https://plex.tv/api/v2/users/signout"), headers: PlexIdentity.headers(token: token), timeout: 8) } }
    }

    /// From the welcome page, where nothing works: start over.
    func signOut() {
        #if os(watchOS)
        // The iPhone's sign-in goes on there.
        if signedInHere { endPlexSession(); for server in jellyfin { Task { await JellyfinAccount.signOut(server) } } }
        signedInHere = false
        #else
        endPlexSession()
        for server in jellyfin { Task { await JellyfinAccount.signOut(server) } }
        #endif
        let gone = servers.map(\.id)
        jellyfin = []
        forgetUsers()
        Keychain.write(nil, "plex"); token = nil; plexServers = []
        rememberServers()
        leave(gone)
    }

    private func leave(_ ids: [String]) {
        Player.shared.clear()
        Downloads.shared.forget(servers: ids)
        #if !os(watchOS)
        if !isSignedIn, !isDemo { SettingsSync.shared.signedOut() }
        #endif
        SidebarLayout.shared.forget(servers: ids, all: !isSignedIn)
        SmartLists.shared.forget(servers: ids, all: !isSignedIn); PlaylistFolders.shared.forget(servers: ids, all: !isSignedIn)
        for id in ids { clients[id] = nil; libraries[id] = nil; unreachable.remove(id); expired.remove(id) }
        // Nobody is signed in any more: nothing of theirs stays behind.
        if !isSignedIn, !isDemo { PlayHistory.shared.forget(); unsent = [:]; ImageLoader.shared.forget(); AudioCache.clear(); plexUser = nil }
        let left = sources.filter { !ids.contains($0.server) }
        guard left != sources || client == nil else { return }
        sources = left
        AnswerCache.clear()
        SongIndex.shared.clear()
        #if !os(watchOS)
        ListMembers.shared.clear()
        #endif
        reset()
        assemble()
        if client != nil { reload() } else if isSignedIn { Task { await connect() } } else { phase = .signedOut }
    }

    // MARK: Servers and libraries

    /// With nothing to go by: the last choice, otherwise the first server that answers and has music.
    func connect(adding: Bool = false) async {
        guard isSignedIn else { phase = .signedOut; return }
        phase = .connecting
        if let token {
            do {
                plexServers = try await PlexAccount.servers(token: token)
                rememberServers()
            } catch PlexError.status(401) {
                Keychain.write(nil, "plex"); self.token = nil; plexServers = []
                if jellyfin.isEmpty { phase = .signedOut; return }
            } catch {
                if jellyfin.isEmpty { phase = .failed(say("Plex can’t be reached right now. Check your internet connection.")); return }
            }
        }
        guard !servers.isEmpty else { phase = .failed(say("There’s no Plex server on this account.")); return }
        await withTaskGroup(of: Void.self) { group in for id in used { group.addTask { await self.reach(id) } } }
        // Versions before this one knew a single server and library.
        let wanted = defaults.string(forKey: "server"), wantedLibrary = defaults.string(forKey: "library")
        let covered = used.contains { clients[$0] != nil }
        if !covered || (adding && !sources.contains { source in plexServers.contains { $0.id == source.server } }) {
            let pool = adding ? plexServers : servers
            for server in pool.filter({ $0.id == wanted }) + pool.filter({ $0.id != wanted }) {
                await reach(server.id)
                guard let found = libraries[server.id], let first = found.first(where: { $0.id == wantedLibrary }) ?? found.first else { continue }
                sources.append(Source(server: server.id, library: first))
                break
            }
        }
        for key in ["server", "library"] { defaults.removeObject(forKey: key) }
        Keychain.write(nil, "plexServer")
        assemble()
        guard client != nil else { phase = .failed(say("None of your servers can be reached.")); return }
        phase = .ready
        reset()
        reload()
        Player.shared.serverReady()
    }

    func isOn(_ library: MusicLibrary, on server: MusicServer) -> Bool { sources.contains { $0.server == server.id && $0.library.id == library.id } }

    func set(_ library: MusicLibrary, on server: MusicServer, to on: Bool) {
        let rest = sources.filter { !($0.server == server.id && $0.library.id == library.id) }
        // Something has to be left to listen to.
        guard on || !rest.isEmpty else { notice = say("At least one library has to stay on."); return }
        sources = on ? rest + [Source(server: server.id, library: library)] : rest
        assemble()
        guard client != nil else { return }
        phase = .ready
        reload()
        Player.shared.serverReady()
    }

    private func openDemo() async {
        // Development: VIEBTUNE_JELLYFIN="name:password" turns the last demo server into a Jellyfin one.
        if let login = AppInfo.env["VIEBTUNE_JELLYFIN"]?.split(separator: ":", omittingEmptySubsequences: false).map(String.init), login.count == 2,
           let last = plexServers.last, let address = clients[last.id]?.baseURL {
            do {
                let found = try await JellyfinAccount.signIn(address, name: login[0], password: login[1])
                plexServers.removeLast(); plexServers.append(found); clients[last.id] = nil; clients[found.id] = found.client(at: address)
            } catch { phase = .failed(error.localizedDescription); return }
        }
        for server in plexServers {
            guard let found = try? await clients[server.id]?.libraries(), let first = found.first else { continue }
            libraries[server.id] = found
            sources.append(Source(server: server.id, library: first))
        }
        assemble()
        guard client != nil else { phase = .failed("No demo server."); return }
        phase = .ready
        reload()
        Player.shared.serverReady()
        DevTools.showDemo()
    }

    /// The address can change (VPN, other network). Finds the servers again after requests start failing.
    /// Offline mode leaves the servers alone, except for downloads that still need them.
    func reconnect() async {
        guard !offlineMode || Downloads.shared.isBusy else { return }
        let away = unreachable.intersection(used)
        await withTaskGroup(of: Void.self) { group in for id in used { group.addTask { await self.reach(id) } } }
        if away.isSubset(of: unreachable) { lookForNews() } else { returned() }
        if !unreachable.isDisjoint(with: used) { keepTrying() }
    }

    private func reset() { all = Lists(); forgetRatings(); known = nil; listsOf = nil; problem = nil }
    private func forgetRatings() { ratings = unsent; ratedAt = [:]; ratedSongs = nil }

    // MARK: News

    /// What the server had when the lists were loaded.
    @ObservationIgnored private var known: String?
    @ObservationIgnored private var loadedAt = Date.distantPast
    @ObservationIgnored private var askedAt = Date.distantPast
    @ObservationIgnored private var watching: Task<Void, Never>?

    /// While the app is in front: every two minutes, and whenever you come back to it.
    private func watchForNews() {
        guard watching == nil else { return }
        let pause = isDemo ? 5.0 : 120
        watching = Task { while !Task.isCancelled { try? await Task.sleep(for: .seconds(pause)); if Platform.isInFront { lookForNews(); Downloads.shared.pump() } } }
    }

    /// Leaves out servers that aren't answering.
    private static func differs(_ new: String, from old: String?) -> Bool {
        let old = Set((old ?? "").split(separator: "|"))
        return new.split(separator: "|").contains { $0.contains(" ") && !old.contains($0) }
    }

    /// Loads the lists again if something was added or removed. Other changes, like new covers or plays, are picked up once an hour.
    func lookForNews() {
        guard phase == .ready, let client, let library, !isOffline, all.albums != nil, Date().timeIntervalSince(askedAt) > (isDemo ? 3 : 20) else { return }
        askedAt = Date()
        Task {
            guard let state = try? await client.state(library.id), self.library == library else { return }
            // Nobody answered: gone, or somewhere else by now.
            if !state.contains(" ") { await reconnect(); keepTrying(); return }
            if Self.differs(state, from: known) || Date().timeIntervalSince(loadedAt) > 3600 { reload(quietly: true) }
            // Playlists made or changed elsewhere; there are never many.
            else if let fresh = try? await client.playlists(library.id), self.library == library, fresh != all.playlists { take(fresh) }
        }
    }

    /// Asked for by hand. Without a connection, looking for the servers comes first.
    func loadAgain() async {
        guard phase == .ready else { return }
        if offlineMode { notice = say("Offline Mode is on. Turn it off to load your library again."); return }
        if isOffline { await reconnect(); if isOffline { notice = say("Your server still can’t be reached.") } } else { reload(); try? await Task.sleep(for: .seconds(1)) }
    }

    /// What's on screen stays until the new lists are here.
    func reload(quietly: Bool = false) {
        guard let client, let library, !isOffline || all.albums == nil else { return }
        problem = nil
        let began = Date()
        Task {
            await sendRatings(client)
            // Asked first: what's added while the lists load is noticed next time.
            let state = try? await client.state(library.id)
            async let artists = client.artists(library.id)
            async let albums = client.albums(library.id)
            async let playlists = client.playlists(library.id)
            do {
                let (a, b, lists) = try await (artists, albums, playlists), c = SmartLists.shared.marked(lists)
                guard self.library == library else { return }
                let old = all
                listsOf = library.id
                // In one go, and only if there's something new: every page with covers looks at these.
                if old.artists != a || old.albums != b || old.playlists != c { all = Lists(artists: a, albums: b, playlists: c, collections: old.collections) }
                if let known, let state, Self.differs(state, from: known) { libraryRevision += 1 }
                if let state { known = state }
                // The lists may have come from the last time. Whoever didn't answer is gone, or doesn't know you anymore.
                let isSilent = state?.split(separator: "|").contains { !$0.contains(" ") } ?? true
                loadedAt = Date()
                async let collections = try? client.collections(library.id)
                async let rated = try? client.ratedSongs(library.id)
                let (found, songs) = await (collections, rated)
                guard self.library == library else { return }
                // Never none at all: the page would wait for them forever.
                if found != all.collections { all.collections = found ?? all.collections ?? [] }
                #if !os(watchOS)
                ListMembers.shared.refresh()
                #endif
                if let songs, songs != ratedSongs { ratedSongs = songs }
                if songs != nil { settleRatings(since: began) }
                saveSnapshot()
                if isSilent, !isOffline { Task { await self.reconnect(); self.keepTrying() } }
                if old.playlists != c { Downloads.shared.playlistsChanged(old.playlists ?? [], c) }
                Downloads.shared.lookForNews()
                #if !os(watchOS)
                SongIndex.shared.prepare(client, library: library.id, key: sources.map { $0.server + "/" + $0.library.id }.sorted().joined(separator: ",") + "|\(b.count)-\(b.compactMap(\.addedAt).max() ?? 0)")
                #endif
            } catch {
                guard self.library == library else { return }
                if quietly { return }
                // With lists from last time there's still something to see. Without any, the pages say what's wrong instead of claiming that there's no music.
                if all.albums == nil { problem = error.localizedDescription } else if !isOffline { notice = error.localizedDescription }
                if AnswerCache.isAbsence(error) || AnswerCache.isRefusal(error) { await reconnect(); keepTrying() }
            }
        }
    }

    // MARK: Changes

    /// Playlists and collections can only change while their server listens.
    var canEdit: Bool { !isOffline && client != nil }

    @discardableResult
    func change(_ work: @escaping (any MusicClient) async throws -> Void, done: String? = nil, then: @escaping @MainActor () -> Void = {}) -> Task<Bool, Never> {
        guard let client else { return Task { false } }
        guard canEdit else { notice = say("You’re offline. This can be changed once your server is back."); return Task { false } }
        return Task {
            var worked = true
            do { try await work(client); if let done { notice = done } }
            // The rest arrived, so that's what it says.
            catch let error as MergedClient.Elsewhere { worked = error.isPart; notice = error.localizedDescription }
            catch { worked = false; notice = say("That didn’t work. \(error.localizedDescription)") }
            if let library {
                async let lists = try? client.playlists(library.id)
                async let sets = try? client.collections(library.id)
                let (fresh, collections) = await (lists, sets)
                guard self.library == library else { return worked }
                if let fresh { take(fresh) }
                if let collections, collections != all.collections { all.collections = collections }
                saveSnapshot()
                #if !os(watchOS)
                ListMembers.shared.refresh()
                #endif
            }
            playlistRevision += 1
            if worked { then() }
            return worked
        }
    }

    /// The app changed what's in some of them by itself.
    func listsChanged() {
        guard let client, let library else { return }
        Task {
            if let fresh = try? await client.playlists(library.id), self.library == library { take(fresh); saveSnapshot() }
            playlistRevision += 1
        }
    }

    private func take(_ answer: [Item]) {
        let old = all.playlists ?? [], fresh = SmartLists.shared.marked(answer)
        guard fresh != old else { return }
        all.playlists = fresh
        Downloads.shared.playlistsChanged(old, fresh)
    }

    /// Names never start or end with a space, and there's always something left of them.
    nonisolated static func name(_ typed: String) -> String? { let name = typed.trimmingCharacters(in: .whitespacesAndNewlines); return name.isEmpty ? nil : name }

    /// `home`: the server it goes to, if there's a choice. An empty one opens right away, to be filled.
    func createPlaylist(_ title: String, tracks: [Item] = [], on home: String? = nil, in folder: String? = nil) {
        guard let library, let title = Self.name(title) else { return }
        var made: String?
        let before = Set((all.playlists ?? []).map(\.ratingKey))
        change({ made = try await $0.createPlaylist(title, tracks: tracks.map(\.ratingKey), library: home ?? library.id) }) {
            // Not every server says which one it made. Then it's the new one of that name.
            guard let id = made ?? self.all.playlists?.first(where: { !before.contains($0.ratingKey) && $0.title == title })?.ratingKey else { return }
            self.used(id)
            if let folder { PlaylistFolders.shared.put(id, in: folder) }
            if tracks.isEmpty { return Navigator.shared.show(playlist: id) }
            self.tell(say("Created “\(title)” with \(songs(tracks.count))"), offer: say("Open")) { Navigator.shared.show(playlist: id) }
        }
    }

    /// Playlists you added something to last, newest first.
    private(set) var recentPlaylists = UserDefaults.standard.stringArray(forKey: "recentPlaylists") ?? []
    func used(_ id: String) {
        recentPlaylists = Array(([id] + recentPlaylists.filter { $0 != id }).prefix(12))
        defaults.set(recentPlaylists, forKey: "recentPlaylists")
    }

    /// What's in it already isn't added a second time, unless you say so.
    func add(_ tracks: [Item], to playlist: Item) {
        guard !tracks.isEmpty else { return }
        guard canEdit, let client else { notice = say("You’re offline. This can be changed once your server is back."); return }
        Task {
            let there = Set(((try? await client.tracks(ofPlaylist: playlist.ratingKey)) ?? []).map(\.ratingKey))
            let new = tracks.filter { !there.contains($0.ratingKey) }
            guard new.count < tracks.count else { put(tracks, in: playlist); return }
            #if os(watchOS)
            if new.isEmpty { notice = say("“\(tracks[0].title)” is already in “\(playlist.title)”") } else { put(new, in: playlist) }
            #else
            guard new.isEmpty else {
                let twice = tracks.filter { there.contains($0.ratingKey) }
                used(playlist.ratingKey)
                change({ try await $0.add(new.map(\.ratingKey), toPlaylist: playlist.ratingKey) }) {
                    self.tell(twice.count == 1 ? say("Added \(new.count) to “\(playlist.title)”, one was already in it") : say("Added \(new.count) to “\(playlist.title)”, \(twice.count) were already in it"), offer: say("Add Again")) { self.put(twice, in: playlist) }
                }
                return
            }
            // A whole album goes by its name.
            let first = tracks[0], album = tracks.count > 1 && tracks.allSatisfy { $0.parentRatingKey == first.parentRatingKey } ? albums?.first { $0.ratingKey == first.parentRatingKey && ($0.count ?? 0) <= tracks.count } : nil
            Haptics.tick()
            tell(tracks.count == 1 || album != nil ? say("“\(album?.title ?? first.title)” is already in “\(playlist.title)”") : say("All of these songs are already in “\(playlist.title)”"), offer: say("Add Again")) { self.put(tracks, in: playlist) }
            #endif
        }
    }
    /// Without asking.
    func put(_ tracks: [Item], in playlist: Item) {
        used(playlist.ratingKey)
        change({ try await $0.add(tracks.map(\.ratingKey), toPlaylist: playlist.ratingKey) },
               done: tracks.count == 1 ? say("Added to “\(playlist.title)”") : say("Added \(tracks.count) songs to “\(playlist.title)”"))
    }

    /// Can be taken back for as long as the notice is there.
    func remove(_ track: Item, from playlist: Item) { remove([track], from: playlist) }
    func remove(_ tracks: [Item], from playlist: Item) {
        guard let first = tracks.first else { return }
        Task {
            let before = (try? await client?.tracks(ofPlaylist: playlist.ratingKey)) ?? []
            change({ try await $0.remove(tracks, fromPlaylist: playlist.ratingKey) }) {
                self.tell(tracks.count == 1 ? say("Removed from “\(playlist.title)”") : say("Removed \(tracks.count) songs from “\(playlist.title)”"), offer: say("Undo")) {
                    if tracks.count == 1 { self.putBack(first, at: before.firstIndex { $0.id == first.id }, in: playlist) } else { self.putBack(tracks, as: before, in: playlist) }
                }
            }
        }
    }
    /// Several at once: they're added at the end and then go where they were.
    private func putBack(_ gone: [Item], as before: [Item], in playlist: Item) {
        let ids = Set(gone.map(\.id)), missing = before.filter { ids.contains($0.id) }
        guard !missing.isEmpty else { return }
        change({ client in
            let there = Set(try await client.tracks(ofPlaylist: playlist.ratingKey).map(\.id))
            try await client.add(missing.map(\.ratingKey), toPlaylist: playlist.ratingKey)
            let now = try await client.tracks(ofPlaylist: playlist.ratingKey)
            // They're new entries now, in the same order.
            var new = now.filter { !there.contains($0.id) }
            guard new.map(\.ratingKey) == missing.map(\.ratingKey) else { return }
            var wanted: [Item] = []
            for old in before { if ids.contains(old.id) { wanted.append(new.removeFirst()) } else if let same = now.first(where: { $0.id == old.id }) { wanted.append(same) } }
            let listed = Set(wanted.map(\.id))
            wanted += now.filter { !listed.contains($0.id) }
            for move in PlaylistChanges(from: now, to: wanted).moves { try await client.move(move.track, after: move.after, to: move.index, inPlaylist: playlist.ratingKey) }
        }, done: say("\(songs(missing.count)) are back"))
    }
    private func putBack(_ track: Item, at place: Int?, in playlist: Item) {
        change({ client in
            try await client.add([track.ratingKey], toPlaylist: playlist.ratingKey)
            let now = try await client.tracks(ofPlaylist: playlist.ratingKey)
            guard let place, place < now.count - 1, let new = now.last, new.ratingKey == track.ratingKey else { return }
            try await client.move(new, after: place == 0 ? nil : now[place - 1], to: place, inPlaylist: playlist.ratingKey)
        }, done: say("“\(track.title)” is back"))
    }

    /// Everything that was changed in the editor, at once. True if it all arrived.
    func edit(_ playlist: Item, title: String, text: String? = nil, from old: [Item], to new: [Item], picture: PictureChange = .none) async -> Bool {
        let changes = PlaylistChanges(from: old, to: new)
        guard !changes.isEmpty || isNew(playlist, title, text, picture) else { return true }
        if !changes.moves.isEmpty { ListOrder.own(playlist) }
        return await change({ client in
            try await Self.dress(playlist, title, text, picture, client)
            if playlist.kind == .collection {
                for item in changes.removed { try await client.remove(item, fromCollection: playlist.ratingKey) }
                for move in changes.moves { try await client.move(move.track, after: move.after, inCollection: playlist.ratingKey) }
                return
            }
            if !changes.removed.isEmpty { try await client.remove(changes.removed, fromPlaylist: playlist.ratingKey) }
            for move in changes.moves { try await client.move(move.track, after: move.after, to: move.index, inPlaylist: playlist.ratingKey) }
        }).value
    }
    enum PictureChange: Equatable { case none, new(Data), automatic }
    private func isNew(_ list: Item, _ title: String, _ text: String?, _ picture: PictureChange) -> Bool {
        (Self.name(title) ?? list.title) != list.title || text.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) != list.summary ?? "" } == true || picture != .none
    }
    /// Name, description and picture.
    nonisolated private static func dress(_ list: Item, _ title: String, _ text: String?, _ picture: PictureChange, _ client: any MusicClient) async throws {
        if let title = name(title), title != list.title { try await client.rename(list, to: title) }
        if let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), text != list.summary ?? "" { try await client.describe(list, as: text) }
        switch picture {
        case .none: break
        case .new(let jpeg): try await client.setPicture(jpeg, of: list)
        case .automatic: try await client.removePicture(of: list)
        }
    }

    #if !os(watchOS)
    // MARK: Playlists that fill themselves

    /// A new one, or other rules for one that's there. `home`: the library its songs come from.
    func saveSmart(_ list: Item?, title: String, text: String, rules: SmartRules?, picture: PictureChange, home: String?, folder: String? = nil) async -> Bool {
        guard let library, let name = Self.name(title) else { return false }
        var made: String?
        let known = Set((all.playlists ?? []).map(\.ratingKey)), smart = SmartLists.shared
        return await change({ client in
            var target = list
            if let list {
                if let rules {
                    if smart.kept[list.ratingKey] != nil { smart.set(rules, for: list.ratingKey); try await smart.fill(list.ratingKey) }
                    else { try await client.setRules(rules, of: list) }
                }
            } else if let rules {
                do { made = try await client.createSmart(name, rules, library: home ?? library.id) } catch is SmartRules.NotHere {
                    // An ordinary one, which the app looks after.
                    let place = home?.split(separator: "/").first.map(String.init)
                    let songs = await rules.pick(from: SmartLists.songs(for: place.map { $0 + "~" }))
                    made = try await client.createPlaylist(name, tracks: songs.map(\.ratingKey), library: place ?? library.id)
                    if let made { smart.set(rules, for: made) }
                }
                let lists = try await client.playlists(library.id)
                target = lists.first { $0.ratingKey == made } ?? lists.first { !known.contains($0.ratingKey) && $0.title == name }
                made = target?.ratingKey
            }
            if let target { try await Self.dress(target, title, text, picture, client) }
        }) {
            guard list == nil, let made else { return }
            if let folder { PlaylistFolders.shared.put(made, in: folder) }
            Navigator.shared.show(playlist: made)
        }.value
    }

    // MARK: Whole playlists

    /// The same again under another name. A smart one keeps its rules.
    func duplicate(_ list: Item) {
        guard let library else { return }
        let title = say("\(list.title) Copy"), smart = SmartLists.shared
        var made: String?
        change({ client in
            if list.smart, smart.kept[list.ratingKey] == nil, let rules = try await client.rules(of: list), let home = client.smartHomes.first(where: { $0.id.hasPrefix(String(list.ratingKey.prefix { $0 != "~" }) + "/") }) ?? client.smartHomes.first {
                made = try await client.createSmart(title, rules, library: home.id)
            } else {
                let songs = try await client.tracks(ofPlaylist: list.ratingKey)
                made = try await client.createPlaylist(title, tracks: songs.map(\.ratingKey), library: String(list.ratingKey.prefix { $0 != "~" }))
                if let made, let rules = smart.kept[list.ratingKey] { smart.set(rules, for: made) }
            }
            if let made, let text = list.summary, let new = try await client.playlists(library.id).first(where: { $0.ratingKey == made }) { try await client.describe(new, as: text) }
        }) {
            guard let made else { return }
            if let folder = PlaylistFolders.shared.home(of: list.ratingKey) { PlaylistFolders.shared.put(made, in: folder.id, at: folder.lists.firstIndex(of: list.ratingKey).map { $0 + 1 }) }
            self.tell(say("Created “\(title)”"), offer: say("Open")) { Navigator.shared.show(playlist: made) }
        }
    }

    /// Everything from the others goes to the end of the first, or all of it into a new one. `once`: a song that's in several comes only once.
    func merge(_ others: [Item], into list: Item, as title: String?, once: Bool, deleting: Bool) {
        guard let library else { return }
        change({ client in
            let mine = try await client.tracks(ofPlaylist: list.ratingKey)
            var seen = Set(mine.map(\.ratingKey)), new: [Item] = []
            for other in others { new += try await client.tracks(ofPlaylist: other.ratingKey).filter { !once || seen.insert($0.ratingKey).inserted } }
            if let title {
                var first = Set<String>()
                let all = (mine + new).filter { !once || first.insert($0.ratingKey).inserted }
                try await client.createPlaylist(title, tracks: all.map(\.ratingKey), library: String(list.ratingKey.prefix { $0 != "~" }).isEmpty ? library.id : String(list.ratingKey.prefix { $0 != "~" }))
            } else if !new.isEmpty { try await client.add(new.map(\.ratingKey), toPlaylist: list.ratingKey) }
            if deleting { for other in others { try await client.delete(other); await MainActor.run { Navigator.shared.leave(.playlist(id: other.ratingKey)) } } }
        }, done: title.map { say("Created “\($0)”") } ?? say("“\(list.title)” now has them all")) {
            if deleting { for other in others { SmartLists.shared.set(nil, for: other.ratingKey); PlaylistFolders.shared.put(other.ratingKey, in: nil); SidebarLayout.shared.pin(other, false); self.recentPlaylists.removeAll { $0 == other.ratingKey } } }
        }
    }

    /// Another order for the same songs, with a way back.
    @discardableResult func arrange(_ list: Item, as wanted: [Item], told: String?) -> Task<Bool, Never> {
        var before: [Item] = []
        ListOrder.own(list)
        return change({ client in
            before = list.kind == .collection ? try await client.collectionItems(list.ratingKey) : try await AnswerCache.$fresh.withValue(true) { try await client.tracks(ofPlaylist: list.ratingKey) }
            // Only what's in it now: somebody may have changed it meanwhile.
            let there = Set(before.map(\.id)), asked = wanted.filter { there.contains($0.id) }, listed = Set(asked.map(\.id))
            for move in PlaylistChanges(from: before, to: asked + before.filter { !listed.contains($0.id) }).moves {
                if list.kind == .collection { try await client.move(move.track, after: move.after, inCollection: list.ratingKey) }
                else { try await client.move(move.track, after: move.after, to: move.index, inPlaylist: list.ratingKey) }
            }
        }) { if let told { self.tell(told, offer: say("Undo")) { self.arrange(list, as: before, told: nil) } } }
    }

    #endif

    func rename(_ list: Item, to title: String) { if let title = Self.name(title), title != list.title { change({ try await $0.rename(list, to: title) }) } }
    func delete(_ list: Item) {
        change({
            try await $0.delete(list)
            // Before the lists are read again: its page would be empty then.
            await MainActor.run { if let page = Route(list) { withAnimation(.smooth(duration: 0.3)) { Navigator.shared.leave(page) } } }
        }, done: say("Deleted “\(list.title)”")) {
            if list.kind == .playlist, Downloads.shared.state(of: list) != .none { Downloads.shared.remove(list) }
            self.recentPlaylists.removeAll { $0 == list.ratingKey }
            SmartLists.shared.set(nil, for: list.ratingKey); PlaylistFolders.shared.put(list.ratingKey, in: nil)
            SidebarLayout.shared.pin(list, false)
        }
    }

    func createCollection(_ title: String, with item: Item) {
        guard let library, let title = Self.name(title) else { return }
        change({ try await $0.createCollection(title, with: item, library: library.id) }, done: say("Created “\(title)”"))
    }
    func add(_ item: Item, toCollection collection: Item) {
        guard canEdit, let client else { notice = say("You’re offline. This can be changed once your server is back."); return }
        Task {
            let mine = Set(Downloads.parts(item.ratingKey)), there = (try? await client.collectionItems(collection.ratingKey)) ?? []
            if there.contains(where: { !mine.isDisjoint(with: Downloads.parts($0.ratingKey)) }) {
                Haptics.tick()
                return tell(say("“\(item.title)” is already in “\(collection.title)”"), offer: say("Remove")) { self.remove(item, fromCollection: collection) }
            }
            change({ try await $0.add(item, toCollection: collection.ratingKey) }, done: say("Added “\(item.title)” to “\(collection.title)”"))
        }
    }
    func remove(_ item: Item, fromCollection collection: Item) { change({ try await $0.remove(item, fromCollection: collection.ratingKey) }, done: say("Removed from “\(collection.title)”")) }

    func stars(_ item: Item) -> Double { ratings[item.ratingKey] ?? (item.kind == .track ? songRatings[item.ratingKey] : nil) ?? item.stars }
    /// Favourites instead of stars.
    func usesHearts(_ item: Item) -> Bool { client?.usesHearts(item.ratingKey) ?? false }
    /// The whole library has only those.
    var onlyHearts: Bool { client?.usesHearts == true }

    /// Everything you've rated or marked, of one kind.
    func rated(_ kind: Item.Kind) -> [Item] {
        guard kind == .track else { return ((kind == .album ? albums : kind == .artist ? artists : playlists) ?? []).filter { stars($0) > 0 } }
        let listed = ratedSongs ?? [], known = Set(listed.map(\.ratingKey))
        // Rated a moment ago: the server's list doesn't have them yet.
        let all = listed + newlyRated.filter { !known.contains($0.ratingKey) }
        return all.filter { stars($0) > 0 && (!isOffline || Player.shared.isAvailable($0)) }
    }
    private var newlyRated: [Item] = []

    func rate(_ item: Item, stars: Double) {
        guard let client else { return }
        let id = item.ratingKey, before = self.stars(item)
        guard stars != before else { return }
        ratings[id] = stars; ratedAt[id] = Date()
        if item.kind == .track { newlyRated.removeAll { $0.ratingKey == id }; if stars > 0 { newlyRated.append(item) } }
        if Player.shared.track?.ratingKey == id { Player.shared.updateLockButton() }
        ratingWork[id]?.cancel()
        ratingWork[id] = Task {
            // Stars tapped one after another: only the last one counts.
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            defer { ratingWork[id] = nil }
            do { try await client.rate(id, stars: stars); unsent[id] = nil }
            catch where AnswerCache.isAbsence(error) {
                if unsent.isEmpty { notice = say("Kept here. Your server gets the rating when it’s back.") }
                unsent[id] = stars
            }
            catch is CancellationError {}
            catch { ratings[id] = before; notice = say("The rating couldn’t be saved. \(error.localizedDescription)") }
        }
    }
    @ObservationIgnored private var ratingWork: [String: Task<Void, Never>] = [:]

    private func sendRatings(_ client: any MusicClient) async {
        for (id, stars) in unsent {
            do { try await client.rate(id, stars: stars) } catch where AnswerCache.isAbsence(error) { continue } catch {}
            // Unless it was changed again meanwhile.
            if unsent[id] == stars { unsent[id] = nil }
        }
    }

    /// The server's lists are newer than what was rated before they were asked for.
    private func settleRatings(since: Date) {
        var kept = ratings
        let listed = Dictionary([all.albums, all.artists, all.playlists].flatMap { $0 ?? [] }.map { ($0.ratingKey, $0.stars) }, uniquingKeysWith: max)
        for id in ratings.keys where unsent[id] == nil && ratingWork[id] == nil && (ratedAt[id] ?? .distantPast) < since {
            // Never forgotten, only brought up to date: open pages still hold the album or song from before it was rated.
            kept[id] = listed[id] ?? songRatings[id] ?? 0
            ratedAt[id] = nil
        }
        if kept != ratings { ratings = kept }
        newlyRated.removeAll { songRatings[$0.ratingKey] != nil || (kept[$0.ratingKey] ?? 0) == 0 }
    }

    /// A folder's songs and those of the folders in it.
    private func tracks(inside folder: Item, _ client: any MusicClient, _ library: String, depth: Int) async throws -> [Item] {
        guard depth < 8, case .folder(let id, _) = Route(folder) else { return [] }
        var all: [Item] = []
        for item in try await client.folder(library, parent: id) {
            try Task.checkCancellation()
            if item.kind == .track { all.append(item) } else if item.kind == .folder { all += try await tracks(inside: item, client, library, depth: depth + 1) }
        }
        return all
    }

    /// Everything to play for an artist, album, playlist or collection, in order. Without a connection there's no use in asking anyone:
    /// what's downloaded starts at once instead of after the last attempt.
    func tracks(for item: Item) async throws -> [Item] {
        if isOffline || (item.kind == .album && Downloads.shared.state(of: item) == .done), !AnswerCache.only,
           let kept = try? await AnswerCache.$only.withValue(true, operation: { try await asked(for: item) }), !kept.isEmpty { return kept }
        if isOffline {
            let here = Downloads.shared.tracks(of: item)
            if !here.isEmpty { return here }
        }
        return try await asked(for: item)
    }
    private func asked(for item: Item) async throws -> [Item] {
        guard let client, let library else { return [] }
        switch item.kind {
        case .track: return [item]
        case .album: return try await client.tracks(ofAlbum: item.ratingKey)
        case .playlist: return try await client.tracks(ofPlaylist: item.ratingKey)
        case .artist:
            return try await client.tracks(ofArtist: item.ratingKey, library: library.id).sorted {
                if $0.year != $1.year { return ($0.year ?? 0) < ($1.year ?? 0) }
                return Item.albumOrder($0, $1)
            }
        case .collection:
            var all: [Item] = []
            for child in try await client.collectionItems(item.ratingKey) { all += try await asked(for: child) }
            return all
        case .folder: return try await tracks(inside: item, client, library.id, depth: 0)
        case .other: return []
        }
    }
}
