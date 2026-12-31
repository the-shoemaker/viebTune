import SwiftUI

/// Cover, title and subtitle. A play button appears under the pointer.
struct Card: View {
    let item: Item
    var subtitle: String?
    var collection: Item?
    var space: Namespace.ID?
    @State private var hovering = AppInfo.pretendsHover
    @State private var spot = UUID()
    @AppStorage("coverWidth") private var size = CoverSize.standard
    private var nav: Navigator { .shared }
    @Environment(\.playSong) private var playSong

    @Environment(\.sortedBy) private var sortedBy
    @Environment(\.keepsFactLine) private var keepsLine
    private var detail: String {
        if let subtitle { return subtitle }
        switch item.kind {
        case .album: return item.artistName
        case .playlist: return [item.holds, item.parentTitle].compactMap { $0 }.joined(separator: " • ")
        case .collection: return item.holds ?? ""
        case .track: return item.artistName
        default: return ""
        }
    }
    private func open(flying: Bool) {
        if item.kind == .track, let playSong { playSong(item) } else if flying { nav.open(item, from: spot, radius: item.kind == .artist ? 999 : 10, badge: hovering ? (item.kind == .artist ? .middle : .corner) : nil) } else { nav.open(item) }
    }

    var body: some View {
        let isArtist = item.kind == .artist
        // On an artist's page the year stands where the artist would be, and there's room beside it.
        let alone = subtitle != nil || detail.isEmpty, facts = facts(item, sortedBy: sortedBy, year: subtitle == nil)
        let line = alone ? [facts, facts == detail ? nil : detail].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " • ") : detail
        VStack(alignment: isArtist ? .center : .leading, spacing: 2) {
            Artwork(path: item.thumb, pixels: size.width > 190 ? 640 : 400, shape: isArtist ? .circle : .rounded(10), symbol: isArtist ? "music.microphone" : "music.note")
                .modifier(FlyingCover(id: item.id, space: space))
                .shadow(color: .black.opacity(0.22), radius: 7, y: 4)
                .overlay {
                    ZStack {
                        if hovering, !CoverSource.isAway(spot) {
                            PlayBadge(badge: isArtist ? .middle : .corner) { if item.kind == .track, let playSong { playSong(item) } else { Player.shared.play(item) } }
                                .clipShape(isArtist ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 10, style: .continuous)))
                                .transition(.opacity)
                        }
                    }
                    // Back from its flight, under the pointer: it comes softly.
                    .animation(.easeOut(duration: 0.2), value: CoverSource.isAway(spot))
                }
                .modifier(CoverSource(id: spot, hovering: hovering))
                .padding(.bottom, 7)
            Text(item.title).font(.scaled(size: 13, weight: .medium)).lineLimit(1)
            HStack(spacing: 4) {
                DownloadMark(item: item, size: 11)
                RatingMark(item: item)
                if !line.isEmpty { Text(line).font(.scaled(size: 12)).foregroundStyle(.secondary).lineLimit(1).contentTransition(.opacity) }
            }
            if !alone, let facts, keepsLine || !facts.isEmpty {
                Text(facts.isEmpty ? " " : facts).font(.scaled(size: 12)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).contentTransition(.opacity)
                    .transition(.opacity)
            }
        }
        .contentShape(Rectangle())
        .pageHover { inside in withAnimation(.easeOut(duration: 0.15)) { hovering = inside } }
        .onTapGesture { open(flying: true) }
        .itemMenu { if item.kind == .track { MixItem(song: item) }; ItemMenu(item: item, collection: collection) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { open(flying: false) }
    }
}

enum SortOrder: String, Codable, CaseIterable, Identifiable {
    case title, artist, year, oldest, plays, played, added, rating
    /// As it is on the album or in the playlist.
    case own
    case album, quality, length, random
    var id: String { rawValue }
    var title: String {
        switch self {
        case .title: say("Name")
        case .artist: say("Artist")
        case .added: say("Recently Added")
        case .played: say("Recently Played")
        case .year: say("Newest Release")
        case .oldest: say("Oldest Release")
        case .plays: say("Most Played")
        case .rating: say("Rating")
        case .own: say("Original Order")
        case .album: say("Album")
        case .quality: say("Quality")
        case .length: say("Length")
        case .random: say("Random")
        }
    }

    static func options(for kind: Item.Kind) -> [SortOrder] {
        switch kind {
        case .album: [.title, .artist, .year, .plays, .played, .added, .rating, .quality, .random]
        case .artist: [.title, .plays, .played, .added, .rating, .random]
        case .track: [.own, .title, .artist, .album, .plays, .played, .added, .rating, .quality, .length, .random]
        default: [.title, .added, .played, .random]
        }
    }

    @MainActor func sort(_ items: [Item]) -> [Item] {
        // Thousands of names take a moment, and pages ask again every time something on them changes.
        guard items.count > 150, [.title, .artist, .album].contains(self) else { return sorted(items) }
        if let i = Self.done.firstIndex(where: { $0.order == self && $0.items == items }) {
            let hit = Self.done.remove(at: i)
            Self.done.append(hit)
            return hit.sorted
        }
        let new = sorted(items)
        Self.done.append((self, items, new))
        if Self.done.count > 6 { Self.done.removeFirst() }
        return new
    }
    @MainActor private static var done: [(order: SortOrder, items: [Item], sorted: [Item])] = []

