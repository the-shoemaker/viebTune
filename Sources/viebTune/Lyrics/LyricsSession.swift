#if os(macOS)
import AppKit
#else
import UIKit
#endif
import Combine
import SwiftUI
import UniformTypeIdentifiers

// The lyrics engine and views in this folder come from Elyxar (same author, MIT).
// `LyricsSession` is the glue: Elyxar follows the system's Now Playing, here the player itself says where it is.

enum SyncMode: String, CaseIterable, Identifiable {
    case word, line, off
    var id: String { rawValue }
    var title: String {
        switch self {
        case .word: say("By Word")
        case .line: say("By Line")
        case .off: say("Not Synced")
        }
    }
    /// Beside each other there's little room.
    var short: String {
        switch self {
        case .word: say("Words")
        case .line: say("Lines")
        case .off: say("Off")
        }
    }
}

enum DisplayMode: String, CaseIterable, Identifiable {
    case scroll, karaoke
    var id: String { rawValue }
    var title: String { self == .scroll ? say("Scroll") : say("Karaoke") }
}

enum LyricsAlignment: String, CaseIterable, Identifiable {
    case leading, center
    var id: String { rawValue }
    var title: String { self == .leading ? say("Left") : say("Centered") }
}

@MainActor
final class LyricsSettings: ObservableObject {
    static let shared = LyricsSettings()
    private let defaults = UserDefaults.standard
    /// Everything glides to another size or side.
    static let motion = Animation.smooth(duration: 0.5)
    /// Left or centered: quick off the mark and settling with a small give, so the words snap across rather than drift.
    static let swing = Animation.spring(response: 0.32, dampingFraction: 0.74)

    @Published var syncMode: SyncMode { didSet { defaults.set(syncMode.rawValue, forKey: "lyricsSync") } }
    @Published var displayMode: DisplayMode { didSet { defaults.set(displayMode.rawValue, forKey: "lyricsDisplay") } }
    @Published var alignment: LyricsAlignment { didSet { defaults.set(alignment.rawValue, forKey: "lyricsAlignment") } }
    /// 1 = normal.
    @Published var scale: Double { didSet { defaults.set(scale, forKey: "lyricsScale") } }

    private init() {
        syncMode = SyncMode(rawValue: defaults.string(forKey: "lyricsSync") ?? "") ?? .word
        displayMode = DisplayMode(rawValue: defaults.string(forKey: "lyricsDisplay") ?? "") ?? .scroll
        alignment = LyricsAlignment(rawValue: defaults.string(forKey: "lyricsAlignment") ?? "") ?? .leading
        scale = defaults.object(forKey: "lyricsScale") as? Double ?? 1
    }

    var syncOff: Bool { syncMode == .off }
}

@MainActor
final class LyricsWindowState: ObservableObject {
    static let shared = LyricsWindowState()
    @Published var isVisible = true
    @Published var isLiveResizing = false

    private init() {
        let center = NotificationCenter.default
        #if os(iOS)
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { LyricsWindowState.shared.isVisible = false } }
        center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { LyricsWindowState.shared.isVisible = true } }
        #elseif os(macOS)
        func on(_ name: Notification.Name, _ action: @escaping @MainActor (NSWindow) -> Void) {
            center.addObserver(forName: name, object: nil, queue: .main) { note in
                nonisolated(unsafe) let window = note.object as? NSWindow
                // Only the window with the lyrics. Once closed, the settings or a file dialog aren't visible either, and the light stood still.
                MainActor.assumeIsolated { if let window, window.identifier?.rawValue.hasPrefix("main") == true { action(window) } }
            }
        }
        on(NSWindow.didChangeOcclusionStateNotification) { self.isVisible = $0.occlusionState.contains(.visible) }
        on(NSWindow.willStartLiveResizeNotification) { _ in self.isLiveResizing = true }
        on(NSWindow.didEndLiveResizeNotification) { _ in self.isLiveResizing = false }
        #endif
    }
}

enum LyricsState: Equatable { case nothingPlaying, loading, found, notFound, off }

/// The current song's lyrics and where we are in them.
@MainActor
final class LyricsSession: ObservableObject {
    static let shared = LyricsSession()

