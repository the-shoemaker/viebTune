#if DEV
import AppKit

/// Does things step by step and says how everything stands. Two copies of the app with different bundle IDs on the same pretend server are two devices.
///
///     VIEBTUNE_SHOW="sync:on,folder=Trips,put=Trips/0,pin=2,set=accent/blue,wait=3,state"
extension DevTools {
    @MainActor static func testSync(_ steps: String) async {
        let store = LibraryStore.shared, sync = SettingsSync.shared, folders = PlaylistFolders.shared, bar = SidebarLayout.shared, defaults = UserDefaults.standard
        while store.albums == nil || store.playlists == nil { try? await Task.sleep(for: .milliseconds(50)) }
        // Always the same ones, whatever else is there.
        let lists = (store.playlists ?? []).filter { !$0.smart }.sorted { $0.ratingKey < $1.ratingKey }, albums = (store.albums ?? []).sorted { $0.ratingKey < $1.ratingKey }
        for step in steps.split(separator: ",").map(String.init) {
            let parts = step.split(separator: "=", maxSplits: 1).map(String.init), arg = parts.count > 1 ? parts[1] : "", two = arg.split(separator: "/").map(String.init)
            func folder(_ name: String) -> String? { folders.all.first { $0.name == name }?.id }
            switch parts[0] {
            case "fresh": // as if just installed
                sync.isOn = false
                folders.replaceAll([]); for pin in bar.pins { bar.pin(pin, false) }
                for key in ["syncStamps", "syncSeen", "accent", "skipBack", "skipAhead", "transition", "autoplay", "homeShelves"] { defaults.removeObject(forKey: key) }
                HomeLayout.shared.reset(); bar.reset(); Extras.shared.skipBack = 0
                for id in SmartLists.shared.kept.keys { SmartLists.shared.set(nil, for: id) }
                for one in MusicFilter.saved.all { MusicFilter.saved.remove(one) }
            case "on": sync.isOn = true
            case "off": sync.isOn = false
            case "folder": folders.make(arg)
            case "rename": if let id = folder(two[0]) { folders.rename(id, to: two[1]) }
            case "unfolder": if let id = folder(arg) { folders.remove(id) }
            case "put": if let n = Int(two[1]), lists.indices.contains(n) { folders.put(lists[n].ratingKey, in: folder(two[0])) }
            case "pin", "unpin": if let n = Int(arg) { bar.pin(albums[n], parts[0] == "pin") }
            case "hide": bar.show(arg, false)
            case "set": defaults.set(two[1], forKey: two[0])
            case "back": Extras.shared.skipBack = Int(arg) ?? 0
            case "autoplay": Player.shared.autoplay = arg == "yes"
            case "shelf": HomeLayout.shared.shelves.append(HomeShelf(content: .artists, order: .plays, name: arg))
            case "filter": var filter = PartFilter(); filter["status"] = ["played"]; MusicFilter.saved.keep(filter, as: arg)
            case "smart": var rules = SmartRules(); rules.limit = Int(arg); SmartLists.shared.set(rules, for: lists[0].ratingKey)
            case "leave": bar.forget(servers: ["demo"], all: false); folders.forget(servers: ["demo"], all: false)
            case "wait": try? await Task.sleep(for: .seconds(Double(arg) ?? 1))
            case "photo": photograph(to: arg)
            case "state":
                let here = folders.all.map { f in "\(f.name)[\(f.lists.map { id in lists.firstIndex { $0.ratingKey == id }.map(String.init) ?? "?" }.joined(separator: " "))]" }.sorted()
                print("STATE \(arg)", "folders", here, "pins", bar.pinned.map(\.title), "accent", defaults.string(forKey: "accent") ?? "-", "back", Extras.shared.skipBack, "autoplay", Player.shared.autoplay,
                      "hidden", bar.arrangement.hidden, "shelves", HomeLayout.shared.everything.map(\.title), "filters", MusicFilter.saved.all.map(\.name), "smart", SmartLists.shared.kept.count, "seen", (store.playlists ?? []).contains { $0.title == PlexClient.notesTitle } ? "NOTES VISIBLE" : "hidden", sync.state)
            default: print("?", step)
            }
        }
        exit(0)
    }
}
#endif
