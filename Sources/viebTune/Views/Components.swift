import SwiftUI

extension Double {
    /// 3:07, 1:02:45
    var clock: String {
        guard isFinite, self >= 0 else { return "0:00" }
        let s = Int(self)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
    /// 52 min, 1 hr 12 min
    var spoken: String {
        let minutes = Int((self / 60).rounded())
        if minutes < 1 { return "\(Int(self)) sec" }
        return minutes < 60 ? "\(minutes) min" : "\(minutes / 60) hr" + (minutes % 60 > 0 ? " \(minutes % 60) min" : "")
    }
}

#if os(macOS)
let rowFont: CGFloat = 13
#else
let rowFont: CGFloat = 15
#endif

/// A toggle you can tell is on. The neutral accent colour would make it grey, as if it were switched off for good.
struct Switch: View {
    let title: String
    @Binding var isOn: Bool
    @AppStorage("accent") private var accent = Accent.neutral
    init(_ title: String, isOn: Binding<Bool>) { self.title = title; _isOn = isOn }

    var body: some View {
        #if os(macOS)
        Toggle(title, isOn: $isOn).toggleStyle(Look(on: accent == .neutral ? .green : accent.color))
        #else
        Toggle(title, isOn: $isOn).tint(accent == .neutral ? .green : accent.color)
        #endif
    }

    #if os(macOS)
    /// The system greys out switches in windows that aren't in front, and then on and off look nearly the same. This one stays clear.
    private struct Look: ToggleStyle {
        let on: Color
        @Environment(\.controlSize) private var size
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.labelsVisibility) private var labels
        func makeBody(configuration: Configuration) -> some View {
            let scale: CGFloat = size == .mini ? 0.72 : size == .small ? 0.86 : 1
            HStack(spacing: 8) {
                if labels != .hidden {
                    configuration.label
                    Spacer(minLength: 0)
                }
                ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                    Capsule().fill(configuration.isOn ? AnyShapeStyle(on) : AnyShapeStyle(.primary.opacity(0.16)))
                    Capsule().fill(.white).frame(width: 22 * scale, height: 16 * scale).padding(2 * scale)
                        .shadow(color: .black.opacity(0.25), radius: 1.5, y: 0.5)
                }
                .frame(width: 40 * scale, height: 20 * scale)
                .opacity(isEnabled ? 1 : 0.45)
                .contentShape(Capsule())
                .onTapGesture { withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) { configuration.isOn.toggle() } }
            }
        }
    }
    #endif
}

/// Text that leads somewhere: underlined under the pointer.
struct LinkText: View {
    let text: String
    let action: () -> Void
    @State private var hovering = false

    init(_ text: String, action: @escaping () -> Void) { self.text = text; self.action = action }

    var body: some View {
        Text(text)
            .underline(hovering)
            .lineLimit(1)
            .contentShape(Rectangle())
            .pageHover { hovering = $0 }
            .onTapGesture(perform: action)
            .modifier(LinkPointer())
            .accessibilityAddTraits(.isLink)
            .accessibilityAction(.default, action)
    }
}

private struct LinkPointer: ViewModifier {
    func body(content: Content) -> some View {
        #if os(macOS)
        content.pointerStyle(.link)
        #else
        content
        #endif
    }
}

/// " • 1997" after an album's name in the player, if you want it.
/// When the song changes, what's about the old one melts into what's about the new one.
struct Melting<Key: Hashable, Content: View>: View {
    let key: Key
    var alignment = Alignment.leading
    /// Pictures only fade.
    var isPicture = false
    @ViewBuilder let content: Content

    var body: some View {
        ZStack(alignment: alignment) {
            content.id(key).transition(isPicture || Platform.reduceMotion ? AnyTransition.opacity : AnyTransition(.blurReplace(.downUp)))
        }
        .animation(.smooth(duration: isPicture ? 0.6 : 0.5), value: key)
    }
}

struct YearLabel: View {
    let track: Item
    private var shows: Bool { Extras.shared.year }
    var body: some View {
        if shows, let year = track.year, year > 0 { Text("•").foregroundStyle(.tertiary); Text(String(year)).fixedSize() }
    }
}