    @MainActor private func sorted(_ items: [Item]) -> [Item] {
        switch self {
        case .title: return Self.alphabetical(items, by: \.sortKey)
        case .artist:
            return Self.alphabetical(items.sorted { ($0.year ?? 0) < ($1.year ?? 0) }, by: \.artistName)
        case .added: return items.sorted { ($0.addedAt ?? 0) > ($1.addedAt ?? 0) }
        case .played: return items.sorted { ($0.lastViewedAt ?? 0) > ($1.lastViewedAt ?? 0) }
        case .year: return items.sorted { ($0.released ?? "\($0.year ?? 0)") > ($1.released ?? "\($1.year ?? 0)") }
        case .oldest: return items.sorted { ($0.released ?? "\($0.year ?? 9999)") < ($1.released ?? "\($1.year ?? 9999)") }
        case .plays: return items.sorted { ($0.plays ?? 0) > ($1.plays ?? 0) }
        case .rating:
            let store = LibraryStore.shared
            return items.sorted { store.stars($0) > store.stars($1) }
        case .own: return items
        case .album: return items.sorted(by: Item.albumOrder)
        case .quality: return Self.alphabetical(items, by: \.sortKey).map { (AlbumQuality.rate($0), $0) }.enumerated().sorted { ($1.element.0, $0.offset) < ($0.element.0, $1.offset) }.map(\.element.1)
        case .length: return items.sorted { $0.seconds < $1.seconds }
        case .random: return Self.shuffled(items)
        }
    }

    /// What a name is filed under: no brackets or quotes in front, "#" for numbers and signs.
    static func letter(_ name: String) -> (letter: String, name: Substring) {
        let name = name.drop { !$0.isLetter && !$0.isNumber }
        guard let first = name.first, first.isLetter else { return ("#", name) }
        return (String(String(first).folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).uppercased().prefix(1)), name)
    }

    /// A to Z, then everything under "#", so every letter is one stretch of the list.
    private static func alphabetical(_ items: [Item], by name: (Item) -> String) -> [Item] {
        items.enumerated().map { i, item in (i, item, filed: letter(name(item))) }.sorted { a, b in
            if a.filed.letter != b.filed.letter {
                if a.filed.letter == "#" || b.filed.letter == "#" { return b.filed.letter == "#" }
                return a.filed.letter.localizedStandardCompare(b.filed.letter) == .orderedAscending
            }
            let order = String(a.filed.name).localizedStandardCompare(String(b.filed.name))
            return order == .orderedSame ? a.0 < b.0 : order == .orderedAscending
        }.map { $0.1 }
    }
}

/// How wide covers are, everywhere, in points.
struct CoverSize: RawRepresentable, Equatable {
    var rawValue: Int
    #if os(macOS)
    static let range = 56.0...300.0, usual = 160
    #else
    static let range = 56.0...180.0, usual = 150
    #endif
    /// The old small, medium and large still count.
    static let standard: CoverSize = switch UserDefaults.standard.string(forKey: "coverSize") {
        case "small": CoverSize(rawValue: 104)
        case "large": CoverSize(rawValue: Int(min(220, range.upperBound)))
        default: CoverSize(rawValue: usual)
    }

    var width: CGFloat { CGFloat(rawValue) }
    var spacing: CGFloat { min(max(width * 0.13, 9), 26) }
    var columns: [GridItem] { [GridItem(.adaptive(minimum: width, maximum: width * 1.5), spacing: spacing, alignment: .top)] }
    var rowSpacing: CGFloat { min(max(width * 0.17, 14), 28) }
    /// How many of this size fit beside each other, like the grid counts.
    func perRow(_ inner: CGFloat) -> Int { max(1, Int((inner + spacing) / (width + spacing))) }
    #if os(iOS)
    /// On a phone only these make a difference: 5, 4, 3 or 2 in a row, each as big as fits. An iPad has room for more.
    @MainActor static var steps: [CoverSize] {
        let page = Platform.page, inner = min(page.width, page.height) - 2 * pageMargin
        return (2...(inner < 480 ? 5 : CoverSize(rawValue: Int(range.lowerBound)).perRow(inner))).reversed().compactMap { count in stride(from: Int(range.upperBound), through: Int(range.lowerBound), by: -1).lazy.map(CoverSize.init).first { $0.perRow(inner) == count } }
    }
    /// The step this size looks like.
    @MainActor var step: Int {
        let page = Platform.page, inner = min(page.width, page.height) - 2 * pageMargin, mine = perRow(inner)
        return Self.steps.firstIndex { $0.perRow(inner) <= mine } ?? Self.steps.count - 1
    }
    #endif
    /// On shelves, which scroll sideways.
    var shelf: CGFloat { width * 1.1 }
}

/// Small and large cover with a slider between them.
struct CoverSizeSlider: View {
    @AppStorage("coverWidth") private var size = CoverSize.standard
    #if os(iOS)
    @State private var moved = Date.distantPast
    #endif

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "square.grid.3x3.fill").font(.scaled(size: 13)).foregroundStyle(.secondary)
            #if os(iOS)
            Slider(value: Binding(get: { Double(size.step) }, set: { new in
                let new = CoverSize.steps[min(max(Int(new.rounded()), 0), CoverSize.steps.count - 1)]
                guard new.step != size.step else { return }
                // Thrown against its end, the system's slider lets you feel that by itself.
                let isEnd = new.step == 0 || new.step == CoverSize.steps.count - 1, isFast = abs(new.step - size.step) > 1 || Date.now.timeIntervalSince(moved) < 0.15
                if !(isEnd && isFast) { Haptics.tick() }
                moved = .now
                withAnimation(.smooth(duration: 0.3)) { size = new }
            }), in: 0...Double(CoverSize.steps.count - 1), step: 1) { Text("Cover Size") }
                .labelsHidden()
                .accessibilityLabel("Cover Size")
            #else
            Slider(value: Binding(get: { Double(size.rawValue) }, set: { new in
                let new = CoverSize(rawValue: Int((new / 4).rounded()) * 4)
                guard new != size else { return }
                if new.rawValue / 20 != size.rawValue / 20 { Haptics.tick() }
                withAnimation(.smooth(duration: 0.25)) { size = new }
            }), in: CoverSize.range) { Text("Cover Size") }
                .labelsHidden()
                .accessibilityLabel("Cover Size")
            #endif
            Image(systemName: "square.fill").font(.scaled(size: 17)).foregroundStyle(.secondary)
        }
    }
}

