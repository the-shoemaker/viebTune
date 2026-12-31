import SwiftUI

extension EnvironmentValues {
    /// On a shelf of songs: what pressing one of them does.
    @Entry var playSong: ((Item) -> Void)?
}

/// One big picture with its songs beside it (below it on iPhone).
struct FeatureShelf: View {
    let title: String
    let songs: [Item]
    /// What the songs are from: an album, an artist or a playlist.
    let source: Item?
    let play: (Item?, Bool) -> Void
    @State private var width: CGFloat = 900

    private var isAlbum: Bool { source?.kind == .album }
    private var cover: String? { source?.thumb ?? songs.first?.thumb }
    private var subtitle: String {
        guard let source else { return viebTune.songs(songs.count) }
        return [source.kind == .album ? source.artistName : nil, source.year.map(String.init) ?? source.genre].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " • ")
    }

    var body: some View {
        let wide = width > 560
        Group {
            if wide {
                HStack(alignment: .top, spacing: 24) {
                    VStack(alignment: .leading, spacing: 14) { picture(220); texts; buttons }.frame(width: 220)
                    list
                }
                .padding(20)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 14) {
                        picture(112)
                        VStack(alignment: .leading, spacing: 0) { texts; Spacer(minLength: 8); buttons }.frame(height: 112).padding(.vertical, 2)
                    }
                    list
                }
                .padding(14)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { ZStack { Rectangle().fill(.primary.opacity(0.05)); BlurredCover(path: cover).opacity(0.28) } }
        .clipShape(.rect(cornerRadius: 18, style: .continuous))
        .measuresWidth { width = $0 }
    }

    private func picture(_ side: CGFloat) -> some View {
        Artwork(path: cover, pixels: 640, shape: .rounded(10)).frame(width: side, height: side).shadow(color: .black.opacity(0.28), radius: 12, y: 6)
            .onTapGesture { if let source { Navigator.shared.open(source) } }
    }
    private var texts: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(source?.title ?? title).font(.scaled(size: 17, weight: .bold)).lineLimit(2)
            Text(subtitle).font(.scaled(size: 13)).foregroundStyle(.secondary).lineLimit(1)
        }
    }
    private var buttons: some View {
        HStack(spacing: 8) {
            Button { play(nil, false) } label: { Label("Play", systemImage: "play.fill") }.buttonStyle(QuietButton(small: true))
            Button { play(nil, true) } label: { Image(systemName: "shuffle") }.buttonStyle(QuietButton(round: true, small: true)).accessibilityLabel("Shuffle")
        }
        .fontWeight(.semibold)
    }
    private var list: some View { TrackList(tracks: songs, style: isAlbum ? .album : .mixed, context: source?.ratingKey, title: source?.title ?? title) }
}

/// Behind the heading of a shelf of songs.
struct SongsPage: View {
    let title: String
    let items: [Item]
    @State private var find = ""
    @State private var filter = PartFilter()

    var body: some View {
        let kept = filter.among(items, .track), found = kept.found(by: find)
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    PageHeading(title)
                    Spacer()
                    Button("Shuffle", systemImage: "shuffle") { Player.shared.play(kept, shuffled: true, title: title) }.buttonStyle(QuietButton(small: true)).disabled(kept.isEmpty)
                    if items.count > 1 { MusicFilterButton(filter: $filter, items: items, kind: .track) }
                }
                MusicFilterChips(filter: $filter, kind: .track, shown: found)
                if kept.isEmpty, !items.isEmpty { PartFilterEmpty(filter: $filter) } else if found.isEmpty, !find.isEmpty { NothingFound(text: find) }
                TrackList(tracks: found, all: kept, style: .mixed, title: title)
            }
            .pagePadding()
        }
        .modifier(FindInPage(text: $find, prompt: say("Find in \(title)")))
    }
}

/// Picks one album, artist or playlist out of all of them.
struct ItemChooser: View {
    let kind: Item.Kind
    let pick: (Item) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    private var store: LibraryStore { .shared }

    private var items: [Item] {
        let all = (kind == .album ? store.albums : kind == .artist ? store.artists : store.playlists) ?? []
        return text.isEmpty ? (kind == .album ? SortOrder.played.sort(all) : SortOrder.title.sort(all)) : all.found(by: text)
    }

    var body: some View {
        NavigationStack {
            List(items) { item in
                Button { Haptics.tick(); pick(item); dismiss() } label: {
                    HStack(spacing: 12) {
                        Artwork(path: item.thumb, pixels: 120, shape: kind == .artist ? .circle : .rounded(6)).frame(width: 40, height: 40)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.title).foregroundStyle(.primary)
                            if !item.artistName.isEmpty { Text(item.artistName).font(.scaled(size: rowFont - 2)).foregroundStyle(.secondary) }
                        }
                        .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .overlay { if items.isEmpty { ContentUnavailableView.search(text: text) } }
            .searchable(text: $text, prompt: "Search")
            .navigationTitle(kind == .album ? "Choose an Album" : kind == .artist ? "Choose an Artist" : "Choose a Playlist")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            #if os(iOS)
            .toolbarTitleDisplayMode(.inline).partSoftTop()
            #endif
        }
        #if os(macOS)
        .frame(width: 420, height: 500)
        #endif
    }
}
