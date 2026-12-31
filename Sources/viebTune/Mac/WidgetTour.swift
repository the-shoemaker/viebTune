#if DEV
import SwiftUI
import WidgetKit

extension DevTools {
    /// Pictures of every widget in every size: ordinary names, very long ones, very short ones, and nothing at all. widgettour:/folder
    @MainActor static func tourWidgets(_ folder: String) async {
        guard await libraryIsThere() != nil else { return print("no library") }
        WidgetNotes.shared.start()
        let store = LibraryStore.shared
        guard let songs = SongIndex.shared.songs else { return print("no songs") }
        Player.shared.play(Array(songs.prefix(12)), startingAt: 0, title: "Tour")
        for _ in 0..<200 where Board.now?.colors.count != 3 || Board.shelves["played"] == nil || Board.cover(store.albums?.last?.thumb) == nil { try? await Task.sleep(for: .milliseconds(100)) }
        Player.shared.pause(); try? await Task.sleep(for: .seconds(1))
        guard var now = Board.now else { return print("no note of the song: \(String(describing: Board.folder))") }
        now.isPlaying = false; now.position = 83; now.duration = 247; now.isFavorite = true
        let albums = Board.shelves["played"] ?? []
        print("shelves", Board.shelves.mapValues(\.count), "everything", Board.everything.count, "colors", now.colors.map { String($0, radix: 16) })

        var long = now, short = now, bare = now, light = now
        long.song.title = "The Unreasonably Long Song Title That Never Seems to End (Live at the Old Harbour, 2019 Remastered Deluxe Version)"
        long.song.artist = "The Paper Lanterns feat. Mira Vale, Kestrel Arcade & the Philharmonic Orchestra of Nowhere"
        long.duration = 7475; long.position = 4210
        long.next = long.next.map { var one = $0; one.title = long.song.title; one.artist = long.song.artist; return one }
        short.song.title = "Ö"; short.song.artist = ""; short.next = Array(short.next.prefix(2)); short.isFavorite = false
        bare.song.thumb = nil; bare.colors = []; bare.next = []; bare.song.title = "Donaudampfschifffahrtsgesellschaftskapitän"
        light.repeats = "one"; light.isShuffled = true
        let longs = albums.map { var one = $0; one.title = long.song.title; one.artist = long.song.artist; return one }

        let phone: [(WidgetFamily, CGSize)] = [(.systemSmall, .init(width: 158, height: 158)), (.systemMedium, .init(width: 338, height: 158)), (.systemLarge, .init(width: 338, height: 354))]
        let little: [(WidgetFamily, CGSize)] = [(.systemSmall, .init(width: 141, height: 141)), (.systemMedium, .init(width: 292, height: 141)), (.systemLarge, .init(width: 292, height: 311))]
        let pad: [(WidgetFamily, CGSize)] = [(.systemExtraLarge, .init(width: 715, height: 330))]
        func nows(_ sizes: [(WidgetFamily, CGSize)], _ note: NowNote?, _ look: NowLook, _ button: NowButton = .favorite, _ below: NowBelow = .next) -> some View {
            HStack(alignment: .top, spacing: 14) {
                ForEach(Array(sizes.enumerated()), id: \.offset) { _, size in
                    let isCover = look == .cover && size.0 != .systemLarge && size.0 != .systemExtraLarge
                    Frame(size: size.1) { NowView(family: size.0, now: note, look: look == .cover && !isCover ? .colors : look, button: button, below: below, shelf: below.shelf.map { Board.shelves[$0.rawValue] ?? [] } ?? []) }
                        ground: { WidgetGround(colors: note?.colors ?? [], cover: isCover ? note?.song : nil, isPlain: look == .plain) }
                }
            }
        }
        func shelves(_ sizes: [(WidgetFamily, CGSize)], _ things: [MusicThing], _ shelf: ShelfChoice, names: Bool) -> some View {
            HStack(alignment: .top, spacing: 14) {
                ForEach(Array(sizes.enumerated()), id: \.offset) { _, size in Frame(size: size.1) { ShelfView(family: size.0, shelf: shelf, things: things, names: names) } ground: { Rectangle().fill(.background) } }
            }
        }
        func thing(_ one: MusicThing?, shuffled: Bool = false) -> some View { Frame(size: phone[0].1) { ThingView(family: .systemSmall, thing: one, shuffled: shuffled) } ground: { WidgetGround(cover: one, isPlain: one == nil) } }

        for scheme in [ColorScheme.light, .dark] {
            let name = scheme == .light ? "light" : "dark"
            save(folder, "now-colors-\(name)", scheme, VStack(alignment: .leading, spacing: 14) { nows(phone, now, .colors); nows(phone, long, .colors, .shuffle) ; nows(phone, short, .colors, .none); nows(phone, bare, .colors, .speakers) })
            save(folder, "now-other-\(name)", scheme, VStack(alignment: .leading, spacing: 14) { nows(phone, now, .cover, .next, .pinned); nows(phone, long, .cover, .repeats, .played); nows(phone, light, .plain, .repeats, .playlists); nows(phone, nil, .colors) })
            save(folder, "now-little-\(name)", scheme, VStack(alignment: .leading, spacing: 14) { nows(little, now, .plain); nows(little, long, .colors); nows(little, long, .cover, .none, .added) ; nows(little, nil, .plain) })
            save(folder, "shelf-\(name)", scheme, VStack(alignment: .leading, spacing: 14) { shelves(phone, albums, .played, names: true); shelves(phone, albums, .added, names: false); shelves(phone, longs, .plays, names: true); shelves(phone, [], .pinned, names: true) })
            save(folder, "shelf-little-\(name)", scheme, VStack(alignment: .leading, spacing: 14) { shelves(little, Board.shelves["pinned"].flatMap { $0.isEmpty ? nil : $0 } ?? albums, .pinned, names: true); shelves(little, albums, .added, names: false); shelves(little, Array(longs.prefix(1)), .mine, names: true); shelves(little, Array(albums.prefix(3)), .mine, names: true) })
            save(folder, "wide-\(name)", scheme, VStack(alignment: .leading, spacing: 14) { nows(pad, now, .colors); nows(pad, long, .plain, .shuffle, .played); shelves(pad, albums, .played, names: true); shelves(pad, albums, .played, names: false) })
            save(folder, "thing-\(name)", scheme, HStack(spacing: 14) { thing(albums.first); thing(longs.last, shuffled: true); thing(Board.everything.first { $0.kind == .artist }); thing(bare.song); thing(nil) })
        }
        print("done"); 
    }

    private struct Frame<Content: View, Ground: View>: View {
        let size: CGSize
        @ViewBuilder let content: Content
        @ViewBuilder let ground: Ground
        var body: some View { content.padding(16).frame(width: size.width, height: size.height).background { ground }.clipShape(.rect(cornerRadius: 24, style: .continuous)) }
    }
    @MainActor private static func save(_ folder: String, _ name: String, _ scheme: ColorScheme, _ view: some View) {
        let host = NSHostingView(rootView: view.padding(20).background(scheme == .dark ? Color(white: 0.2) : Color(white: 0.8)).environment(\.colorScheme, scheme))
        host.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        host.frame.size = host.fittingSize
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host; host.layoutSubtreeIfNeeded()
        guard let image = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: image)
        try? image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(folder)/\(name).png"))
    }
}
#endif
