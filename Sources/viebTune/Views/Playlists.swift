import SwiftUI

/// What can be opened for a playlist, over whatever page is there.
enum PlaylistSheet: Identifiable {
    case edit(Item), fill(Item)
    /// Which one these songs should go to.
    case choose([Item])
    /// One that fills itself: a new one that begins with these rules, or the rules of one that's there.
    case newSmart(SmartRules, name: String, folder: String? = nil), smart(Item)
    /// Others that should go into it, and songs that are in it more than once.
    case merge(Item), doubles(Item)
    /// Another order, by how the songs sound.
    case smooth(Item)
    /// To a file. Nil: the whole library.
    case export([Item]?), importing, pins
    var id: String {
        switch self {
        case .edit(let p): "edit" + p.id
        case .fill(let p): "fill" + p.id
        case .choose: "choose"
        case .newSmart: "newSmart"
        case .smart(let p): "smart" + p.id
        case .merge(let p): "merge" + p.id
        case .doubles(let p): "doubles" + p.id
        case .smooth(let p): "smooth" + p.id
        case .export: "export"
        case .importing: "import"
        case .pins: "pins"
        }
    }
    /// In a window of its own. The ones with little in them are lower.
    var height: CGFloat { if case .export(let lists) = self { lists == nil ? 600 : 430 } else { 640 } }
    /// The one that fits it.
    static func editor(of item: Item) -> PlaylistSheet { item.smart && item.kind == .playlist ? .smart(item) : .edit(item) }
}

struct PlaylistSheets: ViewModifier {
    var active = true
    @Bindable private var nav = Navigator.shared
    func body(content: Content) -> some View {
        content.sheet(item: Binding(get: { active ? nav.playlistSheet : nil }, set: { if active { nav.playlistSheet = $0 } })) { sheet in
            Group {
                switch sheet {
                case .edit(let playlist): PlaylistEditor(playlist: playlist)
                case .fill(let playlist): SongPicker(playlist: playlist)
                case .choose(let tracks): PlaylistChooser(tracks: tracks)
                case .newSmart(let rules, let name, let folder): SmartEditor(playlist: nil, rules: rules, name: name, folder: folder)
                case .smart(let playlist): SmartEditor(playlist: playlist)
                case .merge(let playlist): PlaylistMerger(playlist: playlist)
                case .doubles(let playlist): DoublesSheet(playlist: playlist)
                case .smooth(let playlist): SmoothSheet(playlist: playlist)
                case .export(let lists): ExportSheet(lists: lists)
                case .importing: ImportSheet()
                case .pins: PinsSheet()
                }
            }
            #if os(macOS)
            .frame(width: 540, height: sheet.height)
            #endif
        }
    }
}

/// "+" wherever playlists are listed. With several servers it asks where the new one should live.
struct NewPlaylistButton: View {
    /// With its name beside it.
    var isWide = false
    var folder: String?
    private var store: LibraryStore { .shared }

    var body: some View {
        Menu { NewPlaylistItems(folder: folder) } label: { label }.menuIndicator(.hidden)
        .buttonStyle(QuietButton(round: !isWide, small: !isWide)).fixedSize()
        .disabled(!store.canEdit)
        .help("New playlist").accessibilityLabel("New Playlist")
    }
    @ViewBuilder private var label: some View { if isWide { Label("New Playlist", systemImage: "plus") } else { Image(systemName: "plus") } }
}

/// The part of the menu that puts songs into a playlist: the ones used last first, and all of them in a sheet once there are many.
struct AddToPlaylistMenu: View {
    /// What the menu is about: playlists that have it already carry a check mark.
    var items: [Item] = []
    let withTracks: (@escaping ([Item]) -> Void) -> Void
    private var store: LibraryStore { .shared }
    private var nav: Navigator { .shared }

