import SwiftUI
import WatchKit

// Parts of the other apps that the watch doesn't have, but that the shared code talks to. Each does the little there is to do here, or nothing.

/// The watch's own taps on the wrist.
@MainActor enum Haptics {
    static var enabled: Bool { UserDefaults.standard.object(forKey: "haptics") as? Bool ?? true }
    private static func play(_ type: WKHapticType) { if enabled { WKInterfaceDevice.current().play(type) } }
    static func tick() {}
    static func lift() { play(.click) }
    static func drop() { play(.success) }
    static func tap() { play(.click) }
}

func songs(_ n: Int) -> String { n == 1 ? say("1 song") : say("\(n) songs") }

enum Route: Hashable {
    case rated, playlist(id: String), folder(id: String?, title: String)
    init?(_ item: Item) {
        switch item.kind {
        case .playlist: self = .playlist(id: item.ratingKey)
        case .folder: self = .folder(id: URLComponents(string: item.key)?.queryItems?.first { $0.name == "parent" }?.value, title: item.title)
        default: return nil
        }
    }
}

enum Page: Hashable {
    enum List: Hashable { case downloaded, playlists, albums, artists, collections, favorites, played, added }
    case item(Item), list(List), player, queue, lyrics, more, output, sleep, addToPlaylist([Item]), search, settings, storage
}
@MainActor @Observable final class Navigator {
    static let shared = Navigator()
    var path: [Page] = []
    /// Pressed for long: its menu is open.
    var acting: ActionsPage.Subject?

    func open(_ page: Page) { if path.last != page { path.append(page) } }
    /// The player lies on top of whatever was open. From one of its own pages it's back there.
    func showPlayer() {
        if let at = path.firstIndex(of: .player) { path.removeLast(path.count - at - 1) } else { path.append(.player) }
    }
    /// From the player to an album or artist, with nothing of the player left in between.
    func leavePlayer(for item: Item) {
        if let at = path.firstIndex(of: .player) { path.removeLast(path.count - at) }
        open(.item(item))
    }
    func showStage(_ on: Bool) { if on { showPlayer() } }
    func leave(_ route: Route) { path.removeAll { page in if case .item(let item) = page { Route(item) == route } else { false } } }
    func show(playlist id: String) { if let list = LibraryStore.shared.playlists?.first(where: { $0.ratingKey == id }) { open(.item(list)) } }
}

enum Karaoke {
    @MainActor static let shared = Off()
    @MainActor final class Off { let isOn = false; func started(_ details: AudioDetails) {} }
    static let voice: Float = 1, always = false, ahead = 0
    static func decoder(for item: AudioItem, at position: Double, needed: Double, alive: @escaping () -> Bool) -> (any SongDecoder, AudioDetails)? { nil }
}

struct SmartRules: Sendable { struct NotHere: Error {} }
/// An app on another device keeps these up to date.
/// The watch gets what it needs from the iPhone.
@MainActor final class SettingsSync {
    static let shared = SettingsSync()
    let isOn = false
}
@MainActor final class SmartLists {
    static let shared = SmartLists()
    func forget(servers: [String], all: Bool) {}
    func marked(_ lists: [Item]) -> [Item] { lists }
    func refresh() {}
    func set(_ rules: SmartRules?, for id: String) {}
}
@MainActor final class SidebarLayout {
    static let shared = SidebarLayout()
    func forget(servers: [String], all: Bool) {}
    func pin(_ item: Item, _ on: Bool) {}
}
@MainActor final class MissingSongs { static let shared = MissingSongs(); func look() {} }
@MainActor final class WidgetNotes { static let shared = WidgetNotes(); func start() {}; func playerChanged() {} }
enum ViebTuneShortcuts { static func learn() {} }
enum ListOrder { static func own(_ list: Item) {} }

enum PartDate {
    static func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }
}