/// A small picture of the real page: as many covers beside and below each other as you'll get.
struct CoverSizePreview: View {
    @AppStorage("coverWidth") private var size = CoverSize.standard
    @State private var room: CGFloat = 400

    var body: some View {
        let page = Platform.page
        #if os(macOS)
        let width = room
        #else
        let width = min(room, 210)
        #endif
        let scale = width / page.width, corner: CGFloat = Platform.name == "iOS" ? 26 : 10
        let inner = page.width - 2 * pageMargin
        // Like the real grid fills a line: as many as fit, stretched to the margins.
        let columns = max(1, Int((inner + size.spacing) / (size.width + size.spacing)))
        let side = min((inner - CGFloat(columns - 1) * size.spacing) / CGFloat(columns), size.width * 1.5)
        let rows = Int(page.height / (side + 40 + size.rowSpacing)) + 1
        let items = Array(SortOrder.played.sort(LibraryStore.shared.albums ?? []).prefix(columns * rows))
        VStack(spacing: 8) {
            Color.clear
                // As wide as there's room, never pushing anything wider: the room is only known once it's been laid out.
                .frame(maxWidth: width).frame(height: page.height * scale)
                .overlay(alignment: .topLeading) {
                    LazyVGrid(columns: size.columns, alignment: .leading, spacing: size.rowSpacing) {
                        ForEach(items) { item in
                            VStack(alignment: .leading, spacing: 2) {
                                Artwork(path: item.thumb, pixels: 400, shape: .rounded(10)).padding(.bottom, 7)
                                Text(item.title).font(.scaled(size: 13, weight: .medium))
                                Text(item.artistName).font(.scaled(size: 12)).foregroundStyle(.secondary)
                            }
                            .lineLimit(1)
                        }
                    }
                    .padding(pageMargin)
                    .frame(width: page.width, height: page.height, alignment: .top)
                    .scaleEffect(scale, anchor: .topLeading)
                    .frame(width: width, height: page.height * scale, alignment: .topLeading)
                }
                .background(.background)
                .clipShape(.rect(cornerRadius: corner, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: corner, style: .continuous).strokeBorder(.primary.opacity(0.14), lineWidth: 1) }
            Text(columns == 1 ? "1 per row" : "\(columns) per row").font(.scaled(size: 12)).foregroundStyle(.secondary).monospacedDigit().contentTransition(.numericText())
        }
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { room = $0 }
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
    }
}

/// Sort menu and grid or list, at the top right of every collection of covers.
struct ArrangeControls: View {
    @Binding var order: Sorting
    let options: [SortOrder]
    var filter: (binding: Binding<PartFilter>, items: [Item], kind: Item.Kind)?
    @State private var sizing = false
    private var nav: Navigator { .shared }

    var body: some View {
        let asList = nav.asList
        HStack(spacing: 8) {
            if let filter { MusicFilterButton(filter: filter.binding, items: filter.items, kind: filter.kind) }
            SortMenu(sorting: $order, options: options) { if !asList { Divider(); Button("Cover Size…", systemImage: "square.resize") { sizing = true }.menuActionDismissBehavior(.enabled) } }
                // The grid behind it changes while you slide.
                .popover(isPresented: $sizing, arrowEdge: .bottom) { CoverSizeSlider().frame(width: 260).padding(18).presentationCompactAdaptation(.popover) }
            Button { Haptics.tick(); withAnimation(Platform.reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.88)) { nav.asList.toggle() } } label: {
                Image(systemName: asList ? "square.grid.2x2" : "list.bullet").contentTransition(.symbolEffect(.replace.downUp))
            }
            .buttonStyle(QuietButton(round: true, small: true))
            .help(asList ? "Show as grid" : "Show as list")
            .accessibilityLabel(asList ? "Show as grid" : "Show as list")
        }
    }
}

/// Covers as a grid or a list, whichever you last chose.
struct Covers: View {
    let items: [Item]
    /// The same items by first letter, for long lists sorted by name.
    var letters: [LetterSection]?
    var subtitle: ((Item) -> String)?
    var collection: Item?
    @Namespace private var space
    @AppStorage("coverWidth") private var size = CoverSize.standard
    @State private var width: CGFloat = 900
    /// Which list it is, for moving things in it.
    @State private var list = UUID()

    var body: some View {
        // The covers fly between their places in the grid and in the list.
        ZStack(alignment: .top) {
            if Navigator.shared.asList {
                LazyVStack(spacing: 0) {
                    if let letters { ForEach(letters) { part in Section { rows(part.items) } header: { header(part) } } } else { rows(items) }
                }
                .padding(.horizontal, -rowInset)
                .transition(.opacity)
            } else {
                LazyVGrid(columns: size.columns, alignment: .leading, spacing: size.rowSpacing) {
                    if let letters { ForEach(letters) { part in Section { cards(part.items) } header: { header(part) } } } else { cards(items) }
                }
                .transition(.opacity)
            }
        }
        .measuresWidth { width = $0 }
    }

