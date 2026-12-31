import SwiftUI

/// Playlists put together under a name. Neither Plex nor Jellyfin has anything like it, so they live on this device, and on your others with SettingsSync.
@MainActor @Observable
final class PlaylistFolders {
    static let shared = PlaylistFolders()
    struct Folder: Codable, Hashable, Identifiable {
        var id = UUID().uuidString
        var name: String
        /// In their order.
        var lists: [String] = []
        /// In the sidebar.
        var isOpen = true
    }
    private(set) var all: [Folder] = UserDefaults.standard.data(forKey: "playlistFolders").flatMap { try? JSONDecoder().decode([Folder].self, from: $0) } ?? [] {
        didSet { UserDefaults.standard.set(all.isEmpty ? nil : try? JSONEncoder().encode(all), forKey: "playlistFolders") }
    }

    func folder(_ id: String) -> Folder? { all.first { $0.id == id } }
    func home(of list: String) -> Folder? { all.first { $0.lists.contains(list) } }
    /// What's in it, as far as it's there.
    func lists(in folder: Folder) -> [Item] {
        let known = Dictionary((LibraryStore.shared.playlists ?? []).map { ($0.ratingKey, $0) }, uniquingKeysWith: { a, _ in a })
        // Moved on two devices at once, one may be in two folders. It shows in the first.
        return folder.lists.compactMap { home(of: $0)?.id == folder.id ? known[$0] : nil }
    }
    /// Playlists in no folder.
    func loose(_ lists: [Item]) -> [Item] { let filed = Set(all.flatMap(\.lists)); return filed.isEmpty ? lists : lists.filter { !filed.contains($0.ratingKey) } }

    private func change(_ edit: (inout [Folder]) -> Void) { withAnimation(.smooth(duration: 0.3)) { edit(&all) } }
    @discardableResult func make(_ name: String, with list: String? = nil) -> String {
        let new = Folder(name: name)
        change { $0.append(new) }
        if let list { put(list, in: new.id) }
        return new.id
    }
    func rename(_ id: String, to name: String) { change { all in if let i = all.firstIndex(where: { $0.id == id }) { all[i].name = name } } }
    /// The playlists stay.
    func remove(_ id: String) { change { $0.removeAll { $0.id == id } } }
    func toggle(_ id: String) { withAnimation(.smooth(duration: 0.25)) { if let i = all.firstIndex(where: { $0.id == id }) { all[i].isOpen.toggle() } } }
    /// Into a folder, at a place or at its end. Nil: out of the one it's in.
    func put(_ list: String, in folder: String?, at place: Int? = nil) {
        change { all in
            for i in all.indices { all[i].lists.removeAll { $0 == list } }
            guard let i = all.firstIndex(where: { $0.id == folder }) else { return }
            all[i].lists.insert(list, at: min(place ?? .max, all[i].lists.count))
        }
    }
    /// A playlist that was made anew takes the place of the old one.
    func replace(_ old: String, with new: String) { change { all in for i in all.indices { if let at = all[i].lists.firstIndex(of: old) { all[i].lists[at] = new } } } }
    /// For an import.
    func replaceAll(_ folders: [Folder]) { change { $0 = folders } }
    /// From your other devices. Nil: it's gone.
    func take(_ news: [(id: String, now: (name: String, lists: [String])?)]) {
        change { all in
            for (id, now) in news {
                let i = all.firstIndex { $0.id == id }
                if let now { if let i { all[i].name = now.name; all[i].lists = now.lists } else { all.append(Folder(id: id, name: now.name, lists: now.lists)) } } else if let i { all.remove(at: i) }
            }
        }
    }
    func forget(servers: [String], all everything: Bool) {
        let tags = Set(servers.map(MergedClient.Part.tag))
        // On your other devices that server may still be there: what's from it isn't shown, but stays in the folder.
        if everything { all = [] } else if !SettingsSync.shared.isOn, !tags.isEmpty { for i in all.indices { all[i].lists.removeAll { tags.contains(String($0.prefix { $0 != "~" })) } } }
    }
}
