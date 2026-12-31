import SwiftUI

/// Presses play and shows the player.
@MainActor func play(_ songs: [Item], from start: Int? = nil, shuffled: Bool? = nil, in list: Item? = nil) {
    guard !songs.isEmpty else { return }
    Haptics.tap()
    Player.shared.play(songs, startingAt: start, shuffled: shuffled, context: list?.ratingKey, title: list?.title)
    Navigator.shared.showPlayer()
}

/// A title in a list that changes. As a row, because watchOS crashes when a whole section goes away together with rows of the last one.
struct ListTitle: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        Text(title).font(.system(.footnote, weight: .semibold)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
            .listRowBackground(Color.clear).listRowInsets(EdgeInsets(top: 6, leading: 8, bottom: 0, trailing: 8))
    }
}

extension Item {
    var symbol: String {
        switch kind {
        case .artist: "music.microphone"
        case .album: "square.stack"
        case .track, .other: "music.note"
        case .playlist: "music.note.list"
        case .collection: "rectangle.stack"
        case .folder: "folder"
        }
    }
    @MainActor var detail: String {
        switch kind {
        case .track, .album: artistName
        case .playlist, .collection: count.map(songs) ?? kind.title
        default: ""
        }
    }
}

struct Cover: View {
    let item: Item
    var size: CGFloat = 36
    var body: some View {
        Artwork(path: item.thumb, pixels: 120, shape: item.kind == .artist ? .circle : .rounded(size / 6), symbol: item.symbol).frame(width: size, height: size)
    }
}

/// On its way, here, or failed. Nothing if it isn't downloaded.
struct DownloadMark: View {
    let item: Item
    var body: some View {
        switch Downloads.shared.state(of: item) {
        case .none: EmptyView()
        case .loading(let value): Ring(value: value).frame(width: 13, height: 13).accessibilityLabel("Downloading")
        case .failed: Image(systemName: "exclamationmark.circle").font(.system(size: 12)).foregroundStyle(.orange).accessibilityLabel("Download failed")
        case .done: Image(systemName: "arrow.down.circle.fill").font(.system(size: 12)).foregroundStyle(.secondary).accessibilityLabel("Downloaded")
        }
    }
}

struct Ring: View {
    let value: Double
    var width: CGFloat = 2
    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.2), lineWidth: width)
            Circle().trim(from: 0, to: max(value, 0.03)).stroke(.white, style: StrokeStyle(lineWidth: width, lineCap: .round)).rotationEffect(.degrees(-90))
        }
        .padding(width / 2)
    }
}

/// An album, artist, playlist or song in any list.
struct ItemRow: View {
    let item: Item
    var body: some View {
        HStack(spacing: 9) {
            Cover(item: item)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).font(.system(.body, weight: .medium)).lineLimit(1)
                if !item.detail.isEmpty { Text(item.detail).font(.footnote).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 0)
            DownloadMark(item: item)
        }
    }
}

/// Opens the page of an album, artist or playlist. A song plays.
struct ItemButton: View {
    let item: Item
    var body: some View {
        Pressable(item: item) { if item.kind == .track { play([item], from: 0) } else { Navigator.shared.open(.item(item)) } } label: { ItemRow(item: item) }.queueActions(item)
    }
}

struct SongRow: View {
    let song: Item
    /// On its album it has a number, anywhere else a cover.
    var onAlbum = false
    private var isCurrent: Bool { Player.shared.track?.ratingKey == song.ratingKey }

    var body: some View {
        HStack(spacing: 9) {
            if onAlbum {
                Group {
                    if isCurrent { Image(systemName: "waveform").foregroundStyle(.pink) } else { Text(song.index.map(String.init) ?? "·").foregroundStyle(.secondary).monospacedDigit() }
                }
                .font(.system(.footnote, weight: .medium)).frame(minWidth: 18)
            } else { Cover(item: song) }
            VStack(alignment: .leading, spacing: 1) {
                Text(song.title).font(.system(.body, weight: .medium)).lineLimit(1).foregroundStyle(isCurrent ? AnyShapeStyle(.pink) : AnyShapeStyle(.primary))
                if !onAlbum || song.originalTitle != nil { Text(song.artistName).font(.footnote).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 0)
            DownloadMark(item: song)
        }
        .opacity(Player.shared.isAvailable(song) ? 1 : 0.4)
    }
}

extension View {
    /// Swiped to the right: next. To the left: at the end of the queue.
    func queueActions(_ item: Item) -> some View {
        @MainActor func add(_ run: @escaping ([Item]) -> Void) { Task { let all = item.kind == .track ? [item] : ((try? await LibraryStore.shared.tracks(for: item)) ?? []).filter(Player.shared.isAvailable); if !all.isEmpty { Haptics.drop(); run(all) } } }
        return swipeActions(edge: .leading) { Button { add(Player.shared.playNext) } label: { Label("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") }.tint(.indigo) }
            .swipeActions(edge: .trailing) { Button { add(Player.shared.addToQueue) } label: { Label("Add to Queue", systemImage: "text.line.last.and.arrowtriangle.forward") }.tint(.orange) }
    }
    /// What's playing is one press away on every page.
    func playerButton() -> some View {
        toolbar {
            if Player.shared.track != nil {
                ToolbarItem(placement: .topBarTrailing) { Button { Navigator.shared.showPlayer() } label: { Image(systemName: "waveform") }.accessibilityLabel("Now Playing") }
            }
        }
    }
}

/// Instead of an empty list.
struct Empty: View {
    let title: LocalizedStringResource, symbol: String
    var note: LocalizedStringResource?
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 26)).foregroundStyle(.secondary)
            Text(title).font(.headline).multilineTextAlignment(.center)
            if let note { Text(note).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center) }
        }
        .frame(maxWidth: .infinity).padding(.vertical, 14).listRowBackground(Color.clear)
    }
}
