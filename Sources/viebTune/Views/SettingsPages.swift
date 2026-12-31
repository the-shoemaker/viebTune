import SwiftUI

/// The settings: which pages there are, and what each of them shows. How they look comes from the folder Parts.
@MainActor
enum AppSettings {
    static let nav = PartNav(start: "general", key: "settingsPart") { entries }
    /// Something that needs the library: on iPhone the settings close first, on the Mac its window comes to the front.
    static var leave: (@escaping @MainActor () -> Void) -> Void = { $0() }

    /// Opens them at a page, from anywhere.
    static func show(_ page: String) {
        #if os(macOS)
        SettingsWindow.show(page)
        #else
        nav.open(page); Navigator.shared.showsSettings = true
        #endif
    }

    static var groups: [[PartTab]] {
        var first = [PartTab("general", "General", "gearshape"), PartTab("library", "Servers", "server.rack")]
        #if !STORE
        first.append(PartTab("requests", "Requests", "tray.and.arrow.down"))
        #endif
        #if os(iOS)
        if WatchLink.shared.isThere { first.append(PartTab("watch", "Apple Watch", "applewatch", value: WatchLink.shared.holdings.flatMap { $0.used > 0 ? $0.used.formatted(.byteCount(style: .file)) : nil })) }
        #endif
        first.append(PartTab("transfer", "Export & Import", "arrow.up.arrow.down.square"))
        var look = [PartTab("appearance", "Appearance", "paintpalette"), PartTab("pages", "Pages", "square.grid.2x2")]
        #if os(macOS)
        look.append(PartTab("sidebar", "Sidebar", "sidebar.left"))
        #endif
        return [
            first,
            [PartTab("playback", "Playback", "play.circle"), PartTab("equalizer", "Equalizer", "slider.vertical.3"), PartTab("quality", "Quality", "waveform"), PartTab("downloads", "Downloads", "arrow.down.circle", value: Downloads.shared.totalSize > 0 ? Downloads.shared.totalSize.formatted(.byteCount(style: .file)) : nil)],
            look,
            [PartTab("lyrics", "Lyrics", "quote.bubble"), PartTab("karaoke", "Karaoke", "music.microphone")],
        ]
    }

    @ViewBuilder static func page(_ id: String) -> some View {
        switch id {
        case "library": ServersPage()
        case "requests": RequestSettings()
        case "transfer": TransferPage()
        case "transfer/missing": MissingPage()
        case "playback": PlaybackPage()
        case "equalizer": EqualizerPage()
        case "quality": QualityPage()
        case "downloads": DownloadsPage()
        case "downloads/list": DownloadManager()
        case "watch":
            #if os(iOS)
            WatchPage()
            #endif
        case "appearance": AppearancePage()
        case "pages": PagesPage()
        case "sidebar":
            #if os(macOS)
            SidebarPage()
            #endif
        case "lyrics": LyricsPage()
        case "karaoke": KaraokePage()
        case _ where PartAbout.pages.contains(id):
            #if canImport(Sparkle) && os(macOS)
            AboutWithUpdates(page: id)
            #else
            PartAbout(AppInfo.about, page: id)
            #endif
        default: GeneralPage()
        }
    }
}

struct SettingsPages: View {
    var body: some View { PartSettings(nav: AppSettings.nav, groups: AppSettings.groups) { AppSettings.page($0).modifier(SettingsMotion()) } }
}

extension View {
    /// A row the search in the settings can lead to. Some of these rows are in sheets that open from elsewhere too, so it brings along what it needs.
    func spot(_ name: String) -> some View { partSpot(name).environmentObject(AppSettings.nav).id(name) }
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
private struct MenuBarCardSettings: View {
    @Bindable private var menu = MenuBarPlayer.shared
    var body: some View {
        PartCard(note: "A small player that opens from the menu bar, also while the window is closed.") {
            Switch("Player in the Menu Bar", isOn: $menu.isOn).spot("Player in the Menu Bar")
            if menu.isOn { Switch("Song Title Beside It", isOn: $menu.showsTitle).spot("Song Title Beside It") }
        }
        .animation(.smooth(duration: 0.32), value: menu.isOn)
    }
}
#endif

/// What concerns the app as a whole.
struct GeneralPage: View {
    @AppStorage("haptics") private var haptics = true
    @AppStorage(AppScreens.noticesKey) private var notices = AppScreens.looksByItself

    var body: some View {
        PartPage("General") {
            PartCard { Switch("Haptic Feedback", isOn: $haptics).spot("Haptic Feedback") }
            #if os(macOS)
            MenuBarCardSettings()
            #endif
            PartCard(note: "Once a day at most, \(AppInfo.name) looks on nsbmedia.ch for an important update or a big new feature. Nothing about you or your music is sent.") {
                Switch("Look for Notices", isOn: $notices).spot("Look for Notices")
            }
            PartWelcomeAgain { AppScreens.shared.show(.welcome) }.environmentObject(AppSettings.nav)
        }
    }
}
