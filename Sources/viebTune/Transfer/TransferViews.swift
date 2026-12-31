import SwiftUI
import UniformTypeIdentifiers

/// A simple window on the Mac, and a sheet on iPhone.
struct SheetPage<Content: View>: View {
    let title: String
    let cancel: (title: String, run: () -> Void)
    var confirm: (title: String, run: () -> Void)?
    var canConfirm = true
    @ViewBuilder let content: Content
    var body: some View {
        #if os(macOS)
        SheetFrame(title: title, cancel: confirm == nil ? nil : cancel.run, confirm: confirm ?? cancel, canConfirm: canConfirm) { content } below: { EmptyView() } extra: { EmptyView() }
        #else
        NavigationStack {
            content.frame(maxWidth: .infinity, maxHeight: .infinity).partGround()
                .navigationTitle(title).toolbarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(cancel.title, action: cancel.run) }
                    if let confirm { ToolbarItem(placement: .confirmationAction) { Button(confirm.title, action: confirm.run).disabled(!canConfirm) } }
                }
        }
        #endif
    }
}

/// A picture, a heading and a few words, in the middle.
private struct TransferWord<More: View>: View {
    let symbol: String, title: String, text: String
    @ViewBuilder let more: More
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 42, weight: .light)).foregroundStyle(.secondary).frame(height: 54)
            Text(title).font(.scaled(size: 18, weight: .bold)).multilineTextAlignment(.center)
            if !text.isEmpty { Text(text).font(.scaled(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true) }
            more.padding(.top, 6)
        }
        .frame(maxWidth: 380).padding(28).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
