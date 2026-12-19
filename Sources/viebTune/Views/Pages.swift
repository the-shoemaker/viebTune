import SwiftUI

struct PageView: View {
    let route: Route
    private var store: LibraryStore { .shared }

    var body: some View {
        if let client = store.client, let library = store.library {
            page(client, library.id).id([library.id, client.serverID]).swipeableRows()
        }
    }

    @ViewBuilder
    private func page(_ client: any MusicClient, _ library: String) -> some View {
        switch route {
        case .home: HomePage()
        case .history: HistoryPage(client: client, library: library)
        case .downloaded: DownloadedPage()
        case .artists: GridPage(title: "Artists", items: store.artists, kind: .artist)
        case .albums: GridPage(title: "Albums", items: store.albums, kind: .album)
        case .playlists: GridPage(title: "Playlists", items: store.playlists, kind: .playlist, emptyText: "No playlists yet.")
        case .artistCollections, .albumCollections:
            let type = route == .artistCollections ? "artist" : "album"
            GridPage(title: type == "artist" ? "Artist Collections" : "Album Collections", items: store.collections?.filter { $0.subtype == type }, kind: .collection,
                     emptyText: "No collections yet. Add \(type)s from their menu.")
        case .collection(let item):
            Findable(prompt: "Find in Collection") { Loading(id: [item.ratingKey, "\(store.playlistRevision)"], early: []) { try await client.collectionItems(item.ratingKey) } content: { items in
                CollectionPage(item: item, items: items)
            } }.background(alignment: .top) { CoverWash(path: item.thumb) }
        case .tags(let kind):
            TagsBrowser(kind: kind, client: client, library: library).id(kind)
        case .tag(let kind, let tag):
            Findable(prompt: "Find in \(tag.title)") { Loading(id: route) { try await client.tagItems(kind, tag: tag.id, library: library, limit: nil) } content: {
                TagPage(kind: kind, tag: tag, items: $0, client: client, library: library)
            } }.background(alignment: .top) { TopWash(strength: 0.8) { TileGlow(hue: TileCovers.of(kind, library: library).look(tag, isArtist: kind.isArtist).hue) } }
        case .covers(let title, let items, let sort):
            GridPage(title: title, items: items, kind: items.first?.kind ?? .album, sort: sort).id(title)
        case .songs(let title, let items): SongsPage(title: title, items: items).id(title)
        case .folder(let id, let title):
            Findable(prompt: "Find in Folder") { Loading(id: route) { try await client.folder(library, parent: id) } content: { FolderPage(route: route, title: title, items: $0) } }
        case .artist(let id, let name): ArtistPage(id: id, name: name, client: client, library: library).id(id)
        case .album(let id): AlbumPage(id: id, client: client).id(id)
        case .playlist(let id): PlaylistPage(id: id, client: client).id(id)
        }
    }
}

struct CollectionPage: View {
    let item: Item
    let items: [Item]
    @AppStorage("sort.collection") private var order = Sorting(.title)
    @Environment(\.found) private var find
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        let found = items.found(by: find)
        let kind: Item.Kind = item.subtype == "artist" ? .artist : .album
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if find.isEmpty || sizeClass != .compact { Header(item: item, title: item.title, subtitle: nil, detail: { var all = item; if !items.isEmpty { all.count = items.count }; return all.holds ?? "" }()) }
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text(kind == .artist ? "Artists" : "Albums").font(.system(size: 19, weight: .bold))
                        Spacer()
                        ArrangeControls(order: $order, options: SortOrder.options(for: kind))
                    }
                    if found.isEmpty, !find.isEmpty { NothingFound(text: find) }
                    Covers(items: order.sort(found), collection: item).environment(\.sortedBy, order.order)
                }
                .modifier(AfterCover())
            }
            .pagePadding()
        }
    }
}

// MARK: - Detail headers

struct Header<Extra: View>: View {
    let item: Item?
    let title: String
    let subtitle: (text: String, action: () -> Void)?
    let detail: String
    let facts: [Fact]
    let badge: String
    /// What the picture is known as when it flies here.
    let key: String?
    /// Instead of a cover.
    let tile: TileLook?
    let play: ((Bool) -> Void)?
    let extra: Extra

    init(item: Item?, title: String, subtitle: (text: String, action: () -> Void)?, detail: String, facts: [Fact?] = [], badge: String = "", key: String? = nil, tile: TileLook? = nil,
         play: ((Bool) -> Void)? = nil, @ViewBuilder extra: () -> Extra = { EmptyView() }) {
        self.item = item; self.title = title; self.subtitle = subtitle; self.detail = detail; self.facts = facts.compactMap { $0 }; self.badge = badge; self.key = key ?? item?.ratingKey; self.tile = tile; self.play = play; self.extra = extra()
    }

