import SwiftUI

/// What the buttons of a widget do, here in the app. It may have been started just for this, without a window.
@MainActor enum Remote {
    static func press(_ button: RemoteButton) async throws {
        guard await Headless.ready() else { throw Headless.problem }
        let player = Player.shared
        if button == .library { _ = try await ShuffleLibraryIntent().perform(); return }
        guard let song = player.track else { if button == .toggle { _ = try await ShuffleLibraryIntent().perform() }; return }
        switch button {
        case .toggle: player.toggle(); if player.isPlaying { await player.heard() }
        case .next: player.next(); if player.isPlaying { await player.heard() }
        case .previous: player.previous(); if player.isPlaying { await player.heard() }
        case .favorite: LibraryStore.shared.rate(song, stars: LibraryStore.shared.stars(song) >= 5 ? 0 : 5)
        case .shuffle: player.toggleShuffle()
        case .repeats: player.cycleRepeat()
        case .library: break
        }
        await WidgetNotes.shared.write()
    }

    static func play(_ id: String, shuffled: Bool) async throws {
        guard await Headless.ready() else { throw Headless.problem }
        guard let item = await Catalog.item(id) else { throw SiriProblem.notFound("") }
        try await Player.shared.start(item, shuffled: shuffled)
        await WidgetNotes.shared.write()
    }

    static func set(playing: Bool) async throws { guard await Headless.ready() else { throw Headless.problem }; if Player.shared.isPlaying != playing { try await press(.toggle) } }
    static func set(favorite: Bool) async throws {
        guard await Headless.ready() else { throw Headless.problem }
        if let song = Player.shared.track, (LibraryStore.shared.stars(song) >= 5) != favorite { try await press(.favorite) }
    }

    static func jump(_ id: String, place: Int) async throws {
        guard await Headless.ready() else { throw Headless.problem }
        let player = Player.shared, key = MusicThing.split(id)?.1
        // The queue may have moved on since the widget was drawn.
        let all = player.upcoming
        guard let entry = all.indices.contains(place) && all[place].track.ratingKey == key ? all[place] : all.first(where: { $0.track.ratingKey == key }) else { return try await play(id, shuffled: false) }
        player.jump(to: entry)
        await player.heard()
        await WidgetNotes.shared.write()
    }

    static func open(_ id: String) async {
        guard await Headless.ready(), let item = await Catalog.item(id) else { return }
        #if os(macOS)
        NSApp.activate()
        #endif
        Navigator.shared.showStage(false)
        Navigator.shared.open(item)
    }

    static func open(_ part: PlayerPart) async {
        guard await Headless.ready(), Player.shared.track != nil else { return }
        #if os(macOS)
        NSApp.activate()
        #endif
        let nav = Navigator.shared
        nav.showStage(true)
        switch part {
        case .player: break
        case .lyrics: nav.panel = .lyrics
        case .queue: nav.panel = .queue
        case .speakers: nav.asksForSpeaker = true
        }
    }

    /// A press on a widget beside its buttons: viebtune://player/lyrics
    static func open(_ link: URL) {
        guard link.scheme == "viebtune", link.host() == "player", let part = PlayerPart(rawValue: link.lastPathComponent) else { return }
        Task { await open(part) }
    }
}
