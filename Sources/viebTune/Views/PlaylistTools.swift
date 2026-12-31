import SwiftUI

// MARK: - Making new ones

/// What "+" offers wherever playlists are listed.
struct NewPlaylistItems: View {
    /// The folder a new one goes into.
    var folder: String?
    private var store: LibraryStore { .shared }
    private var nav: Navigator { .shared }
    var body: some View {
        let homes = store.client?.homes ?? []
        if homes.count > 1 { ForEach(homes) { home in Button("New Playlist on \(home.title)…", systemImage: "music.note.list") { nav.prompt = .newPlaylist([], on: home.id, folder: folder) } } }
        else { Button("New Playlist…", systemImage: "music.note.list") { nav.prompt = .newPlaylist([], folder: folder) } }
        Button("New Smart Playlist…", systemImage: "gearshape") { nav.playlistSheet = .newSmart(SmartRules(), name: "", folder: folder) }
        if folder == nil {
            Divider()
            Button("New Folder…", systemImage: "folder.badge.plus") { nav.prompt = .newFolder(nil) }
            Button("Import Playlist…", systemImage: "square.and.arrow.down") { nav.playlistSheet = .importing }
        }
    }
}

/// Turns what a filter or a search has found into a playlist: these songs, or whatever fits from now on.
struct SaveAsPlaylistItems: View {
    let name: String
    /// Nil: nothing a smart playlist could be told.
    let rules: SmartRules?
    let songs: () -> [Item]
    private var nav: Navigator { .shared }
    var body: some View {
        Button { let found = songs(); if found.isEmpty { LibraryStore.shared.notice = say("Your songs are still being read. Try again in a moment.") } else { nav.prompt = .newPlaylist(found, name: name) } } label: { Label { Text("New Playlist…"); Text("The songs that are there now") } icon: { Image(systemName: "music.note.list") } }
        if let rules { Button { nav.playlistSheet = .newSmart(rules, name: name) } label: { Label { Text("New Smart Playlist…"); Text("Always what fits, also later") } icon: { Image(systemName: "gearshape") } } }
    }
}

struct SaveAsPlaylistMenu: View {
    let name: String, rules: SmartRules?
    let songs: () -> [Item]
    var body: some View {
        Menu { SaveAsPlaylistItems(name: name, rules: rules, songs: songs) } label: { Label("Save as Playlist", systemImage: "text.badge.plus") }
            .buttonStyle(QuietButton(round: true, small: true)).labelStyle(.iconOnly).menuIndicator(.hidden).fixedSize()
            .disabled(!LibraryStore.shared.canEdit)
            .help("Make a playlist out of these").accessibilityLabel("Save as Playlist")
    }
}

/// "Move to Folder" in a playlist's menu.
struct PlaylistFolderMenu: View {
    let playlist: Item
    private var folders: PlaylistFolders { .shared }
    var body: some View {
        let home = folders.home(of: playlist.ratingKey)
        Menu("Move to Folder", systemImage: "folder") {
            Button("New Folder…", systemImage: "folder.badge.plus") { Navigator.shared.prompt = .newFolder(playlist) }
            if !folders.all.isEmpty {
                Divider()
                ForEach(folders.all) { folder in Toggle(folder.name, isOn: Binding(get: { home?.id == folder.id }, set: { on in Haptics.tick(); folders.put(playlist.ratingKey, in: on ? folder.id : nil) })) }
            }
            if home != nil { Divider(); Button("Take Out of the Folder", systemImage: "folder.badge.minus") { folders.put(playlist.ratingKey, in: nil) } }
        }
    }
}

/// What can be done with a folder.
struct FolderItems: View {
    let folder: PlaylistFolders.Folder
    private var nav: Navigator { .shared }
    var body: some View {
        NewPlaylistItems(folder: folder.id)
        Divider()
        Button("Rename…", systemImage: "pencil") { nav.prompt = .renameFolder(folder) }
        Button(role: .destructive) {
            nav.prompt = .ask(Question(title: say("Delete the folder “\(folder.name)”?"), message: say("The playlists in it stay."), verb: say("Delete Folder")) {
                nav.leave(.playlistFolder(id: folder.id)); PlaylistFolders.shared.remove(folder.id)
            })
        } label: { TrashLabel("Delete Folder…") }
    }
}

