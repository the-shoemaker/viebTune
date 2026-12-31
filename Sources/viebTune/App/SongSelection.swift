import SwiftUI

/// Several songs of a list, chosen to do something with all of them. On the Mac with a click, ⌘ and ⇧, on touch screens with two fingers across the list, and everywhere after Select in a song's menu.
@MainActor @Observable
final class SongSelection {
    static let shared = SongSelection()
    struct Song { let id: String, item: Item }

    /// The list they're in. Only one at a time.
    private(set) var list: UUID?
    private(set) var playlist: Item?
    private(set) var ids: Set<String> = []
    private var all: [Song] = []
    private var anchor: String?

    /// In the order of the list.
    var songs: [Item] { all.filter { ids.contains($0.id) }.map(\.item) }
    var hasAll: Bool { ids.count == all.count }
    func has(_ id: String, in list: UUID) -> Bool { self.list == list && ids.contains(id) }
    /// After Select: a press chooses or takes out, and doesn't play. On the Mac, a click without it only marks the song, as in any list, until ⌘ or ⇧ make it several.
    private(set) var isOn = false
    func isChoosing(in list: UUID) -> Bool { isOn && self.list == list }
    /// A song that was only clicked needs no bar.
    var showsBar: Bool { isOn }

    func begin(_ id: String, in list: UUID, of all: [Song], playlist: Item?) {
        Haptics.tick()
        self.list = list; self.all = all; self.playlist = playlist; ids = [id]; anchor = id; isOn = true
    }
    func toggle(_ id: String) {
        Haptics.tick()
        ids.formSymmetricDifference([id]); anchor = id
        if ids.isEmpty { clear() }
    }
    func chooseAll() { Haptics.tick(); ids = Set(all.map(\.id)) }
    func clear() { guard list != nil else { return }; list = nil; all = []; ids = []; playlist = nil; anchor = nil; isOn = false
        #if os(iOS)
        sweep = nil
        #endif
    }

    #if os(iOS)
    /// Two fingers on their way over the list: what was chosen before, and whether they choose or take out.
    private var sweep: (from: String, to: String, before: Set<String>, adds: Bool)?
    var sweepable: [Song] { sweep == nil ? [] : all }
    func beginSweep(_ id: String, in list: UUID, of all: [Song], playlist: Item?) {
        if self.list != list { begin(id, in: list, of: all, playlist: playlist); sweep = (id, id, [], true); return }
        sweep = (id, "", ids, !ids.contains(id))
        sweep(to: id)
    }
    func sweep(to id: String) {
        guard let now = sweep, now.to != id, let a = all.firstIndex(where: { $0.id == now.from }), let b = all.firstIndex(where: { $0.id == id }) else { return }
        Haptics.tick()
        let between = all[min(a, b)...max(a, b)].map(\.id)
        ids = now.adds ? now.before.union(between) : now.before.subtracting(between)
        sweep?.to = id
    }
    func endSweep() { guard let last = sweep?.to else { return }; sweep = nil; anchor = last; if ids.isEmpty { clear() } }
    #endif

    /// The list looks different now: what's gone from it can't stay chosen.
    func changed(_ list: UUID, to new: [Song]) {
        guard self.list == list else { return }
        all = new
        ids.formIntersection(new.map(\.id))
        if ids.isEmpty { clear() }
    }

    #if os(macOS)
    /// As in any Mac list, and as soon as several are chosen, it's as after Select: a click is enough to add a song or take it out, and with ⇧ all between it and the one before follow: chosen if it wasn't yet, taken out if it was.
    func click(_ id: String, in list: UUID, of all: [Song], playlist: Item?, keys: NSEvent.ModifierFlags = NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags) {
        if isChoosing(in: list) {
            guard keys.contains(.shift), let a = all.firstIndex(where: { $0.id == anchor }), let b = all.firstIndex(where: { $0.id == id }), a != b else { return toggle(id) }
            let between = all[min(a, b)...max(a, b)].map(\.id)
            if ids.contains(id) { ids.subtract(between) } else { ids.formUnion(between) }
            Haptics.tick(); anchor = id
            if ids.isEmpty { clear() }
            return
        }
        guard self.list == list, keys.contains(.shift) || keys.contains(.command) else { isOn = false; self.list = list; self.all = all; self.playlist = playlist; ids = [id]; anchor = id; return }
        if keys.contains(.shift), let a = all.firstIndex(where: { $0.id == anchor }), let b = all.firstIndex(where: { $0.id == id }) { ids = Set(all[min(a, b)...max(a, b)].map(\.id)) }
        else { ids.formSymmetricDifference([id]) }
        anchor = id
        if ids.isEmpty { clear() } else if ids.count > 1 { Haptics.tick(); isOn = true }
    }
    #endif

