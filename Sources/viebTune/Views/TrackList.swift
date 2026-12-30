import SwiftUI

struct TrackRow: View {
    enum Style { case album, mixed }

    let track: Item
    let number: Int
    let style: Style
    var playlist: Item?
    /// Narrow windows drop the album column, then the rating.
    var width: CGFloat = 900
    /// When it was played, in the history.
    var time: Date?
    /// In the history, only the newest play is the one going on now. The others keep their time.
    var canBePlaying = true
    /// The highest number in the list: the column is only as wide as that needs.
    var highest = 99
    /// In lists where several can be chosen.
    var pick: SongPick?
    let play: () -> Void
    @State private var hovering = false
    /// Rows get their menu when the pointer first reaches them: thousands of unused menus slow scrolling down.
    @State private var touched = false
    #if os(macOS)
    private let isTouch = false
    #else
    private let isTouch = true
    #endif
    private var showsRatings: Bool { Extras.shared.ratings }
    @Environment(\.sortedBy) private var sortedBy
    private var told: String? { time != nil ? nil : (sortedBy == .rating && width > 520 ? nil : sortedBy?.detail(track)) ?? (Extras.shared.plays && (track.plays ?? 0) > 0 ? playCount(track.plays ?? 0) : nil) }
    private var player: Player { .shared }
    private var nav: Navigator { .shared }

    /// On touch screens the whole row plays; the menu leads to the artist.
    @ViewBuilder private var artist: some View {
        if isTouch || !touched || pick?.isChoosing == true { Text(track.artistName).lineLimit(1) } else { ArtistLink(item: track) }
    }

    private func clock(_ time: Date) -> some View { Text(PartDate.time(time)).font(.scaled(size: 11)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).fixedSize() }
    private var column: CGFloat { time != nil ? (PartDate.uses12Hours ? 58 : 40) : max(20, (CGFloat(String(highest).count) * rowFont * 0.64).rounded(.up)) }
    private var gap: CGFloat { time != nil ? 12 : 8 }