// MARK: - Folders on the page of playlists

/// A folder looks like one: four of its covers together.
struct FolderCovers: View {
    let covers: [String?]
    var radius: CGFloat = 10
    var body: some View {
        GeometryReader { geo in
            let gap = geo.size.width * 0.05, side = (geo.size.width - 3 * gap) / 2
            RoundedRectangle(cornerRadius: radius, style: .continuous).fill(.primary.opacity(0.09))
            ForEach(0..<4, id: \.self) { i in
                Group {
                    if i < covers.count { Artwork(path: covers[i], pixels: 200, shape: .rounded(radius * 0.55)) }
                    else { RoundedRectangle(cornerRadius: radius * 0.55, style: .continuous).fill(.primary.opacity(0.05)) }
                }
                .frame(width: side, height: side).offset(x: gap + CGFloat(i % 2) * (side + gap), y: gap + CGFloat(i / 2) * (side + gap))
            }
            if covers.isEmpty { Image(systemName: "folder").font(.system(size: geo.size.width * 0.28, weight: .light)).foregroundStyle(.secondary).frame(width: geo.size.width, height: geo.size.width) }
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// All folders, in the same grid or list as the playlists below them.
struct FolderShelf: View {
    @AppStorage("coverWidth") private var size = CoverSize.standard
    private var folders: PlaylistFolders { .shared }
    private func count(_ n: Int) -> String { n == 0 ? say("Nothing in it yet") : n == 1 ? say("1 playlist") : say("\(n) playlists") }

    var body: some View {
        if Navigator.shared.asList {
            VStack(spacing: 0) { ForEach(folders.all) { row($0) } }.padding(.horizontal, -rowInset)
        } else {
            LazyVGrid(columns: size.columns, alignment: .leading, spacing: size.rowSpacing) { ForEach(folders.all) { card($0) } }
        }
    }

    private func open(_ folder: PlaylistFolders.Folder) { Navigator.shared.open(.playlistFolder(id: folder.id)) }
    private func card(_ folder: PlaylistFolders.Folder) -> some View {
        let lists = folders.lists(in: folder)
        return Button { open(folder) } label: {
            VStack(alignment: .leading, spacing: 2) {
                FolderCovers(covers: lists.prefix(4).map(\.thumb)).padding(.bottom, 7)
                Text(folder.name).font(.scaled(size: 13, weight: .medium))
                Text(count(lists.count)).font(.scaled(size: 12)).foregroundStyle(.secondary)
            }
            .lineLimit(1).contentShape(Rectangle())
        }
        .buttonStyle(TilePress()).itemMenu { FolderItems(folder: folder) }
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
    }
    private func row(_ folder: PlaylistFolders.Folder) -> some View {
        let lists = folders.lists(in: folder)
        return Button { open(folder) } label: {
            HStack(spacing: 14) {
                FolderCovers(covers: lists.prefix(4).map(\.thumb), radius: 6).frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 1) {
                    Text(folder.name).fontWeight(.medium)
                    Text(count(lists.count)).font(.scaled(size: rowFont - 1.5)).foregroundStyle(.secondary)
                }
                .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.scaled(size: 11, weight: .semibold)).foregroundStyle(.tertiary)
            }
            .font(.scaled(size: rowFont)).padding(.horizontal, rowInset).frame(height: 58)
            .overlay(alignment: .bottom) { RowLine(hidden: false).padding(.leading, 58 + rowInset).padding(.trailing, rowInset) }
            .contentShape(Rectangle())
        }
        .buttonStyle(TilePress()).itemMenu { FolderItems(folder: folder) }
    }
}

// MARK: - Suggestions

/// Songs that would go well with a playlist, on a ground of their own below it: nobody should take them for a part of it.
struct PlaylistSuggestions: View {
    static let key = "suggestsSongs"
    let playlist: Item, tracks: [Item]
    @AppStorage(Self.key) private var isOn = true
    /// A few more than are shown, so another one moves up when one is added.
    @State private var pool: [Item]?
    @State private var isLoading = false
    /// Offered already: a refresh brings others.
    @State private var seen: Set<String> = []
    @State private var turns = 0.0
    private static let count = 5
    private var store: LibraryStore { .shared }

