import SwiftUI

/// The rules of a playlist that fills itself, and which songs that makes, right as you change them.
struct SmartEditor: View {
    /// Nil: a new one.
    let playlist: Item?
    var folder: String?
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var text: String
    @State private var picture = LibraryStore.PictureChange.none
    @State private var rules: SmartRules
    /// As it was: without a change there's nothing to ask or to send.
    @State private var before: SmartRules?
    @State private var home: String?
    @State private var isLoading: Bool
    /// Made in another app, with rules this one has no words for. They stay as they are until new ones are made.
    @State private var isForeign = false
    @State private var found: [Item]?
    @State private var problem: String?
    @State private var isSaving = false
    @State private var asked: Question?
    @FocusState private var naming: Bool
    private var store: LibraryStore { .shared }
    private var index: SongIndex { .shared }

    init(playlist: Item?, rules: SmartRules = SmartRules(), name: String = "", folder: String? = nil) {
        self.playlist = playlist; self.folder = folder
        _name = State(initialValue: playlist?.title ?? name); _text = State(initialValue: playlist?.summary ?? "")
        let kept = playlist.flatMap { SmartLists.shared.kept[$0.ratingKey] }
        _rules = State(initialValue: kept ?? rules); _before = State(initialValue: kept)
        _isLoading = State(initialValue: playlist != nil && kept == nil)
    }

    private var homes: [MusicLibrary] { store.client?.smartHomes ?? [] }
    private var place: String? { home ?? homes.first?.id }
    /// The server fills it. Otherwise the app does.
    private var isOnServer: Bool {
        if let playlist { return SmartLists.shared.kept[playlist.ratingKey] == nil }
        return PlexRules.knows(rules) && place.map { store.client?.canFill($0) ?? false } ?? false
    }
    private var kit: PartFilterKit<Item> { MusicFilter.smartKit(onServer: playlist != nil && isOnServer) }
    private var isReady: Bool { LibraryStore.name(name) != nil && !isLoading && !isSaving && (isForeign || kit.isOn(rules.filter)) }
    private var isChanged: Bool {
        guard let playlist else { return LibraryStore.name(name) != nil || kit.isOn(rules.filter) }
        return name != playlist.title || text != playlist.summary ?? "" || picture != .none || (!isLoading && !isForeign && !same(rules, before))
    }
    private func same(_ a: SmartRules, _ b: SmartRules?) -> Bool { b.map { a.filter.isLike($0.filter) && a.order == $0.order && a.limit == $0.limit } ?? false }
    private var songs: [Item] { SmartLists.songs(for: playlist?.ratingKey ?? place.map { ($0.split(separator: "/").first.map(String.init) ?? "") + "~" }) }

    var body: some View {
        frame
            .interactiveDismissDisabled(isChanged || isSaving)
            .asks($asked)
            .task { await load() }
            .task(id: "\(rules.filter.rawValue)|\(rules.order.rawValue)|\(rules.limit ?? 0)|\(index.revision)|\(home ?? "")|\(isLoading)") { await look() }
    }

    private func load() async {
        guard isLoading, let playlist, let client = store.client else { return }
        do {
            if let now = try await client.rules(of: playlist) { rules = now; before = now } else { isForeign = true }
        } catch is CancellationError { return } catch { isForeign = true; problem = error.localizedDescription }
        withAnimation(.smooth(duration: 0.25)) { isLoading = false }
    }

    private func look() async {
        guard !isLoading, !isForeign, index.songs != nil else { return }
        guard kit.isOn(rules.filter) else { withAnimation(.smooth(duration: 0.25)) { found = nil }; return }
        // A moment, so typing stays smooth.
        try? await Task.sleep(for: .milliseconds(found == nil ? 0 : 140))
        guard !Task.isCancelled else { return }
        let new = await rules.pick(from: songs)
        if !Task.isCancelled { withAnimation(.smooth(duration: 0.25)) { found = new } }
    }

    // MARK: Parts

    private var head: some View {
        PlaylistHead(now: playlist?.thumb, isOwn: playlist?.hasOwnPicture == true, name: $name, text: $text, picture: $picture, naming: $naming)
    }

