import SwiftUI
import UniformTypeIdentifiers

/// Folders come first and go by name; the rest is for the songs.
@MainActor private func arranged(_ items: [Item], by sorting: Sorting) -> [Item] {
    let folders = items.filter { $0.kind == .folder }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    return (sorting.order == .title && sorting.reversed ? folders.reversed() : sorting.order == .random ? sorting.sort(folders) : folders) + sorting.sort(items.filter { $0.kind != .folder }.sorted(by: Item.albumOrder))
}

/// Looks like a folder does on this device.
struct FolderIcon: View {
    var side: CGFloat = 20
    var body: some View {
        #if os(macOS)
        Image(nsImage: Self.icon).resizable().interpolation(.high).frame(width: side, height: side)
        #else
        Image(systemName: "folder.fill").font(.scaled(size: side * 0.8)).foregroundStyle(Color(red: 0.36, green: 0.7, blue: 0.95).gradient).frame(width: side, height: side)
        #endif
    }
    #if os(macOS)
    private static let icon = NSWorkspace.shared.icon(for: .folder)
    #endif
}

/// The server's folders, like in the Finder: a path to go back up, folders that open in place, columns to sort by.
struct FolderPage: View {
    let route: Route
    let title: String
    let items: [Item]

    @AppStorage("sort.folders") private var sorting = Sorting(.title)
    @AppStorage("foldersAsIcons") private var icons = false
    @Environment(\.found) private var find
    /// What's in the folders opened in place.
    @State private var inside: [String: [Item]] = [:]
    @State private var open: Set<String> = []
    @State private var selected: String?
    @State private var width: CGFloat = 800
    /// The way here, kept so it doesn't change while the page leaves.
    @State private var way: [(title: String, depth: Int)] = []
    @FocusState private var focused: Bool
    private var nav: Navigator { .shared }
    private var player: Player { .shared }

    private struct Entry: Identifiable {
        let id: String
        let item: Item
        let parents: [Item]
        /// The songs that play on after this one.
        let songs: [Item]
    }

    private func entries(_ items: [Item], _ parents: [Item] = []) -> [Entry] {
        let sorted = arranged(items, by: sorting), songs = sorted.filter { $0.kind == .track }, start = parents.map(\.id).joined(separator: "/")
        return sorted.flatMap { item -> [Entry] in
            let one = Entry(id: start + "/" + item.id, item: item, parents: parents, songs: songs)
            return [one] + (open.contains(item.id) && !icons ? entries(inside[item.id] ?? [], parents + [item]) : [])
        }
    }

