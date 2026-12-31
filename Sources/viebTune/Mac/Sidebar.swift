import AppKit
import SwiftUI

/// The desktop's colours lie over what passes underneath: thin at the page's edge, where covers glow through, denser further in, where they fade away.
struct SidebarMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .active
        view.maskImage = Self.mask
        Self.shown = view
        return view
    }
    private static weak var shown: NSView?
    /// For the development checks: a pretended pointer, on the screen.
    static var pretended: NSPoint?
    /// The pointer is on the sidebar itself, not on a dialog or another window above it.
    static var isUnderPointer: Bool {
        guard let shown, let window = shown.window, !shown.isHiddenOrHasHiddenAncestor else { return false }
        let pointer = pretended ?? NSEvent.mouseLocation
        return window.convertToScreen(shown.convert(shown.bounds, to: nil)).contains(pointer)
            && (pretended != nil || NSWindow.windowNumber(at: pointer, belowWindowWithWindowNumber: 0) == window.windowNumber)
    }
    private static let mask: NSImage = {
        let image = NSImage(size: NSSize(width: 220, height: 4), flipped: false) { rect in
            let steps = 10
            // Eased, so no edge shows.
            let colors = (0...steps).map { i in let x = CGFloat(i) / CGFloat(steps), t = x * x * (3 - 2 * x); return NSColor.black.withAlphaComponent(0.72 - 0.30 * t) }
            NSGradient(colors: colors)?.draw(in: rect, angle: 0)
            return true
        }
        image.resizingMode = .stretch
        return image
    }()
    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

/// Every icon gets the same width, so wide ones don't run into the text.
struct SideLabel: View {
    let title: String, symbol: String
    /// Its picture takes the place of the symbol: artists are round, and a collection has more covers behind the first.
    var item: Item?
    /// What it is, small below the title.
    var kind: String?
    init(_ title: String, _ symbol: String, item: Item? = nil, kind: String? = nil) { self.title = title; self.symbol = symbol; self.item = item; self.kind = kind }
    var body: some View {
        HStack(spacing: 9) {
            if let item, let cover = item.thumb {
                let isMany = item.kind == .collection, side: CGFloat = (kind == nil ? 22 : 26) - (isMany ? 2 : 0)
                Artwork(path: cover, pixels: 96, shape: item.kind == .artist ? .circle : .rounded(5), symbol: symbol).frame(width: side, height: side)
                    .background(alignment: .top) {
                        if isMany {
                            RoundedRectangle(cornerRadius: 3).fill(.primary.opacity(0.25)).frame(width: side - 8, height: 8).offset(y: -4)
                            RoundedRectangle(cornerRadius: 4).fill(.primary.opacity(0.5)).frame(width: side - 4, height: 8).offset(y: -2)
                        }
                    }
                    .offset(y: isMany ? 1.5 : 0)
                    // Two lines get a larger picture. It reaches out a little, and the titles still start where all the others do.
                    .offset(x: kind == nil ? 0 : 2).frame(width: 22, alignment: .trailing).padding(.horizontal, -1)
            }
            else { Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(.secondary).frame(width: 20) }
            VStack(alignment: .leading, spacing: 1) {
                Text(title).lineLimit(1)
                if let kind { Text(kind).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1) }
            }
        }
    }
}

