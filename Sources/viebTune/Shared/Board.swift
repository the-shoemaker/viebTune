import CryptoKit
import SwiftUI

/// What the widgets show. They know no server: the app writes everything down for them, in a folder both can reach.
enum Board {
    static let folder: URL? = {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "AppGroup") as? String, !group.isEmpty else { return nil }
        guard let home = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else { return nil }
        let folder = home.appendingPathComponent("Board", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder.appendingPathComponent("Covers"), withIntermediateDirectories: true)
        return folder
    }()

    /// The shelves a widget can show.
    enum Shelf: String, Codable, CaseIterable, Sendable { case pinned, played, added, plays, favorites, playlists, random }

    static var now: NowNote? { read("now") }
    static var shelves: [String: [MusicThing]] { read("shelves") ?? [:] }
    /// Everything that can be looked for when a widget is set up.
    static var everything: [MusicThing] { read("everything") ?? [] }

    private static func file(_ name: String) -> URL? { folder?.appendingPathComponent(name + ".json") }
    private static func read<Value: Decodable>(_ name: String) -> Value? { file(name).flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(Value.self, from: $0) } }
    /// False if that's what is there already.
    @discardableResult static func write(_ value: some Encodable, _ name: String) -> Bool {
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        guard let file = file(name), let data = try? encoder.encode(value), (try? Data(contentsOf: file)) != data else { return false }
        return (try? data.write(to: file, options: [.atomic, .noFileProtection])) != nil
    }
    static func remove(_ name: String) { file(name).map { try? FileManager.default.removeItem(at: $0) } }

    // MARK: Covers

    static func coverFile(_ thumb: String, big: Bool = false) -> URL? {
        folder?.appendingPathComponent("Covers/" + SHA256.hash(data: Data(thumb.utf8)).prefix(10).map { String(format: "%02x", $0) }.joined() + (big ? "-big.jpg" : ".jpg"))
    }
    static func cover(_ thumb: String?, big: Bool = false) -> URL? {
        guard let thumb else { return nil }
        for file in [coverFile(thumb, big: big), coverFile(thumb, big: !big)] { if let file, FileManager.default.fileExists(atPath: file.path) { return file } }
        return nil
    }

    /// Covers a widget would have liked to show. The app gets them when it's opened.
    static var missing: [String] { read("missing") ?? [] }
    static func misses(_ thumbs: [String]) { let new = thumbs.filter { cover($0) == nil }; if !new.isEmpty { write(Array(Set(new + missing)).sorted().suffix(60), "missing") } }
}

struct NowNote: Codable, Hashable, Sendable {
    var song: MusicThing
    var album = ""
    var isPlaying = false
    /// When the song would have begun if it had never stopped. Counts while it plays.
    var began = Date.distantPast
    /// Where it stands. Counts while it doesn't.
    var position = 0.0
    var duration = 0.0
    var isFavorite = false
    var isShuffled = false
    /// off, all or one
    var repeats = "off"
    var next: [MusicThing] = []
    /// Three colours of the cover, dark enough for white text.
    var colors: [UInt32] = []

    /// While it plays, and it's known how long it takes.
    var span: ClosedRange<Date>? { isPlaying && duration > 1 ? began...began.addingTimeInterval(duration) : nil }
    var share: Double { duration > 0 ? min(max(position / duration, 0), 1) : 0 }
}

extension Color {
    init(rgb: UInt32) { self.init(.sRGB, red: Double(rgb >> 16 & 255) / 255, green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255) }
}

enum WidgetKind { static let now = "now", shelf = "shelf", thing = "thing", playControl = "playControl", thingControl = "thingControl", favoriteControl = "favoriteControl" }

extension Board {
    /// What's offered first when a widget is set up, each only once.
    static func suggestions(_ shelves: [String: [MusicThing]] = Board.shelves, _ everything: [MusicThing] = Board.everything) -> [MusicThing] {
        func shelf(_ one: Shelf) -> [MusicThing] { shelves[one.rawValue] ?? [] }
        var seen = Set<String>()
        let all = shelf(.pinned) + everything.filter { $0.kind == .playlist || $0.kind == .collection }.prefix(60) + shelf(.played) + shelf(.added) + shelf(.plays) + shelf(.favorites) + everything.filter { $0.kind == .artist }.prefix(30)
        return all.filter { seen.insert($0.id).inserted }
    }
}
