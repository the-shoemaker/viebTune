import SwiftUI

struct SettingsPage: View {
    @AppStorage("downloadQuality") private var quality = Quality.medium
    @AppStorage("streamQuality") private var stream = Quality.automatic
    @AppStorage("downloadsMobile") private var mobile = false
    @AppStorage("evenVolume") private var evenVolume = false
    @AppStorage(LyricsProvider.setting) private var lyrics = LyricsProvider.standard
    @AppStorage("haptics") private var haptics = true
    @State private var signsOut = false
    private var store: LibraryStore { .shared }
    @Bindable private var bound = LibraryStore.shared
    @Bindable private var player = Player.shared

    var body: some View {
        List {
            Section {
                NavigationLink(value: Page.storage) {
                    Label { VStack(alignment: .leading) { Text("Storage"); Text(Downloads.shared.totalSize.formatted(.byteCount(style: .file))).font(.footnote).foregroundStyle(.secondary) } } icon: { Image(systemName: "internaldrive").foregroundStyle(.pink) }
                }
            }
            Section {
                Picker("Quality", selection: $quality) { ForEach(Quality.forDownloads) { Text($0.title).tag($0) } }
                Toggle("Use Mobile Data", isOn: $mobile).onChange(of: mobile) { Downloads.shared.rulesChanged() }
            } header: { Text("Downloads") } footer: { Text("Quality counts for new downloads. Songs arrive as they are and are made smaller on the watch.") }
            Section("Playback") {
                Picker("Streaming", selection: $stream) { ForEach(Quality.allCases) { Text($0.title).tag($0) } }.onChange(of: stream) { player.streamQualityChanged() }
                Toggle("Autoplay", isOn: $player.autoplay)
                Toggle("Even Out Volume", isOn: $evenVolume).onChange(of: evenVolume) { player.evenVolumeChanged() }
            }
            Section {
                Toggle("Look Up Lyrics Online", isOn: $lyrics).onChange(of: lyrics) { LyricsSession.shared.settingChanged() }
            } header: { Text("Lyrics") } footer: { Text("Title, artist, album and length of your songs are sent to \(LyricsProvider.places).") }
            Section {
                Toggle("Offline Mode", isOn: $bound.offlineMode)
                Toggle("Haptic Feedback", isOn: $haptics)
            }
            Section {
                ForEach(store.servers) { server in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(server.name).lineLimit(1)
                        Text(store.checking.contains(server.id) ? "Looking for it…" : store.unreachable.contains(server.id) ? "Can’t be reached" : "Connected").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Button("Sign Out", role: .destructive) { signsOut = true }
            } header: { Text("Servers") } footer: { Text(store.signedInHere ? "Signed in on this watch." : "Servers and libraries come from viebTune on your iPhone.") }
            Section { HStack { Text("Version"); Spacer(); Text(AppInfo.version).foregroundStyle(.secondary) } }
        }
        .navigationTitle("Settings")
        .confirmationDialog("Sign out on this watch? Its downloads are removed.", isPresented: $signsOut, titleVisibility: .visible) {
            Button("Sign Out", role: .destructive) { PhoneLink.shared.isIgnored = true; Navigator.shared.path = []; store.signOut() }
        }
    }
}

/// What takes up room, biggest first, and how to get it back.
struct StoragePage: View {
    private var downloads: Downloads { .shared }
    @State private var free: Int64 = 0
    @State private var cached: Int64 = 0
    @State private var clearsAll = false
    @State private var bySize = true

