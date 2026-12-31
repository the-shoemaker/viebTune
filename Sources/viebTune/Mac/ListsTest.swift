#if DEV
import Foundation

/// Playlists, collections and ratings against the pretend servers of scripts/dev, through the same store the pages use.
///
///     VIEBTUNE_SERVER=http://127.0.0.1:32499 VIEBTUNE_RETRY=1 VIEBTUNE_SHOW=liststest viebTune
extension DevTools {
    /// Play and pause in every state, quick and slow: what the button says has to be what's heard.
    @MainActor static func testToggling() async {
        let store = LibraryStore.shared, player = Player.shared
        while store.albums == nil { try? await Task.sleep(for: .milliseconds(50)) }
        let songs = (try? await store.client?.tracks(ofAlbum: "200")) ?? []
        var bad = 0
        func check(_ what: String) async {
            try? await Task.sleep(for: .seconds(1.6))
            let from = player.position; try? await Task.sleep(for: .seconds(0.6))
            let moves = abs(player.position - from) > 0.2, right = moves == player.isPlaying
            if !right { bad += 1 }
            print(right ? "✓" : "✗", what, "says", player.isPlaying ? "playing" : "paused", "and", moves ? "moves" : "stands")
        }
        for wait in [0, 30, 120, 300, 700, 1500] {
            player.play(songs, startingAt: 0, context: "200", title: "x")
            try? await Task.sleep(for: .milliseconds(wait)); player.toggle(); await check("paused \(wait) ms after starting")
            player.toggle(); await check("and on again")
        }
        for times in [2, 3, 4, 5] { for _ in 0..<times { player.toggle(); try? await Task.sleep(for: .milliseconds(40)) }; await check("pressed \(times) times") }
        if !player.isPlaying { player.toggle() }
        player.next(); player.toggle(); await check("next, then pressed at once")
        if !player.isPlaying { player.toggle() }
        await check("on again")
        player.seek(to: 12); player.toggle(); await check("jumped, then pressed at once")
        player.toggle(); await check("on again")
        player.pause()
        print(bad == 0 ? "All fine" : "\(bad) wrong")
    }

