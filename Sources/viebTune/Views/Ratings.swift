import SwiftUI

/// Ratings in words and signs. Plex has stars, Jellyfin only favourites: those count as five.
enum Rating {
    static func text(_ stars: Double) -> String { stars.rounded() == stars ? "\(Int(stars))" : stars.formatted(.number.precision(.fractionLength(1))) }
    static func spoken(_ stars: Double) -> String { stars == 1 ? say("1 star") : say("\(text(stars)) stars") }
    /// What the page with all of them is called.
    @MainActor static var title: String { LibraryStore.shared.onlyHearts ? say("Favorites") : say("Rated") }
    @MainActor static var symbol: String { LibraryStore.shared.onlyHearts ? "heart" : "star" }
    @MainActor static var isOn: Bool { Extras.shared.ratings }
}

extension SortOrder {
    /// Without the rating if those are switched off.
    @MainActor static func allowed(_ orders: [SortOrder]) -> [SortOrder] { Rating.isOn ? orders : orders.filter { $0 != .rating } }
}

/// Only what you gave so many stars.
enum RatingFilter: String, CaseIterable, Identifiable {
    case all, rated, five, four, three, unrated
    var id: String { rawValue }
    func keeps(_ stars: Double) -> Bool {
        switch self {
        case .all: true
        case .rated: stars > 0
        case .five: stars >= 5
        case .four: stars >= 4
        case .three: stars >= 3
        case .unrated: stars == 0
        }
    }
    func title(hearts: Bool) -> String {
        switch self {
        case .all: say("All")
        case .rated: hearts ? say("Favorites") : say("Rated")
        case .five: say("5 Stars")
        case .four: say("4 Stars and More")
        case .three: say("3 Stars and More")
        case .unrated: hearts ? say("Not in Favorites") : say("Not Rated")
        }
    }
    @MainActor func among(_ items: [Item]) -> [Item] { self == .all || !Rating.isOn ? items : items.filter { keeps(LibraryStore.shared.stars($0)) } }
}

/// A star with a menu behind it that narrows a page down to what's rated. Filled while it does.
struct RatingFilterMenu: View {
    @Binding var filter: RatingFilter
    /// On the page that only has rated things anyway.
    var isRatedPage = false

    var body: some View {
        let hearts = LibraryStore.shared.onlyHearts
        if Rating.isOn, !(isRatedPage && hearts) {
            let on = filter != .all
            let options: [RatingFilter] = hearts ? [.all, .rated, .unrated] : isRatedPage ? [.all, .five, .four, .three] : RatingFilter.allCases
            Menu {
                Picker("Rating", selection: Binding(get: { filter }, set: { new in Haptics.tick(); withAnimation(.smooth(duration: 0.3)) { filter = new } })) {
                    ForEach(options) { Text($0.title(hearts: hearts)).tag($0) }
                }
                .pickerStyle(.inline).labelsHidden()
            } label: {
                Image(systemName: Rating.symbol + (on ? ".fill" : "")).contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(QuietButton(round: true, small: true)).menuIndicator(.hidden).fixedSize()
            .help(on ? "Shows only: \(filter.title(hearts: hearts))" : hearts ? "Show only favorites" : "Filter by rating")
            .accessibilityLabel(hearts ? "Favorites Filter" : "Rating Filter").accessibilityValue(filter.title(hearts: hearts))
        }
    }
}

/// "★ 4" or a heart, wherever there's no room for all five. Nothing if it isn't rated.
struct RatingMark: View {
    let item: Item
    var size: CGFloat = 11
    @Environment(\.sortedBy) private var sortedBy

    var body: some View {
        let stars = LibraryStore.shared.stars(item)
        // Sorted by it, the rating is told anyway.
        if Rating.isOn, stars > 0, sortedBy != .rating {
            HStack(spacing: 1.5) {
                if LibraryStore.shared.usesHearts(item) { Image(systemName: "heart.fill").font(.scaled(size: size * 0.86)) }
                else { Image(systemName: "star.fill").font(.scaled(size: size * 0.8)); Text(Rating.text(stars)).font(.scaled(size: size, weight: .medium)).monospacedDigit() }
            }
            .foregroundStyle(.secondary).fixedSize()
            .accessibilityElement().accessibilityLabel(LibraryStore.shared.usesHearts(item) ? say("Favorite") : Rating.spoken(stars))
            .transition(.opacity)
        }
    }
}

/// A filter that leaves nothing.
struct NoneRated: View {
    var body: some View { Text("Nothing here with that rating.").foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 40) }
}

/// Rating from a menu, for everything that can be rated.
struct RateMenu: View {
    let item: Item
    private var store: LibraryStore { .shared }

    var body: some View {
        if Rating.isOn, [.track, .album, .artist, .playlist].contains(item.kind) {
            let stars = store.stars(item)
            if store.usesHearts(item) {
                Button(stars > 0 ? "Remove from Favorites" : "Add to Favorites", systemImage: stars > 0 ? "heart.slash" : "heart") { Haptics.tick(); store.rate(item, stars: stars > 0 ? 0 : 5) }
            } else {
                Menu(stars > 0 ? "Rating: \(Rating.spoken(stars))" : "Rate", systemImage: stars > 0 ? "star.fill" : "star") {
                    Picker("Rate", selection: Binding(get: { stars }, set: { new in Haptics.tick(); store.rate(item, stars: new) })) {
                        ForEach([5.0, 4, 3, 2, 1], id: \.self) { n in Text(String(repeating: "★", count: Int(n))).accessibilityLabel(Rating.spoken(n)).tag(n) }
                        // Half ones come from other apps.
                        if stars > 0, stars.rounded() != stars { Text(Rating.spoken(stars)).tag(stars) }
                    }
                    .pickerStyle(.inline).labelsHidden()
                    if stars > 0 { Divider(); Button("Remove Rating", systemImage: "star.slash") { Haptics.tick(); store.rate(item, stars: 0) } }
                }
            }
        }
    }
}