    var body: some View {
        if isOn, !tracks.isEmpty, !playlist.smart, store.canEdit {
            let there = Set(tracks.map(\.ratingKey)), shown = Array((pool ?? []).filter { !there.contains($0.ratingKey) }.prefix(Self.count))
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Suggestions").font(.scaled(size: 16, weight: .bold)).accessibilityAddTraits(.isHeader)
                        Text("Songs from your library that could go with it. They aren’t in the playlist.").font(.scaled(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Button { Haptics.tap(); withAnimation(.easeInOut(duration: 0.6)) { turns += 1 }; Task { await load() } } label: { Image(systemName: "arrow.clockwise").rotationEffect(.degrees(turns * 360)) }
                        .buttonStyle(SoftButton(small: true, round: true)).disabled(isLoading).help("Show other songs").accessibilityLabel("Refresh")
                    Menu {
                        Button("Turn Off Suggestions", systemImage: "eye.slash") {
                            withAnimation(.smooth(duration: 0.3)) { isOn = false }
                            store.tell(say("Suggestions are off. You find them in the settings under Playback."), offer: say("Undo")) { withAnimation(.smooth(duration: 0.3)) { isOn = true } }
                        }
                    } label: { Image(systemName: "ellipsis") }.menuIndicator(.hidden).buttonStyle(SoftButton(small: true, round: true)).fixedSize().accessibilityLabel("More")
                }
                .padding(.bottom, 4)
                ZStack(alignment: .top) {
                    if pool == nil { ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: CGFloat(Self.count) * SuggestionRow.height) }
                    else if shown.isEmpty { Text("Nothing more that fits right now.").font(.scaled(size: 13)).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 80) }
                    else {
                        VStack(spacing: 0) {
                            ForEach(shown) { song in
                                SuggestionRow(song: song) { play(song, shown) } add: { store.add([song], to: playlist); withAnimation(.smooth(duration: 0.35)) { pool?.removeAll { $0.ratingKey == song.ratingKey } } }
                                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                            }
                        }
                    }
                }
                .opacity(isLoading && pool != nil ? 0.4 : 1)
                .animation(.smooth(duration: 0.3), value: isLoading)
            }
            .padding(Platform.isTouch ? 14 : 18)
            .background(.primary.opacity(0.045), in: .rect(cornerRadius: 18, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.primary.opacity(0.07)) }
            .padding(.top, 12)
            // Only when somebody gets down to them.
            .onScrollVisibilityChange(threshold: 0.02) { if $0, pool == nil, !isLoading { Task { await load() } } }
            .transition(.opacity)
        }
    }

    private func play(_ song: Item, _ shown: [Item]) {
        if Player.shared.pressedAgain(song) { return }
        Player.shared.play(shown, startingAt: shown.firstIndex { $0.ratingKey == song.ratingKey }, shuffled: false, title: say("Suggestions for “\(playlist.title)”"))
    }

    private func load() async {
        guard !isLoading, let client = store.client else { return }
        isLoading = true
        defer { isLoading = false }
        let there = Set(tracks.map(\.ratingKey)), albums = store.albums ?? []
        var found: [Item] = []
        // A song each from different corners of the list, so it isn't all about the last one.
        for round in 0..<2 where found.count < Self.count * 2 {
            let seeds = Array(tracks.shuffled().prefix(4))
            let more = await Autoplay.similar(to: seeds, excluding: there.union(round == 0 ? seen : []), portion: .songs, client: client, albums: albums)
            found += more.filter { song in !there.contains(song.ratingKey) && !found.contains { $0.ratingKey == song.ratingKey } }
        }
        // The same song from another album is no suggestion.
        let titles = Set(tracks.map(Doubles.key))
        found.removeAll { titles.contains(Doubles.key($0)) }
        seen.formUnion(found.prefix(Self.count).map(\.ratingKey))
        withAnimation(.smooth(duration: 0.35)) { pool = found }
    }
}