    @ViewBuilder private var middle: some View {
        if isLoading { ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.vertical, 60) }
        else if isForeign {
            VStack(spacing: 12) {
                Text(problem ?? say("This one was made in another app, with rules viebTune has no words for. You can change its name, description and picture here, and its rules stay.")).foregroundStyle(.secondary).multilineTextAlignment(.center)
                if problem == nil { Button("Make New Rules") { withAnimation(.smooth(duration: 0.25)) { isForeign = false } }.buttonStyle(QuietButton()) }
            }
            .font(.scaled(size: 13)).frame(maxWidth: 380).frame(maxWidth: .infinity).padding(.vertical, 40)
        } else {
            VStack(alignment: .leading, spacing: 22) {
                PartFilterFields(filter: $rules.filter, items: songs, kit: kit)
                arrangement
                preview
            }
        }
    }

    private var arrangement: some View {
        VStack(alignment: .leading, spacing: 10) {
            line("Sorted by") { SortMenu(sorting: $rules.order, options: SmartRules.orders) }
            line("At Most") {
                Menu {
                    Picker("At Most", selection: $rules.limit) {
                        Text("All of Them").tag(Int?.none)
                        ForEach(SmartRules.limits + (rules.limit.map { SmartRules.limits.contains($0) ? [] : [$0] } ?? []), id: \.self) { Text(viebTune.songs($0)).tag(Int?.some($0)) }
                    }
                    .pickerStyle(.inline).labelsHidden()
                } label: { Text(rules.limit.map(viebTune.songs) ?? say("All of Them")) }
                    .buttonStyle(QuietButton(small: true)).menuIndicator(.hidden).fixedSize()
            }
            if playlist == nil, homes.count > 1 {
                line("From") {
                    Menu {
                        Picker("From", selection: Binding(get: { place }, set: { home = $0 })) { ForEach(homes) { Text($0.title).tag(Optional($0.id)) } }.pickerStyle(.inline).labelsHidden()
                    } label: { Text(homes.first { $0.id == place }?.title ?? "") }
                        .buttonStyle(QuietButton(small: true)).menuIndicator(.hidden).fixedSize()
                }
            }
        }
    }
    private func line(_ title: LocalizedStringKey, @ViewBuilder _ control: () -> some View) -> some View {
        HStack { Text(title).font(.scaled(size: 13)); Spacer(minLength: 12); control() }
    }

    @ViewBuilder private var preview: some View {
        VStack(alignment: .leading, spacing: 8) {
            if index.songs == nil {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Your songs are still being read. The rules work without that.").foregroundStyle(.secondary) }.font(.scaled(size: 12))
            } else if let found {
                HStack(alignment: .firstTextBaseline) {
                    Text(found.isEmpty ? say("No song fits yet") : viebTune.songs(found.count)).font(.scaled(size: 13, weight: .semibold)).contentTransition(.numericText())
                    if !found.isEmpty { Text(found.reduce(0) { $0 + $1.seconds }.spoken).font(.scaled(size: 12)).foregroundStyle(.secondary) }
                    Spacer(minLength: 0)
                }
                VStack(spacing: 0) { ForEach(found.prefix(12)) { SongLine(song: $0).frame(height: 44) } }
                if found.count > 12 { Text("and \((found.count - 12).formatted()) more").font(.scaled(size: 12)).foregroundStyle(.secondary) }
            }
            if !isOnServer, kit.isOn(rules.filter) {
                Text("Your server can’t keep this one up to date by itself, so viebTune does, whenever it’s open. Other apps see it as an ordinary playlist.").font(.scaled(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: The sheet

    private var title: String { playlist == nil ? say("New Smart Playlist") : say("Edit Smart Playlist") }
    #if os(macOS)
    private var frame: some View {
        SheetFrame(title: title, cancel: { cancel() }, confirm: (playlist == nil ? say("Create") : say("Done"), { save() }), canConfirm: isReady) {
            ScrollView { middle.padding(.horizontal, 20).padding(.vertical, 12) }
        } below: { head.padding(.bottom, 4) } extra: {
            if isSaving { ProgressView().controlSize(.small) } else if let problem, !isForeign { Text(problem).font(.system(size: 12)).foregroundStyle(.red).lineLimit(2) }
            // What the rules find, also while their list is further down.
            else if let count { Text(count).font(.system(size: 12)).foregroundStyle(.secondary).contentTransition(.numericText()) }
        }
        .disabled(isSaving)
        .onAppear { if playlist == nil, name.isEmpty { naming = true } }
    }
    #else
    private var frame: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    head
                    if let problem, !isForeign { Text(problem).font(.footnote).foregroundStyle(.red) }
                    middle
                }
                .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 40)
            }
            .scrollDismissesKeyboard(.interactively)
            .toolbarTitleDisplayMode(.inline).partSoftTop()
            .navigationTitle(title).navigationSubtitle(count ?? "")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { cancel() }.disabled(isSaving) }
                ToolbarItem(placement: .confirmationAction) { if isSaving { ProgressView().controlSize(.small) } else { Button(playlist == nil ? "Create" : "Done") { save() }.disabled(!isReady) } }
            }
            .disabled(isSaving)
        }
    }
    #endif

    private var count: String? { found.map { $0.isEmpty ? say("No song fits yet") : viebTune.songs($0.count) } }

    private func cancel() {
        guard isChanged else { return dismiss() }
        asked = Question(title: say("Discard your changes?"), message: playlist.map { say("“\($0.title)” stays the way it was.") } ?? say("The playlist isn’t made."), verb: say("Discard")) { dismiss() }
    }

    private func save() {
        guard isChanged else { return dismiss() }
        isSaving = true; problem = nil
        let new = isForeign || (playlist != nil && same(rules, before)) ? nil : rules
        Task {
            let worked = await store.saveSmart(playlist, title: name, text: text, rules: new, picture: picture, home: place, folder: folder)
            isSaving = false
            if worked { Haptics.drop(); dismiss() } else { problem = store.notice ?? say("That didn’t work.") }
        }
    }
}