    /// Takes them, and the choice is over.
    fileprivate func take(_ run: ([Item]) -> Void) { let songs = songs; clear(); if !songs.isEmpty { run(songs) } }
}

/// A row that can be chosen, and the list around it.
struct SongPick {
    let list: UUID, id: String
    let playlist: Item?
    /// The rows right above and below it, if nothing stands between them.
    var above: String?, below: String?
    let all: () -> [SongSelection.Song]
    /// Chosen rows next to each other look like one piece.
    @MainActor var joinsAbove: Bool { above.map { SongSelection.shared.has($0, in: list) } ?? false }
    @MainActor var joinsBelow: Bool { below.map { SongSelection.shared.has($0, in: list) } ?? false }
    @MainActor var isOn: Bool { SongSelection.shared.has(id, in: list) }
    @MainActor var isChoosing: Bool { SongSelection.shared.isChoosing(in: list) }
    /// The menu is for all of them then.
    @MainActor var isOneOfSeveral: Bool { isOn && SongSelection.shared.ids.count > 1 }
    @MainActor func begin() { withAnimation(.smooth(duration: 0.25)) { SongSelection.shared.begin(id, in: list, of: all(), playlist: playlist) } }
    @MainActor func toggle() { SongSelection.shared.toggle(id) }
}

/// What can be done with all of them.
struct SelectionMenu: View {
    private var chosen: SongSelection { .shared }
    private var player: Player { .shared }
    var body: some View {
        Button("Play", systemImage: "play") { chosen.take { player.play($0) } }
        Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") { chosen.take(player.playNext) }
        Button("Add to Queue", systemImage: "text.append") { chosen.take(player.addToQueue) }
        Divider()
        AddToPlaylistMenu(items: chosen.songs) { run in chosen.take(run) }
        Button("Download", systemImage: "arrow.down.circle") { chosen.take { Downloads.shared.add($0) } }
        if let playlist = chosen.playlist, !playlist.smart {
            Divider()
            Button("Remove from Playlist", systemImage: "minus.circle") { chosen.take { LibraryStore.shared.remove($0, from: playlist) } }.disabled(!LibraryStore.shared.canEdit)
        }
    }
}

/// Floats over the player while songs are being chosen.
struct SelectionBar: View {
    private var chosen: SongSelection { .shared }
    private var nav: Navigator { .shared }
    private var count: Int { chosen.ids.count }
    private var shows: Bool { chosen.showsBar && !nav.stage }
    #if os(macOS)
    private let size: CGFloat = 30, symbol: CGFloat = 14
    #else
    private let size: CGFloat = 42, symbol: CGFloat = 17
    #endif

    var body: some View {
        ZStack {
            if shows {
                HStack(spacing: 2) {
                    Text(songs(count)).font(.system(size: symbol - 2, weight: .semibold)).monospacedDigit().contentTransition(.numericText()).lineLimit(1).fixedSize().padding(.trailing, 6)
                    button("Play Next", "text.line.first.and.arrowtriangle.forward") { chosen.take(Player.shared.playNext) }
                    button("Add to Queue", "text.append") { chosen.take(Player.shared.addToQueue) }
                    Menu { SelectionMenu(); Divider(); Button("Select All", systemImage: "checkmark.circle") { chosen.chooseAll() }.disabled(chosen.hasAll) } label: { icon("ellipsis") }
                        .menuStyle(.button).menuIndicator(.hidden).help("More for these songs").accessibilityLabel("More")
                    button("Done", "xmark") { chosen.clear() }.keyboardShortcut(.cancelAction)
                }
                .buttonStyle(.plain)
                .padding(.leading, 18).padding(.trailing, 6).frame(height: size + 8)
                .glassEffect(.regular.interactive(), in: .capsule)
                .transition(Platform.reduceMotion ? .opacity : AnyTransition(.blurReplace).combined(with: .scale(scale: 0.8)).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.36, dampingFraction: 0.8), value: shows)
        .animation(.smooth(duration: 0.2), value: count)
        // Another page has other songs.
        .onChange(of: place) { chosen.clear() }
    }
    #if os(macOS)
    private var place: [AnyHashable] { [nav.path, nav.section, nav.search.isEmpty] }
    #else
    private var place: [AnyHashable] { [nav.path, nav.place] }
    #endif

    private func icon(_ name: String) -> some View { Image(systemName: name).font(.system(size: symbol, weight: .semibold)).frame(width: size, height: size).contentShape(Circle()) }
    private func button(_ label: LocalizedStringKey, _ name: String, _ run: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); run() } label: { icon(name) }.help(label).accessibilityLabel(label)
    }
}
