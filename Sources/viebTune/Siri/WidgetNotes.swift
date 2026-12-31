import SwiftUI
import WidgetKit

/// Writes down what the widgets show, and tells them when it's something else.
@MainActor final class WidgetNotes {
    static let shared = WidgetNotes()
    private var soon: Task<Void, Never>?, later: Task<Void, Never>?, covers: Task<Void, Never>?
    private var isWatching = false
    private var colors: (thumb: String, all: [UInt32])?
    /// Without a group there's nobody to write for: in copies somebody built without a certificate.
    private let isOn = Board.folder != nil

    func start() {
        guard isOn, !isWatching else { return }
        isWatching = true
        watchPlayer(); watchLibrary()
        soon = Task { await write() }
    }

    // MARK: The song

    private func watchPlayer() {
        withObservationTracking {
            let player = Player.shared, store = LibraryStore.shared
            _ = (player.track, player.isPlaying, player.isWaiting, player.shuffle, player.repeatMode, player.duration, player.upcoming.prefix(8).map(\.id), player.track.map { store.stars($0) })
        } onChange: { Task { @MainActor in WidgetNotes.shared.watchPlayer(); WidgetNotes.shared.playerChanged() } }
    }
    /// Also when it jumps to another place in the song, which nobody can observe.
    func playerChanged() {
        guard isOn else { return }
        soon?.cancel()
        // A new song changes several things, one right after the other.
        soon = Task { try? await Task.sleep(for: .milliseconds(180)); if !Task.isCancelled { await write() } }
    }

    private func note() -> NowNote? {
        let player = Player.shared, store = LibraryStore.shared
        guard let track = player.track, let song = MusicThing(track) else { return nil }
        let isPlaying = player.isPlaying && !player.isWaiting, position = player.position, duration = player.duration > 0 ? player.duration : (track.duration ?? 0) / 1000
        var note = NowNote(song: song, album: track.albumName, isPlaying: player.isPlaying, position: isPlaying ? 0 : position.rounded(), duration: duration.rounded(), isFavorite: store.stars(track) >= 5, isShuffled: player.shuffle, repeats: player.repeatMode.rawValue)
        if player.isPlaying { note.began = Date(timeIntervalSinceReferenceDate: (Date().timeIntervalSinceReferenceDate - position).rounded()) }
        note.next = player.upcoming.prefix(8).compactMap { MusicThing($0.track) }
        if let colors, colors.thumb == song.thumb { note.colors = colors.all }
        return note
    }

