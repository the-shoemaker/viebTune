#if !STORE
import SwiftUI

/// Everything asked for, and where it stands: downloading, still looked for, or there.
struct RequestsPage: View {
    private var lidarr: Lidarr { .shared }
    private var store: LibraryStore { .shared }
    @State private var signsIn = false
    /// Which part is shown. Nil until chosen: the first one with something in it.
    @State private var chosen: Part?
    @State private var clearing = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                PageHeading(say("Requests")).padding(.horizontal, pageMargin)
                if !lidarr.isOn {
                    ContentUnavailableView {
                        Label("Connect Lidarr", systemImage: "tray.and.arrow.down")
                    } description: {
                        Text("With Lidarr you can ask for music that isn’t on your server yet, right from search, and follow it here.")
                    } actions: {
                        Button("Open Settings") {
                            #if os(macOS)
                            SettingsWindow.show("requests")
                            #else
                            AppSettings.nav.open("requests")
                            Navigator.shared.showsSettings = true
                            #endif
                        }.buttonStyle(PrimaryButton())
                    }
                    .frame(minHeight: 360)
                } else {
                    if lidarr.state == .needsSignIn {
                        HStack(spacing: 10) {
                            Image(systemName: "lock.shield").foregroundStyle(.orange)
                            Text("Cloudflare wants you to sign in to Lidarr again.").foregroundStyle(.secondary)
                            Button("Sign In…") { signsIn = true }.buttonStyle(SoftButton(small: true))
                        }
                        .font(.scaled(size: 13)).padding(.horizontal, pageMargin)
                    }
                    let arrived = lidarr.records.filter { $0.arrived != nil }
                    let busy = Set(lidarr.downloading.map(\.id) + lidarr.wanted.map(\.id))
                    let waiting = lidarr.records.filter { $0.arrived == nil && !busy.contains($0.lidarrID ?? -1) }
                    let counts: [Part: Int] = [.downloading: lidarr.downloading.count + waiting.count, .looking: lidarr.wanted.count, .arrived: arrived.count]
                    let part = chosen ?? Part.allCases.first { counts[$0, default: 0] > 0 } ?? .downloading
                    if counts.values.contains(where: { $0 > 0 }) {
                        SwitchTabs(options: Part.allCases.map { ($0, $0.title) }, selection: part) { new in withAnimation(.smooth(duration: 0.25)) { chosen = new } }
                            #if os(macOS)
                            .frame(width: 380)
                            #endif
                            .padding(.horizontal, pageMargin)
                        // One block: the page's own spacing is for between its parts, not between rows.
                        VStack(alignment: .leading, spacing: 4) {
                            switch part {
                            case .downloading:
                                if counts[.downloading, default: 0] == 0 { empty(say("Nothing is downloading.")) }
                                ForEach(lidarr.downloading) { EntryRow(entry: $0) }
                                ForEach(waiting) { RecordRow(record: $0) }
                            case .looking:
                                if lidarr.wanted.isEmpty { empty(say("Lidarr has found everything it was looking for.")) }
                                ForEach(lidarr.wanted.prefix(80)) { EntryRow(entry: $0, searchAgain: true) }
                            case .arrived:
                                if arrived.isEmpty { empty(say("Nothing has arrived yet.")) } else {
                                    HStack {
                                        Text(arrived.count == 1 ? "1 request arrived" : "\(arrived.count) requests arrived").font(.scaled(size: 13)).foregroundStyle(.secondary)
                                        Spacer()
                                        Button("Clear All", systemImage: "xmark.circle") { clearing = true }.buttonStyle(SoftButton(small: true))
                                            .confirmationDialog("Clear what has arrived?", isPresented: $clearing, titleVisibility: .visible) {
                                                Button("Clear All", role: .destructive) { withAnimation(.smooth(duration: 0.3)) { lidarr.forgetArrived() } }
                                            } message: { Text("They stay in your library, only this list forgets them.") }
                                    }
                                    .padding(.bottom, 4)
                                }
                                ForEach(arrived.prefix(100)) { RecordRow(record: $0) }
                            }
                        }
                        .padding(.horizontal, pageMargin)
                        .id(part)
                        .transition(.opacity)
                    }
                    if lidarr.downloading.isEmpty, lidarr.wanted.isEmpty, lidarr.records.isEmpty, lidarr.state != .needsSignIn {
                        ContentUnavailableView("Nothing Requested Yet", systemImage: "magnifyingglass", description: Text("Search for an album or artist. What isn’t in your library shows up under the results, with a Request button."))
                            .frame(minHeight: 300)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, pageTopRoom).padding(.bottom, 28)
            .animation(.smooth(duration: 0.3), value: lidarr.downloading.map(\.id) + lidarr.wanted.map(\.id))
        }
        .sheet(isPresented: $signsIn) { LidarrSignIn() }
        .task(id: lidarr.isConnected) {
            while !Task.isCancelled, lidarr.isOn {
                await lidarr.loadActivity()
                lidarr.checkArrivals(albums: store.albums ?? [], artists: store.artists ?? [])
                try? await Task.sleep(for: .seconds(lidarr.downloading.isEmpty ? 20 : 4))
            }
        }
    }

    private func empty(_ text: String) -> some View {
        Text(text).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 40)
    }

    enum Part: CaseIterable, Hashable {
        case downloading, looking, arrived
        var title: String { switch self { case .downloading: say("Downloading"); case .looking: say("Looking For"); case .arrived: say("In Library") } }
    }
}

