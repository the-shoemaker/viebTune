import SwiftUI

/// What lists of music can be filtered by. The button, the panel, the chips and the rules come from `PartFilter`; this only says what's worth
/// asking of an album, an artist or a song. What a list has nothing to say to doesn't show up in it.
/// The ids are written into saved filters: never change one.
@MainActor enum MusicFilter {
    /// The same ones in every list.
    static let saved = PartSavedFilters { "savedFilters" }

    static func kit(_ kind: Item.Kind, isRatedPage: Bool = false) -> PartFilterKit<Item> {
        PartFilterKit(groups: groups(kind, isRatedPage), fields: fields(kind), saved: saved, hint: say("For everything else: names, years, lengths, plays, dates and more."), felt: { Haptics.tick() })
    }

    private static func groups(_ kind: Item.Kind, _ isRatedPage: Bool) -> [PartFilterGroup<Item>] {
        let hearts = LibraryStore.shared.onlyHearts
        var all: [PartFilterGroup<Item>] = [
            .init("status", say("Played"), .segments, order: .these(["unplayed", "played"]), name: { $0 == "played" ? say("Played") : say("Not Played") }) { [($0.plays ?? 0) > 0 ? "played" : "unplayed"] },
        ]
        // Everything on the page of favourites has a heart.
        if Rating.isOn, !(isRatedPage && hearts) {
            all.append(.init("stars", hearts ? say("Favorites") : say("Your Rating"), .one, order: .these(["rated", "5", "4", "3", "unrated"]), name: { stars($0, hearts) }, gather: { _ in
                let stars = starsNow()
                return { item in
                    let n = stars(item)
                    return n == 0 ? ["unrated"] : (isRatedPage ? [] : ["rated"]) + (hearts ? [] : ["5", "4", "3"].filter { n >= Double($0)! })
                }
            }))
        }
        all.append(.init("genre", say("Genre"), order: .name, shown: 10, gather: genres))
        if kind != .artist {
            all += [
                .init("decade", say("Decade"), order: .by { $0 > $1 }, shown: 8, name: { say("\($0)s") }) { [$0.year.map { String($0 / 10 * 10) }].compactMap { $0 } },
                .init("quality", say("Quality"), order: .these(["lossless", "lossy"]), name: { $0 == "lossless" ? say("Lossless") : say("Compressed") }, gather: { _ in
                    let sound = soundNow()
                    return { sound($0).map { [$0.isLossless ? "lossless" : "lossy"] } ?? [] }
                }),
            ]
        }
        all.append(.init("downloaded", say("Downloaded"), .one, beside: kind == .artist ? nil : "quality", name: { _ in say("Downloaded") }, gather: { items in
            let here = Set(items.filter { Downloads.shared.state(of: $0) == .done }.map(\.id))
            return { here.contains($0.id) ? ["downloaded"] : [] }
        }))
        return all
    }

