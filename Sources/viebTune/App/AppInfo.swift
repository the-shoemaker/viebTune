import Foundation

enum AppInfo {
    static let name = "viebTune"
    static let isDemo = ProcessInfo.processInfo.environment["VIEBTUNE_SERVER"] != nil
    /// The demo stays off the lock screen, unless that's what is being tested.
    static let showsNowPlaying = !isDemo || ProcessInfo.processInfo.environment["VIEBTUNE_NOWPLAYING"] != nil
    /// For pictures of the demo: covers look as if the pointer were on them.
    static let pretendsHover = isDemo && UserDefaults.standard.bool(forKey: "hovered")
    /// The app was first called viebOmatics. Its data folder, bundle ID and keychain entry keep that name,
    /// so an update stays signed in and keeps its downloads and settings.
    static let folder = isDemo ? "viebOmatics-demo" : "viebOmatics"
    static var version: String { Release.latest.version }
}
