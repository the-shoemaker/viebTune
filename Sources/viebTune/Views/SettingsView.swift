import SwiftUI

// The pages of the settings that don't belong to a bigger part of the app. The others are with theirs: downloads, equalizer, karaoke, requests, sidebar.

/// Which libraries on which servers make up your music.
struct ServersPage: View {
    private var store: LibraryStore { .shared }
    private var nav: Navigator { .shared }
    @State private var leaving: MusicServer?
    @State private var leavesPlex = false
    private static let leavingMeans = Text("The queue is cleared, and downloads from there are removed from this \(Platform.device). Your music stays on the server.")

    var body: some View {
        PartPage("Servers") {
            PlexUsers()
            ForEach(store.servers) { server in
                PartCard(server.name + (server.kind == .plex ? " (Plex)" : " (Jellyfin)")) { rows(server) }
            }
            PartCard(note: "Everything switched on becomes one library. Duplicates show once, in the best quality.") {
                if !store.hasPlex { PartAction("Sign In with Plex", "Sign In…") { AppSettings.leave { store.beginSignIn() } }.spot("Sign In with Plex") }
                PartAction("Add Jellyfin Server", "Add…") { AppSettings.leave { nav.addsJellyfin = true } }.spot("Add Jellyfin Server")
                PartAction("Reload Library", "Reload") { Haptics.drop(); Task { await store.loadAgain() } }.spot("Reload Library")
                if store.hasPlex { PartAction("Sign Out of Plex", "Sign Out…", destroys: true) { leavesPlex = true }.spot("Sign Out of Plex") }
            }
            DevicesCard()
        }
        .task { await store.lookAround() }
        .task { await store.loadUsers() }
        .alert("Sign out of Plex?", isPresented: $leavesPlex) {
            Button("Sign Out", role: .destructive) { AppSettings.leave { store.signOutOfPlex() } }
            Button("Cancel", role: .cancel) {}
        } message: { Self.leavingMeans }
        .alert("Sign out of “\(leaving?.name ?? "")”?", isPresented: Binding(get: { leaving != nil }, set: { if !$0 { leaving = nil } }), presenting: leaving) { server in
            Button("Sign Out", role: .destructive) { AppSettings.leave { store.remove(server) } }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Self.leavingMeans }
    }

    @ViewBuilder private func rows(_ server: MusicServer) -> some View {
        let libraries = store.libraries[server.id]
        if store.hasExpired(server) {
            LabeledContent {
                Button("Sign In Again…") { AppSettings.leave { if server.kind == .plex { store.beginSignIn() } else { nav.addsJellyfin = true } } }
            } label: { Text("Your sign-in has ended."); Text("Your downloads and settings are still here.") }
        } else {
            LabeledContent("Status") {
                if store.checking.contains(server.id), libraries == nil { PartStatus("Connecting…", .busy) }
                else if libraries == nil || store.unreachable.contains(server.id) { PartStatus("Can’t Be Reached", .problem) }
                else { PartStatus("Connected", .good) }
            }
        }
        if let libraries {
            ForEach(libraries) { library in
                Switch(library.title, isOn: Binding(get: { store.isOn(library, on: server) }, set: { store.set(library, on: server, to: $0) }))
                    .spot("library/" + server.id + "/" + library.id)
            }
            if libraries.isEmpty { Text("No music here.").foregroundStyle(.secondary) }
        }
        if server.kind == .jellyfin { PartAction("Sign Out of This Server", "Sign Out…", destroys: true) { leaving = server }.spot("signout/" + server.id) }
    }
}

/// The same settings and folders on all devices.
private struct DevicesCard: View {
    private var sync: SettingsSync { .shared }
    @State private var showsList = AppInfo.isDemo && UserDefaults.standard.bool(forKey: "opensLists")

