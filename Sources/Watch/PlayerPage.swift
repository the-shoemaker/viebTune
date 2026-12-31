import AVFoundation
import SwiftUI
import WatchKit

/// The cover fills the screen, the Digital Crown is the volume.
struct PlayerPage: View {
    #if DEV
    @Environment(\.isLuminanceReduced) private var isReallyDim
    @State private var pretendsDim = false
    private var isDim: Bool { isReallyDim || pretendsDim }
    #else
    @Environment(\.isLuminanceReduced) private var isDim
    #endif
    @State private var volume = VolumeCrown.Handle()
    /// Pressing the time line: the crown moves through the song until it's left alone for a moment.
    @State private var scrub: Double?
    @FocusState private var scrubs: Bool
    @AppStorage("barePlayer") private var isBare = false
    private var player: Player { .shared }
    private var nav: Navigator { .shared }

    var body: some View {
        Group {
            if let track = player.track { content(track) } else { Empty(title: "Nothing is playing", symbol: "music.note", note: "Choose something from your library.") }
        }
        .containerBackground(for: .navigation) { Backdrop(path: player.track?.thumb, isDim: isDim, isBare: isBare) }
        .navigationBarBackButtonHidden(isBare && player.track != nil)
        #if DEV
        .onReceive(NotificationCenter.default.publisher(for: .init("pretendDim"))) { pretendsDim = $0.object as? Bool ?? false }
        #endif
        .toolbar {
            if player.track != nil, !isBare {
                ToolbarItem(placement: .topBarTrailing) { Button { nav.open(.more) } label: { Image(systemName: "ellipsis") }.accessibilityLabel("More") }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button { nav.open(.output) } label: { Image(systemName: Output.shared.symbol) }.accessibilityLabel("Choose Speaker")
                    Button { nav.open(.lyrics) } label: { Image(systemName: "quote.bubble") }.accessibilityLabel("Lyrics")
                    Button { nav.open(.queue) } label: { Image(systemName: "list.bullet") }.accessibilityLabel("Queue")
                }
            }
        }
    }

    private func content(_ track: Item) -> some View {
        ZStack(alignment: .bottom) {
            if isBare { few(track).transition(.blurReplace) } else { all(track).transition(.blurReplace) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .contentShape(Rectangle())
        // A tap beside the buttons: only the cover and the least there can be, and back again.
        .onTapGesture { Haptics.tap(); withAnimation(Platform.reduceMotion ? .easeOut(duration: 0.15) : .smooth(duration: 0.35)) { isBare.toggle() } }
        .accessibilityAction(named: isBare ? "Show Controls" : "Hide Controls") { isBare.toggle() }
        // While the display dims, everything stays where it is and only gets darker. Anything that moves or goes would jump.
        .animation(.easeInOut(duration: 0.45), value: isDim)
        .overlay(alignment: .topTrailing) { VolumeMark() }
        .background { VolumeCrown(handle: volume).frame(width: 1, height: 1).opacity(0.02).accessibilityHidden(true) }
        .onAppear { volume.focus() }
    }

    private func all(_ track: Item) -> some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                Text(track.title).font(.headline).lineLimit(1).minimumScaleFactor(0.8)
                Text(track.artistName).font(.footnote).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
            }
            .shadow(color: .black.opacity(0.5), radius: 6)
            .accessibilityElement(children: .combine)
            TimeLine(scrub: $scrub, isDim: isDim)
                .contentShape(Rectangle())
                .onTapGesture { if scrub == nil { Haptics.tap(); scrub = player.position; scrubs = true } else { endScrub() } }
                .focusable(scrub != nil).focused($scrubs)
                .digitalCrownRotation(Binding(get: { scrub ?? player.position }, set: { if scrub != nil { scrub = $0 } }), from: 0, through: max(player.duration, 1), by: 1, sensitivity: .high, isContinuous: false, isHapticFeedbackEnabled: true)
                .task(id: scrub) {
                    guard scrub != nil else { return }
                    try? await Task.sleep(for: .seconds(2))
                    if !Task.isCancelled { endScrub() }
                }
                .padding(.top, 5)
            controls.opacity(isDim ? 0.4 : 1).padding(.top, 5).padding(.bottom, 4)
        }
        .padding(.horizontal, 6)
    }

    /// The song, one button, and how far it is.
    private func few(_ track: Item) -> some View {
        VStack(spacing: 7) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(track.title).font(.headline).lineLimit(1).minimumScaleFactor(0.8)
                    Text(track.artistName).font(.footnote).foregroundStyle(.white.opacity(0.8)).lineLimit(1)
                }
                .shadow(color: .black.opacity(0.45), radius: 5)
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                play(size: 38, symbol: 17).opacity(isDim ? 0.4 : 1)
            }
            TimeLine(scrub: .constant(nil), isDim: isDim, isBare: true)
        }
        .padding(.horizontal, 10).padding(.bottom, 2)
    }

    private func endScrub() {
        guard let to = scrub else { return }
        player.seek(to: to)
        scrub = nil; scrubs = false
        volume.focus()
    }

    private var isSmall: Bool { isSmallWatch }

    private var controls: some View {
        HStack(spacing: 10) {
            control("backward.fill", "Previous", size: 19) { player.previous() }
            play(size: isSmall ? 46 : 52, symbol: 25)
            control("forward.fill", "Next", size: 19) { player.next() }
        }
        .frame(maxWidth: .infinity)
    }
    private func play(size: CGFloat, symbol: CGFloat) -> some View {
        Button { Haptics.tap(); player.toggle() } label: {
            ZStack {
                if player.isWaiting { ProgressView() } else { Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.system(size: symbol)).contentTransition(.symbolEffect(.replace)) }
            }
            .frame(width: size, height: size)
        }
        .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
        .handGestureShortcut(.primaryAction)
    }
    private func control(_ symbol: String, _ name: LocalizedStringResource, size: CGFloat, _ run: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); run() } label: { Image(systemName: symbol).font(.system(size: size)).frame(width: isSmall ? 38 : 42, height: isSmall ? 38 : 42) }
            .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .circle).accessibilityLabel(Text(name))
    }
}