    var body: some View {
        Menu("Add to Playlist", systemImage: "text.badge.plus") {
            let all = (store.playlists ?? []).filter { list in !list.smart && !(items.count == 1 && items[0].ratingKey == list.ratingKey) }
            let recent = store.recentPlaylists.compactMap { id in all.first { $0.ratingKey == id } }
            let shown = all.count <= 12 ? all : Array((recent + all.filter { !recent.contains($0) }).prefix(8))
            Button("New Playlist…", systemImage: "plus") { withTracks { nav.prompt = .newPlaylist($0) } }
            Divider()
            ForEach(shown) { target in Listed(title: target.listed, share: ListMembers.shared.share(of: items, in: target)) { withTracks { store.add($0, to: target) } } }
            if shown.count < all.count {
                Divider()
                Button("All \(all.count) Playlists…", systemImage: "music.note.list") { withTracks { nav.playlistSheet = .choose($0) } }
            }
        }
        .disabled(!store.canEdit)
    }
}

/// A playlist or collection in a menu: with a check mark if everything is in it already, with a dash if some of it is.
struct Listed: View {
    let title: String, share: ListMembers.Share
    let add: () -> Void
    var body: some View {
        // Choosing it always adds. What's in it already is said then.
        Toggle(title, sources: [Binding(get: { share != .none }, set: { _ in add() }), Binding(get: { share == .all }, set: { _ in })], isOn: \.self)
    }
}

extension Item {
    /// With its server behind it, where there are several.
    var listed: String { parentTitle.map { "\(title) (\($0))" } ?? title }
}

private struct PlaylistChooser: View {
    let tracks: [Item]
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    private var store: LibraryStore { .shared }

