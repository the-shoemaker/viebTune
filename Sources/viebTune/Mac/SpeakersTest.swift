#if DEV
import CoreAudio
import SwiftUI

extension DevTools {
    /// Moves the sound between the Mac's speaker and one that's made up for this, takes that away while it plays, and brings it back. Without a sound.
    @MainActor static func testSpeakers() async {
        let player = Player.shared, speakers = Speakers.shared, store = LibraryStore.shared
        var bad = 0
        func check(_ what: String, _ ok: Bool, _ more: @autoclosure () -> String = "") { print(ok ? "✓" : "✗", what, ok ? "" : more()); if !ok { bad += 1 } }
        func until(_ time: Double = 5, _ ready: () -> Bool) async -> Bool { for _ in 0..<Int(time * 20) { if ready() { return true }; try? await Task.sleep(for: .milliseconds(50)) }; return ready() }
        func goesOn() async -> Bool { let from = player.audio.position; try? await Task.sleep(for: .seconds(1)); let to = player.audio.position; return to - from > 0.6 && to - from < 1.4 }
        speakers.choose(nil); player.setVolume(0)
        guard await libraryIsThere() != nil, let songs = SongIndex.shared.songs, let mac = speakers.standard else { return print("no library") }
        print(speakers.all)
        player.play(Array(songs.prefix(3)), startingAt: 0)
        _ = await until(10) { player.audio.position > 0.5 }
        check("plays like the Mac", await goesOn())
        speakers.choose(speakers.all.first { $0.uid == mac.uid }); try? await Task.sleep(for: .seconds(0.4))
        check("plays on the chosen one", await goesOn(), "\(player.audio.position)")
        check("it's told where", Output.now?.name == mac.name)

        var made = AudioObjectID(0)
        func make() -> Bool { AudioHardwareCreateAggregateDevice([kAudioAggregateDeviceUIDKey: "viebtune.test", kAudioAggregateDeviceNameKey: "Pretend Headphones", kAudioAggregateDeviceIsPrivateKey: 0, kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: mac.uid]]] as CFDictionary, &made) == noErr }
        guard make() else { return print("✗ no pretend speaker") }
        check("a new one shows up", await until { speakers.all.contains { $0.uid == "viebtune.test" } }, "\(speakers.all)")
        speakers.choose(speakers.all.first { $0.uid == "viebtune.test" }); try? await Task.sleep(for: .seconds(0.4))
        check("plays on it", await goesOn(), "\(player.audio.position)")
        check("and says so", Output.now?.name == "Pretend Headphones" && speakers.now?.symbol == "headphones", "\(String(describing: speakers.now))")
        let window = NSHostingView(rootView: SpeakerList().frame(width: 250).padding(8).background(.background))
        window.frame.size = window.fittingSize
        if let folder = AppInfo.env["VIEBTUNE_KEEP"], let image = window.bitmapImageRepForCachingDisplay(in: window.bounds) { window.cacheDisplay(in: window.bounds, to: image); try? image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder + "/list.png")) }
        AudioHardwareDestroyAggregateDevice(made)
        check("gone: the music stops", await until { !player.isPlaying && speakers.isAway }, "\(player.isPlaying) \(speakers.isAway)")
        check("and it's explained", store.notice?.contains("Pretend Headphones") == true, store.notice ?? "-")
        player.resume(); _ = await until { player.audio.position > 0 }; try? await Task.sleep(for: .seconds(0.4))
        check("goes on on the Mac's", await goesOn() && speakers.now?.uid == mac.uid)
        if make() {
            check("back again", await until { !speakers.isAway }); try? await Task.sleep(for: .seconds(0.5))
            check("and it moves there by itself", await goesOn() && Output.now?.name == "Pretend Headphones")
            speakers.choose(nil); try? await Task.sleep(for: .seconds(0.4)); AudioHardwareDestroyAggregateDevice(made)
        }
        try? await Task.sleep(for: .seconds(0.5))
        check("like the Mac again", await goesOn() && AudioPlayer.device == nil && Output.now?.name == mac.name)
        player.pause()
        print(bad == 0 ? "All fine." : "\(bad) failed.")
    }
}
#endif
