import AppIntents
import Foundation

// What Siri, the Shortcuts app and automations can do with viebTune.

extension Player {
    /// Starts it and only comes back once it's heard, so the system doesn't put the app to sleep before.
    func start(_ item: Item, shuffled: Bool = false) async throws {
        let store = LibraryStore.shared
        let tracks = item.kind == .track ? [item] : try await store.tracks(for: item)
        guard tracks.contains(where: { $0.part != nil && isAvailable($0) }) else { throw SiriProblem.failed(store.isOffline ? say("You’re offline. Only downloaded songs can play.") : say("There’s nothing to play here.")) }
        play(tracks, shuffled: shuffled, context: item.kind == .track ? nil : item.ratingKey, title: item.kind == .track ? nil : item.title)
        await heard()
    }
    func heard() async {
        for _ in 0..<200 where !(isPlaying && !isWaiting && audio.position > 0) { try? await Task.sleep(for: .milliseconds(50)) }
    }
}

struct PlayMusicIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play Music"
    static let description = IntentDescription("Plays an album, artist, playlist, collection or song from your library.")
    @Parameter(title: "Music", requestValueDialog: "What should play?") var music: MusicThing
    @Parameter(title: "Shuffle", default: false) var shuffled: Bool
    static var parameterSummary: some ParameterSummary { Summary("Play \(\.$music)") { \.$shuffled } }
    init() {}
    init(_ music: MusicThing, shuffled: Bool = false) { self.music = music; self.shuffled = shuffled }

    @MainActor func perform() async throws -> some IntentResult {
        guard await Headless.ready() else { throw Headless.problem }
        guard let item = await Catalog.item(music.id) else { throw SiriProblem.notFound(music.title) }
        try await Player.shared.start(item, shuffled: shuffled)
        return .result()
    }
}

struct QueueMusicIntent: AppIntent {
    enum Place: String, AppEnum {
        case next, last
        static let typeDisplayRepresentation: TypeDisplayRepresentation = "Place"
        static let caseDisplayRepresentations: [Place: DisplayRepresentation] = [.next: "Next", .last: "At the End"]
    }
    static let title: LocalizedStringResource = "Add to Queue"
    static let description = IntentDescription("Puts music into the queue, right after the song that’s playing or at the end.")
    @Parameter(title: "Music", requestValueDialog: "What should be added?") var music: MusicThing
    @Parameter(title: "Place", default: .last) var place: Place
    static var parameterSummary: some ParameterSummary { Summary("Add \(\.$music) to the queue: \(\.$place)") }

    @MainActor func perform() async throws -> some IntentResult {
        guard await Headless.ready() else { throw Headless.problem }
        guard let item = await Catalog.item(music.id) else { throw SiriProblem.notFound(music.title) }
        let tracks = item.kind == .track ? [item] : try await LibraryStore.shared.tracks(for: item)
        if place == .next { Player.shared.playNext(tracks) } else { Player.shared.addToQueue(tracks) }
        return .result()
    }
}

struct ShuffleLibraryIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Shuffle Library"
    static let description = IntentDescription("Plays songs from your whole library in random order.")

    @MainActor func perform() async throws -> some IntentResult {
        guard await Headless.ready() else { throw Headless.problem }
        for _ in 0..<200 where SongIndex.shared.songs == nil { try? await Task.sleep(for: .milliseconds(50)) }
        // As much as anybody listens to at once.
        let songs = (SongIndex.shared.songs ?? []).filter { $0.part != nil && Player.shared.isAvailable($0) }.shuffled().prefix(500)
        guard !songs.isEmpty else { throw SiriProblem.failed(say("There’s nothing to play here.")) }
        Player.shared.play(Array(songs), shuffled: true, title: say("Library"))
        await Player.shared.heard()
        return .result()
    }
}

struct ResumeIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Go On Playing"
    static let description = IntentDescription("Goes on where you stopped.")
    @MainActor func perform() async throws -> some IntentResult {
        guard await Headless.ready() else { throw Headless.problem }
        guard Player.shared.track != nil else { throw SiriProblem.nothingPlaying }
        if !Player.shared.isPlaying { Player.shared.resume(); await Player.shared.heard() }
        return .result()
    }
}