private struct TransferProgress: View {
    let share: Double, text: String, note: String
    var stop: (() -> Void)?
    var body: some View {
        VStack(spacing: 14) {
            ProgressView(value: min(max(share, 0), 1)).progressViewStyle(.linear).frame(maxWidth: 280).animation(.smooth(duration: 0.4), value: share)
            Text(text.isEmpty ? " " : text).font(.scaled(size: 13)).lineLimit(1).truncationMode(.middle)
            if !note.isEmpty { Text(note).font(.scaled(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center) }
            if let stop { Button("Stop", action: stop).buttonStyle(SoftButton()).padding(.top, 8) }
        }
        .padding(30).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Export

struct ExportSheet: View {
    /// Nil: the whole library.
    let lists: [Item]?
    @Environment(\.dismiss) private var dismiss
    @AppStorage("exportFormat") private var format = Exporter.Format.own
    @AppStorage("exportCovers") private var covers = true
    private enum Phase { case choosing, working, made(URL, Int), failed(String) }
    @State private var phase = Phase.choosing
    @State private var share = 0.0
    @State private var now = ""
    @State private var work: Task<Void, Never>?
    @State private var saves = false

    private var title: String { lists.map { $0.count == 1 ? say("Export “\($0[0].title)”") : say("Export \($0.count) Playlists") } ?? say("Export Library") }

    private func begin() {
        phase = .working; share = 0; now = ""
        work = Task {
            do {
                let url: URL
                if let lists {
                    let file = try await Exporter.lists(lists) { share = $0; now = $1 }
                    url = try await Exporter.save(file, as: format)
                } else {
                    let file = try await Exporter.library(covers: covers) { share = $0; now = $1 }
                    share = 0.97; now = say("Packing…")
                    url = try await Exporter.save(file)
                }
                try Task.checkCancellation()
                phase = .made(url, (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
                Haptics.drop()
                #if os(macOS)
                saves = true
                #endif
            } catch is CancellationError {} catch { phase = .failed(error.localizedDescription) }
        }
    }
    private func leave() { work?.cancel(); dismiss() }

    @ViewBuilder private var choices: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if lists == nil {
                    PartCard(note: "Everything is in one file: your songs, albums and artists with ratings, all playlists and collections, folders, sidebar, Home and settings. Import it with viebTune in a library with the same music, and it looks the same there.\n\nYour music itself, your sign-ins and your keys are not in it.") {
                        LabeledContent("Playlists") { Text((LibraryStore.shared.playlists?.count ?? 0).formatted()) }
                        LabeledContent("Collections") { Text((LibraryStore.shared.collections?.count ?? 0).formatted()) }
                        LabeledContent("Albums") { Text((LibraryStore.shared.albums?.count ?? 0).formatted()) }
                    }
                    PartCard(note: "So songs that are missing in another library still show their cover there. The file gets bigger, and it takes a little longer.") { Switch("With Small Covers", isOn: $covers) }
                    PartCard(note: "The file also has every playlist as M3U and a table of all your songs (CSV), so other apps can use it too.") { LabeledContent("For Other Apps") { Text("Included").foregroundStyle(.secondary) } }
                } else {
                    PartCard {
                        ForEach(Exporter.Format.allCases) { one in
                            Button { Haptics.tick(); format = one } label: {
                                HStack(spacing: 14) {
                                    VStack(alignment: .leading, spacing: 2) { Text(one.title); Text(one.note).font(.partSmall).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }.multilineTextAlignment(.leading)
                                    Spacer(minLength: 0)
                                    Image(systemName: format == one ? "checkmark.circle.fill" : "circle").font(.scaled(size: 19)).foregroundStyle(format == one ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary)).contentTransition(.symbolEffect(.replace))
                                }
                                .padding(.vertical, 4)
                            }
                            .buttonStyle(PartRowButtonStyle()).accessibilityAddTraits(format == one ? .isSelected : [])
                        }
                    }
                }
            }
            .padding(20)
        }
    }

    var body: some View {
        Group {
            switch phase {
            case .choosing: SheetPage(title: title, cancel: (say("Cancel"), leave), confirm: (say("Export"), begin)) { choices }
            case .working: SheetPage(title: title, cancel: (say("Cancel"), leave)) { TransferProgress(share: share, text: now, note: "") }
            case .failed(let why): SheetPage(title: title, cancel: (say("Cancel"), leave), confirm: (say("Try Again"), begin)) { TransferWord(symbol: "exclamationmark.triangle", title: say("That didn’t work."), text: why) {} }
            case .made(let url, let size):
                SheetPage(title: title, cancel: (say("Done"), leave)) {
                    TransferWord(symbol: "shippingbox", title: url.lastPathComponent, text: Int64(size).formatted(.byteCount(style: .file))) {
                        #if os(macOS)
                        Button("Save…") { saves = true }.buttonStyle(PrimaryButton())
                        #else
                        ShareLink(item: url) { Label("Save or Send…", systemImage: "square.and.arrow.up") }.buttonStyle(PrimaryButton())
                        #endif
                    }
                }
                .fileMover(isPresented: $saves, file: url) { result in
                    guard case .success(let place) = result else { return }
                    dismiss()
                    #if os(macOS)
                    LibraryStore.shared.tell(say("Saved “\(place.lastPathComponent)”"), offer: say("Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([place]) }
                    #endif
                }
            }
        }
        .interactiveDismissDisabled({ if case .working = phase { true } else { false } }())
    }
}

// MARK: - Import

struct ImportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable private var importer = Importer.shared
    @State private var chooses = false
    @State private var isOver = false

    private static let kinds: [UTType] = [.zip, .json, .xml, .m3uPlaylist, .commaSeparatedText, .tabSeparatedText, .plainText, .propertyList, .folder, .data]

    var body: some View {
        content
            .fileImporter(isPresented: $chooses, allowedContentTypes: Self.kinds, allowsMultipleSelection: true) { if case .success(let urls) = $0 { importer.open(urls) } }
            .onAppear { importer.isWatched = true; if case .done = importer.phase { importer.reset() } }
            .onDisappear { importer.isWatched = false; importer.reset() }
    }

    @ViewBuilder private var content: some View {
        let title = say("Import"), cancel = (say("Cancel"), { dismiss() })
        switch importer.phase {
        case .idle:
            SheetPage(title: title, cancel: cancel) {
                TransferWord(symbol: "square.and.arrow.down", title: Platform.isTouch ? say("Choose a file") : say("Drop a file here, or choose one"),
                             text: say("An export from viebTune with your whole library or a few playlists. Playlists from other apps work too: M3U, CSV, XSPF, and the XML file Apple Music exports. viebTune looks for the songs in your library.")) {
                    Button("Choose…") { chooses = true }.buttonStyle(PrimaryButton())
                }
                .background { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.tint, lineWidth: 2).padding(16).opacity(isOver ? 1 : 0) }
                .contentShape(Rectangle())
                .dropDestination(for: URL.self) { urls, _ in importer.open(urls); return !urls.isEmpty } isTargeted: { isOver = $0 }
            }
        case .reading: SheetPage(title: title, cancel: cancel) { VStack(spacing: 12) { ProgressView().controlSize(.small); Text("Looking for the songs in your library…").font(.scaled(size: 13)).foregroundStyle(.secondary) }.frame(maxWidth: .infinity, maxHeight: .infinity) }
        case .failed(let why): SheetPage(title: title, cancel: cancel, confirm: (say("Choose…"), { chooses = true })) { TransferWord(symbol: "exclamationmark.triangle", title: say("That didn’t work."), text: why) {} }
        case .ready(let plan): SheetPage(title: title, cancel: cancel, confirm: (say("Import"), { importer.start() }), canConfirm: hasWork(plan)) { ImportChoices(plan: plan, choice: $importer.choice) }
        case .working:
            SheetPage(title: title, cancel: (say("Close"), { dismiss() })) {
                TransferProgress(share: importer.share, text: importer.now, note: say("You can close this. viebTune tells you when it’s done.")) { importer.stop() }
            }
        case .done(let outcome): SheetPage(title: title, cancel: (say("Done"), { dismiss() })) { ImportDone(outcome: outcome) { dismiss(); AppSettings.show("transfer/missing") } }
        }
    }
    private func hasWork(_ plan: Importer.Plan) -> Bool {
        let c = importer.choice, f = plan.file
        return c.playlists && !f.playlists.isEmpty || c.collections && !plan.fillable.isEmpty || c.ratings && !plan.rated.isEmpty || f.look != nil && (c.look || c.settings) || f.isWhole && plan.missing > 0
    }
}

private struct ImportChoices: View {
    let plan: Importer.Plan
    @Binding var choice: Importer.Choice
    private static let most = 100

