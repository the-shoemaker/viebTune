import SwiftUI

/// The parts of the settings: a sidebar on the Mac, a list that leads to pages on iPhone.
enum SettingsPart: String, CaseIterable, Identifiable {
    case library, playback, equalizer, quality, downloads, appearance, pages, sidebar, lyrics, karaoke, about
    var id: String { rawValue }
    var title: String {
        switch self {
        case .library: "Servers"
        case .playback: "Playback"
        case .quality: "Quality"
        case .equalizer: "Equalizer"
        case .downloads: "Downloads"
        case .appearance: "Appearance"
        case .pages: "Pages"
        case .sidebar: "Sidebar"
        case .lyrics: "Lyrics"
        case .karaoke: "Karaoke"
        case .about: "About"
        }
    }
    var symbol: String {
        switch self {
        case .library: "server.rack"
        case .playback: "play.circle"
        case .quality: "waveform"
        case .equalizer: "slider.vertical.3"
        case .downloads: "arrow.down.circle"
        case .appearance: "paintpalette"
        case .pages: "square.grid.2x2"
        case .sidebar: "sidebar.left"
        case .lyrics: "quote.bubble"
        case .karaoke: "music.microphone"
        case .about: "info.circle"
        }
    }
    #if os(macOS)
    static let groups: [[SettingsPart]] = [[.library], [.playback, .equalizer, .quality, .downloads], [.appearance, .pages, .sidebar], [.lyrics, .karaoke], [.about]]
    #else
    static let groups: [[SettingsPart]] = [[.library], [.playback, .equalizer, .quality, .downloads], [.appearance, .pages], [.lyrics, .karaoke], [.about]]
    #endif
}

struct SettingsPage: View {
    let part: SettingsPart
    var leave: (@escaping @MainActor () -> Void) -> Void = { $0() }

    var body: some View {
        if part == .about {
            AboutPage().navigationTitle(part.title)
                #if os(macOS)
                .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
                #endif
                #if os(iOS)
                .toolbarTitleDisplayMode(.inline)
                #endif
        } else { form }
    }

    private var form: some View {
        Form {
            switch part {
            case .library: SourcesSettings(leave: leave)
            case .playback: PlaybackSettings()
            case .quality: QualitySettings()
            case .equalizer: EqualizerSettings()
            case .downloads: DownloadSettings()
            case .appearance: AppearanceSettings()
            case .pages: PagesSettings()
            case .sidebar:
                #if os(macOS)
                SidebarSettings()
                #endif
            case .lyrics: LyricsSettingsSections()
            case .karaoke: KaraokeSettings()
            case .about: EmptyView()
            }
        }
        #if os(macOS)
        .safeAreaInset(edge: .top, spacing: 0) { Text(part.title).font(.system(size: 20, weight: .bold)).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 26).padding(.bottom, 2)
            .background {
                // Rows fade away under the heading instead of running through it.
                let base = Color(nsColor: .windowBackgroundColor)
                LinearGradient(stops: [.init(color: base, location: 0), .init(color: base, location: 0.7), .init(color: base.opacity(0.5), location: 0.86), .init(color: base.opacity(0), location: 1)], startPoint: .top, endPoint: .bottom)
                    .padding(.bottom, -20).ignoresSafeArea(edges: .top)
                    .allowsHitTesting(false)
            }
        }
        #endif
        .formStyle(.grouped)
        .modifier(SettingsMotion())
        .navigationTitle(part.title)
        #if os(iOS)
        .toolbarTitleDisplayMode(.inline)
        #endif
    }
}

/// Whatever a choice adds, removes or shortens, the rest glides to its new place.
private struct SettingsMotion: ViewModifier {
    @AppStorage("transition") private var transition = Transition.off
    @AppStorage("autoplayAfterAlbum") private var afterAlbum = Autoplay.AfterAlbum.next
    @AppStorage("streamQuality") private var quality = Quality.automatic
    @AppStorage("downloadQuality") private var downloads = Quality.original
    @AppStorage("coverWidth") private var size = CoverSize.standard
    @AppStorage("karaokeAhead") private var karaokeAhead = 1
    @AppStorage("karaokeAlways") private var karaokeAlways = false

