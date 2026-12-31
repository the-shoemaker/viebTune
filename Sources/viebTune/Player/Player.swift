import MediaPlayer
import Observation
import SwiftUI
#if !os(macOS)
import AVFAudio
#endif

/// The queue and everything the player bar shows. The audio itself is `AudioPlayer`.
@MainActor @Observable
final class Player {
    static let shared = Player()

    struct Entry: Identifiable, Codable, Equatable {
        var id = UUID()
        var track: Item
        /// Nil in queues saved by older versions.
        var from: Source?
        var source: Source { from ?? .context }
    }
    /// Why a song is in the queue. After the current song come your own picks, then the rest of the album or playlist, then autoplay.
    /// `past` are songs from before this queue that came back by going back.
    enum Source: String, Codable { case user, past, context, autoplay }
    enum Repeat: String, Codable { case off, all, one }

    /// In playing order.
    private(set) var queue: [Entry] = []
    private(set) var index: Int? { didSet { if let current, current.source == .context { lastContext = current.id } } }
    private(set) var isPlaying = false
    /// Waiting for audio to arrive.
    private(set) var isWaiting = false
    private(set) var details = AudioDetails()
    private(set) var duration: Double = 0
    private(set) var shuffle = false
    private(set) var repeatMode = Repeat.off
    /// Where the queue came from (album, playlist… id), for highlighting.
    private(set) var contextID: String?
    private(set) var contextTitle: String?
    /// Songs you've heard, newest last.
    private(set) var history: [Entry] = []
    /// What played before this queue, oldest first. Going back past the beginning continues here.
    private var past: [Entry] = []
    /// Songs of the queue that were heard.
    @ObservationIgnored private var played: Set<UUID> = []
    /// Those in `past` that belong to the same queue as what's playing.
    @ObservationIgnored private var session: Set<UUID> = []
    /// What came up before the last edit, for Undo.
    private(set) var undoable: [Entry]?
    private var undoExpiry: Task<Void, Never>?
    private var extending: Task<Void, Never>?
    @ObservationIgnored private var stallCheck: Task<Void, Never>?