/// How far the song is. Looks twice a second, and hardly ever while the display is dimmed.
private struct TimeLine: View {
    @Binding var scrub: Double?
    let isDim: Bool
    var isBare = false
    private var player: Player { .shared }

    var body: some View {
        TimelineView(.periodic(from: .now, by: isDim ? 30 : player.isPlaying ? 0.5 : 5)) { _ in
            let length = max(player.duration, 1), at = min(scrub ?? player.position, length)
            VStack(spacing: 2) {
                GeometryReader { geo in
                    Capsule().fill(.white.opacity(0.25))
                        .overlay(alignment: .leading) { Capsule().fill(scrub == nil ? .white : .pink).frame(width: max(geo.size.width * at / length, 4)) }
                }
                .frame(height: isBare ? 3 : scrub == nil ? 4 : 8).frame(height: isBare ? 3 : 8)
                if !isBare {
                    HStack { Text(Self.text(at)); Spacer(); Text("-" + Self.text(length - at)) }
                        .font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(.white.opacity(0.75))
                        // Dimmed, it only looks twice a minute: a time would be wrong.
                        .opacity(isDim ? 0 : 1)
                }
            }
            .animation(.smooth(duration: 0.2), value: scrub == nil)
            .accessibilityElement().accessibilityLabel("Position").accessibilityValue(Self.text(at))
            .accessibilityAdjustableAction { player.skip(by: $0 == .increment ? 15 : -15) }
        }
    }
    private static func text(_ seconds: Double) -> String { let s = max(Int(seconds), 0); return s < 3600 ? String(format: "%d:%02d", s / 60, s % 60) : String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) }
}

/// The system's own volume, turned with the crown.
struct VolumeCrown: WKInterfaceObjectRepresentable {
    @MainActor final class Handle { weak var control: WKInterfaceVolumeControl?; func focus() { DispatchQueue.main.async { self.control?.focus() } } }
    let handle: Handle
    func makeWKInterfaceObject(context: Context) -> WKInterfaceVolumeControl {
        let control = WKInterfaceVolumeControl(origin: .local)
        control.setTintColor(.white)
        handle.control = control
        handle.focus()
        return control
    }
    func updateWKInterfaceObject(_ control: WKInterfaceVolumeControl, context: Context) {}
}

/// How loud it is, beside the crown, for as long as somebody turns it.
private struct VolumeMark: View {
    @State private var volume: Float?
    @State private var hiding: Task<Void, Never>?
    @State private var watching: NSKeyValueObservation?

