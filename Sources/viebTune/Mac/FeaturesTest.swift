#if DEV
import AppKit

/// Radio, sleep timer, several songs at once and playlist pictures, against a pretend server.
///
///     VIEBTUNE_SERVER=http://127.0.0.1:32499 VIEBTUNE_SHOW=featurestest viebTune
extension DevTools {
    /// Three songs of the page that's open, for a picture.
    @MainActor static func choose() async {
        guard let songs = try? await LibraryStore.shared.client?.tracks(ofAlbum: "200") else { return }
        let all = songs.map { SongSelection.Song(id: $0.id, item: $0) }, list = UUID()
        SongSelection.shared.begin(all[0].id, in: list, of: all, playlist: nil)
        SongSelection.shared.toggle(all[1].id); SongSelection.shared.toggle(all[3].id)
    }

    @MainActor static func testFeatures() async {
        let store = LibraryStore.shared, player = Player.shared, url = AppInfo.env["VIEBTUNE_SERVER"] ?? "", chosen = SongSelection.shared, sleep = SleepTimer.shared
        func check(_ name: String, _ ok: Bool, _ got: String = "") { print(ok ? "✓" : "✗", name, ok ? "" : got); fflush(stdout) }
        func until(_ seconds: Double = 6, _ ready: () -> Bool) async -> Bool {
            for _ in 0..<Int(seconds * 20) { if ready() { return true }; try? await Task.sleep(for: .milliseconds(50)) }
            return ready()
        }
        func log() async -> String { ((try? await URLSession.shared.data(from: URL(string: url + "/test/log")!))?.0).map { String(decoding: $0, as: UTF8.self) } ?? "?" }
        func list(_ title: String) -> Item? { store.playlists?.first { $0.title == title } }
        _ = try? await URLSession.shared.data(from: URL(string: url + "/test/reset")!)
        store.reload()
        try? await Task.sleep(for: .seconds(2))
        guard await until(20, { store.playlists?.isEmpty == false && store.albums?.isEmpty == false }), let client = store.client, let albums = store.albums else { print("✗ no library"); return }
        let songs = (try? await client.tracks(ofAlbum: albums[0].ratingKey)) ?? [], other = (try? await client.tracks(ofAlbum: albums[3].ratingKey)) ?? []
        func now() -> String? { player.track?.ratingKey }

        // Radio
        let autoplay = player.autoplay
        player.autoplay = false
        player.play(songs, startingAt: 0, shuffled: false, context: albums[0].ratingKey, title: "x")
        _ = await until { player.isPlaying && player.position > 0.5 }
        player.addToQueue([other[0]])
        let id = player.current?.id, at = player.position
        player.startRadio(from: songs[0])
        check("radio finds songs without autoplay", await until(10) { player.radio != nil && player.upcoming(.context).count >= 5 }, "\(player.upcoming(.context).count)")
        check("the song plays on", player.current?.id == id && player.position >= at && player.isPlaying)
        check("your own pick stays first", player.upcoming.first?.track.ratingKey == other[0].ratingKey)
        check("nothing twice, nothing of the song itself", Set(player.upcoming.map(\.track.ratingKey)).count == player.upcoming.count && !player.upcoming.dropFirst().contains { $0.track.ratingKey == songs[0].ratingKey })
        check("it has a name", player.contextTitle?.contains(songs[0].title) == true && player.contextID == nil, player.contextTitle ?? "-")
        check("nothing of the album is left", !player.upcoming(.context).contains { $0.track.parentRatingKey == albums[0].ratingKey })
        for _ in 0..<(player.upcoming.count - 1) { player.next() }
        check("it goes on when it runs low", await until(10) { player.upcoming.count >= 5 }, "\(player.upcoming.count)")
        player.startRadio(from: albums[3])
        check("radio from an album starts with one of its songs", await until(10) { other.contains { $0.ratingKey == now() } && player.upcoming(.context).count >= 5 }, "\(player.track?.title ?? "-") of \(player.track?.albumName ?? "-"), not \(albums[3].title), \(player.upcoming.count) follow, radio \(player.radio?.title ?? "-"), found nothing \(player.autoplayFoundNothing), \(store.notice ?? "-")")
        player.startRadio(from: songs[2])
        check("and another one right after it", await until(10) { now() == songs[2].ratingKey && player.upcoming(.context).count >= 5 }, "\(player.upcoming.count)")
        player.autoplay = true
        player.play([other[1]], startingAt: 0)
        check("a single song is followed by autoplay", await until(10) { player.upcoming(.autoplay).count >= 3 }, "\(player.upcoming.count)")
        player.autoplay = false
        player.play(songs, startingAt: 0, shuffled: false, context: albums[0].ratingKey, title: "x")
        check("something else ends it", player.radio == nil && player.upcoming(.context).map(\.track.ratingKey) == songs.dropFirst().map(\.ratingKey))

        // Sleep timer
        _ = await until { player.isPlaying && player.position > 0.3 }
        sleep.stopAfterSong()
        check("no next song is prepared", player.nextAudio == nil && sleep.told != nil)
        player.seek(to: player.duration - 1.5)
        check("stops after the song", await until(8) { !player.isPlaying }, "\(player.position)")
        check("with the next one ready", now() == songs[1].ratingKey && player.position < 0.3 && sleep.goal == nil, "\(player.track?.title ?? "-") \(player.position)")
        let still = player.position; try? await Task.sleep(for: .seconds(1))
        check("and quiet", abs(player.position - still) < 0.05)
        player.resume()
        check("goes on when you want", await until(5) { player.position > 0.5 && player.isPlaying })
        check("and then again by itself", player.nextAudio != nil)
        sleep.stopAfterSong(); sleep.turnOff()
        check("turned off, the next song is back", player.nextAudio != nil && sleep.goal == nil)
        // The song may finish: nothing follows it.
        sleep.finishesSong = true
        player.seek(to: player.duration - 7)
        sleep.set(minutes: 0.04)
        check("until then, the next song is ready", player.nextAudio != nil)
        try? await Task.sleep(for: .seconds(3.5))
        check("time is up, and it plays on", player.isPlaying && player.fading == nil && sleep.waitsForSongEnd && player.nextAudio == nil)
        check("until the song is over", await until(8) { !player.isPlaying } && now() == songs[2].ratingKey && sleep.goal == nil, player.track?.title ?? "-")
        check("it says why", sleep.stopped != nil)
        player.resume(); _ = await until { player.isPlaying && player.position > 0.3 }
        check("no longer when it plays", sleep.stopped == nil)
        // Or it fades.
        sleep.finishesSong = false
        player.seek(to: 0)
        sleep.set(minutes: 0.1)
        check("set for a time", { if case .at = sleep.goal { true } else { false } }() && player.nextAudio != nil)
        try? await Task.sleep(for: .seconds(2))
        check("it fades", player.fading == .falling && player.isPlaying)
        check("slowly", await { try? await Task.sleep(for: .seconds(11)); return player.isPlaying && player.fading == .falling }())
        check("and stops", await until(22) { !player.isPlaying } && sleep.goal == nil && sleep.stopped != nil)
        check("back where the fade began", player.position < 4, "\(player.position)")
        sleep.playsAgain(); sleep.finishesSong = true

        // Several songs
        let rows = songs.map { SongSelection.Song(id: $0.id, item: $0) }, page = UUID()
        chosen.begin(rows[3].id, in: page, of: rows, playlist: nil); chosen.toggle(rows[0].id); chosen.toggle(rows[2].id)
        check("in the order of the list", chosen.songs.map(\.ratingKey) == [0, 2, 3].map { songs[$0].ratingKey })
        chosen.changed(page, to: Array(rows.prefix(3)))
        check("what's gone isn't chosen any more", chosen.ids.count == 2)
        chosen.chooseAll(); check("all of them", chosen.hasAll && chosen.ids.count == 3)
        chosen.toggle(rows[0].id); chosen.toggle(rows[1].id); chosen.toggle(rows[2].id)
        check("nothing chosen ends it", chosen.list == nil)

        store.createPlaylist("Many", tracks: songs + Array(other.prefix(3)))
        _ = await until { list("Many")?.count == songs.count + 3 }
        let before = (try? await client.tracks(ofPlaylist: list("Many")!.ratingKey)) ?? []
        store.remove([before[1], before[2], before[5], before[8]], from: list("Many")!)
        check("four taken out", await until { list("Many")?.count == before.count - 4 }, "\(list("Many")?.count ?? -1) of \(before.count)")
        _ = await until { store.offer != nil }
        store.offer?.run()
        check("and brought back", await until { list("Many")?.count == before.count && store.notice?.contains("4") == true }, "\(list("Many")?.count ?? -1) \(store.notice ?? "-")")
        let after = (try? await AnswerCache.$fresh.withValue(true) { try await client.tracks(ofPlaylist: list("Many")!.ratingKey) }) ?? []
        check("each where it was", after.map(\.ratingKey) == before.map(\.ratingKey), "\(after.map(\.title)) instead of \(before.map(\.title))")

        // A picture of its own
        let old = list("Many")?.thumb
        let picture = NSImage(size: NSSize(width: 900, height: 500), flipped: false) { NSColor.orange.setFill(); $0.fill(); return true }
        let square = picture.tiffRepresentation.flatMap { PictureCut.open($0) }.flatMap { PictureCut.jpeg($0, PictureCut()) }
        check("made square", square.map { $0.1.size.width == $0.1.size.height && $0.0.starts(with: [0xff, 0xd8]) } == true, "\(square?.1.size ?? .zero)")
        check("not a picture, no crash", PictureCut.open(Data("no".utf8)) == nil)
        if let jpeg = square?.0 {
            let worked = await store.edit(list("Many")!, title: "Many", from: after, to: after, picture: .new(jpeg))
            let said = await log()
            check("the server took it", worked && said.contains("picture for Many image/jpeg"), store.notice ?? "-")
            check("and it shows", list("Many")?.thumb != old && list("Many")?.thumb != nil, "\(old ?? "-") \(list("Many")?.thumb ?? "-")")
        }
        player.autoplay = autoplay
        _ = try? await URLSession.shared.data(from: URL(string: url + "/test/reset")!)
    }
}
#endif
