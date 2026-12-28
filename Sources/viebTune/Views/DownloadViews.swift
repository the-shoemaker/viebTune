import SwiftUI

/// A ring that fills up.
struct ProgressRing: View {
    let value: Double
    var width: CGFloat = 2

    var body: some View {
        ZStack {
            Circle().stroke(.primary.opacity(0.18), lineWidth: width)
            Circle().trim(from: 0, to: max(value, 0.03)).stroke(.primary, style: StrokeStyle(lineWidth: width, lineCap: .round)).rotationEffect(.degrees(-90))
                .animation(.smooth(duration: 0.4), value: value)
        }
        .padding(width / 2)
    }
}

/// Small sign beside a title: on its way, here, or failed. Nothing if it isn't downloaded.
struct DownloadMark: View {
    let item: Item
    var size: CGFloat = 12

    var body: some View {
        Group {
            switch Downloads.shared.state(of: item) {
            case .none: EmptyView()
            case .loading(let value): ProgressRing(value: value, width: 1.6).frame(width: size, height: size).foregroundStyle(Color.primary.opacity(0.8)).accessibilityLabel("Downloading")
            case .failed: Image(systemName: "exclamationmark.circle").font(.scaled(size: size)).foregroundStyle(.orange).help("Couldn’t be downloaded").accessibilityLabel("Download failed")
            case .done where item.kind == .track && !Extras.shared.songMarks: EmptyView()
            case .done: DownloadIcon(filled: true).frame(width: size, height: size).foregroundStyle(Color.primary.opacity(0.8)).help("Downloaded").accessibilityLabel("Downloaded")
            }
        }
        .transition(.opacity)
    }
}

/// An arrow in a circle: an outline to download, filled when it's there.
struct DownloadIcon: View {
    let filled: Bool

    private struct Drawing: Shape {
        let filled: Bool
        func path(in rect: CGRect) -> Path {
            var arrow = Path()
            arrow.move(to: CGPoint(x: 24, y: 14.5)); arrow.addCurve(to: CGPoint(x: 24, y: 27.8), control1: CGPoint(x: 24.3, y: 19), control2: CGPoint(x: 24.2, y: 23.5))
            arrow.move(to: CGPoint(x: 17.8, y: 23.2)); arrow.addCurve(to: CGPoint(x: 24, y: 30.7), control1: CGPoint(x: 19.7, y: 26), control2: CGPoint(x: 21.7, y: 28.5))
            arrow.addCurve(to: CGPoint(x: 30.2, y: 23.1), control1: CGPoint(x: 26.3, y: 28.4), control2: CGPoint(x: 28.4, y: 25.9))
            let line = arrow.strokedPath(StrokeStyle(lineWidth: 3.4, lineCap: .round, lineJoin: .round))
            let edge = CGRect(x: 6.3, y: 6.3, width: 35.4, height: 35.4), disc = Path(ellipseIn: edge)
            let drawn = filled ? disc.subtracting(line) : disc.subtracting(Path(ellipseIn: edge.insetBy(dx: 3.4, dy: 3.4))).union(line)
            let scale = min(rect.width, rect.height) / edge.width
            return drawn.applying(CGAffineTransform(translationX: -edge.midX, y: -edge.midY).concatenating(CGAffineTransform(scaleX: scale, y: scale)).concatenating(CGAffineTransform(translationX: rect.midX, y: rect.midY)))
        }
    }
    /// A picture, not a shape: on glass, shapes count as backgrounds and turn grey.
    private static func picture(_ filled: Bool) -> Image {
        Image(size: CGSize(width: 24, height: 24)) { $0.fill(Drawing(filled: filled).path(in: CGRect(x: 0, y: 0, width: 24, height: 24)), with: .color(.black)) }.renderingMode(.template).resizable()
    }
    var body: some View { Self.picture(filled).aspectRatio(1, contentMode: .fit).transition(.opacity) }
}

/// The button on the page of an album, artist or playlist.
struct DownloadButton: View {
    let item: Item
    private var downloads: Downloads { .shared }
    @State private var asked: Question?

