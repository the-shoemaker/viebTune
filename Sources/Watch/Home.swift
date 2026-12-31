import SwiftUI

struct HomePage: View {
    private var store: LibraryStore { .shared }
    private var player: Player { .shared }
    private var link: PhoneLink { .shared }
    @State private var played: [Item] = []

    private var added: [Item] { Array((store.albums ?? []).sorted { ($0.addedAt ?? 0) > ($1.addedAt ?? 0) }.prefix(8)) }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if let track = player.track { Now(track: track) }
                if store.isOffline {
                    Label(Downloads.shared.tracks.isEmpty ? "No connection to your server" : "Offline: you see what’s downloaded", systemImage: "wifi.slash")
                        .font(.footnote).foregroundStyle(.white.opacity(0.7)).padding(.horizontal, 6)
                }
                if !pins.isEmpty { shelf("Pinned", pins) }
                if !played.isEmpty, !store.isOffline { shelf("Recently Played", played) }
                if store.albums == nil, store.problem == nil, !store.isOffline { ProgressView().frame(maxWidth: .infinity) }
                if let problem = store.problem {
                    VStack(spacing: 6) { Text(problem).font(.footnote).foregroundStyle(.white.opacity(0.7)); Button("Try Again") { Task { await store.loadAgain() } } }
                }
                VStack(alignment: .leading, spacing: 6) {
                    heading("Library")
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 2), spacing: 6) {
                        part("Playlists", "music.note.list", .list(.playlists))
                        part("Albums", "square.stack.fill", .list(.albums))
                        part("Artists", "music.microphone", .list(.artists))
                        part("Downloaded", "arrow.down.circle.fill", .list(.downloaded))
                        if Extras.shared.ratings { part(store.onlyHearts ? "Favorites" : "Rated", store.onlyHearts ? "heart.fill" : "star.fill", .list(.favorites)) }
                        if store.collections?.isEmpty == false { part("Collections", "rectangle.stack.fill", .list(.collections)) }
                        part("Search", "magnifyingglass", .search)
                        part("Settings", "gearshape.fill", .settings)
                    }
                }
                if !added.isEmpty, !store.isOffline { shelf("Recently Added", added) }
            }
            .padding(.horizontal, 4).padding(.bottom, 10)
        }
        .containerBackground(for: .navigation) { Glow(path: player.track?.thumb ?? played.first?.thumb ?? added.first?.thumb) }
        .navigationTitle { Text("viebTune").foregroundStyle(.white) }
        #if DEV
        .defaultScrollAnchor(UserDefaults.standard.bool(forKey: "fromBelow") ? .bottom : .top)
        #endif
        .task(id: "\(store.library?.id ?? "") \(player.track?.parentRatingKey ?? "") \(store.isOffline)") {
            guard !store.isOffline, let client = store.client, let library = store.library, let found = try? await client.lastPlayed(library.id) else { return }
            played = Array(found.prefix(8))
        }
    }

    private func heading(_ title: LocalizedStringResource) -> some View { Text(title).font(.system(size: 15, weight: .bold)).padding(.leading, 4).accessibilityAddTraits(.isHeader) }

    /// Big covers next to each other, right up to the edge of the screen.
    private func shelf(_ title: LocalizedStringResource, _ items: [Item]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            heading(title)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 8) { ForEach(items) { Tile(item: $0) } }.scrollTargetLayout().padding(.horizontal, 4)
            }
            .scrollTargetBehavior(.viewAligned).scrollIndicators(.hidden)
            .padding(.horizontal, -4)
        }
    }

    private func part(_ title: LocalizedStringResource, _ symbol: String, _ page: Page) -> some View {
        Button { Navigator.shared.open(page) } label: {
            VStack(alignment: .leading, spacing: 0) {
                Image(systemName: symbol).font(.system(size: 17, weight: .semibold))
                Spacer(minLength: 2)
                Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 10).padding(.vertical, 9).frame(maxWidth: .infinity, alignment: .leading).frame(height: isSmallWatch ? 54 : 60)
            .background { RoundedRectangle(cornerRadius: 16, style: .continuous).fill(LinearGradient(colors: [page.tone.mix(with: .black, by: 0.2), page.tone.mix(with: .black, by: 0.55)], startPoint: .topLeading, endPoint: .bottomTrailing)) }
        }
        .buttonStyle(Sinks())
    }

    /// Chosen on the iPhone. Without a connection only what's here.
    private var pins: [Item] { store.isOffline ? link.pins.filter { $0.kind == .track ? player.isAvailable($0) : Downloads.shared.holds($0) } : link.pins }

    /// What's on: its cover as wide as the screen. A press opens the player, the button stops or goes on.
    private struct Now: View {
        let track: Item
        private var player: Player { .shared }
        var body: some View {
            ZStack(alignment: .bottomTrailing) {
                Pressable(item: track) { Navigator.shared.showPlayer() } label: {
                    Color.clear.frame(height: isSmallWatch ? 92 : 108)
                        .overlay { Artwork(path: track.thumb, pixels: 400, shape: .rounded(0)).scaledToFill() }
                        .overlay { LinearGradient(stops: [.init(color: .clear, location: 0.2), .init(color: .black.opacity(0.35), location: 0.55), .init(color: .black.opacity(0.75), location: 1)], startPoint: .top, endPoint: .bottom) }
                        .overlay(alignment: .bottomLeading) {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(track.title).font(.system(size: 16, weight: .bold)).lineLimit(1).minimumScaleFactor(0.85)
                                Text(track.artistName).font(.footnote).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                            }
                            .padding(.leading, 12).padding(.bottom, 10).padding(.trailing, 54)
                        }
                        .clipShape(.rect(cornerRadius: 22, style: .continuous))
                }
                .buttonStyle(Sinks())
                .accessibilityElement(children: .ignore).accessibilityLabel(Text(verbatim: "\(track.title), \(track.artistName)")).accessibilityHint("Now Playing")
                Button { Haptics.tap(); player.toggle() } label: { Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 16)).contentTransition(.symbolEffect(.replace)).frame(width: 36, height: 36) }
                    .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .circle).padding(9)
                    .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
            }
        }
    }
}

