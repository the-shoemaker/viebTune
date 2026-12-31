import SwiftUI

/// Everything that can be done with an album, artist, playlist or song. Comes up after a long press, and from the button with the three dots.
struct ActionsPage: View {
    struct Subject: Identifiable, Equatable { let item: Item; var entry: UUID?; var id: String { item.id } }
    let subject: Subject
    @Environment(\.dismiss) private var dismiss
    private var item: Item { subject.item }
    private var player: Player { .shared }
    private var store: LibraryStore { .shared }
    private var nav: Navigator { .shared }

    var body: some View {
        List {
            HStack(spacing: 10) {
                Cover(item: item, size: 46)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title).font(.headline).lineLimit(2)
                    if !item.detail.isEmpty { Text(item.detail).font(.footnote).foregroundStyle(.white.opacity(0.65)).lineLimit(1) }
                }
            }
            .listRowBackground(Color.clear).accessibilityElement(children: .combine)
            HStack(spacing: 6) {
                queue("Play Next", "text.line.first.and.arrowtriangle.forward") { player.playNext($0) }
                queue("Add to Queue", "text.line.last.and.arrowtriangle.forward") { player.addToQueue($0) }
            }
            .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
            if let entry = subject.entry { row("Remove from Queue", "minus.circle") { player.remove([entry]) } }
            else if item.kind != .track { row("Shuffle", "shuffle") { withSongs { play($0, shuffled: true, in: item) } } }
            if Extras.shared.ratings, [.track, .album].contains(item.kind) { RatingRow(song: item) }
            if !store.isOffline {
                row("Add to Playlist", "text.badge.plus") { withSongs { nav.open(.addToPlaylist($0)) } }
                if [.track, .album, .artist].contains(item.kind) { row("Similar Songs", "dot.radiowaves.left.and.right") { player.startRadio(from: item); nav.showPlayer() } }
            }
            DownloadRow(item: item)
            if item.kind == .track, let id = item.parentRatingKey { row("Go to Album", "square.stack") { nav.leavePlayer(for: store.whole(.album, id, item.parentTitle)) } }
            if item.kind == .track, let id = item.grandparentRatingKey { row("Go to Artist", "music.microphone") { nav.leavePlayer(for: store.whole(.artist, id, item.grandparentTitle)) } }
            if item.kind == .album, let id = item.parentRatingKey { row("Go to Artist", "music.microphone") { nav.leavePlayer(for: store.whole(.artist, id, item.parentTitle)) } }
        }
        .listItemTint(.white.opacity(0.14))
        .containerBackground(for: .navigation) { Glow(path: item.thumb) }
    }

    private func row(_ title: LocalizedStringResource, _ symbol: String, _ run: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); dismiss(); run() } label: { Label { Text(title) } icon: { Image(systemName: symbol).foregroundStyle(.pink) } }
    }
    private func queue(_ title: LocalizedStringResource, _ symbol: String, _ run: @escaping ([Item]) -> Void) -> some View {
        Button {
            dismiss()
            withSongs { all in Haptics.drop(); run(all); store.notice = title.key == "Play Next" ? say("“\(item.title)” comes next") : say("“\(item.title)” is in the queue") }
        } label: {
            VStack(spacing: 3) {
                Image(systemName: symbol).font(.system(size: 17, weight: .semibold))
                Text(title).font(.system(size: isSmallWatch ? 10.5 : 11.5, weight: .medium)).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.8).padding(.horizontal, 5)
            }
            .frame(maxWidth: .infinity, minHeight: 56)
        }
        .buttonStyle(.plain).background(.white.opacity(0.16), in: .rect(cornerRadius: 18, style: .continuous))
    }
    /// Of an album or artist they're looked up first.
    private func withSongs(_ run: @escaping ([Item]) -> Void) {
        if item.kind == .track { return run([item]) }
        Task {
            let all = ((try? await store.tracks(for: item)) ?? []).filter(player.isAvailable)
            if all.isEmpty { store.notice = say("There’s nothing here that can play right now.") } else { run(all) }
        }
    }
}

extension LibraryStore {
    /// The album or artist with everything about it, or at least its name.
    func whole(_ kind: Item.Kind, _ id: String, _ title: String?) -> Item {
        (kind == .album ? albums : artists)?.first { Autoplay.same($0.ratingKey, id) } ?? Item(kind: kind, ratingKey: id, key: "", title: title ?? "", smart: false)
    }
}