    @Published private(set) var lyrics: Lyrics? { didSet { if lyrics != oldValue { rows = LyricsRow.build(lyrics) } } }
    @Published private(set) var rows: [LyricsRow] = []
    /// Index into `rows` of the row being sung (-1 before anything starts).
    @Published private(set) var activeRow = -1
    @Published private(set) var state = LyricsState.nothingPlaying
    @Published private(set) var isPlaying = false
    /// Seconds the lyrics are shifted (positive = later).
    @Published private(set) var offset: Double = 0
    /// False while you scroll freely; the view stops following playback.
    @Published var following = true
    @Published private(set) var lineStep: LineStep?
    @Published private(set) var hasLocalFile = false
    /// Identifies the song, so views can start fresh for each one.
    @Published private(set) var songKey = ""

    /// The song is over: its lyrics fade out as they were, at this time, before the next ones come.
    @Published private(set) var leavingAt: Double?

    private var activeIndex = -1
    private var track: TrackInfo?
    // Playback clock: a position and when it was taken.
    private var position: Double = 0
    private var sampledAt = Date()
    private var boundary: Timer?
    private var lookup: Task<Void, Never>?

    private init() {}

    // MARK: Following the player

    func lyricsTime(at date: Date = Date()) -> Double {
        if let leavingAt { return leavingAt }
        return (isPlaying ? position + date.timeIntervalSince(sampledAt) : position) - offset
    }

    func update(track item: Item?, duration: Double, position: Double, isPlaying: Bool) {
        let now = Date(), before = lyricsTime()
        // Small corrections would make the word sweep tremble, so only real differences count.
        let expected = self.isPlaying ? self.position + now.timeIntervalSince(sampledAt) : self.position
        let moved = abs(expected - position) > 0.04
        let changed = isPlaying != self.isPlaying
        if moved || changed { self.position = position; sampledAt = now }
        if changed { self.isPlaying = isPlaying }

        let new = item.map { TrackInfo(title: $0.title, artist: $0.artistName, album: $0.albumName, duration: $0.seconds > 0 ? $0.seconds : duration, bundle: nil) }
        if new != track {
            track = new
            leave(at: before)
        }
        if moved || changed { updateActiveRow() }
    }

    private func leave(at time: Double) {
        guard state == .found, lyrics != nil else { load(); return }
        lookup?.cancel()
        boundary?.invalidate(); boundary = nil
        leavingAt = time
        lookup = Task {
            try? await Task.sleep(for: .milliseconds(260))
            guard !Task.isCancelled else { return }
            load()
        }
    }

    private func load(bypassCache: Bool = false) {
        let waited = leavingAt != nil
        lookup?.cancel()
        leavingAt = nil
        following = true
        activeIndex = -1
        activeRow = -1
        lyrics = nil
        songKey = track?.storageKey ?? ""
        guard let track else { state = .nothingPlaying; hasLocalFile = false; offset = 0; return }
        offset = TrackMemory.shared.offset(for: track)
        hasLocalFile = TrackMemory.shared.hasLocalLyrics(for: track)
        if let local = TrackMemory.shared.localLyrics(for: track) { show(local); return }
        if AppInfo.isDemo, let path = AppInfo.env["VIEBTUNE_LYRICS"],
           let text = try? String(contentsOfFile: path, encoding: .utf8), text.contains("[ti:\(track.title)]"), let parsed = LyricsParser.parse(text, duration: nil) { show(parsed); return }
        state = .loading
        lookup = Task {
            // Skipping quickly through songs shouldn't search for each of them.
            if !waited { try? await Task.sleep(for: .milliseconds(250)) }
            // A miss can be a slow answer, so look again a few times while the song plays.
            for (attempt, wait) in [0.0, 5, 20, 60].enumerated() {
                if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
                guard !Task.isCancelled else { return }
                let found = await LyricsProvider.shared.lyrics(for: track, bypassCache: bypassCache || attempt > 0)
                guard !Task.isCancelled else { return }
                if let found { show(found); return }
                guard LyricsProvider.isOn else { state = .off; return }
                if state != .notFound { state = .notFound }
            }
        }
    }

    private func show(_ new: Lyrics) {
        // A file of your own is taken at its word.
        lyrics = new.source == .local && !AppInfo.isDemo ? new : SungTogether.untangled(new)
        state = .found
        updateActiveRow()
    }

