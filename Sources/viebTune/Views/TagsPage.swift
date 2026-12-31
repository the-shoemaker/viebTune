import SwiftUI

/// Genres, moods and styles as coloured tiles with covers from your own library.
struct TagsPage: View {
    let kind: TagKind
    let tags: [Tag]
    let client: any MusicClient
    let library: String
    /// Counts up to send the page back to its top.
    var topCalls = 0
    @State private var position = ScrollPosition()
    private var covers: TileCovers { .of(kind, library: library) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if tags.isEmpty { Text("Nothing here yet.").foregroundStyle(.secondary) }
                #if os(macOS)
                let columns = [GridItem(.adaptive(minimum: 200, maximum: 320), spacing: 16)]
                #else
                let columns = [GridItem(.adaptive(minimum: 155, maximum: 280), spacing: 12)]
                #endif
                LazyVGrid(columns: columns, spacing: columns[0].spacing ?? 16) {
                    ForEach(Array(tags.enumerated()), id: \.element.id) { i, tag in
                        let look = TileLook(hue: Self.hues[i * 5 % Self.hues.count], thumbs: covers.found[tag.id] ?? [], isArtist: kind.isArtist)
                        Tile(title: tag.title, look: look) { spot in
                            covers.hues[tag.id] = look.hue
                            Navigator.shared.open(.tag(kind, tag), art: .tile(look), from: spot, radius: 14, lies: true)
                        }
                        .itemMenu {
                            TagMenu(kind: kind, tag: tag)
                            Divider()
                            Button("Open", systemImage: "arrow.right") { covers.hues[tag.id] = look.hue; Navigator.shared.open(.tag(kind, tag)) }
                        }
                        .task { await covers.load(tag, kind: kind, client: client, library: library) }
                    }
                }
            }
            .pagePadding()
            // The title is in a bar of its own here.
            .padding(.top, 6 - pageTopRoom)
        }
        .scrollPosition($position)
        .onChange(of: topCalls) { withAnimation(.smooth(duration: 0.45)) { position.scrollTo(edge: .top) } }
    }

    /// Round the colour wheel. Steps of five never put two alike side by side.
    static let hues: [Double] = [18, 42, 66, 96, 138, 162, 192, 226, 256, 284, 312, 346]
}

/// Picks covers for the tiles, a different one for each as far as possible.
@MainActor @Observable
final class TileCovers {
    /// The colours tiles had, for the pages behind them.
    @ObservationIgnored var hues: [String: Double] = [:]
    func look(_ tag: Tag, isArtist: Bool) -> TileLook {
        // Opened some other way: always the same one for the same name.
        TileLook(hue: hues[tag.id] ?? TagsPage.hues[tag.title.unicodeScalars.reduce(0) { ($0 * 31 + Int($1.value)) % 9973 } % TagsPage.hues.count], thumbs: found[tag.id] ?? [], isArtist: isArtist)
    }
    private(set) var found: [String: [String]] = [:]
    @ObservationIgnored private var used = Set<String>()
    /// Kept while the app runs, so the tiles are complete when you come back.
    private static var all: [String: TileCovers] = [:]
    static func of(_ kind: TagKind, library: String) -> TileCovers {
        let key = kind.rawValue + library
        if let known = all[key] { return known }
        let new = TileCovers(); all[key] = new; return new
    }

    func load(_ tag: Tag, kind: TagKind, client: any MusicClient, library: String) async {
        guard found[tag.id] == nil, let items = try? await client.tagItems(kind, tag: tag.id, library: library, limit: 12) else { return }
        let thumbs = items.compactMap(\.thumb)
        let fresh = thumbs.filter { !used.contains($0) }
        let picked = Array((fresh + thumbs.filter(used.contains)).prefix(2))
        used.formUnion(picked)
        found[tag.id] = picked
    }
}

struct TileLook { var hue: Double, thumbs: [String], isArtist: Bool }

/// Colour with two of its covers, in any size: leaning into the corner beside a name, or lying loosely in the middle when there's none.
struct TileArt: View {
    let tile: TileLook
    var hovering = false
    /// 0 in the corner, 1 in the middle. Anything between while it flies from one to the other.
    var middle: CGFloat = 0

