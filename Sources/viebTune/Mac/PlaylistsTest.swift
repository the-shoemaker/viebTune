#if DEV
import AppKit

/// Everything about playlists since 1.10.0, against a pretend server: rules and back, smart ones, folders, doubles, a smooth order, moving things in place.
///
///     VIEBTUNE_SERVER=http://127.0.0.1:32499 VIEBTUNE_SHOW=playliststest viebTune
extension DevTools {
    /// Everything about playlists once, as pictures: playliststour:/folder
    @MainActor static func tourPlaylists(_ folder: String) async {
        let store = LibraryStore.shared, nav = Navigator.shared, folders = PlaylistFolders.shared
        while store.albums == nil || store.playlists == nil || SongIndex.shared.songs == nil { try? await Task.sleep(for: .milliseconds(50)) }
        var n = 0
        func shoot(_ name: String, _ wait: Double = 1.6) async { try? await Task.sleep(for: .seconds(wait)); n += 1; photograph(to: "\(folder)/\(String(format: "%02d", n))-\(name).png") }
        func sheet(_ one: PlaylistSheet, _ name: String, _ wait: Double = 1.8) async { nav.playlistSheet = one; await shoot(name, wait); nav.playlistSheet = nil; try? await Task.sleep(for: .seconds(0.7)) }
        folders.replaceAll([])
        let lists = (store.playlists ?? []).filter { !$0.smart }
        guard lists.count >= 3 else { return }
        let trips = folders.make("Trips", with: lists[1].ratingKey); folders.put(lists[2].ratingKey, in: trips)
        folders.make("A Folder with a Rather Long Name", with: nil)
        nav.section = .playlists; await shoot("playlists", 2.5)
        nav.section = .playlistFolder(id: trips); await shoot("folder")
        let text = "Songs for the road, from the first coffee to the last hill. Windows down."
        _ = await store.edit(lists[0], title: lists[0].title, text: text, from: [], to: [])
        nav.section = .playlist(id: lists[0].ratingKey); await shoot("playlist", 2.5)
        if let scroll = NSApp.windows.compactMap({ $0.contentView }).flatMap({ all(NSScrollView.self, in: $0) }).max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }), let page = scroll.documentView {
            for _ in 0..<6 { page.scroll(NSPoint(x: 0, y: page.frame.height)); try? await Task.sleep(for: .seconds(0.3)) }
        }
        await shoot("suggestions", 2.5)
        if let now = store.playlists?.first(where: { $0.ratingKey == lists[0].ratingKey }) { await sheet(.edit(now), "edit"); await sheet(.merge(now), "merge"); store.put(Array(((try? await store.client?.tracks(ofPlaylist: now.ratingKey)) ?? []).prefix(3)), in: lists[2]); store.put(Array(((try? await store.client?.tracks(ofPlaylist: now.ratingKey)) ?? []).prefix(3)), in: lists[2]); try? await Task.sleep(for: .seconds(1.5)); await sheet(.doubles(lists[2]), "doubles"); await sheet(.smooth(now), "smooth", 6) }
        await sheet(.newSmart(SmartRules(), name: ""), "smart-empty")
        var filter = PartFilter()
        filter["status"] = ["played"]
        filter.rules = [PartFilterRule("artist", .contains, text: "the"), PartFilterRule("year", .atLeast, number: 1990)]
        await sheet(.newSmart(SmartRules(filter: filter, order: Sorting(.plays), limit: 50), name: "Played in the Nineties and Later"), "smart-filled", 2.5)
        if let set = store.collections?.first { nav.section = .collection(set); await shoot("collection", 2); await sheet(.edit(set), "collection-edit") }
        nav.section = .home; nav.search = "neon"; await shoot("search", 2.5); nav.search = ""
        nav.prompt = .newFolder(nil); await shoot("new-folder"); nav.prompt = nil
        folders.replaceAll([])
        print("toured", n)
    }
    private static func all<V: NSView>(_ type: V.Type, in view: NSView) -> [V] { (view as? V).map { [$0] } ?? [] + view.subviews.flatMap { all(type, in: $0) } }

    /// Drags rows of the sidebar with a pretended pointer, and says what became of the folders. Comes to the front. folderdrags:/folder:x,y,dx,dy:x,y,dx,dy
    @MainActor static func dragFolders(_ folder: String, _ drags: [[Double]]) async {
        let store = LibraryStore.shared, folders = PlaylistFolders.shared, layout = SidebarLayout.shared
        while store.playlists == nil { try? await Task.sleep(for: .milliseconds(50)) }
        try? await Task.sleep(for: .seconds(3))
        guard let window = NSApp.windows.first(where: { $0.toolbar != nil }) else { return }
        window.setFrame(NSRect(x: window.frame.minX, y: 60, width: 1000, height: 940), display: true)
        folders.replaceAll([])
        let lists = (store.playlists ?? []).map(\.ratingKey), id = folders.make("Trips", with: lists[1])
        folders.put(lists[2], in: id); folders.make("Empty")
        for section in SidebarLayout.Part.allCases where section != .playlists { for entry in layout.shown(section).dropFirst(2) { layout.show(entry.id, false) } }
        func rows() -> String { layout.rows(.playlists).map { ($0.parent == nil ? "" : "  > ") + $0.entry.title }.joined(separator: " | ") }
        try? await Task.sleep(for: .seconds(1)); print(rows()); photograph(to: folder + "/drag0.png")
        NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil); try? await Task.sleep(for: .milliseconds(500))
        for (n, d) in drags.enumerated() where d.count == 4 {
            func mouse(_ type: NSEvent.EventType, _ part: Double) { if let e = NSEvent.mouseEvent(with: type, location: NSPoint(x: d[0] + d[2] * part, y: window.frame.height - d[1] - d[3] * part), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) { NSApp.postEvent(e, atStart: false) } }
            mouse(.leftMouseDown, 0); try? await Task.sleep(for: .milliseconds(60))
            for i in 1...20 { mouse(.leftMouseDragged, Double(i) / 20); try? await Task.sleep(for: .milliseconds(16)) }
            try? await Task.sleep(for: .milliseconds(400)); photograph(to: folder + "/drag\(n + 1)a.png")
            mouse(.leftMouseUp, 1); try? await Task.sleep(for: .milliseconds(700)); photograph(to: folder + "/drag\(n + 1)b.png")
            print(d, rows())
        }
        folders.replaceAll([])
        for key in ["sidebarOrder", "sidebarHidden"] { UserDefaults.standard.removeObject(forKey: key) }
    }

    @MainActor static func testPlaylists() async {
        let store = LibraryStore.shared, url = (AppInfo.env["VIEBTUNE_SERVER"] ?? "").split(separator: ",").first.map(String.init) ?? "", folders = PlaylistFolders.shared, layout = SidebarLayout.shared, nav = Navigator.shared
        var failed = 0
        func check(_ name: String, _ ok: Bool, _ got: @autoclosure () -> String = "") { if !ok { failed += 1 }; print(ok ? "✓" : "✗", name, ok ? "" : got()); fflush(stdout) }
        func until(_ seconds: Double = 6, _ ready: () -> Bool) async -> Bool {
            for _ in 0..<Int(seconds * 20) { if ready() { return true }; try? await Task.sleep(for: .milliseconds(50)) }
            return ready()
        }
        func log() async -> String { ((try? await URLSession.shared.data(from: URL(string: url + "/test/log")!))?.0).map { String(decoding: $0, as: UTF8.self) } ?? "?" }
        func list(_ title: String) -> Item? { store.playlists?.first { $0.title == title } }

        // Rules in Plex's words and back again.
        let genres = ["Rock": "11", "Jazz": "12", "Drum & Bass": "13"]
        func rule(_ field: String, _ test: PartFilterRule.Test, text: String = "", values: Set<String> = [], number: Double = 0, span: PartFilterRule.Span = .months) -> PartFilterRule { PartFilterRule(field, test, text: text, values: values, number: number, span: span) }
        func filter(_ rules: [PartFilterRule], any: Bool = false, _ picks: [String: Set<String>] = [:]) -> PartFilter { var f = PartFilter(); f.rules = rules; f.anyRule = any; for (k, v) in picks { f[k] = v }; return f }
        let forms: [(String, PartFilter)] = [
            ("one word", filter([rule("title", .contains, text: "love")])), ("two words", filter([rule("title", .contains, text: "love me")])), ("signs in it", filter([rule("album", .contains, text: "a&b=c, d+e%")])),
            ("without two words", filter([rule("title", .lacks, text: "live demo")])), ("artist", filter([rule("artist", .contains, text: "the band")])), ("not the artist", filter([rule("artist", .lacks, text: "the band")])),
            ("genre", filter([rule("genre", .any, values: ["Rock", "Drum & Bass"])])), ("not a genre", filter([rule("genre", .none, values: ["Jazz"])])), ("numbers", filter([rule("year", .atLeast, number: 1990), rule("year", .atMost, number: 1999), rule("plays", .exactly, number: 3)])),
            ("length", filter([rule("length", .atMost, number: 4.5)])), ("stars", filter([rule("rating", .atLeast, number: 4)])), ("dates", filter([rule("added", .within, number: 3, span: .months), rule("played", .before, number: 2, span: .weeks)])),
            ("formats", filter([rule("format", .none, values: ["MP3", "AAC"])])), ("any of them", filter([rule("artist", .contains, text: "a b"), rule("title", .lacks, text: "x y"), rule("year", .atLeast, number: 2000)], any: true)),
            ("any, and quick ones too", filter([rule("artist", .contains, text: "a"), rule("plays", .atLeast, number: 2)], any: true, ["genre": ["Rock"], "status": ["unplayed"]])),
            ("quick ones", filter([], ["status": ["played"], "stars": ["4"], "decade": ["1980", "1990"], "quality": ["lossless"], "genre": ["Jazz"]])),
        ]
        for (name, one) in forms {
            for (order, reversed) in [(SortOrder.added, false), (.artist, true), (.year, false)] {
                let rules = SmartRules(filter: one, order: Sorting(order, reversed: reversed), limit: order == .artist ? 50 : nil)
                let words = PlexRules.write(rules, genres: genres), query = words.map { HTTP.url("/all", [("type", "10")] + $0)?.query(percentEncoded: true) ?? "" } ?? ""
                let back = PlexRules.read(query, genres: genres)
                // A single genre rule comes back as the quick one, which says the same.
                check("\(name), by \(order.rawValue)", back != nil && back.flatMap { PlexRules.write($0, genres: genres) }.map { "\($0)" } == words.map { "\($0)" }, "\(query)\n   back: \(back.map { "\($0)" } ?? "nothing")")
            }
        }
        check("what Plex can't do isn't written", PlexRules.write(SmartRules(filter: filter([rule("genre", .any, values: ["Polka"])])), genres: genres) == nil && PlexRules.write(SmartRules(filter: filter([], ["downloaded": ["downloaded"]])), genres: genres) == nil)
        check("strange rules aren't read", PlexRules.read("type=10&track.mood=5&sort=random", genres: genres) == nil && PlexRules.read("type=9&album.year=1990", genres: genres) == nil)

        // Moving in place.
        let letters = ["a", "b", "c", "d", "e"]
        check("one down", InPlace.moved(letters, ["b"], "d", true, id: \.self) == ["a", "c", "d", "b", "e"])
        check("one up", InPlace.moved(letters, ["e"], "a", false, id: \.self) == ["e", "a", "b", "c", "d"])
        check("several, in their order", InPlace.moved(letters, ["e", "b"], "c", false, id: \.self) == ["a", "b", "e", "c", "d"])
        check("nowhere", InPlace.moved(letters, ["b"], "a", true, id: \.self) == nil && InPlace.moved(letters, ["b"], "b", true, id: \.self) == nil && InPlace.moved(letters, ["b"], "x", true, id: \.self) == nil)

        _ = try? await URLSession.shared.data(from: URL(string: url + "/test/reset")!)
        folders.replaceAll([])
        for id in SmartLists.shared.kept.keys { SmartLists.shared.set(nil, for: id) }
        store.reload()
        try? await Task.sleep(for: .seconds(2))
        guard await until(20, { store.playlists?.isEmpty == false && store.albums?.isEmpty == false && store.collections != nil && SongIndex.shared.songs?.isEmpty == false }), let client = store.client, let albums = store.albums else { print("✗ no library"); return }
        func now(_ list: Item?) async -> [Item] { guard let list else { return [] }; return (try? await AnswerCache.$fresh.withValue(true) { try await client.tracks(ofPlaylist: list.ratingKey) }) ?? [] }
        let songs = (try? await client.tracks(ofAlbum: albums[0].ratingKey)) ?? [], other = (try? await client.tracks(ofAlbum: albums[3].ratingKey)) ?? []

        // One that fills itself.
        let home = client.smartHomes.first?.id, all = SongIndex.shared.songs ?? []
        check("a place for smart ones", home != nil)
        let artist = all[0].grandparentTitle ?? all[0].artistName
        var rules = SmartRules(filter: filter([rule("artist", .contains, text: artist)]), order: Sorting(.title))
        let wanted = await rules.pick(from: all)
        var worked = await store.saveSmart(nil, title: "By One", text: "All of one band", rules: rules, picture: .none, home: home)
        check("smart one made", worked && list("By One")?.smart == true, store.notice ?? "-")
        var got = await now(list("By One"))
        check("the same songs here and there", !wanted.isEmpty && Set(got.map(\.ratingKey)) == Set(wanted.map(\.ratingKey)), "\(got.count) there, \(wanted.count) here")
        check("sorted by title", got.map(\.title) == wanted.map(\.title), "\(got.map(\.title))\n   \(wanted.map(\.title))")
        check("with its description", await until { list("By One")?.summary == "All of one band" }, list("By One")?.summary ?? "-")
        let read = list("By One").flatMap { l in SmartLists.shared.kept[l.ratingKey] }
        let asked: SmartRules? = if let read { read } else if let l = list("By One") { try? await client.rules(of: l) } else { nil }
        check("its rules can be read again", asked == rules, "\(String(describing: asked))")
        rules.limit = 3; rules.order = Sorting(.title, reversed: true)
        if let l = list("By One") { worked = await store.saveSmart(l, title: "Three of One", text: "", rules: rules, picture: .none, home: home) }
        got = await now(list("Three of One"))
        let turned = await rules.pick(from: all)
        check("other rules", worked && got.map(\.title) == turned.map(\.title) && got.count == min(3, wanted.count), "\(got.map(\.title)) \(turned.map(\.title)) \(store.notice ?? "-")")
        check("without a description", (list("Three of One")?.summary ?? "").isEmpty)
        // Rules no server knows: the app looks after it.
        let odd = SmartRules(filter: filter([rule("length", .exactly, number: (all[0].seconds / 60))]), order: Sorting(.title))
        check("no server does this one", !PlexRules.knows(odd))
        let oddSongs = await odd.pick(from: all)
        worked = await store.saveSmart(nil, title: "Odd", text: "", rules: odd, picture: .none, home: home)
        got = await now(list("Odd"))
        check("kept by the app", worked && list("Odd").map { SmartLists.shared.kept[$0.ratingKey] != nil && $0.smart } == true && Set(got.map(\.ratingKey)) == Set(oddSongs.map(\.ratingKey)), "\(got.count) of \(oddSongs.count) \(store.notice ?? "-")")
        if let l = list("Odd"), let stranger = all.first(where: { s in !oddSongs.contains { $0.ratingKey == s.ratingKey } }) {
            try? await client.add([stranger.ratingKey], toPlaylist: l.ratingKey)
            let did = (try? await SmartLists.shared.fill(l.ratingKey)) == true
            let fixed = await now(l)
            check("and put right again", did && Set(fixed.map(\.ratingKey)) == Set(oddSongs.map(\.ratingKey)))
            let again = (try? await SmartLists.shared.fill(l.ratingKey)) == false
            check("nothing to do the second time", again)
        }

        // Copies, merging, doubles.
        store.createPlaylist("One", tracks: Array(songs.prefix(4)))
        _ = await until { list("One")?.count == 4 }
        store.createPlaylist("Two", tracks: Array(songs[2...3]) + Array(other.prefix(2)))
        _ = await until { list("Two")?.count == 4 }
        if let one = list("One") {
            _ = await store.edit(one, title: "One", text: "Mine", from: [], to: [])
            check("described", await until { list("One")?.summary == "Mine" }, list("One")?.summary ?? "-")
        }
        if let one = list("One"), let two = list("Two") {
            let folder = folders.make("Trips", with: one.ratingKey)
            store.duplicate(one)
            check("a copy", await until { list("One Copy")?.count == 4 && list("One Copy")?.summary == "Mine" }, "\(list("One Copy")?.count ?? -1) \(list("One Copy")?.summary ?? "-")")
            check("in the same folder, right after it", folders.folder(folder)?.lists == [one.ratingKey, list("One Copy")?.ratingKey ?? "-"], "\(folders.folder(folder)?.lists ?? [])")
            if let smart = list("Three of One") { store.duplicate(smart); check("a smart copy is smart too", await until { list("Three of One Copy")?.smart == true }, store.notice ?? "-") }
            store.merge([two], into: one, as: nil, once: true, deleting: false)
            check("merged, every song once", await until { list("One")?.count == 6 }, "\(list("One")?.count ?? -1)")
            check("in order", await now(one).map(\.ratingKey) == (Array(songs.prefix(4)) + Array(other.prefix(2))).map(\.ratingKey))
            store.merge([two], into: one, as: "Both", once: false, deleting: false)
            check("merged into a new one, with everything", await until { list("Both")?.count == 10 }, "\(list("Both")?.count ?? -1)")
        }
        if let both = list("Both") {
            let there = await now(both), doubles = Doubles.find(there)
            check("doubles found", doubles.flatMap { $0.songs.dropFirst() }.count >= 4, "\(doubles.map { $0.songs.map(\.title) })")
            store.remove(doubles.flatMap { $0.songs.dropFirst() }, from: both)
            check("and taken out", await until { list("Both")?.count == there.count - doubles.flatMap { $0.songs.dropFirst() }.count })
            check("none left", await Doubles.find(now(both)).isEmpty)

            // In place, as a drag does it.
            let before = await now(both), page = Arranging()
            page.move(both, before, [before[0].id, before[2].id], before[4].id, true)
            let first = page.mine ?? []
            check("shown at once", first.map(\.id) == [1, 3, 4, 0, 2, 5].filter { $0 < before.count }.map { before[$0].id }, "\(first.map(\.title)) from \(before.map(\.title))")
            page.move(both, first, [first[5].id], first[0].id, false)
            let second = page.mine ?? []
            check("another one right after it", second.first?.id == first[5].id)
            _ = await until(3) { false }
            let there2 = await now(both)
            check("the server has the same order", there2.map(\.id) == second.map(\.id), "\(there2.map(\.title))\n   wanted \(second.map(\.title))")
            check("and the page shows that order", Sorting(rawValue: UserDefaults.standard.string(forKey: ListOrder.key(.playlist, both.ratingKey)) ?? "")?.order == .own)

            // A smooth order, by ear.
            var heard: [SmoothOrder.Song] = []
            for song in second {
                let file = Player.shared.file(of: song), name = client.cacheName(for: song)
                let feel: SongFeel? = if let file, let name { await SongFeels.shared.listen(file, name: name, length: song.seconds) } else { nil }
                heard.append(.init(item: song, feel: feel, genres: []))
            }
            print("  heard", heard.filter { $0.feel != nil }.count, "of", heard.count, heard.compactMap { $0.feel.map { "\(Int($0.tempo)) BPM \(Int($0.loudness)) dB" } })
            let smooth = SmoothOrder.sorted(heard), place = Dictionary(uniqueKeysWithValues: heard.map { ($0.item.id, $0) })
            check("all still there, the first stays", Set(smooth.map(\.id)) == Set(second.map(\.id)) && smooth.count == second.count && smooth.first?.id == second.first?.id)
            check("not rougher than before", SmoothOrder.roughness(smooth.compactMap { place[$0.id] }) <= SmoothOrder.roughness(heard) + 0.0001)
            _ = await store.arrange(both, as: smooth, told: "smooth").value
            check("arranged", await now(both).map(\.id) == smooth.map(\.id))
            store.offer?.run()
            _ = await until(3) { false }
            check("and undone", await now(both).map(\.id) == second.map(\.id))
        }
        // Many: quick enough, and better than chance.
        var made: [SmoothOrder.Song] = []
        for i in 0..<1500 { let s = all[i % all.count]; made.append(.init(item: s, feel: nil, genres: [["a", "b", "c", "d"][(i * 7919) % 4]])) }
        let began = Date(), sorted = await Task.detached { [made] in SmoothOrder.sorted(made) }.value
        check("1500 songs in \(String(format: "%.1f", Date().timeIntervalSince(began))) s", sorted.count == 1500 && Date().timeIntervalSince(began) < 20)

        // Folders in the sidebar.
        let mine = (store.playlists ?? []).map(\.ratingKey)
        folders.replaceAll([])
        let id = folders.make("Trips", with: mine[1]); folders.put(mine[0], in: id)
        check("in a folder, in order", folders.folder(id)?.lists == [mine[1], mine[0]])
        folders.put(mine[0], in: id, at: 0); check("moved in it", folders.folder(id)?.lists == [mine[0], mine[1]])
        let rows = layout.rows(.playlists)
        check("rows of the sidebar", rows.contains { $0.entry.folder?.id == id } && rows.filter { $0.parent == id }.map { $0.entry.playlist?.ratingKey } == [mine[0], mine[1]] && rows.count == mine.count + 1, "\(rows.map(\.id))")
        folders.toggle(id); check("closed", layout.rows(.playlists).allSatisfy { $0.parent == nil } && layout.rows(.playlists).count == mine.count - 1)
        folders.put(mine[0], in: nil); check("out again", folders.home(of: mine[0]) == nil && folders.loose(store.playlists ?? []).contains { $0.ratingKey == mine[0] })
        nav.open(.playlistFolder(id: id)); folders.remove(id)
        check("a deleted folder keeps its playlists", folders.all.isEmpty && layout.rows(.playlists).count == mine.count)
        nav.path = []; nav.section = .home

        // Collections: name, words, order.
        store.createCollection("Shelf", with: albums[0])
        _ = await until { store.collections?.contains { $0.title == "Shelf" } == true }
        if let shelf = store.collections?.first(where: { $0.title == "Shelf" }) {
            for album in albums[1...3] { store.add(album, toCollection: shelf); try? await Task.sleep(for: .milliseconds(400)) }
            let inside = (try? await client.collectionItems(shelf.ratingKey)) ?? []
            check("four albums in it", inside.count == 4, "\(inside.count)")
            if client.canSort(collection: shelf.ratingKey), inside.count == 4 {
                let page = Arranging()
                page.move(shelf, inside, [inside[3].id], inside[0].id, false)
                _ = await until(2) { false }
                let after = (try? await client.collectionItems(shelf.ratingKey)) ?? []
                check("sorted by hand", after.map(\.id) == [3, 0, 1, 2].map { inside[$0].id }, "\(after.map(\.title)) from \(inside.map(\.title))")
            } else { print("  collections can't be sorted there") }
            let picture = NSImage(size: NSSize(width: 900, height: 500), flipped: false) { NSColor.orange.setFill(); $0.fill(); return true }
            let jpeg = picture.tiffRepresentation.flatMap { PictureCut.open($0) }.flatMap { PictureCut.jpeg($0, PictureCut()) }?.0 ?? Data(), old = shelf.thumb
            let worked = await store.edit(shelf, title: "Shelf Two", text: "Four of them", from: [], to: [], picture: .new(jpeg))
            func new() -> Item? { store.collections?.first { $0.title == "Shelf Two" } }
            check("renamed, described and with a picture", worked && new()?.summary == "Four of them" && new()?.thumb != old && new()?.thumb != nil, "\(String(describing: new()?.summary)) \(new()?.thumb ?? "-") \(store.notice ?? "-")")
            if let shelf = new() {
                let with = shelf.thumb, worked = await store.edit(shelf, title: "Shelf Two", from: [], to: [], picture: .automatic)
                check("and without the picture again", worked && new()?.thumb != with, "\(store.notice ?? "-")")
            }
        }
        // What a search or a filter means as rules.
        let search = PartFilter.search("neon"), kit = MusicFilter.kit(.track), found = await SmartRules(filter: search, order: Sorting(.title)).pick(from: all)
        check("a search as rules", search.rules.count == 3 && kit.isOn(search) && !found.isEmpty && found.allSatisfy { [$0.title, $0.artistName, $0.albumName, $0.grandparentTitle ?? ""].contains { $0.localizedCaseInsensitiveContains("neon") } }, "\(found.count)")
        check("album rules for songs", MusicFilter.songRules(filter([rule("title", .contains, text: "x"), rule("year", .atLeast, number: 2000)]), from: .album)?.filter.rules.map(\.field) == ["album", "year"] && MusicFilter.songRules(filter([rule("plays", .atLeast, number: 3)]), from: .album) == nil)
        folders.replaceAll([])
        for id in SmartLists.shared.kept.keys { SmartLists.shared.set(nil, for: id) }
        _ = try? await URLSession.shared.data(from: URL(string: url + "/test/reset")!)
        print(failed == 0 ? "All fine" : "\(failed) failed")
    }
}
#endif
