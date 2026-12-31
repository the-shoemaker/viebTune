import SwiftUI

/// An album, playlist, collection or artist.
struct ItemPage: View {
    let item: Item
    @State private var songs: [Item]?
    /// An artist's albums, or what's in a collection.
    @State private var inside: [Item] = []
    @State private var problem: String?
    @State private var veil = 0.0
    private var store: LibraryStore { .shared }

    /// In steps, so not every pixel of scrolling draws the page again.
    private nonisolated static func veil(_ scrolled: CGFloat) -> Double { let part = min(max(Double(scrolled) / 110, 0), 1); return (part * 20).rounded() / 20 }

    private var showsAlbums: Bool { item.kind == .artist || item.kind == .collection }

    var body: some View {
        List {
            // The cover is the page itself, the name lies on its lower edge.
            VStack(alignment: .leading, spacing: 1) {
                Spacer(minLength: 0)
                Text(item.title).font(.system(size: 21, weight: .bold)).lineLimit(2).minimumScaleFactor(0.75)
                if !about.isEmpty { Text(about).font(.footnote.weight(.medium)).foregroundStyle(.white.opacity(0.75)).lineLimit(1).minimumScaleFactor(0.85) }
            }
            .shadow(color: .black.opacity(0.55), radius: 7)
            .frame(maxWidth: .infinity, minHeight: isSmallWatch ? 78 : 96, alignment: .leading)
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
            .listRowBackground(Color.clear).listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 3, trailing: 8))
            PlayButtons(songs: { try await all() }, list: item)
            DownloadRow(item: item)
            if let problem { Text(problem).font(.footnote).foregroundStyle(.secondary).listRowBackground(Color.clear) }
            if showsAlbums { ForEach(inside) { ItemButton(item: $0) } }
            else if let songs {
                if songs.isEmpty { Empty(title: "Nothing here yet", symbol: "music.note") }
                ForEach(Array(songs.enumerated()), id: \.element.id) { i, song in
                    Pressable(item: song) { play(songs, from: i, in: item) } label: { SongRow(song: song, onAlbum: item.kind == .album) }.queueActions(song)
                }
            }
            if problem == nil, showsAlbums ? inside.isEmpty : songs == nil { HStack { Spacer(); ProgressView(); Spacer() }.listRowBackground(Color.clear) }
        }
        .listItemTint(.white.opacity(0.13))
        #if DEV
        .defaultScrollAnchor(UserDefaults.standard.bool(forKey: "fromBelow") ? .bottom : .top)
        #endif
        .onScrollGeometryChange(for: Double.self) { geo in Self.veil(geo.contentOffset.y + geo.contentInsets.top) } action: { _, new in veil = new }
        .containerBackground(for: .navigation) { if item.thumb == nil { Page.list(item.kind == .artist ? .artists : .albums).tone.opacity(0.35).ignoresSafeArea() } else { Backdrop(path: item.thumb, isBare: true, veil: veil) } }
        .playerButton()
        .task(id: "\(store.isOffline) \(store.playlistRevision)") { await load() }
    }

    private var about: String {
        switch item.kind {
        case .album: [item.artistName, item.year.map(String.init)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        case .playlist:
            songs.map { all in
                let minutes = Int(all.reduce(0) { $0 + $1.seconds } / 60)
                return counted(all.count) + " · " + (minutes < 60 ? say("\(minutes) min") : say("\(minutes / 60) h \(minutes % 60) min"))
            } ?? item.detail
        default: ""
        }
    }

    private func all() async throws -> [Item] { if let songs { songs } else { try await store.tracks(for: item) } }

    private func load() async {
        problem = nil
        do {
            switch item.kind {
            case .artist:
                let id = item.ratingKey
                if store.isOffline { inside = (store.albums ?? []).filter { album in album.parentRatingKey.map { Autoplay.same($0, id) } ?? false } }
                else if let client = store.client, let library = store.library { inside = try await client.albums(ofArtist: id, library: library.id) }
                if inside.isEmpty { problem = say("No albums here.") }
            case .collection:
                inside = try await store.client?.collectionItems(item.ratingKey) ?? []
                if store.isOffline { inside = inside.filter(Downloads.shared.holds) }
                if inside.isEmpty { problem = say("Nothing here yet") }
            default: songs = try await store.tracks(for: item)
            }
        } catch {
            if songs == nil, inside.isEmpty { problem = store.isOffline ? say("This isn’t downloaded, and your server can’t be reached.") : error.localizedDescription }
        }
    }
}
private func counted(_ n: Int) -> String { songs(n) }