    var body: some View {
        ZStack {
            if let volume {
                // The bar with its speaker below it: slim, right beside the crown.
                VStack(spacing: 6) {
                    Capsule().fill(.white.opacity(0.25)).frame(width: 6, height: 58)
                        .overlay(alignment: .bottom) { Capsule().fill(.white).frame(height: max(58 * CGFloat(volume), volume == 0 ? 0 : 6)) }
                    Image(systemName: volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill", variableValue: Double(volume)).font(.system(size: 10, weight: .semibold)).foregroundStyle(.white).frame(width: 14, height: 10)
                }
                .padding(.horizontal, 6).padding(.top, 10).padding(.bottom, 9).glassEffect(.regular, in: .capsule)
                .transition(.move(edge: .trailing).combined(with: .opacity)).accessibilityHidden(true)
            }
        }
        .animation(.smooth(duration: 0.2), value: volume)
        .onAppear {
            watching = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.new]) { _, change in
                guard let new = change.newValue else { return }
                Task { @MainActor in show(new) }
            }
        }
        .onDisappear { watching = nil; volume = nil }
        #if DEV
        .onReceive(NotificationCenter.default.publisher(for: .init("pretendVolume"))) { show($0.object as? Float ?? 0.6) }
        #endif
    }
    private func show(_ new: Float) {
        volume = new
        hiding?.cancel()
        hiding = Task { try? await Task.sleep(for: .seconds(1.3)); if !Task.isCancelled { volume = nil } }
    }
}

/// Where the sound goes.
@MainActor @Observable final class Output {
    static let shared = Output()
    private(set) var name: String?
    private(set) var symbol = "airplay.audio"
    /// Headphones or a speaker, not the watch itself.
    private(set) var isWireless = false

    private init() {
        look()
        NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { Output.shared.look() } }
    }
    func look() {
        let port = AVAudioSession.sharedInstance().currentRoute.outputs.first
        name = port?.portType == .builtInSpeaker ? "Apple Watch" : port?.portName
        isWireless = port != nil && port?.portType != .builtInSpeaker
        let title = port?.portName.lowercased() ?? ""
        symbol = switch port?.portType {
        case .builtInSpeaker?: "applewatch.radiowaves.left.and.right"
        case .bluetoothA2DP?, .bluetoothLE?, .bluetoothHFP?: title.contains("max") ? "airpods.max" : title.contains("airpods pro") ? "airpods.pro" : title.contains("airpods") ? "airpods" : title.contains("beats") ? "beats.headphones" : "headphones"
        case .airPlay?: "hifispeaker"
        default: "airplay.audio"
        }
    }
}

/// Apps on a watch can't show the list of headphones whenever they like: the system does that when music starts and nothing is connected.
/// So this says where the sound goes, starts that search, and tells where else it can be changed.
struct OutputPage: View {
    private var output: Output { .shared }
    private var player: Player { .shared }
    var body: some View {
        List {
            if let name = output.name {
                HStack(spacing: 9) {
                    Image(systemName: output.symbol).font(.title3).foregroundStyle(.pink).frame(width: 28)
                    VStack(alignment: .leading, spacing: 1) { Text(name).fontWeight(.medium).lineLimit(2); Text("Plays here").font(.footnote).foregroundStyle(.secondary) }
                }
            }
            if !output.isWireless {
                Button { Haptics.tap(); player.pause(); player.audio.forgetOutput(); player.resume() } label: { Label { Text("Connect Headphones") } icon: { Image(systemName: "headphones").foregroundStyle(.pink) } }
            }
            NavigationLink { NowPlayingView() } label: { Label { Text("Apple’s Player") } icon: { Image(systemName: "airplay.audio").foregroundStyle(.pink) } }
            Text("AirPods connect by themselves when music starts. To change while it plays, press the side button and choose the sound button in Control Center.")
                .font(.footnote).foregroundStyle(.secondary).listRowBackground(Color.clear)
        }
        .navigationTitle("Speaker")
        .onAppear { output.look() }
    }
}

struct QueuePage: View {
    private var player: Player { .shared }

    var body: some View {
        List {
            if let current = player.current { ListTitle(String(localized: "Now Playing")); Button { player.toggle() } label: { SongRow(song: current.track) } }
            part(.user, "Playing Next")
            part(.context, player.contextTitle.map { "From \($0)" } ?? "Next Songs")
            part(.autoplay, "Autoplay")
            if player.upcoming.isEmpty { Empty(title: "Nothing comes after this", symbol: "list.bullet", note: "Hold a song or an album to add it to the queue.") }
        }
        .environment(\.defaultMinListRowHeight, 10)
        .listItemTint(.white.opacity(0.12))
        .containerBackground(for: .navigation) { Glow(path: player.track?.thumb) }
        .navigationTitle("Queue")
    }