    private func rows(_ items: [Item]) -> some View { ForEach(items) { ItemRow(item: $0, width: width, space: space, collection: collection).modifier(Draggable(list: list, id: $0.id, key: $0.ratingKey)) } }
    private func cards(_ items: [Item]) -> some View { ForEach(items) { Card(item: $0, subtitle: subtitle?($0), collection: collection, space: space).modifier(Draggable(list: list, id: $0.id, key: $0.ratingKey, across: true, gap: size.spacing)) } }
    private func header(_ part: LetterSection) -> some View {
        Text(part.letter).font(.scaled(size: 15, weight: .bold)).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, Navigator.shared.asList ? 14 : 0).padding(.bottom, Navigator.shared.asList ? 4 : -8)
            .padding(.leading, Navigator.shared.asList ? rowInset : 0)
            .accessibilityAddTraits(.isHeader)
            .id("letter-" + part.letter)
    }
}

struct LetterSection: Identifiable {
    let letter: String
    var items: [Item]
    var id: String { letter }

    /// Nil when the order isn't alphabetical, or the list is short enough to see at a glance. On a wide page that's a longer one: a cover or two for each letter would leave it half empty.
    @MainActor static func parts(of items: [Item], by order: SortOrder) -> [LetterSection]? {
        guard order == .title || order == .artist, items.count > (AppInfo.isDemo ? 8 : 24) * (Platform.page.width > 700 ? 4 : 1) else { return nil }
        var parts: [LetterSection] = [], places: [String: Int] = [:]
        for item in items {
            let letter = SortOrder.letter(order == .artist ? item.artistName : item.sortKey).letter
            if let i = places[letter] { parts[i].items.append(item) } else { places[letter] = parts.count; parts.append(LetterSection(letter: letter, items: [item])) }
        }
        return parts.count > 2 ? parts : nil
    }
}

/// Letters along the edge. Sliding over them jumps through the list and ticks at every letter.
struct LetterIndex: View {
    /// A little below the top, where nothing fades out yet.
    static let stop = UnitPoint(x: 0.5, y: 0.045)
    #if os(macOS)
    /// Off the edge of the window, which the pointer grabs to resize it.
    private static let edge: CGFloat = 5, width: CGFloat = 24
    #else
    private static let edge: CGFloat = 0, width: CGFloat = 20
    #endif
    let letters: [String]
    let jump: (String) -> Void
    @State private var current: String?
    @State private var height: CGFloat = 1
    @State private var jumping: Task<Void, Never>?

    var body: some View {
        let step = min(16, height / CGFloat(max(letters.count, 1)))
        let total = step * CGFloat(letters.count)
        ZStack(alignment: .trailing) {
            Color.clear
            VStack(spacing: 0) {
                ForEach(letters, id: \.self) { letter in
                    Text(letter).font(.scaled(size: min(11, step * 0.78), weight: .semibold)).foregroundStyle(current == letter ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                        // Close to the edge, away from the covers. The whole width can be touched.
                        .frame(width: 13).padding(.trailing, Self.edge).frame(width: Self.width, height: step, alignment: .trailing)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let letter = letters[min(max(Int(value.location.y / step), 0), letters.count - 1)]
                    guard letter != current else { return }
                    current = letter
                    Haptics.tick()
                    // Laying out the list takes a moment. The finger and its ticks go first, letters you rush past are skipped.
                    guard jumping == nil else { return }
                    jumping = Task {
                        try? await Task.sleep(for: .milliseconds(40))
                        jumping = nil
                        if let last = current ?? Optional(letter) { jump(last) }
                    }
                }
                .onEnded { _ in withAnimation(.easeOut(duration: 0.25)) { current = nil } })
            .overlay(alignment: .topTrailing) {
                if let current, let i = letters.firstIndex(of: current) {
                    Text(current).font(.scaled(size: 26, weight: .bold)).frame(width: 54, height: 54).glassEffect(.regular, in: .circle)
                        .offset(x: -34, y: min(max(CGFloat(i) * step + step / 2 - 27, 0), max(total - 54, 0))).transition(.scale(scale: 0.6, anchor: .trailing).combined(with: .opacity)).allowsHitTesting(false)
                }
            }
        }
        .frame(width: Self.width)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = max($0, 1) }
        .accessibilityHidden(true)
    }
}

/// Rows reach the page margin on iPhone; on the Mac their highlight needs some room.
#if os(macOS)
let rowInset: CGFloat = 10
#else
let rowInset: CGFloat = 0
#endif

private struct FlyingCover: ViewModifier {
    let id: String
    let space: Namespace.ID?
    func body(content: Content) -> some View {
        if let space, !Platform.reduceMotion { content.matchedGeometryEffect(id: id, in: space) } else { content }
    }
}

extension Item {
    /// How much is in a playlist or a collection.
    var holds: String? {
        guard let count else { return nil }
        switch kind {
        case .playlist: return songs(count)
        case .collection: return subtype == "artist" ? artists(count) : albums(count)
        default: return nil
        }
    }
}

struct ItemRow: View {
    let item: Item
    var width: CGFloat = 900
    var space: Namespace.ID?
    var collection: Item?
    @State private var hovering = false
    @State private var spot = UUID()
    @Environment(\.sortedBy) private var sortedBy
    private var told: String? { (sortedBy == .year ? nil : sortedBy?.detail(item)) ?? (Extras.shared.plays && (item.plays ?? 0) > 0 ? playCount(item.plays ?? 0) : nil) }

    private func column(_ text: String?, _ share: CGFloat) -> some View {
        Text(text ?? "").lineLimit(1).foregroundStyle(.secondary).frame(width: width * share, alignment: .leading)
    }