    private static func fields(_ kind: Item.Kind) -> [PartFilterField<Item>] {
        let music = say("Music"), you = say("You"), file = say("File"), minutes = say("min."), isSong = kind == .track
        var all: [PartFilterField<Item>] = kind == .artist ? [.text("title", say("Name"), section: music) { [$0.title] }] : [
            .text("title", say("Title"), section: music, hint: say("Word in the title"), suggests: false) { [$0.title] },
            .text("artist", say("Artist"), section: music) { Array(Set([$0.artistName, $0.kind == .track ? $0.grandparentTitle ?? "" : ""])).filter { !$0.isEmpty } },
        ]
        if isSong { all.append(.text("album", say("Album"), section: music) { [$0.albumName].filter { !$0.isEmpty } }) }
        all.append(.choice("genre", say("Genre"), section: music, gather: genres))
        if kind == .artist {
            all.append(.number("albums", say("Albums"), section: music, usual: 3, gather: { _ in let counts = albumCounts(); return { counts($0) } }))
        } else {
            all.append(.number("year", say("Year"), section: music, usual: 2000, range: 0...3000) { $0.year.map(Double.init) })
            all.append(isSong ? .number("length", say("Length"), section: music, unit: minutes, usual: 4, step: 0.5, starts: .atMost) { $0.seconds > 0 ? $0.seconds / 60 : nil }
                : .number("length", say("Length"), section: music, unit: minutes, usual: 45, step: 5, starts: .atMost, gather: { _ in let sound = soundNow(); return { sound($0).flatMap { $0.seconds > 0 ? $0.seconds / 60 : nil } } }))
        }
        if kind == .album { all.append(.number("songs", say("Songs"), section: music, usual: 10) { $0.count.map(Double.init) }) }
        all += [
            .number("plays", say("Plays"), section: you, usual: 1) { Double($0.plays ?? 0) },
            .date("played", say("Last Played"), section: you, isNeverOld: true) { $0.lastViewedAt.map { Date(timeIntervalSince1970: Double($0)) } },
            .date("added", say("Date Added"), section: you) { $0.addedAt.map { Date(timeIntervalSince1970: Double($0)) } },
        ]
        if Rating.isOn, !LibraryStore.shared.onlyHearts {
            all.append(.number("rating", say("Your Rating"), section: you, unit: "★", usual: 4, step: 0.5, range: 0.5...5, gather: { _ in let stars = starsNow(); return { stars($0) > 0 ? stars($0) : nil } }))
        }
        if kind != .artist {
            all += [
                .choice("format", say("Format"), section: file, order: .common, gather: { _ in let sound = soundNow(); return { sound($0).map { $0.format.isEmpty ? [] : [$0.format] } ?? [] } }),
                .number("bitrate", say("Bitrate"), section: file, unit: "kbps", usual: 320, step: 10, gather: { _ in let sound = soundNow(); return { sound($0).flatMap { $0.rate > 0 ? Double($0.rate) : nil } } }),
            ]
        }
        all.append(.choice("server", say("Server"), section: file, gather: { _ in
            let homes = Dictionary((LibraryStore.shared.client?.homes ?? []).map { ($0.id, $0.title) }, uniquingKeysWith: { a, _ in a })
            return { item in homes.count < 2 ? [] : Array(Set(ids(item.ratingKey).compactMap { $0.split(separator: "~").first.flatMap { homes[String($0)] } })) }
        }))
        return all
    }

    // MARK: What isn't in the items themselves

    /// An album on two servers has an id made of both.
    nonisolated private static func ids(_ id: String) -> [String] { id.split(separator: "+").map(String.init) }

    static func starsNow() -> @Sendable (Item) -> Double {
        let store = LibraryStore.shared, given = store.ratings, songs = store.songRatings
        return { given[$0.ratingKey] ?? ($0.kind == .track ? songs[$0.ratingKey] : nil) ?? $0.stars }
    }
    private static func soundNow() -> @Sendable (Item) -> AlbumQuality.Sound? {
        let albums = AlbumQuality.all
        return { item in
            guard item.kind == .track else { return AlbumQuality.find(item.ratingKey, in: albums) }
            guard item.part != nil else { return nil }
            return .init(rate: item.part?.bitrate ?? 0, format: item.formatLabel, isLossless: SongFacts.File.isLossless(item.part?.codec ?? item.part?.container ?? ""), seconds: item.seconds)
        }
    }
    /// Songs mostly don't say theirs: then it's their album's.
    private static func genres(_ items: [Item]) -> @Sendable (Item) -> [String] {
        var albums: [String: [String]] = [:]
        if items.contains(where: { $0.kind == .track && $0.allGenres.isEmpty }) {
            for album in LibraryStore.shared.albums ?? [] where !album.allGenres.isEmpty { for id in ids(album.ratingKey) { albums[id] = album.allGenres } }
        }
        return { [albums] item in item.allGenres.isEmpty && item.kind == .track ? item.parentRatingKey.flatMap { ids($0).lazy.compactMap { albums[$0] }.first } ?? [] : item.allGenres }
    }
    private static func albumCounts() -> @Sendable (Item) -> Double? {
        var counts: [String: Int] = [:]
        for album in LibraryStore.shared.albums ?? [] { if let artist = album.parentRatingKey { for id in ids(artist) { counts[id, default: 0] += 1 } } }
        return { [counts] in ids($0.ratingKey).compactMap { counts[$0] }.reduce(nil) { ($0 ?? 0) + Double($1) } }
    }

    nonisolated private static func stars(_ part: String, _ hearts: Bool) -> String {
        switch part {
        case "rated": hearts ? say("Favorites") : say("Rated")
        case "unrated": hearts ? say("Not in Favorites") : say("Not Rated")
        case "5": say("5 Stars")
        default: say("\(part) Stars and More")
        }
    }
}