private struct SuggestionRow: View {
    static let height: CGFloat = Platform.isTouch ? 56 : 48
    let song: Item
    let play: () -> Void, add: () -> Void
    @State private var hovering = false
    var body: some View {
        let isCurrent = Player.shared.track?.ratingKey == song.ratingKey
        HStack(spacing: 12) {
            Artwork(path: song.thumb, pixels: 96, shape: .rounded(5)).frame(width: 36, height: 36)
                .overlay { if isCurrent { RoundedRectangle(cornerRadius: 5).fill(.black.opacity(0.45)); SoundBars(playing: Player.shared.isPlaying && !Player.shared.isWaiting).frame(width: 15, height: 14).foregroundStyle(.white) } }
            VStack(alignment: .leading, spacing: 1) {
                Text(song.title)
                Text([song.artistName, song.albumName].filter { !$0.isEmpty }.joined(separator: " • ")).font(.scaled(size: rowFont - 1.5)).foregroundStyle(.secondary)
            }
            .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            Text(song.seconds.clock).foregroundStyle(.secondary).monospacedDigit()
            Button { Haptics.drop(); add() } label: { Image(systemName: "plus.circle").font(.scaled(size: Platform.isTouch ? 21 : 17)).frame(width: 34, height: Self.height).contentShape(Rectangle()) }
                .buttonStyle(.plain).foregroundStyle(hovering ? .primary : .secondary).help("Add to this playlist").accessibilityLabel("Add to this playlist")
        }
        .font(.scaled(size: rowFont)).frame(height: Self.height).contentShape(Rectangle())
        .pageHover { hovering = $0 }
        .onTapGesture(count: Platform.isTouch ? 1 : 2, perform: play)
        .itemMenu { Button("Play", systemImage: "play", action: play); ItemMenu(item: song) }
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton).accessibilityAction(.default, play).accessibilityAction(named: "Add to this playlist", add)
    }
}

// MARK: - Merging

/// Other playlists that go into this one, or all of them into a new one.
struct PlaylistMerger: View {
    let playlist: Item
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var chosen: [Item] = []
    @State private var once = true
    @State private var makesNew = false
    @State private var deletes = false
    @State private var name = ""
    @State private var asked: Question?
    private var store: LibraryStore { .shared }

    /// Songs can't go from one server's playlist to another's.
    private var home: Substring { playlist.ratingKey.prefix { $0 != "~" } }
    private var all: [Item] { SortOrder.title.sort((store.playlists ?? []).filter { $0.ratingKey != playlist.ratingKey && $0.ratingKey.prefix { $0 != "~" } == home }) }
    private var found: [Item] { text.isEmpty ? all : all.filter { $0.title.localizedStandardContains(text) } }
    private var isReady: Bool { !chosen.isEmpty && (!makesNew || LibraryStore.name(name) != nil) }