    private func label(_ name: String, _ count: Int) -> String { "\(name) (\(count.formatted()))" }
    private var taken: Int { (choice.playlists ? plan.playlists.count : 0) + (choice.collections ? plan.fillable.count { plan.collections[$0] != nil } : 0) }

    private var story: String {
        let all = plan.songs.count
        if all == 0 { return "" }
        if plan.missing == 0 { return all == 1 ? say("The song is in your library.") : say("All \(all.formatted()) songs are in your library.") }
        return say("\(plan.found.formatted()) of \(all.formatted()) songs are in your library.") + " " + say("The others go on a list in the settings. As soon as one is in your library, it’s put into its playlists.")
    }

    var body: some View {
        let file = plan.file, missing = plan.songs.indices.filter { plan.songs[$0] == nil }
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(file.isWhole ? say("A whole library") + (file.made.map { ", " + $0.formatted(date: .abbreviated, time: .omitted) } ?? "") : file.playlists.count == 1 ? file.playlists[0].title : say("\(file.playlists.count) playlists")).font(.scaled(size: 18, weight: .bold))
                    if !file.songs.isEmpty {
                        ProgressView(value: Double(plan.found), total: Double(max(file.songs.count, 1))).progressViewStyle(.linear)
                        Text(story).font(.scaled(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, PartStyle.inset)
                if file.look != nil || !file.collections.isEmpty || !plan.rated.isEmpty {
                    PartCard(nil, note: file.songs.contains { ($0.plays ?? 0) > 0 } ? say("Ratings are only set where you have none. How often you played something stays in the file, as servers count that themselves.") : nil) {
                        if !file.playlists.isEmpty { Switch(label(say("Playlists"), file.playlists.count), isOn: $choice.playlists) }
                        if !plan.fillable.isEmpty { Switch(label(say("Collections"), plan.fillable.count), isOn: $choice.collections) }
                        if !plan.rated.isEmpty { Switch(label(say("Ratings"), plan.rated.count), isOn: $choice.ratings) }
                        if file.look != nil {
                            Switch("Folders, Sidebar and Home", isOn: $choice.look)
                            Switch("Settings", isOn: $choice.settings)
                        }
                    }
                }
                if taken > 0 {
                    PartCard(nil, note: taken == 1 ? say("One has the same name as one of yours.") : say("\(taken) have the same names as some of yours.")) {
                        PartPicker("If It’s There Already", selection: $choice.taken) { ForEach(Importer.Taken.allCases) { Text($0.title).tag($0) } }
                    }
                }
                if !missing.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Not in Your Library").font(.headline).padding(.horizontal, PartStyle.inset)
                        LazyVStack(spacing: 0) {
                            ForEach(missing.prefix(Self.most), id: \.self) { i in
                                let song = file.songs[i]
                                HStack(spacing: 12) {
                                    FileCover(data: file.files[LibraryFile.coverName(song.album, song.albumArtist ?? song.artist)]).frame(width: 36, height: 36)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(song.title)
                                        Text([song.artist, song.album ?? ""].filter { !$0.isEmpty }.joined(separator: " • ")).font(.partSmall).foregroundStyle(.secondary)
                                    }
                                    .lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, PartStyle.inset).padding(.vertical, 7)
                            }
                        }
                        .partCard()
                        if missing.count > Self.most { Text("And \((missing.count - Self.most).formatted()) more").font(.partSmall).foregroundStyle(.secondary).padding(.horizontal, PartStyle.inset) }
                    }
                }
            }
            .padding(20).animation(.smooth(duration: 0.25), value: choice)
        }
    }
}