    @ViewBuilder private func part(_ source: Player.Source, _ title: LocalizedStringResource) -> some View {
        let entries = player.upcoming(source)
        if !entries.isEmpty {
            ListTitle(String(localized: title))
            // Nobody scrolls through more than this on a wrist.
            ForEach(entries.prefix(100)) { entry in
                Pressable(item: entry.track, entry: entry.id) { Haptics.tap(); player.jump(to: entry) } label: { SongRow(song: entry.track) }
                    .swipeActions(edge: .leading) { if source != .user { Button { Haptics.drop(); player.promote([entry.id], first: true) } label: { Label("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") }.tint(.indigo) } }
                    .swipeActions(edge: .trailing) { Button(role: .destructive) { Haptics.drop(); withAnimation { player.remove([entry.id]) } } label: { Label("Remove", systemImage: "minus") } }
            }
        }
    }
}

struct LyricsPage: View {
    @ObservedObject private var session = LyricsSession.shared
    @Environment(\.isLuminanceReduced) private var isDim
    /// Scrolled by hand: it stays there for a while before it follows the song again.
    @State private var touched = Date.distantPast

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    switch session.state {
                    case .found where !session.rows.isEmpty:
                        ForEach(Array(session.rows.enumerated()), id: \.element.id) { i, row in line(row, i).id(row.id) }
                    case .found: Text(session.lyrics?.plain ?? say("Instrumental")).font(.body)
                    case .loading: ProgressView().frame(maxWidth: .infinity).padding(.top, 30)
                    case .off:
                        Empty(title: "Lyrics are off", symbol: "quote.bubble", note: "To find them, title, artist, album and length of your songs are sent to \(LyricsProvider.places).")
                        Button("Look Up Online") { Haptics.tap(); session.turnOn() }
                    default:
                        Empty(title: "No lyrics for this song", symbol: "quote.bubble")
                        if session.state == .notFound { Button("Search Again") { Haptics.tap(); session.retry() } }
                    }
                    if session.state == .found, let source = session.lyrics?.sourceName { Text(source).font(.system(size: 10)).foregroundStyle(.tertiary) }
                }
                .padding(.horizontal, 6).padding(.vertical, 40)
            }
            .onScrollPhaseChange { _, phase in if phase == .interacting { touched = .now } }
            .onChange(of: session.activeRow, initial: true) { follow(scroll) }
            .onChange(of: session.songKey) { touched = .distantPast }
        }
        .containerBackground(for: .navigation) { Backdrop(path: Player.shared.track?.thumb, isDim: true) }
    }

    @ViewBuilder private func line(_ row: LyricsRow, _ index: Int) -> some View {
        let isNow = index == session.activeRow, isOver = index < session.activeRow
        switch row {
        case .line(let line):
            Button { touched = .distantPast; session.seek(toLine: line.id) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(line.text).font(.system(size: 19, weight: .bold))
                    if let second = line.background { Text(second).font(.system(size: 14, weight: .semibold)).opacity(0.8) }
                }
                .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain).opacity(isNow ? 1 : isOver ? 0.35 : 0.5).animation(.easeOut(duration: 0.25), value: isNow)
        case .gap: Image(systemName: "ellipsis").font(.system(size: 19, weight: .bold)).opacity(isNow ? 1 : 0.35)
        }
    }

    private func follow(_ scroll: ScrollViewProxy) {
        guard session.rows.indices.contains(session.activeRow), Date().timeIntervalSince(touched) > 4 else { return }
        withAnimation(isDim || Platform.reduceMotion ? nil : .smooth(duration: 0.45)) { scroll.scrollTo(session.rows[session.activeRow].id, anchor: UnitPoint(x: 0.5, y: 0.4)) }
    }
}

/// Everything else about the song that's playing.
struct MorePage: View {
    private var player: Player { .shared }
    private var store: LibraryStore { .shared }
    private var nav: Navigator { .shared }