/// One line: cover, names, and what's happening on the right.
private struct RequestLine<Trailing: View>: View {
    let covers: [URL]
    var isArtist = false
    let title: String
    let subtitle: String
    /// Where it stands, under the names, so a narrow screen keeps room for the button.
    var note: String? = nil
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            RemoteCover(urls: covers, isArtist: isArtist, corner: 6).frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.scaled(size: rowFont, weight: .medium)).lineLimit(1)
                Text(subtitle).font(.scaled(size: rowFont - 1)).foregroundStyle(.secondary).lineLimit(1)
                if let note { Text(note).font(.scaled(size: rowFont - 2)).foregroundStyle(.tertiary).monospacedDigit().lineLimit(1) }
            }
            Spacer(minLength: 12)
            trailing
        }
        .padding(.vertical, 5)
        .contentShape(Rectangle())
    }
}

private struct EntryRow: View {
    let entry: Lidarr.Entry
    var searchAgain = false
    @State private var asked = false

    var body: some View {
        let note = entry.share.map { $0 > 0.005 ? "\(entry.note) · \(Int($0 * 100)) %" : entry.note } ?? (asked ? say("Asked Lidarr to look again") : entry.note)
        RequestLine(covers: entry.covers, title: entry.title, subtitle: [entry.artist, entry.year].compactMap { $0 }.joined(separator: " · "), note: note) {
            if let share = entry.share {
                ProgressView(value: share).progressViewStyle(.linear).frame(width: compact ? 70 : 140).tint(.primary)
            } else if searchAgain {
                Button(asked ? "Looking" : "Search Again", systemImage: asked ? "checkmark" : "magnifyingglass") {
                    asked = true; Task { await Lidarr.shared.searchAgain(entry) }
                }
                .modifier(IconOnlyWhenCompact())
                .buttonStyle(SoftButton(small: !compact, round: compact)).disabled(asked)
            }
        }
    }
}

private struct RecordRow: View {
    let record: Lidarr.Record
    private var store: LibraryStore { .shared }

    var body: some View {
        let item = libraryItem
        Group {
            // Arrived, the whole row leads there.
            if let item { Button { Navigator.shared.open(item) } label: { line(opens: true) }.buttonStyle(.plain) } else { line(opens: false) }
        }
        .contextMenu { Button("Remove from This List", systemImage: "minus.circle") { Lidarr.shared.forget(record) } }
    }

    private func line(opens: Bool) -> some View {
        RequestLine(covers: record.covers, isArtist: record.kind == .artist, title: record.title, subtitle: subtitle,
                    note: record.arrived != nil ? nil : record.kind == .artist ? say("All albums requested") : say("Requested")) {
            if opens { Image(systemName: "chevron.right").font(.scaled(size: 13, weight: .semibold)).foregroundStyle(.tertiary) }
        }
    }

    private var subtitle: String {
        let when = (record.arrived ?? record.asked).formatted(.relative(presentation: .named))
        return [record.kind == .album ? record.artist : say("Artist"), record.arrived != nil ? say("arrived \(when)") : say("asked \(when)")].joined(separator: " · ")
    }

    private var libraryItem: Item? {
        guard record.arrived != nil else { return nil }
        let name = Lidarr.plain(record.title)
        if record.kind == .artist { return store.artists?.first { Lidarr.plain($0.title) == name } }
        let artist = Lidarr.plain(record.artist)
        return store.albums?.first { Lidarr.plain($0.title) == name && Lidarr.plain($0.artistName) == artist }
    }
}