/// The line under a row. Not while the pointer is on the row, and not while it's lifted.
struct RowLine: View {
    let hidden: Bool
    @Environment(\.isLifted) private var isLifted
    var body: some View { Divider().opacity(hidden || isLifted ? 0 : 0.6).animation(.easeOut(duration: 0.18), value: isLifted) }
}
extension EnvironmentValues {
    /// Held down, with its menu open.
    @Entry var isLifted = false
}

extension View {
    /// Takes the room there is, never more. A list that asks for the width it was laid out for before would stay that wide.
    func measuresWidth(_ tell: @escaping (CGFloat) -> Void) -> some View {
        frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading).onGeometryChange(for: CGFloat.self) { $0.size.width } action: { tell($0) }
    }
    /// A context menu. On iPhone what's lifted gets some room around it, or its corners would be cut off while it rises.
    @ViewBuilder func itemMenu<Menu: View>(@ViewBuilder _ menu: () -> Menu) -> some View {
        #if os(iOS)
        LiftedMenu(view: self, menu: menu())
        #else
        contextMenu(menuItems: menu)
        #endif
    }
}

#if os(iOS)
/// What's lifted gets a solid ground: rows and tiles are see-through, and everything behind them would show.
private struct LiftedMenu<Content: View, Menu: View>: View {
    let view: Content
    let menu: Menu
    @Environment(\.colorScheme) private var scheme
    /// Noted without drawing anything again.
    private final class Size { var width: CGFloat? }
    @State private var size = Size()
    @State private var isLifted = false

    var body: some View {
        view.environment(\.isLifted, isLifted).padding(8)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { size.width = $0 }
            .contentShape(.contextMenuPreview, .rect(cornerRadius: 18, style: .continuous))
            .contextMenu { menu } preview: { Lifted(view: view, size: size, scheme: scheme).environment(\.isLifted, true).onAppear { isLifted = true }.onDisappear { isLifted = false } }
            .padding(-8)
    }

    private struct Lifted: View {
        let view: Content, size: Size, scheme: ColorScheme
        var body: some View {
            view.padding(8).frame(width: size.width).background(Color(uiColor: .secondarySystemBackground)).environment(\.colorScheme, scheme)
                // The system's own corners are far rounder than a cover's.
                .contentShape(.contextMenuPreview, .rect(cornerRadius: 18, style: .continuous))
        }
    }
}

/// The large title of a tab. Part of the page, so it comes and goes with it; the system's own one can get lost on the way back from another page.
struct TabTitle: View {
    let text: String
    @Binding var passed: Bool
    var body: some View {
        Text(text).font(.largeTitle.bold()).frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
            .onGeometryChange(for: Bool.self) { $0.frame(in: .global).maxY < 106 } action: { passed = $0 }
    }
}
extension View {
    /// The small one in the bar, once the large one has been scrolled away.
    func tabTitle(_ text: String, passed: Bool) -> some View {
        navigationTitle(text).toolbarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .principal) { Text(text).font(.headline).opacity(passed ? 1 : 0).animation(.easeOut(duration: 0.18), value: passed).accessibilityHidden(!passed) } }
    }
}
#endif

func songs(_ n: Int) -> String { n == 1 ? "1 song" : "\(n) songs" }

/// Slim track that grows under the pointer, like Apple Music's.
extension Color {
    /// Knobs that can't be moved right now. Solid: a see-through one shows the track ending behind it.
    static func restingKnob(_ scheme: ColorScheme) -> Color { Color(white: scheme == .dark ? 0.46 : 0.93) }
}

struct SlimSlider: View {
    let value: Double
    let range: ClosedRange<Double>
    var tint: Color = .primary
    var label = ""
    /// Called while dragging (only if `live`) and once at the end.
    var live = false
    /// With a glass knob, where there's room and it should be clear that it's a slider.
    var knob = false
    let onChange: (Double) -> Void

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var scheme
    @State private var dragging: Double?
    @State private var hovering = false
    /// Resting at an end. A little shaking there isn't arriving again.
    @State private var atEnd = false

    #if os(macOS)
    private static let knobSize = CGSize(width: 24, height: 16)
    #else
    private static let knobSize = CGSize(width: 36, height: 22)
    #endif