    var body: some View {
        let all = SortOrder.title.sort((store.playlists ?? []).filter { !$0.smart }), found = text.isEmpty ? all : all.filter { $0.listed.localizedStandardContains(text) }
        let recent = text.isEmpty ? store.recentPlaylists.prefix(4).compactMap { id in all.first { $0.ratingKey == id } } : []
        #if os(macOS)
        SheetFrame(title: tracks.count == 1 ? say("Add Song to Playlist") : say("Add \(tracks.count) Songs to Playlist"), cancel: { dismiss() }) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if !recent.isEmpty { SheetHeading("Used Last"); choices(recent); SheetHeading("All Playlists").padding(.top, 8) }
                    choices(found)
                }
                .padding(.horizontal, 10).padding(.bottom, 8)
            }
            .overlay { if found.isEmpty { ContentUnavailableView.search(text: text) } }
        } below: { SheetSearch(prompt: say("Search"), text: $text) { dismiss() } } extra: {
            Button("New Playlist", systemImage: "plus", action: new).buttonStyle(QuietButton())
        }
        #else
        NavigationStack {
            List {
                if !recent.isEmpty { Section("Used Last") { rows(recent) } }
                Section(recent.isEmpty ? "" : "All Playlists") { rows(found) }
            }
            .overlay { if found.isEmpty { ContentUnavailableView.search(text: text) } }
            .searchable(text: $text, prompt: "Search")
            .navigationTitle(tracks.count == 1 ? "Add Song to Playlist" : "Add \(tracks.count) Songs to Playlist")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { Button("New Playlist", systemImage: "plus", action: new) }
            }
            .toolbarTitleDisplayMode(.inline).partSoftTop()
        }
        #endif
    }

    private func new() { dismiss(); after { Navigator.shared.prompt = .newPlaylist(tracks) } }

    #if os(macOS)
    private func choices(_ playlists: [Item]) -> some View {
        ForEach(playlists) { target in
            SheetRow(cover: target.thumb, title: target.title, detail: [target.holds, target.parentTitle].compactMap { $0 }.joined(separator: " • ")) { dismiss(); after { store.add(tracks, to: target) } } end: { hovering in
                let share = ListMembers.shared.share(of: tracks, in: target)
                if share != .none { Text(share == .all ? "Already in it" : "Partly in it").font(.system(size: 11.5)).foregroundStyle(.secondary) }
                Image(systemName: "plus").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary).opacity(hovering ? 1 : 0)
            }
        }
    }
    #else
    private func rows(_ playlists: [Item]) -> some View {
        ForEach(playlists) { target in
            Button { Haptics.tap(); dismiss(); after { store.add(tracks, to: target) } } label: {
                HStack(spacing: 12) {
                    Artwork(path: target.thumb, pixels: 120, shape: .rounded(6)).frame(width: 40, height: 40)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(target.title)
                        Text([target.holds, target.parentTitle].compactMap { $0 }.joined(separator: " • ")).font(.scaled(size: rowFont - 2)).foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                    let share = ListMembers.shared.share(of: tracks, in: target)
                    if share != .none { Image(systemName: share == .all ? "checkmark" : "minus").font(.body.weight(.semibold)).foregroundStyle(.secondary).accessibilityLabel(share == .all ? "Already in it" : "Partly in it") }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
    #endif
}

/// A question can only come up once the sheet is gone.
@MainActor private func after(_ action: @escaping @MainActor () -> Void) { Task { try? await Task.sleep(for: .milliseconds(450)); action() } }

/// Name, description, picture and order of a playlist or a collection, and what's in it. Nothing is changed before Done.
struct PlaylistEditor: View {
    let playlist: Item
    private struct Row: Identifiable, Equatable { let id: String; let track: Item }
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var text: String
    @State private var before: [Row]?
    @State private var rows: [Row] = []
    @State private var chosen = Set<String>()
    @State private var problem: String?
    @State private var isSaving = false
    @State private var asked: Question?
    @State private var picture = LibraryStore.PictureChange.none
    @FocusState private var naming: Bool
    private var store: LibraryStore { .shared }

    init(playlist: Item) { self.playlist = playlist; _name = State(initialValue: playlist.title); _text = State(initialValue: playlist.summary ?? "") }

    private var isCollection: Bool { playlist.kind == .collection }
    /// What's in a smart one is up to its rules.
    private var canRemove: Bool { !playlist.smart }
    private var canSort: Bool { canRemove && (!isCollection || store.client?.canSort(collection: playlist.ratingKey) == true) }
    private var isChanged: Bool { LibraryStore.name(name) ?? playlist.title != playlist.title || text != playlist.summary ?? "" || (before != nil && rows != before) || picture != .none }
    private func count(_ n: Int) -> String { !isCollection ? songs(n) : playlist.subtype == "artist" ? artists(n) : albums(n) }
    private var hint: String? {
        if canSort, rows.count > 1 { return isCollection ? say("Drag to change the order.") : say("Drag songs to change their order.") }
        if isCollection, canRemove, before != nil, rows.count > 1 { return say("Your server sorts what’s in it by itself.") }
        return nil
    }
    private var nothing: String { before?.isEmpty == true ? say("Nothing in it yet.") : isCollection ? say("Everything is taken out. The music itself stays.") : say("All songs are taken out. The music itself stays.") }
    private var title: String { isCollection ? say("Edit Collection") : say("Edit Playlist") }

    var body: some View {
        frame
            .interactiveDismissDisabled(isChanged || isSaving)
            .asks($asked)
            .task { await load() }
    }

    private var head: some View { PlaylistHead(now: playlist.thumb, isOwn: playlist.hasOwnPicture, name: $name, text: $text, picture: $picture, naming: $naming) }

    #if os(macOS)
    private var frame: some View {
        SheetFrame(title: title, cancel: { cancel() }, confirm: (say("Done"), { save() }), canConfirm: !isSaving && LibraryStore.name(name) != nil && (before != nil || isChanged)) {
            List(selection: $chosen) {
                ForEach(rows) { row in line(row.track).padding(.vertical, 3).tag(row.id).listRowSeparator(.hidden) }
                    .onMove(perform: canSort ? move : nil)
                    .onDelete(perform: canRemove ? { rows.remove(atOffsets: $0); Haptics.tick() } : nil)
            }
            .scrollContentBackground(.hidden).contentMargins(.horizontal, 11, for: .scrollContent)
            .onDeleteCommand { remove() }
            .overlay {
                if before == nil {
                    if let problem { VStack(spacing: 12) { Text(problem).foregroundStyle(.secondary).multilineTextAlignment(.center); Button("Try Again") { self.problem = nil; Task { await load() } }.buttonStyle(QuietButton()) }.padding(40) } else { ProgressView().controlSize(.small) }
                } else if rows.isEmpty { Text(nothing).foregroundStyle(.secondary) }
            }
        } below: {
            VStack(alignment: .leading, spacing: 10) {
                head
                if let problem, before != nil { Text(problem).font(.system(size: 12)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
                else if let hint { Text(hint).font(.system(size: 12)).foregroundStyle(.secondary) }
            }
        } extra: {
            if isSaving { ProgressView().controlSize(.small) }
            else if !chosen.isEmpty, canRemove { Button("Remove \(chosen.count > 1 || isCollection ? count(chosen.count) : say("Song"))", systemImage: "minus.circle") { remove() }.buttonStyle(QuietButton()) }
            else if !rows.isEmpty { Text(count(rows.count)).font(.system(size: 12)).foregroundStyle(.secondary) }
        }
        .disabled(isSaving)
    }
    #else
    private var frame: some View {
        NavigationStack {
            List(selection: $chosen) {
                Section { head.selectionDisabled().listRowInsets(EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14)) }
                if let problem, before == nil {
                    Section { VStack(spacing: 12) { Text(problem).foregroundStyle(.secondary).multilineTextAlignment(.center); Button("Try Again") { self.problem = nil; Task { await load() } } }.frame(maxWidth: .infinity).padding(.vertical, 40) }
                } else if before == nil {
                    Section { ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40) }
                } else {
                    Section {
                        ForEach(rows) { row in line(row.track).tag(row.id) }
                            .onMove(perform: canSort ? move : nil)
                            .onDelete(perform: canRemove ? { rows.remove(atOffsets: $0); Haptics.tick() } : nil)
                    } header: { Text(count(rows.count)) } footer: {
                        if let problem { Text(problem).foregroundStyle(.red) }
                        else if rows.isEmpty { Text(nothing) }
                        else if !canSort, let hint { Text(hint) }
                    }
                }
            }
            .environment(\.editMode, .constant(canRemove ? .active : .inactive))
            .toolbarTitleDisplayMode(.inline).partSoftTop()
            .scrollDismissesKeyboard(.immediately)
            .navigationTitle(title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { cancel() }.disabled(isSaving) }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving { ProgressView().controlSize(.small) } else { Button("Done") { save() }.disabled(LibraryStore.name(name) == nil || (before == nil && !isChanged)) }
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    if !chosen.isEmpty, canRemove { Spacer(); Button("Remove \(count(chosen.count))", role: .destructive) { remove() }.tint(.red); Spacer() }
                }
            }
            .disabled(isSaving)
        }
    }
    #endif

    private func line(_ item: Item) -> some View {
        HStack(spacing: 12) {
            Artwork(path: item.thumb, pixels: 96, shape: item.kind == .artist ? .circle : .rounded(5), symbol: item.kind == .artist ? "music.microphone" : "music.note").frame(width: 36, height: 36)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                if !item.artistName.isEmpty { Text(item.artistName).font(.scaled(size: rowFont - 1.5)).foregroundStyle(.secondary) }
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            // On a phone, the title needs the room.
            if Platform.device != "iPhone" { Text(item.kind == .track ? item.seconds.clock : item.year.map(String.init) ?? "").foregroundStyle(.secondary).monospacedDigit() }
        }
        .font(.scaled(size: rowFont))
        .accessibilityElement(children: .combine)
    }

    private func fetch() async throws -> [Item] {
        guard let client = store.client else { return [] }
        return try await AnswerCache.$fresh.withValue(true) { isCollection ? try await client.collectionItems(playlist.ratingKey) : try await client.tracks(ofPlaylist: playlist.ratingKey) }
    }

    /// Always asked for afresh: what's sorted here has to be what's there.
    private func load() async {
        guard before == nil, store.client != nil else { return }
        do {
            let tracks = try await fetch()
            // Every entry of a playlist has its own number, a song that's in it twice has two.
            var seen: [String: Int] = [:]
            rows = tracks.map { track in let n = seen[track.id, default: 0]; seen[track.id] = n + 1; return Row(id: n == 0 ? track.id : "\(track.id) \(n)", track: track) }
            before = rows; problem = nil
        } catch is CancellationError {} catch { problem = error.localizedDescription }
    }

    private func move(_ from: IndexSet, _ to: Int) { rows.move(fromOffsets: from, toOffset: to); Haptics.drop() }
    private func remove() {
        guard canRemove else { return }
        Haptics.tick()
        withAnimation { rows.removeAll { chosen.contains($0.id) }; chosen = [] }
    }

    private func cancel() {
        guard isChanged else { return dismiss() }
        asked = Question(title: say("Discard your changes?"), message: say("“\(playlist.title)” stays the way it was."), verb: say("Discard")) { dismiss() }
    }

    private func save() {
        guard isChanged else { return dismiss() }
        isSaving = true; problem = nil
        Task {
            let worked = await store.edit(playlist, title: name, text: text, from: (before ?? []).map(\.track), to: rows.map(\.track), picture: picture)
            isSaving = false
            if worked { Haptics.drop(); dismiss() } else {
                problem = store.notice ?? say("That didn’t work.")
                // Some of it may have arrived: go on from what's there now, with what you wanted still in the list.
                if let now = try? await fetch(), !now.isEmpty { before = now.map { Row(id: $0.id, track: $0) } }
            }
        }
    }
}

/// All songs with a search field. What you tap is collected and goes into the playlist with Done.
struct SongPicker: View {
    let playlist: Item
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var shown: [Item]?
    @State private var chosen: [Item] = []
    @State private var there = Set<String>()
    @State private var asked: Question?
    private var store: LibraryStore { .shared }
    private var index: SongIndex { .shared }

    var body: some View {
        frame
            .interactiveDismissDisabled(!chosen.isEmpty)
            .asks($asked)
            .task(id: "\(index.revision)|\(text)") { await look() }
            .task { there = Set(((try? await store.client?.tracks(ofPlaylist: playlist.ratingKey)) ?? []).map(\.ratingKey)) }
    }

    private func press(_ song: Item, _ on: Bool) {
        Haptics.tick()
        if on { chosen.removeAll { $0.ratingKey == song.ratingKey } } else { chosen.append(song) }
    }
    private func cancel() {
        guard chosen.count > 1 else { return dismiss() }
        asked = Question(title: say("Discard your choice?"), message: say("None of the \(chosen.count) songs is added."), verb: say("Discard")) { dismiss() }
    }
    private func add() { let songs = chosen; dismiss(); store.put(songs, in: playlist) }
    private func detail(_ song: Item) -> String { [song.artistName, there.contains(song.ratingKey) ? say("in the playlist") : song.albumName].filter { !$0.isEmpty }.joined(separator: " • ") }
    private func sign(_ on: Bool) -> some View {
        Image(systemName: on ? "checkmark.circle.fill" : "plus.circle").font(.scaled(size: 20)).foregroundStyle(on ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary)).contentTransition(.symbolEffect(.replace))
    }
    @ViewBuilder private var nothing: some View {
        if shown == nil { ProgressView() }
        else if shown?.isEmpty == true { if text.isEmpty { ContentUnavailableView("Find Songs", systemImage: "magnifyingglass", description: Text("Search for songs, artists or albums.")) } else { ContentUnavailableView.search(text: text) } }
    }

    #if os(macOS)
    private var frame: some View {
        let picked = Set(chosen.map(\.ratingKey))
        return SheetFrame(title: say("Add to “\(playlist.title)”"), cancel: { cancel() }, confirm: (say("Add"), { add() }), canConfirm: !chosen.isEmpty) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if text.isEmpty, shown?.isEmpty == false { SheetHeading("Played Last") }
                    ForEach(shown ?? []) { song in
                        let on = picked.contains(song.ratingKey)
                        SheetRow(cover: song.thumb, title: song.title, detail: detail(song), isOn: on) { press(song, on) } end: { hovering in sign(on).opacity(on || hovering ? 1 : 0.45) }
                    }
                }
                .padding(.horizontal, 10).padding(.bottom, 8)
            }
            .overlay { nothing }
        } below: { SheetSearch(prompt: say("Songs, artists, albums"), text: $text) { cancel() } } extra: {
            if !chosen.isEmpty { Text("\(songs(chosen.count)) chosen").font(.system(size: 12)).foregroundStyle(.secondary).contentTransition(.numericText()) }
        }
    }
    #else
    private var frame: some View {
        let picked = Set(chosen.map(\.ratingKey))
        return NavigationStack {
            List {
                if let shown {
                    Section(text.isEmpty && !shown.isEmpty ? "Played Last" : "") {
                        ForEach(shown) { song in
                            let on = picked.contains(song.ratingKey)
                            Button { press(song, on) } label: { line(song, on: on) }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                }
            }
            .overlay { nothing }
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: say("Songs, artists, albums"))
            // Add and Cancel stay while something is typed.
            .searchPresentationToolbarBehavior(.avoidHidingContent)
            .toolbarTitleDisplayMode(.inline).partSoftTop()
            .navigationTitle(chosen.isEmpty ? "Add Songs" : "\(songs(chosen.count)) chosen")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { cancel() } }
                ToolbarItem(placement: .confirmationAction) { Button("Add") { add() }.disabled(chosen.isEmpty) }
            }
        }
    }

    private func line(_ song: Item, on: Bool) -> some View {
        HStack(spacing: 12) {
            Artwork(path: song.thumb, pixels: 96, shape: .rounded(5)).frame(width: 38, height: 38)
            VStack(alignment: .leading, spacing: 1) {
                Text(song.title)
                Text(detail(song)).font(.scaled(size: rowFont - 1.5)).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            sign(on)
        }
        .font(.scaled(size: rowFont)).contentShape(Rectangle())
    }
    #endif

    private func look() async {
        let text = text.trimmingCharacters(in: .whitespaces)
        if text.isEmpty {
            // What you've heard lately is what you're most likely after.
            var seen = Set<String>()
            let heard = PlayHistory.shared.plays.lazy.map(\.track).filter { seen.insert($0.ratingKey).inserted }.prefix(60)
            shown = Array(heard)
            if shown?.isEmpty == true, let client = store.client, let library = store.library { shown = Array(((try? await client.lastPlayed(library.id)) ?? []).prefix(60)) }
            return
        }
        try? await Task.sleep(for: .milliseconds(120))
        guard !Task.isCancelled else { return }
        if let index = index.index {
            let found = await Task.detached(priority: .userInitiated) { index.find(text, limit: 150) }.value
            if !Task.isCancelled { shown = found }
        } else if let client = store.client, let library = store.library {
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            let found = ((try? await client.search(text, library: library.id)) ?? []).filter { $0.kind == .track }
            if !Task.isCancelled { shown = found }
        }
    }
}

