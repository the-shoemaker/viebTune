import SwiftUI

/// Everyone on a song. Servers only know the album's artist and a line like "A feat. B & C".
struct Credit: Identifiable {
    let name: String
    /// Nil when the library has no page for them.
    let artist: Item?
    var id: String { name }

    @MainActor func open() {
        if let artist { return Navigator.shared.open(artist) }
        Navigator.shared.find(name)
    }

    /// In the order they're named, the album's artist last unless they're among them.
    @MainActor static func all(of item: Item) -> [Credit] {
        let owner = item.kind == .track ? item.grandparentTitle : item.parentTitle
        let ownerID = item.kind == .track ? item.grandparentRatingKey : item.parentRatingKey
        var names = LibraryStore.shared.artistsByName, found: [Credit] = []
        if let owner, let ownerID, names[MergedClient.normal(owner)] == nil {
            names[MergedClient.normal(owner)] = Item(kind: .artist, ratingKey: ownerID, key: "", title: owner, smart: false)
        }
        func add(_ line: String) {
            for credit in split(line, names) where !found.contains(where: { MergedClient.normal($0.name) == MergedClient.normal(credit.name) }) { found.append(credit) }
        }
        if item.kind == .track {
            if let line = item.originalTitle { add(line) }
            if found.isEmpty, let owner { add(owner) }
            if let guests = item.title.firstMatch(of: #/(?i)[(\[]\s*(?:feat\.?|ft\.?|featuring|with)\s+([^)\]]+)[)\]]/#) { add(String(guests.1)) }
        }
        if let owner, MergedClient.normal(owner) != "various artists" || found.isEmpty { add(owner) }
        return found
    }

    /// Names can contain what separates names ("Earth, Wind & Fire"), so the longest piece the library knows wins.
    private static func split(_ line: String, _ names: [String: Item]) -> [Credit] {
        let signs = line.ranges(of: #/(?i)\s*(?:[,;\/•]|\s(?:&|\+|x|×|and|vs\.?|with|feat\.?|ft\.?|featuring)\s)\s*/#)
        let starts = [line.startIndex] + signs.map(\.upperBound), ends = signs.map(\.lowerBound) + [line.endIndex]
        var found: [Credit] = [], i = 0
        while i < starts.count {
            var taken = i, artist: Item?
            for j in stride(from: ends.count - 1, through: i, by: -1) where starts[i] < ends[j] {
                if let hit = names[MergedClient.normal(String(line[starts[i]..<ends[j]]))] { taken = j; artist = hit; break }
            }
            if starts[i] < ends[taken] {
                let name = line[starts[i]..<ends[taken]].trimmingCharacters(in: .whitespaces)
                if !name.isEmpty { found.append(Credit(name: artist?.title ?? name, artist: artist)) }
            }
            i = taken + 1
        }
        return found
    }
}

/// "Go to Artist", with a choice if there are several.
struct GoToArtist: View {
    let item: Item
    var body: some View {
        let all = Credit.all(of: item)
        if all.count > 1 {
            Menu("Go to Artist", systemImage: "music.microphone") {
                ForEach(all) { credit in Button(credit.name, systemImage: credit.artist == nil ? "magnifyingglass" : "music.microphone") { credit.open() } }
            }
        } else { Button("Go to Artist", systemImage: "music.microphone") { if let one = all.first, one.artist != nil { one.open() } else { Navigator.shared.openArtist(of: item) } } }
    }
}

/// An artist's name that leads to their page. With several, pressing it asks which one.
struct ArtistLink: View {
    let item: Item
    private struct Choice: Identifiable { let id = UUID(), credits: [Credit] }
    @State private var choice: Choice?

    var body: some View {
        LinkText(item.artistName, action: press)
        .task(id: item.id) { // for screenshots: VIEBTUNE_SHOW="play next player credits" presses the names
            guard AppInfo.isDemo, item.kind == .track, AppInfo.env["VIEBTUNE_SHOW"]?.contains("credits") == true else { return }
            try? await Task.sleep(for: .seconds(4)); if !Task.isCancelled { press() }
            guard let last = choice?.credits.last, AppInfo.env["VIEBTUNE_SHOW"]?.contains("creditspick") == true else { return }
            try? await Task.sleep(for: .seconds(2)); print("PICK", last.name); pick(last)
        }
        .popover(item: $choice, arrowEdge: .bottom) { choice in
            // The names come with it: read from the view instead, the popover opened with the empty list from before.
            VStack(alignment: .leading, spacing: 0) {
                ForEach(choice.credits) { credit in
                    Button { pick(credit) } label: {
                        HStack(spacing: 12) {
                            if let artist = credit.artist { Artwork(path: artist.thumb, pixels: 120, shape: .circle).frame(width: 34, height: 34) }
                            else { Image(systemName: "magnifyingglass").foregroundStyle(.secondary).frame(width: 34, height: 34) }
                            Text(credit.name).font(.scaled(size: 15, weight: .medium)).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 14).padding(.vertical, 6).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 8).frame(minWidth: 210, maxWidth: 300).foregroundStyle(.primary).presentationCompactAdaptation(.popover)
        }
    }

    private func pick(_ credit: Credit) {
        choice = nil
        credit.open()
    }

    private func press() {
        let all = Credit.all(of: item)
        if all.count > 1 { choice = Choice(credits: all) }
        else if let one = all.first, one.artist != nil { one.open() }
        else { Navigator.shared.openArtist(of: item) }
    }
}

/// Artist, album and year of the song that plays. When names are long, the album gets shorter and finally goes, instead of everything being squeezed.
struct CreditLine: View {
    let track: Item
    var body: some View {
        ViewThatFits(in: .horizontal) {
            if !track.albumName.isEmpty { whole; shortened }
            ArtistLink(item: track)
        }
    }

    var whole: some View {
        HStack(spacing: 5) { ArtistLink(item: track); Text("•").opacity(0.55); LinkText(track.albumName) { Navigator.shared.open(track) }; YearLabel(track: track) }
    }
    var shortened: some View {
        HStack(spacing: 5) {
            ArtistLink(item: track).fixedSize()
            Text("•").opacity(0.55)
            LinkText(track.albumName) { Navigator.shared.open(track) }.frame(minWidth: 70, idealWidth: 70, maxWidth: .infinity, alignment: .leading)
        }
    }
}