    private func start(_ shuffled: Bool) {
        if let play { play(shuffled) } else if let item { Player.shared.play(item, shuffled: shuffled) }
    }

    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        if isNarrow {
            VStack(spacing: 18) {
                cover(230)
                Group {
                    VStack(spacing: 4) { texts }.multilineTextAlignment(.center)
                    HStack(spacing: 12) { buttons }
                    rating
                }
                .modifier(AfterCover())
            }
            .frame(maxWidth: .infinity)
        } else {
            // Text in the middle of the cover's height, buttons on its bottom edge. In small windows the cover makes room.
            let side: CGFloat = width < 600 ? 190 : 236
            HStack(spacing: width < 600 ? 22 : 30) {
                cover(side)
                VStack(alignment: .leading, spacing: 0) {
                    Spacer(minLength: 0)
                    VStack(alignment: .leading, spacing: 4) { texts }
                    Spacer(minLength: 16)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) { buttons; rating.padding(.leading, 8) }
                        VStack(alignment: .leading, spacing: 10) { rating; HStack(spacing: 10) { buttons } }
                    }
                }
                .frame(height: side)
                Spacer(minLength: 0)
            }
            .padding(.top, 14)
            .measuresWidth { width = $0 }
        }
    }
    @State private var width: CGFloat = 700

    @ViewBuilder private var rating: some View {
        if let item, [.album, .artist, .playlist].contains(item.kind) { Stars(item: item, size: 15) }
    }

    private var isNarrow: Bool {
        #if os(macOS)
        false
        #else
        sizeClass == .compact
        #endif
    }

    private func cover(_ side: CGFloat) -> some View {
        Group {
            if let tile {
                TileArt(tile: tile, middle: 1).clipShape(.rect(cornerRadius: 12, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 0.5) }
            } else { Artwork(path: item?.thumb, pixels: 720, shape: .rounded(12), symbol: item?.kind == .artist ? "music.microphone" : "music.note") }
        }
            .frame(width: side, height: side)
            .shadow(color: .black.opacity(0.25), radius: 16, y: 8)
            .modifier(CoverLanding(key: key, isTile: tile != nil))
    }

    @ViewBuilder private var texts: some View {
        Text(title).font(.system(size: isNarrow ? 23 : 34, weight: .bold)).tracking(isNarrow ? 0 : -0.4).lineLimit(isNarrow ? 3 : 2).minimumScaleFactor(0.6).textSelection(.enabled)
        if let subtitle {
            LinkText(subtitle.text, action: subtitle.action).font(.system(size: isNarrow ? 18 : 21, weight: .medium)).foregroundStyle(.primary.opacity(0.75))
        }
        if !detail.isEmpty || !badge.isEmpty {
            HStack(spacing: 8) {
                if !detail.isEmpty { Text(detail).lineLimit(1) }
                if !badge.isEmpty { FormatBadge(text: badge) }
            }
            .font(.system(size: 13)).foregroundStyle(.secondary).padding(.top, 2)
        }
        if !facts.isEmpty { FactLine(facts: facts).padding(.top, 5) }
    }

    private func label(_ title: String, _ symbol: String) -> some View { PlayLabel(title: title, symbol: symbol, isNarrow: isNarrow) }

    @ViewBuilder private var buttons: some View {
        Button { start(false) } label: { label("Play", "play.fill") }
            .buttonStyle(PrimaryButton())
            .fontWeight(.semibold)
        Button { start(true) } label: { label("Shuffle", "shuffle") }
            .buttonStyle(QuietButton()).fontWeight(.semibold).help("Play in random order")
        if let item { DownloadButton(item: item) }
        if let item {
            Menu { ItemMenu(item: item) } label: { Image(systemName: "ellipsis") }
                .menuButton()
                .accessibilityLabel("More").help("Queue, playlists, collections and more")
        }
        extra
    }
}