/// A playlist without songs, and what to do about it.
struct EmptyPlaylist: View {
    let playlist: Item?
    var body: some View {
        let smart = playlist?.smart == true
        #if os(iOS)
        // Low enough that the button isn't under the small player.
        VStack(spacing: 14) {
            VStack(spacing: 4) { title(smart).font(.headline); hint(smart).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center) }
            button
        }
        .frame(maxWidth: 340).frame(maxWidth: .infinity).padding(.top, 8)
        #else
        ContentUnavailableView { Label { title(smart) } icon: { Image(systemName: smart ? "gearshape" : "music.note.list") } } description: { hint(smart) } actions: { button }
            .frame(maxWidth: .infinity, minHeight: 260)
        #endif
    }
    private func title(_ smart: Bool) -> Text { Text(smart ? "Nothing Fits Right Now" : "No Songs Yet") }
    private func hint(_ smart: Bool) -> Text {
        Text(smart ? "This playlist fills itself, by its rules." : Platform.isTouch ? "Add some here, or from the menu of any song or album." : "Add some here, drag songs onto it in the sidebar, or use the menu of any song or album.")
    }
    @ViewBuilder private var button: some View {
        if let playlist, playlist.smart { Button("Edit Rules", systemImage: "slider.horizontal.3") { Navigator.shared.playlistSheet = .smart(playlist) }.buttonStyle(QuietButton()).fontWeight(.semibold).disabled(!LibraryStore.shared.canEdit) }
        else if let playlist { Button("Add Songs", systemImage: "plus") { Navigator.shared.playlistSheet = .fill(playlist) }.buttonStyle(PrimaryButton()).fontWeight(.semibold).disabled(!LibraryStore.shared.canEdit) }
    }
}
