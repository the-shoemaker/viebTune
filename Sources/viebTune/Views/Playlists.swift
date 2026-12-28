import ImageIO
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// What can be opened for a playlist, over whatever page is there.
enum PlaylistSheet: Identifiable {
    case edit(Item), fill(Item)
    /// Which one these songs should go to.
    case choose([Item])
    var id: String { switch self { case .edit(let p): "edit" + p.id; case .fill(let p): "fill" + p.id; case .choose: "choose" } }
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
                }
            }
            #if os(macOS)
            .frame(width: 520, height: 600)
            #endif
        }
    }
}

/// "+" wherever playlists are listed. With several servers it asks where the new one should live.
struct NewPlaylistButton: View {
    /// With its name beside it.
    var isWide = false
    private var store: LibraryStore { .shared }
    private func new(_ home: String?) { Navigator.shared.prompt = .newPlaylist([], on: home) }

    var body: some View {
        let homes = store.client?.homes ?? []
        Group {
            if homes.count > 1 {
                Menu { ForEach(homes) { home in Button("On \(home.title)") { new(home.id) } } } label: { label }.menuIndicator(.hidden)
            } else { Button { new(nil) } label: { label } }
        }
        .buttonStyle(QuietButton(round: !isWide, small: !isWide)).fixedSize()
        .disabled(!store.canEdit)
        .help("New playlist").accessibilityLabel("New Playlist")
    }
    @ViewBuilder private var label: some View { if isWide { Label("New Playlist", systemImage: "plus") } else { Image(systemName: "plus") } }
}

/// The part of the menu that puts songs into a playlist: the ones used last first, and all of them in a sheet once there are many.
struct AddToPlaylistMenu: View {
    let withTracks: (@escaping ([Item]) -> Void) -> Void
    private var store: LibraryStore { .shared }
    private var nav: Navigator { .shared }