struct AlbumPage: View {
    /// The cover from the library: the page's colours needn't wait for the page.
    private var known: String? { early?.thumb }
    private var early: Item? { LibraryStore.shared.albums?.first { $0.ratingKey == id } }
    private var start: (Item?, [Item])? { early.map { ($0, []) } }
    let id: String
    let client: any MusicClient
    @State private var find = ""
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        Loading(id: [id, "\(LibraryStore.shared.libraryRevision)"], early: start) {
            async let album = client.item(id)
            async let tracks = client.tracks(ofAlbum: id)
            return try await (album, tracks)
        } content: { album, tracks in
            let detail = [album?.genre, (album?.year).map(String.init)]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " • ")
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    if find.isEmpty || sizeClass != .compact {
                        Header(item: album, title: album?.title ?? "Album",
                               subtitle: album.map { a in (a.artistName, { Navigator.shared.openArtist(of: a) }) }, detail: detail,
                               facts: facts(album, tracks), badge: formats(tracks), key: id, play: { shuffled in
                            // Pressed before the songs are here.
                            if tracks.isEmpty, let album { return Player.shared.play(album, shuffled: shuffled) }
                            Player.shared.play(tracks, shuffled: shuffled, context: id, title: album?.title)
                        }).transition(.opacity)
                    }
                    if tracks.found(by: find, known: [album?.title, album?.artistName]).isEmpty, !find.isEmpty { NothingFound(text: find) }
                    TrackList(tracks: tracks.found(by: find, known: [album?.title, album?.artistName]), all: tracks, style: .album, context: id, title: album?.title).modifier(AfterCover())
                    if !tracks.isEmpty, let summary = album?.summary {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("About").font(.system(size: 19, weight: .bold))
                            Teaser(title: album?.title ?? "", text: summary, picture: album?.thumb)
                        }
                    }
                }
                .pagePadding()
                .animation(.smooth(duration: 0.35), value: find.isEmpty)
            }
            .background(alignment: .top) { if known == nil { CoverWash(path: album?.thumb) } }
        }
        .background(alignment: .top) { if let known { CoverWash(path: known) } }
        .modifier(FindInPage(text: $find, prompt: "Find in Album"))
    }

    private func facts(_ album: Item?, _ tracks: [Item]) -> [Fact?] {
        let count: Int? = tracks.isEmpty ? album?.count : tracks.count
        let length = tracks.reduce(0) { $0 + $1.seconds }
        return [count.map { Fact.songs($0) }, tracks.isEmpty ? nil : Fact.length(length.spoken), Fact.plays(album)]
    }

    private func formats(_ tracks: [Item]) -> String {
        var seen: [String] = []
        for t in tracks where !t.formatLabel.isEmpty && !seen.contains(t.formatLabel) { seen.append(t.formatLabel) }
        return seen.prefix(3).joined(separator: ", ")
    }
}

struct PlaylistPage: View {
    let id: String
    let client: any MusicClient
    private var store: LibraryStore { .shared }
    @State private var find = ""
    @AppStorage("sort.playlist") private var order = Sorting(.own)
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        Loading(id: [id, "\(store.playlistRevision)"], early: store.playlists?.contains { $0.ratingKey == id } == true ? [] : nil) { try await client.tracks(ofPlaylist: id) } content: { original in
            let tracks = order.sort(original)
            let playlist = store.playlists?.first { $0.ratingKey == id }
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    if find.isEmpty || sizeClass != .compact {
                        Header(item: playlist, title: playlist?.title ?? "Playlist", subtitle: nil,
                               detail: "", facts: [.songs(tracks.isEmpty ? playlist?.count ?? 0 : tracks.count), tracks.isEmpty ? nil : .length(tracks.reduce(0) { $0 + $1.seconds }.spoken)], key: id, play: { shuffled in
                            if tracks.isEmpty, let playlist { return Player.shared.play(playlist, shuffled: shuffled) }
                            Player.shared.play(tracks, shuffled: shuffled, context: id, title: playlist?.title)
                        }).transition(.opacity)
                    }
                    if tracks.found(by: find).isEmpty, !find.isEmpty { NothingFound(text: find) }
                    if tracks.isEmpty, (playlist?.count ?? 0) == 0 { Text("Drag songs here, or use Add to Playlist.").foregroundStyle(.secondary) }
                    VStack(alignment: .leading, spacing: 8) {
                        if tracks.count > 1 { HStack { Spacer(); SortMenu(sorting: $order, options: SortOrder.options(for: .track)) } }
                        TrackList(tracks: tracks.found(by: find), all: tracks, style: .mixed, context: id, playlist: playlist).environment(\.sortedBy, order.order)
                    }
                    .modifier(AfterCover())
                }
                .pagePadding()
                .animation(.smooth(duration: 0.35), value: find.isEmpty)
            }
        }
        .background(alignment: .top) { CoverWash(path: store.playlists?.first { $0.ratingKey == id }?.thumb) }
        .modifier(FindInPage(text: $find, prompt: "Find in Playlist"))
    }
}

#if os(iOS)
/// The artist's picture across the whole page. It gives a little when you pull, trails behind when you scroll, and the name sits on it.
private struct ArtistHero: View {
    let artist: Item?
    let name: String
    let cover: String?
    let detail: String
    let facts: [Fact]
    @State private var arrived = false
    #if os(macOS)
    static let height: CGFloat = 430
    private let nameSize: CGFloat = 58
    #else
    static let height: CGFloat = 460
    private let nameSize: CGFloat = 42
    #endif