    var body: some View {
        let isCurrent = canBePlaying && player.track?.ratingKey == track.ratingKey
        let isLit = style == .album && SongAim.shared.lit == track.id
        let isPicked = pick?.isOn == true, isChoosing = pick?.isChoosing == true, joinsBelow = pick?.joinsBelow == true
        HStack(spacing: 12) {
            ZStack {
                // Keeps its width, so the symbols stand in the middle of where the time was.
                if let time { clock(time).hidden() }
                if isChoosing {
                    Image(systemName: isPicked ? "checkmark.circle.fill" : "circle").font(.system(size: isTouch ? 20 : 16)).foregroundStyle(isPicked ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                        .contentTransition(.symbolEffect(.replace)).fixedSize().transition(.opacity).accessibilityHidden(true)
                } else if hovering {
                    Button { isCurrent ? player.toggle() : play() } label: {
                        Image(systemName: isCurrent && player.isPlaying ? "pause.fill" : "play.fill").font(.scaled(size: 12)).frame(width: 20, height: 26, alignment: time == nil ? .leading : .center).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Play")
                } else if isCurrent {
                    SoundBars(playing: player.isPlaying && !player.isWaiting).frame(width: 18, height: 16)
                } else if let time {
                    clock(time)
                } else {
                    Text("\(number)").foregroundStyle(.secondary).monospacedDigit()
                }
            }
            .frame(width: column, alignment: .leading).padding(.trailing, gap - 12)
            // However it begins or ends: numbers and check marks fade into each other.
            .animation(.smooth(duration: 0.25), value: isChoosing)
            if style == .mixed { Artwork(path: track.thumb, pixels: 96, shape: .rounded(5)).frame(width: 36, height: 36) }
            VStack(alignment: .leading, spacing: 1) {
                Text(track.title).fontWeight(isCurrent ? .semibold : .regular).foregroundStyle(isCurrent ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary)).lineLimit(1)
                if style == .mixed || (track.originalTitle != nil && track.originalTitle != track.grandparentTitle) {
                    FadingLine(fact: width <= 520 ? told : nil, isColumn: true) { artist }.font(.scaled(size: rowFont - 1.5)).foregroundStyle(.secondary)
                } else if width <= 520, let told { Text(told).font(.scaled(size: rowFont - 1.5)).foregroundStyle(.secondary).lineLimit(1) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if style == .mixed, width > 620 {
                Group { if touched, !isChoosing { LinkText(track.albumName) { nav.open(track) } } else { Text(track.albumName).lineLimit(1) } }
                    .foregroundStyle(.secondary)
                    .frame(width: width * 0.28, alignment: .leading)
            }
            if width > 520, showsRatings {
                let rated = LibraryStore.shared.stars(track) > 0
                // Only built when there's something to see; most rows in a long list never need it.
                // Its place stays free, or the columns wouldn't line up.
                ZStack { if rated || touched { Stars(item: track, size: 10).opacity(hovering || rated ? 1 : 0).allowsHitTesting(!isChoosing) } }.frame(width: 76, alignment: .trailing)
            }
            if width > 520, sortedBy != nil || Extras.shared.plays, time == nil { ColumnFact(told ?? "").font(.scaled(size: rowFont - 2)).foregroundStyle(.secondary).frame(width: 112, alignment: .trailing).transition(.opacity) }
            if width <= 520 { RatingMark(item: track, size: 12) }
            ZStack { DownloadMark(item: track, size: isTouch ? 13 : 12) }.frame(width: width > 620 ? 16 : nil)
            Text(track.seconds.clock).foregroundStyle(.secondary).monospacedDigit().frame(width: 46, alignment: .trailing)
            if !isTouch, !touched { Color.clear.frame(width: 22, height: 22) } else {
            Menu { menu(full: false) } label: { Image(systemName: "ellipsis").frame(width: isTouch ? 44 : 22, height: isTouch ? 48 : 22).contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                // Missing it would play the song: easy to hit, without taking more room.
                .padding(.horizontal, isTouch ? -11 : 0)
                .opacity(isChoosing ? 0 : hovering || isTouch ? 1 : 0)
                .allowsHitTesting(!isChoosing)
                .foregroundStyle(isTouch ? .secondary : .primary)
                .accessibilityLabel("More")
            }
        }
        .font(.scaled(size: rowFont))
        .opacity(player.isAvailable(track) ? 1 : 0.35)
        .padding(.horizontal, isTouch ? 0 : 10)
        .frame(height: ((style == .mixed ? 48 : 40) + (isTouch ? 8 : 0)) * TextScale.now)
        .background { RoundedRectangle(cornerRadius: isTouch ? 12 : 8, style: .continuous).fill(.tint.opacity(isLit ? 0.24 : 0)).padding(.horizontal, isTouch ? -10 : 0).animation(isLit ? .easeInOut(duration: 0.35) : .easeInOut(duration: 0.8), value: isLit) }
        .background {
            let top: CGFloat = isPicked && pick?.joinsAbove == true ? 0 : 8, bottom: CGFloat = isPicked && joinsBelow ? 0 : 8
            UnevenRoundedRectangle(topLeadingRadius: top, bottomLeadingRadius: bottom, bottomTrailingRadius: bottom, topTrailingRadius: top, style: .continuous)
                .fill(.primary.opacity(isPicked && !isTouch ? 0.12 : hovering ? 0.07 : 0)).animation(.smooth(duration: 0.18), value: [isPicked, top == 0, bottom == 0])
        }
        // None along the edge of chosen rows either.
        .overlay(alignment: .bottom) { RowLine(hidden: hovering || isLit || ((isPicked || joinsBelow) && !isTouch)).padding(.leading, column + gap + (style == .mixed ? 48 : 0) + rowInset).padding(.trailing, rowInset) }
        .contentShape(Rectangle())
        .pageHover { hovering = $0; if $0 { touched = true } }
        .onTapGesture(count: isTouch ? 1 : 2) {
            // On the Mac, every single click already chooses.
            if isChoosing { if isTouch { pick?.toggle() } } else if !player.pressedAgain(track) { play() }
        }
        #if os(macOS)
        .simultaneousGesture(TapGesture().onEnded { if let pick { SongSelection.shared.click(pick.id, in: pick.list, of: pick.all(), playlist: pick.playlist) } })
        #endif
        .itemMenu { menu(full: true) }
        .modifier(DragSong(key: track.ratingKey, on: touched))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isChoosing ? (isPicked ? [.isButton, .isSelected] : .isButton) : isCurrent ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default) { if isChoosing { pick?.toggle() } else { play() } }
        .modifier(RowSwipes(item: track, playlist: playlist, isOn: !isChoosing))
    }

    /// `full`: opened on the row itself, not with the dots.
    @ViewBuilder private func menu(full: Bool) -> some View {
        if pick?.isOneOfSeveral == true { SelectionMenu() } else {
            if full { Button("Play", systemImage: "play", action: play) }
            FadeInItem(play: play)
            MixItem(song: track)
            ItemMenu(item: track, playlist: playlist)
            if let pick, !pick.isChoosing { Divider(); Button("Select", systemImage: "checkmark.circle") { pick.begin() } }
        }
    }
}

struct TrackList: View {
    let tracks: [Item]
    /// The whole list when `tracks` is only what was found in it: that's what plays.
    var all: [Item]?
    let style: TrackRow.Style
    var context: String?
    /// Shown in the queue: "From …".
    var title: String?
    var playlist: Item?
    var times: [Date]?
    /// For lists where a song can appear twice.
    var ids: [UUID]?
    @State private var width: CGFloat = 900
    /// Which list it is, for choosing several songs.
    @State private var list = UUID()
    #if os(iOS)
    @State private var places = TwoFingerSelect.Places()
    #endif

    private func id(_ i: Int) -> String { ids?[i].uuidString ?? tracks[i].id }
    private var choices: [SongSelection.Song] { tracks.indices.map { .init(id: id($0), item: tracks[$0]) } }

    /// Whether the row after this one follows right below it, without the title of another disc in between.
    private func joins(_ i: Int, _ discs: Set<Int>) -> Bool {
        tracks.indices.contains(i) && tracks.indices.contains(i + 1) && (style != .album || discs.count < 2 || tracks[i].discNumber == tracks[i + 1].discNumber)
    }

    private struct Row: Identifiable { let id: String; let index: Int }

    var body: some View {
        let discs = Set(tracks.map { $0.discNumber ?? 1 })
        let highest = max(tracks.count, style == .album ? tracks.compactMap(\.index).max() ?? 0 : 0)
        Group {
            // Short ones all at once: then they can open and close smoothly.
            if tracks.count <= 30 { VStack(alignment: .leading, spacing: 0) { rows(discs, highest) } } else { LazyVStack(alignment: .leading, spacing: 0) { rows(discs, highest) } }
        }
        #if os(iOS)
        .modifier(TwoFingerSelect(places: places, list: list, playlist: playlist, all: { choices }))
        #endif
        .measuresWidth { width = $0 }
        // The text starts where everything else on the page does, only the highlight reaches out.
        .padding(.horizontal, -rowInset)
        .onChange(of: tracks) { SongSelection.shared.changed(list, to: choices) }
        .onDisappear { if SongSelection.shared.list == list { SongSelection.shared.clear() } }
    }

    private func rows(_ discs: Set<Int>, _ highest: Int) -> some View {
            ForEach(tracks.indices.map { Row(id: id($0), index: $0) }) { row in
                let i = row.index, track = tracks[i]
                if style == .album, discs.count > 1, i == 0 || tracks[i - 1].discNumber != track.discNumber {
                    Text("Disc \(track.discNumber ?? 1)").font(.scaled(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                        .padding(.leading, rowInset).padding(.top, i == 0 ? 0 : 16).padding(.bottom, 4)
                }
                TrackRow(track: track, number: style == .album ? track.index ?? i + 1 : i + 1, style: style, playlist: playlist, width: width, time: times?[i], highest: highest, pick: SongPick(list: list, id: row.id, playlist: playlist, above: joins(i - 1, discs) ? id(i - 1) : nil, below: joins(i, discs) ? id(i + 1) : nil, all: { choices })) {
                    Player.shared.play(all ?? tracks, startingAt: all?.firstIndex(of: track) ?? i, shuffled: style == .album ? false : nil, context: context, title: title ?? playlist?.title)
                }
                #if os(iOS)
                .modifier(TwoFingerSelect.Place(id: row.id, places: places))
                #endif
                .transition(.opacity)
            }
    }
}

struct DragSong: ViewModifier {
    let key: String, on: Bool
    func body(content: Content) -> some View {
        if on { content.draggable("plex:\(key)") } else { content }
    }
}
