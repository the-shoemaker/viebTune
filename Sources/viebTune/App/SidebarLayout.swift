#if os(macOS)
import SwiftUI

/// What the sidebar shows and in which order.
@MainActor @Observable
final class SidebarLayout {
    static let shared = SidebarLayout()

    struct Entry: Identifiable, Equatable {
        let id: String, title: String, symbol: String, route: Route
        var playlist: Item?
        static func == (a: Entry, b: Entry) -> Bool { a.id == b.id && a.title == b.title }
    }
    enum Part: String, CaseIterable, Identifiable { case library = "Library", browse = "Browse", playlists = "Playlists"; var id: String { rawValue } }

    /// Ids in your own order. What isn't in it yet comes last, the way it would stand anyway.
    private var order = UserDefaults.standard.stringArray(forKey: "sidebarOrder") ?? [] { didSet { UserDefaults.standard.set(order, forKey: "sidebarOrder") } }
    private var hidden = Set(UserDefaults.standard.stringArray(forKey: "sidebarHidden") ?? []) { didSet { UserDefaults.standard.set(Array(hidden), forKey: "sidebarHidden") } }
    private var closed = Set(UserDefaults.standard.stringArray(forKey: "sidebarClosed") ?? []) { didSet { UserDefaults.standard.set(Array(closed), forKey: "sidebarClosed") } }

    func all(_ part: Part) -> [Entry] {
        let store = LibraryStore.shared
        let natural: [Entry] = switch part {
        case .library: [
            Entry(id: "home", title: "Home", symbol: "house", route: .home), Entry(id: "history", title: "History", symbol: "clock", route: .history),
            Entry(id: "artists", title: "Artists", symbol: "music.microphone", route: .artists), Entry(id: "albums", title: "Albums", symbol: "square.stack", route: .albums),
            Entry(id: "playlists", title: "Playlists", symbol: "music.note.list", route: .playlists), Entry(id: "downloaded", title: "Downloaded", symbol: "arrow.down.circle", route: .downloaded),
            Entry(id: "folders", title: "Folders", symbol: "folder", route: .folder(id: nil, title: "Folders"))]
        case .browse: [Entry(id: "genres", title: "Genres", symbol: "guitars", route: .tags(.albumGenres))]
            + (store.client?.tagKinds.contains(.albumMoods) == true ? [Entry(id: "moods", title: "Moods", symbol: "theatermasks", route: .tags(.albumMoods)), Entry(id: "styles", title: "Styles", symbol: "paintpalette", route: .tags(.albumStyles))] : [])
            + [Entry(id: "albumCollections", title: "Album Collections", symbol: "rectangle.stack", route: .albumCollections), Entry(id: "artistCollections", title: "Artist Collections", symbol: "person.2", route: .artistCollections)]
        case .playlists: (store.playlists ?? []).map { p in
            Entry(id: "playlist " + p.ratingKey, title: p.parentTitle.map { "\(p.title) – \($0)" } ?? p.title, symbol: p.smart ? "gearshape" : "music.note.list", route: .playlist(id: p.ratingKey), playlist: p) }
        }
        let place = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        return natural.enumerated().sorted { (place[$0.element.id] ?? .max, $0.offset) < (place[$1.element.id] ?? .max, $1.offset) }.map(\.element)
    }
    func shown(_ part: Part) -> [Entry] { all(part).filter { !hidden.contains($0.id) } }

    func isShown(_ id: String) -> Bool { !hidden.contains(id) }
    func show(_ id: String, _ on: Bool) { withAnimation(.smooth(duration: 0.25)) { if on { hidden.remove(id) } else { hidden.insert(id) } } }
    func isOpen(_ part: Part) -> Bool { !closed.contains(part.id) }
    func toggle(_ part: Part) { withAnimation(.smooth(duration: 0.25)) { if closed.remove(part.id) == nil { closed.insert(part.id) } } }
    var isStandard: Bool { order.isEmpty && hidden.isEmpty }
    func reset() { withAnimation(.smooth(duration: 0.25)) { order = []; hidden = [] } }

    /// Places among the rows you see; hidden ones keep theirs.
    func move(_ id: String, to target: Int, in part: Part) {
        var ids = all(part).map(\.id)
        let seen = shown(part).map(\.id).filter { $0 != id }
        ids.removeAll { $0 == id }
        let at = seen.indices.contains(target) ? ids.firstIndex(of: seen[target]) ?? ids.count : seen.last.flatMap { ids.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
        ids.insert(id, at: at)
        let mine = Set(ids)
        order = order.filter { !mine.contains($0) } + ids
    }
}
#endif