    var body: some View {
        Menu("Add to Playlist", systemImage: "text.badge.plus") {
            let all = (store.playlists ?? []).filter { !$0.smart }
            let recent = store.recentPlaylists.compactMap { id in all.first { $0.ratingKey == id } }
            let shown = all.count <= 12 ? all : Array((recent + all.filter { !recent.contains($0) }).prefix(8))
            Button("New Playlist…", systemImage: "plus") { withTracks { nav.prompt = .newPlaylist($0) } }
            Divider()
            ForEach(shown) { target in Button(target.listed) { withTracks { store.add($0, to: target) } } }
            if shown.count < all.count {
                Divider()
                Button("All \(all.count) Playlists…", systemImage: "music.note.list") { withTracks { nav.playlistSheet = .choose($0) } }
            }
        }
        .disabled(!store.canEdit)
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

/// Name and order of a playlist, and what's in it. Nothing is changed before Done.
struct PlaylistEditor: View {
    let playlist: Item
    private struct Row: Identifiable, Equatable { let id: String; let track: Item }
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var before: [Row]?
    @State private var rows: [Row] = []
    @State private var chosen = Set<String>()
    @State private var problem: String?
    @State private var isSaving = false
    @State private var asked: Question?
    /// A new picture, ready to be sent.
    @State private var picture: Data?
    @FocusState private var naming: Bool
    private var store: LibraryStore { .shared }

    init(playlist: Item) { self.playlist = playlist; _name = State(initialValue: playlist.title) }

    private var isChanged: Bool { LibraryStore.name(name) ?? playlist.title != playlist.title || (before != nil && rows != before) || picture != nil }

    var body: some View {
        frame
            .interactiveDismissDisabled(isChanged || isSaving)
            .asks($asked)
            .task { await load() }
    }

    #if os(macOS)
    private var frame: some View {
        SheetFrame(title: say("Edit Playlist"), cancel: { cancel() }, confirm: (say("Done"), { save() }), canConfirm: !isSaving && LibraryStore.name(name) != nil && (before != nil || isChanged)) {
            List(selection: $chosen) {
                ForEach(rows) { row in line(row.track).padding(.vertical, 3).tag(row.id).listRowSeparator(.hidden) }
                    .onMove { rows.move(fromOffsets: $0, toOffset: $1); Haptics.drop() }
                    .onDelete { rows.remove(atOffsets: $0); Haptics.tick() }
            }
            .scrollContentBackground(.hidden).contentMargins(.horizontal, 7, for: .scrollContent)
            .onDeleteCommand { remove() }
            .overlay {
                if before == nil {
                    if let problem { VStack(spacing: 12) { Text(problem).foregroundStyle(.secondary).multilineTextAlignment(.center); Button("Try Again") { self.problem = nil; Task { await load() } }.buttonStyle(QuietButton()) }.padding(40) } else { ProgressView().controlSize(.small) }
                } else if rows.isEmpty { Text(before?.isEmpty == true ? "Nothing in it yet." : "All songs are taken out. The music itself stays.").foregroundStyle(.secondary) }
            }
        } below: {
            HStack(alignment: .top, spacing: 14) {
            PlaylistPicture(now: playlist.thumb, new: $picture, side: 64)
            VStack(alignment: .leading, spacing: 10) {
                TextField("Name", text: $name).textFieldStyle(.plain).font(.system(size: 14, weight: .semibold)).focused($naming).onSubmit { naming = false }
                    .padding(.horizontal, 12).frame(height: 36)
                    .background(.primary.opacity(0.07), in: .rect(cornerRadius: 10, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.primary.opacity(naming ? 0.22 : 0)) }
                if let problem, before != nil { Text(problem).font(.system(size: 12)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
                else if rows.count > 1 { Text("Drag songs to change their order.").font(.system(size: 12)).foregroundStyle(.secondary) }
            }
            }
        } extra: {
            if isSaving { ProgressView().controlSize(.small) }
            else if !chosen.isEmpty { Button("Remove \(chosen.count > 1 ? songs(chosen.count) : say("Song"))", systemImage: "minus.circle") { remove() }.buttonStyle(QuietButton()) }
            else if !rows.isEmpty { Text(songs(rows.count)).font(.system(size: 12)).foregroundStyle(.secondary) }
        }
        .disabled(isSaving)
    }
    #else
    private var frame: some View {
        NavigationStack {
            List(selection: $chosen) {
                Section {
                    HStack(spacing: 14) {
                        PlaylistPicture(now: playlist.thumb, new: $picture, side: 72)
                        TextField("Name", text: $name).focused($naming).font(.scaled(size: rowFont + 2, weight: .semibold)).submitLabel(.done).onSubmit { naming = false }
                    }
                    .selectionDisabled()
                }
                if let problem, before == nil {
                    Section { VStack(spacing: 12) { Text(problem).foregroundStyle(.secondary).multilineTextAlignment(.center); Button("Try Again") { self.problem = nil; Task { await load() } } }.frame(maxWidth: .infinity).padding(.vertical, 40) }
                } else if before == nil {
                    Section { ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40) }
                } else {
                    Section {
                        ForEach(rows) { row in line(row.track).tag(row.id) }
                            .onMove { rows.move(fromOffsets: $0, toOffset: $1); Haptics.drop() }
                            .onDelete { rows.remove(atOffsets: $0); Haptics.tick() }
                    } header: { Text(songs(rows.count)) } footer: {
                        if let problem { Text(problem).foregroundStyle(.red) }
                        else if rows.isEmpty { Text(before?.isEmpty == true ? "Nothing in it yet." : "All songs are taken out. The music itself stays.") }
                    }
                }
            }
            .environment(\.editMode, .constant(.active))
            .toolbarTitleDisplayMode(.inline).partSoftTop()
            .scrollDismissesKeyboard(.immediately)
            .navigationTitle("Edit Playlist")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { cancel() }.disabled(isSaving) }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving { ProgressView().controlSize(.small) } else { Button("Done") { save() }.disabled(LibraryStore.name(name) == nil || (before == nil && !isChanged)) }
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    if !chosen.isEmpty { Spacer(); Button("Remove \(songs(chosen.count))", role: .destructive) { remove() }.tint(.red); Spacer() }
                }
            }
            .disabled(isSaving)
        }
    }
    #endif

    private func line(_ track: Item) -> some View {
        HStack(spacing: 12) {
            Artwork(path: track.thumb, pixels: 96, shape: .rounded(5)).frame(width: 36, height: 36)
            VStack(alignment: .leading, spacing: 1) {
                Text(track.title)
                Text(track.artistName).font(.scaled(size: rowFont - 1.5)).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            Text(track.seconds.clock).foregroundStyle(.secondary).monospacedDigit()
        }
        .font(.scaled(size: rowFont))
        .accessibilityElement(children: .combine)
    }

    /// Always asked for afresh: what's sorted here has to be what's there.
    private func load() async {
        guard before == nil, let client = store.client else { return }
        do {
            let tracks = try await AnswerCache.$fresh.withValue(true) { try await client.tracks(ofPlaylist: playlist.ratingKey) }
            // Every entry of a playlist has its own number, a song that's in it twice has two.
            var seen: [String: Int] = [:]
            rows = tracks.map { track in let n = seen[track.id, default: 0]; seen[track.id] = n + 1; return Row(id: n == 0 ? track.id : "\(track.id) \(n)", track: track) }
            before = rows; problem = nil
        } catch is CancellationError {} catch { problem = error.localizedDescription }
    }

    private func remove() {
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
            let worked = await store.edit(playlist, title: name, from: (before ?? []).map(\.track), to: rows.map(\.track), picture: picture)
            isSaving = false
            if worked { Haptics.drop(); dismiss() } else {
                problem = store.notice ?? say("That didn’t work.")
                // Some of it may have arrived: go on from what's there now, with what you wanted still in the list.
                if let now = try? await AnswerCache.$fresh.withValue(true, operation: { try await store.client?.tracks(ofPlaylist: playlist.ratingKey) }), !now.isEmpty { before = now.map { Row(id: $0.id, track: $0) } }
            }
        }
    }
}

