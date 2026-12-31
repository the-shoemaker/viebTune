import AppIntents
import SwiftUI
import WidgetKit

@main struct ViebTuneWidgets: WidgetBundle {
    var body: some Widget {
        NowWidget()
        ShelfWidget()
        ThingWidget()
        PlayControl()
        FavoriteControl()
        ThingControl()
    }
}

/// Never real here: the system runs the buttons in the app.
enum Remote {
    static func press(_ button: RemoteButton) async throws {}
    static func play(_ id: String, shuffled: Bool) async throws {}
    static func set(playing: Bool) async throws {}
    static func set(favorite: Bool) async throws {}
    static func jump(_ id: String, place: Int) async throws {}
    static func open(_ id: String) async {}
    static func open(_ part: PlayerPart) async {}
}

/// What can be chosen when a widget is set up: what the app wrote down.
enum Catalog {
    static func things(_ ids: [String]) async -> [MusicThing] {
        let all = Dictionary((Board.suggestions() + Board.everything).map { ($0.id, $0) }) { a, _ in a }
        return ids.compactMap { all[$0] }
    }
    static func find(_ text: String) async -> [MusicThing] {
        let words = plain(text).split(separator: " ")
        guard !words.isEmpty else { return await suggested() }
        // What begins like it comes first.
        let found = Board.everything.compactMap { thing -> (MusicThing, Int)? in
            let name = plain(thing.title), all = name + " " + plain(thing.artist)
            return words.allSatisfy(all.contains) ? (thing, name.hasPrefix(words[0]) ? 0 : name.contains(words[0]) ? 1 : 2) : nil
        }
        return found.sorted { $0.1 < $1.1 }.prefix(60).map(\.0)
    }
    static func suggested() async -> [MusicThing] { Board.suggestions() }
    private static func plain(_ text: String) -> String { text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil) }
}

// MARK: - The song that's playing

struct NowEntry: TimelineEntry { let date: Date; let now: NowNote?; let options: NowOptions; var shelf: [MusicThing] = [] }

struct NowProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> NowEntry { NowEntry(date: .now, now: Self.example, options: NowOptions()) }
    func snapshot(for options: NowOptions, in context: Context) async -> NowEntry { NowEntry(date: .now, now: Board.now ?? (context.isPreview ? Self.example : nil), options: options, shelf: shelf(options)) }
    func timeline(for options: NowOptions, in context: Context) async -> Timeline<NowEntry> {
        let now = Board.now, first = NowEntry(date: .now, now: now, options: options, shelf: shelf(options))
        guard let now, let end = now.span?.upperBound else { return Timeline(entries: [first], policy: .never) }
        // The app says when the next song begins. If it doesn't, it was ended, and nothing plays anymore.
        var over = now
        over.isPlaying = false; over.position = 0
        return Timeline(entries: [first, NowEntry(date: max(end.addingTimeInterval(20), .now.addingTimeInterval(5)), now: over, options: options, shelf: first.shelf)], policy: .never)
    }
    private func shelf(_ options: NowOptions) -> [MusicThing] { options.below.shelf.map { Board.shelves[$0.rawValue] ?? [] } ?? [] }
    static let example = NowNote(song: MusicThing(kind: .track, key: "example", title: "Your Song", artist: "Your Artist"), isPlaying: false, position: 72, duration: 214)
}

struct NowWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: WidgetKind.now, intent: NowOptions.self, provider: NowProvider()) { NowScreen(entry: $0) }
            .configurationDisplayName("Now Playing").description("The song that’s playing, with its buttons.").supportedFamilies(Self.families)
    }
    #if os(iOS)
    private static let families: [WidgetFamily] = [.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge, .accessoryRectangular, .accessoryCircular, .accessoryInline]
    #else
    private static let families: [WidgetFamily] = [.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge]
    #endif
}

private struct NowScreen: View {
    let entry: NowEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.showsWidgetContainerBackground) private var showsGround
    @Environment(\.widgetRenderingMode) private var mode
    /// A clear or tinted Home Screen takes it away, and the cover with it.
    private var hasGround: Bool { showsGround && mode == .fullColor }
    var body: some View {
        let look = entry.options.look
        // A large cover behind a list would only be in its way.
        let isCover = look == .cover && (family == .systemSmall || family == .systemMedium)
        NowView(family: family, now: entry.now, look: look == .cover && !isCover ? .colors : look, button: entry.options.button, below: entry.options.below, shelf: entry.shelf, hasGround: hasGround)
            .containerBackground(for: .widget) { WidgetGround(colors: entry.now?.colors ?? [], cover: isCover ? entry.now?.song : nil, isPlain: look == .plain) }
            .widgetURL(URL(string: "viebtune://player/\(entry.options.opens.rawValue)"))
    }
}

// MARK: - A shelf

struct ShelfEntry: TimelineEntry { let date: Date; let options: ShelfOptions; let things: [MusicThing] }