extension PartFilter {
    /// What a search looks for, as rules: in the title, the artist or the album.
    static func search(_ text: String) -> PartFilter {
        var new = PartFilter()
        new.anyRule = true
        new.rules = ["title", "artist", "album"].map { PartFilterRule($0, .contains, text: text.trimmingCharacters(in: .whitespaces)) }
        return new
    }
    @MainActor func isOn(_ kind: Item.Kind) -> Bool { MusicFilter.kit(kind).isOn(self) }
    @MainActor func among(_ items: [Item], _ kind: Item.Kind) -> [Item] { MusicFilter.kit(kind).apply(self, items) }
    /// Changes when something the filter asks for, but the items don't know, has changed.
    @MainActor var stamp: Int {
        guard self != PartFilter() else { return 0 }
        return SongIndex.shared.revision &* 100_003 &+ (self["downloaded"].isEmpty ? 0 : Downloads.shared.songs.values.count { $0.size != nil })
    }
}

extension MusicFilter {
    /// What a smart playlist can be told. `onServer`: one a Plex server already fills, which doesn't know all of it.
    static func smartKit(onServer: Bool) -> PartFilterKit<Item> {
        var kit = kit(.track)
        kit.fields.removeAll { $0.id == "server" || (onServer && $0.id == "bitrate") }
        if onServer { kit.groups.removeAll { $0.id == "downloaded" } }
        kit.hint = say("For example: Artist contains Queen, or Date Added in the last month.")
        return kit
    }

    /// What a filter for albums or artists means for their songs. Nil if a smart playlist can't be told: how often an album was played says nothing about each of its songs.
    static func songRules(_ filter: PartFilter, from kind: Item.Kind) -> SmartRules? {
        var new = PartFilter()
        new.anyRule = filter.anyRule
        for (group, values) in filter.picks where !values.isEmpty {
            guard kind == .track || ["genre", "decade", "quality", "downloaded"].contains(group) else { return nil }
            new[group] = values
        }
        for rule in filter.rules where rule.isReady {
            if rule.field == "server" { return nil }
            if kind == .track { new.rules.append(rule) }
            else if rule.field == "title" { new.rules.append(PartFilterRule(kind == .artist ? "artist" : "album", rule.test, text: rule.text)) }
            else if ["artist", "genre", "year", "format"].contains(rule.field) { new.rules.append(rule) } else { return nil }
        }
        return smartKit(onServer: false).isOn(new) ? SmartRules(filter: new) : nil
    }
    /// The songs of these albums or artists, in the same order.
    static func songs(of items: [Item], _ kind: Item.Kind) -> [Item] {
        guard kind != .track else { return items }
        let all = Dictionary(grouping: SongIndex.shared.songs ?? []) { (kind == .artist ? $0.grandparentRatingKey : $0.parentRatingKey) ?? "" }
        // One that's on two servers comes from the first that has it.
        return items.flatMap { item in (kind == .artist ? ids(item.ratingKey).compactMap { all[$0] }.first : ids(item.ratingKey).lazy.compactMap { all[$0] }.first)?.sorted(by: Item.albumOrder) ?? [] }
    }
    static func genresNow(_ songs: [Item]) -> @Sendable (Item) -> [String] { genres(songs) }
    /// A name for a playlist made out of it.
    static func name(_ filter: PartFilter, _ kit: PartFilterKit<Item>) -> String { String(kit.chips(filter).prefix(3).map(\.title).joined(separator: ", ").prefix(60)) }
}

/// Beside the sorting, as round as the switch between grid and list.
struct MusicFilterButton: View {
    @Binding var filter: PartFilter
    let items: [Item]
    let kind: Item.Kind
    /// On the page that only has rated things anyway.
    var isRatedPage = false
    var body: some View {
        PartFilterButton(filter: $filter, items: items, kit: MusicFilter.kit(kind, isRatedPage: isRatedPage), isCompact: true).buttonStyle(QuietButton(round: true, small: true))
    }
}

/// What's on, under the title. No room taken while nothing is.
struct MusicFilterChips: View {
    @Binding var filter: PartFilter
    let kind: Item.Kind
    /// What it has left over, in the order you see. With it, a playlist can be made out of that.
    var shown: [Item]?
    /// Lists that are a whole library, or a part of it that can be put in words: a smart playlist can have the same rules.
    var smart: PartFilter?
    var isRatedPage = false
    var body: some View {
        let kit = MusicFilter.kit(kind, isRatedPage: isRatedPage)
        if kit.isOn(filter) {
            HStack(alignment: .top, spacing: 10) {
                PartFilterChips(filter: $filter, kit: kit).frame(maxWidth: .infinity, alignment: .leading)
                if let shown, !shown.isEmpty { SaveAsPlaylistMenu(name: MusicFilter.name(filter, kit), rules: smart.flatMap { MusicFilter.songRules($0, from: kind) }) { MusicFilter.songs(of: shown, kind) } }
            }
        }
    }
}