    /// Looking them up online was switched on or off.
    func settingChanged() {
        if track != nil, lyrics == nil { load() }
        #if os(iOS)
        WatchLink.shared.tell()
        #endif
    }
    func turnOn() { UserDefaults.standard.set(true, forKey: LyricsProvider.setting); settingChanged() }

    func retry() {
        guard let track else { return }
        Task { await LyricsProvider.shared.forget(track); load(bypassCache: true) }
    }

    // MARK: Active line (a timer fires only at line boundaries)

    var activeRowIsGap: Bool {
        guard rows.indices.contains(activeRow) else { return activeRow < 0 && rows.first.map { if case .gap = $0 { true } else { false } } == true }
        if case .gap = rows[activeRow] { return true }
        return false
    }

    private func updateActiveRow() {
        boundary?.invalidate()
        boundary = nil
        guard leavingAt == nil, let lyrics, lyrics.isSynced else { return }
        let time = lyricsTime()
        activeIndex = lyrics.activeIndex(at: time)
        let row = LyricsRow.activeRow(in: rows, at: time)
        if row != activeRow { activeRow = row }
        guard isPlaying, activeRow + 1 < rows.count else { return }
        let timer = Timer(timeInterval: max(0.01, rows[activeRow + 1].start - time), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateActiveRow() }
        }
        timer.tolerance = 0.005
        RunLoop.main.add(timer, forMode: .common)
        boundary = timer
    }

    // MARK: Controls

    func seek(toLine index: Int) {
        guard let lyrics, lyrics.lines.indices.contains(index) else { return }
        following = true
        Haptics.tick()
        Player.shared.seek(to: lyrics.lines[index].start + offset + 0.01)
    }

    struct LineStep: Equatable { let serial: Int; let delta: Int }

    /// Previous / next line: synced lyrics jump the song there, a plain list just moves.
    func stepLine(_ delta: Int) {
        guard let lyrics, !lyrics.instrumental else { return }
        guard lyrics.isSynced, !LyricsSettings.shared.syncOff else {
            lineStep = LineStep(serial: (lineStep?.serial ?? 0) + 1, delta: delta)
            return
        }
        let target = activeIndex < 0 ? 0 : (activeRowIsGap && delta < 0 ? activeIndex : activeIndex + delta)
        seek(toLine: min(max(target, 0), lyrics.lines.count - 1))
    }

    func resync() { following = true; updateActiveRow() }

    /// Remembered for this song.
    func setOffset(_ value: Double) {
        guard let track else { return }
        offset = (value * 100).rounded() / 100
        TrackMemory.shared.setOffset(offset, for: track)
        updateActiveRow()
    }

    // MARK: Your own files

    static let fileExtensions = ["lrc", "elrc", "ttml", "srt", "yaml", "yml", "txt"]

    /// Shows the file picker on iOS.
    @Published var importing = false

    func importFile() {
        guard let track else { return }
        #if os(iOS)
        importing = true
        #elseif os(macOS)
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText, .xml, .text] + Self.fileExtensions.compactMap { UTType(filenameExtension: $0) }
        panel.allowsOtherFileTypes = true
        panel.message = say("Choose lyrics for “\(track.title)”")
        panel.prompt = say("Use Lyrics")
        if panel.runModal() == .OK, let url = panel.url { use(url) }
        #endif
    }

    func use(_ url: URL) {
        guard let track else { return }
        do {
            let imported = try TrackMemory.shared.importLyrics(from: url, for: track)
            lookup?.cancel()
            hasLocalFile = true
            following = true
            show(imported)
        } catch {
            LibraryStore.shared.notice = say("That file has no lyrics in a known format (LRC, TTML, SRT or text).")
        }
    }

    #if os(macOS)
    func exportFile() {
        guard let lyrics, !lyrics.isEmpty else { return }
        let file = LyricsExporter.fileContents(lyrics, track: track)
        let panel = NSSavePanel()
        let name = [track?.artist, track?.title].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " - ")
        panel.nameFieldStringValue = name.replacingOccurrences(of: "/", with: "-") + "." + file.fileExtension
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try file.text.write(to: url, atomically: true, encoding: .utf8) }
        catch { LibraryStore.shared.notice = say("The lyrics couldn’t be saved there.") }
    }
    #endif

    func removeLocalFile() {
        guard let track else { return }
        TrackMemory.shared.removeLocalLyrics(for: track)
        load()
    }
}