    private func fraction(_ v: Double) -> CGFloat {
        let span = range.upperBound - range.lowerBound
        return span > 0 ? min(max((v - range.lowerBound) / span, 0), 1) : 0
    }

    var body: some View {
        GeometryReader { geo in
            let active = hovering || dragging != nil
            let height: CGFloat = knob ? 6 : active ? 7 : 4
            // The whole knob stays inside.
            let inset: CGFloat = knob ? Self.knobSize.width / 2 : 0, room = max(geo.size.width - 2 * inset, 1)
            let x = inset + room * fraction(dragging ?? value)
            ZStack(alignment: .leading) {
                Capsule().fill(tint.opacity(0.18))
                Rectangle().fill(tint.opacity(knob && !isEnabled ? 0.3 : active || knob ? 0.95 : 0.7)).frame(width: x)
            }
            .frame(height: height)
            .clipShape(Capsule())
            .frame(maxHeight: .infinity)
            .overlay(alignment: .leading) {
                if knob {
                    let held = dragging != nil
                    Capsule().fill(isEnabled ? .white.opacity(held ? 0.12 : 1) : .restingKnob(scheme))
                        .frame(width: Self.knobSize.width, height: Self.knobSize.height)
                        .glassEffect(held ? .clear : .identity, in: .capsule)
                        .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                        .scaleEffect(held ? 1.3 : 1)
                        .offset(x: x - inset)
                        .animation(.spring(response: 0.3, dampingFraction: 0.65), value: held)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in
                    let v = range.lowerBound + min(max((g.location.x - inset) / room, 0), 1) * (range.upperBound - range.lowerBound)
                    // The ends can be felt.
                    let share = fraction(v)
                    if share == 0 || share == 1 {
                        if !atEnd { atEnd = true; if dragging != nil { Haptics.tick() } }
                    } else if share > 0.06, share < 0.94 { atEnd = false }
                    dragging = v
                    if live { onChange(v) }
                }
                .onEnded { _ in if let dragging { onChange(dragging) }; dragging = nil; atEnd = false })
        }
        .frame(height: knob ? 22 : 16)
        .pageHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .accessibilityRepresentation {
            Slider(value: Binding(get: { value }, set: { onChange($0) }), in: range) { Text(label) }
        }
    }
}

/// Elapsed time, scrubber, remaining time. Updates itself while playing.
struct Scrubber: View {
    var tint: Color = .primary
    var stacked = false
    private var player: Player { .shared }
    @State private var glide = Glide()
    @State private var gliding = false

    /// From where the last song was to where the new one is, instead of a jump.
    @MainActor private final class Glide {
        static let length = 0.7
        private var song: String?, last = 0.0, from = 0.0, began = Date.distantPast
        func share(_ now: Double, of song: String?) -> Double {
            if song != self.song { if self.song != nil, song != nil { from = last; began = .now }; self.song = song }
            let x = min(max(Date.now.timeIntervalSince(began) / Self.length, 0), 1)
            let eased = x * x * x * (x * (x * 6 - 15) + 10)
            last = from + (now - from) * eased
            if x >= 1 { last = now }
            return last
        }
    }

    var body: some View {
        let song = player.current.map { "\($0.id)" }
        TimelineView(.animation(minimumInterval: gliding ? nil : 0.25, paused: !gliding && !player.isPlaying)) { _ in
            let position = min(player.position, max(player.duration, 0)), length = max(player.duration, 1)
            let slider = SlimSlider(value: glide.share(position / length, of: song) * length, range: 0...length, tint: tint, label: "Position") { player.seek(to: $0) }
            let elapsed = Text(position.clock).contentTransition(.numericText()), rest = Text("-" + max(0, player.duration - position).clock).contentTransition(.numericText())
            Group {
                if stacked {
                    VStack(spacing: 2) {
                        slider
                        HStack { elapsed; Spacer(); rest }
                    }
                } else {
                    HStack(spacing: 8) {
                        elapsed.frame(minWidth: 26, alignment: .leading)
                        slider
                        rest.frame(minWidth: 32, alignment: .trailing)
                    }
                }
            }
            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
            .foregroundStyle(tint.opacity(0.6))
            .animation(.smooth(duration: 0.4), value: song)
        }
        .task(id: song) {
            gliding = true
            try? await Task.sleep(for: .seconds(Glide.length + 0.1))
            if !Task.isCancelled { gliding = false }
        }
        .disabled(player.track == nil)
    }
}