    var body: some View {
        let found = find.isEmpty ? items : items.filter { $0.title.localizedStandardContains(find) }
        let shown = entries(found)
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    PageHeading(title)
                    bar
                    if items.isEmpty { Text("This folder is empty.").foregroundStyle(.secondary) }
                    else if shown.isEmpty { NothingFound(text: find) }
                    else if icons { grid(shown) }
                    else { list(shown) }
                }
                .pagePadding()
                .measuresWidth { width = $0 }
            }
            #if os(macOS)
            .focusable().focusEffectDisabled().focused($focused)
            .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow, .return]) { press in key(press, shown, reader) ? .handled : .ignored }
            #endif
        }
        .onAppear {
            guard way.isEmpty else { return }
            let here = nav.path.lastIndex(of: route).map { $0 + 1 } ?? 0
            var all: [(String, Int)] = []
            if case .folder = nav.sectionRoute { all.append((say("Folders"), 0)) }
            for (i, one) in nav.path.prefix(here).enumerated() { if case .folder(_, let title) = one { all.append((title, i + 1)) } }
            way = all
        }
    }

    // MARK: The way here, and how it's shown

    private var bar: some View {
        HStack(spacing: 8) {
            if way.count > 1 {
                PartFadingRow {
                    HStack(spacing: 5) {
                        ForEach(Array(way.enumerated()), id: \.offset) { i, step in
                            if i > 0 { Image(systemName: "chevron.right").font(.scaled(size: 9, weight: .semibold)).foregroundStyle(.tertiary) }
                            let last = i == way.count - 1
                            Button { if !last { nav.path = Array(nav.path.prefix(step.depth)) } } label: {
                                HStack(spacing: 5) { FolderIcon(side: 15); Text(step.title).lineLimit(1) }
                                    .foregroundStyle(last ? .primary : .secondary).frame(height: 28).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .defaultScrollAnchor(.trailing, for: .initialOffset).defaultScrollAnchor(.leading, for: .alignment)
                .font(.scaled(size: 13))
            } else { Text(count).font(.scaled(size: 13)).foregroundStyle(.secondary) }
            Spacer(minLength: 8)
            SortMenu(sorting: $sorting, options: [.title, .album, .artist, .plays, .played, .added, .quality, .length, .random])
            Button { Haptics.tick(); withAnimation(.smooth(duration: 0.25)) { icons.toggle() } } label: { Image(systemName: icons ? "list.bullet" : "square.grid.2x2").contentTransition(.symbolEffect(.replace)) }
                .buttonStyle(QuietButton(round: true, small: true)).help(icons ? "Show as list" : "Show as icons").accessibilityLabel(icons ? "Show as List" : "Show as Icons")
        }
    }

    private var count: String {
        let folders = items.count { $0.kind == .folder }, songs = items.count - folders
        return [folders > 0 ? folders == 1 ? say("1 folder") : say("\(folders) folders") : "", songs > 0 ? songs == 1 ? say("1 song") : say("\(songs) songs") : ""].filter { !$0.isEmpty }.joined(separator: " • ")
    }

    // MARK: List

    private var showsArtist: Bool { width > 720 }
    private var showsKind: Bool { width > 520 }

    private func column(_ title: String, _ by: SortOrder, _ alignment: Alignment) -> some View {
        Button { Haptics.tick(); withAnimation(.smooth(duration: 0.25)) { sorting.press(by) } } label: {
            HStack(spacing: 4) {
                Text(title)
                if sorting.order == by { Image(systemName: "chevron.up").font(.scaled(size: 8, weight: .bold)).rotationEffect(.degrees(sorting.reversed ? 180 : 0)) }
            }
            .frame(maxWidth: .infinity, alignment: alignment).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func list(_ shown: [Entry]) -> some View {
        LazyVStack(spacing: 0) {
            #if os(macOS)
            HStack(spacing: 12) {
                column(say("Name"), .title, .leading).padding(.leading, 18)
                if showsArtist { column(say("Artist"), .artist, .leading).frame(width: width * 0.24) }
                if showsKind { column(say("Quality"), .quality, .leading).frame(width: 120) }
                column(say("Length"), .length, .trailing).frame(width: 60)
            }
            .font(.scaled(size: 11, weight: .medium)).foregroundStyle(.secondary).padding(.horizontal, 10).frame(height: 24)
            #endif
            ForEach(Array(shown.enumerated()), id: \.element.id) { i, entry in row(entry, striped: i % 2 == 0).id(entry.id).transition(.opacity) }
        }
        .padding(.horizontal, -rowInset)
    }

    private func row(_ entry: Entry, striped: Bool) -> some View {
        let item = entry.item, isFolder = item.kind == .folder, isCurrent = !isFolder && player.track?.ratingKey == item.ratingKey
        return HStack(spacing: 12) {
            HStack(spacing: 8) {
                #if os(macOS)
                Group {
                    if isFolder {
                        Button { toggle(item) } label: {
                            Image(systemName: "chevron.right").font(.scaled(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                                .rotationEffect(.degrees(open.contains(item.id) ? 90 : 0)).frame(width: 14, height: 26).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityLabel(open.contains(item.id) ? "Close" : "Show contents")
                    } else { Color.clear }
                }
                .frame(width: 10)
                #endif
                icon(item, isCurrent, Platform.name == "iOS" ? 34 : 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title).fontWeight(isCurrent ? .semibold : .regular).lineLimit(1)
                    #if os(iOS)
                    if !isFolder, !item.artistName.isEmpty { Text(item.artistName).font(.scaled(size: rowFont - 2)).foregroundStyle(.secondary).lineLimit(1) }
                    #endif
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, CGFloat(entry.parents.count) * 20)
            .frame(maxWidth: .infinity, alignment: .leading)
            #if os(macOS)
            if showsArtist { Text(item.artistName).lineLimit(1).foregroundStyle(.secondary).frame(width: width * 0.24, alignment: .leading) }
            if showsKind { Text(isFolder ? "–" : AlbumQuality.label(item) ?? item.formatLabel).foregroundStyle(isFolder ? .tertiary : .secondary).lineLimit(1).frame(width: 120, alignment: .leading) }
            Text(isFolder ? "–" : item.seconds.clock).monospacedDigit().foregroundStyle(isFolder ? .tertiary : .secondary).frame(width: 60, alignment: .trailing)
            #else
            if isFolder { Image(systemName: "chevron.right").font(.scaled(size: 12, weight: .semibold)).foregroundStyle(.tertiary) }
            else { Text(item.seconds.clock).monospacedDigit().foregroundStyle(.secondary) }
            #endif
        }
        .font(.scaled(size: rowFont))
        .padding(.horizontal, 10)
        #if os(macOS)
        .frame(height: 30)
        #else
        .frame(height: 54)
        #endif
        .background(.primary.opacity(selected == entry.id ? 0.16 : striped ? 0.045 : 0), in: .rect(cornerRadius: 8, style: .continuous))
        .modifier(Behaviour(entry: entry.item, choose: { choose(entry) }, run: { run(entry) }))
        .modifier(RowSwipes(item: item))
    }

    @ViewBuilder private func icon(_ item: Item, _ isCurrent: Bool, _ side: CGFloat) -> some View {
        if item.kind == .folder { FolderIcon(side: side) }
        else if isCurrent { SoundBars(playing: player.isPlaying && !player.isWaiting).frame(width: min(side, 24) * 0.8, height: min(side, 24) * 0.7).frame(width: side, height: side) }
        else { Artwork(path: item.thumb, pixels: side > 40 ? 240 : 96, shape: .rounded(side > 40 ? 8 : 4)).frame(width: side, height: side) }
    }

    // MARK: Icons

    private func grid(_ shown: [Entry]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104, maximum: 140), spacing: 10, alignment: .top)], spacing: 14) {
            ForEach(shown) { entry in
                VStack(spacing: 6) {
                    icon(entry.item, player.track?.ratingKey == entry.item.ratingKey && entry.item.kind == .track, entry.item.kind == .folder ? 76 : 64).frame(height: 76)
                    Text(entry.item.title).font(.scaled(size: 12)).lineLimit(2).multilineTextAlignment(.center)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                }
                .padding(6).frame(maxWidth: .infinity)
                .background(.primary.opacity(selected == entry.id ? 0.12 : 0), in: .rect(cornerRadius: 12, style: .continuous))
                .id(entry.id)
                .modifier(Behaviour(entry: entry.item, choose: { choose(entry) }, run: { run(entry) }))
            }
        }
    }

    // MARK: What happens

    /// Mac: a click selects, a double click opens, as in the Finder. Touch: a tap opens.
    private struct Behaviour: ViewModifier {
        let entry: Item
        let choose: () -> Void, run: () -> Void
        func body(content: Content) -> some View {
            content
                .contentShape(Rectangle())
                #if os(macOS)
                .onTapGesture(count: 2, perform: run)
                .simultaneousGesture(TapGesture().onEnded(choose))
                #else
                .onTapGesture { run() }
                #endif
                .contextMenu { if entry.kind == .folder { FolderMenu(folder: entry, open: run) } else { Button("Play", systemImage: "play", action: run); FadeInItem(play: run); MixItem(song: entry); ItemMenu(item: entry) } }
                .modifier(Draggable(list: nil, id: entry.ratingKey, key: entry.ratingKey, isTouched: entry.kind == .track))
                .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton).accessibilityAction(.default, run)
        }
    }

    private func choose(_ entry: Entry) { selected = entry.id; focused = true }

    private func run(_ entry: Entry) {
        if entry.item.kind == .folder {
            // With the folders in between, so going back leads through them.
            let all = (entry.parents + [entry.item]).compactMap(Route.init)
            if all.count == 1 { nav.open(all[0]) } else { Haptics.tap(); nav.path.append(contentsOf: all) }
        } else if !player.pressedAgain(entry.item) {
            player.play(entry.songs, startingAt: entry.songs.firstIndex(of: entry.item), title: entry.parents.last?.title ?? title)
        }
    }

    private func toggle(_ folder: Item, _ on: Bool? = nil) {
        let on = on ?? !open.contains(folder.id)
        guard on else { withAnimation(.smooth(duration: 0.25)) { _ = open.remove(folder.id) }; return }
        Task {
            if inside[folder.id] == nil {
                guard let client = LibraryStore.shared.client, let library = LibraryStore.shared.library?.id, case .folder(let id, _) = Route(folder) else { return }
                do { inside[folder.id] = try await client.folder(library, parent: id) } catch { LibraryStore.shared.notice = error.localizedDescription; return }
            }
            withAnimation(.smooth(duration: 0.25)) { _ = open.insert(folder.id) }
        }
    }

    #if os(macOS)
    private func key(_ press: KeyPress, _ shown: [Entry], _ reader: ScrollViewProxy) -> Bool {
        let at = shown.firstIndex { $0.id == selected }
        func go(_ i: Int) { guard shown.indices.contains(i) else { return }; selected = shown[i].id; reader.scrollTo(shown[i].id) }
        let perRow = icons ? max(1, Int((width + 10) / 114)) : 1
        switch press.key {
        case .upArrow:
            if press.modifiers.contains(.command) { nav.back() } else { go((at ?? shown.count) - perRow) }
        case .downArrow:
            if press.modifiers.contains(.command) { if let at { run(shown[at]) } } else { go(at.map { $0 + perRow } ?? 0) }
        case .leftArrow:
            guard let at else { return false }
            if icons { go(at - 1) } else if open.contains(shown[at].item.id) { toggle(shown[at].item, false) }
            else if let parent = shown[at].parents.last, let i = shown.firstIndex(where: { $0.item.id == parent.id }) { go(i) }
        case .rightArrow:
            guard let at else { return false }
            if icons { go(at + 1) } else if shown[at].item.kind == .folder { toggle(shown[at].item, true) }
        default:
            guard let at else { return false }
            run(shown[at])
        }
        return true
    }
    #endif
}

private struct FolderMenu: View {
    let folder: Item
    let open: () -> Void
    private func tracks(_ action: @escaping ([Item]) -> Void) {
        Task {
            do {
                let all = try await LibraryStore.shared.tracks(for: folder)
                if all.isEmpty { LibraryStore.shared.notice = say("There are no songs in “\(folder.title)”.") } else { action(all) }
            } catch { LibraryStore.shared.notice = error.localizedDescription }
        }
    }
    var body: some View {
        Button("Open", systemImage: "folder", action: open)
        Divider()
        Button("Play", systemImage: "play") { tracks { Player.shared.play($0, shuffled: false, title: folder.title) } }
        Button("Shuffle", systemImage: "shuffle") { tracks { Player.shared.play($0, shuffled: true, title: folder.title) } }
        Divider()
        Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") { tracks { Player.shared.playNext($0) } }
        Button("Add to Queue", systemImage: "text.append") { tracks { Player.shared.addToQueue($0) } }
    }
}