/// Everything of one kind.
struct ListPage: View {
    let list: Page.List
    private var store: LibraryStore { .shared }
    @State private var loaded: [Item]?
    @State private var picksLetter = false

    private var title: LocalizedStringResource {
        switch list {
        case .downloaded: "Downloaded"
        case .playlists: "Playlists"
        case .albums: "Albums"
        case .artists: "Artists"
        case .collections: "Collections"
        case .favorites: store.onlyHearts ? "Favorites" : "Rated"
        case .played: "Recently Played"
        case .added: "Recently Added"
        }
    }
    private var items: [Item]? {
        switch list {
        case .downloaded: Downloads.shared.packs.map(\.item)
        case .playlists: store.playlists
        case .albums: store.albums
        case .artists: store.artists
        case .collections: store.collections
        case .favorites: store.ratedSongs.map { _ in store.rated(.track).filter { store.stars($0) > 0 } }
        case .played, .added: loaded
        }
    }
    /// Long lists by name: where each letter begins.
    private func letters(_ items: [Item]) -> [(letter: String, id: String)] {
        guard items.count > 40, list == .albums || list == .artists else { return [] }
        var found: [(String, String)] = []
        for item in items {
            let first = item.sortKey.folding(options: .diacriticInsensitive, locale: nil).uppercased().first.map(String.init) ?? "#", letter = first.first?.isLetter == true ? first : "#"
            if !found.contains(where: { $0.0 == letter }) { found.append((letter, item.id)) }
        }
        return found.count > 3 ? found : []
    }