    var body: some View {
        let height = Self.height
        ZStack(alignment: .bottomLeading) {
            GeometryReader { geo in
                HeroPicture(path: cover)
                    .frame(width: geo.size.width, height: height)
                    .clipped()
                    .mask { LinearGradient(stops: (0...10).map { i in
                        let x = Double(i) / 10
                        return .init(color: .black.opacity(1 - x * x * (3 - 2 * x)), location: 0.42 + x * 0.58)
                    }, startPoint: .top, endPoint: .bottom) }
            }
            .scaleEffect(arrived ? 1 : 1.05, anchor: .top)
            .opacity(arrived ? 1 : 0)
            .visualEffect { content, place in
                let y = place.frame(in: .scrollView(axis: .vertical)).minY
                return content.scaleEffect(y > 0 ? 1 + y / height : 1, anchor: .bottom).offset(y: y < 0 ? -y * 0.35 : 0)
            }
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(name).font(.system(size: nameSize, weight: .heavy)).tracking(-0.8).lineLimit(2).minimumScaleFactor(0.5).textSelection(.enabled)
                        .accessibilityAddTraits(.isHeader)
                    if !detail.isEmpty { Text(detail).font(.system(size: 14, weight: .medium)).foregroundStyle(.primary.opacity(0.75)).lineLimit(1) }
                    FactLine(facts: facts, size: 13.5).padding(.top, 2)
                }
                HStack(spacing: 12) {
                    if let artist {
                        Button { Player.shared.play(artist) } label: { PlayLabel(title: "Play", symbol: "play.fill") }.buttonStyle(PrimaryButton())
                        Button { Player.shared.play(artist, shuffled: true) } label: { PlayLabel(title: "Shuffle", symbol: "shuffle") }.buttonStyle(QuietButton())
                        Menu { ItemMenu(item: artist) } label: { Image(systemName: "ellipsis") }.menuButton().accessibilityLabel("More")
                    }
                }
                .fontWeight(.semibold)
                .labelStyle(.titleAndIcon)
                // Only once there's something to see: rating is in the way of a first look.
                if let artist, LibraryStore.shared.stars(artist) > 0 { Stars(item: artist, size: 15) }
            }
            .padding(.horizontal, pageMargin)
            // Dissolves on its way up, before the name shows up in the bar.
            .visualEffect { content, place in
                let y = place.frame(in: .scrollView(axis: .vertical)).minY
                return content.opacity(min(max((y - 70) / 130, 0), 1)).blur(radius: min(max((200 - y) / 130, 0), 1) * 6)
            }
            .offset(y: arrived ? 0 : 22)
            .opacity(arrived ? 1 : 0)
        }
        .frame(height: height)
        .onAppear { withAnimation(Platform.reduceMotion ? .easeOut(duration: 0.2) : .smooth(duration: 0.6)) { arrived = true } }
    }
}

private struct HeroPicture: View {
    let path: String?
    @State private var image: PlatformImage?

    var body: some View {
        GeometryReader { geo in
            if let image {
                // Faces are in the upper part.
                Image(platform: image).resizable().interpolation(.high).scaledToFill()
                    .frame(width: geo.size.width, height: geo.size.height, alignment: UnitPointAlignment.upper)
                    .transition(.opacity)
            }
        }
        .accessibilityHidden(true)
        .task(id: path) {
            guard let path else { return }
            if image == nil { image = ImageLoader.shared.cached(path, size: 400) }
            let new = await ImageLoader.shared.image(path, size: 1400)
            guard !Task.isCancelled, let new else { return }
            withAnimation(.easeOut(duration: 0.35)) { image = new }
        }
    }
}

/// A third from the top.
private enum UnitPointAlignment {
    private struct Third: AlignmentID { static func defaultValue(in d: ViewDimensions) -> CGFloat { d.height * 0.28 } }
    static let upper = Alignment(horizontal: .center, vertical: VerticalAlignment(Third.self))
}
#endif

struct ArtistPage: View {
    /// The cover from the library: the page's colours needn't wait for the page.
    private var known: String? { artist?.thumb }
    private var artist: Item? { LibraryStore.shared.artists?.first { $0.ratingKey == id } }
    private var early: Content? {
        artist.map { Content(artist: $0, albums: (LibraryStore.shared.albums ?? []).filter { $0.parentRatingKey == id }, top: [], songs: [], appearances: [], isEarly: true) }
    }
    let id: String
    let name: String
    let client: any MusicClient
    let library: String