private struct ImportDone: View {
    let outcome: Importer.Outcome
    let show: () -> Void
    private var lines: String {
        var all: [String] = []
        if outcome.playlists > 0 { all.append(outcome.playlists == 1 ? say("1 playlist") : say("\(outcome.playlists) playlists")) }
        if outcome.collections > 0 { all.append(outcome.collections == 1 ? say("1 collection") : say("\(outcome.collections) collections")) }
        if outcome.ratings > 0 { all.append(outcome.ratings == 1 ? say("1 rating") : say("\(outcome.ratings.formatted()) ratings")) }
        if outcome.hasLook { all += [say("folders"), say("sidebar"), say("Home")] }
        var text = all.isEmpty ? "" : say("Imported: \(all.formatted(.list(type: .and))).")
        if outcome.left > 0 { text += (text.isEmpty ? "" : "\n") + (outcome.left == 1 ? say("One was there already and stayed as it was.") : say("\(outcome.left) were there already and stayed as they were.")) }
        return text
    }
    var body: some View {
        ScrollView {
            TransferWord(symbol: outcome.wasStopped ? "pause.circle" : "checkmark.circle", title: outcome.wasStopped ? say("Stopped") : say("The import is done"), text: lines) {
                VStack(spacing: 16) {
                    if outcome.missing > 0 {
                        Text(outcome.missing == 1 ? say("One song isn’t in your library.") : say("\(outcome.missing.formatted()) songs aren’t in your library.")).font(.scaled(size: 13, weight: .semibold))
                        Button("Show Missing Songs", action: show).buttonStyle(PrimaryButton())
                    }
                    if !outcome.problems.isEmpty {
                        VStack(alignment: .leading, spacing: 6) { ForEach(Array(outcome.problems.prefix(12).enumerated()), id: \.offset) { Text($0.element) }; if outcome.problems.count > 12 { Text("And \((outcome.problems.count - 12).formatted()) more") } }
                            .font(.scaled(size: 12)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(14).background(.primary.opacity(0.05), in: .rect(cornerRadius: 12, style: .continuous))
                    }
                }
            }
        }
        .defaultScrollAnchor(.center, for: .alignment)
    }
}

/// A cover that came along in a file.
struct FileCover: View {
    var data: Data?
    /// One of the kept ones.
    var name: String?
    @State private var image: PlatformImage?
    var body: some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.primary.opacity(0.08))
            .overlay { if let image { Image(platform: image).resizable().scaledToFill() } else { Image(systemName: "music.note").font(.system(size: 14)).foregroundStyle(.tertiary) } }
            .clipShape(.rect(cornerRadius: 6, style: .continuous)).accessibilityHidden(true)
            .task(id: name) {
                if let data { image = PlatformImage(data: data) }
                else if let name { image = await Task.detached(priority: .utility) { (try? Data(contentsOf: MissingSongs.picture(name))) }.value.flatMap(PlatformImage.init(data:)) }
            }
    }
}

