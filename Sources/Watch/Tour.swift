#if DEV
import SwiftUI

/// For the checks in the simulator: walks through the pages in VIEBTUNE_TOUR. After each one it waits until its picture has been taken,
/// which the script in there says by deleting the file "step" in the folder VIEBTUNE_SHOTS.
@MainActor enum Tour {
    static func start() {
        guard let steps = AppInfo.env["VIEBTUNE_TOUR"], let folder = AppInfo.env["VIEBTUNE_SHOTS"] else { return }
        Task {
            let store = LibraryStore.shared, nav = Navigator.shared, player = Player.shared
            for _ in 0..<60 { if store.albums != nil, store.playlists != nil { break }; try? await Task.sleep(for: .milliseconds(250)) }
            for step in steps.split(separator: " ").map(String.init) {
                let parts = step.split(separator: ":", maxSplits: 1).map(String.init), n = parts.count > 1 ? Int(parts[1]) ?? 0 : 0
                @MainActor func album() -> Item? { store.albums?.dropFirst(n).first }
                @MainActor func playlist() -> Item? { store.playlists?.dropFirst(n).first }
                var shoots = true
                if parts[0] != "actions" { nav.acting = nil }
                switch parts[0] {
                case "home": nav.path = []
                case "wait": shoots = false; try? await Task.sleep(for: .seconds(n))
                case "downloaded": nav.path = [.list(.downloaded)]
                case "albums": nav.path = [.list(.albums)]
                case "artists": nav.path = [.list(.artists)]
                case "playlists": nav.path = [.list(.playlists)]
                case "favorites": nav.path = [.list(.favorites)]
                case "album": if let item = album() { nav.path = [.item(item)] }
                case "artist": if let item = store.artists?.dropFirst(n).first { nav.path = [.item(item)] }
                case "playlist": if let item = playlist() { nav.path = [.item(item)] }
                case "play": shoots = false; if let item = album(), let songs = try? await store.tracks(for: item) { play(songs, from: 0, in: item) }
                case "find": shoots = false; if let client = store.client, let library = store.library, let song = try? await client.search(parts[1].replacingOccurrences(of: "_", with: " "), library: library.id).first(where: { $0.kind == .track }) { play([song], from: 0) }
                case "pause": shoots = false; player.pause()
                case "next": player.next()
                case "seek": shoots = false; player.seek(to: Double(n))
                case "queue3": shoots = false; if let item = album(), let songs = try? await store.tracks(for: item) { player.addToQueue(Array(songs.prefix(3))) }
                case "player": nav.path = [.player]
                case "dim": NotificationCenter.default.post(name: .init("pretendDim"), object: parts.count < 2)
                case "actions": nav.acting = nil; if let item = parts.count > 1 && parts[1] == "song" ? player.track : album() { nav.acting = .init(item: item) }
                case "bare": UserDefaults.standard.set(parts.count < 2, forKey: "barePlayer")
                case "volume": NotificationCenter.default.post(name: .init("pretendVolume"), object: Float(parts.count > 1 ? parts[1] : "") ?? 0.6); try? await Task.sleep(for: .milliseconds(300)); await picture(folder, step); continue
                case "queue": nav.path = [.player, .queue]
                case "lyrics": nav.path = [.player, .lyrics]
                case "more": nav.path = [.player, .more]
                case "output": nav.path = [.player, .output]
                case "sleep": nav.path = [.player, .sleep]
                case "add": if let song = player.track { nav.path = [.player, .addToPlaylist([song])] }
                case "search": nav.path = [.search]
                case "settings": nav.path = [.settings]
                case "storage": nav.path = [.storage]
                case "download": shoots = false; if let item = album() { Downloads.shared.add(item) }
                case "downloadlist": shoots = false; if let item = playlist() { Downloads.shared.add(item) }
                case "undownload": shoots = false; if let item = album() { Downloads.shared.remove(item) }
                case "downloadsdone": shoots = false; for _ in 0..<200 { if !Downloads.shared.isBusy, !Downloads.shared.isShrinking { break }; try? await Task.sleep(for: .milliseconds(200)) }
                case "lrc": shoots = false; try? await Task.sleep(for: .seconds(1)); if let file = AppInfo.env["VIEBTUNE_LRC"] { LyricsSession.shared.use(URL(fileURLWithPath: file)) }
                case "say": store.notice = parts[1].replacingOccurrences(of: "_", with: " ")
                case "state": shoots = false; tell(folder)
                default: print("TOUR doesn't know", step)
                }
                guard shoots else { continue }
                try? await Task.sleep(for: .seconds(1.6))
                await picture(folder, step)
            }
            try? "end".write(to: URL(fileURLWithPath: folder).appendingPathComponent("step"), atomically: true, encoding: .utf8)
        }
    }

    /// The script takes one as soon as it sees the name.
    private static func picture(_ folder: String, _ step: String) async {
        let file = URL(fileURLWithPath: folder).appendingPathComponent("step")
        try? step.write(to: file, atomically: true, encoding: .utf8)
        for _ in 0..<100 where FileManager.default.fileExists(atPath: file.path) { try? await Task.sleep(for: .milliseconds(100)) }
    }

    /// How things stand, for the script to read.
    private static func tell(_ folder: String) {
        let player = Player.shared, downloads = Downloads.shared
        var lines = ["track: \(player.track?.title ?? "-")  playing \(player.isPlaying)  waiting \(player.isWaiting)  at \(String(format: "%.1f", player.position)) of \(String(format: "%.1f", player.duration))  from \(player.origin.map { "\($0.from) \($0.kbps ?? 0)" } ?? "-")",
                     "library: \(LibraryStore.shared.albums?.count ?? -1) albums, offline \(LibraryStore.shared.isOffline)", "downloads: \(downloads.packs.count) packs, \(downloads.progress), \(downloads.totalSize) bytes, shrinking \(downloads.isShrinking), obstacle \(downloads.obstacle ?? "-")"]
        lines += downloads.songs.values.map { "  \($0.track.title)  \($0.name.suffix(24))  \($0.size ?? -1)  of \($0.track.part?.size ?? -1)  \($0.problem ?? "")" }.sorted()
        let file = URL(fileURLWithPath: folder).appendingPathComponent("state.txt")
        let before = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        try? (before + lines.joined(separator: "\n") + "\n\n").write(to: file, atomically: true, encoding: .utf8)
    }
}
#endif
