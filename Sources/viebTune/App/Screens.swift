import SwiftUI

/// The welcome, the question about notifications, and notices from the makers. The screens are the same in all of their apps: AppScreens.swift.
extension AppScreens {
    static let noticesKey = "looksForNotices"
    static let shared: AppScreens = {
        var about = AppScreensAbout(
            id: "viebtune", name: AppInfo.name, icon: icon, line: say("The music on your own server, in an app made for it."),
            points: [
                .init("server.rack", say("Plex and Jellyfin"), say("Everything on your servers becomes one library.")),
                .init("quote.bubble", say("Lyrics and karaoke"), say("Words light up as they’re sung, and the voice can be turned down.")),
                .init("arrow.down.circle", say("Without a connection too"), say("Download albums and playlists, and take them anywhere.")),
            ],
            update: { update() },
            mayShow: { mayInterrupt },
            mayFetch: { (!AppInfo.isDemo || AppInfo.env["VIEBTUNE_MESSAGES"] != nil) && UserDefaults.standard.object(forKey: noticesKey) as? Bool ?? looksByItself })
        #if canImport(Sparkle) && os(macOS)
        if Updater.shared.isThere { about.automaticUpdates = ({ Updater.shared.checksByItself }, { Updater.shared.checksByItself = $0 }) }
        #endif
        return AppScreens(about: about, version: AppInfo.version, source: AppInfo.env["VIEBTUNE_MESSAGES"].map { URL(fileURLWithPath: $0) })
    }()

    /// Whoever doesn't want the app to look for updates by itself doesn't get asked for notices either, until they switch them on.
    static var looksByItself: Bool {
        #if canImport(Sparkle) && os(macOS)
        if Updater.shared.isThere { return Updater.shared.checksByItself }
        #endif
        return true
    }

    private static func update() {
        #if canImport(Sparkle) && os(macOS)
        if Updater.shared.isThere { Updater.shared.check(); return }
        #endif
        open(AppInfo.releases)
    }

    /// The record, sharp at any size.
    static var icon: Image {
        let renderer = ImageRenderer(content: Record(hasShadow: false).frame(width: 190, height: 190))
        renderer.scale = 3
        #if os(macOS)
        return renderer.nsImage.map(Image.init(nsImage:)) ?? Image(systemName: "opticaldisc")
        #else
        return renderer.uiImage.map(Image.init(uiImage:)) ?? Image(systemName: "opticaldisc")
        #endif
    }

    private static func open(_ url: URL) {
        #if os(macOS)
        NSWorkspace.shared.open(url)
        #else
        UIApplication.shared.open(url)
        #endif
    }

    /// Not over the player, a sheet, a full screen, or while signing in.
    private static var mayInterrupt: Bool {
        guard LibraryStore.shared.isOpen, !Navigator.shared.stage else { return false }
        #if os(macOS)
        return !NSApp.windows.contains { $0.isVisible && ($0.attachedSheet != nil || $0.styleMask.contains(.fullScreen)) }
        #else
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        return window != nil && window?.rootViewController?.presentedViewController == nil
        #endif
    }

    /// Whether somebody has used the app on this device before. Asked before the app saves anything of its own.
    static let usedBefore: Bool = {
        // The folder first: asking the library already creates it, and then everybody would have been here before.
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(AppInfo.folder)
        return FileManager.default.fileExists(atPath: folder.path) || UserDefaults.standard.data(forKey: "sources") != nil || LibraryStore.shared.isSignedIn
    }()

    /// Once, when the app has opened.
    static func welcome() {
        if AppInfo.isDemo { return }
        shared.start(isNewUser: !usedBefore)
    }

    #if !STORE
    /// After the first request: whether it may say when the music is there. Closed without an answer, it comes back with a request two weeks later at the earliest.
    static func askAboutArrivals() {
        let defaults = UserDefaults.standard, key = "askedAboutArrivals"
        if let last = defaults.object(forKey: key) as? Date, abs(last.timeIntervalSinceNow) < 14 * 86400 { return }
        let permission = AppPermission.notifications(reason: say("Lets \(AppInfo.name) tell you when music you asked for has arrived."))
        Task {
            // The answer to the request itself is seen first.
            try? await Task.sleep(for: .seconds(1.2))
            guard await permission.status() == .notAsked, shared.screen == nil, mayInterrupt else { return }
            defaults.set(Date(), forKey: key)
            shared.ask(for: permission) { _ in }
        }
    }
    #endif
}