struct StartRadioIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Start Radio"
    static let description = IntentDescription("Plays songs like the one that’s playing, or like something you choose, without an end.")
    @Parameter(title: "Music") var music: MusicThing?
    static var parameterSummary: some ParameterSummary { Summary("Start radio from \(\.$music)") }

    @MainActor func perform() async throws -> some IntentResult {
        guard await Headless.ready() else { throw Headless.problem }
        let item = if let music { await Catalog.item(music.id) } else { Player.shared.track }
        guard let item else { throw music.map { .notFound($0.title) } ?? SiriProblem.nothingPlaying }
        Player.shared.startRadio(from: item)
        await Player.shared.heard()
        return .result()
    }
}

struct SleepTimerIntent: AppIntent {
    static let title: LocalizedStringResource = "Set Sleep Timer"
    static let description = IntentDescription("Lets the music fade out after a while. With 0 minutes, the timer is turned off.")
    @Parameter(title: "Minutes", default: 30, inclusiveRange: (0, 600), requestValueDialog: "After how many minutes?") var minutes: Int
    static var parameterSummary: some ParameterSummary { Summary("Stop the music after \(\.$minutes) minutes") }

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        if minutes == 0 { SleepTimer.shared.turnOff(); return .result(dialog: "The sleep timer is off.") }
        SleepTimer.shared.set(minutes: Double(minutes))
        return .result(dialog: "The music stops in \(minutes) minutes.")
    }
}

struct FavoriteSongIntent: AppIntent {
    static let title: LocalizedStringResource = "Favorite This Song"
    static let description = IntentDescription("Gives the song that’s playing five stars, or a heart.")
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        guard await Headless.ready() else { throw Headless.problem }
        guard let song = Player.shared.track else { throw SiriProblem.nothingPlaying }
        LibraryStore.shared.rate(song, stars: 5)
        return .result(dialog: "“\(song.title)” is one of your favorites now.")
    }
}

struct WhatsPlayingIntent: AppIntent {
    static let title: LocalizedStringResource = "What’s Playing"
    static let description = IntentDescription("Tells the song and artist, and hands them on to the next step of a shortcut.")
    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<MusicThing> & ProvidesDialog {
        guard await Headless.ready() else { throw Headless.problem }
        guard let song = Player.shared.track, let thing = MusicThing(song) else { throw SiriProblem.nothingPlaying }
        return .result(value: thing, dialog: song.artistName.isEmpty ? "“\(song.title)”" : "“\(song.title)” by \(song.artistName)")
    }
}

struct ViebTuneShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: PlayMusicIntent(), phrases: ["Play \(\.$music) in \(.applicationName)", "Play \(\.$music) with \(.applicationName)", "Play something in \(.applicationName)"], shortTitle: "Play Music", systemImageName: "play.fill")
        AppShortcut(intent: ShuffleLibraryIntent(), phrases: ["Shuffle my library in \(.applicationName)", "Shuffle \(.applicationName)", "Play my library in \(.applicationName)"], shortTitle: "Shuffle Library", systemImageName: "shuffle")
        AppShortcut(intent: ResumeIntent(), phrases: ["Go on playing in \(.applicationName)", "Resume \(.applicationName)", "Continue \(.applicationName)"], shortTitle: "Go On Playing", systemImageName: "playpause.fill")
        AppShortcut(intent: StartRadioIntent(), phrases: ["Start a radio in \(.applicationName)", "Play more like this in \(.applicationName)"], shortTitle: "Start Radio", systemImageName: "dot.radiowaves.left.and.right")
        AppShortcut(intent: FavoriteSongIntent(), phrases: ["Favorite this song in \(.applicationName)", "I like this song in \(.applicationName)"], shortTitle: "Favorite This Song", systemImageName: "heart")
        AppShortcut(intent: SleepTimerIntent(), phrases: ["Set a sleep timer in \(.applicationName)", "Start the sleep timer in \(.applicationName)"], shortTitle: "Set Sleep Timer", systemImageName: "moon.zzz")
        AppShortcut(intent: WhatsPlayingIntent(), phrases: ["What’s playing in \(.applicationName)", "Which song is this in \(.applicationName)"], shortTitle: "What’s Playing", systemImageName: "music.note")
    }
    static let shortcutTileColor = ShortcutTileColor.grayBlue

    /// Names Siri should know. Called when the lists have changed.
    @MainActor static func learn() {
        guard !AppInfo.isDemo else { return }
        let names = ((LibraryStore.shared.playlists ?? []) + SidebarLayout.shared.pins).map(\.title).sorted()
        guard names != learned else { return }
        learned = names
        updateAppShortcutParameters()
    }
    @MainActor private static var learned: [String] = []
}