/// Rows fade away slowly over the last stretch and are gone a little way into the row pinned below them, and the same under the search field above.
struct FadesAtEnds: ViewModifier {
    /// What a list leaves free at its end, so the last entry stands clear of the fade.
    static let room: CGFloat = 40
    private static let length: CGFloat = 76, under: CGFloat = 26
    /// How much of the upper fade shows: nothing is pale before it's scrolled.
    @State private var scrolled = 0.0
    func body(content: Content) -> some View {
        content.mask {
            VStack(spacing: 0) {
                Color.black.opacity(1 - scrolled).frame(height: 300 - Self.under)
                PartFade.edge(.top, strength: scrolled).frame(height: Self.length)
                Color.black
                LinearGradient(stops: (0...10).map { i in let x = Double(i) / 10; return .init(color: .black.opacity(1 - x * x * (3 - 2 * x)), location: x) }, startPoint: .top, endPoint: .bottom).frame(height: Self.length)
            }
            .padding(.top, -300).padding(.bottom, -Self.under)
        }
        .scrollEdgeEffectHidden(true, for: .top)
        .onScrollGeometryChange(for: Double.self) { min(max(($0.contentOffset.y + $0.contentInsets.top) / 30, 0), 1) } action: { scrolled = $1 }
    }
}

struct Sidebar: View {
    @Bindable var nav = Navigator.shared
    private var store: LibraryStore { .shared }
    private var layout: SidebarLayout { .shared }
    @FocusState private var searching: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(SidebarLayout.Part.allCases) { part in
                    let entries = layout.shown(part)
                    if !entries.isEmpty || part == .playlists {
                        VStack(alignment: .leading, spacing: 2) {
                            SidebarHeader(part: part)
                            if layout.isOpen(part) {
                                SidebarRows(part: part, drop: drop) { customize() }
                                if part == .playlists {
                                    Menu { NewPlaylistItems() } label: { SideLabel(say("New Playlist"), "plus").padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: SidebarRows.height, alignment: .leading).contentShape(Rectangle()) }
                                        .menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain).foregroundStyle(.secondary).disabled(!store.canEdit)
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 10).padding(.top, 4).padding(.bottom, FadesAtEnds.room)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .contextMenu { Button("Customize Sidebar…", systemImage: "sidebar.left", action: customize) }
        }
        .scrollIndicators(.never)
        // Entries fade away behind the settings and the search field instead of being cut off there.
        .modifier(FadesAtEnds())
        .background { SidebarMaterial().ignoresSafeArea() }
        .searchable(text: $nav.search, placement: .sidebar, prompt: "Search")
        .searchFocused($searching)
        .background { QuietSearchField(isFocused: searching, calls: nav.searchCalls) }
        .safeAreaInset(edge: .bottom, spacing: 0) { settings }
        .onChange(of: [store.albums?.count, store.artists?.count, store.collections?.count], initial: true) { layout.freshen() }
    }

    private func customize() { SettingsWindow.show("sidebar") }

    /// Songs dragged from a list carry their id.
    private func drop(_ keys: [String], _ playlist: Item) -> Bool {
        let ids = keys.compactMap { $0.hasPrefix("plex:") ? String($0.dropFirst(5)) : nil }
        guard !ids.isEmpty, !playlist.smart, let client = store.client else { return false }
        Task {
            var tracks: [Item] = []
            for id in ids { if let item = try? await client.item(id) { tracks.append(item) } }
            store.add(tracks, to: playlist)
        }
        return true
    }

    /// Servers, libraries and everything else you rarely touch is in there.
    private var settings: some View {
        HStack(spacing: 0) {
            Button { SettingsWindow.show() } label: { SideLabel(say("Settings"), "gearshape").padding(.horizontal, 18).padding(.vertical, 14).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }.buttonStyle(.plain).help("Servers, playback, lyrics and looks (⌘,)")
            if let away = store.servers.first(where: { server in store.unreachable.contains(server.id) && store.sources.contains { $0.server == server.id } }) {
                Image(systemName: "exclamationmark.triangle").font(.system(size: 12)).foregroundStyle(.secondary).help("“\(away.name)” can’t be reached").padding(.trailing, 18)
            }
        }
    }
}