    func body(content: Content) -> some View {
        content.animation(.smooth(duration: 0.32), value: "\(transition) \(afterAlbum) \(quality) \(downloads) \(Player.shared.autoplay) \(LibraryStore.shared.offlineMode) \(KaraokeModel.shared.state) \(karaokeAhead) \(karaokeAlways)")
    }
}

#if os(macOS)
struct SettingsView: View {
    @AppStorage("settingsPart") private var part = SettingsPart.library
    @AppStorage("look") private var look = Look.system
    @AppStorage("accent") private var accent = Accent.neutral

    var body: some View {
        NavigationSplitView(columnVisibility: .constant(.all)) {
            // Drawn here: the system's list paints itself anew whenever the window comes to the front, and the chosen row blue.
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(SettingsPart.groups, id: \.self) { group in
                        VStack(spacing: 2) {
                            ForEach(group) { one in
                                Button { part = one } label: { SideLabel(one.title, one.symbol).frame(maxWidth: .infinity, minHeight: 30, alignment: .leading).padding(.horizontal, 10).contentShape(Rectangle()) }
                                    .buttonStyle(.plain)
                                    .background(.primary.opacity(part == one ? 0.1 : 0), in: .rect(cornerRadius: 9, style: .continuous))
                                    .accessibilityAddTraits(part == one ? .isSelected : [])
                            }
                        }
                    }
                }
                .padding(.horizontal, 12).padding(.top, 6)
            }
            .navigationSplitViewColumnWidth(230)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            NavigationStack { SettingsPage(part: part) }.id(part)
                // The system keeps its own title grey here, as if another window were in front.
                .toolbar(removing: .title)
        }
        .background(CanMinimize())
        .frame(width: 810, height: 580)
        // Its own window, so it has to be told. Otherwise everything turns blue once it's in front.
        .tint(accent.color)
        .preferredColorScheme(look.scheme)
    }
}

/// Settings windows come with two dead buttons in the corner.
private struct CanMinimize: NSViewRepresentable {
    final class Finder: NSView { override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); window?.styleMask.insert(.miniaturizable) } }
    func makeNSView(context: Context) -> Finder { Finder() }
    func updateNSView(_ view: Finder, context: Context) { view.window?.styleMask.insert(.miniaturizable) }
}
#else
struct SettingsList: View {
    let leave: (@escaping @MainActor () -> Void) -> Void
    var body: some View {
        List {
            ForEach(SettingsPart.groups, id: \.self) { group in
                Section {
                    ForEach(group) { part in
                        NavigationLink { SettingsPage(part: part, leave: leave) } label: {
                            LabeledContent { if part == .downloads { Text(Downloads.shared.totalSize.formatted(.byteCount(style: .file))) } } label: { Label(part.title, systemImage: part.symbol) }
                        }
                    }
                }
            }
        }
    }
}
#endif

/// Which libraries on which servers make up your music.
struct SourcesSettings: View {
    private var store: LibraryStore { .shared }
    private var nav: Navigator { .shared }
    /// Closes the sheet first on iPhone.
    var leave: (@escaping @MainActor () -> Void) -> Void = { $0() }
    @State private var leaving: MusicServer?

