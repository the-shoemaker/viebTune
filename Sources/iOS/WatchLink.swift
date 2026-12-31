import SwiftUI
import WatchConnectivity

/// Hands the Apple Watch what it needs to play by itself: servers, sign-ins, pins, and what to download. The watch tells what it holds.
@MainActor @Observable
final class WatchLink: NSObject, WCSessionDelegate {
    static let shared = WatchLink()
    /// A watch belongs to this iPhone, and viebTune is on it.
    private(set) var isThere = false
    private(set) var holdings: WatchTalk.Holdings?
    /// Asked for here, until the watch says that it knows about it.
    private(set) var asked: [String: WatchTalk.Wish] = [:]

    @ObservationIgnored private var sent: (account: LibraryStore.Account?, pins: [Item], lyrics: Bool)?

    func start() {
        #if DEV
        // For the watch's own checks, as only one simulator runs at a time: the message as a file.
        if let folder = AppInfo.env["VIEBTUNE_WATCH"] { pretend(folder); return }
        #endif
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    // MARK: To the watch

    /// Now, and again whenever a server, library or pin changes.
    func tell() {
        let (account, pins) = withObservationTracking { (LibraryStore.shared.account, SidebarLayout.shared.pinned) } onChange: {
            // Several things change at once when somebody signs in.
            Task { @MainActor [weak self] in try? await Task.sleep(for: .seconds(1)); self?.tell() }
        }
        let lyrics = LyricsProvider.isOn
        guard isThere, sent == nil || sent?.account != account || sent?.pins != pins || sent?.lyrics != lyrics else { return }
        var message: [String: Any] = [WatchTalk.lyrics: lyrics]
        if let account, let data = WatchTalk.pack(account) { message[WatchTalk.account] = data }
        if let data = WatchTalk.pack(Array(pins.prefix(40)).map(Self.slim)) { message[WatchTalk.pins] = data }
        // Told apart from the last one even if nothing else is new, or the system keeps it to itself.
        message["at"] = Date().timeIntervalSince1970
        do { try WCSession.default.updateApplicationContext(message); sent = (account, pins, lyrics) } catch { NSLog("Apple Watch: \(error)") }
    }
    /// Without what only takes up room.
    private static func slim(_ item: Item) -> Item { var item = item; item.summary = nil; return item }

    func isHeld(_ item: Item) -> Bool {
        if let wish = asked[item.ratingKey] { return wish.wanted }
        return holdings?.all.contains { $0.item.kind == item.kind && Autoplay.same($0.id, item.ratingKey) } ?? false
    }
    /// Arrives even if the watch is out of reach right now.
    func download(_ item: Item, _ wanted: Bool) {
        let wish = WatchTalk.Wish(item: Self.slim(item), wanted: wanted)
        asked[item.ratingKey] = wish
        if WCSession.default.activationState == .activated, let data = WatchTalk.pack(wish) { WCSession.default.transferUserInfo([WatchTalk.wish: data]) }
        LibraryStore.shared.notice = wanted ? say("Your Apple Watch downloads “\(item.title)”.") : say("“\(item.title)” is removed from your Apple Watch.")
    }

    // MARK: From the watch

    private func take(_ data: Data?) {
        guard let new = WatchTalk.unpack(WatchTalk.Holdings.self, data) else { return }
        withAnimation(.smooth(duration: 0.3)) { holdings = new }
        for (id, wish) in asked where new.all.contains(where: { Autoplay.same($0.id, id) }) == wish.wanted { asked[id] = nil }
    }
    private func look() {
        let session = WCSession.default
        isThere = session.isPaired && session.isWatchAppInstalled
        tell()
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        let data = session.receivedApplicationContext[WatchTalk.held] as? Data
        Task { @MainActor in take(data); look() }
    }
    nonisolated func sessionWatchStateDidChange(_ session: WCSession) { Task { @MainActor in sent = nil; look() } }
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    /// Another watch is worn now.
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate(); Task { @MainActor in sent = nil; holdings = nil } }
    nonisolated func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        let data = context[WatchTalk.held] as? Data
        Task { @MainActor in take(data) }
    }

    #if DEV
    private func pretend(_ folder: String) {
        isThere = true
        Task {
            for _ in 0..<60 { if LibraryStore.shared.albums != nil { break }; try? await Task.sleep(for: .milliseconds(500)) }
            let albums = LibraryStore.shared.albums ?? []
            if let data = WatchTalk.pack(LibraryStore.shared.account) { try? data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("account")) }
            let sizes: [Int64] = [312_000_000, 98_000_000, 45_000_000]
            holdings = .init(all: albums.prefix(3).enumerated().map { i, album in .init(item: album, songs: album.count ?? 9, size: sizes[i], done: i == 1 ? 0.4 : 1, failed: false) }, used: 455_000_000, free: 18_300_000_000, obstacle: nil)
        }
    }
    #endif
}

