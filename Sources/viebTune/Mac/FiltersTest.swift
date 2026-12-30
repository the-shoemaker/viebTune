#if DEV
import AppKit
import SwiftUI

extension DevTools {
    /// Does every filter keep what it says? Then pictures of the pages with filters on, and of the panel.
    @MainActor static func testFilters(_ folder: String) async {
        let store = LibraryStore.shared, nav = Navigator.shared
        func check(_ name: String, _ ok: Bool, _ got: String = "") { print(ok ? "✓" : "✗", name, got); fflush(stdout) }
        func wait(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
        for _ in 0..<200 where store.albums?.isEmpty != false || store.artists?.isEmpty != false || store.playlists?.isEmpty != false || SongIndex.shared.songs == nil { await wait(0.1) }
        let albums = store.albums ?? [], artists = store.artists ?? []
        guard let client = store.client, let list = store.playlists?.first, let songs = try? await client.tracks(ofPlaylist: list.ratingKey), !albums.isEmpty else { print("✗ nothing here"); return }
        func ask(_ json: String, _ items: [Item], _ kind: Item.Kind, _ wanted: (Item) -> Bool) {
            guard let filter = PartFilter(rawValue: json) else { return check(json, false, "not read") }
            let got = filter.among(items, kind), want = items.filter(wanted)
            check("\(kind) \(json)", got == want && !got.isEmpty && got.count < items.count, "\(got.count) of \(items.count), wanted \(want.count)")
        }
        ask(#"{"status":["unplayed"]}"#, songs, .track) { ($0.plays ?? 0) == 0 }
        ask(#"{"stars":["4"]}"#, albums, .album) { store.stars($0) >= 4 }
        ask(#"{"stars":["unrated"]}"#, albums, .album) { store.stars($0) == 0 }
        ask(#"{"genre":["Live"]}"#, albums, .album) { $0.allGenres.contains("Live") }
        ask(#"{"genre":["Live","Ambient"]}"#, albums, .album) { !Set($0.allGenres).isDisjoint(with: ["Live", "Ambient"]) }
        ask(#"{"genre":["Live"]}"#, songs, .track) { song in albums.first { $0.ratingKey == song.parentRatingKey }?.allGenres.contains("Live") == true }
        ask(#"{"decade":["2020"]}"#, albums, .album) { ($0.year ?? 0) / 10 == 202 }
        ask(#"{"quality":["lossless"]}"#, songs, .track) { SongFacts.File.isLossless($0.part?.codec ?? "") }
        ask(#"{"rules":[{"f":"length","t":"atMost","n":3}]}"#, albums, .album) { (AlbumQuality.all[$0.ratingKey]?.seconds ?? 999) <= 180 }
        ask(#"{"rules":[{"f":"plays","t":"atLeast","n":50},{"f":"year","t":"atMost","n":2019}],"anyRule":true}"#, albums, .album) { ($0.plays ?? 0) >= 50 || ($0.year ?? 9999) <= 2019 }
        ask(#"{"rules":[{"f":"artist","t":"contains","x":"mira"}]}"#, songs, .track) { ($0.artistName + " " + ($0.grandparentTitle ?? "")).localizedStandardContains("mira") }
        ask(#"{"rules":[{"f":"played","t":"before","n":1,"s":1}]}"#, albums, .album) { ($0.lastViewedAt ?? 0) < Int(Date().timeIntervalSince1970) - 86400 }
        ask(#"{"rules":[{"f":"albums","t":"atLeast","n":2}]}"#, artists, .artist) { a in albums.filter { $0.parentRatingKey == a.ratingKey }.count >= 2 }
        ask(#"{"rules":[{"f":"format","t":"any","v":["FLAC"]}]}"#, songs, .track) { $0.formatLabel == "FLAC" }

        // As someone would see it.
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.toolbar != nil }) else { return check("a window", false) }
        func picture(_ name: String) {
            typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
            guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return }
            for (w, more) in [(window, "")] + NSApp.windows.filter({ $0.isVisible && String(describing: type(of: $0)).contains("Popover") }).map({ ($0, " panel") }) {
                guard let number = UInt32(exactly: w.windowNumber), let image = unsafeBitCast(symbol, to: Capture.self)(.null, 1 << 3, number, 1)?.takeRetainedValue() else { continue }
                try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder + "/" + name + more + ".png"))
            }
        }
        /// From the top left, in points. Only works while nobody uses the Mac.
        func open(_ x: Double, _ y: Double) async -> Bool {
            await comeForward(window)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let e = NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: window.contentView!.bounds.height - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) { NSApp.postEvent(e, atStart: false) }
                await wait(0.06)
            }
            await wait(1.4)
            return NSApp.windows.contains { $0.isVisible && String(describing: type(of: $0)).contains("Popover") }
        }
        func close() async { for w in NSApp.windows where String(describing: type(of: w)).contains("Popover") { w.close() }; await wait(0.8) }
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: "filter.Albums"); defaults.removeObject(forKey: "savedFilters")
        window.setContentSize(NSSize(width: 1240, height: 800))
        nav.section = .albums; await wait(1.5); picture("albums")
        check("the button is there", await open(1072, 72)); picture("open")
        defaults.set(#"{"genre":["Ambient","Live"],"stars":["4"],"rules":[{"f":"year","t":"atLeast","n":2015}]}"#, forKey: "filter.Albums"); await wait(1.2); picture("chosen")
        await close()
        picture("chips")
        defaults.set(#"{"genre":["Ambient"],"decade":["1950"]}"#, forKey: "filter.Albums"); await wait(1); picture("nothing left")
        defaults.removeObject(forKey: "filter.Albums"); await wait(0.6)
        nav.section = .playlist(id: list.ratingKey); await wait(1.5); check("in a playlist too", await open(1053, 345)); picture("playlist")
        await close()
        nav.section = .rated; await wait(1.5); check("on the rated page", await open(1103, 72)); picture("rated")
        await close()
        nav.section = .artists; await wait(1.5); check("for artists", await open(1072, 72)); picture("artists"); await close()
        window.setContentSize(NSSize(width: 760, height: 620)); await wait(1); picture("small")
    }
}
#endif
