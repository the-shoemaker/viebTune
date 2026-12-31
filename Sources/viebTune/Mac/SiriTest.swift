#if DEV
import AppIntents
import SwiftUI

extension DevTools {
    /// Does everything Shortcuts and Siri can ask for, against a pretend server. Without a sound.
    @MainActor static func testSiri() async {
        let player = Player.shared
        var bad = 0
        func check(_ what: String, _ ok: Bool, _ more: @autoclosure () -> String = "") { print(ok ? "✓" : "✗", what, ok ? "" : more()); if !ok { bad += 1 } }
        func fails(_ what: String, _ run: () async throws -> Void) async { do { try await run(); check(what, false, "it worked") } catch { check(what, true); print("   ", (error as? SiriProblem).map { String(localized: $0.localizedStringResource) } ?? error.localizedDescription) } }
        player.setVolume(0)
        // Right at the start, as when the system wakes the app for it.
        do {
            let all = await Catalog.suggested()
            check("suggestions", all.count > 5, "\(all.count)")
            check("each only once", Set(all.map(\.id)).count == all.count)
            for kind in MusicThing.Kind.allCases {
                guard let one = kind == .track ? await Catalog.find("Violet Hour").first(where: { $0.kind == .track }) : (LibraryStore.shared.lists(kind).first) else { check("has a \(kind)", false); continue }
                check("\(kind) is found by its id", await Catalog.things([one.id]).first == one)
                check("\(kind) is found by its name", await Catalog.find(one.title).prefix(8).contains { $0.title == one.title }, one.title)
                _ = try await PlayMusicIntent(one).perform()
                check("plays a \(kind)", player.isPlaying && player.audio.position > 0, "\(player.isPlaying) \(player.audio.position)")
                if kind == .track { check("the right song", player.track?.title == one.title, player.track?.title ?? "-") }
            }
            let misheard = await Catalog.find("paper lantern")
            check("found when misheard", misheard.first?.title == "The Paper Lanterns", "\(misheard.prefix(3).map(\.title))")
            check("nothing for nonsense", await Catalog.find("xqzzwv").isEmpty)
            await fails("an album that's gone") { _ = try await PlayMusicIntent(MusicThing(kind: .album, key: "nothere", title: "Gone")).perform() }
            let song = await Catalog.find("Undertow").first { $0.kind == .track }
            if let song {
                var queue = QueueMusicIntent(); queue.music = song; queue.place = .next
                _ = try await queue.perform()
                check("next in the queue", player.upcoming.first?.track.title == song.title, "\(player.upcoming.prefix(3).map(\.track.title))")
            }
            _ = try await ShuffleLibraryIntent().perform()
            check("shuffles everything", player.isPlaying && player.upcoming.count > 30, "\(player.upcoming.count)")
            player.pause()
            _ = try await ResumeIntent().perform()
            check("goes on", player.isPlaying)
            _ = try await StartRadioIntent().perform()
            check("radio", player.isPlaying && !player.upcoming.isEmpty, "\(player.upcoming.count)")
            var timer = SleepTimerIntent(); timer.minutes = 20
            _ = try await timer.perform()
            check("sleep timer", SleepTimer.shared.goal != nil)
            timer.minutes = 0; _ = try await timer.perform()
            check("and off", SleepTimer.shared.goal == nil)
            let now = try await WhatsPlayingIntent().perform().value
            check("what's playing", now?.title == player.track?.title, now?.title ?? "-")
            _ = try await FavoriteSongIntent().perform()
            check("favorite", player.track.map { LibraryStore.shared.stars($0) } == 5)
            if #available(macOS 27, *), let album = LibraryStore.shared.lists(.album).last {
                var siri = SiriPlayIntent(); siri.audioEntity = .album(SiriAlbum(album)); siri.playbackAttributes = [.repeat]
                _ = try await siri.perform()
                check("the new Siri plays an album", player.isPlaying && player.contextTitle == album.title, player.contextTitle ?? "-")
                check("and repeats it", player.repeatMode == .all)
                player.setRepeat(.off)
            }
        } catch { check("all of it", false, "\(error)") }
        player.pause()
        print(bad == 0 ? "All fine." : "\(bad) failed.")
    }
}
private extension LibraryStore {
    func lists(_ kind: MusicThing.Kind) -> [MusicThing] {
        let all: [Item]? = switch kind { case .album: albums; case .artist: artists; case .playlist: playlists; case .collection: collections; case .track: nil }
        return (all ?? []).compactMap { MusicThing($0) }
    }
}
#endif