/// A phone is narrow: buttons in a row show only their symbol there.
private var compact: Bool {
    #if os(iOS)
    true
    #else
    false
    #endif
}

private struct IconOnlyWhenCompact: ViewModifier {
    func body(content: Content) -> some View {
        if compact { content.labelStyle(.iconOnly) } else { content }
    }
}

// MARK: - The bell

/// What's new: your requests that arrived or are on their way, and what was added to your library.
struct ActivityBell: View {
    private var lidarr: Lidarr { .shared }
    private var store: LibraryStore { .shared }
    @State private var open = false
    /// Until when it had been looked at before this opening: what came after keeps its dot in the list while it's open.
    @State private var seenBefore = Date.distantFuture

    var body: some View {
        let count = lidarr.unseen(newAlbums: recent)
        // As in GlassFin: opening it counts as seeing it, so the dot on the bell goes at once.
        Button { Haptics.tap(); seenBefore = lidarr.seen; lidarr.seen = .now; open = true } label: {
            let bell = Image(systemName: count > 0 ? "bell.badge" : "bell")
                .symbolRenderingMode(count > 0 ? .palette : .monochrome)
                .foregroundStyle(count > 0 ? AnyShapeStyle(Color.red) : AnyShapeStyle(.primary), .primary)
                .contentTransition(.symbolEffect(.replace))
            #if os(macOS)
            // A real toolbar button: the system gives it its glass circle.
            bell
            #else
            // The glass around it is the gear's, so it has none of its own.
            // A little wider than the gear: the pill's round end needs the room.
            bell.frame(width: 50, height: 44).padding(.leading, -2).contentShape(Rectangle())
            #endif
        }
        .help(count > 0 ? "What’s new: \(count) new" : "What’s new")
        .accessibilityLabel(count > 0 ? "What’s new, \(count) new" : "What’s new")
        #if os(macOS)
        .popover(isPresented: $open, arrowEdge: .bottom) { ActivityList(recent: recent, seen: seenBefore, close: { open = false }).frame(width: 320).frame(maxHeight: 520) }
        #else
        .sheet(isPresented: $open) { NavigationStack { ActivityList(recent: recent, seen: seenBefore, close: { open = false }).navigationTitle("What’s New").navigationBarTitleDisplayMode(.inline).partSoftTop() }.presentationDetents([.medium, .large]) }
        #endif
        // For pictures of it: clicks made up by the dev tools don't reach the title bar.
        .task {
            guard AppInfo.isDemo, AppInfo.env["VIEBTUNE_SHOW"]?.contains("bellopen") == true else { return }
            try? await Task.sleep(for: .seconds(2.5)); seenBefore = .distantPast; open = true
        }
        .task(id: lidarr.isConnected) {
            guard lidarr.isOn else { return }
            await lidarr.loadActivity()
            lidarr.checkArrivals(albums: store.albums ?? [], artists: store.artists ?? [])
        }
        .onChange(of: store.albums?.count) { lidarr.checkArrivals(albums: store.albums ?? [], artists: store.artists ?? []) }
    }

    /// Added to the library in the last two weeks, newest first.
    private var recent: [Item] {
        let since = max(Date.now.addingTimeInterval(-14 * 86400), lidarr.cleared).timeIntervalSince1970
        return (store.albums ?? []).filter { Double($0.addedAt ?? 0) > since }.sorted { ($0.addedAt ?? 0) > ($1.addedAt ?? 0) }.prefix(12).map { $0 }
    }
}

private struct ActivityList: View {
    let recent: [Item]
    /// What came after this gets a dot.
    let seen: Date
    let close: () -> Void
    private var lidarr: Lidarr { .shared }