    private func press(_ list: Item) { Haptics.tick(); if chosen.contains(list) { chosen.removeAll { $0 == list } } else { chosen.append(list) } }
    private func merge() {
        guard isReady else { return }
        func run() { dismiss(); store.merge(chosen, into: playlist, as: makesNew ? LibraryStore.name(name) : nil, once: once, deleting: deletes) }
        let gone = chosen.filter { !$0.smart }
        guard deletes, !gone.isEmpty else { return run() }
        asked = Question(title: gone.count == 1 ? say("Delete “\(gone[0].title)” afterwards?") : say("Delete \(gone.count) playlists afterwards?"), message: say("They’re removed from your server, for all your devices. Their songs are in the merged playlist."), verb: say("Merge and Delete"), run: run)
    }
    private func sign(_ on: Bool) -> some View {
        Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.scaled(size: 19)).foregroundStyle(on ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary)).contentTransition(.symbolEffect(.replace))
    }

    @ViewBuilder private var choices: some View {
        Switch("Make a New Playlist", isOn: $makesNew.animation(.smooth(duration: 0.25)))
        if makesNew { TextField("Name", text: $name).autocorrectionDisabled() }
        Switch("Every Song Only Once", isOn: $once)
        Switch("Delete the Others Afterwards", isOn: $deletes)
    }

    var body: some View { frame.asks($asked).onAppear { name = playlist.title } }

    #if os(macOS)
    private var frame: some View {
        SheetFrame(title: say("Merge Into “\(playlist.title)”"), cancel: { dismiss() }, confirm: (say("Merge"), { merge() }), canConfirm: isReady) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(found) { list in
                        let on = chosen.contains(list)
                        SheetRow(cover: list.thumb, title: list.title, detail: list.holds ?? "", isOn: on) { press(list) } end: { hovering in sign(on).opacity(on || hovering ? 1 : 0.6) }
                    }
                }
                .padding(.horizontal, 10).padding(.bottom, 8)
            }
            .overlay { if found.isEmpty { if text.isEmpty { Text("There’s no other playlist here.").foregroundStyle(.secondary) } else { ContentUnavailableView.search(text: text) } } }
        } below: {
            VStack(spacing: 10) {
                SheetSearch(prompt: say("Search"), text: $text) { dismiss() }
                VStack(alignment: .leading, spacing: 10) { choices }.textFieldStyle(.roundedBorder).controlSize(.small).font(.system(size: 13)).padding(.horizontal, 2)
            }
        } extra: { if !chosen.isEmpty { Text("\(chosen.count) chosen").font(.system(size: 12)).foregroundStyle(.secondary).contentTransition(.numericText()) } }
    }
    #else
    private var frame: some View {
        NavigationStack {
            List {
                Section { choices }
                Section("Playlists") {
                    ForEach(found) { list in
                        let on = chosen.contains(list)
                        Button { press(list) } label: {
                            HStack(spacing: 12) {
                                Artwork(path: list.thumb, pixels: 120, shape: .rounded(6)).frame(width: 40, height: 40)
                                VStack(alignment: .leading, spacing: 1) { Text(list.title); Text(list.holds ?? "").font(.scaled(size: rowFont - 2)).foregroundStyle(.secondary) }.lineLimit(1)
                                Spacer(minLength: 0)
                                sign(on)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
            .searchable(text: $text, prompt: "Search").searchPresentationToolbarBehavior(.avoidHidingContent)
            .navigationTitle(say("Merge Into “\(playlist.title)”")).toolbarTitleDisplayMode(.inline).partSoftTop()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Merge") { merge() }.disabled(!isReady) }
            }
        }
    }
    #endif
}

// MARK: - Songs that are in it more than once

enum Doubles {
    struct Group: Identifiable { let id: Int; let songs: [Item] }
    static func key(_ song: Item) -> String { MergedClient.normal(song.title) + "|" + MergedClient.normal(song.artistName) }

    /// The same song again, or the same one from another album. A live version of another length is another song.
    static func find(_ songs: [Item]) -> [Group] {
        var groups: [[Item]] = [], places: [String: [Int]] = [:]
        for song in songs {
            let key = key(song)
            if let at = places[key]?.first(where: { groups[$0][0].ratingKey == song.ratingKey || abs(groups[$0][0].seconds - song.seconds) <= 8 }) { groups[at].append(song) }
            else { places[key, default: []].append(groups.count); groups.append([song]) }
        }
        return groups.enumerated().filter { $0.element.count > 1 }.map { Group(id: $0.offset, songs: $0.element) }
    }
}

struct DoublesSheet: View {
    let playlist: Item
    @Environment(\.dismiss) private var dismiss
    @State private var groups: [Doubles.Group]?
    /// Entries to be taken out, by their own number in the playlist.
    @State private var gone: Set<String> = []
    @State private var problem: String?
    private var store: LibraryStore { .shared }

    private func load() async {
        guard let client = store.client else { return }
        do {
            let songs = try await AnswerCache.$fresh.withValue(true) { try await client.tracks(ofPlaylist: playlist.ratingKey) }
            let found = await Task.detached { Doubles.find(songs) }.value
            groups = found; gone = Set(found.flatMap { $0.songs.dropFirst().map(\.id) })
        } catch is CancellationError {} catch { problem = error.localizedDescription }
    }
    private func remove() {
        let songs = (groups ?? []).flatMap(\.songs).filter { gone.contains($0.id) }
        dismiss()
        if !songs.isEmpty { store.remove(songs, from: playlist) }
    }
    private func press(_ song: Item) { Haptics.tick(); if gone.remove(song.id) == nil { gone.insert(song.id) } }

    private func row(_ song: Item) -> some View {
        let out = gone.contains(song.id)
        return Button { press(song) } label: {
            HStack(spacing: 12) {
                Artwork(path: song.thumb, pixels: 96, shape: .rounded(5)).frame(width: 36, height: 36).opacity(out ? 0.45 : 1)
                VStack(alignment: .leading, spacing: 1) {
                    Text(song.title).strikethrough(out)
                    Text([song.albumName, song.formatLabel].filter { !$0.isEmpty }.joined(separator: " • ")).font(.scaled(size: rowFont - 1.5)).foregroundStyle(.secondary)
                }
                .lineLimit(1).opacity(out ? 0.55 : 1)
                Spacer(minLength: 0)
                Text(song.seconds.clock).foregroundStyle(.secondary).monospacedDigit()
                Image(systemName: out ? "minus.circle.fill" : "checkmark.circle").font(.scaled(size: 18)).foregroundStyle(out ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary)).contentTransition(.symbolEffect(.replace))
            }
            .font(.scaled(size: rowFont)).padding(.vertical, 6).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityValue(out ? say("Is taken out") : say("Stays"))
    }
    @ViewBuilder private var nothing: some View {
        if let problem { Text(problem).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(40) }
        else if groups == nil { ProgressView().controlSize(.small) }
        else if groups?.isEmpty == true { ContentUnavailableView("No Doubles", systemImage: "checkmark.circle", description: Text("Every song is in there only once.")) }
    }
    private var hint: Text { Text("The same song twice, or once more from another album. The first one stays, press a song to change that.") }

    #if os(macOS)
    var body: some View {
        SheetFrame(title: say("Doubles in “\(playlist.title)”"), cancel: { dismiss() }, confirm: (gone.isEmpty ? say("Remove") : say("Remove \(songs(gone.count))"), { remove() }), canConfirm: !gone.isEmpty) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(groups ?? []) { group in
                        VStack(spacing: 0) { ForEach(group.songs) { row($0) } }
                            .padding(.horizontal, 12).padding(.vertical, 4).background(.primary.opacity(0.05), in: .rect(cornerRadius: 12, style: .continuous))
                    }
                }
                .padding(.horizontal, 20).padding(.vertical, 8)
            }
            .overlay { nothing }
        } below: { if groups?.isEmpty == false { hint.font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) } } extra: { EmptyView() }
            .task { await load() }
    }
    #else
    var body: some View {
        NavigationStack {
            List {
                ForEach(Array((groups ?? []).enumerated()), id: \.element.id) { i, group in
                    Section { ForEach(group.songs) { row($0) } } header: { if i == 0 { hint.textCase(nil).padding(.bottom, 6) } }
                }
            }
            .overlay { nothing }
            .navigationTitle("Doubles").toolbarTitleDisplayMode(.inline).partSoftTop()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Remove") { remove() }.disabled(gone.isEmpty) }
            }
        }
        .task { await load() }
    }
    #endif
}