/// "Download to Apple Watch", for whoever has one with viebTune on it.
struct WatchMenuItem: View {
    let item: Item
    private var link: WatchLink { .shared }
    var body: some View {
        if link.isThere {
            if link.isHeld(item) { Button("Remove from Apple Watch", systemImage: "applewatch.slash") { Haptics.tap(); link.download(item, false) } }
            else { Button("Download to Apple Watch", systemImage: "applewatch") { Haptics.tap(); link.download(item, true) } }
        }
    }
}

/// Settings: what's on the watch, how much room that takes, and a way to get rid of it from here.
struct WatchPage: View {
    private var link: WatchLink { .shared }
    private func text(_ bytes: Int64) -> String { bytes.formatted(.byteCount(style: .file)) }

    var body: some View {
        PartPage("Apple Watch") {
            if let now = link.holdings {
                PartCard(nil, note: say("The watch downloads and plays by itself, also without your iPhone. It’s quickest on the charger and on Wi-Fi, with viebTune open on the watch.")) {
                    LabeledContent("Downloads") { Text(text(now.used)) }.spot("Apple Watch")
                    LabeledContent("Free") { Text(text(now.free)) }
                    if let obstacle = now.obstacle { LabeledContent("Right Now") { Text(obstacle) } }
                }
                let waiting = link.asked.values.filter { wish in wish.wanted && !now.all.contains { Autoplay.same($0.id, wish.item.ratingKey) } }.sorted { $0.item.title < $1.item.title }
                if now.all.isEmpty, waiting.isEmpty { explanation }
                else {
                    PartCard("On the Watch") {
                        ForEach(waiting, id: \.item.id) { row($0.item, say("Waiting for the watch"), done: 0) }
                        ForEach(now.all.sorted { $0.size > $1.size }) { one in
                            row(one.item, one.failed ? say("Couldn’t be downloaded") : one.done < 1 ? say("\(Int(one.done * 100)) % downloaded") : "\(text(one.size)) • \(songs(one.songs))", done: one.done)
                        }
                    }
                }
            } else { explanation }
        }
    }

    private var explanation: some View {
        PartCard(nil, note: say("Open viebTune on your watch once, and it signs in by itself. Then “Download to Apple Watch” is in the menu of every album, playlist, artist and song.")) {
            LabeledContent("Downloads") { Text("None") }.spot("Apple Watch")
        }
    }

    private func row(_ item: Item, _ detail: String, done: Double) -> some View {
        HStack(spacing: 12) {
            Artwork(path: item.thumb, pixels: 120, shape: item.kind == .artist ? .circle : .rounded(6)).frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).fontWeight(.medium).lineLimit(1)
                Text(detail).font(.scaled(size: rowFont - 1.5)).foregroundStyle(.secondary).lineLimit(1).monospacedDigit()
            }
            Spacer(minLength: 0)
            if done > 0, done < 1 { ProgressRing(value: done).frame(width: 18, height: 18) }
            AskButton(question: Question(title: say("Remove “\(item.title)” from your Apple Watch?"), message: say("The music stays on your server."), verb: say("Remove")) { WatchLink.shared.download(item, false) }) {
                Image(systemName: "trash").foregroundStyle(.red).frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .accessibilityLabel("Remove")
        }
        .font(.scaled(size: rowFont))
    }
}
