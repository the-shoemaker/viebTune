import Foundation
import Network
import Observation

/// What the device is connected to.
@MainActor @Observable
final class Connection {
    static let shared = Connection()
    private(set) var isOnline = true
    /// Mobile data, or a hotspot that uses it.
    private(set) var isMobile = false
    #if os(watchOS)
    // A real watch tells apps nothing about its connection: a path monitor says there is none, whatever is there. So it counts as online,
    // and whoever asks a server finds out.
    private init() {}
    private var looked = Date.distantPast

    /// Back in front: much may have changed while nobody looked, from the Wi-Fi at home to none at all.
    func look() {
        guard Date().timeIntervalSince(looked) > 20 else { return }
        looked = Date()
        Bandwidth.forget()
        Task {
            await LibraryStore.shared.reconnect()
            if !LibraryStore.shared.isOffline { StreamSource.wakeAll(); Player.shared.connectionReturned() }
            Downloads.shared.pump()
        }
    }
    #else
    private let monitor = NWPathMonitor()
    private var place: String?
    private var settling: Task<Void, Never>?

    private init() {
        monitor.pathUpdateHandler = { path in
            let online = path.status != .unsatisfied, mobile = path.isExpensive || path.isConstrained
            // Another Wi-Fi counts as a change too.
            let place = (path.availableInterfaces.first?.name ?? "") + path.gateways.map { "\($0)" }.sorted().joined()
            Task { @MainActor in Connection.shared.update(online, mobile, place) }
        }
        monitor.start(queue: .global(qos: .utility))
    }

    private func update(_ online: Bool, _ mobile: Bool, _ place: String) {
        let isFirst = self.place == nil, moved = self.place != place
        guard moved || online != isOnline || mobile != isMobile else { return }
        self.place = place
        if isOnline != online { isOnline = online }
        if isMobile != mobile { isMobile = mobile }
        LibraryStore.shared.offlineChanged()
        guard !isFirst else { return }
        Bandwidth.forget()
        // Networks take a moment to settle, and changes come in bursts.
        settling?.cancel()
        settling = Task {
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled, isOnline else { return }
            StreamSource.wakeAll()
            await LibraryStore.shared.reconnect()
            Player.shared.connectionReturned()
            Downloads.shared.pump()
        }
    }
    #endif
}

/// How much of the original is worth its data. Servers convert to MP3.
enum Quality: String, CaseIterable, Identifiable, Codable {
    /// As good as the connection allows right now.
    case automatic, original, high, medium, low
    var id: String { rawValue }
    var kbps: Int? { switch self { case .automatic, .original: nil; case .high: 320; case .medium: 192; case .low: 128 } }
    var title: String {
        switch self {
        case .automatic: say("Automatic")
        case .original: say("Original")
        case .high: say("High (320 kbps)")
        case .medium: say("Medium (192 kbps)")
        case .low: say("Low (128 kbps)")
        }
    }

    static let forDownloads: [Quality] = [.original, .high, .medium, .low]

    static func setting(_ key: String, _ standard: Quality) -> Quality { UserDefaults.standard.string(forKey: key).flatMap(Quality.init) ?? standard }
    static var download: Quality { setting("downloadQuality", .original) }
    @MainActor static var stream: Quality { setting(Connection.shared.isMobile ? "streamQualityMobile" : "streamQuality", .automatic) }

    /// Nil when the file is small enough already: converting it would only cost quality.
    func target(for track: Item, mobile: Bool = false) -> Int? {
        guard self != .original, let part = track.part else { return nil }
        let own = part.bitrate ?? part.size.flatMap { track.seconds > 1 ? Int(Double($0) * 8 / 1000 / track.seconds) : nil } ?? 1000
        var kbps = kbps ?? 320
        if self == .automatic {
            // Some room, so the next songs arrive in time too. Unknown mobile connections start out modest.
            guard let speed = Bandwidth.kbps ?? (mobile ? 1600 : nil), Double(own) * 1.6 > speed else { return nil }
            kbps = [320, 192].first { Double($0) * 1.6 <= speed } ?? 128
        }
        return Double(own) > Double(kbps) * 1.15 ? kbps : nil
    }
}

/// Folders for things that should survive, unlike the system's cache folder, which iOS empties when it likes.
enum Storage {
    static func folder(_ name: String, movingFrom old: URL? = nil) -> URL {
        let files = FileManager.default
        var dir = files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(AppInfo.folder, isDirectory: true).appendingPathComponent(name, isDirectory: true)
        if !files.fileExists(atPath: dir.path) {
            try? files.createDirectory(at: dir.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let old, files.fileExists(atPath: old.path) { try? files.moveItem(at: old, to: dir) }
            try? files.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        // Everything in here can be loaded again, so backups needn't carry it.
        var values = URLResourceValues(); values.isExcludedFromBackup = true
        try? dir.setResourceValues(values)
        return dir
    }
    /// Reads what was written down earlier. A file nobody can make sense of is put aside instead of being written over.
    static func read<T: Decodable>(_ type: T.Type, _ file: URL) -> T? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        if let kept = try? JSONDecoder().decode(type, from: data) { return kept }
        let aside = file.appendingPathExtension("unreadable")
        try? FileManager.default.removeItem(at: aside)
        try? FileManager.default.moveItem(at: file, to: aside)
        return nil
    }

    /// Lets go of what hasn't been used for longest once a folder has grown past its limit.
    static func prune(_ folder: URL, limit: Int, keeping kept: Set<String> = []) {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .contentModificationDateKey]
        let all = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))) ?? []).compactMap { file in
            (try? file.resourceValues(forKeys: keys)).map { (file: file, size: $0.totalFileAllocatedSize ?? 0, date: $0.contentModificationDate ?? .distantPast) }
        }
        var total = all.reduce(0) { $0 + $1.size }
        guard total > limit else { return }
        for one in all.sorted(by: { $0.date < $1.date }) where total > limit / 5 * 4 && !kept.contains(one.file.lastPathComponent) {
            try? FileManager.default.removeItem(at: one.file)
            total -= one.size
        }
    }

    /// Once after starting, when nothing else is waiting.
    static func tidyLater() {
        Task.detached(priority: .background) {
            try? await Task.sleep(for: .seconds(8))
            PictureFiles.tidy()
            #if os(watchOS)
            let answers = 60 << 20, lyrics = 20 << 20
            #else
            let answers = 300 << 20, lyrics = 100 << 20
            #endif
            prune(AnswerCache.directory, limit: answers, keeping: ["library.snapshot"])
            prune(folder("Found Lyrics"), limit: lyrics)
        }
    }
    static var free: Int64 {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        #if os(watchOS)
        return ((try? FileManager.default.attributesOfFileSystem(forPath: home.path))?[.systemFreeSize] as? NSNumber)?.int64Value ?? .max
        #else
        return (try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage) ?? .max
        #endif
    }
}