// MARK: - A smooth order

/// Listens to every song, puts those that fit beside each other, and shows the result before anything is changed.
struct SmoothSheet: View {
    let playlist: Item
    @Environment(\.dismiss) private var dismiss
    @State private var before: [Item] = []
    @State private var after: [Item]?
    @State private var done = 0
    @State private var heard = 0
    @State private var problem: String?
    @State private var tempo: [String: Int] = [:]
    /// Nothing is loaded on mobile data.
    @State private var isGuess = false
    private var store: LibraryStore { .shared }

    private func work() async {
        guard let client = store.client else { return }
        do {
            let songs = try await AnswerCache.$fresh.withValue(true) { try await client.tracks(ofPlaylist: playlist.ratingKey) }
            guard songs.count > 2 else { problem = say("With so few songs there’s nothing to sort."); return }
            guard songs.count <= SmoothOrder.most else { problem = say("This works with up to \(SmoothOrder.most.formatted()) songs."); return }
            before = songs
            isGuess = Connection.shared.isMobile && songs.contains { !Player.shared.isHere($0) }
            // The same song may be in there twice.
            var files: [(name: String, item: AudioItem, length: Double)] = [], names: [String: String] = [:]
            for song in songs {
                guard let name = client.cacheName(for: song) else { continue }
                if names.values.contains(name) { names[song.id] = name; continue }
                names[song.id] = name
                if !isGuess || Player.shared.isHere(song), let file = Player.shared.file(of: song) { files.append((name, file, song.seconds)) }
            }
            let total = files.count
            var feels: [String: SongFeel] = [:]
            await withTaskGroup(of: (String, SongFeel?).self) { group in
                var next = files.makeIterator()
                func more() { if let file = next.next() { group.addTask { (file.name, await SongFeels.shared.listen(file.item, name: file.name, length: file.length)) } } }
                for _ in 0..<4 { more() }
                for await (name, feel) in group {
                    if Task.isCancelled { group.cancelAll(); break }
                    if let feel { feels[name] = feel; heard += 1 }
                    done += 1
                    share = Double(done) / Double(max(total, 1))
                    more()
                }
            }
            await SongFeels.shared.save()
            try Task.checkCancellation()
            let genres = MusicFilter.genresNow(songs)
            let known = songs.map { song in SmoothOrder.Song(item: song, feel: names[song.id].flatMap { feels[$0] }, genres: Set(genres(song))) }
            let result = await Task.detached(priority: .userInitiated) { SmoothOrder.sorted(known) }.value
            try Task.checkCancellation()
            for song in known { if let feel = song.feel, feel.tempo > 0 { tempo[song.item.id] = Int(feel.tempo.rounded()) } }
            withAnimation(.smooth(duration: 0.35)) { after = result }
        } catch is CancellationError {} catch { problem = error.localizedDescription }
    }
    @State private var share = 0.0