/// The system's search field with a fine neutral outline while you type, instead of the thick blue ring.
private struct QuietSearchField: NSViewRepresentable {
    let isFocused: Bool
    /// Another one than before: it should get the keyboard.
    let calls: Int
    final class Finder: NSView {
        var calls: Int?
        private var tries: Task<Void, Never>?
        /// The sidebar may only just be sliding open, or the big player closing.
        func focus() {
            tries?.cancel()
            tries = Task { [weak self] in
                for _ in 0..<15 {
                    guard let self, !Task.isCancelled else { return }
                    if let field, let window = field.window {
                        if let editor = window.firstResponder as? NSTextView, editor.delegate === field { return }
                        window.makeFirstResponder(field)
                    }
                    try? await Task.sleep(for: .milliseconds(40))
                }
            }
        }
        var isFocused = false { didSet { apply() } }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in self?.apply() }
            if let keys { NSEvent.removeMonitor(keys) }
            keys = window == nil ? nil : NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                MainActor.assumeIsolated { self?.leaves(event) == true ? nil : event }
            }
        }
        private weak var field: NSSearchField?
        private var keys: Any?
        /// Esc empties the field and stays in it. Once it's empty, Esc leaves it.
        private func leaves(_ event: NSEvent) -> Bool {
            guard event.keyCode == 53, let window, event.window === window, let field, let editor = field.currentEditor() as? NSTextView,
                  window.firstResponder === editor, !editor.hasMarkedText() else { return false }
            if field.stringValue.isEmpty { window.makeFirstResponder(nil) } else { Navigator.shared.search = ""; field.stringValue = "" }
            return true
        }
        private func apply() {
            if field?.window == nil { field = window?.contentView?.superview.flatMap(Self.search) }
            guard let field else { return }
            field.focusRingType = .none
            field.wantsLayer = true
            guard let layer = field.layer else { return }
            layer.cornerRadius = field.bounds.height / 2
            layer.cornerCurve = .continuous
            layer.borderWidth = 1
            effectiveAppearance.performAsCurrentDrawingAppearance { layer.borderColor = NSColor.labelColor.withAlphaComponent(isFocused ? 0.28 : 0).cgColor }
        }
        private static func search(_ view: NSView) -> NSSearchField? { view as? NSSearchField ?? view.subviews.lazy.compactMap(search).first }
        override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); apply() }
    }
    func makeNSView(context: Context) -> Finder { Finder() }
    func updateNSView(_ view: Finder, context: Context) {
        view.isFocused = isFocused
        if let before = view.calls, before != calls { view.focus() }
        view.calls = calls
    }
}

