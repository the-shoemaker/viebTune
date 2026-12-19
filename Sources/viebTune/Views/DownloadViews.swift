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
            case .failed: Image(systemName: "exclamationmark.circle").font(.system(size: size)).foregroundStyle(.orange).help("Couldn’t be downloaded").accessibilityLabel("Download failed")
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
                .menuIndicator(.hidden).help(downloads.obstacle ?? "\(Int(value * 100)) % downloaded").accessibilityLabel("Downloading, \(Int(value * 100)) percent")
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

/// For context menus.
struct DownloadMenuItem: View {
    let item: Item
    private var downloads: Downloads { .shared }

    var body: some View {
        switch downloads.state(of: item) {
        case .none: Button("Download", systemImage: "arrow.down.circle") { downloads.add(item) }
        case .failed: Button("Try Download Again", systemImage: "arrow.clockwise") { downloads.add(item) }
        case .loading: Button(role: .destructive) { downloads.remove(item) } label: { TrashLabel("Cancel Download") }
        case .done: Button(role: .destructive) { Navigator.shared.prompt = .ask(.removeDownload(item)) } label: { TrashLabel("Remove Download…") }
        }
    }
}

/// "12 of 40" with a ring, for the sidebar and the library list.
struct DownloadBadge: View {
    var body: some View {
        let progress = Downloads.shared.progress
        HStack(spacing: 6) {
            Text("\(progress.done) of \(progress.total)").font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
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
                    Text(downloads.obstacle ?? (progress.total == progress.done ? "Getting ready…" : "Downloading")).fontWeight(.medium)
                    Text("\(progress.done) of \(songs(progress.total))" + (downloads.left > 0 ? " • \(downloads.left.formatted(.byteCount(style: .file))) left" : "")).font(.system(size: rowFont - 1.5)).foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer()
                Button { Haptics.tap(); downloads.pause(!downloads.isPaused) } label: { Image(systemName: downloads.isPaused ? "play.fill" : "pause.fill") }
                    .buttonStyle(QuietButton(round: true, small: true)).help(downloads.isPaused ? "Continue" : "Pause").accessibilityLabel(downloads.isPaused ? "Continue" : "Pause")
            }
            .font(.system(size: rowFont))
        }
        if !downloads.isBusy, downloads.isShrinking {
            HStack(spacing: 12) { ProgressView().controlSize(.small).frame(width: 26); Text("Making songs smaller…").foregroundStyle(.secondary) }.font(.system(size: rowFont))
        }
        if progress.failed > 0 {
            HStack(spacing: 12) {
                Image(systemName: "exclamationmark.circle").font(.system(size: 20)).foregroundStyle(.orange).frame(width: 26)
                Text("\(songs(progress.failed)) couldn’t be downloaded")
                Spacer()
                Button("Try Again") { downloads.retry() }.buttonStyle(QuietButton(small: true))
            }
            .font(.system(size: rowFont))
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
                        PageTitle("Downloaded").padding(.horizontal, pageMargin)
                        if downloads.isBusy || downloads.progress.failed > 0 { VStack(spacing: 12) { DownloadStatus() }.padding(.horizontal, pageMargin) }
                        ForEach([(Item.Kind.playlist, "Playlists"), (.album, "Albums"), (.artist, "Artists"), (.collection, "Collections")], id: \.1) { kind, title in
                            let items = downloads.packs.map(\.item).filter { $0.kind == kind }
                            if !items.isEmpty { Shelf(title: title, items: items) }
                        }
                        if !tracks.isEmpty {
                            VStack(alignment: .leading, spacing: 12) {
                                HStack {
                                    Text("Songs").font(.system(size: 19, weight: .bold))
                                    Spacer()
                                    SortMenu(sorting: $order, options: SortOrder.options(for: .track).filter { $0 != .own })
                                    Button("Shuffle", systemImage: "shuffle") { Player.shared.play(tracks, shuffled: true, title: "Downloaded") }.buttonStyle(QuietButton(small: true))
                                }
                                TrackList(tracks: tracks, style: .mixed, title: "Downloaded")
                            }
                            .padding(.horizontal, pageMargin)
                        }
                    }
                    .padding(.top, pageTop).padding(.bottom, 28).holdsPlace()
                }
            }
        }
    }
}