    /// Every page, sheet and state once, as pictures: tour:/folder
    @MainActor static func tour(_ folder: String) async {
        let store = LibraryStore.shared, nav = Navigator.shared
        while store.albums == nil || store.playlists == nil { try? await Task.sleep(for: .milliseconds(50)) }
        var n = 0
        func shoot(_ name: String, _ wait: Double = 1.4) async { try? await Task.sleep(for: .seconds(wait)); n += 1; photograph(to: "\(folder)/\(String(format: "%02d", n))-\(name).png") }
        func playlist(_ title: String) -> Item? { store.playlists?.first { $0.title == title } }
        let song = (try? await store.client?.tracks(ofAlbum: "200")) ?? []
        await shoot("home", 3)
        for (name, route) in [("artists", Route.artists), ("albums", .albums), ("playlists", .playlists), ("history", .history), ("folders", .folder(id: nil, title: "Folders")), ("collections", .albumCollections), ("downloaded", .downloaded), ("rated", .rated), ("album", .album(id: "200")), ("artist", .artist(id: "100", name: ""))] { nav.section = route; await shoot(name) }
        store.createPlaylist("Night Drive", tracks: [], on: nil)
        try? await Task.sleep(for: .seconds(1.5))
        if let new = playlist("Night Drive") {
            nav.section = .playlist(id: new.ratingKey); await shoot("empty-playlist")
            nav.playlistSheet = .fill(new); await shoot("picker", 2.5); nav.playlistSheet = nil
            store.add(Array(song.prefix(4)), to: new); await shoot("filled-playlist", 2.5)
            nav.playlistSheet = .edit(new); await shoot("editor", 2.5); nav.playlistSheet = nil
            try? await Task.sleep(for: .seconds(0.8))
            nav.playlistSheet = .choose(song); await shoot("chooser", 2); nav.playlistSheet = nil
            try? await Task.sleep(for: .seconds(0.8))
            nav.prompt = .rename(new); await shoot("rename"); nav.prompt = nil
            try? await Task.sleep(for: .seconds(0.8))
            nav.prompt = .delete(new); await shoot("delete"); nav.prompt = nil
            store.delete(new)
        }
        nav.prompt = .newPlaylist([]); await shoot("new"); nav.prompt = nil
        nav.section = .playlist(id: "803"); await shoot("smart-playlist")
        nav.section = .album(id: "gone"); await shoot("missing", 2.5)
        nav.section = .home
        nav.search = "neon"; await shoot("search", 2); nav.search = "qqzzxx"; await shoot("search-nothing", 2.5); nav.search = ""
        Extras.shared.ratings = false
        for (name, route) in [("home", Route.home), ("albums", .albums), ("artists", .artists), ("album", .album(id: "200")), ("artist", .artist(id: "100", name: "")), ("playlist", .playlist(id: "800"))] { nav.section = route; await shoot("unrated-" + name) }
        nav.asList = true; nav.section = .albums; await shoot("unrated-albums-list"); Extras.shared.ratings = true; await shoot("albums-list"); nav.asList = false
        store.offlineMode = true
        for (name, route) in [("home", Route.home), ("albums", .albums), ("playlists", .playlists), ("album", .album(id: "200")), ("downloaded", .downloaded)] { nav.section = route; await shoot("offline-" + name) }
        store.offlineMode = false
        nav.section = .album(id: "200"); try? await Task.sleep(for: .seconds(1))
        Player.shared.play(song, startingAt: 0, context: "200", title: "Neon Tides")
        nav.panel = .queue; await shoot("queue", 2.5); nav.moveLyrics(beside: true); await shoot("lyrics", 2); nav.moveLyrics(beside: false); await shoot("stage", 2.5)
        Player.shared.pause()
        nav.panel = .none
        nav.addsJellyfin = true; await shoot("jellyfin", 1.5); nav.addsJellyfin = false
        print("toured", n)
    }