/// Songs, length, plays: small and quiet, each with its own sign, instead of one long line.
struct Fact: Hashable {
    let symbol: String, text: String
    static func songs(_ n: Int) -> Fact { Fact(symbol: "music.note", text: viebTune.songs(n)) }
    static func albums(_ n: Int) -> Fact { Fact(symbol: "square.stack", text: n == 1 ? "1 album" : "\(n) albums") }
    static func length(_ text: String) -> Fact? { text.isEmpty ? nil : Fact(symbol: "clock", text: text) }
    @MainActor static func plays(_ item: Item?) -> Fact? {
        guard Extras.shared.plays, let n = item?.plays, n > 0 else { return nil }
        return Fact(symbol: "headphones", text: playCount(n))
    }
}

struct FactLine: View {
    let facts: [Fact]
    var size: CGFloat = 12.5
    var body: some View {
        HStack(spacing: size * 1.15) {
            ForEach(facts, id: \.symbol) { fact in
                HStack(spacing: size * 0.36) {
                    Image(systemName: fact.symbol).font(.system(size: size * 0.86, weight: .semibold)).foregroundStyle(.primary.opacity(0.7))
                    Text(fact.text).monospacedDigit().contentTransition(.numericText())
                }
                .fixedSize().accessibilityElement(children: .combine)
            }
        }
        .font(.system(size: size, weight: .medium)).foregroundStyle(.primary.opacity(0.85))
        .minimumScaleFactor(0.8)
    }
}

/// "FLAC" in a small frame.
struct FormatBadge: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(.secondary).lineLimit(1).fixedSize()
            .padding(.horizontal, 5).padding(.vertical, 2)
            .overlay { RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(.secondary.opacity(0.45), lineWidth: 0.8) }
    }
}

struct Stars: View {
    let item: Item
    var size: CGFloat = 11
    @State private var hover: Int?
    private var shows: Bool { Extras.shared.ratings }
    private var store: LibraryStore { .shared }

    var body: some View {
        if !shows {} else if store.client?.usesHearts == true { heart.transition(.opacity.combined(with: .scale(scale: 0.8))) } else { stars.transition(.opacity.combined(with: .scale(scale: 0.8))) }
    }