struct PlayButtons: View {
    let songs: () async throws -> [Item]
    let list: Item?
    @State private var isBusy = false

    var body: some View {
        HStack(spacing: 6) {
            button("Play", "play.fill", shuffled: false)
            button("Shuffle", "shuffle", shuffled: true)
            if let list {
                Button { Haptics.tap(); Navigator.shared.acting = .init(item: list) } label: { Image(systemName: "ellipsis").font(.system(size: 17, weight: .semibold)).frame(width: 42, height: 42) }
                    .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .circle).accessibilityLabel("More")
            }
        }
        .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
        .disabled(isBusy)
    }

    private func button(_ title: LocalizedStringResource, _ symbol: String, shuffled: Bool) -> some View {
        Button {
            isBusy = true
            Task {
                defer { isBusy = false }
                // Songs of an artist are looked up first.
                let all = ((try? await songs()) ?? []).filter(Player.shared.isAvailable)
                guard !all.isEmpty else { LibraryStore.shared.notice = say("There’s nothing here that can play right now."); return }
                play(all, shuffled: shuffled, in: list)
            }
        } label: { Image(systemName: symbol).font(.system(size: 17, weight: .semibold)).foregroundStyle(shuffled ? .white : .black).frame(maxWidth: shuffled && list != nil ? 42 : .infinity).frame(height: 42) }
            .buttonStyle(.plain).glassEffect(shuffled ? .regular.interactive() : .regular.tint(.white).interactive(), in: .capsule).accessibilityLabel(Text(title))
    }
}

/// Download, how far it is, and what to do with it once it's here.
struct DownloadRow: View {
    let item: Item
    @State private var asks = false
    private var downloads: Downloads { .shared }

    var body: some View {
        let state = downloads.state(of: item)
        Button {
            Haptics.tap()
            switch state { case .none, .failed: downloads.add(item); default: asks = true }
        } label: {
            HStack(spacing: 9) {
                switch state {
                case .none: Image(systemName: "arrow.down.circle").foregroundStyle(.pink)
                case .failed: Image(systemName: "exclamationmark.arrow.circlepath").foregroundStyle(.orange)
                case .loading(let value): Ring(value: value, width: 2.5).frame(width: 18, height: 18)
                case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title(state)).lineLimit(1).minimumScaleFactor(0.8)
                    if let detail = detail(state) { Text(detail).font(.footnote).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8) }
                }
                Spacer(minLength: 0)
            }
        }
        .confirmationDialog(state == .done ? "Remove this download from your watch?" : "Stop this download?", isPresented: $asks, titleVisibility: .visible) {
            Button(state == .done ? "Remove" : "Stop", role: .destructive) { withAnimation { downloads.remove(item) } }
        }
    }

    private func title(_ state: Downloads.State) -> String {
        switch state {
        case .none: say("Download")
        case .failed: say("Try Again")
        case .loading(let value): say("\(Int(value * 100)) % downloaded")
        case .done: say("Downloaded")
        }
    }
    private func detail(_ state: Downloads.State) -> String? {
        switch state {
        case .loading: downloads.obstacle
        case .done: downloads.size(of: item).formatted(.byteCount(style: .file))
        default: nil
        }
    }
}