    private func between(_ corner: CGFloat, _ centre: CGFloat) -> CGFloat { corner + (centre - corner) * middle }

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.height * 0.57, geo.size.width * 0.5)
            TileGlow(hue: tile.hue)
                .overlay {
                    ZStack {
                        if tile.thumbs.count > 1 {
                            cover(tile.thumbs[1], side).rotationEffect(.degrees(between(hovering ? 4 : 10, -12)))
                                .offset(x: side * between(hovering ? -0.41 : -0.27, -0.21), y: side * between(0.1, -0.15)).opacity(between(0.75, 0.9))
                        }
                        if let first = tile.thumbs.first {
                            // On its own, it lies right in the middle.
                            cover(first, side).rotationEffect(.degrees(between(hovering ? 16 : 22, 9)))
                                .offset(x: tile.thumbs.count > 1 ? side * between(0, 0.21) : 0, y: tile.thumbs.count > 1 ? side * between(0, 0.15) : 0).transition(.opacity)
                        }
                    }
                    .position(x: between(geo.size.width - side * 0.3, geo.size.width / 2), y: between(geo.size.height - side * 0.33, geo.size.height / 2))
                    .animation(.spring(response: 0.35, dampingFraction: 0.7), value: hovering)
                    .animation(.easeOut(duration: 0.25), value: tile.thumbs)
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()
        }
    }

    private func cover(_ path: String, _ side: CGFloat) -> some View {
        Artwork(path: path, pixels: 240, shape: tile.isArtist ? .circle : .rounded(side * 0.073)).frame(width: side, height: side).shadow(color: .black.opacity(0.35), radius: side * 0.07, y: side * 0.035)
    }
}

private struct Tile: View {
    let title: String
    let look: TileLook
    let open: (UUID) -> Void
    @State private var hovering = false
    @State private var spot = UUID()

    var body: some View {
        Button { open(spot) } label: {
            TileArt(tile: look, hovering: hovering)
                .overlay(alignment: .topLeading) {
                    Text(title).font(.scaled(size: 17, weight: .bold)).foregroundStyle(.white).shadow(color: .black.opacity(0.25), radius: 4, y: 1)
                        .lineLimit(2).multilineTextAlignment(.leading).minimumScaleFactor(0.8)
                        .padding(14).padding(.trailing, 30)
                }
                .aspectRatio(1.72, contentMode: .fit)
                .clipShape(.rect(cornerRadius: 14, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(LinearGradient(colors: [.white.opacity(0.22), .white.opacity(0.04)], startPoint: .top, endPoint: .bottom), lineWidth: 0.5) }
                .contentShape(Rectangle())
                .modifier(CoverSource(id: spot, hovering: hovering))
        }
        .buttonStyle(TilePress())
        .pageHover { hovering = $0 }
        .accessibilityLabel(title)
    }
}

/// One genre, mood or style: play it, or pick something from it.
struct TagPage: View {
    let kind: TagKind
    let tag: Tag
    let items: [Item]
    let client: any MusicClient
    let library: String
    @AppStorage("sort.tag") private var order = Sorting(.plays)
    @State private var filter = PartFilter()
    @Environment(\.found) private var find
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var covers: TileCovers { .of(kind, library: library) }

    var body: some View {
        let of: Item.Kind = kind.isArtist ? .artist : .album, kept = filter.among(items, of), found = kept.found(by: find), look = covers.look(tag, isArtist: kind.isArtist)
        let count = kind.isArtist ? artists(items.count) : albums(items.count)
        // Only a genre can also be asked of songs.
        let smart: PartFilter? = kind == .albumGenres && filter["genre"].isEmpty ? { var all = filter; all["genre"] = [tag.title]; return all }() : nil
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if find.isEmpty || sizeClass != .compact {
                    Header(item: nil, title: tag.title, subtitle: nil, detail: "\(kind.single) • \(count)", key: Route.tag(kind, tag).landing, tile: look,
                           play: { Player.shared.play(tag, kind: kind, shuffled: $0) }) {
                        Menu { TagMenu(kind: kind, tag: tag) } label: { Image(systemName: "ellipsis") }
                            .menuButton().accessibilityLabel("More")
                    }
                }
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text(kind.isArtist ? "Artists" : "Albums").font(.scaled(size: 19, weight: .bold))
                        Spacer()
                        ArrangeControls(order: $order, options: SortOrder.options(for: of), filter: items.count > 1 ? ($filter, items, of) : nil)
                    }
                    MusicFilterChips(filter: $filter, kind: of, shown: order.sort(found), smart: smart)
                    if kept.isEmpty, !items.isEmpty { PartFilterEmpty(filter: $filter) } else if found.isEmpty { if find.isEmpty { Text("Nothing here yet.").foregroundStyle(.secondary) } else { NothingFound(text: find) } }
                    Covers(items: order.sort(found)).environment(\.sortedBy, order.order)
                }
            }
            .pagePadding()
        }
        .task { await covers.load(tag, kind: kind, client: client, library: library) }
    }
}

struct TagMenu: View {
    let kind: TagKind
    let tag: Tag
    var body: some View {
        Button("Play", systemImage: "play") { Player.shared.play(tag, kind: kind, shuffled: false) }
        Button("Shuffle", systemImage: "shuffle") { Player.shared.play(tag, kind: kind, shuffled: true) }
        Divider()
        Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") { Player.shared.queue(tag, kind: kind, next: true) }
        Button("Add to Queue", systemImage: "text.append") { Player.shared.queue(tag, kind: kind, next: false) }
    }
}

struct TilePress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.97 : 1).animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}