/// Closes and opens its part, like in the Finder.
private struct SidebarHeader: View {
    let part: SidebarLayout.Part
    @State private var hovering = false
    private var layout: SidebarLayout { .shared }
    var body: some View {
        Button { layout.toggle(part) } label: {
            HStack {
                Text(part.title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(layout.isOpen(part) ? 90 : 0)).opacity(hovering || !layout.isOpen(part) ? 1 : 0)
            }
            .padding(.horizontal, 8).frame(height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
    }
}

/// Rows that can be sorted by dragging, put into folders and taken out of them, and pulled out of the sidebar to hide them.
private struct SidebarRows: View {
    static let height: CGFloat = 30
    let part: SidebarLayout.Part
    let drop: ([String], Item) -> Bool
    let customize: () -> Void

    private typealias Row = SidebarLayout.Row
    private struct Drag {
        let id: String, from: Int
        /// The folder it is, and the one it was in.
        let folder: String?, home: String?
        var way: CGSize, target: Int, out: Bool
        /// The folder it hangs over right now.
        var into: String?
    }
    @State private var drag: Drag?
    @GestureState private var holding = false
    /// Put back with Escape: the rest of this drag does nothing.
    @State private var cancelled = false
    @State private var width: CGFloat = 200
    @State private var over: String?
    private var nav: Navigator { .shared }
    private var layout: SidebarLayout { .shared }
    private var folders: PlaylistFolders { .shared }
    private var rows: [Row] { layout.rows(part, closed: drag?.folder) }
    /// What you've pinned says below its title what it is.
    private var height: CGFloat { part == .pinned ? 40 : Self.height }
    private var step: CGFloat { height + 1 }

    private func top(_ i: Int, _ id: String, _ count: Int) -> CGFloat {
        guard let drag else { return CGFloat(i) * step }
        if id == drag.id { return min(max(CGFloat(drag.from) * step + drag.way.height, -6), CGFloat(count - 1) * step + 6) }
        let others = i > drag.from ? i - 1 : i
        return CGFloat(!drag.out && others >= drag.target ? others + 1 : others) * step
    }

    /// The folder it would be in if it were let go now. Between two of a folder's playlists that's clear. Below the last one, it's where it came from,
    /// unless it's pulled to the right (into the folder) or to the left (out of it).
    private func parent(_ drag: Drag, _ rows: [Row]) -> String? {
        guard drag.folder == nil else { return nil }
        if let into = drag.into { return into }
        let rest = rows.filter { $0.id != drag.id }
        if let below = rest.indices.contains(drag.target) ? rest[drag.target].parent : nil { return below }
        guard drag.target > 0, rest.indices.contains(drag.target - 1) else { return nil }
        let above = rest[drag.target - 1]
        guard let near = above.parent ?? above.entry.folder.flatMap({ $0.isOpen ? $0.id : nil }) else { return nil }
        return near == drag.home ? (drag.way.width < -14 ? nil : near) : (drag.way.width > 14 ? near : nil)
    }

    var body: some View {
        let rows = rows
        ZStack(alignment: .top) {
            Color.clear.frame(height: max(CGFloat(rows.count) * step - 1, 0))
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, row in
                let entry = row.entry, up = drag?.id == entry.id, out = up && drag?.out == true
                let chosen = nav.search.isEmpty && nav.section == entry.route
                let isIn = up ? drag.flatMap { parent($0, rows) } != nil : row.parent != nil
                // Over a folder only its cover is left, beside the name of the folder.
                let sinks = up && drag?.into != nil
                let isTarget = over == entry.id || (entry.folder != nil && drag?.into == entry.folder?.id)
                HStack(spacing: 0) {
                    SideLabel(sinks ? "" : entry.title, entry.folder?.isOpen == true && drag?.folder != entry.folder?.id ? "folder.fill" : entry.symbol, item: entry.playlist ?? entry.pin, kind: entry.pin?.kind.title)
                    Spacer(minLength: 4)
                    if entry.id == "downloaded", Downloads.shared.isBusy { DownloadBadge() }
                    if !out, let song = entry.song, Player.shared.track?.ratingKey == song.ratingKey { SoundBars(playing: Player.shared.isPlaying && !Player.shared.isWaiting).frame(width: 14, height: 13).transition(.opacity) }
                    if out { Image(systemName: "minus.circle.fill").font(.system(size: 13)).foregroundStyle(.secondary).transition(.scale.combined(with: .opacity)) }
                    else if let folder = entry.folder {
                        Button { Haptics.tap(); folders.toggle(folder.id) } label: {
                            Image(systemName: "chevron.right").font(.system(size: 9.5, weight: .bold)).foregroundStyle(.secondary).rotationEffect(.degrees(folder.isOpen && drag?.folder != folder.id ? 90 : 0))
                                .frame(width: 24, height: height).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).padding(.trailing, -6).help(folder.isOpen ? "Close folder" : "Open folder").accessibilityLabel(folder.isOpen ? "Close folder" : "Open folder")
                    }
                }
                .padding(.leading, sinks ? max(width - 68, 24) : isIn ? 24 : 8).padding(.trailing, 8)
                .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .leading)
                .background(.primary.opacity(isTarget ? 0.2 : sinks ? 0 : up ? 0.14 : chosen ? 0.1 : 0), in: .rect(cornerRadius: 8, style: .continuous))
                .contentShape(Rectangle())
                .onTapGesture { layout.press(entry) }
                .gesture(sorting(row, i))
                .contextMenu {
                    if let song = entry.song { Button("Play", systemImage: "play") { Player.shared.play([song], startingAt: 0) } }
                    if let folder = entry.folder { FolderItems(folder: folder); Divider() }
                    if let item = entry.playlist ?? entry.pin { ItemMenu(item: item); Divider() }
                    if entry.pin == nil { Button("Remove from Sidebar", systemImage: "minus.circle") { layout.show(entry.id, false) } }
                    Button("Customize Sidebar…", systemImage: "sidebar.left", action: customize)
                }
                .modifier(TakesSongs(playlist: entry.playlist, drop: drop) { over = $0 ? entry.id : over == entry.id ? nil : over })
                .opacity(out ? 0.45 : entry.song.map(Player.shared.isAvailable) ?? true ? 1 : 0.35).scaleEffect(out ? 0.94 : 1)
                .animation(.smooth(duration: 0.2), value: isIn).animation(.smooth(duration: 0.2), value: sinks).animation(.smooth(duration: 0.16), value: isTarget)
                .offset(y: top(i, entry.id, rows.count))
                .zIndex(up ? 1 : 0)
                .animation(up ? nil : .spring(response: 0.3, dampingFraction: 0.84), value: top(i, entry.id, rows.count))
                .transition(.opacity)
                .help(entry.pin.map { [$0.kind.title, [.album, .track].contains($0.kind) ? $0.artistName : ""].filter { !$0.isEmpty }.joined(separator: " • ") } ?? "")
                .accessibilityElement(children: .combine).accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction { layout.press(entry) }
                .accessibilityAction(named: "Move Up") { step(row, -1) }
                .accessibilityAction(named: "Move Down") { step(row, 1) }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onChange(of: holding) { if !holding { finish() } }
        .onDisappear { if drag != nil { DragCancel.shared.ended() } }
    }

    /// One place up or down, among those beside it.
    private func step(_ row: Row, _ by: Int) {
        if let home = row.parent, let list = row.entry.playlist?.ratingKey, let folder = folders.folder(home), let at = folder.lists.firstIndex(of: list) {
            if folder.lists.indices.contains(at + by) { folders.put(list, in: home, at: at + by) }
        } else if case let all = layout.shown(part), let at = all.firstIndex(where: { $0.id == row.id }), all.indices.contains(at + by) { layout.move(row.id, to: at + by, in: part) }
    }

    private func sorting(_ row: Row, _ i: Int) -> some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .global)
            .updating($holding) { _, holding, _ in holding = true }
            .onChanged { value in
                guard !cancelled else { return }
                if drag == nil {
                    Haptics.lift()
                    withAnimation(.smooth(duration: 0.2)) { drag = Drag(id: row.id, from: i, folder: row.entry.folder?.id, home: row.parent, way: .zero, target: i, out: false) }
                    DragCancel.shared.began(putBack)
                }
                guard var now = drag, now.id == row.id else { return }
                now.way = value.translation
                let rows = rows, y = min(max(CGFloat(now.from) * step + now.way.height, -6), CGFloat(rows.count - 1) * step + 6), exact = y / step
                let out = value.location.x > width + 60
                // Over the middle of a folder it goes in there, and nothing makes room. Near its edge it goes beside it.
                let into = out || row.entry.playlist == nil ? nil : rows.enumerated().first { k, other in
                    guard let folder = other.entry.folder, folder.id != now.home || !folder.isOpen else { return false }
                    return abs(y - top(k, other.id, rows.count)) < height * 0.36
                }?.element.entry.folder?.id
                if into != now.into { now.into = into; if into != nil { Haptics.tick() } }
                if into == nil, abs(exact - CGFloat(now.target)) > 0.6 { now.target = min(max(Int(exact.rounded()), 0), rows.count - 1); Haptics.tick() }
                if out != now.out { Haptics.tick(); (out ? NSCursor.disappearingItem : .arrow).set(); withAnimation(.smooth(duration: 0.2)) { drag = { var d = now; d.out = out; return d }() } } else { drag = now }
            }
    }

