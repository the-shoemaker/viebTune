import AppIntents
import WidgetKit

// What pressing a widget does. The system runs these in the app, which it starts for that without opening it: `Remote` is only real there.

enum RemoteButton: String, AppEnum {
    case toggle, next, previous, favorite, shuffle, repeats, library
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Button"
    static let caseDisplayRepresentations: [RemoteButton: DisplayRepresentation] = [
        .toggle: "Play or Pause", .next: "Next", .previous: "Previous", .favorite: "Favorite", .shuffle: "Shuffle", .repeats: "Repeat", .library: "Shuffle Library",
    ]
}

struct PressIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Control the Player"
    static let isDiscoverable = false
    @Parameter(title: "Button") var button: RemoteButton
    init() {}
    init(_ button: RemoteButton) { self.button = button }
    @MainActor func perform() async throws -> some IntentResult { try await Remote.press(button); return .result() }
}

struct PlayThingIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play Music"
    static let isDiscoverable = false
    @Parameter(title: "Music") var id: String
    @Parameter(title: "Shuffle", default: false) var shuffled: Bool
    init() {}
    init(_ thing: MusicThing, shuffled: Bool = false) { id = thing.id; self.shuffled = shuffled }
    @MainActor func perform() async throws -> some IntentResult { try await Remote.play(id, shuffled: shuffled); return .result() }
}

/// A song further down in the queue.
struct JumpIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play from the Queue"
    static let isDiscoverable = false
    @Parameter(title: "Song") var id: String
    @Parameter(title: "Place") var place: Int
    init() {}
    init(_ thing: MusicThing, place: Int) { id = thing.id; self.place = place }
    @MainActor func perform() async throws -> some IntentResult { try await Remote.jump(id, place: place); return .result() }
}

struct OpenThingIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Music"
    static let isDiscoverable = false
    static let openAppWhenRun = true
    @Parameter(title: "Music") var id: String
    init() {}
    init(_ thing: MusicThing) { id = thing.id }
    @MainActor func perform() async throws -> some IntentResult { await Remote.open(id); return .result() }
}

enum PlayerPart: String, AppEnum {
    case player, lyrics, queue, speakers
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Part of the Player"
    static let caseDisplayRepresentations: [PlayerPart: DisplayRepresentation] = [.player: "The Player", .lyrics: "Lyrics", .queue: "Queue", .speakers: "Choosing the Speaker"]
}
/// Also in the Shortcuts app.
struct OpenPlayerIntent: AppIntent {
    static let title: LocalizedStringResource = "Open the Player"
    static let description = IntentDescription("Opens the player, its lyrics, the queue, or right where you choose the speaker.")
    static let openAppWhenRun = true
    @Parameter(title: "Part", default: .player) var part: PlayerPart
    static var parameterSummary: some ParameterSummary { Summary("Open \(\.$part)") }
    init() {}
    init(_ part: PlayerPart) { self.part = part }
    @MainActor func perform() async throws -> some IntentResult { await Remote.open(part); return .result() }
}

// MARK: What can be set

enum NowLook: String, AppEnum {
    case colors, cover, plain
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Look"
    static let caseDisplayRepresentations: [NowLook: DisplayRepresentation] = [.colors: "Colors of the Cover", .cover: "Large Cover", .plain: "Plain"]
}
enum NowButton: String, AppEnum {
    case favorite, next, shuffle, repeats, speakers, none
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Button"
    static let caseDisplayRepresentations: [NowButton: DisplayRepresentation] = [.favorite: "Favorite", .next: "Next", .shuffle: "Shuffle", .repeats: "Repeat", .speakers: "Speaker", .none: "None"]
}
enum NowBelow: String, AppEnum {
    case next, pinned, played, added, playlists
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "List"
    static let caseDisplayRepresentations: [NowBelow: DisplayRepresentation] = [.next: "Next Songs", .pinned: "Pinned", .played: "Recently Played", .added: "Recently Added", .playlists: "Playlists"]
    var shelf: Board.Shelf? { switch self { case .next: nil; case .pinned: .pinned; case .played: .played; case .added: .added; case .playlists: .playlists } }
}
struct NowOptions: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Now Playing"
    static let description = IntentDescription("The song that’s playing, with its buttons.")
    @Parameter(title: "Look", default: .colors) var look: NowLook
    @Parameter(title: "Extra Button", default: .favorite) var button: NowButton
    @Parameter(title: "Below", default: .next) var below: NowBelow
    @Parameter(title: "A Press Opens", default: .player) var opens: PlayerPart
    static var parameterSummary: some ParameterSummary {
        When(widgetFamily: .oneOf, [.systemLarge, .systemExtraLarge]) { Summary { \.$look; \.$button; \.$below; \.$opens } } otherwise: { Summary { \.$look; \.$button; \.$opens } }
    }
}

enum ShelfChoice: String, AppEnum {
    case pinned, played, added, plays, favorites, playlists, random, mine
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Shelf"
    static let caseDisplayRepresentations: [ShelfChoice: DisplayRepresentation] = [
        .pinned: "Pinned", .played: "Recently Played", .added: "Recently Added", .plays: "Most Played", .favorites: "Favorites", .playlists: "Playlists", .random: "Random", .mine: "My Choice",
    ]
    var title: LocalizedStringResource { Self.caseDisplayRepresentations[self]!.title }
}
enum PressChoice: String, AppEnum {
    case play, shuffle, open
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Press"
    static let caseDisplayRepresentations: [PressChoice: DisplayRepresentation] = [.play: "Plays It", .shuffle: "Shuffles It", .open: "Opens It"]
}
struct ShelfOptions: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Your Music"
    static let description = IntentDescription("Covers from your library. A press plays them.")
    @Parameter(title: "Show", default: .played) var shelf: ShelfChoice
    @Parameter(title: "Music", default: []) var mine: [MusicThing]
    @Parameter(title: "A Press", default: .play) var press: PressChoice
    @Parameter(title: "Names", default: true) var names: Bool
    static var parameterSummary: some ParameterSummary {
        When(\.$shelf, .equalTo, .mine) { Summary { \.$shelf; \.$mine; \.$press; \.$names } } otherwise: { Summary { \.$shelf; \.$press; \.$names } }
    }
}

struct ThingOptions: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "One Press"
    static let description = IntentDescription("An album, artist, playlist, collection or song that plays with one press.")
    @Parameter(title: "Music") var thing: MusicThing?
    @Parameter(title: "Shuffle", default: false) var shuffled: Bool
    static var parameterSummary: some ParameterSummary { Summary { \.$thing; \.$shuffled } }
}

// MARK: Control Center

struct ThingControlOptions: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Play Music"
    @Parameter(title: "Music") var thing: MusicThing?
}
struct PlayingIntent: SetValueIntent, AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play or Pause"
    static let isDiscoverable = false
    @Parameter(title: "Playing") var value: Bool
    @MainActor func perform() async throws -> some IntentResult { try await Remote.set(playing: value); return .result() }
}
struct FavoriteIntent: SetValueIntent, AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Favorite"
    static let isDiscoverable = false
    @Parameter(title: "Favorite") var value: Bool
    @MainActor func perform() async throws -> some IntentResult { try await Remote.set(favorite: value); return .result() }
}
