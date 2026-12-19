import Foundation
import Observation

/// Downloads the songs that come up next, one at a time and only while nothing playing needs the connection.
/// The very next song is the audio player's own business (it has to be there for gapless playback).
@MainActor @Observable
final class Preloader {
    static let shared = Preloader()

    /// Cache names of upcoming songs that are already here.
    private(set) var ready: Set<String> = []

    private var wanted: [AudioItem] = []
    private var skipped: Set<String> = []
    private var timer: Timer?
    private var connectionIsIdle: () -> Bool = { false }
    private let running = Running()
    private var expensive: Bool { Connection.shared.isMobile }

    /// How many upcoming songs to keep ready (1 = just the next one).
    static var count: Int { UserDefaults.standard.object(forKey: "preloadCount") as? Int ?? 3 }
    /// Songs that karaoke wants to prepare have to be here first.
    private var reach: Int { max(Self.count, Karaoke.shared.isOn || Karaoke.always ? Karaoke.ahead : 0, 1) }
    static var onMobileData: Bool { UserDefaults.standard.bool(forKey: "preloadMobile") }

    /// The download in progress. The audio player takes it over when its song starts early, from its own thread.
    private final class Running: @unchecked Sendable {
        private let lock = NSLock()
        private var name: String?
        private var source: StreamSource?

        var current: (name: String, source: StreamSource)? { lock.withLock { name.flatMap { n in source.map { (n, $0) } } } }
        func set(_ name: String?, _ source: StreamSource?) { lock.withLock { self.name = name; self.source = source } }
        /// Nil takes whatever is there. Whoever takes it owns it: nobody else can cancel it any more.
        func take(_ wanted: String? = nil) -> StreamSource? {
            lock.withLock {
                guard wanted == nil || name == wanted else { return nil }
                defer { name = nil; source = nil }
                return source
            }
        }
    }

    private init() {}

    nonisolated func take(_ name: String) -> StreamSource? { running.take(name) }

    /// `upcoming` in playing order. The download of `current` is left alone: the audio player is about to take it.
    func update(_ upcoming: [AudioItem], current playing: String? = nil, connectionIsIdle: @escaping () -> Bool) {
        self.connectionIsIdle = connectionIsIdle
        wanted = Array(upcoming.prefix(reach))
        if let current = running.current, current.name != playing, !wanted.contains(where: { $0.cacheName == current.name }) { drop() }
        pump()
        timer?.invalidate()
        timer = wanted.isEmpty ? nil : .scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
            MainActor.assumeIsolated { Preloader.shared.pump() }
        }
    }

    private func drop() {
        running.take()?.cancel()
    }

    private func pump() {
        let here = Set(wanted.compactMap(\.cacheName).filter(AudioCache.has))
        if here != ready { ready = here }
        if let current = running.current {
            switch current.source.progress {
            case .loading: return
            case .complete: running.set(nil, nil)
            case .failed, .refused: skipped.insert(current.name); running.set(nil, nil)
            }
        }
        let missing = wanted.dropFirst().first { item in item.cacheName.map { !AudioCache.has($0) && !skipped.contains($0) } ?? false }
        guard let missing else {
            if wanted.allSatisfy({ $0.cacheName.map { here.contains($0) || skipped.contains($0) } ?? true }) { timer?.invalidate(); timer = nil }
            return
        }
        guard connectionIsIdle(), !expensive || Self.onMobileData else { return }
        running.set(missing.cacheName, StreamSource(url: missing.url, others: missing.others, headers: missing.headers, cacheName: missing.cacheName, converted: missing.converted, least: missing.least))
    }
}