    var body: some View {
        let isArtist = item.kind == .artist
        HStack(spacing: 14) {
            Artwork(path: item.thumb, pixels: 120, shape: isArtist ? .circle : .rounded(6), symbol: isArtist ? "music.microphone" : "music.note")
                .modifier(FlyingCover(id: item.id, space: space)).frame(width: 44, height: 44)
                .overlay {
                    ZStack {
                        if hovering, !CoverSource.isAway(spot) {
                            PlayBadge(badge: .row) { Player.shared.play(item) }.clipShape(.rect(cornerRadius: isArtist ? 22 : 6, style: .continuous)).transition(.opacity)
                        }
                    }
                    .animation(.easeOut(duration: 0.15), value: hovering)
                    .animation(.easeOut(duration: 0.2), value: CoverSource.isAway(spot))
                }
                .modifier(CoverSource(id: spot, hovering: hovering))
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).fontWeight(.medium)
                if width <= 620, told != nil || !item.artistName.isEmpty || item.holds != nil { FadingLine(fact: told, isColumn: true) { Text([item.holds, item.artistName.isEmpty ? nil : item.artistName, item.year.map(String.init)].compactMap { $0 }.joined(separator: " • ")) }.font(.scaled(size: rowFont - 1.5)).foregroundStyle(.secondary) }
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            if width > 620 {
                if item.kind == .album {
                    LinkText(item.artistName) { Navigator.shared.openArtist(of: item) }.foregroundStyle(.secondary).frame(width: width * 0.2, alignment: .leading)
                    Text(item.year.map(String.init) ?? "").foregroundStyle(.secondary).monospacedDigit().frame(width: 44, alignment: .leading)
                }
                if let holds = item.holds { column(holds, 0.14) }
                // Numbers end and words begin on one line.
                if let told, told.hasSuffix(" play") || told.hasSuffix(" plays") { ColumnFact(told).foregroundStyle(.secondary).frame(width: min(width * 0.14, 96), alignment: .trailing).frame(width: width * 0.14, alignment: .leading) } else { column(told ?? item.genre, 0.14) }
                if [.album, .artist].contains(item.kind), Rating.isOn { Stars(item: item, size: 10).opacity(hovering || LibraryStore.shared.stars(item) > 0 ? 1 : 0) }
            }
            // With columns, its place stays free in every row, or they wouldn't line up.
            if width <= 620 { RatingMark(item: item, size: 12) }
            if width > 620 { Color.clear.frame(width: 13, height: 13).overlay { DownloadMark(item: item, size: 13) } } else { DownloadMark(item: item, size: 13) }
            Image(systemName: "chevron.right").font(.scaled(size: 11, weight: .semibold)).foregroundStyle(.tertiary)
        }
        .font(.scaled(size: rowFont))
        .padding(.horizontal, rowInset)
        .frame(height: 58)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.primary.opacity(hovering ? 0.07 : 0)))
        .overlay(alignment: .bottom) { RowLine(hidden: hovering).padding(.leading, 58 + rowInset).padding(.trailing, rowInset) }
        .contentShape(Rectangle())
        .pageHover { hovering = $0 }
        .onTapGesture { Navigator.shared.open(item, from: spot, radius: isArtist ? 999 : 6, lies: true, badge: hovering ? .row : nil) }
        .itemMenu { if item.kind == .track { MixItem(song: item) }; ItemMenu(item: item, collection: collection) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { Navigator.shared.open(item) }
        .modifier(RowSwipes(item: item))
    }
}

/// A whole library section, sorted the way you like it.
struct GridPage: View {
    let title: String
    let items: [Item]?
    let kind: Item.Kind
    var emptyText = say("Nothing Here Yet")
    var emptyHint: String?
    @AppStorage private var order: Sorting
    @State private var sorted: [Item] = []
    @State private var letters: [LetterSection]?
    @State private var find = ""
    /// The page of playlists has your folders above them, and one folder's page can be changed.
    private let folders: Bool, folder: PlaylistFolders.Folder?
    /// Kept for the pages with a memory. The chips under the title show that it's on.
    @AppStorage private var kept: PartFilter
    @State private var own = PartFilter()
    private let remembers: Bool
    private var filter: PartFilter { remembers ? kept : own }
    private var filters: Bool { kind == .album || kind == .artist }

    init(title: String, items: [Item]?, kind: Item.Kind, emptyText: String = say("Nothing Here Yet"), emptyHint: String? = nil, sort: SortOrder? = nil, memory: String = "", folders: Bool = false, folder: PlaylistFolders.Folder? = nil) {
        self.folders = folders; self.folder = folder
        self.title = title; self.items = items; self.kind = kind; self.emptyText = emptyText; self.emptyHint = emptyHint
        // `memory` is what the order is kept under, the same in every language. Pages opened from a shelf start the way the shelf was sorted and share one memory.
        _order = AppStorage(wrappedValue: Sorting(sort ?? .title), sort == nil ? "sort.\(memory)" : "sort.shelf.\(sort!.rawValue)")
        remembers = sort == nil && !memory.isEmpty
        _kept = AppStorage(wrappedValue: PartFilter(), "filter.\(memory)")
    }