    var body: some View {
        let state = downloads.state(of: item)
        Group {
            switch state {
            case .none, .failed:
                Button { Haptics.tap(); downloads.add(item) } label: {
                    if state == .failed { Image(systemName: "exclamationmark.arrow.circlepath").fontWeight(.semibold) } else { DownloadIcon(filled: false).frame(width: 19, height: 19) }
                }
                    .help(state == .failed ? "Try the download again" : "Download to listen without a connection").accessibilityLabel(state == .failed ? "Try Again" : "Download")
            case .loading(let value):
                Menu {
                    if let obstacle = downloads.obstacle { Text(obstacle) }
                    Button(role: .destructive) { downloads.remove(item) } label: { TrashLabel("Cancel Download") }
                } label: {
                    ProgressRing(value: value, width: 2.5).frame(width: 18, height: 18)
                        .overlay { RoundedRectangle(cornerRadius: 1.5).frame(width: 6, height: 6) }
                }
                .menuIndicator(.hidden).help(downloads.obstacle ?? say("\(Int(value * 100)) % downloaded")).accessibilityLabel("Downloading, \(Int(value * 100)) percent")
            case .done:
                Menu {
                    Text(downloads.size(of: item).formatted(.byteCount(style: .file)))
                    Button(role: .destructive) { asked = .removeDownload(item) } label: { TrashLabel("Remove Download…") }
                } label: {
                    // The same glass, only the sign in it is filled.
                    DownloadIcon(filled: true).frame(width: 19, height: 19)
                }
                .menuIndicator(.hidden).help("Downloaded").accessibilityLabel("Downloaded")
            }
        }
        .buttonStyle(QuietButton(round: true))
        .asks($asked)
        .contentTransition(.symbolEffect(.replace))
        .animation(.smooth(duration: 0.25), value: state == .done)
    }
}

/// For context menus. A song can bring its album or artist along, an album its artist: the one pressed on comes first.
struct DownloadMenuItem: View {
    let item: Item
    private var downloads: Downloads { .shared }

    var body: some View {
        let more = wider
        if more.isEmpty { own(nil) } else {
            Menu("Download", systemImage: "arrow.down.circle") {
                own(item.kind == .track ? say("This Song") : say("This Album"))
                Divider()
                ForEach(more, id: \.ratingKey) { whole in
                    Button(whole.kind == .album ? "Whole Album" : "Everything by \(whole.title)", systemImage: whole.kind == .album ? "square.stack" : "music.microphone") {
                        downloads.add([item] + more.prefix { $0.ratingKey != whole.ratingKey } + [whole])
                    }
                }
            }
        }
    }

    /// Named after what it is when it sits beside the album and artist.
    @ViewBuilder private func own(_ name: String?) -> some View {
        switch downloads.state(of: item) {
        case .none: Button(name ?? say("Download"), systemImage: "arrow.down.circle") { downloads.add(item) }
        case .failed: Button(name.map { "Try \($0) Again" } ?? "Try Download Again", systemImage: "arrow.clockwise") { downloads.add(item) }
        case .loading: Button(role: .destructive) { downloads.remove(item) } label: { TrashLabel(name.map { "Stop Downloading \($0)" } ?? "Cancel Download") }
        case .done: Button(role: .destructive) { Navigator.shared.prompt = .ask(.removeDownload(item)) } label: { TrashLabel(name.map { "Remove \($0)…" } ?? "Remove Download…") }
        }
    }

    /// The album and artist that aren't downloaded yet. Not "Various Artists": that would be half the library.
    private var wider: [Item] {
        var all: [Item] = []
        if item.kind == .track, let id = item.parentRatingKey, !id.isEmpty {
            all.append(Item(kind: .album, ratingKey: id, key: "", title: item.parentTitle ?? say("Album"), smart: false))
        }
        let artist = item.kind == .track ? (item.grandparentRatingKey, item.grandparentTitle) : item.kind == .album ? (item.parentRatingKey, item.parentTitle) : (nil, nil)
        if let id = artist.0, !id.isEmpty, let name = artist.1, !name.isEmpty, name.lowercased() != "various artists" {
            all.append(Item(kind: .artist, ratingKey: id, key: "", title: name, smart: false))
        }
        return all.filter { downloads.state(of: $0) == .none }
    }
}