    var body: some View {
        let items = items
        ScrollViewReader { scroll in
            List {
                if let items {
                    let letters = letters(items)
                    if !letters.isEmpty { Button { picksLetter = true } label: { Label("Jump to a Letter", systemImage: "textformat.abc") } }
                    if list == .favorites, !items.isEmpty { PlayButtons(songs: { items }, list: nil) }
                    if items.isEmpty { nothing }
                    if list == .favorites { ForEach(Array(items.enumerated()), id: \.element.id) { i, song in Pressable(item: song) { play(items, from: i) } label: { SongRow(song: song) }.queueActions(song) } }
                    else { ForEach(items) { ItemButton(item: $0).id($0.id) } }
                } else { HStack { Spacer(); ProgressView(); Spacer() }.listRowBackground(Color.clear) }
            }
            .sheet(isPresented: $picksLetter) {
                LetterPicker(letters: letters(items ?? []).map(\.letter)) { letter in
                    picksLetter = false
                    if let id = letters(items ?? []).first(where: { $0.letter == letter })?.id { scroll.scrollTo(id, anchor: .top) }
                }
            }
        }
        .listItemTint(.white.opacity(0.13))
        .containerBackground(for: .navigation) { LinearGradient(colors: [Page.list(list).tone.mix(with: .black, by: 0.45), .black], startPoint: .top, endPoint: .bottom).ignoresSafeArea() }
        .navigationTitle(Text(title))
        .playerButton()
    }

    @ViewBuilder private var nothing: some View {
        switch list {
        case .downloaded: Empty(title: "Nothing downloaded yet", symbol: "arrow.down.circle", note: "Open an album or playlist and press Download. On the iPhone, it’s in the menu of every album.")
        case _ where store.isOffline: Empty(title: "Nothing downloaded here", symbol: "wifi.slash")
        default: Empty(title: "Nothing here yet", symbol: "music.note")
        }
    }
}

private struct LetterPicker: View {
    let letters: [String]
    let pick: (String) -> Void
    var body: some View {
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(letters, id: \.self) { letter in
                    Button { Haptics.tap(); pick(letter) } label: { Text(letter).font(.title3.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 36) }
                        .buttonStyle(.plain).background(.white.opacity(0.14), in: .rect(cornerRadius: 10, style: .continuous))
                }
            }
        }
    }
}

struct SearchPage: View {
    @State private var text = ""
    @State private var found: [Item] = []
    @State private var isBusy = false
    private var store: LibraryStore { .shared }

    var body: some View {
        List {
            TextField("Artists, albums, songs", text: $text).textInputAutocapitalization(.never).autocorrectionDisabled()
            if isBusy, found.isEmpty { HStack { Spacer(); ProgressView(); Spacer() }.listRowBackground(Color.clear) }
            else if found.isEmpty, !text.isEmpty { Empty(title: "Nothing found", symbol: "magnifyingglass") }
            ForEach(found) { ItemButton(item: $0) }
        }
        .listItemTint(.white.opacity(0.13))
        .containerBackground(for: .navigation) { LinearGradient(colors: [Page.search.tone.mix(with: .black, by: 0.5), .black], startPoint: .top, endPoint: .bottom).ignoresSafeArea() }
        .navigationTitle("Search")
        .playerButton()
        .onAppear { SongIndex.shared.warmLists() }
        .task(id: text) {
            let wanted = text.trimmingCharacters(in: .whitespaces)
            guard !wanted.isEmpty else { found = []; return }
            isBusy = true
            defer { isBusy = false }
            // Names are here already. Songs only the server knows, or the downloads.
            let near = SongIndex.shared.lists().find(wanted, limit: 12), here = NameIndex(Downloads.shared.tracks).find(wanted, limit: 12)
            found = near + here
            guard !store.isOffline, let client = store.client, let library = store.library, let more = try? await client.search(wanted, library: library.id), !Task.isCancelled else { return }
            var known = Set(found.map(\.id))
            found += more.filter { [.track, .album, .artist, .playlist, .collection].contains($0.kind) && known.insert($0.id).inserted }
        }
    }
}