/// Everything you've rated, or marked as a favourite, in one place.
struct RatedPage: View {
    private enum Part: String, CaseIterable { case songs, albums, artists, playlists
        var kind: Item.Kind { switch self { case .songs: .track; case .albums: .album; case .artists: .artist; case .playlists: .playlist } }
        var title: String { switch self { case .songs: say("Songs"); case .albums: say("Albums"); case .artists: say("Artists"); case .playlists: say("Playlists") } }
        /// One of them, in the middle of a sentence. German needs it in the dative, which fits every sentence it's used in.
        var one: String { switch self { case .songs: say("a song"); case .albums: say("an album"); case .artists: say("an artist"); case .playlists: say("a playlist") } }
    }
    @AppStorage("ratedPart") private var part = Part.songs
    @AppStorage("sort.ratedSongs") private var songOrder = Sorting(.rating)
    @AppStorage("sort.ratedCovers") private var coverOrder = Sorting(.rating)
    @State private var filter = RatingFilter.all
    @State private var find = ""
    private var store: LibraryStore { .shared }

    var body: some View {
        let hearts = store.onlyHearts
        // Playlists only where there are any: hardly anyone rates those.
        let parts = Part.allCases.filter { $0 != .playlists || part == .playlists || !store.rated(.playlist).isEmpty }
        let all = store.rated(part.kind), kept = filter.among(all), order = part == .songs ? songOrder : coverOrder
        let shown = order.sort(kept.found(by: find))
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                #if os(macOS)
                HStack {
                    PageHeading(Rating.title)
                    Spacer()
                    controls(shown)
                }
                tabs(parts).frame(maxWidth: 420)
                #else
                PageHeading(Rating.title)
                tabs(parts)
                if !all.isEmpty { HStack { Spacer(); controls(shown) } }
                #endif
                if all.isEmpty {
                    if part == .songs, store.ratedSongs == nil, !store.isOffline { ProgressView().frame(maxWidth: .infinity, minHeight: 300) } else { empty(hearts) }
                } else if shown.isEmpty {
                    if find.isEmpty { NoneRated() } else { NothingFound(text: find) }
                } else if part == .songs {
                    TrackList(tracks: shown, style: .mixed, title: Rating.title).environment(\.sortedBy, order.order)
                } else {
                    Covers(items: shown).environment(\.sortedBy, order.order).id(part)
                }
            }
            .pagePadding()
        }
        .modifier(FindInPage(text: $find, prompt: say("Find in \(Rating.title)")))
    }

    private func tabs(_ parts: [Part]) -> some View {
        SwitchTabs(options: parts.map { ($0, $0.title) }, selection: part) { new in withAnimation(.smooth(duration: 0.25)) { part = new } }
    }

    @ViewBuilder private func controls(_ shown: [Item]) -> some View {
        HStack(spacing: 8) {
            if part == .songs {
                if !shown.isEmpty {
                    Button("Play", systemImage: "play.fill") { Player.shared.play(shown, shuffled: false, title: Rating.title) }.buttonStyle(QuietButton(round: true, small: true)).labelStyle(.iconOnly).help("Play all of them")
                    Button("Shuffle", systemImage: "shuffle") { Player.shared.play(shown, shuffled: true, title: Rating.title) }.buttonStyle(QuietButton(round: true, small: true)).labelStyle(.iconOnly).help("Play in random order")
                }
                RatingFilterMenu(filter: $filter, isRatedPage: true)
                SortMenu(sorting: $songOrder, options: SortOrder.options(for: .track).filter { $0 != .own })
            } else {
                RatingFilterMenu(filter: $filter, isRatedPage: true)
                ArrangeControls(order: $coverOrder, options: part == .playlists ? [.title, .rating, .added] : SortOrder.options(for: part.kind))
            }
        }
    }

    private func empty(_ hearts: Bool) -> some View {
        ContentUnavailableView {
            Label(hearts ? "No Favorite \(part.title)" : "No Rated \(part.title)", systemImage: Rating.symbol)
        } description: {
            Text(store.isOffline && part == .songs ? (hearts ? say("None of your downloaded songs is a favorite.") : say("None of your downloaded songs is rated."))
                 : hearts ? say("Press the heart on \(part.one), or use its menu, and it’s listed here.") : say("Give \(part.one) stars, or use its menu, and it’s listed here."))
        }
        .frame(maxWidth: .infinity, minHeight: 320)
    }
}

/// One switch for everything about ratings.
struct RatingsSettings: View {
    var body: some View {
        let hearts = LibraryStore.shared.onlyHearts
        PartCard(nil, note: Extras.shared.ratings
                 ? (hearts ? say("Mark music with a heart, sort and filter by it, and find all of it under Favorites.") : say("Rate music with one to five stars, sort and filter by it, and find all of it under Rated."))
                 : (hearts ? say("Hearts are hidden everywhere. Your favorites stay on your server.") : say("Stars are hidden everywhere. Your ratings stay on your server."))) {
            Switch(hearts ? "Favorites" : "Ratings", isOn: Extras.binding(\.ratings)).spot("Ratings")
        }
    }
}