    private struct Content: Sendable { var artist: Item?; var albums: [Item]; var top: [Item]; var songs: [Item]; var appearances: [Item]; var isEarly = false }
    @AppStorage("sort.artistAlbums") private var order = Sorting(.year)
    private var showsTopSongs: Bool { Extras.shared.topSongs }
    @State private var scrolled = false
    #if os(macOS)
    private static let gap: CGFloat = 34
    #else
    private static let gap: CGFloat = 46
    #endif
    @State private var allSongs = false
    @State private var find = ""
    /// The page goes up behind the bar; what's found begins below it.
    @State private var topInset: CGFloat = 0

    var body: some View {
        Loading(id: [id, "\(LibraryStore.shared.libraryRevision)"], early: early) {
            async let artist = client.item(id)
            async let albums = client.albums(ofArtist: id, library: library)
            // Not worth failing the page for.
            let appearances = (try? await client.appearances(of: name, id: id, library: library)) ?? []
            // What the world listens to if the server knows, otherwise what you play most.
            let songs = (try? await client.tracks(ofArtist: id, library: library)) ?? []
            let known = songs.contains { ($0.listeners ?? 0) > 0 }
            var titles = Set<String>()
            let top = songs.filter { (known ? $0.listeners : $0.plays) ?? 0 > 0 }
                .sorted { ((known ? $0.listeners : $0.plays) ?? 0) > ((known ? $1.listeners : $1.plays) ?? 0) }
                .filter { titles.insert($0.title.lowercased()).inserted }
            return try await Content(artist: artist, albums: albums, top: Array(top.prefix(20)), songs: songs, appearances: appearances)
        } content: { content in
            ScrollView {
                ZStack(alignment: .top) {
                if !find.isEmpty { found(in: content).padding(.top, topInset).transition(.opacity) } else {
                VStack(alignment: .leading, spacing: Self.gap) {
                    let detail = content.artist?.genre ?? ""
                    let facts = [Fact.albums(content.albums.count), content.songs.isEmpty ? nil : .songs(content.songs.count), .plays(content.artist)].compactMap { $0 }
                    #if os(macOS)
                    // Windows are wide: across the whole page, people would lose their heads.
                    Header(item: content.artist, title: content.artist?.title ?? name, subtitle: nil, detail: detail, facts: facts, key: id).padding(.horizontal, pageMargin).padding(.top, pageTop)
                    #else
                    ArtistHero(artist: content.artist, name: content.artist?.title ?? name, cover: content.artist?.thumb ?? content.albums.first?.thumb, detail: detail, facts: facts)
                    #endif
                    if showsTopSongs, !content.top.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Text("Top Songs").font(.system(size: 19, weight: .bold))
                                Spacer()
                                if content.top.count > 5 {
                                    Button(allSongs ? "Show Less" : "Show More") { withAnimation(.smooth(duration: 0.5)) { allSongs.toggle() } }.buttonStyle(QuietButton(small: true))
                                }
                            }
                            TrackList(tracks: allSongs ? content.top : Array(content.top.prefix(5)), style: .mixed, title: "Top Songs by \(content.artist?.title ?? name)")
                        }
                        .padding(.horizontal, pageMargin)
                        .transition(.opacity)
                    }
                    // The top songs come above them: until those are known, the albums would only be pushed down.
                    if !content.isEarly || !showsTopSongs {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            SectionLink("Albums") {
                                Navigator.shared.open(.covers(title: "Albums by \(content.artist?.title ?? name)", items: content.albums, sort: order.order))
                            }
                            Spacer()
                            ArrangeControls(order: $order, options: [.year, .title, .plays, .played, .added, .rating, .quality, .random])
                        }
                        Covers(items: order.sort(content.albums), subtitle: { $0.year.map(String.init) ?? "" }).environment(\.sortedBy, order.order)
                    }
                    .padding(.horizontal, pageMargin)
                    .transition(.opacity)
                    }
                    if !content.appearances.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Appears On").font(.system(size: 19, weight: .bold))
                            TrackList(tracks: content.appearances, style: .mixed, title: name)
                        }
                        .padding(.horizontal, pageMargin)
                    }
                    // Not before what stands above it.
                    if !content.isEarly, let summary = content.artist?.summary {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("About").font(.system(size: 19, weight: .bold))
                            Teaser(title: content.artist?.title ?? name, text: summary, picture: content.artist?.thumb, isRound: true)
                        }
                        .padding(.horizontal, pageMargin)
                        .transition(.opacity)
                    }
                }
                .padding(.bottom, 28)
                .transition(.opacity)
                }
                }
                .animation(.smooth(duration: 0.4), value: find.isEmpty)
                .holdsPlace()
            }
            #if os(iOS)
            .ignoresSafeArea(edges: .top)
            #endif
            #if os(iOS)
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > ArtistHero.height - 190 } action: { _, past in withAnimation(.smooth(duration: 0.25)) { scrolled = past } }
            .scrollEdgeEffectHidden(!scrolled, for: .top)
            #endif
            .background(alignment: .top) { if known == nil { CoverWash(path: content.artist?.thumb, strength: 1.5) } }
        }
        #if os(iOS)
        // In the bar from the start: one that comes later disturbs the buttons beside it.
        .toolbar { ToolbarItem(placement: .principal) { Text(name).font(.headline).lineLimit(1).opacity(scrolled ? 1 : 0).offset(y: scrolled ? 0 : 8) } }
        #endif
        .background(alignment: .top) { if let known { CoverWash(path: known, strength: 1.5) } }
        .modifier(FindInPage(text: $find, prompt: "Find in Artist"))
        #if os(iOS)
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { topInset = $0 }
        #endif
    }

    /// Albums and songs by this artist, including those on other people's albums.
    private func found(in content: Content) -> some View {
        let albums = content.albums.filter { !([$0] as [Item]).found(by: find, fuzzy: false, known: [content.artist?.title ?? name]).isEmpty }
        let mine = Set(content.songs.map(\.ratingKey))
        let songs = (content.songs.sorted(by: Item.albumOrder) + content.appearances.filter { !mine.contains($0.ratingKey) }).found(by: find, fuzzy: albums.isEmpty, known: [content.artist?.title ?? name])
        return VStack(alignment: .leading, spacing: 28) {
            if albums.isEmpty, songs.isEmpty { NothingFound(text: find) }
            if !albums.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Albums").font(.system(size: 19, weight: .bold))
                    Covers(items: order.sort(albums)) { $0.year.map(String.init) ?? "" }
                }
            }
            if !songs.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Songs").font(.system(size: 19, weight: .bold))
                    TrackList(tracks: songs, style: .mixed, title: content.artist?.title ?? name)
                }
            }
        }
        .pagePadding()
    }
}