    var body: some View {
        PlexUsers()
        ForEach(store.servers) { server in
            Section {
                if let libraries = store.libraries[server.id] {
                    ForEach(libraries) { library in
                        Switch(library.title, isOn: Binding(get: { store.isOn(library, on: server) }, set: { store.set(library, on: server, to: $0) }))
                    }
                    if libraries.isEmpty { Text("No music here.").foregroundStyle(.secondary) }
                } else if store.checking.contains(server.id) {
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Looking for its libraries…").foregroundStyle(.secondary) }
                } else {
                    Text("Can’t be reached right now.").foregroundStyle(.secondary)
                }
                if server.kind == .jellyfin { Button("Sign Out…", role: .destructive) { leaving = server } }
            } header: {
                HStack {
                    Text(server.name)
                    Text(server.kind == .plex ? "Plex" : "Jellyfin").foregroundStyle(.tertiary)
                    if store.unreachable.contains(server.id) { Image(systemName: "exclamationmark.triangle").help("Can’t be reached") }
                }
            }
        }
        Section {
            if !store.hasPlex { Button("Sign In with Plex…") { leave { store.beginSignIn() } } }
            Button("Add Jellyfin Server…") { leave { nav.addsJellyfin = true } }
            if store.hasPlex { Button("Sign Out of Plex…", role: .destructive) { leaving = store.servers.first { $0.kind == .plex } } }
            Button("Reload Library") { Haptics.drop(); store.reload() }
        } footer: {
            Text("Everything switched on becomes one library. Duplicates show once, in the best quality.")
        }
        .task { await store.lookAround() }
        .task { await store.loadUsers() }
        .alert(leaving?.kind == .jellyfin ? "Sign out of “\(leaving?.name ?? "")”?" : "Sign out of Plex?", isPresented: Binding(get: { leaving != nil }, set: { if !$0 { leaving = nil } }), presenting: leaving) { server in
            Button("Sign Out", role: .destructive) { leave { server.kind == .jellyfin ? store.remove(server) : store.signOutOfPlex() } }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("The queue is cleared. Your music stays on the server.") }
    }
}

/// Everyone in the Plex Home. Each has their own ratings, playlists and play counts.
private struct PlexUsers: View {
    private var store: LibraryStore { .shared }
    @State private var asking: PlexUser?
    @State private var pin = ""