    var body: some View {
        List {
            if let song = player.track {
                NavigationLink(value: Page.output) { row(Output.shared.name ?? say("Choose Speaker"), Output.shared.symbol, detail: Output.shared.name == nil ? nil : say("Speaker")) }
                if Extras.shared.ratings { RatingRow(song: song) }
                Button { Haptics.tap(); player.toggleShuffle() } label: { row(say("Shuffle"), "shuffle", isOn: player.shuffle) }
                Button { Haptics.tap(); player.cycleRepeat() } label: { row(player.repeatMode == .one ? say("Repeat Song") : say("Repeat"), player.repeatMode == .one ? "repeat.1" : "repeat", isOn: player.repeatMode != .off) }
                NavigationLink(value: Page.sleep) { row(say("Sleep Timer"), "moon.zzz", detail: SleepTimer.shared.told) }
                DownloadRow(item: song)
                if !store.isOffline {
                    NavigationLink(value: Page.addToPlaylist([song])) { row(say("Add to Playlist"), "text.badge.plus") }
                    Button { Haptics.tap(); player.startRadio(from: song); nav.showPlayer() } label: { row(say("Similar Songs"), "dot.radiowaves.left.and.right") }
                }
                if let id = song.parentRatingKey { Button { nav.leavePlayer(for: store.whole(.album, id, song.parentTitle)) } label: { row(say("Go to Album"), "square.stack", detail: song.parentTitle) } }
                if let id = song.grandparentRatingKey { Button { nav.leavePlayer(for: store.whole(.artist, id, song.grandparentTitle)) } label: { row(say("Go to Artist"), "music.microphone", detail: song.grandparentTitle) } }
            }
        }
        .listItemTint(.white.opacity(0.14))
        .containerBackground(for: .navigation) { Glow(path: player.track?.thumb) }
        .navigationTitle("More")
    }

    private func row(_ title: String, _ symbol: String, detail: String? = nil, isOn: Bool = false) -> some View {
        HStack(spacing: 9) {
            Image(systemName: symbol).frame(width: 22).foregroundStyle(.pink)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).lineLimit(1).minimumScaleFactor(0.8)
                if let detail, !detail.isEmpty { Text(detail).font(.footnote).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 0)
            if isOn { Image(systemName: "checkmark").font(.footnote.weight(.bold)).foregroundStyle(.pink) }
        }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A heart, or five stars. The star that's set already takes the rating away.
struct RatingRow: View {
    let song: Item
    private var store: LibraryStore { .shared }
    var body: some View {
        let stars = store.stars(song)
        if store.usesHearts(song) {
            Button { Haptics.drop(); store.rate(song, stars: stars > 0 ? 0 : 5) } label: {
                Label { Text("Favorite") } icon: { Image(systemName: stars > 0 ? "heart.fill" : "heart").foregroundStyle(.pink).contentTransition(.symbolEffect(.replace)) }
            }
        } else {
            HStack(spacing: 0) {
                ForEach(1...5, id: \.self) { n in
                    Button { Haptics.tap(); store.rate(song, stars: Double(n) == stars ? 0 : Double(n)) } label: {
                        Image(systemName: stars >= Double(n) ? "star.fill" : stars >= Double(n) - 0.5 ? "star.leadinghalf.filled" : "star").font(.system(size: 19)).foregroundStyle(stars > 0 ? .pink : .secondary).frame(maxWidth: .infinity, minHeight: 34).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel(n == 1 ? say("1 star") : say("\(String(n)) stars"))
                }
            }
        }
    }
}

struct SleepPage: View {
    private var timer: SleepTimer { .shared }
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        List {
            if let told = timer.told { Text(told).font(.footnote).foregroundStyle(.secondary).listRowBackground(Color.clear); Button("Turn Off", role: .destructive) { timer.turnOff(); dismiss() } }
            Button("After This Song") { timer.stopAfterSong(); dismiss() }
            ForEach([5, 10, 15, 30, 45, 60, 90], id: \.self) { minutes in Button("\(minutes) minutes") { timer.set(minutes: Double(minutes)); dismiss() } }
        }
        .navigationTitle("Sleep Timer")
    }
}

struct AddPage: View {
    let songs: [Item]
    @Environment(\.dismiss) private var dismiss
    private var store: LibraryStore { .shared }
    var body: some View {
        let lists = (store.playlists ?? []).filter { !$0.smart }
        List {
            if lists.isEmpty { Empty(title: "No playlists yet", symbol: "music.note.list") }
            ForEach(lists) { list in Button { Haptics.tap(); store.add(songs, to: list); dismiss() } label: { ItemRow(item: list) } }
        }
        .navigationTitle("Add to Playlist")
    }
}