/// Genres, moods or styles, for albums or artists.
struct TagsBrowser: View {
    let kind: TagKind
    let client: any MusicClient
    let library: String
    @State private var artists = false
    /// Pages you've seen stay, with their scroll position.
    @State private var seen: Set<Bool> = [false]
    @State private var topCalls: [Bool: Int] = [:]

    private func of(_ artists: Bool) -> TagKind { !artists ? kind : kind == .albumGenres ? .artistGenres : kind == .albumMoods ? .artistMoods : .artistStyles }

    var body: some View {
        let tabs = SwitchTabs(options: [(false, "Albums"), (true, "Artists")], selection: artists) { new in
            if new == artists { topCalls[new, default: 0] += 1 } else { seen.insert(new); artists = new }
        }
        let title = kind == .albumGenres ? "Genres" : kind == .albumMoods ? "Moods" : "Styles"
        ZStack {
            ForEach([false, true].filter(seen.contains), id: \.self) { side in
                let shown = side == artists, kind = of(side)
                Loading(id: kind) { try await client.tags(kind, library: library) } content: { TagsPage(kind: kind, tags: $0, client: client, library: library, topCalls: topCalls[side] ?? 0) }
                    .opacity(shown ? 1 : 0)
                    // One leaves, with everything blurred at its top, then the other arrives.
                    .animation(shown ? .easeOut(duration: 0.26).delay(0.12) : .easeIn(duration: 0.15), value: shown)
                    .allowsHitTesting(shown)
                    .accessibilityHidden(!shown)
                    .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.26).delay(0.12)), removal: .identity))
            }
        }
            // The tiles scroll under it and dissolve on the way.
            .safeAreaBar(edge: .top, spacing: 0) {
                #if os(macOS)
                HStack {
                    PageTitle(title)
                    Spacer()
                    if client.tagKinds.contains(.artistGenres) { tabs.frame(width: 190) }
                }
                .padding(.horizontal, pageMargin).padding(.top, pageTop).padding(.bottom, 6)
                #else
                if client.tagKinds.contains(.artistGenres) { tabs.padding(.horizontal, pageMargin).padding(.bottom, 8) }
                #endif
            }
            .scrollEdgeEffectStyle(.soft, for: .top)
            #if os(iOS)
            .navigationTitle(title).toolbarTitleDisplayMode(.inline)
            #endif
    }
}