    var body: some View {
        content
        .task { await lidarr.loadActivity() }
        #if os(iOS)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { clear }
            ToolbarItem(placement: .topBarTrailing) { Button("Done", systemImage: "checkmark", action: close).tint(.primary) }
        }
        #endif
    }

    @ViewBuilder private var content: some View {
        #if os(iOS)
        // Within reach of the thumb, as in Customize Home. The list fades away behind it.
        list
            .scrollEdgeEffectStyle(.soft, for: .bottom)
            .safeAreaBar(edge: .bottom, spacing: 0) {
                if lidarr.isOn {
                    Button(action: all) { Label("All Requests", systemImage: "tray.and.arrow.down").frame(maxWidth: .infinity).padding(.vertical, 5) }
                        .buttonStyle(.glass).controlSize(.large).fontWeight(.semibold).padding(.horizontal, margin).padding(.top, 10)
                }
            }
        #else
        // The list scrolls above the way to all requests, never under it.
        VStack(spacing: 0) {
            list
            if lidarr.isOn {
                Divider()
                Button(action: all) {
                    Label("All Requests", systemImage: "tray.and.arrow.down").font(.scaled(size: 13))
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, margin).padding(.vertical, 10).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        #endif
    }

    private func all() { close(); Navigator.shared.openRequests() }

    #if os(iOS)
    private let margin: CGFloat = 20
    #else
    private let margin: CGFloat = 14
    #endif

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                #if os(macOS)
                HStack {
                    Text("What’s New").font(.scaled(size: 13, weight: .semibold))
                    Spacer()
                    clear
                }
                .padding(.bottom, -8)
                #endif
                if lidarr.isOn {
                    VStack(alignment: .leading, spacing: 2) {
                        header(say("Your Requests"))
                        // What arrived before you cleared is old news; what's still on its way stays.
                        let shown = Array(lidarr.records.filter { ($0.arrived ?? .distantFuture) > lidarr.cleared }.prefix(5))
                        if shown.isEmpty && lidarr.downloading.isEmpty && lidarr.wanted.isEmpty { Text("Nothing requested yet.").font(.callout).foregroundStyle(.secondary).padding(.vertical, 4) }
                        ForEach(lidarr.downloading.prefix(3)) { entry in
                            line(covers: entry.covers, title: entry.title, note: entry.share.map { say("Downloading · \(Int($0 * 100)) %") } ?? entry.note, fresh: false)
                        }
                        ForEach(shown.filter { r in !lidarr.downloading.contains { $0.id == r.lidarrID } }) { record in
                            line(covers: record.covers, isArtist: record.kind == .artist, title: record.title,
                                 note: record.arrived != nil ? say("Now in your library") : say("Requested"), fresh: (record.arrived ?? .distantPast) > seen)
                        }
                        ForEach(lidarr.wanted.filter { w in !shown.contains { $0.lidarrID == w.id } }.prefix(2)) { entry in
                            line(covers: entry.covers, title: entry.title, note: entry.note, fresh: false)
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    header(say("New in Your Library"))
                    if recent.isEmpty { Text(lidarr.cleared > .now.addingTimeInterval(-14 * 86400) ? "Nothing added since you cleared." : "Nothing added in the last two weeks.").font(.callout).foregroundStyle(.secondary).padding(.vertical, 4) }
                    ForEach(recent) { album in
                        Button { close(); Navigator.shared.open(album) } label: {
                            HStack(spacing: 10) {
                                Artwork(path: album.thumb, pixels: 96, shape: .rounded(5)).frame(width: 38, height: 38)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(album.title).font(.scaled(size: 13, weight: .medium)).lineLimit(1)
                                    Text(album.artistName).font(.scaled(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                if Double(album.addedAt ?? 0) > seen.timeIntervalSince1970 { Circle().fill(.red).frame(width: 7, height: 7) }
                            }
                            .padding(.vertical, 3).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, margin).padding(.vertical, 14)
        }
    }

    /// Empties it of what's been seen: whatever shows up afterwards is new.
    private var clear: some View {
        Button("Clear") { withAnimation(.smooth(duration: 0.3)) { lidarr.clearActivity() } }
            #if os(macOS)
            .buttonStyle(SoftButton(small: true))
            #endif
            .help("Hide what’s here now, so only new changes show up")
    }

    private func header(_ text: String) -> some View { Text(text).font(.scaled(size: 12, weight: .semibold)).foregroundStyle(.secondary).padding(.bottom, 4) }

    private func line(covers: [URL], isArtist: Bool = false, title: String, note: String, fresh: Bool) -> some View {
        HStack(spacing: 10) {
            RemoteCover(urls: covers, isArtist: isArtist, corner: 5).frame(width: 38, height: 38)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.scaled(size: 13, weight: .medium)).lineLimit(1)
                Text(note).font(.scaled(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if fresh { Circle().fill(.red).frame(width: 7, height: 7) }
        }
        .padding(.vertical, 3)
    }
}
#endif
