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
    init(_ title: String, _ symbol: String) { self.title = title; self.symbol = symbol }
    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(.secondary).frame(width: 20)
            Text(title).lineLimit(1)
        }
    }
}

struct Sidebar: View {
    @Bindable var nav = Navigator.shared
    private var store: LibraryStore { .shared }
    private var layout: SidebarLayout { .shared }
    @AppStorage("settingsPart") private var settingsPart = SettingsPart.library
    @Environment(\.openSettings) private var openSettings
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
                                SidebarRows(part: part, entries: entries, drop: drop) { customize() }
                                if part == .playlists {
                                    Button { nav.prompt = .newPlaylist([]) } label: { SideLabel("New Playlist", "plus").padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: SidebarRows.height, alignment: .leading).contentShape(Rectangle()) }
                                        .buttonStyle(.plain).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 10).padding(.top, 4).padding(.bottom, 28)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .contextMenu { Button("Customize Sidebar…", systemImage: "sidebar.left", action: customize) }
        }
        .scrollIndicators(.never)
        // Entries fade away above the settings instead of lying under them. At the top the title bar does that.
        .mask { VStack(spacing: 0) { Color.black; LinearGradient(stops: (0...8).map { i in let x = Double(i) / 8; return .init(color: .black.opacity(1 - x * x * (3 - 2 * x)), location: x) }, startPoint: .top, endPoint: .bottom).frame(height: 44) }.padding(.top, -300) }
        .background { SidebarMaterial().ignoresSafeArea() }
        .searchable(text: $nav.search, placement: .sidebar, prompt: "Search")
        .searchFocused($searching)
        .background { QuietSearchField(isFocused: searching) }
        .safeAreaInset(edge: .bottom, spacing: 0) { settings }
    }

    private func customize() { settingsPart = .sidebar; openSettings() }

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
            SettingsLink { SideLabel("Settings", "gearshape").padding(.horizontal, 18).padding(.vertical, 14).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }.buttonStyle(.plain).help("Servers, playback, lyrics and looks (⌘,)")
            if let away = store.servers.first(where: { server in store.unreachable.contains(server.id) && store.sources.contains { $0.server == server.id } }) {
                Image(systemName: "exclamationmark.triangle").font(.system(size: 12)).foregroundStyle(.secondary).help("“\(away.name)” can’t be reached").padding(.trailing, 18)
            }
        }
    }
}

/// The system's search field with a fine neutral outline while you type, instead of the thick blue ring.
private struct QuietSearchField: NSViewRepresentable {
    let isFocused: Bool
    final class Finder: NSView {
        var isFocused = false { didSet { apply() } }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); DispatchQueue.main.async { [weak self] in self?.apply() } }
        private weak var field: NSSearchField?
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
    func updateNSView(_ view: Finder, context: Context) { view.isFocused = isFocused }
}