    var body: some View {
        Group {
            if store.plexUsers.count > 1 {
                Section {
                    ForEach(store.plexUsers) { user in
                        Button { choose(user) } label: {
                            HStack(spacing: 10) {
                                UserPicture(user: user)
                                Text(user.name)
                                if user.needsPin { Image(systemName: "lock.fill").font(.system(size: 10)).foregroundStyle(.tertiary) }
                                Spacer()
                                if store.switchingTo == user.id { ProgressView().controlSize(.small) }
                                else if store.plexUser == user.id { Image(systemName: "checkmark").fontWeight(.semibold) }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(store.switchingTo != nil)
                        .accessibilityAddTraits(store.plexUser == user.id ? .isSelected : [])
                    }
                } header: { Text("Plex User") } footer: { Text("Ratings, playlists and play counts belong to each user.") }
            }
        }
        .alert("PIN for \(asking?.name ?? "")", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), presenting: asking) { user in
            SecureField("PIN", text: $pin)
                #if os(iOS)
                .keyboardType(.numberPad)
                #endif
            Button("Switch") { store.switchUser(to: user, pin: pin) }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func choose(_ user: PlexUser) {
        guard user.id != store.plexUser else { return }
        if user.needsPin { pin = ""; asking = user } else { store.switchUser(to: user, pin: nil) }
    }
}

/// The picture from the Plex account, or the first letter as long as there's none.
private struct UserPicture: View {
    let user: PlexUser
    @State private var loaded: PlatformImage?
    var body: some View {
        ZStack {
            if let image = loaded ?? user.picture.flatMap({ ImageLoader.shared.cachedPicture($0) }) { Image(platform: image).resizable().scaledToFill().transition(.opacity) }
            else { Text(user.name.prefix(1).uppercased()).font(.system(size: 12, weight: .bold)).frame(width: 26, height: 26).background(.primary.opacity(0.1)) }
        }
        .task(id: user.picture) {
            guard let url = user.picture, ImageLoader.shared.cachedPicture(url) == nil, let image = await ImageLoader.shared.picture(url) else { return }
            withAnimation(.easeOut(duration: 0.2)) { loaded = image }
        }
        .frame(width: 26, height: 26).clipShape(.circle).accessibilityHidden(true)
    }
}

/// In the full player, so the phone doesn't lock while you look at it.
enum ScreenStaysOn: String, CaseIterable, Identifiable {
    case never, lyrics, always
    var id: String { rawValue }
    var title: String { switch self { case .never: "Never"; case .lyrics: "With Lyrics"; case .always: "Always" } }
}

struct AppearanceSettings: View {
    @AppStorage("screenStaysOn") private var staysOn = ScreenStaysOn.lyrics
    @AppStorage("look") private var look = Look.system
    @AppStorage("accent") private var accent = Accent.neutral
    @AppStorage("haptics") private var haptics = true

    var body: some View {
        Section {
            Picker("Look", selection: $look) { ForEach(Look.allCases) { Text($0.title).tag($0) } }
            LabeledContent("Accent Color") {
                HStack(spacing: 7) {
                    ForEach(Accent.allCases) { option in
                        Button { accent = option } label: {
                            Circle().fill(option.color).frame(width: 19, height: 19)
                                .overlay { if accent == option { Circle().fill(.background).frame(width: 7, height: 7) } }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(option.rawValue.capitalized)
                        .accessibilityAddTraits(accent == option ? .isSelected : [])
                    }
                }
            }
            Switch("Haptic Feedback", isOn: $haptics)
        }
        #if os(iOS)
        Section { Picker("Keep Screen On in Player", selection: $staysOn) { ForEach(ScreenStaysOn.allCases) { Text($0.title).tag($0) } } }
        #endif
    }
}

struct PagesSettings: View {
    @State private var editsHome = false
    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 14) {
                Text("Cover Size")
                CoverSizeSlider()
                CoverSizePreview()
            }
            .padding(.vertical, 4)
        }
        Section {
            Switch(LibraryStore.shared.client?.usesHearts == true ? "Favorite Buttons" : "Star Ratings", isOn: Extras.binding(\.ratings))
            Switch("Release Year of Albums", isOn: Extras.binding(\.year))
            Switch("Play Counts", isOn: Extras.binding(\.plays))
            Switch("Download Marks on Songs", isOn: Extras.binding(\.songMarks))
            Switch("Top Songs on Artist Pages", isOn: Extras.binding(\.topSongs))
        } header: { Text("Show") }
        Section {
            Button {
                editsHome = true
            } label: {
                LabeledContent("Shelves on Home") {
                    HStack(spacing: 8) { Text("\(HomeLayout.shared.shelves.count)").monospacedDigit(); Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // From here, so "Done" leads back here.
            .sheet(isPresented: $editsHome) { HomeEditor() }
        }
    }
}

struct LyricsSettingsSections: View {
    @ObservedObject private var settings = LyricsSettings.shared

    var body: some View {
        Section {
            Picker("Highlight", selection: $settings.syncMode) { ForEach(SyncMode.allCases) { Text($0.title).tag($0) } }
            Picker("Display", selection: $settings.displayMode) { ForEach(DisplayMode.allCases) { Text($0.title).tag($0) } }
            Picker("Alignment", selection: $settings.alignment) { ForEach(LyricsAlignment.allCases) { Text($0.title).tag($0) } }
            LabeledContent("Text Size") { Slider(value: $settings.scale, in: 0.7...1.8).frame(maxWidth: 200) }
        } footer: {
            Text("From LRCLIB and NetEase. Only title, artist, album and length are sent to find them.")
        }
    }
}

struct PlaybackSettings: View {
    @AppStorage("transition") private var transition = Transition.off
    @AppStorage("crossfadeSeconds") private var seconds = 6.0
    @AppStorage("autoplayAfterAlbum") private var afterAlbum = Autoplay.AfterAlbum.next
    @AppStorage("autoplayPortion") private var portion = Autoplay.Portion.songs
    @AppStorage("autoplayCounts") private var autoplayCounts = true
    @AppStorage("lockFavorite") private var lockFavorite = true
    @AppStorage("evenVolume") private var evenVolume = true
    @AppStorage("pressedAgain") private var again = Player.Again.restart
    private var player: Player { .shared }

    var body: some View {
        Section {
            Picker("Between Songs", selection: $transition.animation()) { ForEach(Transition.allCases) { Text($0.title).tag($0) } }
            if transition == .crossfade {
                LabeledContent("Crossfade") {
                    HStack { Slider(value: $seconds, in: 2...12, step: 1).frame(maxWidth: 170); Text("\(Int(seconds)) s").monospacedDigit().foregroundStyle(.secondary).frame(width: 34, alignment: .trailing) }
                }
            }
        } footer: { if !transition.explanation.isEmpty { Text(transition.explanation) } }
        Section {
            Switch("Even Out Volume", isOn: $evenVolume).onChange(of: evenVolume) { player.evenVolumeChanged() }
            Switch("Mono", isOn: Binding(get: { Mono.shared.everything }, set: { Mono.shared.everything = $0 }))
        } footer: { Text("Evened out, all songs are about equally loud. Albums keep their own balance.\nSingle songs can be set to mono in their menu.") }
        Section {
            Switch("Autoplay", isOn: Binding(get: { player.autoplay }, set: { on in withAnimation { player.autoplay = on } }))
            if player.autoplay {
                Picker("After an Album", selection: $afterAlbum) { ForEach(Autoplay.AfterAlbum.allCases) { Text($0.title).tag($0) } }
                    .onChange(of: afterAlbum) { player.autoplaySettingChanged() }
                Picker("Add Similar Music As", selection: $portion) { ForEach(Autoplay.Portion.allCases) { Text($0.title).tag($0) } }
                    .onChange(of: portion) { player.autoplaySettingChanged() }
                Switch("Add to Recently Played", isOn: $autoplayCounts)
            }
        } footer: {
            Text(afterAlbum == .similar ? "Similar music follows when the queue runs out."
                 : "The artist’s other albums follow in order, then similar music.")
            + Text(player.autoplay && !autoplayCounts ? "\nSongs autoplay chooses stay out of your history, and your server doesn’t count them as played." : "")
        }
        Section {
            ForEach([("Skip Back Button", \Extras.skipBack), ("Skip Ahead Button", \Extras.skipAhead)], id: \.0) { name, value in
                Picker(name, selection: Extras.binding(value)) {
                    Text("Off").tag(0)
                    ForEach(Extras.skips, id: \.self) { Text("\($0) Seconds").tag($0) }
                }
            }
            #if os(iOS)
            Toggle("Favorite Button on Lock Screen", isOn: $lockFavorite).onChange(of: lockFavorite) { player.updateLockButton() }
            #endif
        }
        Section {
            Picker("Pressing the Playing Song", selection: $again) { ForEach(Player.Again.allCases) { Text($0.title).tag($0) } }
        }
        HistorySettings()
    }
}

struct QualitySettings: View {
    @AppStorage("streamQuality") private var quality = Quality.automatic
    @AppStorage("streamQualityMobile") private var mobileQuality = Quality.automatic
    @AppStorage("preloadCount") private var preload = 3
    @AppStorage("preloadMobile") private var mobile = false

    var body: some View {
        Section {
            Picker(Platform.usualNet, selection: $quality) { ForEach(Quality.allCases) { Text($0.title).tag($0) } }
            Picker("On \(Platform.mobileNet)", selection: $mobileQuality) { ForEach(Quality.allCases) { Text($0.title).tag($0) } }
        } header: { Text("Streaming") } footer: { Text("Automatic plays the original and steps down when the connection is slow.") }
        .onChange(of: quality) { Player.shared.streamQualityChanged() }
        .onChange(of: mobileQuality) { Player.shared.streamQualityChanged() }
        Section {
            Picker("Load Ahead", selection: $preload) {
                Text("Next song").tag(1); Text("Next 3 songs").tag(3); Text("Next 5 songs").tag(5); Text("Next 10 songs").tag(10); Text("Next 25 songs").tag(25); Text("Next 50 songs").tag(50)
            }
            .onChange(of: preload) { Player.shared.preloadSettingChanged() }
            Switch("Also on \(Platform.mobileNet)", isOn: $mobile).onChange(of: mobile) { Player.shared.preloadSettingChanged() }
        }
    }
}
