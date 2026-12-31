import SwiftUI
import WatchConnectivity

/// The iPhone hands over its servers, sign-ins and pins, and what to download. The watch tells it what it holds. Neither needs the other for playing.
@MainActor @Observable
final class PhoneLink: NSObject, WCSessionDelegate {
    static let shared = PhoneLink()
    /// The iPhone's sign-in, as it was sent last.
    private(set) var offered: LibraryStore.Account?
    private(set) var pins: [Item] = UserDefaults.standard.data(forKey: "pins").flatMap { WatchTalk.unpack([Item].self, $0) } ?? []
    /// Signed out here on purpose: then the iPhone's sign-in doesn't come back by itself.
    var isIgnored = UserDefaults.standard.bool(forKey: "ignoresPhone") { didSet { UserDefaults.standard.set(isIgnored, forKey: "ignoresPhone") } }
    /// Something the iPhone asked for is still being looked up.
    private(set) var isBusy = false

    @ObservationIgnored private var told: WatchTalk.Holdings?
    @ObservationIgnored private var telling: Task<Void, Never>?

    func start() {
        #if DEV
        // The iPhone's message from a file, as only one simulator runs at a time.
        if let file = AppInfo.env["VIEBTUNE_PHONE"], let data = FileManager.default.contents(atPath: file) { Task { take(account: data, pins: nil, lyrics: nil) } }
        if AppInfo.isDemo { return }
        #endif
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// Uses what the iPhone sent, unless this watch has a sign-in of its own.
    func settle() { if let offered, !isIgnored { Task { await LibraryStore.shared.adopt(offered) } } }

    private func take(account: Data?, pins data: Data?, lyrics: Bool?) {
        // An iPhone that has signed out doesn't take the music away from the watch.
        if let new = WatchTalk.unpack(LibraryStore.Account.self, account) { offered = new; settle() }
        if let data, let new = WatchTalk.unpack([Item].self, data), new != pins { pins = new; UserDefaults.standard.set(data, forKey: "pins") }
        // Looking lyrics up online: as on the iPhone, until you choose something else here.
        let defaults = UserDefaults.standard
        if let lyrics, defaults.object(forKey: "phoneLyrics") as? Bool != lyrics {
            defaults.set(lyrics, forKey: "phoneLyrics"); defaults.set(lyrics, forKey: LyricsProvider.setting)
            LyricsSession.shared.settingChanged()
        }
    }

    private func take(_ wish: WatchTalk.Wish) {
        isBusy = true
        Task {
            defer { isBusy = false }
            LibraryStore.shared.start()
            // Just woken: the library may take a moment.
            for _ in 0..<40 where LibraryStore.shared.client == nil { try? await Task.sleep(for: .milliseconds(500)) }
            if wish.wanted { Downloads.shared.add(wish.item); while !Downloads.shared.preparing.isEmpty { try? await Task.sleep(for: .milliseconds(200)) } } else { Downloads.shared.remove(wish.item) }
            tell()
        }
    }

    // MARK: Telling the iPhone

    /// Whenever something about the downloads changes, but not with every percent.
    private func tell() {
        guard telling == nil, WCSession.default.activationState == .activated else { return }
        telling = Task {
            let now = withObservationTracking { holdings } onChange: { Task { @MainActor [weak self] in try? await Task.sleep(for: .seconds(4)); self?.telling = nil; self?.tell() } }
            guard now != told, let data = WatchTalk.pack(now) else { return }
            if (try? WCSession.default.updateApplicationContext([WatchTalk.held: data])) != nil { told = now }
        }
    }
    private var holdings: WatchTalk.Holdings {
        let downloads = Downloads.shared
        let all = downloads.packs.map { pack in
            var item = pack.item; item.summary = nil
            let state = downloads.state(of: item)
            let done: Double = switch state { case .loading(let value): (value * 50).rounded() / 50; case .done: 1; default: 0 }
            return WatchTalk.Holdings.One(item: item, songs: pack.songs.count, size: downloads.size(of: item), done: done, failed: state == .failed)
        }
        return .init(all: all, used: downloads.totalSize, free: Storage.free / 10_000_000 * 10_000_000, obstacle: downloads.obstacle)
    }

    // MARK: Listening to the iPhone

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        let context = session.receivedApplicationContext, account = context[WatchTalk.account] as? Data, pins = context[WatchTalk.pins] as? Data, lyrics = context[WatchTalk.lyrics] as? Bool
        Task { @MainActor in take(account: account, pins: pins, lyrics: lyrics); tell() }
    }
    nonisolated func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        let account = context[WatchTalk.account] as? Data, pins = context[WatchTalk.pins] as? Data, lyrics = context[WatchTalk.lyrics] as? Bool
        Task { @MainActor in take(account: account, pins: pins, lyrics: lyrics) }
    }
    nonisolated func session(_ session: WCSession, didReceiveUserInfo info: [String: Any] = [:]) {
        guard let wish = WatchTalk.unpack(WatchTalk.Wish.self, info[WatchTalk.wish]) else { return }
        Task { @MainActor in take(wish) }
    }
}