/// "12 of 40" with a ring, for the sidebar and the library list.
struct DownloadBadge: View {
    var body: some View {
        let progress = Downloads.shared.progress
        HStack(spacing: 6) {
            Text("\(progress.done) of \(progress.total)").font(.scaled(size: 11)).monospacedDigit().foregroundStyle(.secondary)
            ProgressRing(value: Double(progress.done) / Double(max(progress.total, 1)), width: 2).frame(width: 14, height: 14).foregroundStyle(.secondary)
        }
    }
}

/// What's going on overall: shown on the Downloaded page and in the manager while there's something to do.
struct DownloadStatus: View {
    private var downloads: Downloads { .shared }

    var body: some View {
        let progress = downloads.progress
        if downloads.isBusy {
            let waiting = downloads.fractions.values.reduce(0, +)
            HStack(spacing: 12) {
                ProgressRing(value: progress.total > 0 ? (Double(progress.done) + waiting) / Double(progress.total) : 0, width: 3).frame(width: 26, height: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(downloads.obstacle ?? (progress.total == progress.done ? say("Getting ready…") : say("Downloading"))).fontWeight(.medium)
                    Text(say("\(progress.done) of \(songs(progress.total))") + (downloads.left > 0 ? say(" • \(downloads.left.formatted(.byteCount(style: .file))) left") : "")).font(.scaled(size: rowFont - 1.5)).foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer()
                Button { Haptics.tap(); downloads.pause(!downloads.isPaused) } label: { Image(systemName: downloads.isPaused ? "play.fill" : "pause.fill") }
                    .buttonStyle(QuietButton(round: true, small: true)).help(downloads.isPaused ? "Continue" : "Pause").accessibilityLabel(downloads.isPaused ? "Continue" : "Pause")
            }
            .font(.scaled(size: rowFont))
        }
        if !downloads.isBusy, downloads.isShrinking {
            HStack(spacing: 12) { ProgressView().controlSize(.small).frame(width: 26); Text("Making songs smaller…").foregroundStyle(.secondary) }.font(.scaled(size: rowFont))
        }
        if progress.failed > 0 {
            HStack(spacing: 12) {
                Image(systemName: "exclamationmark.circle").font(.scaled(size: 20)).foregroundStyle(.orange).frame(width: 26)
                Text("\(songs(progress.failed)) couldn’t be downloaded")
                Spacer()
                Button("Try Again") { downloads.retry() }.buttonStyle(QuietButton(small: true))
            }
            .font(.scaled(size: rowFont))
        }
    }
}

/// Everything that plays without a connection.
struct DownloadedPage: View {
    private var downloads: Downloads { .shared }
    @AppStorage("sort.downloaded") private var order = Sorting(.artist)

    var body: some View {
        let tracks = order.sort(downloads.tracks.sorted(by: Item.albumOrder))
        Group {
            if downloads.songs.isEmpty, downloads.preparing.isEmpty {
                ContentUnavailableView("Nothing Downloaded", systemImage: "arrow.down.circle", description: Text("Download albums, playlists, artists or songs from their menu and listen without a connection."))
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 28) {
                        PageHeading(say("Downloaded")).padding(.horizontal, pageMargin)
                        if downloads.isBusy || downloads.progress.failed > 0 { VStack(spacing: 12) { DownloadStatus() }.padding(.horizontal, pageMargin) }
                        ForEach([(Item.Kind.playlist, say("Playlists")), (.album, say("Albums")), (.artist, say("Artists")), (.collection, say("Collections"))], id: \.1) { kind, title in
                            let items = downloads.packs.map(\.item).filter { $0.kind == kind }
                            if !items.isEmpty { Shelf(title: title, items: items) }
                        }
                        if !tracks.isEmpty {
                            VStack(alignment: .leading, spacing: 12) {
                                HStack {
                                    Text("Songs").font(.scaled(size: 19, weight: .bold))
                                    Spacer()
                                    SortMenu(sorting: $order, options: SortOrder.options(for: .track).filter { $0 != .own })
                                    Button("Shuffle", systemImage: "shuffle") { Player.shared.play(tracks, shuffled: true, title: say("Downloaded")) }.buttonStyle(QuietButton(small: true))
                                }
                                TrackList(tracks: tracks, style: .mixed, title: say("Downloaded"))
                            }
                            .padding(.horizontal, pageMargin)
                        }
                    }
                    .padding(.top, pageTopRoom).padding(.bottom, 28).holdsPlace()
                }
            }
        }
    }
}

