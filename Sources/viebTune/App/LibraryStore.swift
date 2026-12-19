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
    private(set) var unreachable: Set<String> = [] { didSet { if unreachable != oldValue { offlineChanged() } } }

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
    /// Ratings set here, until lists are loaded again.
    private(set) var ratings: [String: Double] = [:]
    var notice: String?

    private var token: String?
    private var signIn: Task<Void, Never>?
    private let defaults = UserDefaults.standard
    private let isDemo: Bool

    private init() {
        let env = ProcessInfo.processInfo.environment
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
    }

    /// Signed in: the app opens right away, and your music fills in as soon as it's there.
    var isOpen: Bool { phase == .ready || phase == .connecting && (isSignedIn || isDemo) }
    var isSignedIn: Bool { token != nil || !jellyfin.isEmpty }
    var hasPlex: Bool { token != nil || isDemo }

    func start() {
        Downloads.shared.start()
        offlineChanged()
        watchForNews()
        if isDemo, ProcessInfo.processInfo.environment["VIEBTUNE_SHOW"]?.hasPrefix("welcome") == true { phase = .signedOut; DevTools.showDemo() }
        else if isDemo { Task { await openDemo() } }
        else if !isSignedIn { phase = .signedOut }
        else if phase != .ready {
            Task {
                if await restore() { if !offlineMode { await refresh() } } else { await connect() }
            }
        }
    }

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
            return .init(client: client, library: source.library.id, name: alone && !server.isEmpty ? server : server.isEmpty ? source.library.title : "\(source.library.title) (\(server))")
        }
        guard !parts.isEmpty else { client = nil; library = nil; return }
        let merged = MergedClient(parts: parts, others: Array(clients.values))
        merged.learn((all.artists ?? []) + (all.albums ?? []))
        client = merged
        Player.shared.serverMoved()
        Downloads.shared.addressesChanged()
        library = MusicLibrary(id: sources.map { "\($0.server)/\($0.library.id)" }.joined(separator: "+"), title: sources.map(\.library.title).joined(separator: ", "))
    }

    // MARK: Opening from the last time

    /// Everything the main pages need. The servers' own tokens stay in the Keychain.
    private struct Snapshot: Codable {
        var sources: [Source], addresses: [String: String], libraries: [String: [MusicLibrary]]
        var artists: [Item], albums: [Item], playlists: [Item], collections: [Item]?
    }
    private static let snapshotFile = AnswerCache.directory.appendingPathComponent("library.snapshot")

    private func saveSnapshot() {
        guard !isDemo, let artists = all.artists, let albums = all.albums, let playlists = all.playlists else { return }
        let snapshot = Snapshot(sources: sources, addresses: clients.mapValues(\.baseURL), libraries: libraries, artists: artists, albums: albums, playlists: playlists, collections: all.collections)
        Task.detached(priority: .utility) { try? JSONEncoder().encode(snapshot).write(to: Self.snapshotFile, options: .atomic) }
    }

    private func restore() async -> Bool {
        guard !sources.isEmpty, let kept = Keychain.read("plexServers"), let known = try? JSONDecoder().decode([MusicServer].self, from: Data(kept.utf8)) else { return false }
        let snapshot = await Task.detached(priority: .userInitiated) {
            (try? Data(contentsOf: Self.snapshotFile)).flatMap { try? JSONDecoder().decode(Snapshot.self, from: $0) }
        }.value
        guard let snapshot, snapshot.sources == sources else { return false }
        plexServers = known
        for server in servers { if let address = snapshot.addresses[server.id] { clients[server.id] = server.client(at: address) } }
        libraries = snapshot.libraries
        all = Lists(artists: snapshot.artists, albums: snapshot.albums, playlists: snapshot.playlists, collections: snapshot.collections)
        assemble()
        guard client != nil else { reset(); return false }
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
        let missing = servers.filter { used.contains($0.id) && unreachable.contains($0.id) }.map(\.name)
        notice = missing.count == used.count ? "Your server can’t be reached. You see what’s downloaded." : "\(missing.formatted()) can’t be reached."
        try? await Task.sleep(for: .seconds(30))
        if phase == .ready, !unreachable.isDisjoint(with: used) { await refresh() }
    }

    private var used: [String] { sources.reduce(into: []) { if !$0.contains($1.server) { $0.append($1.server) } } }

    private func updateAccount() async {
        guard let token else { return }
        do {
            plexServers = try await PlexAccount.servers(token: token)
            rememberServers()
        } catch PlexError.status(401) {
            notice = "Your Plex sign-in has expired."
            signOutOfPlex()
        } catch {}
    }

    /// Finds a server's best address and what's on it. The last address gets the first try.
    private func reach(_ id: String) async {
        guard !isDemo, !checking.contains(id), var server = servers.first(where: { $0.id == id }) else { return }
        checking.insert(id)
        defer { checking.remove(id) }
        var address: String?
        if let last = clients[id]?.baseURL, !server.isRelay(last), await server.answers(at: last, timeout: 3) { address = last }
        if address == nil { address = await server.connect() }
        // Nothing, or only the detour: the server may have a new address that Plex knows about.
        if address.map(server.isRelay) ?? true, server.kind == .plex, let token, Date().timeIntervalSince(askedPlex) > 30 {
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
            let found = try await new.libraries()
            guard servers.contains(where: { $0.id == id }) else { return }
            unreachable.remove(id)
            libraries[id] = found
            let changed = clients[id]?.baseURL != address || clients[id]?.token != new.token
            clients[id] = new
            let gone = sources.filter { source in source.server == id && !found.contains { $0.id == source.library.id } }
            if !gone.isEmpty, !found.isEmpty { sources.removeAll { gone.contains($0) } }
            if changed || !gone.isEmpty { assemble() }
        } catch PlexError.status(401) where server.kind == .jellyfin {
            notice = "Your sign-in for “\(server.name)” has expired."
            remove(server)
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
                #else
                WebSignIn.shared.open(pin.url)
                defer { WebSignIn.shared.close() }
                #endif
                // Plex codes are valid for a while; keep asking until it's approved or cancelled.
                let deadline = Date().addingTimeInterval(15 * 60)
                while Date() < deadline {
                    try await Task.sleep(for: .seconds(2))
                    if let token = try? await PlexAccount.token(for: pin) {
                        forgetUsers()
                        self.token = token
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
                if before == .ready { phase = .ready; notice = "Plex can’t be reached right now." }
                else { phase = .failed("Plex can’t be reached right now. Check your internet connection.") }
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
        if client != nil { phase = .ready } else { phase = isSignedIn ? .failed("None of your servers can be reached.") : .signedOut }
    }

    /// Adds a signed-in Jellyfin server; its first music library joins the others.
    func add(_ new: MusicServer) async {
        jellyfin = jellyfin.filter { $0.id != new.id } + [new]
        if client == nil { phase = .connecting }
        await reach(new.id)
        guard let first = libraries[new.id]?.first else {
            jellyfin.removeAll { $0.id == new.id }
            notice = "“\(new.name)” has no music library you can open."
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
                guard !found.isEmpty else { notice = "No server is shared with \(user.name)."; return }
                Keychain.write(main, "plexMain")
                Keychain.write(new, "plex")
                self.token = new
                let old = plexServers.map(\.id)
                plexServers = found
                plexUser = user.id
                rememberServers()
                // Answers, ratings and playlists belong to the one before.
                AnswerCache.clear()
                SongIndex.shared.clear()
                ratings = [:]
                for id in old { clients[id] = nil; libraries[id] = nil }
                await withTaskGroup(of: Void.self) { group in for server in found { group.addTask { await self.reach(server.id) } } }
                let known = Set(servers.map(\.id))
                sources.removeAll { !known.contains($0.server) }
                assemble()
                guard client != nil, !sources.isEmpty else { await connect(); return }
                playlistRevision += 1
                reload()
                notice = "Listening as \(user.name)"
            } catch PlexError.status(401), PlexError.status(403) {
                notice = pin == nil ? "Plex didn’t allow switching to \(user.name)." : "That PIN isn’t right."
            } catch { notice = "Plex can’t be reached right now." }
        }
    }

    private func forgetUsers() { Keychain.write(nil, "plexMain"); plexUsers = []; plexUser = nil }

    func signOutOfPlex() {
        forgetUsers()
        let gone = plexServers.map(\.id)
        Keychain.write(nil, "plex"); token = nil; plexServers = []
        rememberServers()
        leave(gone)
    }

    /// From the welcome page, where nothing works: start over.
    func signOut() {
        for server in jellyfin { Task { await JellyfinAccount.signOut(server) } }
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
        for id in ids { clients[id] = nil; libraries[id] = nil; unreachable.remove(id) }
        let left = sources.filter { !ids.contains($0.server) }
        guard left != sources || client == nil else { return }
        sources = left
        AnswerCache.clear()
        SongIndex.shared.clear()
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
                if jellyfin.isEmpty { phase = .failed("Plex can’t be reached right now. Check your internet connection."); return }
            }
        }
        guard !servers.isEmpty else { phase = .failed("There’s no Plex server on this account."); return }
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
        guard client != nil else { phase = .failed("None of your servers can be reached."); return }
        phase = .ready
        reset()
        reload()
        Player.shared.serverReady()
    }

    func isOn(_ library: MusicLibrary, on server: MusicServer) -> Bool { sources.contains { $0.server == server.id && $0.library.id == library.id } }

    func set(_ library: MusicLibrary, on server: MusicServer, to on: Bool) {
        let rest = sources.filter { !($0.server == server.id && $0.library.id == library.id) }
        // Something has to be left to listen to.
        guard on || !rest.isEmpty else { notice = "At least one library has to stay on."; return }
        sources = on ? rest + [Source(server: server.id, library: library)] : rest
        assemble()
        guard client != nil else { return }
        phase = .ready
        reload()
        Player.shared.serverReady()
    }

    private func openDemo() async {
        // Development: VIEBTUNE_JELLYFIN="name:password" turns the last demo server into a Jellyfin one.
        if let login = ProcessInfo.processInfo.environment["VIEBTUNE_JELLYFIN"]?.split(separator: ":", omittingEmptySubsequences: false).map(String.init), login.count == 2,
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
        await withTaskGroup(of: Void.self) { group in for id in used { group.addTask { await self.reach(id) } } }
        lookForNews()
    }

    private func reset() { all = Lists(); ratings = [:]; known = nil }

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
        watching = Task { while !Task.isCancelled { try? await Task.sleep(for: .seconds(pause)); if Platform.isInFront { lookForNews() } } }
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
            if Self.differs(state, from: known) || Date().timeIntervalSince(loadedAt) > 3600 { reload(quietly: true) }
            // Playlists made or changed elsewhere; there are never many.
            else if let fresh = try? await client.playlists(library.id), self.library == library, fresh != all.playlists { all.playlists = fresh }
        }
    }

    /// What's on screen stays until the new lists are here.
    func reload(quietly: Bool = false) {
        guard let client, let library, !isOffline || all.albums == nil else { return }
        Task {
            // Asked first: what's added while the lists load is noticed next time.
            let state = try? await client.state(library.id)
            async let artists = client.artists(library.id)
            async let albums = client.albums(library.id)
            async let playlists = client.playlists(library.id)
            do {
                let (a, b, c) = try await (artists, albums, playlists)
                guard self.library == library else { return }
                self.ratings = [:]
                let old = all
                // In one go, and only if there's something new: every page with covers looks at these.
                if old.artists != a || old.albums != b || old.playlists != c { all = Lists(artists: a, albums: b, playlists: c, collections: old.collections) }
                if let known, let state, Self.differs(state, from: known) { libraryRevision += 1 }
                if let state { known = state }
                loadedAt = Date()
                saveSnapshot()
                if let found = try? await client.collections(library.id), self.library == library { all.collections = found; saveSnapshot() }
                Downloads.shared.lookForNews()
                SongIndex.shared.prepare(client, library: library.id, key: sources.map { $0.server + "/" + $0.library.id }.sorted().joined(separator: ",") + "|\(b.count)-\(b.compactMap(\.addedAt).max() ?? 0)")
            } catch {
                guard self.library == library else { return }
                if quietly { return }
                if !isOffline { notice = error.localizedDescription }
                all = Lists(artists: all.artists ?? [], albums: all.albums ?? [], playlists: all.playlists ?? [], collections: all.collections)
            }
        }
    }

    // MARK: Changes

    private func change(_ work: @escaping (any MusicClient) async throws -> Void, done: String? = nil) {
        guard let client else { return }
        Task {
            do { try await work(client); if let done { notice = done } }
            catch { notice = "That didn’t work. \(error.localizedDescription)" }
            if let library {
                if let fresh = try? await client.playlists(library.id) { all.playlists = fresh }
                if let fresh = try? await client.collections(library.id) { all.collections = fresh }
            }
            playlistRevision += 1
        }
    }

    func createPlaylist(_ title: String, tracks: [Item] = []) {
        guard let library else { return }
        change({ try await $0.createPlaylist(title, tracks: tracks.map(\.ratingKey), library: library.id) }, done: "Created “\(title)”")
    }
    func add(_ tracks: [Item], to playlist: Item) {
        guard !tracks.isEmpty else { return }
        change({ try await $0.add(tracks.map(\.ratingKey), toPlaylist: playlist.ratingKey) },
               done: tracks.count == 1 ? "Added to “\(playlist.title)”" : "Added \(tracks.count) songs to “\(playlist.title)”")
    }
    func remove(_ track: Item, from playlist: Item) {
        change({ try await $0.remove(track, fromPlaylist: playlist.ratingKey) })
    }
    func rename(_ playlist: Item, to title: String) { change({ try await $0.rename(playlist: playlist.ratingKey, to: title) }) }
    func delete(_ playlist: Item) { change({ try await $0.delete(playlist) }, done: "Deleted “\(playlist.title)”") }

    func createCollection(_ title: String, with item: Item) {
        guard let library else { return }
        change({ try await $0.createCollection(title, with: item, library: library.id) }, done: "Created “\(title)”")
    }
    func add(_ item: Item, toCollection collection: Item) { change({ try await $0.add(item, toCollection: collection.ratingKey) }, done: "Added “\(item.title)” to “\(collection.title)”") }
    func remove(_ item: Item, fromCollection collection: Item) { change({ try await $0.remove(item, fromCollection: collection.ratingKey) }, done: "Removed from “\(collection.title)”") }

    func stars(_ item: Item) -> Double { ratings[item.ratingKey] ?? item.stars }
    func rate(_ item: Item, stars: Double) {
        guard let client else { return }
        let before = self.stars(item)
        ratings[item.ratingKey] = stars
        Task {
            do { try await client.rate(item.ratingKey, stars: stars) }
            catch { ratings[item.ratingKey] = before; notice = "The rating couldn’t be saved." }
        }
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

    /// Everything to play for an artist, album, playlist or collection, in order.
    func tracks(for item: Item) async throws -> [Item] {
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
            for child in try await client.collectionItems(item.ratingKey) { all += try await tracks(for: child) }
            return all
        case .folder: return try await tracks(inside: item, client, library.id, depth: 0)
        case .other: return []
        }
    }
}