    func write() async {
        guard isOn else { return }
        guard var note = note() else { if Board.now != nil { Board.remove("now"); tell() }; return }
        if let thumb = note.song.thumb, colors?.thumb != thumb || Board.coverFile(thumb, big: true).map({ !FileManager.default.fileExists(atPath: $0.path) }) == true {
            // The song first. Its cover may take a moment on a slow connection.
            if save(note) { tell() }
            await keep(thumb, big: true)
            if let small = await ImageLoader.shared.image(thumb, size: 120) { colors = (thumb, Self.colors(of: small)) }
            guard let again = self.note() else { return }
            note = again
        }
        await keep(note.next.prefix(6).compactMap(\.thumb))
        if save(note) { tell() }
    }
    /// A second more or less in where it began is no reason to draw everything again.
    private func save(_ note: NowNote) -> Bool {
        var note = note
        if let old = Board.now, old.isPlaying == note.isPlaying, old.song == note.song, abs(old.began.timeIntervalSince(note.began)) < 1.5 { note.began = old.began }
        return Board.write(note, "now")
    }
    private func tell() {
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetKind.now)
        ControlCenter.shared.reloadAllControls()
    }

    // MARK: The shelves

    private func watchLibrary() {
        withObservationTracking {
            let store = LibraryStore.shared
            _ = (store.albums, store.artists, store.playlists, store.collections, SidebarLayout.shared.pins, SongIndex.shared.songs?.count)
        } onChange: { Task { @MainActor in WidgetNotes.shared.watchLibrary(); WidgetNotes.shared.libraryChanged() } }
        libraryChanged()
    }
    func libraryChanged() {
        guard isOn else { return }
        later?.cancel()
        // Not while the pages are filling up.
        later = Task { try? await Task.sleep(for: .seconds(3)); if !Task.isCancelled { await writeLibrary() } }
    }

    private func writeLibrary() async {
        let store = LibraryStore.shared
        guard store.phase == .ready, let albums = store.albums, let artists = store.artists else { return }
        let playlists = store.playlists ?? [], collections = store.collections ?? [], pins = SidebarLayout.shared.pinned
        let stars = MusicFilter.starsNow(), today = Calendar.current.startOfDay(for: .now).timeIntervalSince1970, rated = Rating.isOn, dice = store.albums?.count ?? 0
        let (shelves, everything) = await Task.detached(priority: .utility) {
            func some(_ items: some Sequence<Item>, _ n: Int = 24) -> [MusicThing] { var all: [MusicThing] = []; for item in items { if all.count == n { break }; if let thing = MusicThing(item) { all.append(thing) } }; return all }
            func newest(_ items: [Item], _ by: (Item) -> Int?) -> [Item] { items.compactMap { item in by(item).map { (item, $0) } }.sorted { $0.1 > $1.1 }.map(\.0) }
            var shelves: [Board.Shelf: [MusicThing]] = [:]
            shelves[.pinned] = some(pins)
            shelves[.played] = some(newest(albums) { $0.lastViewedAt })
            shelves[.added] = some(newest(albums) { $0.addedAt })
            shelves[.plays] = some(newest(albums) { ($0.plays ?? 0) > 0 ? $0.plays : nil })
            shelves[.favorites] = rated ? some(albums.filter { stars($0) >= 4 }.sorted { stars($0) > stars($1) }) : []
            shelves[.playlists] = some(newest(playlists) { $0.lastViewedAt ?? 0 })
            // Others every day, but the same ones all day long.
            var seed = UInt64(today) &+ UInt64(dice) &* 0x9E37_79B9_7F4A_7C15
            func throwing() -> UInt64 { seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17; return seed }
            shelves[.random] = albums.isEmpty ? [] : some(Set((0..<40).map { _ in Int(throwing() % UInt64(albums.count)) }).sorted().map { albums[$0] })
            let everything = (pins + playlists + collections + artists + albums).compactMap(MusicThing.init)
            var seen = Set<String>()
            return (Dictionary(uniqueKeysWithValues: shelves.map { ($0.key.rawValue, $0.value) }), everything.filter { seen.insert($0.id).inserted })
        }.value
        guard !Task.isCancelled else { return }
        Board.write(everything, "everything")
        let new = Board.write(shelves, "shelves")
        covers?.cancel()
        covers = Task {
            // What a widget shows right away comes first, then what's offered when one is set up.
            var chosen: [MusicThing] = []
            if let widgets = try? await WidgetCenter.shared.currentConfigurations() {
                for one in widgets { if let options = one.widgetConfigurationIntent(of: ShelfOptions.self) { chosen += options.mine }; if let thing = one.widgetConfigurationIntent(of: ThingOptions.self)?.thing { chosen.append(thing) } }
            }
            let shown = Board.Shelf.allCases.flatMap { shelves[$0.rawValue]?.prefix(24) ?? [] }
            let got = await keep(Board.missing + chosen.compactMap(\.thumb) + shown.compactMap(\.thumb))
            Board.remove("missing")
            if new || got { for kind in [WidgetKind.shelf, WidgetKind.thing] { WidgetCenter.shared.reloadTimelines(ofKind: kind) } }
            await keep(Board.suggestions(shelves, everything).compactMap(\.thumb))
            tidy(shelves, everything, chosen)
        }
    }

    /// Covers nobody has asked for in weeks.
    private func tidy(_ shelves: [String: [MusicThing]], _ everything: [MusicThing], _ chosen: [MusicThing]) {
        guard !Task.isCancelled, let folder = Board.folder?.appendingPathComponent("Covers") else { return }
        let used = Set((shelves.values.flatMap { $0 } + Board.suggestions(shelves, everything) + chosen + (note()?.next ?? [])).compactMap { $0.thumb.flatMap { Board.coverFile($0)?.lastPathComponent } })
        for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] where !used.contains(file.lastPathComponent) {
            if let day = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, day.timeIntervalSinceNow < -14 * 86400 { try? FileManager.default.removeItem(at: file) }
        }
    }

    // MARK: Covers

    /// True if there's a new one.
    @discardableResult private func keep(_ thumbs: [String], big: Bool = false) async -> Bool {
        var got = false, seen = Set<String>()
        for thumb in thumbs where seen.insert(thumb).inserted { guard !Task.isCancelled else { break }; if await keep(thumb, big: big) { got = true } }
        return got
    }
    @discardableResult private func keep(_ thumb: String, big: Bool = false) async -> Bool {
        guard let file = Board.coverFile(thumb, big: big), !FileManager.default.fileExists(atPath: file.path), let image = await ImageLoader.shared.image(thumb, size: big ? 600 : 360) else { return false }
        return await Task.detached(priority: .utility) { image.jpeg(within: big ? 600 : 270).map { (try? $0.write(to: file, options: [.atomic, .noFileProtection])) != nil } ?? false }.value
    }

    /// From the upper left corner to the lower right one, as colourful as they are but never so light that white text gets lost on them.
    private static func colors(of image: PlatformImage) -> [UInt32] {
        guard let pixels = image.bitmap else { return [] }
        let side = 3
        var dots = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = dots.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .high
            context.draw(pixels, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return [] }
        return (0..<side).map { i in
            let at = (i * side + i) * 4
            let tone = Tone(red: Double(dots[at]) / 255, green: Double(dots[at + 1]) / 255, blue: Double(dots[at + 2]) / 255)
            return Tone(min(max(tone.light * 0.82, 0.26), 0.47), min(tone.chroma * 1.1, 0.14), tone.hue).rgb
        }
    }
}