/// A song in a dialog: cover, two lines, its length.
struct SongLine: View {
    let song: Item
    var fact: String?
    var body: some View {
        HStack(spacing: 12) {
            Artwork(path: song.thumb, pixels: 96, shape: .rounded(5)).frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(song.title)
                Text(song.artistName).font(.scaled(size: rowFont - 1.5)).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            Text(fact ?? song.seconds.clock).foregroundStyle(.secondary).monospacedDigit()
        }
        .font(.scaled(size: rowFont)).accessibilityElement(children: .combine)
    }
}

/// Picture, name and description, at the top of every editor.
struct PlaylistHead: View {
    let now: String?
    /// It has a picture somebody chose, which can be taken away.
    let isOwn: Bool
    @Binding var name: String
    @Binding var text: String
    @Binding var picture: LibraryStore.PictureChange
    var naming: FocusState<Bool>.Binding
    @FocusState private var writing: Bool
    #if os(macOS)
    private let side: CGFloat = 82, size: CGFloat = 14
    #else
    private let side: CGFloat = 96, size: CGFloat = 17
    #endif

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            PlaylistPicture(now: now, isOwn: isOwn, change: $picture, side: side)
            VStack(alignment: .leading, spacing: 8) {
                field(naming.wrappedValue, side * 0.42) { TextField("Name", text: $name).font(.system(size: size, weight: .semibold)).focused(naming).submitLabel(.done).onSubmit { naming.wrappedValue = false } }
                field(writing, side * 0.58 - 8) { TextField("Description", text: $text, axis: .vertical).font(.system(size: size - 2)).lineLimit(1...4).focused($writing) }
            }
            .textFieldStyle(.plain)
        }
    }
    private func field(_ on: Bool, _ least: CGFloat, @ViewBuilder _ content: () -> some View) -> some View {
        content().padding(.horizontal, 12).padding(.vertical, 7).frame(maxWidth: .infinity, minHeight: least, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            .background(.primary.opacity(0.07), in: .rect(cornerRadius: 10, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.primary.opacity(on ? 0.22 : 0)) }
    }
}

extension Item {
    /// Not the one a server puts together from the covers.
    var hasOwnPicture: Bool { [.playlist, .collection].contains(kind) && thumb.map { !$0.contains("/composite") } ?? false }
}