/// How downloads work and what they take up. The list itself has a page of its own.
struct DownloadsPage: View {
    private var downloads: Downloads { .shared }
    private var store: LibraryStore { .shared }
    @AppStorage("downloadQuality") private var quality = Quality.original
    @AppStorage("downloadsMobile") private var mobile = false
    @AppStorage("audioCacheGB") private var cacheGB = 4.0
    @State private var cached: Int64 = 0
    @State private var free: Int64 = 0

    private func text(_ bytes: Int64) -> String { bytes.formatted(.byteCount(style: .file)) }

    var body: some View {
        PartPage("Downloads") {
            PartCard {
                StorageBar(downloads: downloads.totalSize, cached: cached, free: free).spot("Storage")
                DownloadStatus()
                PartLink("Manage Downloads", value: downloads.packs.isEmpty ? say("None") : "\(downloads.packs.count)", page: "downloads/list").spot("Manage Downloads")
            }
            PartCard(nil, note: quality == .original ? nil : say("Songs arrive as originals and are then made smaller on this \(Platform.device).")) {
                PartPicker("Quality", selection: $quality) { ForEach(Quality.forDownloads) { Text($0.title).tag($0) } }.spot("downloads/Quality")
                PartPicker("Download Over", selection: $mobile) { Text("Wi-Fi Only").tag(false); Text("Wi-Fi and \(Platform.mobileNet)").tag(true) }
                    .onChange(of: mobile) { downloads.rulesChanged() }.spot("Download Over")
            }
            PartCard { Switch("Offline Mode", isOn: Binding(get: { store.offlineMode }, set: { store.offlineMode = $0 })).spot("Offline Mode") }
            PartCard {
                PartPicker("Keep Played Songs", selection: $cacheGB) { ForEach([1.0, 4, 10, 30], id: \.self) { Text("Up to \(Int($0)) GB").tag($0) } }
                    .onChange(of: cacheGB) { AudioCache.prune() }
                    .spot("Keep Played Songs")
                LabeledContent("Used") {
                    Text(text(cached))
                    AskButton(say("Clear…"), Question(title: say("Clear played songs?"), message: say("They’re loaded from your server again when you play them. Downloads stay."), verb: say("Clear")) { AudioCache.clear(); measure() }).disabled(cached == 0)
                }
                .spot("Used")
            }
        }
        .onAppear(perform: measure)
        .onChange(of: downloads.progress.done) { measure() }
    }

    private func measure() {
        Task {
            let (a, b) = await Task.detached { (AudioCache.size(), Storage.free) }.value
            withAnimation(.smooth(duration: 0.3)) { cached = a; free = b }
        }
    }
}

/// Everything you've downloaded, to see what takes up room and get rid of it.
struct DownloadManager: View {
    private enum Order: String, CaseIterable { case size, date, name; var title: String { self == .size ? say("Size") : self == .date ? say("Date") : say("Name") } }
    private var downloads: Downloads { .shared }
    @AppStorage("downloadOrder") private var order = Order.size

    private func text(_ bytes: Int64) -> String { bytes.formatted(.byteCount(style: .file)) }

    private var sorted: [(pack: Downloads.Pack, size: Int64)] {
        let all = downloads.packs.map { (pack: $0, size: downloads.size(of: $0.item)) }
        switch order {
        case .size: return all.sorted { $0.size > $1.size }
        case .date: return all
        case .name: return all.sorted { $0.pack.item.title.localizedStandardCompare($1.pack.item.title) == .orderedAscending }
        }
    }

