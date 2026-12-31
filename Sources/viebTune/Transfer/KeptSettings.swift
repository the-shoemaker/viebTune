import Foundation

/// The settings that go along in an export. Never an address, a key or anything about an account: only what's named here.
@MainActor enum KeptSettings {
    private static let keys = [
        "coverWidth", "look", "accent", "screenStaysOn", "haptics", "asList", "foldersAsIcons", "savedFilters", "downloadOrder", "ratedPart",
        "transition", "crossfadeSeconds", "evenVolume", "pressedAgain", "skipBack", "skipAhead", "monoEverything", "lockFavorite", "sleepFinishesSong",
        "autoplay", "autoplayAfterAlbum", "autoplayPortion", "autoplayCounts", PlaylistSuggestions.key,
        "streamQuality", "streamQualityMobile", "preloadCount", "preloadMobile", "downloadQuality", "downloadsMobile", "audioCacheGB",
        "lyricsSync", "lyricsScale", "lyricsDisplay", "lyricsAlignment", LyricsProvider.setting, "karaokeAlways", "karaokeAhead",
        "equalizerOn", "equalizerOwn", "equalizerBasis", "equalizerBands", "showsYear", "showsPlays", "showsTopSongs", "showsSongMarks", "showsRatings",
        "menuBarPlayer", "menuBarTitle", "historyEverywhere",
    ]
    /// How pages are sorted and filtered. Single playlists have theirs with them.
    private static func isPage(_ key: String) -> Bool { key.hasPrefix("filter.") || (key.hasPrefix("sort.") && !key.hasPrefix("sort.playlist.") && !key.hasPrefix("sort.collection.")) }

    static func write() -> Data? {
        let all = UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "") ?? [:]
        return try? PropertyListSerialization.data(fromPropertyList: all.filter { keys.contains($0.key) || isPage($0.key) }, format: .binary, options: 0)
    }

    /// Takes them over, and tells everyone who has read them already.
    static func read(_ data: Data) {
        guard let all = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return }
        let defaults = UserDefaults.standard
        for (key, value) in all where keys.contains(key) || isPage(key) {
            // Somebody who sends nothing to the lyrics services doesn't start with it because of a file.
            if key == LyricsProvider.setting, value as? Bool != false { continue }
            defaults.set(value, forKey: key)
        }
        announce()
    }

    /// Everyone who has read them already looks again. `only`: those that changed, nil for all.
    static func announce(_ only: Set<String>? = nil) {
        let defaults = UserDefaults.standard
        if let n = defaults.object(forKey: "crossfadeSeconds") as? Double, !(2...12).contains(n) { defaults.set(min(max(n, 2), 12), forKey: "crossfadeSeconds") }
        func flag(_ key: String, _ standard: Bool = false) -> Bool { defaults.object(forKey: key) as? Bool ?? standard }
        func set<Root: AnyObject, Value: Equatable>(_ root: Root, _ path: ReferenceWritableKeyPath<Root, Value>, _ value: Value) { if root[keyPath: path] != value { root[keyPath: path] = value } }
        let extras = Extras.shared, player = Player.shared, lyrics = LyricsSettings.shared
        set(extras, \.year, flag("showsYear")); set(extras, \.plays, flag("showsPlays")); set(extras, \.topSongs, flag("showsTopSongs", true)); set(extras, \.songMarks, flag("showsSongMarks", true)); set(extras, \.ratings, flag("showsRatings", true))
        for (path, key) in [(\Extras.skipBack, "skipBack"), (\Extras.skipAhead, "skipAhead")] { let n = defaults.integer(forKey: key); set(extras, path, Extras.skips.contains(n) ? n : 0) }
        set(player, \.autoplay, flag("autoplay", true)); set(Mono.shared, \.everything, flag("monoEverything")); set(SleepTimer.shared, \.finishesSong, flag("sleepFinishesSong", true)); set(PlayHistory.shared, \.everywhere, flag("historyEverywhere", true))
        set(Navigator.shared, \.asList, flag("asList"))
        lyrics.syncMode = SyncMode(rawValue: defaults.string(forKey: "lyricsSync") ?? "") ?? lyrics.syncMode
        lyrics.displayMode = DisplayMode(rawValue: defaults.string(forKey: "lyricsDisplay") ?? "") ?? lyrics.displayMode
        lyrics.alignment = LyricsAlignment(rawValue: defaults.string(forKey: "lyricsAlignment") ?? "") ?? lyrics.alignment
        if let n = defaults.object(forKey: "lyricsScale") as? Double { lyrics.scale = min(max(n, 0.7), 1.8) }
        if only == nil { Equalizer.shared.reread(); MusicFilter.saved.reread() }
        #if os(macOS)
        set(MenuBarPlayer.shared, \.isOn, flag("menuBarPlayer")); set(MenuBarPlayer.shared, \.showsTitle, flag("menuBarTitle", true))
        #endif
        player.updateLockButton()
        // These two start something over, so only if they're really different.
        if only?.contains("evenVolume") ?? true { player.evenVolumeChanged() }
        if only?.contains(where: { $0.hasPrefix("autoplay") }) ?? true { player.autoplaySettingChanged() }
        if only == nil { player.streamQualityChanged(); player.preloadSettingChanged(); LyricsSession.shared.settingChanged() }
    }
}
