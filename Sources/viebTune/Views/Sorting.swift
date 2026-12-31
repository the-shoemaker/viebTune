import SwiftUI

/// An order and which way round. Choosing the one that's on already turns it around; a new one starts its usual way.
struct Sorting: RawRepresentable, Hashable {
    var order: SortOrder
    var reversed = false
    /// For random: which one of the many.
    var seed = 0

    init(_ order: SortOrder, reversed: Bool = false) { self.order = order == .oldest ? .year : order; self.reversed = order == .oldest ? !reversed : reversed }
    init?(rawValue: String) {
        let parts = rawValue.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard let order = parts.first.flatMap(SortOrder.init) else { return nil }
        self.init(order, reversed: parts.dropFirst().first == "-")
        seed = parts.count > 2 ? Int(parts[2]) ?? 0 : 0
    }
    var rawValue: String { "\(order.rawValue)|\(reversed ? "-" : "")|\(seed)" }

    mutating func press(_ new: SortOrder) {
        if new == .random { self = Sorting(.random); seed = .random(in: 1...1_000_000) }
        else if new == order { if order != .own { reversed.toggle() } }
        else { self = Sorting(new) }
    }

    @MainActor func sort(_ items: [Item]) -> [Item] {
        if order == .random { return SortOrder.shuffled(items, seed: seed) }
        let sorted = order.sort(items)
        return reversed ? sorted.reversed() : sorted
    }

    /// Which way round it is, in words.
    func direction(_ reversed: Bool) -> String {
        switch order {
        case .title, .artist, .album: reversed ? say("Z to A") : say("A to Z")
        case .year, .oldest, .added, .played: reversed ? say("Oldest First") : say("Newest First")
        case .plays: reversed ? say("Least First") : say("Most First")
        case .rating, .quality: reversed ? say("Lowest First") : say("Highest First")
        case .length: reversed ? say("Longest First") : say("Shortest First")
        case .random: say("New Every Time")
        case .own: ""
        }
    }
}

/// Every playlist and collection keeps the order you look at it in. One you haven't touched yet starts the way you last chose before each had its own.
@MainActor enum ListOrder {
    static func key(_ kind: Item.Kind, _ id: String) -> String { "sort.\(kind == .collection ? "collection" : "playlist").\(id)" }
    static func start(_ kind: Item.Kind) -> Sorting { UserDefaults.standard.string(forKey: kind == .collection ? "sort.collection" : "sort.playlist").flatMap(Sorting.init) ?? Sorting(kind == .collection ? .title : .own) }
    /// Somebody put it in an order by hand: that's the one to see.
    static func own(_ list: Item) { UserDefaults.standard.set(Sorting(.own).rawValue, forKey: key(list.kind, list.ratingKey)) }
}

extension SortOrder {
    /// Short, as the direction is told apart.
    var name: String {
        switch self {
        case .year, .oldest: say("Release Date")
        case .added: say("Date Added")
        case .played: say("Last Played")
        case .plays: say("Plays")
        default: title
        }
    }

    /// A new start of the app is a new order, too.
    private static let launch = Int.random(in: 0...1_000_000)
    static func shuffled(_ items: [Item], seed: Int = 0) -> [Item] {
        items.map { item -> (UInt64, Item) in
            // FNV, so the same seed always gives the same order.
            var h: UInt64 = 0xcbf29ce484222325 ^ UInt64(truncatingIfNeeded: (seed &+ launch) &* 0x9E3779B97F4A7C1)
            for byte in item.id.utf8 { h = (h ^ UInt64(byte)) &* 0x100000001b3 }
            h ^= h >> 33; h = h &* 0xff51afd7ed558ccd; h ^= h >> 33
            return (h, item)
        }.sorted { $0.0 < $1.0 }.map(\.1)
    }

    /// What's worth telling about an entry when it's sorted by this.
    @MainActor func detail(_ item: Item) -> String? {
        switch self {
        case .plays: playCount(item.plays ?? 0)
        case .played: item.lastViewedAt.map { Date(timeIntervalSince1970: TimeInterval($0)).formatted(.relative(presentation: .named)) } ?? say("Never played")
        case .added: item.addedAt.map { PartDate.day(Date(timeIntervalSince1970: TimeInterval($0))) }
        case .year, .oldest: item.year.map(String.init)
        case .quality: AlbumQuality.label(item)
        case .rating where Rating.isOn:
            { let stars = LibraryStore.shared.stars(item); return LibraryStore.shared.usesHearts(item) ? (stars > 0 ? say("Favorite") : "") : stars > 0 ? "★ \(Rating.text(stars))" : say("Not rated") }()
        default: nil
        }
    }
}

func playCount(_ n: Int) -> String { n == 1 ? say("1 play") : say("\(n.formatted()) plays") }

/// What stands under the artist: what it's sorted by or how often it was played, after the year. Nil if there's never anything like that here,
/// empty if only this one has nothing to tell, so neighbours stay on one line.
@MainActor func facts(_ item: Item, sortedBy: SortOrder?, year: Bool = true) -> String? {
    let counts = Extras.shared.plays && [.album, .artist, .track].contains(item.kind)
    let sorted = sortedBy?.detail(item)
    let years = year && item.kind == .album && Extras.shared.year && sortedBy != .year && sortedBy != .oldest
    guard counts || years || sorted != nil else { return nil }
    let plays = counts && (item.plays ?? 0) > 0 ? playCount(item.plays ?? 0) : nil
    return [years ? item.year.map(String.init) : nil, sorted ?? plays].compactMap { $0 }.joined(separator: " • ")
}