/// The playlist's picture, and a way to another one. It's sent together with everything else.
struct PlaylistPicture: View {
    let now: String?
    @Binding var new: Data?
    let side: CGFloat
    @State private var shown: PlatformImage?
    #if os(macOS)
    @State private var isChoosing = false
    #else
    @State private var chosen: PhotosPickerItem?
    #endif

    var body: some View {
        #if os(macOS)
        Button { isChoosing = true } label: { label }
            .buttonStyle(.plain).help("Choose another picture, or drop one here")
            .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.image]) { result in if let url = try? result.get() { take(url) } }
            .dropDestination(for: URL.self) { urls, _ in guard let url = urls.first(where: \.isFileURL) else { return false }; take(url); return true }
            .accessibilityLabel("Change Picture")
        #else
        PhotosPicker(selection: $chosen, matching: .images) { label }
            .buttonStyle(.plain).accessibilityLabel("Change Picture")
            .onChange(of: chosen) { _, item in Task { take(try? await item?.loadTransferable(type: Data.self)) } }
        #endif
    }

    private var label: some View {
        Group { if let shown { Image(platform: shown).resizable().scaledToFill() } else { Artwork(path: now, pixels: 240, shape: .rounded(0)) } }
            .frame(width: side, height: side)
            .clipShape(.rect(cornerRadius: 10, style: .continuous))
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: "photo").font(.system(size: side * 0.16, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: side * 0.36, height: side * 0.36).background(.black.opacity(0.55), in: .circle).padding(4)
            }
            .contentShape(Rectangle())
    }

    #if os(macOS)
    private func take(_ url: URL) {
        let mayRead = url.startAccessingSecurityScopedResource()
        let data = try? Data(contentsOf: url)
        if mayRead { url.stopAccessingSecurityScopedResource() }
        take(data)
    }
    #endif
    private func take(_ data: Data?) {
        guard let data else { return }
        Task {
            guard let (jpeg, image) = await Task.detached(operation: { Self.square(data) }).value else { LibraryStore.shared.notice = say("This picture can’t be opened."); return }
            Haptics.drop()
            withAnimation(.smooth(duration: 0.25)) { new = jpeg; shown = image }
        }
    }

    /// The middle of it, no bigger than anything ever shows it. Where it was taken and with what stays behind.
    nonisolated static func square(_ data: Data) -> (Data, PlatformImage)? {
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 2400] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let whole = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        let short = min(whole.width, whole.height), side = min(short, 1200)
        guard let part = whole.cropping(to: CGRect(x: (whole.width - short) / 2, y: (whole.height - short) / 2, width: short, height: short)),
              let canvas = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        canvas.setFillColor(CGColor(gray: 1, alpha: 1)); canvas.fill(CGRect(x: 0, y: 0, width: side, height: side))
        canvas.interpolationQuality = .high
        canvas.draw(part, in: CGRect(x: 0, y: 0, width: side, height: side))
        let out = NSMutableData()
        guard let image = canvas.makeImage(), let file = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(file, image, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
        return CGImageDestinationFinalize(file) ? (out as Data, PlatformImage.from(image)) : nil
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
        Text(smart ? "Your server fills this playlist by its rules." : Platform.isTouch ? "Add some here, or from the menu of any song or album." : "Add some here, drag songs onto it in the sidebar, or use the menu of any song or album.")
    }
    @ViewBuilder private var button: some View {
        if let playlist, !playlist.smart { Button("Add Songs", systemImage: "plus") { Navigator.shared.playlistSheet = .fill(playlist) }.buttonStyle(PrimaryButton()).fontWeight(.semibold).disabled(!LibraryStore.shared.canEdit) }
    }
}