/// How downloads work and what they take up. The list itself has a page of its own.
struct DownloadSettings: View {
    private var downloads: Downloads { .shared }
    private var store: LibraryStore { .shared }
    @AppStorage("downloadQuality") private var quality = Quality.original
    @AppStorage("downloadsMobile") private var mobile = false
    @AppStorage("audioCacheGB") private var cacheGB = 4.0
    @State private var cached: Int64 = 0
    @State private var free: Int64 = 0

    private func text(_ bytes: Int64) -> String { bytes.formatted(.byteCount(style: .file)) }

    var body: some View {
        Section {
            StorageBar(downloads: downloads.totalSize, cached: cached, free: free)
            DownloadStatus()
            NavigationLink { DownloadManager() } label: {
                LabeledContent("Manage Downloads", value: downloads.packs.isEmpty ? "None" : "\(downloads.packs.count)")
            }
        }
        Section {
            Picker("Quality", selection: $quality) { ForEach(Quality.forDownloads) { Text($0.title).tag($0) } }
            Picker("Download Over", selection: $mobile) { Text("Wi-Fi Only").tag(false); Text("Wi-Fi and \(Platform.mobileNet)").tag(true) }
                .onChange(of: mobile) { downloads.rulesChanged() }
        } footer: { if quality != .original { Text("Songs arrive as originals and are then made smaller on this \(Platform.device).") } }
        Section {
            Switch("Offline Mode", isOn: Binding(get: { store.offlineMode }, set: { store.offlineMode = $0 }))
        }
        Section {
            Picker("Keep Played Songs", selection: $cacheGB) {
                Text("Up to 1 GB").tag(1.0); Text("Up to 4 GB").tag(4.0); Text("Up to 10 GB").tag(10.0); Text("Up to 30 GB").tag(30.0)
            }
            .onChange(of: cacheGB) { AudioCache.prune() }
            LabeledContent("Used") {
                HStack {
                    Text(text(cached)).foregroundStyle(.secondary)
                    AskButton("Clear…", Question(title: "Clear played songs?", message: "They’re loaded from your server again when you play them. Downloads stay.", verb: "Clear") { AudioCache.clear(); measure() }).disabled(cached == 0)
                }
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
    private enum Order: String, CaseIterable { case size, date, name; var title: String { self == .size ? "Size" : self == .date ? "Date" : "Name" } }
    private var downloads: Downloads { .shared }
    @AppStorage("downloadOrder") private var order = Order.size
    @State private var asked: Question?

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
        Form {
            if sorted.isEmpty { Text("Nothing downloaded yet.").foregroundStyle(.secondary) }
            else {
                Section {
                    Picker("Sort By", selection: $order.animation()) { ForEach(Order.allCases, id: \.self) { Text($0.title).tag($0) } }
                    AskButton("Remove All (\(text(downloads.totalSize)))…", Question(title: "Remove all downloads?", message: "That frees \(text(downloads.totalSize)). The music stays on your server.", verb: "Remove All") { downloads.removeAll() })
                }
                Section {
                    ForEach(sorted, id: \.pack.id) { pack, size in row(pack, size) }
                        .onDelete { offsets in if let i = offsets.first { asked = .removeDownload(sorted[i].pack.item) } }
                }
            }
        }
        .formStyle(.grouped)
        .asks($asked)
        .navigationTitle("Manage Downloads")
        #if os(iOS)
        .toolbarTitleDisplayMode(.inline)
        #endif
    }

    private func row(_ pack: Downloads.Pack, _ size: Int64) -> some View {
        let item = pack.item
        return HStack(spacing: 12) {
            Artwork(path: item.thumb, pixels: 120, shape: item.kind == .artist ? .circle : .rounded(6)).frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).lineLimit(1)
                Text([item.kind.rawValue.capitalized, item.kind == .track ? nil : songs(pack.songs.count), size > 0 ? text(size) : nil].compactMap { $0 }.joined(separator: " • "))
                    .font(.system(size: rowFont - 1.5)).foregroundStyle(.secondary).lineLimit(1)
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
        .font(.system(size: rowFont - 1)).lineLimit(1).accessibilityElement(children: .combine)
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
                line("Downloads", downloads, 0.85)
                line("Played Songs", cached, 0.4)
                line("Free on This \(Platform.device)", free, nil)
            }
            .padding(.top, 2)
        }
        .padding(.vertical, 6)
    }
}