// MARK: - Settings

struct TransferPage: View {
    private enum Sheet: String, Identifiable { case export, importing; var id: String { rawValue } }
    @State private var sheet: Sheet?
    private var store: LibraryStore { .shared }
    var body: some View {
        PartPage("Export & Import") {
            PartCard(note: "Your playlists, collections, ratings, folders, sidebar, Home and settings in one file. As a backup, for another server or another device. A single playlist can be exported from its own menu.") {
                PartAction(Platform.isTouch ? "Export Library…" : "Whole Library", "Export…") { sheet = .export }.disabled(!store.canEdit).spot("Export Library")
            }
            PartCard(note: "An export from viebTune, or playlists from other apps as M3U, CSV, XSPF or from Apple Music.") {
                PartAction(Platform.isTouch ? "Import…" : "From a File", "Import…") { sheet = .importing }.disabled(!store.canEdit).spot("Import")
            }
            PartCard(note: "Songs an import asked for that aren’t in your library.") {
                PartLink("Missing Songs", value: MissingSongs.shared.songs.count.formatted(), page: "transfer/missing").spot("Missing Songs")
            }
        }
        .sheet(item: $sheet) { sheet in
            Group { if sheet == .export { ExportSheet(lists: nil) } else { ImportSheet() } }
                #if os(macOS)
                .frame(width: 540, height: sheet == .export ? 600 : 640)
                #endif
        }
    }
}

struct MissingPage: View {
    private var missing: MissingSongs { .shared }
    @State private var open: Set<String> = []
    @State private var limit = 200
    @State private var asked: Question?

    private func count(_ n: Int) -> String { n == 1 ? say("1 album") : say("\(n) albums") }

    var body: some View {
        let groups = missing.groups
        PartPage("Missing Songs") {
            if groups.isEmpty {
                Text("Nothing is missing. If you import a library or a playlist with songs you don’t have, they show up here. You can request them, and once they’re in your library, they go into their playlists by themselves.")
                    .foregroundStyle(.secondary).padding(.horizontal, PartStyle.inset)
            } else {
                PartCard(note: "As soon as one of them is in your library, it’s put into its playlists and leaves this list.") {
                    LabeledContent(songs(missing.songs.count)) { Text(count(groups.count { $0.isAlbum })).foregroundStyle(.secondary) }
                    #if !STORE
                    if Lidarr.shared.isOn { all }
                    #endif
                    PartAction(Platform.isTouch ? "Copy List" : "As Text", "Copy List") {
                        #if os(macOS)
                        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(missing.asText, forType: .string)
                        #else
                        UIPasteboard.general.string = missing.asText
                        #endif
                        Haptics.drop(); LibraryStore.shared.notice = say("Copied")
                    }
                    PartAction(Platform.isTouch ? "Clear List…" : "All of Them", "Clear List…", destroys: true) { asked = Question(title: say("Clear the list?"), message: say("viebTune then no longer puts these songs into their playlists when they arrive."), verb: say("Clear List")) { missing.clear() } }
                }
                #if !STORE
                if !Lidarr.shared.isOn { PartCard(note: "Connected to Lidarr, viebTune can request them for you.") { PartLink("Requests", page: "requests") } }
                #endif
                LazyVStack(spacing: 0) {
                    ForEach(groups.prefix(limit)) { group in
                        VStack(spacing: 0) {
                            if group.id != groups.first?.id { Divider().padding(.leading, PartStyle.inset + 56).padding(.trailing, PartStyle.inset) }
                            row(group).padding(.horizontal, PartStyle.inset).padding(.vertical, 8)
                        }
                    }
                }
                .partCard()
                if groups.count > limit { Button("Show More") { limit += 200 }.buttonStyle(SoftButton()).frame(maxWidth: .infinity) }
            }
        }
        .asks($asked)
        // The message that leads here has done its job.
        .onAppear { if LibraryStore.shared.offer?.leads == "transfer/missing" { LibraryStore.shared.notice = nil } }
    }