    var body: some View {
        PartCard("Your Devices", note: LibraryStore.shared.servers.contains { $0.kind == .plex }
            ? "Turn it on on each device. Everything is kept on your own server, on Plex as a private playlist called “viebTune Settings”."
            : "Turn it on on each device. Everything is kept on your own server.") {
            Switch("Sync Settings and Folders", isOn: Binding(get: { sync.isOn }, set: { on in withAnimation(.smooth(duration: 0.32)) { sync.isOn = on } })).spot("Sync Settings and Folders")
            if sync.isOn {
                LabeledContent("Last Synced") {
                    switch sync.state {
                    case .off, .working: ProgressView().controlSize(.small)
                    case .done(let at): Text(PartDate.recent(at)).monospacedDigit()
                    case .failed(let why): Text(why).multilineTextAlignment(.trailing)
                    }
                }
            }
            Button { Haptics.tap(); withAnimation(.smooth(duration: 0.32)) { showsList.toggle() } } label: {
                HStack {
                    Text("What’s Synced")
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.scaled(size: Platform.isTouch ? 13 : 11, weight: .semibold)).foregroundStyle(.secondary).rotationEffect(.degrees(showsList ? 90 : 0))
                }
            }
            .buttonStyle(PartRowButtonStyle())
            .accessibilityValue(showsList ? Text("Open") : Text("Closed"))
            .spot("What’s Synced")
            if showsList {
                HStack(alignment: .top, spacing: Platform.isTouch ? 14 : 28) {
                    column("On All Devices", [("folder", "Playlist folders"), ("gearshape", "Rules of smart playlists"), ("pin", "Pins"), ("house", "Home and sidebar"), ("line.3.horizontal.decrease", "Saved filters"), ("play.circle", "Playback and Autoplay"), ("quote.bubble", "Lyrics"), ("ear", "Mono"), ("slider.vertical.3", "Saved equalizer presets"), ("square.grid.2x2", "What pages show"), ("paintpalette", "Accent color")])
                    column("On Each Device", [("circle.lefthalf.filled", "Light or dark"), ("textformat.size", "Sizes"), ("list.bullet", "List or covers"), ("headphones", "The equalizer’s sound"), ("waveform", "Quality"), ("arrow.down.circle", "Downloads"), ("music.microphone", "Karaoke")])
                }
                .padding(.vertical, 5)
                .transition(.opacity)
            }
        }
        .task { sync.look() }
    }

    private func column(_ title: LocalizedStringKey, _ list: [(symbol: String, name: LocalizedStringResource)]) -> some View {
        VStack(alignment: .leading, spacing: Platform.isTouch ? 10 : 8) {
            Text(title).font(.scaled(size: rowFont - 1.5, weight: .semibold)).foregroundStyle(.secondary)
            ForEach(list, id: \.symbol) { one in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: one.symbol).font(.scaled(size: rowFont - 2)).foregroundStyle(.secondary).frame(width: 18).accessibilityHidden(true)
                    Text(one.name).font(.scaled(size: rowFont - 1)).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

/// Everyone in the Plex Home. Each has their own ratings, playlists and play counts.
private struct PlexUsers: View {
    private var store: LibraryStore { .shared }
    @State private var asking: PlexUser?
    @State private var pin = ""

    var body: some View {
        if store.plexUsers.count > 1 {
            PartCard("Plex User", note: "Ratings, playlists and play counts belong to each user.") {
                ForEach(store.plexUsers) { user in
                    Button { choose(user) } label: {
                        HStack(spacing: 10) {
                            UserPicture(user: user)
                            Text(user.name)
                            if user.needsPin { Image(systemName: "lock.fill").font(.scaled(size: 10)).foregroundStyle(.tertiary) }
                            Spacer(minLength: 0)
                            if store.switchingTo == user.id { ProgressView().controlSize(.small) }
                            else if store.plexUser == user.id { Image(systemName: "checkmark").fontWeight(.semibold) }
                        }
                    }
                    .buttonStyle(PartRowButtonStyle())
                    .disabled(store.switchingTo != nil)
                    .accessibilityAddTraits(store.plexUser == user.id ? .isSelected : [])
                    .spot("user/" + user.id)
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
            else { Text(user.name.prefix(1).uppercased()).font(.scaled(size: 12, weight: .bold)).frame(width: 26, height: 26).background(.primary.opacity(0.1)) }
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
    var title: String { switch self { case .never: say("Never"); case .lyrics: say("With Lyrics"); case .always: say("Always") } }
}

struct AppearancePage: View {
    @AppStorage("screenStaysOn") private var staysOn = ScreenStaysOn.lyrics
    @AppStorage("look") private var look = Look.system
    @AppStorage("accent") private var accent = Accent.neutral

    var body: some View {
        PartPage("Appearance") {
            PartCard {
                PartPicker("Look", selection: $look) { ForEach(Look.allCases) { Text($0.title).tag($0) } }.spot("Look")
                LabeledContent("Accent Color") {
                    HStack(spacing: 7) {
                        ForEach(Accent.allCases) { option in
                            Button { accent = option } label: {
                                Circle().fill(option.color).frame(width: 19, height: 19)
                                    .overlay { if accent == option { Circle().fill(.background).frame(width: 7, height: 7) } }
                                    .padding(.vertical, 12).padding(.horizontal, 3.5).contentShape(Rectangle()).padding(.vertical, -12).padding(.horizontal, -3.5)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(option.title)
                            .accessibilityAddTraits(accent == option ? .isSelected : [])
                        }
                    }
                }
                .spot("Accent Color")
            }
            #if os(iOS)
            PartCard { PartPicker("Keep Screen On in Player", selection: $staysOn) { ForEach(ScreenStaysOn.allCases) { Text($0.title).tag($0) } }.spot("Keep Screen On in Player") }
            #endif
        }
    }
}

struct PagesPage: View {
    var body: some View {
        PartPage("Pages") {
            PartCard {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Cover Size")
                    CoverSizeSlider()
                    CoverSizePreview()
                }
                .padding(.vertical, 6)
                .spot("Cover Size")
            }
            RatingsSettings()
            PartCard("Show") {
                Switch("Release Year of Albums", isOn: Extras.binding(\.year)).spot("Release Year of Albums")
                Switch("Play Counts", isOn: Extras.binding(\.plays)).spot("Play Counts")
                Switch("Download Marks on Songs", isOn: Extras.binding(\.songMarks)).spot("Download Marks on Songs")
                Switch("Top Songs on Artist Pages", isOn: Extras.binding(\.topSongs)).spot("Top Songs on Artist Pages")
            }
            ShelvesRow()
        }
    }
}

/// From here, so "Done" leads back here.
private struct ShelvesRow: View {
    @Bindable private var layout = HomeLayout.shared
    var body: some View {
        PartCard {
            Button { layout.editsFromSettings = true } label: {
                HStack(spacing: 12) {
                    Text("Shelves on Home")
                    Spacer(minLength: 0)
                    Text("\(layout.shelves.count)").monospacedDigit().foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
                }
            }
            .buttonStyle(PartRowButtonStyle())
            .spot("Shelves on Home")
        }
        .sheet(isPresented: $layout.editsFromSettings) { HomeEditor() }
    }
}

struct LyricsPage: View {
    @ObservedObject private var settings = LyricsSettings.shared
    @AppStorage(LyricsProvider.setting) private var online = LyricsProvider.standard

    var body: some View {
        PartPage("Lyrics") {
            PartCard {
                PartPicker("Highlight", selection: $settings.syncMode) { ForEach(SyncMode.allCases) { Text($0.title).tag($0) } }.spot("Highlight")
                PartPicker("Display", selection: $settings.displayMode) { ForEach(DisplayMode.allCases) { Text($0.title).tag($0) } }.spot("Display")
                PartPicker("Alignment", selection: $settings.alignment) { ForEach(LyricsAlignment.allCases) { Text($0.title).tag($0) } }.spot("Alignment")
                PartSlider("Text Size", value: Binding(get: { Double(settings.scale) }, set: { settings.scale = $0 }), in: 0.7...1.8, step: 0.05) { "\(Int(($0 * 100).rounded())) %" }.spot("Text Size")
            }
            PartCard(note: "Title, artist, album and length of the songs you play or download are sent to \(LyricsProvider.places) to find their lyrics. Nothing else goes along. Turned off, there are only lyrics that were found before, and files of your own.") {
                Switch("Look Up Lyrics Online", isOn: $online).onChange(of: online) { LyricsSession.shared.settingChanged() }.spot("Look Up Lyrics Online")
            }
        }
    }
}

struct PlaybackPage: View {
    @AppStorage("transition") private var transition = Transition.off
    @AppStorage("crossfadeSeconds") private var seconds = 6.0
    @AppStorage("autoplayAfterAlbum") private var afterAlbum = Autoplay.AfterAlbum.next
    @AppStorage("autoplayPortion") private var portion = Autoplay.Portion.songs
    @AppStorage("autoplayCounts") private var autoplayCounts = true
    @AppStorage(PlaylistSuggestions.key) private var suggests = true
    @AppStorage("lockFavorite") private var lockFavorite = false
    @AppStorage("evenVolume") private var evenVolume = true
    @AppStorage("pressedAgain") private var again = Player.Again.restart
    private var player: Player { .shared }

    private var autoplayNote: String {
        (afterAlbum == .similar ? say("Similar music follows when the queue runs out.") : say("The artist’s other albums follow in order, then similar music."))
        + (player.autoplay && !autoplayCounts ? "\n" + say("Songs autoplay chooses stay out of your history, and your server doesn’t count them as played.") : "")
    }

    var body: some View {
        PartPage("Playback") {
            PartCard(nil, note: transition.explanation.isEmpty ? nil : transition.explanation) {
                PartPicker("Between Songs", selection: $transition.animation()) { ForEach(Transition.allCases) { Text($0.title).tag($0) } }.spot("Between Songs")
                if transition == .crossfade { PartSlider("Crossfade", value: $seconds, in: 2...12, step: 1) { "\(Int($0)) s" }.spot("Crossfade") }
            }
            PartCard(note: "Evened out, all songs are about equally loud. Albums keep their own balance.\nSingle songs can be set to mono in their menu.") {
                Switch("Even Out Volume", isOn: $evenVolume).onChange(of: evenVolume) { player.evenVolumeChanged() }.spot("Even Out Volume")
                Switch("Mono", isOn: Binding(get: { Mono.shared.everything }, set: { Mono.shared.everything = $0 })).spot("Mono")
            }
            PartCard(nil, note: autoplayNote) {
                Switch("Autoplay", isOn: Binding(get: { player.autoplay }, set: { on in withAnimation { player.autoplay = on } })).spot("Autoplay")
                if player.autoplay {
                    PartPicker("After an Album", selection: $afterAlbum) { ForEach(Autoplay.AfterAlbum.allCases) { Text($0.title).tag($0) } }
                        .onChange(of: afterAlbum) { player.autoplaySettingChanged() }.spot("After an Album")
                    PartPicker("Add Similar Music As", selection: $portion) { ForEach(Autoplay.Portion.allCases) { Text($0.title).tag($0) } }
                        .onChange(of: portion) { player.autoplaySettingChanged() }.spot("Add Similar Music As")
                    Switch("Add to Recently Played", isOn: $autoplayCounts).spot("Add to Recently Played")
                }
            }
            PartCard(note: "Songs from your library that would go with a playlist, on a ground of their own below it. Only what you add gets into the playlist.") {
                Switch("Suggestions Below Playlists", isOn: $suggests).spot("Suggestions Below Playlists")
            }
            PartCard {
                skip("Skip Back Button", \.skipBack).spot("Skip Back Button")
                skip("Skip Ahead Button", \.skipAhead).spot("Skip Ahead Button")
            }
            #if os(iOS)
            if Rating.isOn {
                let hearts = LibraryStore.shared.onlyHearts
                PartCard(nil, note: hearts ? say("Adds the song to your favorites. iOS shows no buttons for shuffle or repeat there.") : say("Gives the song five stars. iOS shows no buttons for shuffle or repeat there.")) {
                    Switch(hearts ? say("Heart on Lock Screen") : say("Star on Lock Screen"), isOn: $lockFavorite).onChange(of: lockFavorite) { player.updateLockButton() }.spot("Star on Lock Screen")
                }
            }
            #endif
            PartCard { PartPicker("Pressing the Playing Song", selection: $again) { ForEach(Player.Again.allCases) { Text($0.title).tag($0) } }.spot("Pressing the Playing Song") }
            HistorySettings()
        }
    }

    private func skip(_ name: LocalizedStringResource, _ value: ReferenceWritableKeyPath<Extras, Int>) -> some View {
        PartPicker(name, selection: Extras.binding(value)) {
            Text("Off").tag(0)
            ForEach(Extras.skips, id: \.self) { Text("\($0) Seconds").tag($0) }
        }
    }
}

struct QualityPage: View {
    @AppStorage("streamQuality") private var quality = Quality.automatic
    @AppStorage("streamQualityMobile") private var mobileQuality = Quality.automatic
    @AppStorage("preloadCount") private var preload = 3
    @AppStorage("preloadMobile") private var mobile = false

    var body: some View {
        PartPage("Quality") {
            PartCard("Streaming", note: "Automatic plays the original and steps down when the connection is slow.") {
                PartPicker(Platform.onUsualNet, selection: $quality) { ForEach(Quality.allCases) { Text($0.title).tag($0) } }.spot("streaming/usual")
                PartPicker(Platform.onMobileNet, selection: $mobileQuality) { ForEach(Quality.allCases) { Text($0.title).tag($0) } }.spot("streaming/mobile")
            }
            .onChange(of: quality) { Player.shared.streamQualityChanged() }
            .onChange(of: mobileQuality) { Player.shared.streamQualityChanged() }
            PartCard {
                PartPicker("Load Ahead", selection: $preload) {
                    Text("Next song").tag(1)
                    ForEach([3, 5, 10, 25, 50], id: \.self) { Text("Next \($0) songs").tag($0) }
                }
                .onChange(of: preload) { Player.shared.preloadSettingChanged() }.spot("Load Ahead")
                Switch(Platform.alsoOnMobileNet, isOn: $mobile).onChange(of: mobile) { Player.shared.preloadSettingChanged() }.spot("preload/mobile")
            }
        }
    }
}
