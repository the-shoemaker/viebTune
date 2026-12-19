import Foundation
import Observation

/// Every song you've heard here, with the time. Kept on this device.
@MainActor @Observable
final class PlayHistory {
    static let shared = PlayHistory()

    struct Play: Codable, Identifiable, Equatable, Sendable {
        var id = UUID()
        var track: Item
        var date: Date
        var server: String?
    }

    /// Newest first.
    private(set) var plays: [Play] = []
    /// Times that were cleared. Only hidden: nothing is lost here, and the server keeps its own count anyway.
    private(set) var cleared: [DateInterval] = [] { didSet { if !AppInfo.isDemo { UserDefaults.standard.set(try? JSONEncoder().encode(cleared), forKey: "historyCleared") } } }
    /// Days after which plays disappear from view by themselves. 0: never.
    var keepsDays = UserDefaults.standard.integer(forKey: "historyKeepsDays") { didSet { if !AppInfo.isDemo { UserDefaults.standard.set(keepsDays, forKey: "historyKeepsDays") } } }

    /// Also what the server knows from your other apps and devices.
    var everywhere = UserDefaults.standard.object(forKey: "historyEverywhere") as? Bool ?? true { didSet { UserDefaults.standard.set(everywhere, forKey: "historyEverywhere") } }

    private static let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(AppInfo.folder)
    private static let file = folder.appendingPathComponent("history.json")
    /// What no longer fits on the page, one play per line.
    private static let archive = folder.appendingPathComponent("history-archive.jsonl")
    private static let writer = DispatchQueue(label: "history.save", qos: .utility)
    private static let limit = 3000

    private init() {
        if let data = try? Data(contentsOf: Self.file), let kept = try? JSONDecoder().decode([Play].self, from: data) { plays = kept }
        if let data = UserDefaults.standard.data(forKey: "historyCleared"), !AppInfo.isDemo { cleared = (try? JSONDecoder().decode([DateInterval].self, from: data)) ?? [] }
        // Older entries name their server separately.
        for i in plays.indices { if let server = plays[i].server { plays[i].track = MergedClient.tagged(plays[i].track, MergedClient.Part.tag(server)); plays[i].server = nil } }
    }

    func add(_ track: Item) {
        // Pausing and resuming, or a song on repeat ending, isn't a new entry within its own length.
        if let last = plays.first, last.track.ratingKey == track.ratingKey, Date().timeIntervalSince(last.date) < max(20, track.seconds * 0.5) { return }
        plays.insert(Play(track: track, date: Date()), at: 0)
        let old = Array(plays.dropFirst(Self.limit))
        if !old.isEmpty { plays.removeLast(old.count) }
        let all = plays
        Self.writer.async {
            if !old.isEmpty { Self.keep(old) }
            if let data = try? JSONEncoder().encode(all) { try? data.write(to: Self.file, options: .atomic) }
        }
    }

    private nonisolated static func keep(_ old: [Play]) {
        let lines = old.reversed().compactMap { try? JSONEncoder().encode($0) }.reduce(into: Data()) { $0 += $1; $0.append(10) }
        guard let out = try? FileHandle(forWritingTo: archive) else { try? lines.write(to: archive); return }
        defer { try? out.close() }
        _ = try? out.seekToEnd()
        try? out.write(contentsOf: lines)
    }

    // MARK: Clearing

    enum Clearing: String, CaseIterable, Identifiable {
        case hour, today, day, month, quarter, half, all
        var id: String { rawValue }
        var title: String {
            switch self {
            case .hour: "Last Hour"
            case .today: "Today"
            case .day: "Last 24 Hours"
            case .month: "Older Than a Month"
            case .quarter: "Older Than 3 Months"
            case .half: "Older Than 6 Months"
            case .all: "Everything"
            }
        }
        static let recent: [Clearing] = [.hour, .today, .day], older: [Clearing] = [.month, .quarter, .half]

        @MainActor var span: DateInterval {
            let now = Date(), calendar = Calendar.current
            func months(_ n: Int) -> DateInterval { DateInterval(start: .distantPast, end: calendar.date(byAdding: .month, value: -n, to: now) ?? now) }
            switch self {
            case .hour: return DateInterval(start: now.addingTimeInterval(-3600), end: now)
            case .today: return DateInterval(start: calendar.startOfDay(for: now), end: now)
            case .day: return DateInterval(start: now.addingTimeInterval(-86400), end: now)
            case .month: return months(1)
            case .quarter: return months(3)
            case .half: return months(6)
            case .all: return DateInterval(start: .distantPast, end: now)
            }
        }
    }

    func clear(_ what: Clearing) {
        let new = what.span
        // One that covers others replaces them.
        cleared = cleared.filter { !(new.start <= $0.start && new.end >= $0.end) } + [new]
    }
    func bringBack() { cleared = [] }

    /// What's on the page, together with what the server remembers from other devices: one last play per song.
    func shown(with played: [Item]) -> [Play] {
        let times = Dictionary(grouping: plays, by: \.track.ratingKey).mapValues { $0.map(\.date) }
        let others = played.compactMap { track -> Play? in
            guard let at = track.lastViewedAt.map({ Date(timeIntervalSince1970: Double($0)) }) else { return nil }
            if times[track.ratingKey]?.contains(where: { abs($0.timeIntervalSince(at)) < max(track.seconds, 60) * 2 }) == true { return nil }
            return Play(track: track, date: at)
        }
        let oldest = keepsDays > 0 ? Date().addingTimeInterval(-Double(keepsDays) * 86400) : .distantPast
        return (plays + others).filter { play in play.date >= oldest && !cleared.contains { $0.contains(play.date) } }.sorted { $0.date > $1.date }
    }
}