    /// Keep playing similar music when the queue runs out.
    var autoplay = UserDefaults.standard.object(forKey: "autoplay") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(autoplay, forKey: "autoplay")
            if !autoplay { setUpcoming(upcoming.filter { $0.source != .autoplay }) } else { queueChanged() }
        }
    }

    /// Whether songs autoplay chose appear in your history and count as played on the server.
    var autoplayCounts: Bool { UserDefaults.standard.object(forKey: "autoplayCounts") as? Bool ?? true }

    var volume: Double { didSet { UserDefaults.standard.set(volume, forKey: "volume"); applyVolume() } }
    var muted = false { didSet { if muted != oldValue { glide() } } }
    /// 0 while muted, 1 otherwise, and everything between on the way there, for the sound. The bar moves by itself, in step with the display.
    @ObservationIgnored private(set) var openness = 1.0
    @ObservationIgnored private var gliding: Timer?

    func toggleMute() { withAnimation(.smooth(duration: 0.16)) { muted.toggle() } }

    /// By hand: at once, also out of mute.
    func setVolume(_ new: Double) {
        gliding?.invalidate(); gliding = nil
        muted = false
        gliding?.invalidate(); gliding = nil
        openness = 1; volume = new
    }

    private func glide() {
        gliding?.invalidate()
        let from = openness, goal = muted ? 0.0 : 1.0, start = ProcessInfo.processInfo.systemUptime, time = 0.15 * abs(goal - from)
        let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { return timer.invalidate() }
                let x = time > 0 ? min((ProcessInfo.processInfo.systemUptime - start) / time, 1) : 1
                self.openness = from + (goal - from) * x * x * (3 - 2 * x)
                self.applyVolume()
                if x == 1 { timer.invalidate(); self.gliding = nil }
            }
        }
        gliding = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    /// Order before shuffling, by entry id.
    private var originalOrder: [UUID] = []
    /// The album or playlist song that played most recently.
    private var lastContext: UUID?
    let audio: AudioPlayer = {
        #if os(macOS)
        // Right to the speaker that was chosen. Without a choice nobody has to ask the sound system now, which can take a moment.
        if UserDefaults.standard.data(forKey: "speaker") != nil { _ = Speakers.shared }
        #endif
        return AudioPlayer()
    }()
    private var loaded = false
    private var resumeAt: Double = 0
    private var failures = 0
    private var reportTimer: Timer?
    private var syncTimer: Timer?
    private var waitingWork: DispatchWorkItem?
    private var waitingNotice: Task<Void, Never>?

    var current: Entry? { index.flatMap { queue.indices.contains($0) ? queue[$0] : nil } }
    var track: Item? { current?.track }
    /// Seconds, as heard. Read it from a timeline view; it isn't observable.
    var position: Double { loaded ? audio.position : resumeAt }
    /// How loud five parts of the sound are right now, bass first.
    var levels: [Float] { audio.levels }
    var upcoming: [Entry] { index.map { Array(queue.dropFirst($0 + 1)) } ?? [] }
    func upcoming(_ source: Source) -> [Entry] { upcoming.filter { $0.source == source } }
    private var client: (any MusicClient)? { LibraryStore.shared.client }

    private init() {
        volume = UserDefaults.standard.object(forKey: "volume") as? Double ?? 0.8
        restore()
        applyVolume()
        Task { if Equalizer.shared.isOn { Equalizer.shared.apply() } }
        audio.onEvent = { [weak self] event in MainActor.assumeIsolated { self?.handle(event) } }
        if AppInfo.showsNowPlaying { setUpRemoteCommands() }
        #if !os(macOS)
        watchAudioSession()
        #endif
    }

    /// Never a sound from test runs.
    /// For the development checks: what the demo would sound like, were it not silent.
    var heard: Double { pow(volume * level * openness, 2) }
    private func applyVolume() { audio.volume = AppInfo.isDemo ? 0 : Float(volume * level * openness) }

    // MARK: Starting

    /// Songs you queued yourself stay in line when you start something else.
    func play(_ tracks: [Item], startingAt start: Int? = nil, shuffled: Bool? = nil, context: String? = nil, title: String? = nil) {
        Haptics.tap()
        begin(tracks, startingAt: start, shuffled: shuffled, context: context, title: title)
    }
    private func begin(_ tracks: [Item], startingAt start: Int? = nil, shuffled: Bool? = nil, context: String? = nil, title: String? = nil, radio: Item? = nil) {
        let playable = tracks.filter { $0.part != nil }
        guard !playable.isEmpty else { LibraryStore.shared.notice = say("There’s nothing to play here."); return }
        let wanted = start.flatMap { tracks.indices.contains($0) ? tracks[$0] : nil }
        guard wanted.map(isAvailable) ?? playable.contains(where: isAvailable) else {
            LibraryStore.shared.notice = say("You’re offline. Only downloaded songs can play.")
            return
        }
        #if os(iOS) && !STORE
        trace("starts playing \(title ?? "songs"), from \(start.map(String.init) ?? "the top")")
        #endif
        let mine = upcoming(.user)
        var entries = playable.map { Entry(track: $0, from: .context) }
        originalOrder = entries.map(\.id)
        if let shuffled { shuffle = shuffled }
        var first = start.flatMap { s in tracks.indices.contains(s) ? playable.firstIndex(of: tracks[s]) : nil } ?? 0
        if shuffle {
            let head = start == nil ? nil : entries.remove(at: first)
            entries.shuffle()
            if let head { entries.insert(head, at: 0) }
            first = 0
        }
        // Without a connection, start with the first song that's here.
        if start == nil { first = entries.firstIndex { isAvailable($0.track) } ?? first }
        remember()
        keepTrail(without: mine)
        // Starting the same song over isn't a step.
        while past.last?.track.ratingKey == entries[first].track.ratingKey { past.removeLast() }
        queue = entries
        queue.insert(contentsOf: mine, at: first + 1)
        contextID = context
        contextTitle = title
        self.radio = radio
        if radio != nil { repeatMode = .off }
        undoable = nil
        failures = 0
        // At the same place as the song before, it's another one all the same.
        let isSamePlace = index == first
        go(to: first)
        if isSamePlace { lookAhead() }
    }

    // MARK: Radio

    /// The song everything goes by, for as long as you listen. Nil once something else is started.
    private(set) var radio: Item?

    /// More like this song, or like one by this artist or from this album, without an end.
    func startRadio(from item: Item) {
        Haptics.tap()
        Task {
            var song = item
            if item.kind != .track {
                do {
                    guard let one = try await LibraryStore.shared.tracks(for: item).filter({ $0.part != nil && isAvailable($0) }).randomElement() else { LibraryStore.shared.notice = say("There’s nothing to play here."); return }
                    song = one
                } catch { LibraryStore.shared.notice = error.localizedDescription; return }
            }
            let title = say("Radio: \(item.title)")
            guard let index, isPlaying, queue[index].track.ratingKey == song.ratingKey else { begin([song], shuffled: false, title: title, radio: song); return }
            // It's playing already. It goes on, and only what follows is new.
            extending?.cancel(); extending = nil
            radio = song; contextID = nil; contextTitle = title; shuffle = false; repeatMode = .off; originalOrder = [queue[index].id]
            withAnimation(.smooth(duration: 0.35)) { setUpcoming(upcoming.filter { $0.source == .user }) }
            LibraryStore.shared.notice = say("Songs like this one follow from here on.")
        }
    }

    /// Loads the songs of an album, artist, playlist… and plays them.
    func play(_ item: Item, shuffled: Bool = false) {
        Haptics.tap() // When it's pressed, not when the songs have arrived.
        Task {
            do {
                let tracks = try await LibraryStore.shared.tracks(for: item)
                begin(tracks, shuffled: shuffled, context: item.ratingKey, title: item.title)
            } catch { LibraryStore.shared.notice = error.localizedDescription }
        }
    }

    /// What pressing the song does that's already playing.
    enum Again: String, CaseIterable, Identifiable {
        case restart, open, toggle
        var id: String { rawValue }
        var title: String { switch self { case .restart: say("Starts It Over"); case .open: say("Opens the Player"); case .toggle: say("Pauses and Resumes") } }
    }

    #if os(iOS)
    private var star: Any?
    #endif
    /// The lock screen has room for one more button. iOS shows a star there, but nothing for shuffle or repeat (tried on iOS 27).
    func updateLockButton() {
        #if os(iOS)
        let like = MPRemoteCommandCenter.shared().likeCommand
        let wanted = AppInfo.showsNowPlaying && Extras.shared.ratings && UserDefaults.standard.bool(forKey: "lockFavorite")
        // Without anyone listening the button is gone. Only switched off, iOS may leave a star there that does nothing.
        if wanted, star == nil {
            star = like.addTarget { [weak self] _ in
                MainActor.assumeIsolated { self?.favoriteFromLockScreen() }
                return .success
            }
        } else if !wanted, let old = star { like.removeTarget(old); star = nil }
        like.isEnabled = wanted
        like.localizedTitle = say("Favorite")
        like.localizedShortTitle = say("Favorite")
        like.isActive = track.map { LibraryStore.shared.stars($0) >= 5 } ?? false
        let c = MPRemoteCommandCenter.shared()
        c.changeShuffleModeCommand.currentShuffleType = shuffle ? .items : .off
        c.changeRepeatModeCommand.currentRepeatType = switch repeatMode { case .off: .off; case .all: .all; case .one: .one }
        #endif
    }

    /// True if the song was playing already and the setting took care of it.
    func pressedAgain(_ song: Item) -> Bool {
        guard track?.ratingKey == song.ratingKey, let what = UserDefaults.standard.string(forKey: "pressedAgain").flatMap(Again.init), what != .restart else { return false }
        Haptics.tap()
        if what == .toggle { toggle() } else { if !isPlaying { toggle() }; Navigator.shared.showStage(true) }
        return true
    }

    /// A single song, from its place in the sidebar.
    func press(_ song: Item) { if !pressedAgain(song) { play([song], startingAt: 0) } }

    /// A genre, mood or style: whatever is in it, up to an afternoon's worth.
    func play(_ tag: Tag, kind: TagKind, shuffled: Bool) { Haptics.tap(); Task { let tracks = await tagTracks(tag, kind: kind, shuffled: shuffled); if !tracks.isEmpty { begin(tracks, shuffled: shuffled, title: tag.title) } } }
    func queue(_ tag: Tag, kind: TagKind, next: Bool) { Task { let tracks = await tagTracks(tag, kind: kind, shuffled: true); if !tracks.isEmpty { next ? playNext(tracks) : addToQueue(tracks) } } }

    private func tagTracks(_ tag: Tag, kind: TagKind, shuffled: Bool) async -> [Item] {
        let store = LibraryStore.shared
        guard let client = store.client, let library = store.library else { return [] }
        do {
            var items = try await client.tagItems(kind, tag: tag.id, library: library.id, limit: nil)
            if shuffled { items.shuffle() }
            let some = items.prefix(kind.isArtist ? 25 : 50)
            let lists = await withTaskGroup(of: (Int, [Item]).self) { group in
                for (i, item) in some.enumerated() { group.addTask { (i, (try? await store.tracks(for: item)) ?? []) } }
                return await group.reduce(into: [Int: [Item]]()) { $0[$1.0] = $1.1 }
            }
            let tracks = some.indices.flatMap { lists[$0] ?? [] }
            if tracks.isEmpty { store.notice = say("There’s nothing to play here.") }
            return shuffled ? Array(tracks.shuffled().prefix(500)) : tracks
        } catch { store.notice = error.localizedDescription; return [] }
    }

    // MARK: Changing the queue

    /// Right after the current song.
    func playNext(_ tracks: [Item]) { insert(tracks, first: true) }
    /// After the songs you've queued before, ahead of the rest of the album or playlist.
    func addToQueue(_ tracks: [Item]) { insert(tracks, first: false) }

    private func insert(_ tracks: [Item], first: Bool) {
        let entries = tracks.filter { $0.part != nil }.map { Entry(track: $0, from: .user) }
        guard !entries.isEmpty else { return }
        // Without a connection, only what's downloaded can be played at all.
        guard entries.contains(where: { isAvailable($0.track) }) else {
            LibraryStore.shared.notice = entries.count == 1 ? say("You’re offline, and “\(entries[0].track.title)” isn’t downloaded.") : say("You’re offline, and none of these songs are downloaded.")
            return
        }
        guard index != nil else { play(tracks); return }
        let mine = upcoming(.user)
        setUpcoming((first ? entries + mine : mine + entries) + upcoming.filter { $0.source != .user })
        let what = entries.count == 1 ? "“\(entries[0].track.title)”" : songs(entries.count)
        Haptics.drop()
        LibraryStore.shared.notice = first ? say("\(what) will play next") : say("Added \(what) to the queue")
    }

    /// Replaces what comes after the current song. Your picks always go first, autoplay last.
    private func setUpcoming(_ new: [Entry], undo: Bool = false) {
        guard let index else { return }
        if undo { offerUndo() }
        let sorted = [Source.user, .past, .context, .autoplay].flatMap { source in new.filter { $0.source == source } }
        queue = Array(queue.prefix(index + 1)) + sorted
        queueChanged()
    }

    func remove(_ ids: Set<UUID>) {
        let kept = upcoming.filter { !ids.contains($0.id) }
        if kept.count < upcoming.count { setUpcoming(kept, undo: true) }
    }

    func clear(_ source: Source) {
        if source == .context { radio = nil }
        setUpcoming(upcoming.filter { $0.source != source }, undo: true)
    }

    /// Puts a song that's already waiting into a section, where it was dropped.
    func place(_ id: UUID, in source: Source, at position: Int) {
        var rest = upcoming
        guard let i = rest.firstIndex(where: { $0.id == id }) else { return }
        let entry = rest.remove(at: i)
        var part = rest.filter { $0.source == source }
        part.insert(Entry(id: entry.id, track: entry.track, from: source), at: min(max(position, 0), part.count))
        setUpcoming(rest.filter { $0.source != source } + part)
    }

    /// Reorders within one section.
    func move(_ source: Source, from offsets: IndexSet, to destination: Int) {
        var part = upcoming(source)
        part.move(fromOffsets: offsets, toOffset: destination)
        setUpcoming(upcoming.filter { $0.source != source } + part)
    }

    /// Moves songs that are already in the queue to the front or the end of your picks.
    func promote(_ ids: Set<UUID>, first: Bool) {
        let picked = upcoming.filter { ids.contains($0.id) }.map { Entry(id: $0.id, track: $0.track, from: .user) }
        let rest = upcoming.filter { !ids.contains($0.id) }
        let mine = rest.filter { $0.source == .user }
        setUpcoming((first ? picked + mine : mine + picked) + rest.filter { $0.source != .user })
    }

    private func offerUndo() {
        undoable = upcoming
        undoExpiry?.cancel()
        undoExpiry = Task { try? await Task.sleep(for: .seconds(20)); if !Task.isCancelled { undoable = nil } }
    }

    func undo() {
        guard let undoable, let index else { return }
        // Songs that started playing meanwhile don't come back.
        let gone = Set(queue.prefix(index + 1).map(\.id))
        self.undoable = nil
        setUpcoming(undoable.filter { !gone.contains($0.id) })
    }

    private func remember() {
        guard let current, position > 10 || position > duration / 2 else { return }
        addToHistory(current)
    }
    private func addToHistory(_ entry: Entry) {
        history.removeAll { $0.track.ratingKey == entry.track.ratingKey }
        history = history.suffix(99) + [Entry(track: entry.track, from: entry.from)]
        played.insert(entry.id)
        if entry.source != .autoplay || autoplayCounts { PlayHistory.shared.add(entry.track) }
    }

    /// Songs that leave the queue but belong to what you've been listening to.
    private func leaveBehind(_ heard: [Entry]) {
        let kept = heard.map { Entry(track: $0.track, from: .past) }
        for (old, new) in zip(heard, kept) where old.source != .past || session.contains(old.id) { session.insert(new.id) }
        past = (past + kept).suffix(500)
        session.formIntersection((past + queue).map(\.id))
    }

    /// The queue from its beginning: what was heard of it, what's playing and what's still to come. Each song once.
    var wholeQueue: [Item] {
        guard let index else { return [] }
        let before = past.filter { session.contains($0.id) }
        let here = queue.enumerated().filter { i, entry in i == index || (entry.source == .past ? session.contains(entry.id) : i > index || played.contains(entry.id)) }.map(\.element)
        var seen = Set<String>()
        return (before + here).map(\.track).filter { seen.insert($0.ratingKey).inserted }
    }

    /// The queue is about to be replaced: what was heard of it stays reachable by going back.
    private func keepTrail(without waiting: [Entry]) {
        let waitingOnes = waiting, waiting = Set(waiting.map(\.id)), now = current?.id
        let heard = queue.filter { ($0.source == .past || $0.id == now || played.contains($0.id)) && !waiting.contains($0.id) }
        leaveBehind(heard)
        // Without anything of yours in line, this is the start of a new queue.
        if waitingOnes.isEmpty { session = [] }
        played = []
    }

    /// Plays a song from the history right away, then carries on with the queue.
    func replay(_ entry: Entry) {
        Haptics.tap()
        guard let index else { play([entry.track]); return }
        remember()
        queue.insert(Entry(track: entry.track, from: .user), at: index + 1)
        go(to: index + 1)
    }

    func clear() {
        reportEnd(at: position)
        audio.stop()
        queue = []; index = nil; isPlaying = false; isWaiting = false; loaded = false; resumeAt = 0; contextID = nil; contextTitle = nil; radio = nil; history = []; past = []; played = []; session = []; undoable = nil
        Preloader.shared.update([], connectionIsIdle: { false })
        stateChanged()
        save()
    }

    // MARK: Transport

    /// The downloaded or cached file if there is one, otherwise a stream in the quality that fits.
    private func audioItem(_ entry: Entry) -> AudioItem? {
        let track = entry.track
        guard var item = client?.audioItem(for: track, id: entry.id) else { return nil }
        item.mono = Mono.shared.applies(to: track)
        func convert(_ kbps: Int, _ name: String) {
            if let url = client?.convertedURL(for: track, kbps: kbps) { item.others = [item.url]; item.url = url }
            item.cacheName = name; item.fileName = "track.mp3"; item.converted = true; item.fallback = nil; item.least = Int64(Double(kbps) * 125 * track.seconds * 0.45)
        }
        if let song = Downloads.shared.local(track) {
            if let kbps = song.kbps, song.name.contains("|mp3-") { convert(kbps, song.name) } else { item.cacheName = song.name; if song.name.contains("|aac-") { item.fileName = "track.m4a"; item.others = []; item.fallback = nil } }
            return item
        }
        guard let name = item.cacheName, !AudioCache.has(name) else { return item }
        if let kbps = [320, 192, 128].first(where: { AudioCache.has("\(name)|mp3-\($0)") }) { convert(kbps, "\(name)|mp3-\(kbps)"); return item }
        // Decided once per song, so what's loaded ahead is what gets played.
        let kbps = chosen[entry.id] ?? Quality.stream.target(for: track, mobile: Connection.shared.isMobile) ?? 0
        chosen[entry.id] = kbps
        if kbps > 0 { convert(kbps, "\(name)|mp3-\(kbps)") }
        return item
    }
    /// Its file, for listening to a part of it. Only what's here already is kept: the rest would push out what you've really heard.
    func file(of track: Item) -> AudioItem? {
        guard var item = client?.audioItem(for: track, id: UUID()) else { return nil }
        if let song = Downloads.shared.local(track) { item.cacheName = song.name; if song.name.contains("|aac-") { item.fileName = "track.m4a"; item.others = []; item.fallback = nil } else if song.name.contains("|mp3-") { item.fileName = "track.mp3" }; return item }
        if let name = item.cacheName, !AudioCache.has(name) {
            if let kbps = [320, 192, 128].first(where: { AudioCache.has("\(name)|mp3-\($0)") }) { item.cacheName = "\(name)|mp3-\(kbps)"; item.fileName = "track.mp3" } else { item.cacheName = nil }
        }
        return item
    }
    /// It can play without a connection.
    func isHere(_ track: Item) -> Bool {
        if Downloads.shared.local(track) != nil { return true }
        guard let name = client?.cacheName(for: track) else { return false }
        return AudioCache.has(name) || [320, 192, 128].contains { AudioCache.has("\(name)|mp3-\($0)") }
    }

    /// Where the sound of the song in the player comes from. With `kbps` it's a smaller version of it.
    enum Origin { case download, kept, server }
    var origin: (from: Origin, kbps: Int?)? {
        guard let current else { return nil }
        if let song = Downloads.shared.local(current.track) { return (.download, song.kbps) }
        guard let name = client?.cacheName(for: current.track) else { return nil }
        if AudioCache.has(name) { return (.kept, nil) }
        if let kbps = [320, 192, 128].first(where: { AudioCache.has("\(name)|mp3-\($0)") }) { return (.kept, kbps) }
        return (.server, chosen[current.id].flatMap { $0 > 0 ? $0 : nil })
    }

    /// Stream quality by entry, 0 for the original.
    @ObservationIgnored private var chosen: [UUID: Int] = [:]

    /// Whether it can play right now.
    func isAvailable(_ track: Item) -> Bool {
        guard LibraryStore.shared.isOffline else { return true }
        if Downloads.shared.local(track) != nil { return true }
        guard let name = client?.cacheName(for: track) else { return false }
        return AudioCache.has(name) || [320, 192, 128].contains { AudioCache.has("\(name)|mp3-\($0)") }
    }

    /// The quality setting, or the network it depends on, changed. What's playing stays as it is.
    func streamQualityChanged() {
        let keep = chosen.filter { $0.key == current?.id }
        chosen = keep
        queueChanged()
    }

    /// The server has another address now: downloads in progress go on from there.
    func serverMoved() {
        var addresses: [String: [URL]] = [:]
        for entry in [current].compactMap({ $0 }) + upcoming.prefix(Preloader.count + 1) {
            if let item = audioItem(entry), let name = item.cacheName { addresses[name] = [item.url] + item.others }
        }
        StreamSource.moveAll(addresses)
        if loaded { audio.setNext(nextEntry.flatMap(audioItem)) }
    }

    func offlineChanged() {
        guard index != nil else { return }
        queueChanged()
        if LibraryStore.shared.isOffline, isWaiting { skipToAvailable() }
    }

    /// Playback that broke off goes on by itself once there's a connection again.
    func connectionReturned() {
        streamQualityChanged()
        guard let lostAt, Date().timeIntervalSince(lostAt) < 15 * 60, !isPlaying, !LibraryStore.shared.isOffline else { return }
        self.lostAt = nil
        if let index { go(to: index, at: position) }
    }
    @ObservationIgnored private var lostAt: Date? { didSet { if lostAt == nil { letGo?.cancel(); letGo = nil } } }
    @ObservationIgnored private var letGo: Task<Void, Never>?

    /// Nothing comes in any more: rather the next song that's here than silence.
    private func skipToAvailable() {
        guard isPlaying, let index, let current, !isAvailable(current.track), let next = queue.indices.dropFirst(index + 1).first(where: { isAvailable(queue[$0].track) }) else { return }
        LibraryStore.shared.notice = say("No connection. Going on with what’s downloaded.")
        go(to: next)
    }

    /// The song has run dry. If the connection is too slow for it, a smaller version gets there sooner.
    private func eased() {
        guard isPlaying, isWaiting, let index, let current, Quality.stream == .automatic, chosen[current.id] == 0, let speed = Bandwidth.kbps,
              let part = current.track.part, let name = client?.cacheName(for: current.track), !AudioCache.has(name) else { return }
        let own = Double(part.bitrate ?? 1000), kbps = [320, 192].first { Double($0) * 1.6 <= speed } ?? 128
        let at = position, ahead = max(duration - at, 0)
        // A conversion starts at the beginning of the song, so it has to catch up first.
        let catchUp = (at + 8) * Double(kbps) / speed, waiting = ahead * own / speed - ahead
        guard Double(kbps) * 1.15 < own, catchUp < waiting, catchUp < 40 else { return }
        // What was decided for the songs after it came from before anybody knew how slow it is here.
        chosen = [current.id: kbps]
        go(to: index, at: at)
        lookAhead()
    }

    /// For karaoke: what plays now and next.
    var currentAudio: AudioItem? { loaded ? current.flatMap(audioItem) : nil }
    var nextAudio: AudioItem? { nextEntry.flatMap(audioItem) }
    func comingAudio(_ count: Int) -> [AudioItem] {
        guard count > 0, loaded else { return [] }
        guard repeatMode != .one else { return [] }
        return Array(([nextEntry].compactMap { $0 } + upcoming.dropFirst().filter { repeatMode == .off || $0.source != .autoplay }).prefix(count)).compactMap(audioItem)
    }
    var voice: Float { get { audio.voice } set { audio.voice = newValue } }
    /// Decodes again from here on, because how it should sound has changed.
    func refreshAudio(must: Bool = false) {
        guard loaded, let current, let item = audioItem(current) else { return }
        // Under the running music, so there's nothing to hear but the difference.
        if audio.swap(item) || !must { return }
        audio.load(item, at: audio.position, play: isPlaying, next: nextAudio)
    }

    /// Mono went on or off: heard at once if it's about the current song, otherwise when the song comes.
    func soundChanged() {
        guard loaded, let track else { return }
        if details.mono != Mono.shared.applies(to: track) { refreshAudio(must: true) }
        audio.setNext(nextEntry.flatMap(audioItem))
    }

    func evenVolumeChanged() {
        audio.forgetLevels()
        guard loaded else { return }
        refreshAudio(must: true)
        audio.setNext(nextEntry.flatMap(audioItem))
    }

    private func go(to i: Int, at seconds: Double = 0, play: Bool = true) {
        guard queue.indices.contains(i) else { return }
        let changes = i != index, seenPosition = position
        // Another song was chosen in the middle of a fade-out.
        if changes, fading == .falling { endFade() }
        fullVolume()
        index = i
        duration = queue[i].track.seconds
        resumeAt = seconds
        if changes { reportEnd(at: seenPosition) }
        guard let item = audioItem(queue[i]) else {
            // Nobody knows how to get at it: the song before mustn't go on under this one's name.
            audio.stop(); isPlaying = false; loaded = false
            LibraryStore.shared.notice = say("“\(queue[i].track.title)” isn’t on any of your servers.")
            stateChanged(); return
        }
        audio.load(item, at: seconds, play: play, next: nextEntry.flatMap(audioItem))
        loaded = true
        isPlaying = play
        stateChanged()
        report(play ? "playing" : "paused")
        save()
        if changes { lookAhead() }
    }

    // MARK: Fading in and out

    enum Fade { case rising, falling }
    static let fadeLength = 10.0
    /// Nil unless the sound is slowly coming or going.
    private(set) var fading: Fade?
    /// How far up the fade is, 0…1.
    @ObservationIgnored private(set) var fadeProgress = 1.0
    @ObservationIgnored private var fadeTimer: Timer?
    @ObservationIgnored private var fadeSeconds = fadeLength
    @ObservationIgnored private var fadesToSleep = false
    /// The volume takes the square of this, so the steps sound even. Slow at both ends.
    private var level: Double { fadeProgress * fadeProgress * (3 - 2 * fadeProgress) }

    /// Starts something, or goes on with the song, out of silence. Turns a fade-out around.
    func fadeIn(_ start: (() -> Void)? = nil) {
        if !isPlaying { fadeProgress = 0; applyVolume() }
        fadeSeconds = Self.fadeLength; fadesToSleep = false
        fading = .rising
        if !isPlaying { if let start { start() } else { resume() } }
        runFade()
    }

    /// Pauses at the end of it. For the sleep timer it takes longer, and goes back to where it began: nobody heard the rest.
    func fadeOut(over seconds: Double = fadeLength, toSleep: Bool = false) {
        guard isPlaying else { return }
        fadeSeconds = seconds; fadesToSleep = toSleep
        fading = .falling
        runFade()
    }

    private func runFade() {
        fadeTimer?.invalidate()
        var last = ProcessInfo.processInfo.systemUptime, heard = isPlaying, waited = 0.0, place = position
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, let fading = self.fading else { return timer.invalidate() }
                let now = ProcessInfo.processInfo.systemUptime, step = now - last
                last = now
                if self.isPlaying { heard = true } else {
                    // The songs of an album may still have to be fetched.
                    waited += step
                    if heard || waited > 20 { self.endFade() }
                    return
                }
                // Silence while loading doesn't count.
                let moves = self.position != place
                place = self.position
                if fading == .rising, self.isWaiting || (!moves && self.fadeProgress == 0) { return }
                self.fadeProgress = min(max(self.fadeProgress + (fading == .rising ? step : -step) / self.fadeSeconds, 0), 1)
                self.applyVolume()
                if fading == .falling, self.fadeProgress == 0 {
                    let sleeps = self.fadesToSleep
                    self.pause()
                    if sleeps { self.seek(to: max(self.position - self.fadeSeconds, 0)); SleepTimer.shared.hasStopped() }
                } else if fading == .rising, self.fadeProgress == 1 { self.endFade() }
            }
        }
        fadeTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    /// Your own volume was never touched, the fade only lies on top of it. It's lifted once the last sound is out, so nothing flares up.
    private func endFade() {
        fadeTimer?.invalidate(); fadeTimer = nil
        guard fading != nil else { return }
        fading = nil
        Task { try? await Task.sleep(for: .milliseconds(500)); if !isPlaying { fullVolume() } }
    }
    private func fullVolume() { if fading == nil, fadeProgress != 1 { fadeProgress = 1; applyVolume() } }

    func toggle() { isPlaying ? pause() : resume() }

    func resume() {
        guard let index else { return }
        lostAt = nil
        interrupted = false
        fullVolume()
        if loaded { audio.resume(); isPlaying = true; stateChanged(); report("playing") }
        else { go(to: index, at: resumeAt) }
    }

    func pause() {
        // Stopped by hand while the connection was gone: then it isn't to start on its own later.
        if lostAt != nil { lostAt = nil; audio.pause() }
        interrupted = false
        guard isPlaying else { return }
        endFade()
        audio.pause()
        isPlaying = false
        setWaiting(false)
        stateChanged()
        report("paused")
        save()
    }

    func next() {
        guard let index else { return }
        remember()
        if let following = following(index) { go(to: following) }
        else if repeatMode == .all { go(to: beginning) }
        else { stopAtEnd() }
    }

    func previous() {
        guard let index else { return }
        if position > 4 { seek(to: 0) }
        else if let before = queue.indices.prefix(index).last(where: { isAvailable(queue[$0].track) }) { go(to: before) }
        // The list has gone round at least once.
        else if repeatMode == .all, let last = queue.last, played.contains(last.id) { go(to: queue.count - 1) }
        else if let i = past.lastIndex(where: { isAvailable($0.track) }) {
            // Further back than this queue goes. It stays as it is and follows again afterwards.
            let back = Array(past[i...])
            past.removeSubrange(i...)
            queue.insert(contentsOf: back, at: 0)
            self.index = index + back.count
            go(to: 0)
        } else { seek(to: 0) }
    }

    /// Where the queue itself starts, after older songs that were brought back.
    private var beginning: Int { queue.firstIndex { $0.source != .past } ?? 0 }

    // MARK: Mixing over by hand

    /// Songs can only be mixed into from one that's being heard.
    var canMix: Bool { isPlaying && !isWaiting && loaded && track != nil }
    var mixesForward: Entry? { index.flatMap { following($0) ?? (repeatMode == .all && beginning != $0 ? beginning : nil) }.map { queue[$0] } }
    var mixesBack: Entry? { index.flatMap { i in queue.indices.prefix(i).last { isAvailable(queue[$0].track) }.map { queue[$0] } ?? past.last { isAvailable($0.track) } } }

    /// A song from anywhere: it slips in here, and the queue goes on after it.
    func mix(into song: Item) {
        guard let index, canMix, isAvailable(song) else { return }
        let entry = Entry(track: song, from: .user)
        queue.insert(entry, at: index + 1)
        blend(into: entry)
    }

    /// One from the queue.
    func mix(into entry: Entry) {
        guard let index, canMix, isAvailable(entry.track) else { return }
        if let i = queue.firstIndex(where: { $0.id == entry.id }) {
            guard i != index else { return }
            guard i > index + 1 else { return blend(into: queue[i]) }
            let picked = queue.remove(at: i), moved = Entry(id: picked.id, track: picked.track, from: .user)
            queue.insert(moved, at: index + 1)
            blend(into: moved)
        } else if let i = past.lastIndex(where: { $0.id == entry.id }) {
            let back = Array(past[i...])
            past.removeSubrange(i...)
            queue.insert(contentsOf: back, at: 0)
            self.index = index + back.count
            blend(into: back[0])
        }
    }

    private func blend(into entry: Entry) {
        guard let item = audioItem(entry) else { return }
        if fading == .falling { endFade(); fullVolume() }
        Haptics.drop()
        LibraryStore.shared.notice = say("Mixing into “\(entry.track.title)”")
        audio.blend(into: item) { [weak self] in
            // Too little to work with, or it didn't load in time.
            guard let self, let i = self.queue.firstIndex(where: { $0.id == entry.id }), i != self.index else { return }
            self.remember()
            self.go(to: i)
        }
    }

    /// The song moves up and plays right away. Everything else stays in line behind it.
    func jump(to entry: Entry) {
        guard let index, let i = queue.firstIndex(where: { $0.id == entry.id }) else { return }
        remember()
        guard i > index else { go(to: i); return }
        let picked = queue.remove(at: i)
        // It's your own pick from now on, so the album still goes on where it was.
        queue.insert(Entry(id: picked.id, track: picked.track, from: .user), at: index + 1)
        go(to: index + 1)
    }

    func seek(to seconds: Double) {
        guard let index else { return }
        let target = min(max(0, seconds), max(0, duration - 0.5))
        guard loaded else { resumeAt = target; stateChanged(); return }
        go(to: index, at: target, play: isPlaying)
    }

    func skip(by seconds: Double) { seek(to: position + seconds) }

    private func stopAtEnd() {
        reportEnd(at: position)
        audio.stop()
        loaded = false
        isPlaying = false
        resumeAt = 0
        index = queue.isEmpty ? nil : beginning
        duration = track?.seconds ?? 0
        stateChanged()
        save()
    }

    /// Only the album or playlist is shuffled. Your own picks keep their order.
    func toggleShuffle() {
        shuffle.toggle()
        guard let index else { return }
        let current = queue[index]
        let mine = upcoming(.user) + upcoming(.past), auto = upcoming(.autoplay)
        // The order it really played in, for going back.
        let heard = queue.prefix(index).filter { $0.source == .past || played.contains($0.id) }
        var rest = queue.filter { $0.source == .context && $0.id != current.id }
        if shuffle {
            leaveBehind(heard)
            played.subtract(heard.map(\.id))
            queue = [current] + mine + rest.shuffled() + auto
            self.index = 0
        } else {
            let rank = Dictionary(originalOrder.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
            rest.sort { (rank[$0.id] ?? .max) < (rank[$1.id] ?? .max) }
            // Continue after the last album song that played, also when one of your picks is on.
            let anchor = current.source == .past ? -1 : (current.source == .context ? current.id : lastContext).flatMap { rank[$0] } ?? -1
            let before = rest.filter { (rank[$0.id] ?? .max) <= anchor }
            // Songs that are still in front of this one don't need to be remembered twice.
            let there = Set(before.map(\.id)), others = heard.filter { !there.contains($0.id) }
            leaveBehind(others)
            played.subtract(others.map(\.id))
            queue = before + [current] + mine + rest.dropFirst(before.count) + auto
            self.index = before.count
        }
        queueChanged()
    }

    func cycleRepeat() { setRepeat(repeatMode == .off ? .all : repeatMode == .all ? .one : .off) }
    func setRepeat(_ new: Repeat) {
        repeatMode = new
        // What autoplay chose waits until repeating is off again.
        queueChanged()
    }

    private func following(_ i: Int) -> Int? { queue.indices.dropFirst(i + 1).first { isAvailable(queue[$0].track) && !(repeatMode == .all && queue[$0].source == .autoplay) } }

    /// What follows the current song on its own.
    private var nextEntry: Entry? {
        guard let index, !SleepTimer.shared.waitsForSongEnd else { return nil }
        if repeatMode == .one { return repeated(queue[index]) }
        if let i = following(index) { return queue[i] }
        guard repeatMode == .all, queue.indices.contains(beginning) else { return nil }
        return beginning == index ? repeated(queue[beginning]) : queue[beginning]
    }

    /// The same song again needs its own id, so the player can tell the two rounds apart.
    private func repeated(_ entry: Entry) -> Entry {
        if let again, again.of == entry.id { return Entry(id: again.id, track: entry.track, from: entry.from) }
        let id = UUID()
        again = (entry.id, id)
        return Entry(id: id, track: entry.track, from: entry.from)
    }
    private var again: (of: UUID, id: UUID)?

    func sleepChanged() { if index != nil { queueChanged() } }

    private func queueChanged() {
        updateLockButton()
        if loaded { audio.setNext(nextEntry.flatMap(audioItem)) }
        save()
        lookAhead()
    }

    /// Everything that's done for songs before it's their turn.
    private func lookAhead() {
        extendIfNeeded()
        guard loaded else { return }
        let items = (repeatMode == .one ? [] : upcoming.filter { repeatMode == .off || $0.source != .autoplay }.prefix(50)).compactMap(audioItem)
        for item in items.prefix(3) { if let name = item.cacheName, !Loudness.isKnown(name), AudioCache.has(name) { Loudness.measure(name) } }
        Preloader.shared.update(items, current: currentAudio?.cacheName) { [audio] in audio.downloadsFinished }
        if let next = nextEntry?.track, next.ratingKey != warmed {
            warmed = next.ratingKey
            Task {
                _ = await LyricsProvider.shared.lyrics(for: TrackInfo(title: next.title, artist: next.artistName, album: next.albumName, duration: next.seconds, bundle: nil))
                if let thumb = next.thumb { for size in [120, 1200] { _ = await ImageLoader.shared.image(thumb, size: size) } }
            }
        }
    }
    private var warmed: String?

    func preloadSettingChanged() { lookAhead() }

    /// The last song that wasn't your own pick, as long as an album plays and then only others by the same artist.
    private var albumSeed: Item? {
        guard let first = queue.first(where: { $0.source == .context })?.track, Autoplay.same(contextID, first.parentRatingKey),
              let last = queue.last(where: { $0.source != .user })?.track else { return nil }
        return Autoplay.same(first.grandparentRatingKey, last.grandparentRatingKey) ? last : nil
    }

    /// Whether autoplay goes on with the same artist. For the queue's heading.
    var continuesArtist: Bool { Autoplay.AfterAlbum.chosen != .similar && albumSeed != nil }

    /// Autoplay should choose differently from now on.
    func autoplaySettingChanged() {
        extending?.cancel(); extending = nil
        setUpcoming(upcoming.filter { $0.source != .autoplay })
    }

    /// What autoplay goes by: the last few songs someone chose, played or still to come. Never its own, or each pick would lead a little further
    /// from where you started. Newest last.
    private var autoplaySeeds: [Item] {
        var seen = Set<String>(), seeds: [Item] = []
        for entry in (history + queue).reversed() where entry.source != .autoplay && seen.insert(entry.track.ratingKey).inserted {
            seeds.insert(entry.track, at: 0)
            if seeds.count == 3 { break }
        }
        return seeds
    }
    /// The newest seed the songs autoplay has waiting were chosen for.
    private var autoplayBasis: String?
    /// It looked, and there's nothing else to play.
    private(set) var autoplayFoundNothing = false
    private var refreshing: Task<Void, Never>?

    /// Someone chose something new since autoplay last looked: what it has waiting goes, and it looks again with that in mind.
    /// After a moment, so a few songs added one after another count as one change.
    private func refreshAutoplayIfStale() {
        guard autoplay, repeatMode == .off, let basis = autoplayBasis, upcoming.contains(where: { $0.source == .autoplay }),
              let newest = autoplaySeeds.last?.ratingKey, newest != basis else { return }
        refreshing?.cancel()
        refreshing = Task {
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled, autoplaySeeds.last?.ratingKey != autoplayBasis else { return }
            extending?.cancel(); extending = nil
            autoplayBasis = nil
            withAnimation(.smooth(duration: 0.35)) { setUpcoming(upcoming.filter { $0.source != .autoplay }) }
        }
    }

    private func extendIfNeeded() {
        refreshAutoplayIfStale()
        let radio = radio
        // A radio goes by its first song, and a little by one it found itself, or it would run out of ideas.
        let seeds = radio.map { first in [queue.filter { $0.source == .context && $0.track.ratingKey != first.ratingKey }.randomElement()?.track, first].compactMap { $0 } } ?? autoplaySeeds
        guard autoplay || radio != nil, repeatMode == .off, extending == nil, upcoming.count < 3, let seed = seeds.last ?? current?.track,
              let client, let albums = LibraryStore.shared.albums else { return }
        let heard = Set((queue + history).map(\.track.ratingKey)), queued = queue.map(\.track)
        let after = Autoplay.AfterAlbum.chosen, portion = radio == nil ? Autoplay.Portion.chosen : .songs, albumSeed = after == .similar || radio != nil ? nil : albumSeed
        let context = contextID
        extending = Task {
            var found: [Item] = []
            if let albumSeed { found = await Autoplay.album(after: albumSeed, queued: queued, albums: albums, forward: after == .next, client: client) }
            let sameArtist = !found.isEmpty
            if LibraryStore.shared.isOffline {
                found = found.filter(isAvailable)
                if found.isEmpty { found = Array(Downloads.shared.tracks.filter { !heard.contains($0.ratingKey) }.shuffled().prefix(12)) }
            } else if !sameArtist, !Task.isCancelled { found = await Autoplay.similar(to: seeds.isEmpty ? [seed] : seeds, excluding: heard, portion: portion, client: client, albums: albums) }
            guard !Task.isCancelled else { return }
            extending = nil
            autoplayFoundNothing = found.isEmpty
            guard autoplay || radio != nil, repeatMode == .off, index != nil, !found.isEmpty else { return }
            // Something else was started meanwhile.
            guard context == contextID, radio?.ratingKey == self.radio?.ratingKey else { extendIfNeeded(); return }
            let here = Set(queue.map(\.track.ratingKey))
            autoplayBasis = seed.ratingKey
            let new = found.filter { !here.contains($0.ratingKey) }.map { Entry(track: $0, from: radio == nil ? .autoplay : .context) }
            if radio != nil { originalOrder += new.map(\.id) }
            withAnimation(.smooth(duration: 0.35)) { setUpcoming(upcoming + new) }
        }
    }

    // MARK: Audio events

    private func handle(_ event: AudioPlayer.Event) {
        switch event {
        case .started(let id, let details, let length):
            self.details = details
            Karaoke.shared.started(details)
            failures = 0
            if let again, again.id == id, let index {
                reportEnd(at: duration)
                // Repeating: the entry takes over the new id.
                queue[index].id = id
                if let i = originalOrder.firstIndex(of: again.of) { originalOrder[i] = id }
                self.again = nil
            } else if let i = queue.firstIndex(where: { $0.id == id }), i != index {
                if let current { addToHistory(current) }
                reportEnd(at: duration)
                index = i
                lookAhead()
            }
            // The file knows its length better than the library, unless it's a converted stream.
            let listed = track?.seconds ?? 0
            duration = length > 0 && !details.converted ? length : listed
            audio.setNext(nextEntry.flatMap(audioItem))
            stateChanged()
            report(isPlaying ? "playing" : "paused")
            save()
        case .ended:
            if let current { addToHistory(current) }
            reportEnd(at: duration)
            // The next song is ready, but doesn't start.
            let sleeps = SleepTimer.shared.songEnded()
            if sleeps, let index, let next = repeatMode == .one ? index : following(index) { go(to: next, play: false) } else { stopAtEnd() }
            if sleeps { SleepTimer.shared.hasStopped() }
        case .stalled(let waiting):
            setWaiting(waiting)
            if waiting { checkStall() }
        case .connectionLost(let id):
            if let i = queue.firstIndex(where: { $0.id == id }) { index = i }
            if let index, let next = following(index), LibraryStore.shared.isOffline || AudioCache.has(audioItem(queue[next])?.cacheName ?? "") {
                LibraryStore.shared.notice = say("No connection. Going on with what’s downloaded.")
                go(to: next)
                Task { await LibraryStore.shared.reconnect() }
                return
            }
            isPlaying = false
            lostAt = Date()
            setWaiting(false)
            // For a while the engine runs on in silence: that keeps the app awake, and a tunnel ends at some point.
            letGo = Task { try? await Task.sleep(for: .seconds(5 * 60)); if !Task.isCancelled, !isPlaying { audio.pause() } }
            LibraryStore.shared.notice = say("The connection to your server was lost. It goes on from here when it’s back.")
            stateChanged()
            report("paused")
            Task { await LibraryStore.shared.reconnect(); connectionReturned() }
        case .unplayable(let id): skip(id) { say("“\($0)” can’t be played. The file seems to be broken.") }
        case .refused(let id): skip(id) { say("Your server can’t open the file of “\($0)”.") }
        case .silenced:
            guard isPlaying else { return }
            pause()
            #if os(watchOS)
            LibraryStore.shared.notice = say("Choose headphones or a speaker to listen.")
            #else
            LibraryStore.shared.notice = say("Something else is using the sound right now. Try again in a moment.")
            #endif
        }
    }

    /// Looks again every few seconds for as long as it waits.
    private func checkStall() {
        stallCheck?.cancel()
        stallCheck = Task {
            for round in 0..<60 {
                try? await Task.sleep(for: .seconds(round == 0 ? 2 : 4))
                guard !Task.isCancelled, isPlaying, isWaiting else { return }
                eased()
                if round == 0 || round == 3 || round % 8 == 7 {
                    // Perhaps the server is somewhere else by now.
                    await LibraryStore.shared.reconnect()
                    if LibraryStore.shared.isOffline { skipToAvailable() } else { StreamSource.wakeAll() }
                }
            }
        }
    }

    private func skip(_ id: UUID, _ message: (String) -> String) {
        guard let i = queue.firstIndex(where: { $0.id == id }) else { stopAtEnd(); return }
        index = i
        LibraryStore.shared.notice = message(queue[i].track.title)
        failures += 1
        // Never race through a whole queue of broken files.
        if failures < 4, i + 1 < queue.count { go(to: i + 1) } else { stopAtEnd() }
    }

    /// Short waits (every song start) aren't worth a spinner.
    private func setWaiting(_ waiting: Bool) {
        waitingWork?.cancel(); waitingNotice?.cancel()
        guard waiting else { if isWaiting { isWaiting = false; updateNowPlaying() }; return }
        // The lock screen's clock stands still as long as nothing is heard.
        let work = DispatchWorkItem { [weak self] in self?.isWaiting = true; self?.updateNowPlaying() }
        waitingNotice = Task {
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled, isPlaying { LibraryStore.shared.notice = say("Still waiting for your server…") }
        }
        waitingWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    // MARK: Telling others

    private func stateChanged() {
        syncLyrics()
        updateNowPlaying()
        syncTimer?.invalidate(); syncTimer = nil
        reportTimer?.invalidate(); reportTimer = nil
        guard isPlaying else { return }
        SleepTimer.shared.playsAgain()
        syncTimer = .scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.syncLyrics() } }
        reportTimer = .scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.report("playing"); self?.savePlace() }
        }
    }

    private func syncLyrics() {
        LyricsSession.shared.update(track: track, duration: duration, position: position, isPlaying: isPlaying && !isWaiting)
    }

    private func report(_ state: String) {
        guard let client, let track else { return }
        if current?.source == .autoplay, !autoplayCounts {
            // The server only hears that the song before is over.
            if let at = reported?.at { reportEnd(at: at) }
            return
        }
        let at = position
        if let reported, reported.track.ratingKey != track.ratingKey { reportEnd(at: reported.at) }
        reported = (track, at)
        tell { await client.timeline(track, state: state, position: at) }
    }

    /// The song that was reported last is over, and this is how far it got. Servers count it as played or remember the place by that.
    private func reportEnd(at position: Double) {
        guard let client, let (track, _) = reported else { return }
        reported = nil
        tell { await client.timeline(track, state: "stopped", position: position) }
    }

    /// One after the other, or a song's end could arrive after the next one's beginning. Not worth keeping when nobody listens.
    private func tell(_ work: @escaping @Sendable () async -> Void) {
        guard !LibraryStore.shared.isOffline else { return }
        let before = telling
        telling = Task { await before?.value; await work() }
    }
    @ObservationIgnored private var telling: Task<Void, Never>?

    @ObservationIgnored private var reported: (track: Item, at: Double)?

    private var nowPlayingArtwork: (key: String, art: MPMediaItemArtwork)?

    private func updateNowPlaying() {
        WidgetNotes.shared.playerChanged()
        guard AppInfo.showsNowPlaying else { return }
        let center = MPNowPlayingInfoCenter.default()
        guard let track else { center.nowPlayingInfo = nil; center.playbackState = .stopped; return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artistName,
            MPMediaItemPropertyAlbumTitle: track.albumName,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying && !isWaiting ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        if let nowPlayingArtwork, nowPlayingArtwork.key == track.thumb { info[MPMediaItemPropertyArtwork] = nowPlayingArtwork.art }
        center.nowPlayingInfo = info
        updateLockButton()
        center.playbackState = isPlaying ? .playing : .paused
        if let thumb = track.thumb, nowPlayingArtwork?.key != thumb {
            Task {
                guard let image = await ImageLoader.shared.image(thumb, size: 600), self.track?.thumb == thumb else { return }
                nowPlayingArtwork = (thumb, Self.artwork(image))
                updateNowPlaying()
            }
        }
    }

    /// The system asks for the image on its own queue, so this can't be tied to the main actor.
    private nonisolated static func artwork(_ image: PlatformImage) -> MPMediaItemArtwork {
        nonisolated(unsafe) let image = image
        return MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    #if os(iOS)
    func favoriteFromLockScreen() {
        guard let track else { return }
        LibraryStore.shared.rate(track, stars: LibraryStore.shared.stars(track) >= 5 ? 0 : 5)
        updateLockButton()
    }
    #endif

    private func setUpRemoteCommands() {
        let c = MPRemoteCommandCenter.shared()
        func on(_ command: MPRemoteCommand, _ action: @escaping @MainActor (MPRemoteCommandEvent) -> Void) {
            command.addTarget { event in
                MainActor.assumeIsolated { action(event) }
                return .success
            }
        }
        on(c.playCommand) { [weak self] _ in self?.resume() }
        on(c.pauseCommand) { [weak self] _ in self?.pause() }
        on(c.togglePlayPauseCommand) { [weak self] _ in self?.toggle() }
        on(c.nextTrackCommand) { [weak self] _ in self?.next() }
        on(c.previousTrackCommand) { [weak self] _ in self?.previous() }
        // The system shows either these or previous and next, and previous and next matter more.
        c.skipBackwardCommand.isEnabled = false
        c.skipForwardCommand.isEnabled = false
        #if os(iOS)
        // Siri and cars say which one they want.
        on(c.changeShuffleModeCommand) { [weak self] event in
            guard let self, let event = event as? MPChangeShuffleModeCommandEvent, (event.shuffleType != .off) != shuffle else { return }
            toggleShuffle()
        }
        on(c.changeRepeatModeCommand) { [weak self] event in
            guard let self, let event = event as? MPChangeRepeatModeCommandEvent else { return }
            let wanted: Repeat = switch event.repeatType { case .one: .one; case .all: .all; default: .off }
            while repeatMode != wanted { cycleRepeat() }
        }
        updateLockButton()
        #endif
        on(c.changePlaybackPositionCommand) { [weak self] event in
            if let event = event as? MPChangePlaybackPositionCommandEvent { self?.seek(to: event.positionTime) }
        }
    }

    /// A call or another app stopped the music, not you.
    @ObservationIgnored private var interrupted = false
    #if !os(macOS)
    /// Calls and other apps pause the music; so does pulling out the headphones.
    private func watchAudioSession() {
        let center = NotificationCenter.default
        center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
            let options = AVAudioSession.InterruptionOptions(rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            MainActor.assumeIsolated {
                guard let self else { return }
                // It can begin twice, and the second time nothing plays any more.
                if type == .began { if self.isPlaying { self.pause(); self.interrupted = true } }
                else if self.interrupted { self.interrupted = false; if options.contains(.shouldResume) { self.resume() } }
            }
        }
        center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let played = self.isPlaying
                self.pause()
                self.audio.rebuild()
                if played { self.resume() }
            }
        }
        center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init)
            if reason == .oldDeviceUnavailable { MainActor.assumeIsolated { self?.pause() } }
            #if os(watchOS)
            if reason == .oldDeviceUnavailable { MainActor.assumeIsolated { self?.audio.forgetOutput() } }
            #endif
        }
    }
    #endif

    // MARK: Remembering the queue

    private struct Saved: Codable {
        var queue: [Entry]; var index: Int?; var position: Double; var order: [UUID]
        var shuffle: Bool; var repeatMode: Repeat; var context: String?; var server: String?
        var title: String?; var history: [Entry]?
        var past: [Entry]?; var played: Set<UUID>?; var session: Set<UUID>?; var radio: Item?
    }

    private static let file: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(AppInfo.folder, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("queue.json")
    }()

    func save() {
        guard !AppInfo.isDemo else { return }
        let saved = Saved(queue: queue, index: index, position: position, order: originalOrder, shuffle: shuffle, repeatMode: repeatMode,
                          context: contextID, server: "all", title: contextTitle, history: history, past: past, played: played, session: session, radio: radio)
        Self.writer.async { if let data = try? JSONEncoder().encode(saved) { try? data.write(to: Self.file, options: .atomic) } }
        savePlace()
    }

    /// Only how far the song has got, every few seconds. The queue itself can be large and hasn't changed.
    private struct Place: Codable { var id: UUID; var position: Double }
    private static let placeFile = file.deletingLastPathComponent().appendingPathComponent("place.json")
    private func savePlace() {
        guard !AppInfo.isDemo, let current else { return }
        let place = Place(id: current.id, position: position)
        Self.writer.async { if let data = try? JSONEncoder().encode(place) { try? data.write(to: Self.placeFile, options: .atomic) } }
    }
    private static let writer = DispatchQueue(label: "queue.save", qos: .utility)
    static func finishSaving() { writer.sync {} }

    private func restore() {
        guard !AppInfo.isDemo, let data = try? Data(contentsOf: Self.file), let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return }
        // Queues from older versions name their server separately.
        let tag = saved.server.flatMap { $0 == "all" ? nil : MergedClient.Part.tag($0) }
        func update(_ entry: Entry) -> Entry { tag.map { Entry(id: entry.id, track: MergedClient.tagged(entry.track, $0), from: entry.from) } ?? entry }
        queue = saved.queue.map(update)
        index = saved.index.flatMap { saved.queue.indices.contains($0) ? $0 : nil }
        resumeAt = saved.position
        if let data = try? Data(contentsOf: Self.placeFile), let place = try? JSONDecoder().decode(Place.self, from: data), let index, queue[index].id == place.id { resumeAt = place.position }
        originalOrder = saved.order
        shuffle = saved.shuffle
        repeatMode = saved.repeatMode
        contextID = saved.context.map { id in tag.map { MergedClient.add($0, to: id) } ?? id }
        contextTitle = saved.title
        radio = saved.radio
        history = (saved.history ?? []).map(update)
        past = (saved.past ?? []).map(update)
        played = saved.played ?? []
        session = saved.session ?? []
        duration = track?.seconds ?? 0
    }

    func serverReady() { stateChanged() }
}