    var body: some View {
        let chosen = remembers ? $kept : $own
        // Searched for, they're all there, whichever folder they're in.
        let showsFolders = folders && find.isEmpty && !PlaylistFolders.shared.all.isEmpty
        Group {
            if items == nil { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
            else if items?.isEmpty == true, !showsFolders { empty }
            else {
                ScrollViewReader { scroll in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            HStack {
                                PageHeading(title)
                                Spacer()
                                if let folder { Menu { FolderItems(folder: folder) } label: { Image(systemName: "ellipsis") }.menuButton(small: true).accessibilityLabel("More") }
                                if kind == .playlist { NewPlaylistButton(folder: folder?.id) }
                                ArrangeControls(order: $order, options: SortOrder.options(for: kind), filter: filters ? (chosen, items ?? [], kind) : nil)
                            }
                            if filters { MusicFilterChips(filter: chosen, kind: kind, shown: sorted, smart: remembers ? filter : nil) }
                            if showsFolders { FolderShelf().transition(.opacity) }
                            if sorted.isEmpty, !find.isEmpty { NothingFound(text: find) } else if sorted.isEmpty, filters { PartFilterEmpty(filter: chosen) }
                            Covers(items: sorted, letters: letters).environment(\.sortedBy, order.order)
                                // The arrows and lines of the rows end well before the letters.
                                .padding(.trailing, letters != nil && Navigator.shared.asList ? 14 : 0)
                        }
                        .pagePadding()
                    }
                    .scrollIndicators(letters == nil ? .automatic : .hidden)
                    .overlay(alignment: .trailing) {
                        if let letters { LetterIndex(letters: letters.map(\.letter)) { scroll.scrollTo("letter-" + $0, anchor: LetterIndex.stop) }.padding(.vertical, 24) }
                    }
                }
            }
        }
        .onChange(of: items, initial: true) { arrange() }
        .onChange(of: folders ? PlaylistFolders.shared.all.flatMap(\.lists) : []) { withAnimation(.smooth(duration: 0.3)) { arrange() } }
        .onChange(of: order) { withAnimation(.smooth(duration: 0.3)) { arrange() } }
        .onChange(of: find) { arrange() }
        .onChange(of: filter) { withAnimation(.smooth(duration: 0.3)) { arrange() } }
        .onChange(of: Extras.shared.ratings) { arrange() }
        .onChange(of: filter.stamp) { arrange() }
        .modifier(FindInPage(text: $find, prompt: say("Find in \(title)")))
    }

    /// Nothing there, or nothing that could be loaded: that's not the same.
    @ViewBuilder private var empty: some View {
        let store = LibraryStore.shared
        if store.isOffline, [.artist, .album, .playlist].contains(kind) {
            ContentUnavailableView {
                Label("No Downloaded \(title)", systemImage: store.offlineMode ? "airplane" : "wifi.exclamationmark")
            } description: { Text("Without a connection, only downloaded music is shown.") } actions: {
                if store.offlineMode { Button("Go Online") { store.offlineMode = false } } else { Button("Try Again") { store.reload() } }
            }
        } else if let problem = store.problem {
            ContentUnavailableView { Label("Couldn’t Load This", systemImage: "wifi.exclamationmark") } description: { Text(problem) } actions: { Button("Try Again") { store.reload() } }
        } else {
            ContentUnavailableView {
                Label(emptyText, systemImage: kind == .artist ? "music.microphone" : kind == .playlist ? "music.note.list" : kind == .collection ? "rectangle.stack" : "music.note")
            } description: { if let emptyHint { Text(emptyHint) } } actions: { if kind == .playlist { NewPlaylistButton(isWide: true, folder: folder?.id).fontWeight(.semibold) } }
        }
    }

    private func arrange() {
        let all = folders && find.isEmpty ? PlaylistFolders.shared.loose(items ?? []) : items ?? []
        // Sorting thousands of names by hand takes a moment: coming back to a page finds it done.
        // Not by rating, which changes without the list changing.
        let filters = filters && filter.isOn(kind), keeps = order.order != .rating && !filters
        if keeps, let kept = Arranged.kept.first(where: { $0.order == order && $0.find == find && $0.items == all }) {
            sorted = kept.sorted; letters = kept.letters; return
        }
        sorted = order.sort((filters ? filter.among(all, kind) : all).found(by: find))
        letters = LetterSection.parts(of: sorted, by: order.order)
        if keeps { Arranged.keep((all, order, find, sorted, letters)) }
    }
}

/// The last few pages as they were sorted.
@MainActor private enum Arranged {
    typealias Page = (items: [Item], order: Sorting, find: String, sorted: [Item], letters: [LetterSection]?)
    static var kept: [Page] = []
    static func keep(_ page: Page) { kept.insert(page, at: 0); if kept.count > 6 { kept.removeLast() } }
}

extension EnvironmentValues {
    /// Whether a cover without facts leaves their line free, so those below and beside it stay level.
    @Entry var keepsFactLine = true
}

struct PageHeading: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        #if os(macOS)
        Text(text).font(.scaled(size: 30, weight: .bold)).lineLimit(2).accessibilityAddTraits(.isHeader)
        #else
        Color.clear.frame(width: 0, height: 0).navigationTitle(text).toolbarTitleDisplayMode(.large)
        #endif
    }
}

extension View {
    func pagePadding() -> some View {
        frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, pageMargin).padding(.top, pageTopRoom).pageEnd().holdsPlace()
    }
    /// Below the last thing on a page. While songs are chosen there's more, so the last ones can be scrolled out from under the bar.
    /// Here and not below the list itself, where it would push away what follows.
    func pageEnd() -> some View { modifier(PageEnd()) }
    #if os(iOS)
    /// The width of a phone doesn't change.
    func holdsPlace() -> some View { self }
    #endif
}

private struct PageEnd: ViewModifier {
    func body(content: Content) -> some View {
        let room: CGFloat = SongSelection.shared.showsBar ? 60 : 0
        content.animation(.smooth(duration: 0.3)) { $0.padding(.bottom, 28 + room) }
    }
}

/// A heading that leads to everything under it.
extension EnvironmentValues { /// What holding or right-clicking a shelf's heading offers.
    @Entry var shelfMenu: AnyView? }

struct SectionLink: View {
    @Environment(\.shelfMenu) private var menu
    let title: String
    let action: () -> Void
    @State private var hovering = false
    init(_ title: String, action: @escaping () -> Void) { self.title = title; self.action = action }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title).font(.scaled(size: 19, weight: .bold))
                Image(systemName: "chevron.right").font(.scaled(size: 13, weight: .bold)).foregroundStyle(.secondary).offset(x: hovering ? 3 : 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pageHover { inside in withAnimation(.smooth(duration: 0.2)) { hovering = inside } }
        .help("Show all")
        .contextMenu { menu }
    }
}