    @MainActor static func testLists() async {
        let store = LibraryStore.shared, urls = (AppInfo.env["VIEBTUNE_SERVER"] ?? "").split(separator: ",").map(String.init)
        var failed = 0
        func check(_ name: String, _ ok: Bool, _ got: String = "") { if !ok { failed += 1 }; print(ok ? "✓" : "✗", name, ok ? "" : got); fflush(stdout) }
        func ask(_ what: String, _ n: Int = 0) async -> String {
            var url = URLComponents(string: urls[n] + "/test/" + what)!; url.percentEncodedQuery = url.percentEncodedQuery?.replacingOccurrences(of: " ", with: "%20")
            return ((try? await URLSession.shared.data(from: url.url!))?.0).map { String(decoding: $0, as: UTF8.self) } ?? "?"
        }
        func until(_ seconds: Double = 6, _ ready: () -> Bool) async -> Bool {
            for _ in 0..<Int(seconds * 20) { if ready() { return true }; try? await Task.sleep(for: .milliseconds(50)) }
            return ready()
        }
        for n in urls.indices { _ = await ask("reset", n) }
        store.reload()
        // The lists from the last run come first.
        try? await Task.sleep(for: .seconds(2))
        guard await until(20, { store.playlists?.isEmpty == false && store.albums?.isEmpty == false && store.collections != nil && store.ratedSongs != nil }), let client = store.client, let albums = store.albums else { print("✗ no library"); return }
        func list(_ title: String) -> Item? { store.playlists?.first { $0.title == title } }
        func titles(_ list: Item?) async -> [String] { guard let list else { return [] }; return ((try? await client.tracks(ofPlaylist: list.ratingKey)) ?? []).map(\.title) }
        func said(_ text: String) -> Bool { store.notice?.contains(text) == true }
        let songs = (try? await client.tracks(ofAlbum: albums[0].ratingKey)) ?? [], more = (try? await client.tracks(ofAlbum: albums[3].ratingKey)) ?? []
        check("albums have songs", songs.count == 6 && more.count >= 5)

        // A new one, with songs and without.
        store.createPlaylist("  Morning  ", tracks: Array(songs.prefix(3)))
        check("created with 3 songs", await until { list("Morning")?.count == 3 }, "\(store.playlists?.map(\.title) ?? []) \(store.notice ?? "")")
        check("the same songs in the same order", await titles(list("Morning")) == songs.prefix(3).map(\.title), "\(await titles(list("Morning")))")
        store.createPlaylist("   ", tracks: songs)
        try? await Task.sleep(for: .milliseconds(300))
        check("no name, no playlist", store.playlists?.contains { $0.title.trimmingCharacters(in: .whitespaces).isEmpty } == false)
        Navigator.shared.path = []
        store.createPlaylist("Evening")
        check("created empty", await until { list("Evening") != nil && (list("Evening")?.count ?? 0) == 0 }, "\(list("Evening")?.count ?? -1)")
        check("opens the empty one", await until { let page = list("Evening").map { Route.playlist(id: $0.ratingKey) }; return page != nil && (Navigator.shared.section == page || Navigator.shared.path.last == page) }, "\(Navigator.shared.section as Any) \(Navigator.shared.path)")
        Navigator.shared.path = []; Navigator.shared.section = .home

        // Adding.
        store.add([more[0]], to: list("Evening")!)
        check("one song added", await until { said("Added to “Evening”") }, store.notice ?? "-")
        check("last used comes first", store.recentPlaylists.first == list("Evening")?.ratingKey)
        store.add([more[0]], to: list("Evening")!)
        check("says that it's in it already", await until { said("already in “Evening”") && store.offer != nil }, store.notice ?? "-")
        check("the menus know as well", await until { ListMembers.shared.share(of: [more[0]], in: list("Evening")!) == .all && ListMembers.shared.share(of: [more[1]], in: list("Evening")!) == .none })
        check("and that the album is partly in it", ListMembers.shared.share(of: [albums[3]], in: list("Evening")!) == .some)
        store.notice = nil
        store.add([more[0], more[1]], to: list("Evening")!)
        check("says how many were in it", await until { said("Added 1 to “Evening”, one was") }, store.notice ?? "-")
        check("adds only the new one", await until { list("Evening")?.count == 2 }, "\(list("Evening")?.count ?? -1)")
        let many = await many(client, albums)
        if many.count > 100 {
            store.createPlaylist("Many", tracks: many)
            check("\(many.count) songs at once", await until(10) { list("Many")?.count == many.count }, "\(list("Many")?.count ?? -1)")
            let got = await titles(list("Many"))
            check("in order", got == many.map(\.title))
        }

        // The editor: new name, two gone, the rest turned around.
        let list0 = list("Morning")!
        store.put(Array(more.prefix(4)), in: list0)
        _ = await until { list("Morning")?.count == 7 }
        let before = (try? await client.tracks(ofPlaylist: list0.ratingKey)) ?? []
        var after = Array(before.reversed()); after.removeAll { $0.id == before[1].id || $0.id == before[5].id }
        let worked = await store.edit(list0, title: "Morning Coffee", from: before, to: after)
        check("edited", worked, store.notice ?? "")
        check("renamed", list("Morning Coffee") != nil && list("Morning") == nil)
        check("new order, two gone", await titles(list("Morning Coffee")) == after.map(\.title), "\(await titles(list("Morning Coffee")))\n   wanted \(after.map(\.title))")
        let log = await ask("log", 0)
        _ = await store.edit(list("Morning Coffee")!, title: "Morning Coffee", from: after, to: after)
        check("nothing changed, nothing sent", await ask("log", 0) == log)

        // Taking one out, and undoing it.
        let now = (try? await client.tracks(ofPlaylist: list0.ratingKey)) ?? []
        store.remove(now[2], from: list("Morning Coffee")!)
        check("removed one", await until { store.offer != nil && list("Morning Coffee")?.count == now.count - 1 }, store.notice ?? "-")
        store.offer?.run()
        check("undone", await until { list("Morning Coffee")?.count == now.count })
        check("back in its place", await titles(list("Morning Coffee")) == now.map(\.title), "\(await titles(list("Morning Coffee")))\n   wanted \(now.map(\.title))")

        // The same song twice: only one of them goes.
        store.put([songs[0], songs[0]], in: list("Evening")!)
        _ = await until { list("Evening")?.count == 4 }
        let twice = (try? await client.tracks(ofPlaylist: list("Evening")!.ratingKey)) ?? []
        check("the same song twice", Set(twice.map(\.id)).count == 4, "\(twice.map(\.id))")
        store.remove(twice[3], from: list("Evening")!)
        check("only one of two copies goes", await until { list("Evening")?.count == 3 })

        // Collections.
        store.createCollection("Rainy Days", with: albums[0])
        check("collection made", await until { store.collections?.contains { $0.title == "Rainy Days" } == true }, store.notice ?? "")
        if let set = store.collections?.first(where: { $0.title == "Rainy Days" }) {
            store.add(albums[4], toCollection: set)
            check("album added to it", await until { said("Added “") })
            store.notice = nil
            store.add(albums[4], toCollection: set)
            check("not twice", await until { said("already in “Rainy Days”") && store.offer != nil }, store.notice ?? "-")
            check("its menu knows", await until { ListMembers.shared.share(of: [albums[4]], in: set) == .all && ListMembers.shared.share(of: [albums[5]], in: set) == .none })
            check("both in it", (try? await client.collectionItems(set.ratingKey))?.count == 2)
            store.rename(set, to: "Sunny Days")
            check("collection renamed", await until { store.collections?.contains { $0.title == "Sunny Days" } == true }, store.notice ?? "")
            if let set = store.collections?.first(where: { $0.title == "Sunny Days" }) { store.delete(set); check("collection deleted", await until { store.collections?.contains { $0.title == "Sunny Days" } == false }) }
        }
        // Deleted while you're on it, from the sidebar or on top of another page: you're back where you were.
        let nav = Navigator.shared
        nav.section = .albums
        if let other = list("Morning Coffee") {
            nav.choose(.playlist(id: other.ratingKey)); store.delete(other)
            check("back on the page before", await until { nav.section == .albums && nav.path.isEmpty }, "\(nav.section as Any) \(nav.path)")
        }
        let gone = list("Evening")!
        nav.open(.playlist(id: gone.ratingKey))
        store.delete(gone)
        check("the page on top is gone too", await until { nav.section == .albums && nav.path.isEmpty }, "\(nav.path)")
        check("playlist deleted", await until { list("Evening") == nil })
        check("no longer among the recent ones", await until { !store.recentPlaylists.contains(gone.ratingKey) }, "\(store.recentPlaylists)")

        // Ratings.
        let hearts = store.usesHearts(songs[1])
        check("rated songs are known", store.rated(.track).count >= 3, "\(store.rated(.track).count)")
        let count = store.rated(.track).count - (store.stars(songs[1]) > 0 ? 1 : 0)
        store.rate(songs[1], stars: hearts ? 5 : 3); store.rate(songs[1], stars: hearts ? 5 : 4)
        check("shown at once", store.stars(songs[1]) == (hearts ? 5 : 4) && store.rated(.track).count == count + 1, "\(store.stars(songs[1])) \(songs[1].title) \(songs[1].ratingKey) was \(songs[1].stars), after \(count): \(store.rated(.track).map { $0.title + " " + $0.ratingKey })")
        try? await Task.sleep(for: .seconds(1))
        let rated = await ask("log", 0).split(separator: "\n").filter { $0.hasPrefix("rate ") || $0.hasPrefix("favorite ") }
        check("tapped twice, sent once", rated.count == 1, "\(rated)")
        store.rate(albums[0], stars: 5); store.rate(songs[1], stars: 0)
        try? await Task.sleep(for: .seconds(1)); store.reload(); try? await Task.sleep(for: .seconds(2))
        check("still so after loading again", store.stars(albums[0]) == 5 && store.stars(songs[1]) == 0 && store.rated(.track).count == count, "\(store.stars(albums[0])) \(store.stars(songs[1])) \(store.rated(.track).count) of \(count)")
        check("album is listed", store.rated(.album).contains { $0.ratingKey == albums[0].ratingKey })

        // The server goes away and comes back.
        for n in urls.indices { _ = await ask("off", n) }
        store.rate(songs[2], stars: 5)
        check("rating kept while the server is away", await until { said("when it’s back") }, store.notice ?? "-")
        await store.reconnect()
        check("offline is noticed", await until(15) { store.isOffline })
        store.createPlaylist("Never", tracks: songs)
        check("no changes offline", said("offline"), store.notice ?? "-")
        check("only what's downloaded is shown", store.albums?.allSatisfy(Downloads.shared.holds) == true, "\(store.albums?.count ?? -1)")
        for n in urls.indices { _ = await ask("on", n) }
        await store.reconnect()
        check("back again, with everything", await until(20) { !store.isOffline && store.albums?.count == albums.count && store.playlists?.isEmpty == false })
        var there = false
        for _ in 0..<60 where !there { there = await ask("log", 0).contains(hearts ? "favorite \(songs[2].title)" : "rate \(songs[2].title) 10.0"); try? await Task.sleep(for: .milliseconds(200)) }
        check("the rating arrives", there, await ask("log", 0).split(separator: "\n").suffix(4).joined(separator: " | "))

        // The sign-in ends.
        for n in urls.indices { _ = await ask("expired", n) }
        store.reload()
        check("an ended sign-in is noticed", await until(15) { store.servers.contains { store.hasExpired($0) } }, "\(store.notice ?? "-")")
        check("nothing is lost by it", store.client != nil && store.servers.count == urls.count && store.phase == .ready)
        for n in urls.indices { _ = await ask("on", n) }
        for n in urls.indices { _ = await ask("reset", n) }
        print(failed == 0 ? "All fine" : "\(failed) FAILED")
    }