    private var story: Text {
        if after != nil {
            if heard == 0 { return Text("Sorted by genre, year and artist, as viebTune couldn’t listen to the songs. The first song stays first.") }
            return Text("Songs that sound alike follow each other now. The first song stays first, and you can undo this afterwards.")
        }
        return isGuess ? Text("On mobile data, viebTune only listens to songs that are on this \(Platform.device).") : Text("viebTune listens to half a minute of every song: how fast and how loud it is, and which notes are in it.")
    }
    @ViewBuilder private var content: some View {
        if let problem { Text(problem).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(40).frame(maxWidth: .infinity, maxHeight: .infinity) }
        else if let after {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(after.enumerated()), id: \.element.id) { i, song in
                        HStack(spacing: 10) {
                            Text("\(i + 1)").font(.scaled(size: rowFont - 1)).foregroundStyle(.secondary).monospacedDigit().frame(width: 30, alignment: .trailing)
                            SongLine(song: song, fact: tempo[song.id].map { say("\($0) BPM") })
                        }
                        .frame(height: Platform.isTouch ? 52 : 46)
                    }
                }
                .padding(.horizontal, 20).padding(.bottom, 20)
            }
        } else {
            VStack(spacing: 14) {
                ProgressView(value: share).progressViewStyle(.linear).frame(maxWidth: 260)
                Text(before.isEmpty ? say("Getting the songs…") : say("\(done) of \(before.count) songs")).font(.scaled(size: 13)).foregroundStyle(.secondary).monospacedDigit().contentTransition(.numericText())
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
    private func use() { guard let after else { return }; dismiss(); store.arrange(playlist, as: after, told: say("“\(playlist.title)” has a smooth order now")) }

    #if os(macOS)
    var body: some View {
        SheetFrame(title: say("Smooth Order"), cancel: { dismiss() }, confirm: (say("Use This Order"), { use() }), canConfirm: after != nil) { content } below: { story.font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) } extra: { EmptyView() }
            .task { await work() }
    }
    #else
    var body: some View {
        NavigationStack {
            content
                .safeAreaInset(edge: .top) { story.font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.horizontal, 24).padding(.vertical, 8) }
                .navigationTitle("Smooth Order").toolbarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("Use", systemImage: "checkmark") { use() }.disabled(after == nil) }
                }
        }
        .task { await work() }
    }
    #endif
}