/// A grid for a few covers that stays calm while the page gets narrower or wider, as when the queue slides in. The system's fits
/// its columns anew at every step, so the covers grow, snap back and grow again. Here nothing changes as long as all of them
/// fit in one row, and when they have to move to another, they glide there.
private struct GlidingGrid<Content: View>: View {
    let size: CoverSize, count: Int
    @ViewBuilder let content: Content
    @State private var columns: Int?

    var body: some View {
        GlidingLayout(size: size, columns: columns.map(CGFloat.init)) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: Int.self) { [size, count] in min(size.perRow($0.size.width), max(count, 1)) } action: { new in
                if columns == nil || Platform.reduceMotion { columns = new } else { withAnimation(.smooth(duration: 0.4)) { columns = new } }
            }
    }
}

private struct GlidingLayout: Layout {
    let size: CoverSize
    /// How many beside each other. In between two numbers, every cover is on its way from one place to the other. Nil: as many as fit.
    var columns: CGFloat?
    var animatableData: CGFloat {
        get { columns ?? 0 }
        set { if columns != nil { columns = newValue } }
    }

    /// Every cover's place with exactly this many columns, and the height of it all.
    private func places(_ n: Int, _ width: CGFloat, _ views: Subviews) -> (frames: [CGRect], height: CGFloat) {
        let fill = (width - CGFloat(n - 1) * size.spacing) / CGFloat(n)
        // All in one row: they don't stretch to the margin, so they needn't change with it. As big as in the rows above and below.
        let side = max(min(fill, n >= views.count ? size.shelf : size.width * 1.5), 1)
        var frames: [CGRect] = [], y: CGFloat = 0
        for start in stride(from: 0, to: views.count, by: n) {
            let heights = (start..<min(start + n, views.count)).map { views[$0].sizeThatFits(ProposedViewSize(width: side, height: nil)).height }
            for (i, height) in heights.enumerated() { frames.append(CGRect(x: CGFloat(i) * (side + size.spacing), y: y, width: side, height: height)) }
            y += (heights.max() ?? 0) + size.rowSpacing
        }
        return (frames, max(y - size.rowSpacing, 0))
    }

    private func now(_ width: CGFloat, _ views: Subviews) -> (frames: [CGRect], height: CGFloat) {
        guard !views.isEmpty else { return ([], 0) }
        let most = views.count, wanted = columns ?? CGFloat(size.perRow(width))
        let low = min(max(Int(wanted.rounded(.down)), 1), most), part = wanted - CGFloat(low)
        let a = places(low, width, views)
        guard part > 0.001, low < most else { return a }
        let b = places(low + 1, width, views)
        func mix(_ x: CGFloat, _ y: CGFloat) -> CGFloat { x + (y - x) * part }
        return (zip(a.frames, b.frames).map { CGRect(x: mix($0.minX, $1.minX), y: mix($0.minY, $1.minY), width: mix($0.width, $1.width), height: mix($0.height, $1.height)) }, mix(a.height, b.height))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 600, height: 0)).width
        guard width.isFinite else { return CGSize(width: width, height: 0) }
        return CGSize(width: width, height: now(width, subviews).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, now(bounds.width, subviews).frames) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(width: frame.width, height: nil))
        }
    }
}

/// Some covers under a heading, on Home, artist pages and in search results.
struct Shelf: View {
    enum Display: String, Codable, CaseIterable, Identifiable {
        case row, grid, cards, list
        /// Only for songs: one big picture with them beside it.
        case feature
        var id: String { rawValue }
        var title: String { switch self { case .row: say("Row"); case .grid: say("Grid"); case .cards: say("Compact Cards"); case .list: say("List"); case .feature: say("Big Cover with Songs") } }
        var symbol: String { switch self { case .row: "square.split.2x1"; case .grid: "square.grid.2x2"; case .cards: "rectangle.grid.1x2"; case .list: "list.bullet"; case .feature: "square.leadinghalf.filled" } }
        /// How many are shown unless you choose.
        var usual: Int { switch self { case .row: 24; case .grid: 6; case .cards: 8; case .list: 6; case .feature: 6 } }
    }