    private func putBack() {
        guard drag != nil else { return }
        cancelled = true
        NSCursor.arrow.set()
        withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) { drag = nil }
        Haptics.tick()
    }

    private func finish() {
        cancelled = false
        guard let done = drag else { return }
        let rows = rows, home = parent(done, rows)
        DragCancel.shared.ended()
        NSCursor.arrow.set()
        withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) {
            drag = nil
            guard let row = rows.first(where: { $0.id == done.id }) else { return }
            if done.out { if let pin = row.entry.pin { layout.pin(pin, false) } else { layout.show(done.id, false) }; return }
            guard done.target != done.from || home != done.home else { return }
            let above = rows.filter { $0.id != done.id }.prefix(done.target)
            if let list = row.entry.playlist?.ratingKey, let home {
                // Behind the one above it, as hidden ones keep their places.
                let before = done.into == nil ? above.last { $0.parent == home }?.entry.playlist?.ratingKey : nil, there = folders.folder(home)?.lists.filter { $0 != list } ?? []
                folders.put(list, in: home, at: done.into != nil ? nil : before.flatMap { there.firstIndex(of: $0) }.map { $0 + 1 } ?? 0)
                return
            }
            if let list = row.entry.playlist?.ratingKey, done.home != nil { folders.put(list, in: nil) }
            layout.move(done.id, to: above.count { $0.parent == nil }, in: part)
        }
        Haptics.drop()
    }
}