    var body: some View {
        let used = downloads.totalSize, all = used + cached + max(free, 1), progress = downloads.progress
        List {
            VStack(alignment: .leading, spacing: 6) {
                GeometryReader { geo in
                    HStack(spacing: 2) {
                        Capsule().fill(.pink).frame(width: max(geo.size.width * Double(used) / Double(all), used > 0 ? 4 : 0))
                        Capsule().fill(.orange).frame(width: max(geo.size.width * Double(cached) / Double(all), cached > 0 ? 3 : 0))
                        Capsule().fill(.white.opacity(0.2))
                    }
                }
                .frame(height: 8)
                legend(.pink, "Downloads", used); legend(.orange, "Played lately", cached); legend(.white.opacity(0.3), "Free", free)
            }
            .listRowBackground(Color.clear)
            if downloads.isBusy {
                Button { downloads.pause(!downloads.isPaused) } label: {
                    HStack(spacing: 9) {
                        Ring(value: progress.total > 0 ? Double(progress.done) / Double(progress.total) : 0, width: 2.5).frame(width: 20, height: 20)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("\(progress.done) of \(progress.total) songs")
                            Text(downloads.obstacle ?? say("Press to pause")).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
            } else if downloads.isShrinking { Text("Songs are still being made smaller. That goes on while you use the app or listen.").font(.footnote).foregroundStyle(.secondary).listRowBackground(Color.clear) }
            if progress.failed > 0 { Button { downloads.retry() } label: { Label("\(progress.failed) failed. Try again", systemImage: "arrow.clockwise") } }
            if downloads.packs.isEmpty { Empty(title: "Nothing downloaded yet", symbol: "arrow.down.circle") }
            else {
                ListTitle(String(localized: "Swipe to Remove"))
                ForEach(packs) { pack in
                    NavigationLink(value: Page.item(pack.item)) {
                        HStack(spacing: 9) {
                            Cover(item: pack.item, size: 32)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(pack.item.title).lineLimit(1)
                                Text("\(downloads.size(of: pack.item).formatted(.byteCount(style: .file))) · \(songs(pack.songs.count))").font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            if downloads.state(of: pack.item) != .done { DownloadMark(item: pack.item) }
                        }
                    }
                    .swipeActions(edge: .trailing) { Button(role: .destructive) { Haptics.drop(); withAnimation { downloads.remove(pack.item) }; Task { await look() } } label: { Label("Remove", systemImage: "trash") } }
                }
            }
            if cached > 1_000_000 { Button { AudioCache.clear(); Task { await look() } } label: { Text("Clear Played Lately").frame(minHeight: 32) } }
            if !downloads.packs.isEmpty { Button(role: .destructive) { clearsAll = true } label: { Text("Remove All Downloads").frame(minHeight: 32) } }
        }
        .environment(\.defaultMinListRowHeight, 10)
        .navigationTitle("Storage")
        .task(id: downloads.progress.done) { await look() }
        .confirmationDialog("Remove all downloads from this watch?", isPresented: $clearsAll, titleVisibility: .visible) {
            Button("Remove All", role: .destructive) { withAnimation { downloads.removeAll() }; Task { await look() } }
        }
    }

    private var packs: [Downloads.Pack] { downloads.packs.map { ($0, downloads.size(of: $0.item)) }.sorted { $0.1 > $1.1 }.map(\.0) }

    private func look() async {
        try? await Task.sleep(for: .milliseconds(150))
        (free, cached) = await Task.detached { (Storage.free, AudioCache.size()) }.value
    }
    private func legend(_ color: Color, _ title: LocalizedStringResource, _ size: Int64) -> some View {
        HStack(spacing: 5) { Circle().fill(color).frame(width: 7, height: 7); Text(title); Spacer(); Text(size.formatted(.byteCount(style: .file))).foregroundStyle(.secondary) }.font(.footnote)
    }
}

/// Nobody is signed in: the iPhone does it by itself, or a code for plex.tv.
struct WelcomePage: View {
    private var store: LibraryStore { .shared }
    private var link: PhoneLink { .shared }

    var body: some View {
        ScrollView {
            VStack(spacing: 9) {
                switch store.phase {
                case .waitingForSignIn:
                    if let code = store.signInCode {
                        Text("Go to plex.tv/link on another device and type in").font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        Text(code.uppercased()).font(.system(size: 38, weight: .bold, design: .rounded)).tracking(5).accessibilityLabel(code.map(String.init).joined(separator: " "))
                    } else { ProgressView().padding(.vertical, 20) }
                    Button("Cancel") { store.cancelSignIn() }
                case .connecting: ProgressView().padding(.top, 40)
                default:
                    Image(systemName: "music.note").font(.system(size: 28)).foregroundStyle(.pink)
                    Text("Welcome to viebTune").font(.headline)
                    if case .failed(let why) = store.phase { Text(why).font(.footnote).foregroundStyle(.orange).multilineTextAlignment(.center) }
                    if link.offered != nil { Button("Sign In like on iPhone") { link.isIgnored = false; link.settle() }.buttonStyle(.borderedProminent).tint(.pink) }
                    else { Text("Open viebTune on your iPhone, and this watch signs in by itself.").font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center) }
                    Button("Sign In with Plex") { store.beginSignIn() }
                }
            }
            .padding(.horizontal, 4)
        }
    }
}