struct ShelfProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> ShelfEntry { ShelfEntry(date: .now, options: ShelfOptions(), things: (0..<32).map { MusicThing(kind: .album, key: "\($0)", title: "Album", artist: "Artist") }) }
    func snapshot(for options: ShelfOptions, in context: Context) async -> ShelfEntry { entry(options, context) }
    func timeline(for options: ShelfOptions, in context: Context) async -> Timeline<ShelfEntry> {
        let entry = entry(options, context)
        Board.misses(entry.things.prefix(32).compactMap(\.thumb))
        return Timeline(entries: [entry], policy: .never)
    }
    private func entry(_ options: ShelfOptions, _ context: Context) -> ShelfEntry {
        let things = options.shelf == .mine ? options.mine : Board.shelves[options.shelf.rawValue] ?? []
        return things.isEmpty && context.isPreview ? placeholder(in: context) : ShelfEntry(date: .now, options: options, things: things)
    }
}

struct ShelfWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: WidgetKind.shelf, intent: ShelfOptions.self, provider: ShelfProvider()) { entry in
            ShelfScreen(entry: entry).containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Your Music").description("Covers from your library. A press plays them.").supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge])
    }
}
private struct ShelfScreen: View {
    let entry: ShelfEntry
    @Environment(\.widgetFamily) private var family
    var body: some View { ShelfView(family: family, shelf: entry.options.shelf, things: entry.things, press: entry.options.press, names: entry.options.names) }
}

// MARK: - One thing

struct ThingEntry: TimelineEntry { let date: Date; let thing: MusicThing?; let shuffled: Bool }

struct ThingProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> ThingEntry { ThingEntry(date: .now, thing: MusicThing(kind: .album, key: "example", title: "Your Album", artist: "Your Artist"), shuffled: false) }
    func snapshot(for options: ThingOptions, in context: Context) async -> ThingEntry { entry(options, context) }
    func timeline(for options: ThingOptions, in context: Context) async -> Timeline<ThingEntry> {
        let entry = entry(options, context)
        Board.misses([entry.thing?.thumb].compactMap { $0 })
        return Timeline(entries: [entry], policy: .never)
    }
    /// Until something is chosen: what you heard last.
    private func entry(_ options: ThingOptions, _ context: Context) -> ThingEntry {
        ThingEntry(date: .now, thing: options.thing ?? Board.shelves[Board.Shelf.played.rawValue]?.first ?? (context.isPreview ? placeholder(in: context).thing : nil), shuffled: options.shuffled)
    }
}

struct ThingWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: WidgetKind.thing, intent: ThingOptions.self, provider: ThingProvider()) { ThingScreen(entry: $0) }
            .configurationDisplayName("One Press").description("An album, artist, playlist, collection or song that plays with one press.").supportedFamilies(Self.families)
    }
    #if os(iOS)
    private static let families: [WidgetFamily] = [.systemSmall, .accessoryCircular, .accessoryRectangular]
    #else
    private static let families: [WidgetFamily] = [.systemSmall]
    #endif
}
private struct ThingScreen: View {
    let entry: ThingEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.showsWidgetContainerBackground) private var showsGround
    @Environment(\.widgetRenderingMode) private var mode
    /// A clear or tinted Home Screen takes it away, and the cover with it.
    private var hasGround: Bool { showsGround && mode == .fullColor }
    var body: some View {
        ThingView(family: family, thing: entry.thing, shuffled: entry.shuffled, hasGround: hasGround)
            .containerBackground(for: .widget) { WidgetGround(cover: entry.thing, isPlain: entry.thing == nil) }
    }
}

// MARK: - Control Center, and the buttons of the Lock Screen

struct PlayControl: ControlWidget {
    struct Provider: ControlValueProvider {
        let previewValue = false
        func currentValue() async throws -> Bool { Board.now?.isPlaying ?? false }
    }
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: WidgetKind.playControl, provider: Provider()) { isPlaying in
            ControlWidgetToggle("viebTune", isOn: isPlaying, action: PlayingIntent()) { Label($0 ? "Playing" : "Paused", systemImage: $0 ? "pause.fill" : "play.fill") }
        }
        .displayName("Play or Pause").description("Goes on where you stopped, or pauses.")
    }
}
struct FavoriteControl: ControlWidget {
    struct Provider: ControlValueProvider {
        let previewValue = false
        func currentValue() async throws -> Bool { Board.now?.isFavorite ?? false }
    }
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: WidgetKind.favoriteControl, provider: Provider()) { isFavorite in
            ControlWidgetToggle("Favorite", isOn: isFavorite, action: FavoriteIntent()) { Label("Favorite", systemImage: $0 ? "star.fill" : "star") }
        }
        .displayName("Favorite Song").description("Gives the song that’s playing five stars, or a heart.")
    }
}
struct ThingControl: ControlWidget {
    struct Provider: AppIntentControlValueProvider {
        func previewValue(configuration: ThingControlOptions) -> MusicThing? { configuration.thing }
        func currentValue(configuration: ThingControlOptions) async throws -> MusicThing? { configuration.thing ?? Board.shelves[Board.Shelf.played.rawValue]?.first }
    }
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: WidgetKind.thingControl, provider: Provider()) { thing in
            ControlWidgetButton(action: thing.map { PlayThingIntent($0) } ?? PlayThingIntent(MusicThing(kind: .album, key: "", title: ""))) { Label { Text(thing?.title ?? String(localized: "Choose Music")) } icon: { Image(systemName: thing?.symbol ?? "music.note") } }
        }
        .displayName("Play Music").description("An album, artist, playlist, collection or song that plays with one press.").promptsForUserConfiguration()
    }
}