private struct TakesSongs: ViewModifier {
    let playlist: Item?
    let drop: ([String], Item) -> Bool
    let over: (Bool) -> Void
    func body(content: Content) -> some View {
        if let playlist, !playlist.smart { content.dropDestination(for: String.self) { keys, _ in drop(keys, playlist) } isTargeted: { over($0) } } else { content }
    }
}

struct SidebarPage: View {
    private var layout: SidebarLayout { .shared }
    var body: some View {
        PartPage("Sidebar") {
            ForEach(SidebarLayout.Part.allCases) { part in
                let all = layout.everything(part)
                if part == .pinned {
                    PartCard(part.title, note: "Albums, artists, songs and collections you want close by: choose Pin to Sidebar in their menu. Pressing a song plays it.", icons: true) {
                        ForEach(all) { entry in
                            HStack {
                                SideLabel(entry.title, entry.symbol, item: entry.pin, kind: entry.pin?.kind.title)
                                Spacer(minLength: 8)
                                Button { if let pin = entry.pin { layout.pin(pin, false) } } label: { Image(systemName: "minus.circle").foregroundStyle(.secondary).contentShape(Rectangle()) }
                                    .buttonStyle(.plain).help("Remove from Sidebar").accessibilityLabel("Remove from Sidebar")
                            }
                            .spot("side/" + entry.id)
                        }
                        if all.isEmpty { Text("Nothing pinned yet").foregroundStyle(.secondary) }
                    }
                } else if !all.isEmpty {
                    PartCard(part.title, icons: true) {
                        ForEach(all) { entry in
                            Switch(entry.title, symbol: entry.symbol, isOn: Binding(get: { layout.isShown(entry.id) }, set: { Haptics.tick(); layout.show(entry.id, $0) })).spot("side/" + entry.id)
                        }
                    }
                }
            }
            PartCard(note: "Drag entries in the sidebar to sort them, or out of it to hide them.") {
                HStack {
                    AskButton(say("Back to Standard…"), Question(title: say("Go back to the standard sidebar?"), message: say("Hidden entries come back, and the order is reset."), verb: say("Back to Standard")) { layout.reset() }).disabled(layout.isStandard)
                    Spacer(minLength: 0)
                }
                .spot("sidebar/Back to Standard…")
            }
        }
    }
}