    let title: String
    let items: [Item]
    /// For the page behind the heading, if that shows more.
    var all: [Item]?
    var sort = SortOrder.title
    var display = Display.row
    /// Where the songs are from, if it's one thing.
    var source: Item?
    /// Things of all kinds that you put there yourself.
    var isPins = false
    @AppStorage("coverWidth") private var size = CoverSize.standard
    @State private var width: CGFloat = 400
    var subtitle: (Item) -> String? = { _ in nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLink(title) {
                if isPins { Navigator.shared.playlistSheet = .pins }
                else if let source, display == .feature || source.kind == .album { Navigator.shared.open(source) }
                else if items.first?.kind == .track { Navigator.shared.open(.songs(title: title, items: all ?? items)) }
                else { Navigator.shared.open(.covers(title: title, items: all ?? items, sort: sort)) }
            }.padding(.horizontal, pageMargin)
            Group {
                switch display {
                case .row:
                    ScrollView(.horizontal, showsIndicators: false) {
                        // All there at once for a usual row: a lazy one works out what fits while the queue or lyrics panel slides open,
                        // drops covers on the way and doesn't bring them back when it closes. Only very long rows are lazy.
                        Group {
                            if items.count > 60 { LazyHStack(alignment: .top, spacing: 18) { cards } }
                            else { HStack(alignment: .top, spacing: 18) { cards } }
                        }
                        .padding(.horizontal, pageMargin)
                        #if os(macOS)
                        // For the shadows, which end where the row does. On iPhone nothing is cut off.
                        .padding(.bottom, 12)
                        #endif
                    }
                    .environment(\.keepsFactLine, anyFacts)
                    #if os(iOS)
                    .scrollClipDisabled()
                    #endif
                case .grid:
                    Group {
                        if items.count > 60 { LazyVGrid(columns: size.columns, alignment: .leading, spacing: size.rowSpacing) { ForEach(items) { Card(item: $0, subtitle: under($0)) } } }
                        else { GlidingGrid(size: size, count: items.count) { ForEach(items) { Card(item: $0, subtitle: under($0)) } } }
                    }
                        .environment(\.keepsFactLine, anyFacts)
                        .padding(.horizontal, pageMargin)
                case .cards:
                    #if os(macOS)
                    let columns = [GridItem(.adaptive(minimum: 230, maximum: 420), spacing: 10)]
                    #else
                    let columns = [GridItem(.adaptive(minimum: 160, maximum: 320), spacing: 8)]
                    #endif
                    LazyVGrid(columns: columns, spacing: columns[0].spacing) { ForEach(items) { CompactCard(item: $0, subtitle: isPins ? $0.kind.title : nil) } }.padding(.horizontal, pageMargin)
                case .feature:
                    FeatureShelf(title: title, songs: items, source: source, play: play).padding(.horizontal, pageMargin)
                case .list where items.first?.kind == .track:
                    TrackList(tracks: items, all: all, style: .mixed, title: title).padding(.horizontal, pageMargin)
                case .list:
                    LazyVStack(spacing: 0) { ForEach(items) { ItemRow(item: $0, width: width) } }
                        .measuresWidth { width = $0 }
                        .padding(.horizontal, -rowInset)
                        .padding(.horizontal, pageMargin)
                }
            }
            .transition(.opacity)
            .environment(\.playSong, { play($0, false) })
        }
    }

    private var cards: some View { ForEach(items) { Card(item: $0, subtitle: under($0)).frame(width: size.shelf) } }

    private func under(_ item: Item) -> String? { isPins ? item.kind.title : subtitle(item) }

    @Environment(\.sortedBy) private var sortedBy
    /// Room for the line with the year and plays only where a cover has something to say there.
    private var anyFacts: Bool { items.contains { facts($0, sortedBy: sortedBy)?.isEmpty == false } }

    private func play(_ song: Item?, _ shuffled: Bool) {
        // On its own, as from the sidebar.
        if isPins, let song { return Player.shared.press(song) }
        if let song, Player.shared.pressedAgain(song) { return }
        let list = all ?? items
        Player.shared.play(list, startingAt: song.flatMap { song in list.firstIndex { $0.ratingKey == song.ratingKey } }, shuffled: shuffled, context: source?.ratingKey, title: source?.title ?? title)
    }
}

/// A small cover with its name beside it, two next to each other on iPhone.
struct CompactCard: View {
    private static let radius: CGFloat = 9
    let item: Item
    var subtitle: String?
    @State private var hovering = false
    @State private var spot = UUID()
    @Environment(\.playSong) private var playSong
    private var fact: String? { facts(item, sortedBy: nil, year: false).flatMap { $0.isEmpty ? nil : $0 } }
    private var detail: String { subtitle ?? (item.kind == .playlist ? item.count.map(songs) ?? "" : item.kind == .artist ? item.genre ?? "" : item.artistName) }
    #if os(macOS)
    private let height: CGFloat = 60
    #else
    private let height: CGFloat = 56
    #endif

    var body: some View {
        let isArtist = item.kind == .artist
        Button { if item.kind == .track, let playSong { playSong(item) } else { Navigator.shared.open(item, from: spot, radius: isArtist ? 999 : Self.radius, trailing: isArtist ? nil : 0, lies: true) } } label: {
            HStack(spacing: 13) {
                Artwork(path: item.thumb, pixels: 160, shape: isArtist ? .circle : .rounded(0), symbol: isArtist ? "music.microphone" : "music.note")
                    .frame(width: isArtist ? height - 12 : height, height: isArtist ? height - 12 : height)
                    .modifier(CoverSource(id: spot, hovering: hovering)).padding(.leading, isArtist ? 6 : 0)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title).font(.scaled(size: 13, weight: .semibold)).lineLimit(detail.isEmpty ? 2 : 1)
                    if !detail.isEmpty || fact != nil { FadingLine(fact: fact) { Text(detail) }.font(.scaled(size: 11.5)).foregroundStyle(.secondary) }
                }
                .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                if hovering {
                    Button { if item.kind == .track, let playSong { playSong(item) } else { Player.shared.play(item) } } label: { Image(systemName: "play.fill").font(.scaled(size: 13)).frame(width: 30, height: 30).contentShape(Circle()) }
                        .buttonStyle(.plain).help("Play").accessibilityLabel("Play").transition(.opacity)
                }
            }
            .padding(.trailing, 10)
            .frame(height: height)
            .background(.primary.opacity(hovering ? 0.13 : 0.075))
            .clipShape(.rect(cornerRadius: Self.radius, style: .continuous))
            .contentShape(.rect(cornerRadius: Self.radius, style: .continuous))
        }
        .buttonStyle(TilePress())
        .pageHover { inside in withAnimation(.easeOut(duration: 0.15)) { hovering = inside } }
        .itemMenu { if item.kind == .track { MixItem(song: item) }; ItemMenu(item: item) }
        .help(item.artistName.isEmpty ? item.title : "\(item.title) • \(item.artistName)")
        .accessibilityLabel([item.title, item.artistName].filter { !$0.isEmpty }.joined(separator: ", "))
    }
}