    private var heart: some View {
        let on = store.stars(item) > 0
        return Button { Haptics.tick(); store.rate(item, stars: on ? 0 : 5) } label: {
            Image(systemName: on ? "heart.fill" : "heart").font(.system(size: size + 2))
                .foregroundStyle(on ? .primary : .secondary).contentTransition(.symbolEffect(.replace)).frame(width: size + 10, height: size + 8).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(on ? "Remove from favorites" : "Add to favorites").accessibilityLabel("Favorite").accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder private var stars: some View {
        let shown = hover.map(Double.init) ?? store.stars(item)
        HStack(spacing: 1) {
            ForEach(1...5, id: \.self) { i in
                Image(systemName: shown >= Double(i) ? "star.fill" : shown >= Double(i) - 0.5 ? "star.leadinghalf.filled" : "star")
                    .font(.system(size: size))
                    .foregroundStyle(shown >= Double(i) - 0.5 ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
                    .frame(width: size + 4, height: size + 6)
                    .contentShape(Rectangle())
                    .pageHover { hover = $0 ? i : (hover == i ? nil : hover) }
                    // The same star again removes the rating.
                    .onTapGesture { Haptics.tick(); store.rate(item, stars: store.stars(item) == Double(i) ? 0 : Double(i)) }
            }
        }
        .help("Rate with 1 to 5 stars. Click the same star again to remove the rating.")
        .accessibilityElement()
        .accessibilityLabel("Rating")
        .accessibilityValue("\(store.stars(item).formatted()) of 5 stars")
        .accessibilityAdjustableAction { direction in
            let now = store.stars(item)
            store.rate(item, stars: min(max(now + (direction == .increment ? 1 : -1), 0), 5))
        }
    }
}

/// "…" for the song in the player.
struct PlayingMenu: View {
    var size: CGFloat = 15
    var body: some View {
        if let track = Player.shared.track {
            Menu { ItemMenu(item: track, isPlaying: true) } label: {
                Image(systemName: "ellipsis").font(.system(size: size, weight: .semibold)).frame(width: size + 18, height: size + 18).contentShape(Circle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("More for this song").accessibilityLabel("More")
        }
    }
}

/// Right-click menu for songs, albums, artists, playlists and collections.
struct ItemMenu: View {
    let item: Item
    /// The playlist this song is shown in.
    var playlist: Item?
    var inQueue = false
    /// The collection it's shown in.
    var collection: Item?
    /// For the song in the player: how it sounds comes first.
    var isPlaying = false
    private var player: Player { .shared }
    private var store: LibraryStore { .shared }
    private var nav: Navigator { .shared }

    private var mono: Binding<Bool> { Binding(get: { Mono.shared.has(item) }, set: { Mono.shared.set(item, $0) }) }

    private func withTracks(_ action: @escaping ([Item]) -> Void) {
        Task {
            do { action(try await store.tracks(for: item)) } catch { store.notice = error.localizedDescription }
        }
    }

    var body: some View {
        if isPlaying {
            if player.isPlaying, player.fading != .falling { Button("Fade Out", systemImage: "speaker.wave.1") { player.fadeOut() } }
            else { Button("Fade In", systemImage: "speaker.wave.2") { player.fadeIn() } }
            if KaraokeModel.shared.state == .ready { Toggle("Karaoke", systemImage: "music.microphone", isOn: Binding(get: { Karaoke.shared.isOn }, set: { _ in Karaoke.shared.toggle() })) }
            Menu("Mono", systemImage: "speaker.wave.1") {
                Toggle("This Song", isOn: mono)
                Toggle("Everything", isOn: Binding(get: { Mono.shared.everything }, set: { Mono.shared.everything = $0 }))
            }
            Divider()
        }
        if item.kind != .track {
            Button("Play", systemImage: "play") { player.play(item) }
            FadeInItem { player.play(item) }
            Button("Shuffle", systemImage: "shuffle") { player.play(item, shuffled: true) }
        }
        if item.kind == .track || item.kind == .album {
            if item.kind == .track { Button("Go to Album", systemImage: "square.stack") { nav.open(item) } }
            GoToArtist(item: item)
            Divider()
        }
        if !inQueue {
            Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") { withTracks(player.playNext) }
            Button("Add to Queue", systemImage: "text.append") { withTracks(player.addToQueue) }
            Divider()
        }
        if [.track, .album, .artist, .playlist, .collection].contains(item.kind) { DownloadMenuItem(item: item); Divider() }
        Menu("Add to Playlist", systemImage: "text.badge.plus") {
            Button("New Playlist…") { withTracks { nav.prompt = .newPlaylist($0) } }
            Divider()
            ForEach((store.playlists ?? []).filter { !$0.smart }) { target in
                Button(target.title) { withTracks { store.add($0, to: target) } }
            }
        }
        if item.kind == .track, !isPlaying { Toggle("Play in Mono", systemImage: "speaker.wave.1", isOn: mono) }
        if item.kind == .album || item.kind == .artist {
            let type = item.kind == .artist ? "artist" : "album"
            Menu("Add to Collection", systemImage: "rectangle.stack.badge.plus") {
                Button("New Collection…") { nav.prompt = .newCollection(item) }
                Divider()
                ForEach((store.collections ?? []).filter { $0.subtype == type && !$0.smart && $0.ratingKey != collection?.ratingKey }) { target in
                    Button(target.title) { store.add(item, toCollection: target) }
                }
            }
            if let collection, !collection.smart { Button("Remove from Collection", systemImage: "minus.circle") { store.remove(item, fromCollection: collection) } }
        }
        if let playlist, !playlist.smart, item.playlistItemID != nil || item.playlistEntry != nil {
            Button("Remove from Playlist", systemImage: "minus.circle") { store.remove(item, from: playlist) }
        }
        if item.kind == .collection {
            Divider()
            Button(role: .destructive) { nav.prompt = .delete(item) } label: { TrashLabel("Delete Collection…") }
        }
        if item.kind == .playlist {
            Divider()
            if !item.smart { Button("Rename…", systemImage: "pencil") { nav.prompt = .rename(item) } }
            Button(role: .destructive) { nav.prompt = .delete(item) } label: { TrashLabel("Delete Playlist…") }
        }
    }
}

/// Loads something for a page and shows progress or the error with a way to try again.
/// Only when it takes a while. Most pages are there before it would be.
private struct LateSpinner: View {
    @State private var visible = false
    var body: some View {
        ProgressView().opacity(visible ? 1 : 0).task { try? await Task.sleep(for: .milliseconds(800)); withAnimation(.easeOut(duration: 0.3)) { visible = true } }
    }
}

struct Loading<Value: Sendable, Content: View>: View {
    let id: AnyHashable
    let load: () async throws -> Value
    @ViewBuilder let content: (Value) -> Content
    @State private var value: Value?
    @State private var problem: String?
    @State private var attempt = 0

    /// Only what the app knew anyway is shown; the rest is on its way.
    @State private var isEarly: Bool

    /// `early`: what there is to show before anything is loaded. Pages that open with it don't have to fill up on the way.
    init(id: AnyHashable, early: Value? = nil, load: @escaping () async throws -> Value, @ViewBuilder content: @escaping (Value) -> Content) {
        self.id = id; self.load = load; self.content = content
        let last = LastSeen.shared[Self.place(id)] as? Value
        _value = State(initialValue: last ?? early)
        _isEarly = State(initialValue: last == nil && early != nil)
    }
    @MainActor private static func place(_ id: AnyHashable) -> AnyHashable { AnyHashable([AnyHashable(String(describing: Value.self)), AnyHashable(LibraryStore.shared.client?.serverID), id]) }

    var body: some View {
        Group {
            if let value { content(value) }
            else if let problem {
                ContentUnavailableView {
                    Label("Couldn’t Load This", systemImage: "wifi.exclamationmark")
                } description: { Text(problem) } actions: {
                    Button("Try Again") { self.problem = nil; attempt += 1 }
                }
            } else {
                LateSpinner().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: AnyHashable([id, AnyHashable(attempt)])) {
            let opened = ContinuousClock.now
            /// Laying out a whole page takes longer than one picture on the screen. In the middle of its opening animation, that's a stutter:
            /// what isn't there right at the start waits until the page has arrived.
            func arrived(atOnce: Bool) async {
                let since = ContinuousClock.now - opened
                #if os(iOS)
                // Longer on iPhone: when a page fills up while it's still growing, the bar loses its buttons.
                let way = Duration.milliseconds(isEarly ? 450 : 700)
                #else
                let way = Duration.milliseconds(450)
                #endif
                if since < way, !(atOnce && since < .milliseconds(120)) { try? await Task.sleep(for: way - since) }
            }
            let wasEmpty = value == nil || isEarly
            var kept = !wasEmpty && attempt == 0 && LastSeen.shared[Self.place(id)] != nil
            // What we knew last time first, so pages open at once.
            if wasEmpty, let old = try? await AnswerCache.$only.withValue(true, operation: { try await load() }) { await arrived(atOnce: true); show(old); kept = true }
            do {
                let news = AnswerCache.News()
                let new = try await AnswerCache.$news.withValue(news) { try await load() }
                if !kept || !news.nothing { if wasEmpty { await arrived(atOnce: false) }; if !Task.isCancelled { show(new) } }
                problem = nil
            }
            catch is CancellationError {}
            catch let error as URLError where error.code == .cancelled {}
            catch { if value == nil || isEarly { value = nil; isEarly = false; problem = error.localizedDescription } }
        }
    }

    private func show(_ new: Value) {
        LastSeen.shared[Self.place(id)] = new
        if value == nil || isEarly { withAnimation(.easeOut(duration: 0.22)) { value = new; isEarly = false } } else { value = new }
    }
}

/// What the last pages showed. Going back to one of them, it's simply there; what's new follows.
@MainActor private final class LastSeen {
    static let shared = LastSeen()
    private var all: [AnyHashable: any Sendable] = [:], order: [AnyHashable] = []
    subscript(_ id: AnyHashable) -> (any Sendable)? {
        get { all[id] }
        set {
            order.removeAll { $0 == id }; order.append(id); all[id] = newValue
            if order.count > 24 { all[order.removeFirst()] = nil }
        }
    }
}