    #if !STORE
    @ViewBuilder private var all: some View {
        let open = missing.open
        if missing.isAskingForAll { LabeledContent { Button("Stop") { missing.stopAsking() } } label: { Text("Requesting…"); Text("\(open.count) to go").monospacedDigit().contentTransition(.numericText()) } }
        else if !open.isEmpty {
            PartAction(Platform.isTouch ? "Request All…" : "On Lidarr", "Request All…") {
                asked = Question(title: open.count == 1 ? say("Request one album?") : say("Request \(open.count) albums?"), message: say("Lidarr downloads whole albums, also if only one song of them is missing."), verb: say("Request All"), isHarmless: true) { missing.requestAll() }
            }
        }
    }
    @ViewBuilder private func request(_ group: MissingSongs.Group) -> some View {
        switch missing.requests[group.id] {
        case .asking: ProgressView().controlSize(.small).frame(width: 30)
        case .notFound: Text("Not Found").font(.partSmall).foregroundStyle(.secondary)
        default:
            if group.isAsked { Label("Requested", systemImage: "checkmark").font(.partSmall).foregroundStyle(.secondary) }
            else { Button("Request") { Haptics.tap(); Task { await missing.request(group) } }.buttonStyle(SoftButton(small: true)).disabled(missing.isAskingForAll) }
        }
    }
    #endif

    private func row(_ group: MissingSongs.Group) -> some View {
        let isOpen = open.contains(group.id), detail = [group.artist, group.year.map(String.init), group.isAlbum ? songs(group.songs.count) : nil].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " • ")
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Button { Haptics.tick(); withAnimation(.smooth(duration: 0.28)) { if open.remove(group.id) == nil { open.insert(group.id) } } } label: {
                    HStack(spacing: 12) {
                        FileCover(name: group.cover).frame(width: 44, height: 44)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(group.title)
                            Text(detail).font(.partSmall).foregroundStyle(.secondary)
                            #if !STORE
                            if case .failed(let why) = missing.requests[group.id] { Text(why).font(.partSmall).foregroundStyle(.red).lineLimit(2) }
                            #endif
                        }
                        .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(!group.isAlbum).accessibilityHint(group.isAlbum ? Text("Shows the songs") : Text(""))
                #if !STORE
                if Lidarr.shared.isOn { request(group).fixedSize() }
                #endif
                Button { Haptics.tick(); missing.remove(group) } label: { Image(systemName: "xmark").font(.scaled(size: 11, weight: .bold)).foregroundStyle(.secondary).frame(width: 28, height: 28).contentShape(Rectangle()) }
                    .buttonStyle(.plain).help("Take it off the list").accessibilityLabel("Remove \(group.title)")
            }
            if isOpen {
                VStack(spacing: 0) {
                    ForEach(group.songs) { song in
                        HStack(spacing: 8) {
                            Text(song.track.map(String.init) ?? "").foregroundStyle(.tertiary).monospacedDigit().frame(width: 22, alignment: .trailing)
                            Text(song.title).lineLimit(1)
                            Spacer(minLength: 0)
                            if let seconds = song.seconds { Text(seconds.clock).foregroundStyle(.secondary).monospacedDigit() }
                            Button { Haptics.tick(); missing.remove(song) } label: { Image(systemName: "xmark").font(.scaled(size: 9, weight: .bold)).foregroundStyle(.tertiary).frame(width: 28, height: 26).contentShape(Rectangle()) }
                                .buttonStyle(.plain).accessibilityLabel("Remove \(song.title)")
                        }
                        .font(.partSmall)
                    }
                }
                .padding(.leading, 26).transition(.opacity)
            }
        }
    }
}