    @MainActor private static func many(_ client: any MusicClient, _ albums: [Item]) async -> [Item] {
        var all: [Item] = []
        for album in albums { all += (try? await client.tracks(ofAlbum: album.ratingKey)) ?? [] }
        return Array((all + all).prefix(130))
    }

    /// What the server hears while songs start, end, are skipped, paused and repeated.
    @MainActor static func testReports() async {
        let store = LibraryStore.shared, player = Player.shared, url = AppInfo.env["VIEBTUNE_SERVER"] ?? ""
        for _ in 0..<100 where store.albums == nil { try? await Task.sleep(for: .milliseconds(100)) }
        func ask(_ what: String) async -> [String] { ((try? await URLSession.shared.data(from: URL(string: url + "/test/" + what)!))?.0).map { String(decoding: $0, as: UTF8.self).split(separator: "\n").map(String.init) } ?? [] }
        guard let client = store.client, let album = store.albums?.first, let songs = try? await client.tracks(ofAlbum: album.ratingKey) else { return print("✗ no library") }
        _ = await ask("reset")
        player.autoplay = false
        player.play(songs, startingAt: 0, shuffled: false)
        try? await Task.sleep(for: .seconds(4))
        print("next at", player.position); player.next()
        try? await Task.sleep(for: .seconds(3))
        print("to the end from", player.duration - 3); player.seek(to: player.duration - 3)
        try? await Task.sleep(for: .seconds(6))
        print("pause at", player.position); player.pause()
        try? await Task.sleep(for: .seconds(1)); player.resume(); try? await Task.sleep(for: .seconds(1))
        print("clear at", player.position); player.clear()
        try? await Task.sleep(for: .seconds(1))
        for line in await ask("log") { print("  ", line) }
        _ = await ask("reset")
    }
}
#endif
