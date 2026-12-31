#if DEV
import AppKit

extension DevTools {
    @MainActor static func libraryIsThere() async -> (any MusicClient)? {
        let store = LibraryStore.shared
        for _ in 0..<400 {
            if store.playlists?.isEmpty == false, store.albums?.isEmpty == false, store.collections != nil, SongIndex.shared.songs?.isEmpty == false { return store.client }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return nil
    }

    /// Out of the app and back in, in every format, with songs that are missing and come back:
    ///     VIEBTUNE_SERVER=http://127.0.0.1:32499 VIEBTUNE_SHOW=transfertest viebTune
    @MainActor static func testTransfer() async {
        let store = LibraryStore.shared, url = (AppInfo.env["VIEBTUNE_SERVER"] ?? "").split(separator: ",").first.map(String.init) ?? "", folders = PlaylistFolders.shared, bar = SidebarLayout.shared, missing = MissingSongs.shared
        var failed = 0
        func check(_ name: String, _ ok: Bool, _ got: @autoclosure () -> String = "") { if !ok { failed += 1 }; print(ok ? "✓" : "✗", name, ok ? "" : got()); fflush(stdout) }
        func until(_ seconds: Double = 8, _ ready: () -> Bool) async -> Bool { for _ in 0..<Int(seconds * 20) { if ready() { return true }; try? await Task.sleep(for: .milliseconds(50)) }; return ready() }
        func ask(_ what: String) async -> String { ((try? await URLSession.shared.data(from: HTTP.url(url + "/test/" + what)!))?.0).map { String(decoding: $0, as: UTF8.self) } ?? "?" }
        func list(_ title: String) -> Item? { store.playlists?.first { $0.title == title } }

        // Names.
        for (a, b) in [("Song (feat. Somebody)", "Song"), ("Song - 2011 Remaster", "Song"), ("Song [Remastered 2009]", "song"), ("Song feat. X", "Song"), ("Sgt. Pepper’s", "Sgt Peppers")] { check("“\(a)” is “\(b)”", SongMatcher.bare(a) == SongMatcher.bare(b), SongMatcher.bare(a)) }
        for (a, b) in [("Song (Live)", "Song"), ("Song (Acoustic)", "Song"), ("Song - Live 2011 Remaster", "Song"), ("Song (Part 2)", "Song"), ("(Deluxe)", "(Remastered)")] { check("“\(a)” isn’t “\(b)”", SongMatcher.bare(a) != SongMatcher.bare(b)) }
        check("artists apart", SongMatcher.artists("Simon & Garfunkel feat. X").isSuperset(of: ["simon", "garfunkel", "x"]), "\(SongMatcher.artists("Simon & Garfunkel feat. X"))")
        check("nobody in particular", SongMatcher.artists("Various Artists").isEmpty)

        // Every format there and back.
        var file = LibraryFile()
        file.songs = [.init(title: "One, \"Two\"; Three", artist: "Ä & Ö", album: "First\nLine", albumArtist: "Ä", disc: 1, track: 2, seconds: 181.5, year: 1999, genres: ["Pop", "Rock"], rating: 4.5, plays: 3, lastPlayed: 1_700_000_000, added: 1_600_000_000, file: "/music/Ä/First/02 One.flac"), .init(title: "Zwei", artist: "B")]
        file.playlists = [.init(title: "Mix: A/B", text: "Hello", entries: [1, 0, 1])]
        do {
            let own = try LibraryFile(file.json(), named: "x.json")
            check("own file", own.songs == file.songs && own.playlists[0].entries == [1, 0, 1] && own.playlists[0].text == "Hello")
            let m3u = try LibraryFile(Data(file.m3u(file.playlists[0]).utf8), named: "x.m3u8")
            check("M3U", m3u.playlists[0].title == "Mix: A/B" && m3u.songs.map(\.title) == ["Zwei", "One, \"Two\"; Three", "Zwei"] && m3u.songs[1].artist == "Ä & Ö" && m3u.songs[1].album == "First Line" && m3u.songs[1].seconds == 182, "\(m3u.songs)")
            let csv = try LibraryFile(Data([0xEF, 0xBB, 0xBF]) + Data(file.csv(file.songs).utf8), named: "Table.csv")
            check("CSV", csv.playlists[0].title == "Table" && csv.songs[0].title == file.songs[0].title && csv.songs[0].album == "First\nLine" && csv.songs[0].seconds == 181.5 && csv.songs[0].rating == 4.5 && csv.songs[0].year == 1999, "\(csv.songs)")
            let bare = try LibraryFile(Data("D:\\Music\\The Band\\The Album\\03 - The Song.mp3\r\n/a/b/1-04 Other.flac\n".utf8), named: "old.m3u")
            check("M3U with only paths", bare.songs[0].title == "The Song" && bare.songs[0].artist == "The Band" && bare.songs[0].album == "The Album" && bare.songs[1].title == "Other", "\(bare.songs)")
            let spotify = try LibraryFile(Data("Track URI,Track Name,Album Name,Artist Name(s),Album Release Date,Track Duration (ms)\nspotify:track:1,Hey,Al,\"A, B\",2001-05-04,200000\n".utf8), named: "Liked.csv")
            check("CSV from elsewhere", spotify.songs[0].title == "Hey" && spotify.songs[0].artist == "A, B" && spotify.songs[0].seconds == 200 && spotify.songs[0].year == 2001, "\(spotify.songs)")
            let short = try LibraryFile(Data("Title;Artist;Duration\nHey;You;3:45\n".utf8), named: "a.csv")
            check("CSV with semicolons", short.songs[0].seconds == 225)
            let xspf = try LibraryFile(Data("<?xml version=\"1.0\"?><playlist version=\"1\" xmlns=\"http://xspf.org/ns/0/\"><title>T</title><trackList><track><title>A &amp; B</title><creator>C</creator><duration>1000</duration></track></trackList></playlist>".utf8), named: "a.xspf")
            check("XSPF", xspf.playlists[0].title == "T" && xspf.songs[0].title == "A & B" && xspf.songs[0].seconds == 1)
            let xml = try PropertyListSerialization.data(fromPropertyList: ["Tracks": ["7": ["Name": "Hey", "Artist": "You", "Total Time": 3000, "Rating": 80]], "Playlists": [["Name": "All", "Master": true], ["Name": "P", "Playlist Items": [["Track ID": 7], ["Track ID": 7]]]]], format: .xml, options: 0)
            let music = try LibraryFile(xml, named: "Library.xml")
            check("Apple Music", music.playlists.map(\.title) == ["P"] && music.playlists[0].entries == [0, 0] && music.songs[0].rating == 4 && music.songs[0].seconds == 3)
        } catch { check("formats", false, "\(error)") }
        for (name, data) in [("a.json", Data("{\"no\"".utf8)), ("a.zip", Data([0x50, 0x4B, 3, 4, 0, 0, 0, 1, 2])), ("a.bin", Data([1, 2, 3])), ("a.csv", Data("x,y\n1,2".utf8)), ("a.m3u", Data())] { check("no nonsense from \(name)", (try? LibraryFile(data, named: name)) == nil) }

        // The whole library.
        _ = await ask("reset")
        folders.replaceAll([]); missing.clear()
        for id in SmartLists.shared.kept.keys { SmartLists.shared.set(nil, for: id) }
        for pin in bar.pins { bar.pin(pin, false) }
        store.reload(); try? await Task.sleep(for: .seconds(2))
        guard let client = await libraryIsThere(), let albums = store.albums, let songs = SongIndex.shared.songs else { return print("no library") }
        func inside(_ item: Item?) async -> [String] { guard let item else { return [] }; return ((try? await AnswerCache.$fresh.withValue(true) { try await client.tracks(ofPlaylist: item.ratingKey) }) ?? []).map(\.title) }

        var rules = SmartRules(); rules.filter = .search("e"); rules.order = Sorting(.title)
        _ = await store.saveSmart(nil, title: "With an E", text: "It fills itself", rules: rules, picture: .none, home: client.smartHomes.first?.id)
        store.createPlaylist("Trip", tracks: [songs[0], songs[7], songs[1], songs[8], songs[2]])
        guard await until(8, { list("Trip") != nil && list("With an E") != nil }), let trip = list("Trip") else { return print("no playlists") }
        let cover = NSImage(size: NSSize(width: 300, height: 300), flipped: false) { NSColor.orange.setFill(); $0.fill(); return true }.tiffRepresentation.flatMap { Exporter.jpeg($0, side: 300) }
        _ = await store.edit(trip, title: "Trip", text: "To the sea", from: [], to: [], picture: cover.map { .new($0) } ?? .none)
        let folder = folders.make("On the road"); folders.put(trip.ratingKey, in: folder)
        bar.pin(albums[2], true); bar.pin(songs[3], true)
        if let library = store.library {
            try? await client.createCollection("Bound", with: albums[3], library: library.id)
            store.reload(); _ = await until(8, { store.collections?.contains { $0.title == "Bound" } == true })
            if let bound = store.collections?.first(where: { $0.title == "Bound" }) { bar.pin(bound, true) }
        }
        let before = await inside(list("Trip")), smartBefore = await inside(list("With an E"))
        let zip: URL
        do {
            let began = Date()
            let whole = try await Exporter.library(covers: true) { _, _ in }
            zip = try await Exporter.save(whole)
            print("  \(whole.songs.count) songs, \(whole.playlists.count) playlists, \(whole.files.count) pictures,", (try? zip.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0, "bytes, \(String(format: "%.1f", Date().timeIntervalSince(began))) s")
            check("where the files are", whole.songs.allSatisfy { $0.file?.isEmpty == false }, whole.songs.first?.file ?? "-")
            check("nothing secret", !String(decoding: try whole.json(), as: UTF8.self).contains(client.token) || client.token.count < 6)
            if let keep = AppInfo.env["VIEBTUNE_KEEP"] { try? FileManager.default.removeItem(atPath: keep); try FileManager.default.copyItem(atPath: zip.path, toPath: keep) }
        } catch { return print("✗ export", error) }

        // Into the same library, once it has forgotten all that.
        _ = await ask("reset"); _ = await ask("lose?album=" + (albums.first { $0.ratingKey == songs[7].parentRatingKey }?.title ?? "").addingPercentEncoding(withAllowedCharacters: .alphanumerics)!)
        folders.replaceAll([]); for pin in bar.pins { bar.pin(pin, false) }
        for id in SmartLists.shared.kept.keys { SmartLists.shared.set(nil, for: id) }
        SongIndex.shared.clear(); store.reload(); try? await Task.sleep(for: .seconds(2))
        guard await libraryIsThere() != nil, await until(8, { list("Trip") == nil }) else { return print("no second library") }
        let importer = Importer.shared
        importer.isWatched = true; importer.open([zip])
        guard await until(20, { if case .ready = importer.phase { true } else if case .failed = importer.phase { true } else { false } }), case .ready(let plan) = importer.phase else { return print("✗ plan", importer.phase) }
        check("one album isn’t here", plan.missing == 6, "\(plan.missing) of \(plan.songs.count)")
        check("known by name", plan.playlists.count == plan.file.playlists.count - 2, "\(plan.playlists.count)")
        importer.start()
        guard await until(60, { if case .done = importer.phase { true } else { false } }), case .done(let outcome) = importer.phase else { return print("✗ import", importer.phase) }
        print("  \(outcome)")
        check("it worked", outcome.problems.isEmpty && outcome.playlists == 2 && outcome.missing == 6)
        check("the playlist is there", await until { list("Trip")?.summary == "To the sea" }, "\(String(describing: list("Trip")))")
        check("with its picture", list("Trip")?.hasOwnPicture == true)
        let lost = Set([songs[7].title, songs[8].title].filter { title in plan.file.songs.indices.contains { plan.songs[$0] == nil && plan.file.songs[$0].title == title } })
        let now = await inside(list("Trip"))
        check("without what’s missing", now == before.filter { !lost.contains($0) } && now.count < before.count, "\(now) of \(before)")
        check("it fills itself again", list("With an E")?.smart == true && list("With an E")?.summary == "It fills itself")
        let smartNow = await inside(list("With an E"))
        check("by the same rules", !smartNow.isEmpty && smartNow.count <= smartBefore.count && Set(smartNow).isSubset(of: smartBefore), "\(smartNow.count) of \(smartBefore.count)")
        check("in its folder", folders.all.map(\.name) == ["On the road"] && folders.all[0].lists == [list("Trip")?.ratingKey ?? "-"], "\(folders.all)")
        check("pinned", Set(bar.pins.map(\.title)) == [albums[2].title, songs[3].title, "Bound"], "\(bar.pins.map(\.title))")
        check("a list of what’s missing", missing.songs.count == 6 && missing.groups.count == 1 && missing.groups[0].cover != nil, "\(missing.groups)")

        // It comes back.
        _ = await ask("find"); SongIndex.shared.clear(); store.reload()
        check("nothing is missing anymore", await until(25, { missing.songs.isEmpty }), "\(missing.songs.count)")
        let after = await inside(list("Trip"))
        check("everything in its place", after == before, "\(after)\n   \(before)")

        // Once more: nothing happens twice.
        importer.reset(); importer.open([zip])
        guard await until(20, { if case .ready = importer.phase { true } else { false } }), case .ready(let again) = importer.phase else { return print("✗ plan 2", importer.phase) }
        check("all of it is here", again.missing == 0 && again.playlists.count == again.file.playlists.count)
        let count = store.playlists?.count ?? 0, shape = folders.all
        let twice = await importer.run(again, importer.choice)
        try? await Task.sleep(for: .seconds(1))
        check("and stays as it is", twice.playlists == 0 && twice.collections == 0 && store.playlists?.count == count && folders.all == shape && bar.pins.count == 3, "\(twice)")

        // One playlist in each format.
        for format in Exporter.Format.allCases {
            do {
                let to = try await Exporter.save(try await Exporter.lists([list("Trip")!]), as: format)
                let plan = try await importer.plan(try LibraryFile(reading: to))
                check("\(format.rawValue): every song found, in order", plan.missing == 0 && plan.file.playlists.count == 1 && plan.file.playlists[0].entries.compactMap { plan.songs[$0]?.title } == before, "\(to.lastPathComponent) \(plan.missing) \(plan.file.playlists.map(\.title))")
            } catch { check(format.rawValue, false, "\(error)") }
        }
        importer.reset(); missing.clear(); folders.replaceAll([]); for pin in bar.pins { bar.pin(pin, false) }
        _ = await ask("reset")
        print(failed == 0 ? "All fine." : "\(failed) failed.")
    }

    /// Its windows and pages as pictures: transfertour:/folder. Takes four albums out of the pretend library meanwhile.
    @MainActor static func tourTransfer(_ folder: String) async {
        let store = LibraryStore.shared, nav = Navigator.shared, importer = Importer.shared, url = (AppInfo.env["VIEBTUNE_SERVER"] ?? "").split(separator: ",").first.map(String.init) ?? ""
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        MissingSongs.shared.clear()
        guard await libraryIsThere() != nil, let albums = store.albums else { return }
        var n = 0
        func shoot(_ name: String, _ wait: Double = 1.6) async { try? await Task.sleep(for: .seconds(wait)); n += 1; photograph(to: "\(folder)/\(String(format: "%02d", n))-\(name).png") }
        func settings(_ name: String, _ wait: Double = 1) async { try? await Task.sleep(for: .seconds(wait)); n += 1; if let window = SettingsWindow.window, let image = picture(window) { write(image, "\(folder)/\(String(format: "%02d", n))-\(name).png") } }
        func until(_ ready: () -> Bool) async { for _ in 0..<400 where !ready() { try? await Task.sleep(for: .milliseconds(50)) } }
        nav.playlistSheet = .export(nil); await shoot("export-library"); nav.playlistSheet = nil; try? await Task.sleep(for: .seconds(0.7))
        if let list = store.playlists?.first { nav.playlistSheet = .export([list]); await shoot("export-playlist"); nav.playlistSheet = nil; try? await Task.sleep(for: .seconds(0.7)) }
        nav.playlistSheet = .importing; await shoot("import")
        importer.open([URL(fileURLWithPath: "/etc/hosts")]); await shoot("import-nonsense")
        do {
            let zip = try await Exporter.save(try await Exporter.library(covers: true) { _, _ in }), keep = URL(fileURLWithPath: folder + "/library.zip")
            try? FileManager.default.removeItem(at: keep); try FileManager.default.copyItem(at: zip, to: keep)
            for album in albums.prefix(4) { _ = try? await URLSession.shared.data(from: URL(string: url + "/test/lose?album=" + album.title.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!)!) }
            SongIndex.shared.clear(); store.reload(); try? await Task.sleep(for: .seconds(2)); _ = await libraryIsThere()
            importer.open([keep]); await until { if case .ready = importer.phase { true } else { false } }
            await shoot("import-ready"); importer.choice.taken = .twice
            importer.start(); await shoot("import-working", 0.25)
            await until { if case .done = importer.phase { true } else { false } }
            await shoot("import-done"); nav.playlistSheet = nil; try? await Task.sleep(for: .seconds(1))
            importer.open([keep]); await until { if case .ready = importer.phase { true } else { false } }
            importer.isWatched = false; importer.start(); await until { store.offer != nil }; await shoot("notice", 0.8)
        } catch { print(error) }
        SettingsWindow.show("transfer"); await settings("settings", 1.5)
        SettingsWindow.show("transfer/missing"); await settings("missing")
        #if !STORE
        if let group = MissingSongs.shared.groups.first, Lidarr.shared.isOn { await MissingSongs.shared.request(group); await settings("requested", 0.5) }
        #endif
        MissingSongs.shared.clear(); await settings("nothing-missing")
        _ = try? await URLSession.shared.data(from: URL(string: url + "/test/reset")!)
        print("toured", n)
    }

    /// Brings in what another server exported, and says what became of it.
    @MainActor static func testImport(_ path: String) async {
        let importer = Importer.shared, store = LibraryStore.shared
        MissingSongs.shared.clear(); PlaylistFolders.shared.replaceAll([])
        guard await libraryIsThere() != nil else { return print("no library") }
        importer.isWatched = true; importer.open([URL(fileURLWithPath: path)])
        for _ in 0..<400 { if case .ready = importer.phase { break }; if case .failed = importer.phase { break }; try? await Task.sleep(for: .milliseconds(50)) }
        guard case .ready(let plan) = importer.phase else { return print("✗", importer.phase) }
        print("\(plan.found) of \(plan.songs.count) songs, \(plan.albums.count { $0 != nil }) of \(plan.albums.count) albums, \(plan.artists.count { $0 != nil }) of \(plan.artists.count) artists, \(plan.rated.count) ratings")
        print(await importer.run(plan, importer.choice))
        try? await Task.sleep(for: .seconds(1))
        for list in (store.playlists ?? []) + (store.collections ?? []) { print(list.kind.rawValue, list.title, list.holds ?? "", list.smart ? "smart" : "", list.hasOwnPicture ? "own picture" : "", list.summary ?? "") }
        print("folders", PlaylistFolders.shared.all.map { "\($0.name): \($0.lists.count)" }, "pins", SidebarLayout.shared.pins.map(\.title), "missing", MissingSongs.shared.songs.count)
        MissingSongs.shared.clear(); PlaylistFolders.shared.replaceAll([])
    }
}
#endif