    var body: some View {
        let sorted = sorted
        PartPage("Manage Downloads") {
            if sorted.isEmpty { Text("Nothing downloaded yet.").foregroundStyle(.secondary).padding(.horizontal, PartStyle.inset) }
            else {
                PartCard {
                    PartPicker("Sort By", selection: $order.animation()) { ForEach(Order.allCases, id: \.self) { Text($0.title).tag($0) } }
                    LabeledContent("All Downloads") {
                        Text(text(downloads.totalSize))
                        AskButton(say("Remove All…"), Question(title: say("Remove all downloads?"), message: say("That frees \(text(downloads.totalSize)). The music stays on your server."), verb: say("Remove All")) { downloads.removeAll() })
                    }
                }
                // Not rows of a card, which would all be made at once: there can be hundreds.
                LazyVStack(spacing: 0) {
                    ForEach(sorted, id: \.pack.id) { pack, size in
                        VStack(spacing: 0) {
                            if pack.id != sorted.first?.pack.id { Divider().padding(.leading, PartStyle.inset + 52).padding(.trailing, PartStyle.inset) }
                            row(pack, size).padding(.horizontal, PartStyle.inset).padding(.vertical, 7)
                        }
                    }
                }
                .partCard()
            }
        }
    }

    private func row(_ pack: Downloads.Pack, _ size: Int64) -> some View {
        let item = pack.item
        return HStack(spacing: 12) {
            Artwork(path: item.thumb, pixels: 120, shape: item.kind == .artist ? .circle : .rounded(6)).frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).lineLimit(1)
                Text([item.kind.title, item.kind == .track ? nil : songs(pack.songs.count), size > 0 ? text(size) : nil].compactMap { $0 }.joined(separator: " • "))
                    .font(.partSmall).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if downloads.state(of: item) != .done { DownloadMark(item: item, size: 16) }
            AskButton(question: .removeDownload(item)) { Image(systemName: "trash").foregroundStyle(.red).frame(width: 28, height: 28).contentShape(Rectangle()) }
                .buttonStyle(.plain).help("Remove this download").accessibilityLabel("Remove \(item.title)")
        }
    }
}

private struct StorageBar: View {
    let downloads: Int64, cached: Int64, free: Int64

    /// One line each: beside each other they cut each other off.
    private func line(_ name: String, _ bytes: Int64, _ opacity: Double?) -> some View {
        HStack(spacing: 8) {
            Circle().fill(.primary.opacity(opacity ?? 0)).overlay { if opacity == nil { Circle().strokeBorder(.primary.opacity(0.3), lineWidth: 1) } }.frame(width: 8, height: 8)
            Text(name)
            Spacer(minLength: 12)
            Text(bytes.formatted(.byteCount(style: .file))).foregroundStyle(.secondary).monospacedDigit().fixedSize()
        }
        .font(.scaled(size: rowFont - 1)).lineLimit(1).accessibilityElement(children: .combine)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            GeometryReader { geo in
                let total = max(Double(downloads + cached), 1)
                // Only what the app takes: beside a whole disk it would be a sliver.
                HStack(spacing: downloads > 0 && cached > 0 ? 1.5 : 0) {
                    Rectangle().fill(.primary.opacity(0.85)).frame(width: downloads > 0 ? min(max(geo.size.width * Double(downloads) / total, 5), geo.size.width - (cached > 0 ? 6 : 0)) : 0)
                    Rectangle().fill(.primary.opacity(0.4)).frame(width: cached > 0 ? nil : 0)
                }
                .background(.primary.opacity(0.1))
                .clipShape(.capsule)
            }
            .frame(height: 10)
            .accessibilityHidden(true)
            VStack(spacing: 7) {
                line(say("Downloads"), downloads, 0.85)
                line(say("Played Songs"), cached, 0.4)
                line(say("Free on This \(Platform.device)"), free, nil)
            }
            .padding(.top, 2)
        }
        .padding(.vertical, 6)
    }
}
