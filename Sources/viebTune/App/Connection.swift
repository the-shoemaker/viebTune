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
}

/// How much of the original is worth its data. Servers convert to MP3.
enum Quality: String, CaseIterable, Identifiable, Codable {
    /// As good as the connection allows right now.
    case automatic, original, high, medium, low
    var id: String { rawValue }
    var kbps: Int? { switch self { case .automatic, .original: nil; case .high: 320; case .medium: 192; case .low: 128 } }
    var title: String {
        switch self {
        case .automatic: "Automatic"
        case .original: "Original"
        case .high: "High (320 kbps)"
        case .medium: "Medium (192 kbps)"
        case .low: "Low (128 kbps)"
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
    static var free: Int64 {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        return (try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage) ?? .max
    }
}