/// Closes and opens its part, like in the Finder.
private struct SidebarHeader: View {
    let part: SidebarLayout.Part
    @State private var hovering = false
    private var layout: SidebarLayout { .shared }
    var body: some View {
        Button { layout.toggle(part) } label: {
            HStack {
                Text(part.rawValue).font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary)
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

/// Rows that can be sorted by dragging, and pulled out of the sidebar to hide them.
private struct SidebarRows: View {
    static let height: CGFloat = 30
    let part: SidebarLayout.Part
    let entries: [SidebarLayout.Entry]
    let drop: ([String], Item) -> Bool
    let customize: () -> Void

    private struct Drag { let id: String, from: Int; var way: CGFloat, target: Int, out: Bool }
    @State private var drag: Drag?
    @GestureState private var holding = false
    @State private var width: CGFloat = 200
    @State private var over: String?
    private var nav: Navigator { .shared }
    private var layout: SidebarLayout { .shared }
    private var step: CGFloat { Self.height + 1 }

    private func top(_ i: Int, _ id: String) -> CGFloat {
        guard let drag else { return CGFloat(i) * step }
        if id == drag.id { return min(max(CGFloat(drag.from) * step + drag.way, -6), CGFloat(entries.count - 1) * step + 6) }
        let others = i > drag.from ? i - 1 : i
        return CGFloat(!drag.out && others >= drag.target ? others + 1 : others) * step
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.clear.frame(height: max(CGFloat(entries.count) * step - 1, 0))
            ForEach(Array(entries.enumerated()), id: \.element.id) { i, entry in
                let up = drag?.id == entry.id, out = up && drag?.out == true
                let chosen = nav.search.isEmpty && nav.section == entry.route
                HStack(spacing: 0) {
                    SideLabel(entry.title, entry.symbol)
                    Spacer(minLength: 4)
                    if entry.id == "downloaded", Downloads.shared.isBusy { DownloadBadge() }
                    if out { Image(systemName: "minus.circle.fill").font(.system(size: 13)).foregroundStyle(.secondary).transition(.scale.combined(with: .opacity)) }
                }
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: Self.height, maxHeight: Self.height, alignment: .leading)
                .background(.primary.opacity(over == entry.id ? 0.2 : up ? 0.14 : chosen ? 0.1 : 0), in: .rect(cornerRadius: 8, style: .continuous))
                .contentShape(Rectangle())
                .onTapGesture { nav.choose(entry.route) }
                .gesture(sorting(entry, i))
                .contextMenu {
                    if let playlist = entry.playlist { ItemMenu(item: playlist); Divider() }
                    Button("Remove from Sidebar", systemImage: "minus.circle") { layout.show(entry.id, false) }
                    Button("Customize Sidebar…", systemImage: "sidebar.left", action: customize)
                }
                .modifier(TakesSongs(playlist: entry.playlist, drop: drop) { over = $0 ? entry.id : over == entry.id ? nil : over })
                .opacity(out ? 0.45 : 1).scaleEffect(out ? 0.94 : 1)
                .offset(y: top(i, entry.id))
                .zIndex(up ? 1 : 0)
                .animation(up ? nil : .spring(response: 0.3, dampingFraction: 0.84), value: top(i, entry.id))
                .transition(.opacity)
                .accessibilityElement(children: .combine).accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction { nav.choose(entry.route) }
                .accessibilityAction(named: "Move Up") { if i > 0 { layout.move(entry.id, to: i - 1, in: part) } }
                .accessibilityAction(named: "Move Down") { if i < entries.count - 1 { layout.move(entry.id, to: i + 1, in: part) } }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onChange(of: holding) { if !holding { finish() } }
    }

    private func sorting(_ entry: SidebarLayout.Entry, _ i: Int) -> some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .global)
            .updating($holding) { _, holding, _ in holding = true }
            .onChanged { value in
                if drag == nil { Haptics.lift(); drag = Drag(id: entry.id, from: i, way: 0, target: i, out: false) }
                guard var now = drag, now.id == entry.id else { return }
                now.way = value.translation.height
                let exact = top(i, entry.id) / step
                if abs(exact - CGFloat(now.target)) > 0.6 { now.target = min(max(Int(exact.rounded()), 0), entries.count - 1); Haptics.tick() }
                let out = value.location.x > width + 60
                if out != now.out { Haptics.tick(); (out ? NSCursor.disappearingItem : .arrow).set(); withAnimation(.smooth(duration: 0.2)) { drag = { var d = now; d.out = out; return d }() } } else { drag = now }
            }
    }

    private func finish() {
        guard let done = drag else { return }
        NSCursor.arrow.set()
        withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) {
            drag = nil
            if done.out { layout.show(done.id, false) } else if done.target != done.from { layout.move(done.id, to: done.target, in: part) }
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

struct SidebarSettings: View {
    private var layout: SidebarLayout { .shared }
    var body: some View {
        ForEach(SidebarLayout.Part.allCases) { part in
            let all = layout.all(part)
            if !all.isEmpty {
                Section(part.rawValue) {
                    ForEach(all) { entry in
                        Toggle(isOn: Binding(get: { layout.isShown(entry.id) }, set: { Haptics.tick(); layout.show(entry.id, $0) })) { SideLabel(entry.title, entry.symbol) }
                    }
                }
            }
        }
        Section { AskButton("Back to Standard…", Question(title: "Go back to the standard sidebar?", message: "Hidden entries come back, and the order is reset.", verb: "Back to Standard") { layout.reset() }).disabled(layout.isStandard) } footer: { Text("Drag entries in the sidebar to sort them, or out of it to hide them.") }
    }
}