/// A switch between pages. Unlike the system's, it also tells when you press what's already chosen.
struct SwitchTabs<Value: Hashable>: View {
    let options: [(value: Value, title: String)]
    let selection: Value
    #if os(macOS)
    var height: CGFloat = 28
    private let font: CGFloat = 13
    #else
    var height: CGFloat = 38
    private let font: CGFloat = 15
    #endif
    let choose: (Value) -> Void
    #if os(macOS)
    @Namespace private var space
    #endif

    var body: some View {
        #if os(iOS)
        SegmentBar(titles: options.map(\.title), selected: options.firstIndex { $0.value == selection } ?? 0, font: font) { Haptics.tap(); choose(options[$0].value) }
            .frame(height: height)
        #else
        HStack(spacing: 0) {
            ForEach(options, id: \.value) { option in
                let on = option.value == selection
                Button { Haptics.tap(); choose(option.value) } label: {
                    Text(option.title).font(.system(size: font, weight: on ? .semibold : .medium)).foregroundStyle(on ? .primary : .secondary)
                        .frame(maxWidth: .infinity).frame(height: height - 6).contentShape(Rectangle())
                        .background { if on { Capsule().fill(.primary.opacity(0.14)).matchedGeometryEffect(id: "chosen", in: space) } }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .glassEffect(.regular, in: .capsule)
        .animation(.spring(response: 0.32, dampingFraction: 0.82), value: selection)
        #endif
    }
}

#if os(iOS)
/// The system's own switch, whose chosen part turns to clear glass while it moves. SwiftUI's picker has only its small size.
private struct SegmentBar: UIViewRepresentable {
    let titles: [String], selected: Int, font: CGFloat
    let choose: (Int) -> Void

    final class Control: UISegmentedControl {
        var choose: (Int) -> Void = { _ in }
        private var before = 0
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) { before = selectedSegmentIndex; super.touchesBegan(touches, with: event) }
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            super.touchesEnded(touches, with: event)
            // Pressed where it already was: the system says nothing then.
            if let x = touches.first?.location(in: self).x, numberOfSegments > 0, bounds.width > 0, before == selectedSegmentIndex,
               min(max(Int(x / bounds.width * CGFloat(numberOfSegments)), 0), numberOfSegments - 1) == before { choose(before) }
        }
        @objc func changed() { choose(selectedSegmentIndex) }
        /// Sliding across belongs to the switch, not to what it lies on (the player closes when you pull it down).
        override func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            if let view = gesture.view, view === self || view.isDescendant(of: self) || view is UIScrollView { return super.gestureRecognizerShouldBegin(gesture) }
            return false
        }
    }

    func makeUIView(context: Context) -> Control {
        let control = Control(items: titles)
        control.setTitleTextAttributes([.font: UIFont.systemFont(ofSize: font, weight: .medium)], for: .normal)
        control.setTitleTextAttributes([.font: UIFont.systemFont(ofSize: font, weight: .semibold)], for: .selected)
        control.addTarget(control, action: #selector(Control.changed), for: .valueChanged)
        control.selectedSegmentIndex = selected
        return control
    }
    func updateUIView(_ control: Control, context: Context) {
        control.choose = choose
        control.overrideUserInterfaceStyle = context.environment.colorScheme == .dark ? .dark : .light
        if control.selectedSegmentIndex != selected { control.selectedSegmentIndex = selected }
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: Control, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? uiView.intrinsicContentSize.width, height: proposal.height ?? uiView.intrinsicContentSize.height)
    }
}
#endif

/// Plain glass. The system's own style would take on the accent colour and look like a second main button.
/// "Play" and "Shuffle", always on one line.
struct PlayLabel: View {
    let title: String, symbol: String
    var isNarrow = false
    var body: some View {
        HStack(spacing: 7) { Image(systemName: symbol); Text(title) }.lineLimit(1).fixedSize()
            .frame(minWidth: 84, maxWidth: isNarrow ? .infinity : nil)
    }
}

extension View {
    /// A round "…" button whose menu opens flush with its edge. The system puts menus a little to the left of the control.
    func menuButton(small: Bool = false) -> some View {
        #if os(macOS)
        menuIndicator(.hidden).buttonStyle(QuietButton(round: true, small: small, shift: 4.5)).offset(x: 4.5)
        #else
        menuIndicator(.hidden).buttonStyle(QuietButton(round: true, small: small))
        #endif
    }
}

#if os(iOS)
/// Only the symbol, for the player: everything there lies on the cover's colours, and glass would draw the eye. Dims while it's pressed.
struct BareButton: ButtonStyle {
    static let side: CGFloat = 34
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.labelStyle(.iconOnly).font(.system(size: 19, weight: .medium)).foregroundStyle(.primary)
            .frame(width: Self.side, height: Self.side).contentShape(Rectangle().inset(by: -5))
            .opacity(configuration.isPressed ? 0.4 : 0.85)
    }
}
#endif