/// A fact in a column at the right of a list. How often something was played lines up between the number and the word:
/// "plays" begins at the same place in every row, whether it's "1 play" or "12 plays". In German it's "1 Wiedergabe" and "12 Wiedergaben".
struct ColumnFact: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        let parts = text.split(separator: " "), words = [playCount(1), playCount(2)].compactMap { $0.split(separator: " ").last }
        HStack(spacing: 0) {
            if parts.count == 2, words.contains(parts[1]) {
                Text(parts[0] + " ")
                Text(words[1]).hidden().overlay(alignment: .leading) { Text(parts[1]).fixedSize() }
            } else { Text(text) }
        }
        .monospacedDigit().lineLimit(1).accessibilityElement().accessibilityLabel(text)
    }
}

/// A line with a fact at its right end. Text that's too long dissolves before it instead of pushing it away.
struct FadingLine<Content: View>: View {
    let fact: String?
    /// Below each other in a list.
    var isColumn = false
    @ViewBuilder let content: Content

    var body: some View {
        let shows = fact?.isEmpty == false
        HStack(spacing: 4) {
            content.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).opacity(shows ? 0 : 1)
                .overlay(alignment: .leading) { if shows { content.fixedSize().transition(.identity) } }
                .clipped()
                .mask { HStack(spacing: 0) { Rectangle(); PartFade.edge(.trailing, strength: shows ? 1 : 0).frame(width: 34) } }
            if let fact, shows { Group { if isColumn { ColumnFact(fact) } else { Text(fact).monospacedDigit().lineLimit(1) } }.fixedSize().transition(.move(edge: .trailing).combined(with: .opacity)) }
        }
    }
}

extension EnvironmentValues {
    /// What the covers or songs here are sorted by, so they can show it.
    @Entry var sortedBy: SortOrder?
}

/// How good albums sound: the average of their songs. Known once the search has read all songs.
@MainActor enum AlbumQuality {
    /// `rate` in kbps, `format` that of the first song.
    struct Sound: Sendable { var rate = 0, format = "", isLossless = false, seconds = 0.0 }
    private static var known: [String: Sound] = [:]
    private static var count = -1

    static func rate(_ item: Item) -> Int { item.kind == .track ? item.part?.bitrate ?? 0 : find(item.ratingKey, in: all)?.rate ?? 0 }
    static func label(_ item: Item) -> String? {
        let (rate, format) = item.kind == .track ? (item.part?.bitrate ?? 0, item.formatLabel) : find(item.ratingKey, in: all).map { ($0.rate, $0.format) } ?? (0, "")
        return rate > 0 ? "\(format) \(rate.formatted(.number.grouping(.never))) kbps" : nil
    }
    /// An album on two servers has an id made of both, its songs only know their own.
    nonisolated static func find(_ id: String, in all: [String: Sound]) -> Sound? { all[id] ?? id.split(separator: "+").lazy.compactMap { all[String($0)] }.first }
    static var all: [String: Sound] {
        guard let songs = SongIndex.shared.songs else { return [:] }
        if songs.count != count {
            count = songs.count
            known = Dictionary(grouping: songs.filter { $0.parentRatingKey != nil && ($0.part?.bitrate ?? 0) > 0 }, by: { $0.parentRatingKey! }).mapValues { tracks in
                Sound(rate: tracks.reduce(0) { $0 + ($1.part?.bitrate ?? 0) } / tracks.count, format: tracks[0].formatLabel,
                      isLossless: tracks.allSatisfy { SongFacts.File.isLossless($0.part?.codec ?? $0.part?.container ?? "") }, seconds: tracks.reduce(0) { $0 + $1.seconds })
            }
        }
        return known
    }
}

/// "Sort" as a button with a menu. Pressing the chosen order again turns it around.
struct SortMenu<More: View>: View {
    @Binding var sorting: Sorting
    let options: [SortOrder]
    @ViewBuilder var more: More

    var body: some View {
        Menu {
            ForEach(SortOrder.allowed(options)) { order in
                let on = sorting.order == order
                Toggle(isOn: Binding(get: { on }, set: { _ in Haptics.tick(); withAnimation(.smooth(duration: 0.3)) { sorting.press(order) } })) {
                    Text(order.name)
                    if on, order != .own { Text(sorting.direction(sorting.reversed)) }
                }
            }
            more
        } label: {
            Label { Text(sorting.order.name) } icon: { Image(systemName: sorting.order == .random ? "shuffle" : sorting.order == .own ? "list.number" : sorting.reversed ? "arrow.up" : "arrow.down") }
        }
        #if os(iOS)
        // Stays open, so it can be turned around right away.
        .menuActionDismissBehavior(.disabled)
        #endif
        .buttonStyle(QuietButton(small: true)).menuIndicator(.hidden).fixedSize()
        .help("Sort. Choose the same again to turn it around.")
    }
}
extension SortMenu where More == EmptyView {
    init(sorting: Binding<Sorting>, options: [SortOrder]) { self.init(sorting: sorting, options: options) { EmptyView() } }
}
