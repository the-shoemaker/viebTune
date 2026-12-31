import Foundation

enum AppInfo {
    static let name = "viebTune"
    /// Switches for development and the pretend servers. Only in builds made for that (DEV), never in one that's given to anybody.
    static let env: [String: String] = {
        #if DEV && os(iOS)
        // Woken by a widget, without the test that gave it its switches: the same ones as last time, but nothing to do.
        let now = ProcessInfo.processInfo.environment, key = "lastSwitches"
        if now["VIEBTUNE_SERVER"] != nil { UserDefaults.standard.set(now.filter { $0.key.hasPrefix("VIEBTUNE_") && $0.key != "VIEBTUNE_SHOW" }, forKey: key); return now }
        return now.merging(UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]) { a, _ in a }
        #elseif DEV
        ProcessInfo.processInfo.environment
        #else
        [:]
        #endif
    }()
    static let isDemo = AppInfo.env["VIEBTUNE_SERVER"] != nil
    /// The demo stays off the lock screen, unless that's what is being tested.
    static let showsNowPlaying = !isDemo || AppInfo.env["VIEBTUNE_NOWPLAYING"] != nil
    /// For pictures of the demo: covers look as if the pointer were on them.
    static let pretendsHover = isDemo && UserDefaults.standard.bool(forKey: "hovered")
    /// The demo's server may be switched off and on again, to see what happens then.
    static let triesAgain = isDemo && AppInfo.env["VIEBTUNE_RETRY"] != nil
    static let id = Bundle.main.bundleIdentifier ?? "ch.nsbmedia.viebtune"
    /// The app was first called viebOmatics. A copy built with that old bundle ID stays signed in and keeps its downloads and settings.
    private static let isOld = id.hasPrefix("app.viebomatics")
    static let folder = (isOld ? "viebOmatics" : "viebTune") + (isDemo ? "-demo" : "")
    /// The name of the downloads that go on in the background. The system hands them back under it.
    static let downloads = (isOld ? "app.viebomatics" : id) + ".downloads" + (isDemo ? ".demo" : "")
    static var version: String { Release.latest.version }

    /// Where the project lives, for questions and its source code.
    static let home = URL(string: "https://github.com/the-shoemaker/viebTune")!
    static var build: String { Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "-" }
    /// Where a newer version is.
    static let releases = home.appending(path: "releases/latest")
    static let support = home.appending(path: "issues")
    static let privacy = home.appending(path: "blob/main/PRIVACY.md")
}