struct QuietButton: ButtonStyle {
    var round = false
    var small = false
    var shift: CGFloat = 0
    #if os(macOS)
    private var height: CGFloat { small ? 26 : 34 }
    #else
    private var height: CGFloat { small ? 34 : 46 }
    #endif

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .lineLimit(1)
            .foregroundStyle(.primary)
            .padding(.horizontal, round ? 0 : 14)
            .frame(width: round ? height : nil, height: height)
            .contentShape(Capsule())
            .glassEffect(.regular.interactive(), in: .capsule)
            .offset(x: -shift)
    }
}

/// The one filled button on a page: black on white, or the other way round.
struct PrimaryButton: ButtonStyle {
    #if os(macOS)
    private let height: CGFloat = 34
    #else
    private let height: CGFloat = 46
    #endif

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.background)
            .padding(.horizontal, 14)
            .frame(height: height)
            .background(.primary, in: .capsule)
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

// MARK: - Search

struct SearchPage: View {
    let text: String
    private var store: LibraryStore { .shared }
    private var songs: SongIndex { .shared }
    private struct Group: Identifiable { let title: String, items: [Item], score: Float; var id: String { title } }
    @State private var results: [Group]?

    var body: some View {
        ZStack {
            if let results {
                if results.isEmpty { ContentUnavailableView.search(text: text) } else { list(results) }
            } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .task(id: "\(songs.revision)|\(store.isOffline)|\(text)") { await look() }
    }

    private func look() async {
        // A moment, so typing stays smooth.
        try? await Task.sleep(for: .milliseconds(60))
        guard !Task.isCancelled else { return }
        let text = text, lists = songs.lists(), index = store.isOffline ? nil : songs.index, downloaded = store.isOffline ? Downloads.shared.tracks : []
        let here = await Task.detached(priority: .userInitiated) { lists.matches(text, limit: 120) + (index ?? NameIndex(downloaded)).matches(text, limit: 120) }.value
        guard !Task.isCancelled else { return }
        if !here.isEmpty || store.isOffline || index != nil { results = Self.ranked(here) }
        guard !store.isOffline, let client = store.client, let library = store.library else { return }
        // The server may know about something newer, or where the songs aren't known yet, everything.
        try? await Task.sleep(for: .milliseconds(index == nil ? 160 : 420))
        guard !Task.isCancelled else { return }
        var found = (try? await client.search(text, library: library.id)) ?? []
        if index == nil, !found.contains(where: { $0.kind == .track }), let closest = here.first?.item.title, closest.localizedCaseInsensitiveCompare(text) != .orderedSame {
            found += (try? await client.search(closest, library: library.id)) ?? []
        }
        guard !Task.isCancelled else { return }
        let known = Set(here.map(\.item.ratingKey))
        let new = found.filter { !known.contains($0.ratingKey) }
        let more = new.isEmpty ? [] : await Task.detached(priority: .userInitiated) { NameIndex(new).matches(text) }.value
        guard !Task.isCancelled else { return }
        if results == nil || !more.isEmpty { results = Self.ranked(here + more) }
    }

    private static func ranked(_ found: [(item: Item, score: Float)]) -> [Group] {
        let best = found.map(\.score).max() ?? 0
        let names: [(Item.Kind, String, Int)] = [(.artist, "Artists", 24), (.album, "Albums", 24), (.track, "Songs", 60), (.playlist, "Playlists", 24), (.collection, "Collections", 24)]
        return names.compactMap { kind, title, limit in
            var seen = Set<String>()
            let fit = found.filter { $0.item.kind == kind && $0.score > best * 0.5 && seen.insert($0.item.ratingKey).inserted }.sorted { $0.score > $1.score }
            return fit.isEmpty ? nil : Group(title: title, items: fit.prefix(limit).map(\.item), score: fit[0].score)
        }
        // What fits best comes first: songs when you typed a song, artists when it was a name.
        .sorted { $0.score > $1.score }
    }

    private func list(_ results: [Group]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                ForEach(results) { group in
                    if group.items[0].kind == .track {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(group.title).font(.system(size: 19, weight: .bold))
                            TrackList(tracks: group.items, style: .mixed, title: "Search")
                        }
                        .padding(.horizontal, pageMargin)
                    } else { Shelf(title: group.title, items: group.items) }
                }
            }
            .padding(.top, pageTop)
            .padding(.bottom, 28).holdsPlace()
        }
        #if os(iOS)
        .scrollDismissesKeyboard(.immediately)
        #endif
    }
}
